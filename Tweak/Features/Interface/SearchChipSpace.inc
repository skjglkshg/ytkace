#include "SearchChipSpace.hpp"

// Only a confirmed search chip cloud can opt a combo into this repair.
// Keep ownership on the results list, not the shared navigation controller.
static char searchChipMarker, searchInsetKey, searchChipSample, searchChipPending, searchRefreshKey;
@interface YTKACESearchInset : NSObject
@property(nonatomic, weak) UIView *combo;
@property(nonatomic) CGFloat original, applied;
@property(nonatomic) BOOL writing, residual;
@end
@implementation YTKACESearchInset
@end

static UIView *SearchComboChild(UIView *combo, const char *name) {
    Ivar ivar = class_getInstanceVariable(object_getClass(combo), name);
    const char *type = ivar ? ivar_getTypeEncoding(ivar) : nullptr;
    if (!type || type[0] != '@') return nil;
    id child = object_getIvar(combo, ivar);
    return [child isKindOfClass:UIView.class] ? child : nil;
}

// Some builds wrap the subheader in the header. Prefer the bottom of
// the actual search bar if there is a full chip row inside that wrapper.
static CGFloat SearchBarEnd(UIView *header, UIView *combo) {
    CGFloat end = CGRectGetMaxY([header convertRect:header.bounds toView:combo]);
    Class barClass = NSClassFromString(@"YTSearchBarView");
    if (!barClass || header.bounds.size.height < 70) return end;
    NSMutableArray<UIView *> *queue = [NSMutableArray arrayWithObject:header];
    for (NSUInteger i = 0; i < queue.count; ++i) {
        UIView *view = queue[i];
        if (view.hidden || [view isKindOfClass:UICollectionView.class]) continue;
        if ([view isKindOfClass:barClass] && view.bounds.size.height >= 36) {
            CGFloat bottom = CGRectGetMaxY([view convertRect:view.bounds toView:combo]);
            if (end - bottom >= 30 && end - bottom <= 66) return bottom;
            return end;
        }
        for (UIView *child in view.subviews) {
            if (queue.count >= 48) break;
            [queue addObject:child];
        }
    }
    return end;
}

static void UpdateSearchChipSpace(UICollectionView *feed, BOOL allowDeferral = YES) {
    if (!feed || !NSThread.isMainThread) return;
    YTKACESearchInset *state = objc_getAssociatedObject(feed, &searchInsetKey);
    if (state.writing) return;
    BOOL hide = YTKACEHideTopics();
    if (!state && !hide) return;
    UIEdgeInsets inset = feed.contentInset;
    BOOL owned = state && fabs(state.applied - inset.top) < .5;
    if (state && !owned) {
        // YouTube replaced its inset. Never add an old correction on top.
        objc_setAssociatedObject(feed, &searchInsetKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        state = nil;
    }
    BOOL busy = feed.dragging || feed.tracking || feed.decelerating || feed.refreshControl.refreshing;
    CGFloat adjusted = feed.adjustedContentInset.top;
    CGPoint offset = feed.contentOffset;
    // Remember only a refresh at the upper limit. If the user starts
    // scrolling the results, the old anchor must never pull them back.
    NSNumber *anchor = objc_getAssociatedObject(feed, &searchRefreshKey);
    if (!hide || ((feed.tracking || feed.dragging) && offset.y > -adjusted + 1.5)) {
        if (anchor) objc_setAssociatedObject(feed, &searchRefreshKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        anchor = nil;
    } else if (feed.refreshControl.refreshing && !anchor && offset.y <= -adjusted + 1.5) {
        anchor = @(-adjusted);
        objc_setAssociatedObject(feed, &searchRefreshKey, anchor, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (busy || feed.hasUncommittedUpdates) {
        // The last layout at the scroll limit can still report a drag or
        // refresh. Coalesce one follow-up and never poll an idle screen.
        if (allowDeferral && feed.window && (!hide || anchor || offset.y <= -adjusted + 1.5) &&
            !objc_getAssociatedObject(feed, &searchChipPending)) {
            objc_setAssociatedObject(feed, &searchChipPending, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            __weak UICollectionView *weakFeed = feed;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 150 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
                UICollectionView *list = weakFeed;
                if (!list) return;
                objc_setAssociatedObject(list, &searchChipPending, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                if (list.window) UpdateSearchChipSpace(list, NO);
            });
        }
        return;
    }
    BOOL pinned = search_chips::pinned(offset.y, adjusted, busy);
    if (anchor) {
        // UIKit may have restored the inset before releasing the old
        // offset. Only reuse the anchor if it is still the exact old top.
        if (!pinned && fabs(offset.y - anchor.doubleValue) <= 1.5) pinned = YES;
        objc_setAssociatedObject(feed, &searchRefreshKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    CGFloat original = owned ? state.original : inset.top;
    CGFloat gap = 0;
    UIView *combo = nil;
    if (hide) {
        if (!feed.window || (!pinned && offset.y > -adjusted)) return;
        for (UIView *v = feed.superview; v; v = v.superview) {
            if ([v isKindOfClass:UICollectionViewCell.class]) return;
            if (objc_getAssociatedObject(v, &searchChipMarker)) { combo = v; break; }
        }
        if (!combo || (owned && state.combo != combo) ||
            !YTKACESurfaceAncestor(feed, @"YTSearchResultsViewController")) return;
        UIView *primary = SearchComboChild(combo, "_collectionView");
        if (primary && primary != feed) return;
        UIView *header = SearchComboChild(combo, "_headerView");
        if (!header || header.hidden || header.window != feed.window || header.bounds.size.height < 32) return;
        CGFloat barEnd = SearchBarEnd(header, combo);
        CGFloat listTop = CGRectGetMinY([feed convertRect:feed.bounds toView:combo]);
        // Do not ask Texture for visibleCells during layout. The leading
        // result may follow empty sections or be a channel header.
        CGFloat firstY = CGFLOAT_MAX;
        for (UIView *view in feed.subviews) {
            if (![view isKindOfClass:UICollectionViewCell.class] || view.hidden ||
                view.bounds.size.height < 1 || view.bounds.size.width < feed.bounds.size.width * .80) continue;
            NSIndexPath *path = [feed indexPathForCell:(UICollectionViewCell *)view];
            if (path && path.item <= 1 && path.section <= 2) firstY = MIN(firstY, CGRectGetMinY(view.frame));
        }
        if (firstY == CGFLOAT_MAX) return;
        NSNumber *measured = objc_getAssociatedObject(combo, &searchChipMarker);
        CGFloat natural = adjusted + original - inset.top;
        CGFloat toolbar = barEnd - CGRectGetMinY([combo.window convertRect:combo.window.bounds toView:combo])
                          - combo.window.safeAreaInsets.top;
        if (combo.window.safeAreaInsets.top == 0 && header.bounds.size.height <= 52)
            toolbar = header.bounds.size.height;
        gap = search_chips::correction(barEnd, listTop, firstY, natural, measured.doubleValue,
                                       original - inset.top, toolbar);
        if (YTKACEDevEnabled(YTKACEDevSearchRefresh) && anchor && barEnd > 0 &&
            fabs(listTop-barEnd) <= 1 && fabs(firstY) <= 1 &&
            offset.y + adjusted >= -8 && offset.y + adjusted <= 0) pinned = YES;
        if (!gap && YTKACEDevEnabled(YTKACEDevSearchRefresh))
            gap = search_chips::refreshRemainder(barEnd, listTop, firstY, natural, offset.y,
                                                 adjusted, anchor != nil || (owned && state.residual));
        if (YTKACEDebugLogsEnabled() && !objc_getAssociatedObject(feed, &searchChipSample)) {
            objc_setAssociatedObject(feed, &searchChipSample, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            YTKACEDebugLog(@"topics", @"search header=%.1f list=%.1f first=%.1f adjusted=%.1f y=%.1f chips=%.1f gap=%.1f toolbar=%.1f",
                            barEnd, listTop, firstY, adjusted, offset.y, measured.doubleValue, gap, toolbar);
        }
        // The first layout may still be at the old top (e.g. -106
        // with an adjusted inset of 44). Apply the measured reservation
        // and the new scroll limit together, before the first paint.
        if (!pinned) {
            if (search_chips::attaching(barEnd, listTop, firstY, adjusted, offset.y, gap)) {
                pinned = YES;
            } else if (!gap && fabs(listTop + firstY + adjusted - barEnd) <= 2 &&
                       search_chips::correction(barEnd, listTop, firstY, -offset.y, measured.doubleValue, 0, toolbar) > 0) {
                [UIView performWithoutAnimation:^{ feed.contentOffset = CGPointMake(offset.x, -adjusted); }];
                return;
            } else return;
        }
        if (!gap && !owned) {
            if (anchor && fabs(listTop + firstY + adjusted - barEnd) <= 2 &&
                fabs(offset.y + adjusted) > (YTKACEDevEnabled(YTKACEDevSearchRefresh) ? .25 : 1.5))
                [UIView performWithoutAnimation:^{ feed.contentOffset = CGPointMake(offset.x, -adjusted); }];
            return;
        }
        if (!gap && listTop + firstY + natural > barEnd + 2) return;
    }
    CGFloat target = original - gap;
    if (fabs(inset.top - target) < .5) {
        if (hide && pinned && fabs(offset.y + adjusted) > 1.5)
            [UIView performWithoutAnimation:^{ feed.contentOffset = CGPointMake(offset.x, -adjusted); }];
        return;
    }
    if (!state) {
        state = [YTKACESearchInset new];
        objc_setAssociatedObject(feed, &searchInsetKey, state, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    state.writing = YES;
    state.combo = combo;
    state.residual = gap > 0 && gap <= 8 && YTKACEDevEnabled(YTKACEDevSearchRefresh);
    state.original = original;
    state.applied = target;
    CGFloat previous = inset.top;
    inset.top = target;
    [UIView performWithoutAnimation:^{
        feed.contentInset = inset;
        if (pinned) feed.contentOffset = CGPointMake(offset.x, -feed.adjustedContentInset.top);
        else if (!CGPointEqualToPoint(feed.contentOffset, offset)) feed.contentOffset = offset;
    }];
    state.writing = NO;
    if (!gap) objc_setAssociatedObject(feed, &searchInsetKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    YTKACEDebugLog(@"topics", @"search reserved=%.1f inset=%.1f->%.1f offset=%.1f->%.1f",
                    gap, previous, target, offset.y, feed.contentOffset.y);
}
