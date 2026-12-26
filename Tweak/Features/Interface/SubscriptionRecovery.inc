#include "SubscriptionGeometry.hpp"

// The main video list and the drawer's channel list are both tall ASCollectionViews.
// Keep only the list supplied by the subscriptions section controller. Do not
// search all windows or run a display link to detect stale portrait layouts.
static NSHashTable<UICollectionView *> *subsFeeds;
static NSHashTable<UIView *> *subsHeaders;
static char subsWasScrollable, subsChecking;
static IMP originalSubsBrowseAppeared;

static BOOL SubsInUse(UIScrollView *view) {
    return view.tracking || view.dragging || view.decelerating || view.zooming ||
           view.refreshControl.refreshing || view.panGestureRecognizer.numberOfTouches > 0;
}

static BOOL SubsOnScreen(UIView *view, UIWindow *window) {
    if (view.window != window || CGRectIsEmpty(view.bounds)) return NO;
    for (UIView *v = view; v && v != window; v = v.superview) {
        if (v.hidden || v.alpha < 0.05 || !CGAffineTransformIsIdentity(v.transform)) return NO;
    }
    return CGRectIntersectsRect([view convertRect:view.bounds toView:window], window.bounds);
}

static BOOL SubsPhonePortrait(UIWindow *window) {
    if (!window.isKeyWindow || window.windowScene.activationState != UISceneActivationStateForegroundActive ||
        window.bounds.size.width >= window.bounds.size.height ||
        window.safeAreaInsets.left > 2 || window.safeAreaInsets.right > 2 ||
        window.traitCollection.horizontalSizeClass != UIUserInterfaceSizeClassCompact ||
        YTKACERealUserInterfaceIdiom() != UIUserInterfaceIdiomPhone) return NO;
    id setting = YTKACEPreferenceObject(@"YTKACE.Preference.App.LayoutIdiom");
    NSInteger layout = [setting respondsToSelector:@selector(integerValue)] ? [setting integerValue] : 0;
    return layout != 2 && (layout != 0 || !YTKACEFeatureEnabled(@"YTKACE.Preference.App.iPadLayout"));
}

// Only widen the centered content at the boundary with a full-width
// parent. Leave the drawer's channel list, navigation and window alone.
static UIView *SubsColumn(UIView *leaf, UIWindow *window, UIView *root) {
    CGFloat width = window.bounds.size.width;
    for (UIView *v = leaf; v && v.superview && v.superview != window; v = v.superview) {
        UIView *parent = v.superview;
        if (v == window.rootViewController.viewIfLoaded || [v isKindOfClass:UICollectionViewCell.class] ||
            [parent isKindOfClass:UIScrollView.class] || [parent isKindOfClass:UIStackView.class] ||
            [v.nextResponder isKindOfClass:UINavigationController.class] ||
            [v.nextResponder isKindOfClass:UITabBarController.class]) break;
        CGRect r = [v convertRect:v.bounds toView:window];
        if (subs_geometry::narrow(width, r.origin.x, r.size.width)) {
            CGRect outer = [parent convertRect:parent.bounds toView:window];
            if (subs_geometry::full(width, outer.origin.x, outer.size.width) &&
                (v == leaf || r.size.height >= window.bounds.size.height * .55)) return v;
        }
        if (v == root) break;
    }
    return nil;
}

// A narrow browse root can sit inside a full-width transition wrapper.
// Ask UIKit to settle that shared boundary first, without resizing any
// navigation controller, drawer, stack child or view owned by the window.
static void SubsReflowBoundary(UIView *root, UIWindow *window) {
    UIView *child = root;
    for (int depth = 0; child && depth < 6; ++depth) {
        UIView *outer = child.superview;
        if (!outer || outer == window || [outer isKindOfClass:UIScrollView.class] ||
            [outer isKindOfClass:UIStackView.class] || !CGAffineTransformIsIdentity(outer.transform)) return;
        CGRect frame = [outer convertRect:outer.bounds toView:window];
        if (subs_geometry::full(window.bounds.size.width, frame.origin.x, frame.size.width)) {
            [outer setNeedsUpdateConstraints];
            [outer setNeedsLayout];
            [child setNeedsLayout];
            [outer layoutIfNeeded];
            [root setNeedsLayout];
            [root layoutIfNeeded];
            return;
        }
        child = outer;
    }
}

static void SubsExpandColumn(UIView *view) {
    if (!view.superview) return;
    CGRect frame = view.frame;
    frame.origin.x = CGRectGetMinX(view.superview.bounds);
    frame.size.width = CGRectGetWidth(view.superview.bounds);
    view.frame = frame;
    [view setNeedsLayout];
}

static void SubsRefreshHeader(UIView *header) {
    SEL refresh = NSSelectorFromString(@"refreshHeaderHeight");
    for (UIResponder *r = header; r; r = r.nextResponder) {
        if ([r respondsToSelector:refresh]) {
            ((void (*)(id, SEL))objc_msgSend)(r, refresh);
            break;
        }
    }
}

static void SubsCheck(UICollectionView *feed, unsigned pass, BOOL wasNarrow, BOOL wasLocked) {
    UIWindow *window = feed.window;
    if (!window || !YTKACEMasterEnabled() || !SubsPhonePortrait(window) ||
        ![objc_getAssociatedObject(feed, &feedNameKey) isEqualToString:@"subs"] ||
        feed.bounds.size.height < window.bounds.size.height * .55 ||
        !SubsOnScreen(feed, window) || !feed.userInteractionEnabled) return;
    UIViewController *owner = YTKACESurfaceAncestor(feed, @"YTBrowseViewController");
    NSString *browseID = YTKACEBrowseID(owner);
    if (browseID.length && ![browseID isEqualToString:@"FEsubscriptions"]) return;
    if (owner.transitionCoordinator || owner.presentedViewController ||
        window.rootViewController.presentedViewController) return;
    UIView *header = nil;
    for (UIView *candidate in subsHeaders) {
        if (owner && ![candidate isDescendantOfView:owner.viewIfLoaded]) continue;
        if (SubsOnScreen(candidate, window)) { header = candidate; break; }
    }
    CGFloat width = window.bounds.size.width;
    CGRect list = [feed convertRect:feed.bounds toView:window];
    CGRect strip = header ? [header convertRect:header.bounds toView:window] : CGRectZero;
    BOOL narrow = subs_geometry::staleColumn(width, list.origin.x, list.size.width, strip.origin.x, strip.size.width);
    BOOL full = subs_geometry::full(width, list.origin.x, list.size.width);
    BOOL ready = feed.scrollEnabled && feed.panGestureRecognizer.enabled;
    if (ready && !objc_getAssociatedObject(feed, &subsWasScrollable))
        objc_setAssociatedObject(feed, &subsWasScrollable, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    BOOL locked = (full || narrow) && subs_geometry::scrollLocked(
        objc_getAssociatedObject(feed, &subsWasScrollable) != nil, feed.scrollEnabled,
        feed.panGestureRecognizer.enabled, feed.contentSize.height, feed.bounds.size.height);
    BOOL busy = SubsInUse(feed) || feed.hasUncommittedUpdates;
    UIView *drawer = YTKACESurfaceAncestor(feed, @"YTSectionListDrawerView");
    for (UIGestureRecognizer *gesture in drawer.gestureRecognizers) {
        if (gesture.state == UIGestureRecognizerStateBegan || gesture.state == UIGestureRecognizerStateChanged)
            busy = YES;
    }
    if (YTKACEDebugLogsEnabled()) {
        YTKACEDebugLog(@"subs-recovery", @"pass=%u window=%.0f list=%.0f+%.0f header=%.0f+%.0f y=%.0f content=%.0f scroll=%d pan=%d busy=%d narrow=%d locked=%d",
            pass, width, list.origin.x, list.size.width, strip.origin.x, strip.size.width, feed.contentOffset.y,
            feed.contentSize.height, feed.scrollEnabled, feed.panGestureRecognizer.enabled, busy, narrow, locked);
    }
    // One confirmation, at most one extra deferral during a pan or refresh.
    const auto action = subs_geometry::decideRecovery(pass, busy, narrow, locked, wasNarrow, wasLocked);
    if (action == subs_geometry::Action::done) return;
    if (action == subs_geometry::Action::repair) {
        if (narrow && wasNarrow) {
            UIView *root = owner.viewIfLoaded ?: window.rootViewController.viewIfLoaded;
            CGFloat distance = feed.contentOffset.y + feed.adjustedContentInset.top;
            [UIView performWithoutAnimation:^{
                [drawer setNeedsLayout];
                [drawer layoutIfNeeded];
                UIView *column = SubsColumn(feed, window, root);
                UIView *top = SubsColumn(header, window, root);
                if (!column && !top && YTKACEDevEnabled(YTKACEDevSubsColumn) &&
                    owner && root && [feed isDescendantOfView:root] && [header isDescendantOfView:root] &&
                    subs_geometry::narrow(width, list.origin.x, list.size.width)) {
                    SubsReflowBoundary(root, window);
                    if (feed.window != window || header.window != window || SubsInUse(feed)) return;
                    column = SubsColumn(feed, window, root);
                    top = SubsColumn(header, window, root);
                    YTKACEDebugLog(@"subs-recovery", @"shared boundary reflow width=%.1f", feed.bounds.size.width);
                }
                YTKACEDebugLog(@"subs-recovery", @"reflow column=%@ top=%@",
                    NSStringFromClass(column.class), NSStringFromClass(top.class));
                SubsExpandColumn(column);
                if (top != column) SubsExpandColumn(top);
                [feed.collectionViewLayout invalidateLayout];
                [header setNeedsLayout];
                SubsRefreshHeader(header);
                [column layoutIfNeeded];
                if (top != column) [top layoutIfNeeded];
                [header layoutIfNeeded];
                [feed layoutIfNeeded];
                CGFloat maxY = feed.contentSize.height + feed.adjustedContentInset.bottom - feed.bounds.size.height;
                CGFloat y = distance - feed.adjustedContentInset.top;
                if (distance >= 0 && y <= maxY && fabs(feed.contentOffset.y - y) > 1 && !SubsInUse(feed))
                    feed.contentOffset = CGPointMake(feed.contentOffset.x, y);
            }];
            YTKACERefreshSubscriptionStrips(feed);
        }
        if (locked && wasLocked && !SubsInUse(feed)) {
            if (!feed.scrollEnabled) feed.scrollEnabled = YES;
            if (!feed.panGestureRecognizer.enabled) feed.panGestureRecognizer.enabled = YES;
            YTKACEDebugLog(@"subs-recovery", @"restored previously active scroll");
        }
        if (!YTKACEDebugLogsEnabled()) return;
    }
    unsigned next = action == subs_geometry::Action::repair ? 3 : pass + 1;
    __weak UICollectionView *weakFeed = feed;
    __weak UIWindow *weakWindow = window;
    objc_setAssociatedObject(feed, &subsChecking, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 250 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        UICollectionView *current = weakFeed;
        if (!current) return;
        objc_setAssociatedObject(current, &subsChecking, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (current.window == weakWindow && [subsFeeds containsObject:current])
            SubsCheck(current, next, narrow, locked);
    });
}

static void SubsScheduleCheck(void) {
    static BOOL pending;
    if (pending || !subsFeeds.count) return;
    pending = YES;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 300 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        pending = NO;
        for (UICollectionView *feed in subsFeeds.allObjects) {
            if (!objc_getAssociatedObject(feed, &subsChecking)) SubsCheck(feed, 0, NO, NO);
        }
    });
}

static void SubsRememberFeed(UICollectionView *feed) {
    if (!subsFeeds) subsFeeds = [NSHashTable weakObjectsHashTable];
    if ([subsFeeds containsObject:feed]) return;
    [subsFeeds addObject:feed];
    if (feed.scrollEnabled && feed.panGestureRecognizer.enabled)
        objc_setAssociatedObject(feed, &subsWasScrollable, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    SubsScheduleCheck();
}

static void SubsBrowseAppeared(UIViewController *controller, SEL cmd, BOOL animated) {
    ((void (*)(id, SEL, BOOL))originalSubsBrowseAppeared)(controller, cmd, animated);
    if ([YTKACEBrowseID(controller) isEqualToString:@"FEsubscriptions"]) SubsScheduleCheck();
}
