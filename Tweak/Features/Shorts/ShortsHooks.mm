#include "../../Runtime/LayoutWork.hpp"
#include "../Navigation/ShortsBackdrop.hpp"
#include "PausedLens.hpp"
#include <vector>
#import "../../YTKACE.h"
#import "../../Runtime/Localization.h"
#import "../../Runtime/Hooking.h"
#import "../../Runtime/Preferences.h"
#import "../Downloads/DownloadCoordinator.h"
#import "../Downloads/DownloadLog.h"

#import <QuartzCore/QuartzCore.h>
#import <UIKit/UIKit.h>
#import <objc/message.h>
#import <objc/runtime.h>

// Only one visible reel container (or its legacy overlay) can own a fallback.
// Prefer the native scrubber and leave all of its gestures intact.
static __weak UIView *YTKACEShortsProgressHost;
static NSMutableDictionary<NSString *, NSValue *> *YTKACEShortsOriginals;
static NSMutableSet<NSString *> *YTKACEShortsInstalledHooks;
static const void *YTKACEShortsTrackAssociation = &YTKACEShortsTrackAssociation;
static const void *YTKACEShortsFillAssociation = &YTKACEShortsFillAssociation;
static const void *YTKACEShortsSkipAssociation = &YTKACEShortsSkipAssociation;
static const void *YTKACEShortsLastTimeAssociation = &YTKACEShortsLastTimeAssociation;
static const void *YTKACEShortsDownloadAssociation = &YTKACEShortsDownloadAssociation;
static const void *YTKACEShortsHiddenAssociation = &YTKACEShortsHiddenAssociation;
static const void *YTKACEShortsDownloadConstraintsAssociation =
    &YTKACEShortsDownloadConstraintsAssociation;
static const void *YTKACEShortsDownloadAnchoredAssociation =
    &YTKACEShortsDownloadAnchoredAssociation;
static const void *YTKACEShortsRailTransformAssociation =
    &YTKACEShortsRailTransformAssociation;
static const void *YTKACEShortsInitialRefreshAssociation =
    &YTKACEShortsInitialRefreshAssociation;
// Only buttons we create can be duplicates. Do not walk every video
// overlay or retain a detached player while looking for them.
static NSHashTable<UIButton *> *shortsDownloadButtons;
static NSInteger const YTKACEShortsDownloadTag = 0x59544B44;
static double YTKACELastShortsTime;
static double YTKACELastShortsDuration;
static id YTKACELatestShortsPlayerResponse;

static void YTKACEReelLayout(UIView *receiver, SEL selector);
static void YTKACEReelOverlayLayout(UIView *receiver, SEL selector);
static void YTKACEShortsControllerLayout(UIViewController *receiver,
                                         SEL selector);
static void YTKACEPausedLayout(UIView *receiver, SEL selector);
static void YTKACEInteractiveStickerLayout(UIView *receiver, SEL selector);
static NSArray<NSArray<NSString *> *> *YTKACEShortsRules(void);

static void YTKACESetShortsHidden(UIView *view, BOOL hidden) {
    NSNumber *owned = objc_getAssociatedObject(
        view, YTKACEShortsHiddenAssociation);
    if (hidden) {
        if (owned == nil) {
            objc_setAssociatedObject(view, YTKACEShortsHiddenAssociation, @YES,
                                     OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        if (!view.hidden) view.hidden = YES;
        if (view.userInteractionEnabled) view.userInteractionEnabled = NO;
    } else if (owned != nil) {
        objc_setAssociatedObject(view, YTKACEShortsHiddenAssociation, nil,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        view.hidden = NO;
        view.userInteractionEnabled = YES;
    }
}

// Shorts header buttons we hid stay hidden: YouTube swaps Ask and Messages in
// the same spot as you scroll, and shows the one it wants without a new layout.
static void CheckPausedLens(UIView *source);
static char remixOwned, lensOwned, lensNativeHidden, lensStack, lensExit;
static BOOL HoldLensExit(UIView *button);
static BOOL IsRemixButton(UIView *view);
static IMP YTKACEOrigDisplayViewSetHidden;
static const void *YTKACEShortsTopHiddenKey = &YTKACEShortsTopHiddenKey;

extern "C" void YTKACEShortsTopBarChildMoved(UIView *view);
extern "C" void YTKACEApplyShortsTopBarView(UIView *bar);
extern "C" void YTKACEPlayerGlassNodeLayout(UIView *receiver);

// One layout hook on YouTube's Texture views for everyone who needs it.
static IMP YTKACEOrigNodeViewLayout;

static void YTKACENodeViewLayout(UIView *self, SEL _cmd) {
    ((void (*)(id, SEL))YTKACEOrigNodeViewLayout)(self, _cmd);
    YTKACEPlayerGlassNodeLayout(self);
    YTKACEContentNodeLayout(self);
    // The Shorts header lays out again when a Short is paused (Mute takes its place):
    // close the gap a hidden button left.
    if ([self.accessibilityIdentifier isEqualToString:@"eml.top_bar"]) YTKACEApplyShortsTopBarView(self);
}

static void YTKACEDisplayViewSetHidden(UIView *self, SEL _cmd, BOOL hidden) {
    if (!hidden && objc_getAssociatedObject(self, YTKACEShortsTopHiddenKey) != nil) hidden = YES;
    if (!hidden && objc_getAssociatedObject(self, &remixOwned) && IsRemixButton(self)) hidden = YES;
    if (objc_getAssociatedObject(self, &lensOwned)) {
        objc_setAssociatedObject(self, &lensNativeHidden, @(hidden), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (!hidden && HoldLensExit(self)) {
            hidden = YES;
            YTKACEDebugLog(@"shorts-lens", @"resume reveal blocked");
        }
        if (!hidden || !self.hidden) CheckPausedLens(self);
    }
    const BOOL shown = !hidden && self.hidden;
    ((void (*)(id, SEL, BOOL))YTKACEOrigDisplayViewSetHidden)(self, _cmd, hidden);
    // A header button appearing (Mute when a Short is paused): lay the row out again so
    // the gap left by a hidden button closes.
    if (shown && [self.superview.accessibilityIdentifier isEqualToString:@"eml.top_bar"]) {
        YTKACEShortsTopBarChildMoved(self);
    }
}

// A recycled rail can receive its identifier AFTER the overlay layout.
// Only own the Remix control, never the sound disc or a video description.
static IMP originalElementMove;

static BOOL IsRemixButton(UIView *view) {
    NSString *key = view.accessibilityIdentifier;
    return ([key containsString:@"id.reel_remix_button"] ||
            [key isEqualToString:@"id.reel_remix_action_button"]) &&
           YTKACEFeatureEnabled(@"YTKACE.Preference.Shorts.RemixHidden");
}

static UIView *RailHost(UIView *view) {
    for (UIView *p = view; p; p = p.superview) {
        if ([p isKindOfClass:NSClassFromString(@"YTReelWatchPlaybackOverlayView")] ||
            [p isKindOfClass:NSClassFromString(@"YTReelContainerView")]) return p;
    }
    return nil;
}

static void ArrangeRail(UIView *root);

void YTKACEUpdateRemixButton(UIView *view) {
    if (IsRemixButton(view)) {
        if (!objc_getAssociatedObject(view, &remixOwned)) {
            [RailHost(view) setNeedsLayout];
            objc_setAssociatedObject(view, &remixOwned, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        YTKACESetShortsHidden(view, YES);
    } else if (objc_getAssociatedObject(view, &remixOwned)) {
        objc_setAssociatedObject(view, &remixOwned, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        YTKACESetShortsHidden(view, NO);
    }
}

static void UpdateRemixTree(UIView *view) {
    YTKACEUpdateRemixButton(view);
    for (UIView *child in view.subviews) UpdateRemixTree(child);
}


extern "C" void YTKACEPrepareReelSpacing(UIView *overlay);

static void ReelElementMove(UIView *view, SEL cmd) {
    ((void (*)(id, SEL))originalElementMove)(view, cmd);
    if (view.window) {
        CheckPausedLens(view);
        UpdateRemixTree(view);
        ArrangeRail(RailHost(view));
        YTKACEPrepareReelSpacing(view);
    }
}

static NSArray<NSArray<NSString *> *> *YTKACEShortsRules(void) {
    static NSArray<NSArray<NSString *> *> *rules;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        rules = @[
            @[@"YTKACE.Preference.Shorts.RemixHidden", @"id.reel_remix_button"],
            @[@"YTKACE.Preference.Shorts.SoundHidden", @"id.reel_pivot_button"],
            @[@"YTKACE.Preference.Shorts.ShareHidden", @"id.reel_share_button"],
            @[@"YTKACE.Preference.Shorts.CommentsHidden", @"id.reel_comment_button"],
            @[@"YTKACE.Preference.Shorts.LikeHidden", @"id.reel_like_button"],
            @[@"YTKACE.Preference.Shorts.SaveHidden"],
            @[@"YTKACE.Preference.Shorts.AskHidden"],
            @[@"YTKACE.Preference.Shorts.MoreHidden", @"id.reel_more_button"],
            @[@"YTKACE.Preference.Shorts.SubscribeHidden", @"eml.compact_subscribe_button"],
            @[@"YTKACE.Preference.Shorts.TitleHidden", @"eml.shorts-video-title-new"],
            @[@"YTKACE.Preference.Shorts.ChannelHidden"],
            @[@"YTKACE.Preference.Shorts.LinksHidden"]
        ];
    });
    return rules;
}

typedef struct {
    CGFloat minX;
    CGFloat width;
    CGFloat height;
    BOOL valid;
} YTKACERailMetrics;

static BOOL YTKACEIsIdentifiedRailButton(NSString *identifier) {
    return [identifier hasPrefix:@"id.reel_"] &&
        [identifier hasSuffix:@"_button"];
}

static void YTKACECollectRailMetrics(UIView *view,
                                     UIView *root,
                                     YTKACERailMetrics *metrics) {
    NSString *identifier = view.accessibilityIdentifier.lowercaseString ?: @"";
    if (YTKACEIsIdentifiedRailButton(identifier)) {
        // Note side buttons we don't know by name yet (once each), like Ask.
        if (YTKACEDebugLogsEnabled()) {
            static NSMutableSet<NSString *> *noted;
            if (!noted) noted = [NSMutableSet setWithArray:@[@"id.reel_like_button", @"id.reel_comment_button",
                @"id.reel_share_button", @"id.reel_remix_button", @"id.reel_pivot_button"]];
            if (![noted containsObject:identifier]) {
                [noted addObject:identifier];
                YTKACEDebugLog(@"shorts", @"side button %@ label=%@", identifier, view.accessibilityLabel ?: @"");
            }
        }
        // Size Save by Like, Comment or Share only. Others (Sound) differ.
        BOOL reference = [identifier isEqualToString:@"id.reel_like_button"] ||
            [identifier isEqualToString:@"id.reel_comment_button"] ||
            [identifier isEqualToString:@"id.reel_share_button"];
        CGRect frame = [view convertRect:view.bounds toView:root];
        if ((reference || !metrics->valid) &&
            CGRectGetWidth(frame) > 32.0 && CGRectGetHeight(frame) > 32.0) {
            metrics->minX = CGRectGetMinX(frame);
            metrics->width = CGRectGetWidth(frame);
            metrics->height = CGRectGetHeight(frame);
            metrics->valid = YES;
        }
    }
    for (UIView *child in view.subviews) {
        YTKACECollectRailMetrics(child, root, metrics);
    }
}

static const void *YTKACEShortsSaveAssociation = &YTKACEShortsSaveAssociation;

static BOOL YTKACEShortsIsSaveButton(UIView *view,
                                     UIView *root,
                                     const YTKACERailMetrics *metrics) {
    if (view.accessibilityIdentifier.length != 0) return NO;
    if (view.tag == YTKACEShortsDownloadTag) return NO;
    // Once seen as Save it stays Save. Pausing changes its size, which
    // brought it back on top of Like.
    BOOL known = objc_getAssociatedObject(view, YTKACEShortsSaveAssociation) != nil;
    if (metrics == NULL || !metrics->valid) return known;
    CGRect frame = [view convertRect:view.bounds toView:root];
    BOOL matches = view.accessibilityLabel.length != 0 &&
        fabs(CGRectGetMinX(frame) - metrics->minX) < 6.0 &&
        fabs(CGRectGetWidth(frame) - metrics->width) < 8.0 &&
        fabs(CGRectGetHeight(frame) - metrics->height) < 14.0;
    if (matches && !known) {
        objc_setAssociatedObject(view, YTKACEShortsSaveAssociation, @YES,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    } else if (known && !matches) {
        static NSUInteger logged;
        if (logged++ < 5) {
            YTKACEDebugLog(@"shorts", @"save no longer matches frame=%@ ref x=%.0f w=%.0f h=%.0f label=%@",
                           NSStringFromCGRect(frame), metrics->minX, metrics->width,
                           metrics->height, view.accessibilityLabel ?: @"");
        }
    }
    return matches || known;
}

// Ask (YouTube's AI questions) is a newer rail button. Its identifier
// follows the others (id.reel_..._button).
static BOOL YTKACEShortsIsAskButton(NSString *identifier) {
    return YTKACEIsIdentifiedRailButton(identifier) &&
        ([identifier containsString:@"ask"] || [identifier containsString:@"chat"]);
}

static BOOL YTKACEHasChildWithIdentifier(UIView *view, NSString *identifier) {
    for (UIView *child in view.subviews) {
        if ([child.accessibilityIdentifier isEqualToString:identifier]) return YES;
    }
    return NO;
}

// Read each preference once per pass, so all siblings see the same
// settings without a defaults lookup per rule per view.
struct ShortsVisibility {
    BOOL channel, links, save, ask, compact;
    NSMutableArray<NSString *> *identifiers;
};
static ShortsVisibility ShortsVisibilityForLayout() {
    ShortsVisibility enabled = {};
    for (NSArray<NSString *> *rule in YTKACEShortsRules()) {
        NSString *key = rule.firstObject;
        if (!YTKACEFeatureEnabled(key)) continue;
        enabled.compact = YES;
        if ([key isEqualToString:@"YTKACE.Preference.Shorts.ChannelHidden"]) enabled.channel = YES;
        else if ([key isEqualToString:@"YTKACE.Preference.Shorts.LinksHidden"]) enabled.links = YES;
        else if ([key isEqualToString:@"YTKACE.Preference.Shorts.SaveHidden"]) enabled.save = YES;
        else if ([key isEqualToString:@"YTKACE.Preference.Shorts.AskHidden"]) enabled.ask = YES;
        else {
            if (!enabled.identifiers) enabled.identifiers = [NSMutableArray array];
            for (NSUInteger i = 1; i < rule.count; ++i) [enabled.identifiers addObject:rule[i]];
        }
    }
    return enabled;
}

static BOOL YTKACEShortsActionHidden(UIView *view,
                                     UIView *root,
                                     const YTKACERailMetrics *metrics, const ShortsVisibility &rules) {
    if (view.tag == YTKACEShortsDownloadTag ||
        [view.accessibilityIdentifier hasPrefix:@"YTKACE"]) {
        return NO;
    }
    NSString *identifier = view.accessibilityIdentifier.lowercaseString ?: @"";
    // Groups without an id of their own: the channel (avatar and name) and
    // the row of links under the title.
    if (rules.channel &&
        view.accessibilityIdentifier.length == 0 && YTKACEHasChildWithIdentifier(view, @"decorated-avatar-id")) {
        return YES;
    }
    if (rules.links &&
        view.accessibilityIdentifier.length == 0 && YTKACEHasChildWithIdentifier(view, @"id.reel_multi_format_link")) {
        return YES;
    }
    BOOL actionable = [view isKindOfClass:UIControl.class] ||
        view.accessibilityIdentifier.length != 0 ||
        view.accessibilityLabel.length != 0;
    if (!actionable) return NO;
    if (rules.save &&
        YTKACEShortsIsSaveButton(view, root, metrics)) {
        return YES;
    }
    if (rules.ask && YTKACEShortsIsAskButton(identifier)) {
        return YES;
    }
    if (identifier.length) {
        for (NSString *needle in rules.identifiers)
            if ([identifier containsString:needle]) return YES;
    }
    return NO;
}

static void YTKACEApplyShortsVisibilityWalk(UIView *view,
                                            UIView *root,
                                            const YTKACERailMetrics *metrics, const ShortsVisibility &rules) {
    if (IsRemixButton(view)) {
        YTKACEUpdateRemixButton(view);
    } else {
        if (objc_getAssociatedObject(view, &remixOwned))
            objc_setAssociatedObject(view, &remixOwned, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        YTKACESetShortsHidden(view, YTKACEShortsActionHidden(view, root, metrics, rules));
    }
    for (UIView *subview in view.subviews) {
        YTKACEApplyShortsVisibilityWalk(subview, root, metrics, rules);
    }
}

static BOOL YTKACEIsShortsActionIdentifier(NSString *identifier) {
    // Any rail button counts, so a new one (like Ask) moves with the others
    // when one is hidden instead of being landed on.
    return YTKACEIsIdentifiedRailButton(identifier) ||
        [identifier isEqualToString:@"id.reel_like_button"] ||
        [identifier isEqualToString:@"id.reel_comment_button"] ||
        [identifier isEqualToString:@"id.reel_share_button"] ||
        [identifier isEqualToString:@"id.reel_remix_button"] ||
        [identifier isEqualToString:@"id.reel_pivot_button"] ||
        [identifier isEqualToString:@"id.ytkace_dislike_button"];
}

static BOOL YTKACEIsShortsActionView(UIView *view, UIView *root,
                                     const YTKACERailMetrics *metrics) {
    NSString *identifier = view.accessibilityIdentifier.lowercaseString ?: @"";
    if (identifier.length != 0) {
        return YTKACEIsShortsActionIdentifier(identifier) || IsRemixButton(view);
    }
    return YTKACEShortsIsSaveButton(view, root, metrics);
}

static BOOL YTKACEActionIsFullyVisible(UIView *view, UIView *root) {
    CGRect frame = [view convertRect:view.bounds toView:root];
    return CGRectGetWidth(frame) > 20.0 &&
        CGRectGetHeight(frame) > 20.0 &&
        CGRectGetMidX(frame) > CGRectGetWidth(root.bounds) * 0.55 &&
        CGRectGetMinY(frame) >= 0.0 &&
        CGRectGetMaxY(frame) <= CGRectGetHeight(root.bounds);
}

static UIView *YTKACEShortsPlaybackOverlay(UIView *view, UIView *root) {
    for (UIView *candidate = view; candidate != nil;
         candidate = candidate.superview) {
        if ([NSStringFromClass(candidate.class)
                containsString:@"ReelWatchPlaybackOverlayView"]) {
            return candidate;
        }
        if (candidate == root) break;
    }
    CGSize full = root.bounds.size;
    for (UIView *candidate = view.superview; candidate != nil && candidate != root;
         candidate = candidate.superview) {
        CGSize size = candidate.bounds.size;
        if (size.width >= full.width * 0.9 && size.height >= full.height * 0.6) return candidate;
    }
    return nil;
}

static void YTKACECollectShortsActionsWalk(UIView *view,
                                           UIView *root,
                                           BOOL includeHidden,
                                           const YTKACERailMetrics *metrics,
                                           NSMutableArray<UIView *> *views) {
    if (view.tag != YTKACEShortsDownloadTag &&
        (includeHidden || (!view.hidden && view.alpha > 0.05)) &&
        YTKACEIsShortsActionView(view, root, metrics) &&
        YTKACEActionIsFullyVisible(view, root)) {
        [views addObject:view];
    }
    for (UIView *subview in view.subviews) {
        YTKACECollectShortsActionsWalk(subview, root, includeHidden, metrics, views);
    }
}

static void YTKACECollectShortsActions(UIView *view,
                                       UIView *root,
                                       BOOL includeHidden,
                                       NSMutableArray<UIView *> *views) {
    YTKACERailMetrics metrics = {0.0, 0.0, 0.0, NO};
    YTKACECollectRailMetrics(root, root, &metrics);
    YTKACECollectShortsActionsWalk(view, root, includeHidden, &metrics, views);
}

static BOOL YTKACEShortsHasDislikeView(NSArray<UIView *> *actions) {
    for (UIView *action in actions) {
        if (!action.hidden && [action.accessibilityIdentifier isEqualToString:@"id.ytkace_dislike_button"]) return YES;
    }
    return NO;
}

static UIView *YTKACEVisibleShortsAction(UIView *root) {
    NSMutableArray<UIView *> *actions = [NSMutableArray array];
    YTKACECollectShortsActions(root, root, NO, actions);
    NSString *expected = nil;
    if (!YTKACEFeatureEnabled(@"YTKACE.Preference.Shorts.LikeHidden")) {
        expected = @"id.reel_like_button";
    } else if (YTKACEFeatureEnabled(@"YTKACE.Preference.Shorts.DislikeCount") &&
               YTKACEShortsHasDislikeView(actions)) {
        expected = @"id.ytkace_dislike_button";
    } else if (!YTKACEFeatureEnabled(@"YTKACE.Preference.Shorts.CommentsHidden")) {
        expected = @"id.reel_comment_button";
    } else if (!YTKACEFeatureEnabled(@"YTKACE.Preference.Shorts.ShareHidden")) {
        expected = @"id.reel_share_button";
    } else if (!YTKACEFeatureEnabled(@"YTKACE.Preference.Shorts.RemixHidden")) {
        expected = @"id.reel_remix_button";
    } else if (!YTKACEFeatureEnabled(@"YTKACE.Preference.Shorts.SoundHidden")) {
        expected = @"id.reel_pivot_button";
    }
    if (expected == nil) return nil;
    for (UIView *action in actions) {
        if (YTKACEShortsPlaybackOverlay(action, root) == nil) continue;
        if ([action.accessibilityIdentifier.lowercaseString
                isEqualToString:expected]) {
            return action;
        }
    }
    return nil;
}

static UIView *YTKACEVisibleShortsPlaybackOverlay(UIView *root) {
    NSString *className = NSStringFromClass(root.class);
    if ([className containsString:@"ReelWatchPlaybackOverlayView"] &&
        root.window != nil && !root.hidden && root.alpha > 0.05 &&
        CGRectGetWidth(root.bounds) > 200.0 &&
        CGRectGetHeight(root.bounds) > 300.0) {
        return root;
    }
    for (UIView *subview in root.subviews) {
        UIView *overlay = YTKACEVisibleShortsPlaybackOverlay(subview);
        if (overlay != nil) return overlay;
    }
    return nil;
}

static UIView *YTKACECurrentShortsPlaybackOverlay(UIView *root) {
    UIView *visibleOverlay = YTKACEVisibleShortsPlaybackOverlay(root);
    if (visibleOverlay != nil) return visibleOverlay;
    NSMutableArray<UIView *> *actions = [NSMutableArray array];
    YTKACECollectShortsActions(root, root, YES, actions);
    for (UIView *action in actions) {
        UIView *overlay = YTKACEShortsPlaybackOverlay(action, root);
        if (overlay != nil) return overlay;
    }
    return nil;
}

// The rail of one Short: its playback overlay, or the root if none is found.
static UIView *YTKACEShortsRailGroup(UIView *action, UIView *root) {
    return YTKACEShortsPlaybackOverlay(action, root) ?: root;
}

// Read the pre-compaction geometry without resetting the transform of
// every visible button on every component layout. Keep groups page-local.
struct YTKACERailItem {
    UIView *button;
    UIView *group;
    CGFloat y;
    BOOL gap;
};

static CGRect RailNaturalFrame(UIView *button, UIView *group) {
    CGRect frame = [button convertRect:button.bounds toView:group];
    NSValue *saved = objc_getAssociatedObject(button, YTKACEShortsRailTransformAssociation);
    if (!saved || !button.superview) return frame;
    CGAffineTransform base = saved.CGAffineTransformValue, current = button.transform;
    if (CGAffineTransformEqualToTransform(base, current)) return frame;
    // Convert only the local translation. This also works when the page
    // itself is scaled or translated during a transition.
    CGPoint shift = CGPointMake(current.tx - base.tx, current.ty - base.ty);
    CGPoint start = [button.superview convertPoint:CGPointZero toView:group];
    CGPoint end = [button.superview convertPoint:shift toView:group];
    return CGRectOffset(frame, start.x - end.x, start.y - end.y);
}

static void YTKACECollectRailWalk(UIView *view, UIView *root, const YTKACERailMetrics *metrics,
                                  std::vector<YTKACERailItem> &items) {
    if (view.tag != YTKACEShortsDownloadTag &&
        YTKACEIsShortsActionView(view, root, metrics) &&
        ![view.accessibilityIdentifier.lowercaseString containsString:@"more"]) {
        UIView *group = YTKACEShortsRailGroup(view, root);
        CGRect frame = RailNaturalFrame(view, group);
        if (CGRectGetWidth(frame) > 20.0 && CGRectGetHeight(frame) > 20.0 &&
            CGRectGetMidX(frame) > CGRectGetWidth(group.bounds) * 0.55 &&
            CGRectGetMidY(frame) >= 0.0 && CGRectGetMidY(frame) <= CGRectGetHeight(group.bounds)) {
            BOOL gap = view.hidden && (objc_getAssociatedObject(view, YTKACEShortsHiddenAssociation) ||
                                       objc_getAssociatedObject(view, &remixOwned));
            items.push_back({view, group, CGRectGetMinY(frame), gap});
        }
    }
    for (UIView *child in view.subviews) YTKACECollectRailWalk(child, root, metrics, items);
}

static void YTKACECompactShortsRail(UIView *root, const YTKACERailMetrics *metrics, BOOL compact) {
    std::vector<YTKACERailItem> actions;
    YTKACECollectRailWalk(root, root, metrics, actions);
    static NSString *lastRailLog;
    static NSUInteger railLogs;
    NSMutableString *railLog = compact && railLogs < 40 && YTKACEDebugLogsEnabled()
        ? [NSMutableString string] : nil;
    for (const auto &item : actions) {
        UIView *action = item.button;
        NSValue *saved = objc_getAssociatedObject(action, YTKACEShortsRailTransformAssociation);
        if (!compact && !saved) continue;
        CGAffineTransform base = saved ? saved.CGAffineTransformValue : action.transform;
        if (compact && !saved) {
            objc_setAssociatedObject(action, YTKACEShortsRailTransformAssociation,
                [NSValue valueWithCGAffineTransform:base], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        } else if (!compact) {
            objc_setAssociatedObject(action, YTKACEShortsRailTransformAssociation, nil,
                                     OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        CGFloat offset = 0;
        if (compact && !action.hidden) {
            for (const auto &other : actions)
                if (other.gap && other.group == item.group && other.y > item.y) offset += 64;
        }
        CGAffineTransform target = CGAffineTransformTranslate(base, 0, offset);
        if (!CGAffineTransformEqualToTransform(action.transform, target)) action.transform = target;
        if (railLog) [railLog appendFormat:@" %@%@@%.0f+%.0f",
            action.accessibilityIdentifier.length ? [action.accessibilityIdentifier stringByReplacingOccurrencesOfString:@"id.reel_" withString:@""] : @"save",
            action.hidden ? @"(h)" : @"", item.y, offset];
    }
    if (railLog.length && ![railLog isEqualToString:lastRailLog]) {
        ++railLogs;
        lastRailLog = [railLog copy];
        YTKACEDebugLog(@"shorts", @"rail%@", railLog);
    }
}

static void ArrangeRail(UIView *root) {
    if (!root || !root.window || root.bounds.size.width < 120) return;
    static BOOL arranging;
    if (arranging) return;
    arranging = YES;
    [UIView performWithoutAnimation:^{
        YTKACERailMetrics metrics = {0.0, 0.0, 0.0, NO};
        YTKACECollectRailMetrics(root, root, &metrics);
        const auto rules = layout_work::settings<ShortsVisibilityForLayout>();
        YTKACEApplyShortsVisibilityWalk(root, root, &metrics, rules);
        YTKACECompactShortsRail(root, &metrics, rules.compact);
    }];
    arranging = NO;
}

// Called only for a channel dock arrival, never for a whole feed. The
// incoming overlay can still be fading in; use the same visibility rules
// as its own layout instead of applying a second translation.
extern "C" void YTKACEPrepareChannelRail(UIView *cell) {
    if (!cell.window || cell.hidden) return;
    NSMutableArray<UIView *> *queue = [NSMutableArray arrayWithObject:cell];
    for (NSUInteger i = 0; i < queue.count; ++i) {
        UIView *v = queue[i];
        if (v.hidden) continue;
        if ([v isKindOfClass:NSClassFromString(@"YTReelWatchPlaybackOverlayView")]) {
            ArrangeRail(v);
            return;
        }
        for (UIView *child in v.subviews) {
            if (queue.count >= 80) break;
            [queue addObject:child];
        }
    }
}

static void YTKACEPositionShortsDownload(UIView *host,
                                         UIView *action,
                                         UIButton *download) {
    NSArray<NSLayoutConstraint *> *constraints = objc_getAssociatedObject(
        download, YTKACEShortsDownloadConstraintsAssociation);
    NSInteger position = [NSUserDefaults.standardUserDefaults
        integerForKey:@"YTKACE.Preference.Shorts.DownloadPosition"];
    BOOL legacyHost = [NSStringFromClass(host.class) containsString:@"ReelWatchPlaybackOverlayView"];
    if (position == 0 && !legacyHost) {
        if (constraints.count != 0) [NSLayoutConstraint deactivateConstraints:constraints];
        download.translatesAutoresizingMaskIntoConstraints = YES;
        UIEdgeInsets safe = host.safeAreaInsets;
        download.frame = CGRectMake(round(CGRectGetWidth(host.bounds) - safe.right - 12.0 - 36.0),
                                    round(safe.top + 65.0), 36.0, 36.0);
        download.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleBottomMargin;
        return;
    }
    if (position == 0) {
        if (download.translatesAutoresizingMaskIntoConstraints) {
            download.translatesAutoresizingMaskIntoConstraints = NO;
        }
        if (constraints == nil) {
            constraints = @[
                [download.widthAnchor constraintEqualToConstant:36.0],
                [download.heightAnchor constraintEqualToConstant:36.0],
                [download.trailingAnchor constraintEqualToAnchor:
                    host.safeAreaLayoutGuide.trailingAnchor constant:-12.0],
                [download.topAnchor constraintEqualToAnchor:
                    host.safeAreaLayoutGuide.topAnchor constant:65.0]
            ];
            objc_setAssociatedObject(download,
                YTKACEShortsDownloadConstraintsAssociation,
                constraints, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        [NSLayoutConstraint activateConstraints:constraints];
        [host layoutIfNeeded];
        return;
    }

    if (constraints.count != 0) {
        [NSLayoutConstraint deactivateConstraints:constraints];
    }
    download.translatesAutoresizingMaskIntoConstraints = YES;
    CGFloat centerX = CGRectGetWidth(host.bounds) - 32.0;
    CGFloat top = host.safeAreaInsets.top + 65.0;
    if (action == nil && !CGRectIsEmpty(download.frame) &&
        CGRectGetWidth(download.frame) >= 35.0) {
        return;
    }
    if (action != nil) {
        CGRect frame = [action convertRect:action.bounds toView:host];
        centerX = CGRectGetMidX(frame);
        top = CGRectGetMinY(frame) - 48.0;
    }
    top = MAX(host.safeAreaInsets.top + 52.0, top);
    download.frame = CGRectMake(round(centerX - 18.0), round(top), 36.0, 36.0);
    if (action != nil) {
        // Switching tabs resizes the Shorts container, and YouTube moves the
        // rail after this layout pass without running it again, which left
        // Download where Like used to be. Place it again once things settle.
        __weak UIView *weakHost = host;
        __weak UIView *weakAction = action;
        __weak UIButton *weakDownload = download;
        for (NSNumber *delay in @[@0.05, @0.4]) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay.doubleValue * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{
                UIView *h = weakHost;
                UIView *a = weakAction;
                UIButton *d = weakDownload;
                if (h == nil || a == nil || d == nil || d.superview != h || a.window == nil) return;
                CGRect frame = [a convertRect:a.bounds toView:h];
                CGFloat settledTop = MAX(h.safeAreaInsets.top + 52.0, CGRectGetMinY(frame) - 48.0);
                CGRect settled = CGRectMake(round(CGRectGetMidX(frame) - 18.0), round(settledTop), 36.0, 36.0);
                if (!CGRectEqualToRect(settled, d.frame)) d.frame = settled;
            });
        }
    }
    download.autoresizingMask =
        UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleTopMargin;
}

static NSString *YTKACEShortsHookKey(Class cls, SEL selector) {
    return [NSString stringWithFormat:@"%@|%@", NSStringFromClass(cls),
                                      NSStringFromSelector(selector)];
}

static IMP YTKACEShortsOriginal(id receiver, SEL selector,
                                NSUInteger ordinal) {
    NSUInteger candidate = 0;
    for (Class cls = object_getClass(receiver); cls != Nil;
         cls = class_getSuperclass(cls)) {
        IMP original = (IMP)[YTKACEShortsOriginals[
            YTKACEShortsHookKey(cls, selector)] pointerValue];
        if (original != NULL &&
            original != (IMP)YTKACEReelLayout &&
            original != (IMP)YTKACEReelOverlayLayout &&
            original != (IMP)YTKACEShortsControllerLayout &&
            original != (IMP)YTKACEPausedLayout &&
            original != (IMP)YTKACEInteractiveStickerLayout) {
            if (candidate == ordinal) {
                return original;
            }
            candidate++;
        }
    }
    return NULL;
}

static void YTKACEInvokeShortsOriginal(id receiver, SEL selector) {
    NSMutableDictionary *threadState = NSThread.currentThread.threadDictionary;
    NSString *depthKey = [NSString stringWithFormat:
        @"YTKACE.Shorts.%p.%@", receiver, NSStringFromSelector(selector)];
    NSUInteger depth = [threadState[depthKey] unsignedIntegerValue];
    IMP original = YTKACEShortsOriginal(receiver, selector, depth);
    if (original == NULL) return;

    threadState[depthKey] = @(depth + 1);
    @try {
        ((void (*)(id, SEL))original)(receiver, selector);
    } @finally {
        if (depth == 0) {
            [threadState removeObjectForKey:depthKey];
        } else {
            threadState[depthKey] = @(depth);
        }
    }
}

static Method YTKACEShortsDirectMethod(Class cls, SEL selector) {
    if (cls == Nil) return NULL;
    unsigned int count = 0;
    Method *methods = class_copyMethodList(cls, &count);
    Method result = NULL;
    for (unsigned int index = 0; index < count; index++) {
        if (method_getName(methods[index]) == selector) {
            result = methods[index];
            break;
        }
    }
    free(methods);
    return result;
}

static BOOL YTKACEShortsIsReplacement(IMP implementation) {
    return implementation == (IMP)YTKACEReelLayout ||
        implementation == (IMP)YTKACEReelOverlayLayout ||
        implementation == (IMP)YTKACEShortsControllerLayout ||
        implementation == (IMP)YTKACEPausedLayout ||
        implementation == (IMP)YTKACEInteractiveStickerLayout;
}

static id YTKACEShortsObject(id receiver, NSString *name) {
    SEL selector = NSSelectorFromString(name);
    return [receiver respondsToSelector:selector]
        ? ((id (*)(id, SEL))objc_msgSend)(receiver, selector) : nil;
}

static id YTKACEShortsResponseFromObject(id object,
                                         NSHashTable *visited,
                                         NSUInteger depth) {
    if (object == nil || depth > 7 || [visited containsObject:object]) {
        return nil;
    }
    [visited addObject:object];
    id response = YTKACEShortsObject(object, @"contentPlayerResponse") ?:
        YTKACEShortsObject(object, @"playerResponse");
    if (response != nil) {
        return response;
    }
    for (NSString *name in @[@"_youtubeiOSPlayerViewController", @"parentResponder",
                              @"parentViewController", @"eventsDelegate",
                              @"playbackController", @"activeVideoPlayerOverlay"]) {
        id related = YTKACEShortsObject(object, name);
        response = YTKACEShortsResponseFromObject(related, visited, depth + 1);
        if (response != nil) {
            return response;
        }
    }
    if ([object isKindOfClass:UIResponder.class]) {
        return YTKACEShortsResponseFromObject(
            ((UIResponder *)object).nextResponder, visited, depth + 1);
    }
    return nil;
}

static NSMutableDictionary<NSString *, NSNumber *> *YTKACEShortsBarrenClasses;

static id YTKACEShortsPlayerResponseFromObject(id object) {
    if (object == nil) return nil;
    NSString *name = NSStringFromClass([object class]);
    if (YTKACEShortsBarrenClasses == nil) {
        YTKACEShortsBarrenClasses = [NSMutableDictionary dictionary];
    }
    if (YTKACEShortsBarrenClasses[name].integerValue >= 3) return nil;

    NSHashTable *visited = [NSHashTable hashTableWithOptions:
        NSPointerFunctionsObjectPointerPersonality];
    id result = YTKACEShortsResponseFromObject(object, visited, 0);
    if (result != nil) {
        [YTKACEShortsBarrenClasses removeObjectForKey:name];
    } else {
        YTKACEShortsBarrenClasses[name] =
            @(YTKACEShortsBarrenClasses[name].integerValue + 1);
    }
    return result;
}

@interface YTKACEShortsDownloadTarget : NSObject
+ (instancetype)sharedTarget;
- (void)downloadTapped:(UIButton *)sender;
@end

@implementation YTKACEShortsDownloadTarget
+ (instancetype)sharedTarget {
    static YTKACEShortsDownloadTarget *target;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{ target = [YTKACEShortsDownloadTarget new]; });
    return target;
}
- (void)downloadTapped:(UIButton *)sender {
    [YTKACEShortsBarrenClasses removeAllObjects];
    id fromView = YTKACEShortsPlayerResponseFromObject(sender);
    id response = fromView ?: YTKACELatestShortsPlayerResponse;
    YTKACEDownloadCoordinator.sharedCoordinator.playerResponse = response;
    [YTKACEDownloadCoordinator.sharedCoordinator
        showShortsDownloadMenuFromView:sender];
}
@end

static double YTKACEShortsDouble(id receiver, NSArray<NSString *> *names) {
    for (NSString *name in names) {
        SEL selector = NSSelectorFromString(name);
        if ([receiver respondsToSelector:selector]) {
            return ((double (*)(id, SEL))objc_msgSend)(receiver, selector);
        }
    }
    return 0.0;
}

static id YTKACEShortsParent(id receiver) {
    SEL selector = NSSelectorFromString(@"parentViewController");
    return [receiver respondsToSelector:selector]
        ? ((id (*)(id, SEL))objc_msgSend)(receiver, selector)
        : nil;
}

static id YTKACEFindShortsController(id receiver) {
    id current = receiver;
    for (NSInteger index = 0; current != nil && index < 10; index++) {
        NSString *name = NSStringFromClass([current class]).lowercaseString;
        if ([name containsString:@"shorts"] || [name containsString:@"reel"]) {
            return current;
        }
        id parent = YTKACEShortsParent(current);
        if (parent != nil && parent != current) {
            current = parent;
        } else if ([current isKindOfClass:UIResponder.class]) {
            current = ((UIResponder *)current).nextResponder;
        } else {
            break;
        }
    }
    return nil;
}

static BOOL YTKACEAdvanceShort(id controller, id sender) {
    for (NSString *name in @[
        @"reelContentViewRequestsAdvanceToNextVideo:",
        @"advanceToNextVideo:",
        @"advanceToNextVideo",
        @"scrollToNextVideo"
    ]) {
        SEL selector = NSSelectorFromString(name);
        Method method = class_getInstanceMethod([controller class], selector);
        if (method == NULL) {
            continue;
        }
        if (method_getNumberOfArguments(method) == 3) {
            ((void (*)(id, SEL, id))objc_msgSend)(controller, selector, sender);
        } else {
            ((void (*)(id, SEL))objc_msgSend)(controller, selector);
        }
        return YES;
    }
    SEL reelAdvance = NSSelectorFromString(@"advanceToNextReelWithTransitionType:");
    id current = controller;
    for (NSInteger depth = 0; current != nil && depth < 8; depth++) {
        Method method = class_getInstanceMethod([current class], reelAdvance);
        if (method != NULL) {
            char type[8] = {0};
            method_getArgumentType(method, 2, type, sizeof(type));
            if (strchr("qQiIlL", type[0]) != NULL && type[1] == 0) {
                ((void (*)(id, SEL, long long))objc_msgSend)(current, reelAdvance, 0);
                return YES;
            }
        }
        id parent = YTKACEShortsParent(current);
        current = parent != nil && parent != current ? parent
            : ([current isKindOfClass:UIResponder.class] ? ((UIResponder *)current).nextResponder : nil);
    }
    UIView *view = [controller isKindOfClass:UIViewController.class] ? ((UIViewController *)controller).view : nil;
    for (UIView *candidate = view.superview; candidate != nil; candidate = candidate.superview) {
        if (![candidate isKindOfClass:UIScrollView.class]) continue;
        UIScrollView *pager = (UIScrollView *)candidate;
        CGFloat page = CGRectGetHeight(pager.bounds);
        if (page < 100.0 || page < CGRectGetHeight(view.bounds) * 0.9) continue;
        CGFloat next = round(pager.contentOffset.y / page) * page + page;
        if (next > pager.contentSize.height - page + 1.0) break;
        [pager setContentOffset:CGPointMake(pager.contentOffset.x, next) animated:YES];
        return YES;
    }
    return NO;
}

static BOOL YTKACEHasNativeReelTrack(UIView *overlay) {
    UIView *root = [overlay isKindOfClass:NSClassFromString(@"YTReelContainerView")]
        ? overlay : (overlay.superview ?: overlay);
    CGRect area = [overlay convertRect:overlay.bounds toView:root];
    CGFloat minWidth = CGRectGetWidth(area) * 0.65;
    // Native controls can be siblings of the overlay or layer-backed.
    NSMutableArray<CALayer *> *stack = [NSMutableArray arrayWithObject:root.layer];
    CALayer *ours = objc_getAssociatedObject(overlay, YTKACEShortsTrackAssociation);
    for (NSUInteger n = 0; stack.count != 0 && n < 180; n++) {
        CALayer *layer = stack.lastObject;
        [stack removeLastObject];
        if (layer == ours || layer.hidden || layer.opacity < 0.01f) continue;
        if (CGRectGetWidth(layer.bounds) >= minWidth && CGRectGetHeight(layer.bounds) <= 70.0) {
            CGRect rect = [layer convertRect:layer.bounds toLayer:root.layer];
            if (CGRectGetHeight(rect) > 0.0 && CGRectIntersectsRect(rect, CGRectInset(area, 0, -6.0)) &&
                CGRectGetMaxY(rect) >= CGRectGetMaxY(area) - 52.0) {
                NSString *name = NSStringFromClass([layer.delegate class]).lowercaseString;
                if (CGRectGetHeight(rect) <= 6.0 || [name containsString:@"progress"] ||
                    [name containsString:@"scrub"] || [name containsString:@"seekbar"] ||
                    [name containsString:@"playerbar"]) return YES;
            }
        }
        if (layer.sublayers.count) [stack addObjectsFromArray:layer.sublayers];
    }
    return NO;
}

// The native "Remove Progress Bar" option also suppresses the legacy fallback.
static BOOL YTKACEShortsFallbackEnabled(void) {
    return YTKACEFeatureEnabled(@"shortsProgress") &&
        !YTKACEFeatureEnabled(@"YTKACE.Preference.Shorts.ProgressHidden");
}

static void YTKACEUpdateShortsProgress(void) {
    UIView *view = YTKACEShortsProgressHost;
    if (view == nil) return;
    CALayer *track = objc_getAssociatedObject(view, YTKACEShortsTrackAssociation);
    CALayer *fill = objc_getAssociatedObject(view, YTKACEShortsFillAssociation);
    CGFloat width = CGRectGetWidth(view.bounds);
    CGFloat ratio = YTKACELastShortsDuration > 0.0
        ? (CGFloat)MIN(1.0, MAX(0.0, YTKACELastShortsTime / YTKACELastShortsDuration)) : 0.0;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    track.hidden = view.window == nil || !YTKACEShortsFallbackEnabled();
    if (!track.hidden) {
        CGFloat endY = CGRectGetMaxY(view.bounds);
        UIWindow *window = view.window;
        if (window && YTKACEFeatureEnabled(YTKACEOLEDKey)) {
            CGFloat raw = CGRectGetMaxY([view convertRect:view.bounds toView:window]);
            endY -= raw - shorts_backdrop::bottomEdge(window.bounds.size.width,
                window.bounds.size.height, window.safeAreaInsets.bottom, raw);
        }
        track.frame = CGRectMake(CGRectGetMinX(view.bounds), endY - 3.0, width, 3.0);
        fill.frame = CGRectMake(0.0, 0.0, width * ratio, 3.0);
        YTKACEStyleProgressLayer(fill, width);
    }
    [CATransaction commit];
}

extern "C" void YTKACEObserveShortsTrack(UIView *track);
static void YTKACEConfigureReelProgress(UIView *overlay) {
    UIWindow *window = overlay.window;
    CALayer *track = objc_getAssociatedObject(overlay, YTKACEShortsTrackAssociation);
    track.hidden = YES;
    if (overlay == YTKACEShortsProgressHost) YTKACEShortsProgressHost = nil;
    if (!window || overlay.hidden || overlay.alpha < 0.05 || !YTKACEShortsFallbackEnabled()) return;
    CGRect rect = [overlay convertRect:overlay.bounds toView:window];
    // Exclude preloaded pages and fullscreen hosts ending behind the tab bar.
    if (!CGRectContainsPoint(rect, CGPointMake(CGRectGetMidX(window.bounds), CGRectGetMidY(window.bounds))) ||
        CGRectGetMaxY(rect) > CGRectGetMaxY(window.bounds) - MAX(24.0, window.safeAreaInsets.bottom)) return;
    for (UIView *parent = overlay.superview; parent; parent = parent.superview) {
        if (parent.hidden || parent.alpha < 0.05 ||
            [parent isKindOfClass:NSClassFromString(@"YTReelContainerView")]) return;
    }
    if (YTKACEHasNativeReelTrack(overlay)) return;
    if (track == nil) {
        track = [CALayer layer];
        track.backgroundColor = [UIColor colorWithWhite:0.45 alpha:0.55].CGColor;
        CALayer *fill = [CALayer layer];
        fill.backgroundColor = UIColor.redColor.CGColor;
        [track addSublayer:fill];
        [overlay.layer addSublayer:track];
        objc_setAssociatedObject(overlay, YTKACEShortsTrackAssociation, track, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(overlay, YTKACEShortsFillAssociation, fill, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    UIView *previousHost = YTKACEShortsProgressHost;
    if (previousHost != nil) {
        CALayer *previous = objc_getAssociatedObject(previousHost, YTKACEShortsTrackAssociation);
        previous.hidden = YES;
    }
    YTKACEShortsProgressHost = overlay;
    YTKACEObserveShortsTrack(overlay);
    YTKACEUpdateShortsProgress();
}

@interface YTKACEShortsPinchTarget : NSObject <UIGestureRecognizerDelegate>
@end

@implementation YTKACEShortsPinchTarget
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gesture shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)other {
    if ([other isKindOfClass:UIPinchGestureRecognizer.class]) return NO;
    if ([other.view isKindOfClass:UIScrollView.class] &&
        other == ((UIScrollView *)other.view).panGestureRecognizer) return NO;
    return YES;
}

- (void)stopPagerUnder:(UIView *)view {
    UIScrollView *pager = nil;
    for (UIView *candidate = view.superview; candidate != nil; candidate = candidate.superview) {
        if ([candidate isKindOfClass:UIScrollView.class]) {
            pager = (UIScrollView *)candidate;
            break;
        }
    }
    if (pager == nil) return;
    CGFloat page = CGRectGetHeight(pager.bounds);
    CGPoint offset = pager.contentOffset;
    pager.panGestureRecognizer.enabled = NO;
    pager.panGestureRecognizer.enabled = YES;
    if (page > 1.0) {
        CGFloat snapped = round(offset.y / page) * page;
        if (fabs(snapped - offset.y) > 0.5) [pager setContentOffset:CGPointMake(offset.x, snapped) animated:YES];
    }
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gesture shouldBeRequiredToFailByGestureRecognizer:(UIGestureRecognizer *)other {
    if (![other isKindOfClass:UIPinchGestureRecognizer.class] || other == gesture) return NO;
    return YES;
}

- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)gesture {
    return YTKACEFeatureEnabled(@"YTKACE.Preference.Shorts.PinchFullscreen");
}

- (void)pinched:(UIPinchGestureRecognizer *)pinch {
    if (pinch.state == UIGestureRecognizerStateBegan) {
        [self stopPagerUnder:pinch.view];
        return;
    }
    if (pinch.state != UIGestureRecognizerStateEnded) return;
    BOOL active = YTKACEShortsNewFullscreenActive();
    if (pinch.scale > 1.0 && !active) {
        YTKACESetShortsNewFullscreen(pinch.view, YES);
    } else if (pinch.scale < 1.0 && active) {
        YTKACESetShortsNewFullscreen(pinch.view, NO);
    }
}
@end

static const void *YTKACEShortsPinchAssociation = &YTKACEShortsPinchAssociation;
static const void *YTKACEShortsRetryAssociation = &YTKACEShortsRetryAssociation;
static void YTKACEConfigureReelView(UIView *receiver, BOOL showDownload);
static IMP OriginalReelElementLayout;

// The Shorts top bar is its own element, so the Top Bar toggles for
// Messages and Search are applied here too. The buttons have no ids and
// localized labels, so they're matched by icon name.
extern "C" NSString *YTKACEElementIconName(UIView *view);
extern "C" void YTKACEEnsureElementIconNames(void);

static UIView *YTKACEShortsTopBar(UIView *view, NSUInteger depth) {
    if ([view.accessibilityIdentifier isEqualToString:@"eml.top_bar"]) return view;
    if (depth >= 4) return nil;
    for (UIView *child in view.subviews) {
        UIView *bar = YTKACEShortsTopBar(child, depth + 1);
        if (bar != nil) return bar;
    }
    return nil;
}

static NSString *YTKACEShortsTopBarHideKey(UIView *icon) {
    // The icon's name is on whichever node loaded the image, so look
    // through the whole slot.
    NSMutableArray *stack = [NSMutableArray arrayWithObject:icon];
    while (stack.count) {
        UIView *view = stack.lastObject;
        [stack removeLastObject];
        if ([view.accessibilityIdentifier isEqualToString:@"id.reel_more_button"]) return @"YTKACE.Preference.Shorts.MoreHidden";
        NSString *name = YTKACEElementIconName(view).lastPathComponent.lowercaseString;
        if ([name hasPrefix:@"bubble_stack"]) return @"YTKACE.Preference.Navigation.MessagesHidden";
        if ([name containsString:@"search"]) return @"YTKACE.Preference.Navigation.SearchHidden";
        [stack addObjectsFromArray:view.subviews];
    }
    return nil;
}

static NSInteger const YTKACEShortsSpeedTag = 0x59544B53;
static NSString *const YTKACEShortsSpeedButtonKey = @"YTKACE.Preference.Shorts.SpeedButton";

@interface YTKACEShortsSpeedTarget : NSObject
+ (instancetype)sharedTarget;
- (void)speedTapped:(UIButton *)sender;
@end

@implementation YTKACEShortsSpeedTarget
+ (instancetype)sharedTarget {
    static YTKACEShortsSpeedTarget *target;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{ target = [YTKACEShortsSpeedTarget new]; });
    return target;
}

- (void)speedTapped:(UIButton *)sender {
    YTKACEOpenShortsSpeedSheet(sender);
}
@end

// Speed button left of the top bar icons, opening the same speed sheet as
// the menu.
static void YTKACEPlaceShortsSpeedButton(UIView *bar, NSArray<UIView *> *icons, NSSet<UIView *> *removed) {
    UIButton *button = nil;
    for (UIView *child in bar.subviews) {
        if (child.tag == YTKACEShortsSpeedTag && [child isKindOfClass:UIButton.class]) button = (UIButton *)child;
    }
    NSMutableArray<UIView *> *visible = [NSMutableArray array];
    for (UIView *icon in icons) {
        if (![removed containsObject:icon] && !icon.hidden) [visible addObject:icon];
    }
    if (!YTKACEFeatureEnabled(YTKACEShortsSpeedButtonKey) || visible.count == 0) {
        button.hidden = YES;
        return;
    }
    if (button == nil) {
        button = [UIButton buttonWithType:UIButtonTypeSystem];
        button.tag = YTKACEShortsSpeedTag;
        button.accessibilityLabel = YTKACELocalized(@"Playback Speed");
        button.tintColor = UIColor.whiteColor;
        UIImage *image = [UIImage systemImageNamed:@"gauge.with.dots.needle.67percent"] ?:
            [UIImage systemImageNamed:@"speedometer"];
        [button setImage:image forState:UIControlStateNormal];
        [button setPreferredSymbolConfiguration:
            [UIImageSymbolConfiguration configurationWithPointSize:20.0 weight:UIImageSymbolWeightMedium]
                                forImageInState:UIControlStateNormal];
        button.layer.shadowColor = UIColor.blackColor.CGColor;
        button.layer.shadowOpacity = 0.4;
        button.layer.shadowRadius = 3.0;
        button.layer.shadowOffset = CGSizeMake(0.0, 1.0);
        [button addTarget:YTKACEShortsSpeedTarget.sharedTarget action:@selector(speedTapped:)
         forControlEvents:UIControlEventTouchUpInside];
        [bar addSubview:button];
    }
    UIView *first = visible.firstObject;
    CGFloat spacing = visible.count >= 2
        ? (CGRectGetMidX(visible[1].frame) - CGRectGetMidX(first.frame)) : CGRectGetWidth(first.bounds) + 8.0;
    if (spacing < CGRectGetWidth(first.bounds)) spacing = CGRectGetWidth(first.bounds) + 8.0;
    CGRect frame = first.frame;
    frame = CGRectOffset(frame, first.transform.tx - spacing, 0.0);
    button.hidden = frame.origin.x < 0.0;
    button.frame = frame;
    [bar bringSubviewToFront:button];
}

static NSString *const YTKACEShortsTopTitleKey = @"YTKACE.Preference.Shorts.TopTitleHidden";
static NSString *const YTKACEShortsTopAskKey = @"YTKACE.Preference.Shorts.TopAskHidden";
static NSString *const YTKACEShortsTopMuteKey = @"YTKACE.Preference.Shorts.TopMuteHidden";

// Every piece of the Shorts top bar with its icon name and label, once per new layout.
static void YTKACELogShortsTopBar(UIView *bar) {
    YTKACEEnsureElementIconNames();
    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    for (UIView *child in bar.subviews) {
        NSMutableArray<NSString *> *names = [NSMutableArray array];
        NSMutableArray *stack = [NSMutableArray arrayWithObject:child];
        while (stack.count && names.count < 12) {
            UIView *view = stack.lastObject;
            [stack removeLastObject];
            NSString *name = YTKACEElementIconName(view).lastPathComponent;
            if (name.length) [names addObject:name];
            if (view.accessibilityIdentifier.length) [names addObject:[@"id:" stringByAppendingString:view.accessibilityIdentifier]];
            if (view.accessibilityLabel.length) [names addObject:[@"label:" stringByAppendingString:view.accessibilityLabel]];
            if ([view respondsToSelector:@selector(elementRenderer)]) {
                id renderer = ((id (*)(id, SEL))objc_msgSend)(view, @selector(elementRenderer));
                NSData *data = [renderer respondsToSelector:@selector(data)]
                    ? ((NSData *(*)(id, SEL))objc_msgSend)(renderer, @selector(data)) : nil;
                // Readable runs of 6+ characters in the element's data.
                NSMutableArray<NSString *> *runs = [NSMutableArray array];
                const uint8_t *bytes = (const uint8_t *)data.bytes;
                NSUInteger start = 0;
                for (NSUInteger i = 0; i <= data.length && runs.count < 12; i++) {
                    BOOL printable = i < data.length && bytes[i] >= 0x20 && bytes[i] < 0x7f;
                    if (printable) continue;
                    if (i - start >= 6) [runs addObject:[[NSString alloc] initWithBytes:bytes + start length:MIN(i - start, 40) encoding:NSASCIIStringEncoding] ?: @""];
                    start = i + 1;
                }
                if (runs.count) [names addObject:[NSString stringWithFormat:@"data:{%@}", [runs componentsJoinedByString:@";"]]];
            }
            [stack addObjectsFromArray:view.subviews];
        }
        [parts addObject:[NSString stringWithFormat:@"%@ %.0f,%.0f %.0fx%.0f [%@]", NSStringFromClass(child.class),
            child.frame.origin.x, child.frame.origin.y, child.bounds.size.width, child.bounds.size.height,
            [names componentsJoinedByString:@" "]]];
    }
    static NSString *last;
    NSString *line = [parts componentsJoinedByString:@" | "];
    if ([line isEqualToString:last]) return;
    last = line;
    YTKACEDebugLog(@"shorts-top", @"%@", line);
}

// A paused Short can mount the Lens control outside the element renderer.
// Track only the compact button. The surrounding pause surface must still
// receive taps. Keep its original state for reuse and for switching off.
static char lensPending, lensLastTrace;
static NSHashTable<UIView *> *lensButtons;
static NSHashTable<UIView *> *lensRenderers;

static BOOL LensRendererInRoot(UIView *root) {
    for (UIView *renderer in lensRenderers.allObjects) {
        if (renderer.window == root.window && [renderer isDescendantOfView:root]) return YES;
    }
    return NO;
}

// Match the wrapper as well as the painted layers so the invisible
// control cannot continue intercepting taps. Do not hide the pause surface.
static BOOL LensNeonStack(UIView *wrapper) {
    if (![NSStringFromClass(wrapper.class) isEqualToString:@"_ASDisplayView"]) return NO;
    for (UIView *neon in wrapper.subviews) {
        if (![neon isKindOfClass:NSClassFromString(@"YTNeonView")] ||
            !CGSizeEqualToSize(neon.bounds.size, wrapper.bounds.size)) continue;
        for (UIView *metal in neon.subviews) {
            if ([metal isKindOfClass:NSClassFromString(@"YTNeonMetalView")] &&
                CGSizeEqualToSize(metal.bounds.size, neon.bounds.size)) return YES;
        }
    }
    return NO;
}

static void SetLensButton(UIView *button, BOOL hide) {
    NSNumber *old = objc_getAssociatedObject(button, &lensOwned);
    if (hide) {
        if (!old) {
            if (button.hidden) return;
            if (!lensButtons) lensButtons = [NSHashTable weakObjectsHashTable];
            [lensButtons addObject:button];
            objc_setAssociatedObject(button, &lensOwned, @(button.userInteractionEnabled),
                                     OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        if (button.userInteractionEnabled) button.userInteractionEnabled = NO;
        if (!button.hidden) {
            // Our own hide must not overwrite the visibility requested by YouTube.
            NSNumber *native = objc_getAssociatedObject(button, &lensNativeHidden);
            button.hidden = YES;
            objc_setAssociatedObject(button, &lensNativeHidden, native, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    } else if (old) {
        objc_setAssociatedObject(button, &lensOwned, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [lensButtons removeObject:button];
        button.userInteractionEnabled = old.boolValue;
        NSNumber *native = objc_getAssociatedObject(button, &lensNativeHidden);
        objc_setAssociatedObject(button, &lensNativeHidden, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(button, &lensStack, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(button, &lensExit, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        button.hidden = native.boolValue;
    }
}

static UIView *LensRoot(UIView *source) {
    UIView *root = nil;
    for (UIView *v = source; v && ![v isKindOfClass:UIWindow.class]; v = v.superview) {
        if ([v isKindOfClass:NSClassFromString(@"YTReelContainerView")]) { root = v; break; }
        if (!root && v.bounds.size.height >= 240 && v.bounds.size.width >= 240 &&
            [NSStringFromClass(v.class) containsString:@"Reel"]) root = v;
    }
    return root;
}

static UIView *LensNeonChild(UIView *button) {
    for (UIView *child in button.subviews)
        if ([child isKindOfClass:NSClassFromString(@"YTNeonView")]) return child;
    return nil;
}

// Retain the exact wrapper through the exit animation, even when alpha
// reaches zero or the renderer is removed before the last visible frame.
static BOOL HoldLensExit(UIView *button) {
    NSObject *stack = objc_getAssociatedObject(button, &lensStack);
    UIView *neon = LensNeonChild(button);
    BOOL same = neon && stack && objc_getAssociatedObject(neon, &lensStack) == stack;
    NSNumber *start = objc_getAssociatedObject(button, &lensExit);
    CFTimeInterval now = CACurrentMediaTime();
    if (!paused_lens::hold(YTKACEFeatureEnabled(@"YTKACE.Preference.Shorts.LensHidden"),
                           button.window && LensRoot(button), same, start ? now-start.doubleValue : 0)) return NO;
    if (!start) {
        NSNumber *token = @(now);
        objc_setAssociatedObject(button, &lensExit, token, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        __weak UIView *weak = button;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 490 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
            UIView *v = weak;
            if (!v || objc_getAssociatedObject(v, &lensExit) != token) return;
            if (!v.window || !LensRoot(v)) SetLensButton(v, NO);
            else CheckPausedLens(v);
        });
        YTKACEDebugLog(@"shorts-lens", @"hold exit stack=1");
    }
    return YES;
}

static BOOL LensLabel(NSString *value) {
    if (!value.length || value.length > 32) return NO;
    NSString *name = [value.lowercaseString stringByTrimmingCharactersInSet:
                      NSCharacterSet.whitespaceAndNewlineCharacterSet];
    return paused_lens::label(name.UTF8String ?: "");
}

static BOOL LensMarker(UIView *v) {
    NSString *key = v.accessibilityIdentifier.lowercaseString;
    if ([key containsString:@"lens_paused_state"] || [key containsString:@"lens_button"] ||
        [key containsString:@"google_lens"] || [NSStringFromClass(v.class) containsString:@"LensButton"]) return YES;
    if (LensLabel(v.accessibilityLabel)) return YES;
    if ([v isKindOfClass:UILabel.class] && LensLabel(((UILabel *)v).text)) return YES;
    SEL getNode = NSSelectorFromString(@"asyncdisplaykit_node");
    if ([v respondsToSelector:getNode]) {
        id node = ((id (*)(id, SEL))objc_msgSend)(v, getNode);
        if ([node respondsToSelector:@selector(attributedText)]) {
            id text = ((id (*)(id, SEL))objc_msgSend)(node, @selector(attributedText));
            if ([text isKindOfClass:NSAttributedString.class] && LensLabel([text string])) return YES;
        }
    }
    NSString *icon = YTKACEElementIconName(v).lastPathComponent.lowercaseString;
    return [icon containsString:@"google_lens"] || [icon containsString:@"lens_outline"];
}

static void ScanPausedLens(UIView *root) {
    BOOL enabled = YTKACEFeatureEnabled(@"YTKACE.Preference.Shorts.LensHidden");
    if (!enabled) {
        for (UIView *v in lensButtons.allObjects) SetLensButton(v, NO);
        return;
    }
    if (!root.window || root.hidden || root.bounds.size.height < 240) return;
    NSMutableSet<UIView *> *found = [NSMutableSet set];
    NSMutableArray<UIView *> *views = [NSMutableArray arrayWithObject:root];
    NSUInteger candidates = 0;
    BOOL renderer = LensRendererInRoot(root);
    BOOL neonFound = NO;
    NSMutableString *shapes = YTKACEDebugLogsEnabled() ? [NSMutableString string] : nil;
    for (NSUInteger i = 0; i < views.count; ++i) {
        UIView *v = views[i];
        if ((v.hidden && !objc_getAssociatedObject(v, &lensOwned)) || v.alpha < .01) continue;
        for (UIView *child in v.subviews.reverseObjectEnumerator) {
            if (views.count >= 320) break;
            [views addObject:child];
        }
        if (v == root || v.bounds.size.width > 202 || v.bounds.size.height > 62) continue;
        CGRect frame = [v convertRect:v.bounds toView:root];
        CGFloat x = CGRectGetMidX(frame) - CGRectGetMinX(root.bounds);
        CGFloat y = CGRectGetMidY(frame) - CGRectGetMinY(root.bounds);
        if (fabs(x - root.bounds.size.width * .5) > root.bounds.size.width * .25 ||
            y < root.bounds.size.height * .18 || y > root.bounds.size.height * .66) continue;
        ++candidates;
        BOOL marker = LensMarker(v);
        if (!marker && renderer && paused_lens::neon(root.bounds.size.width, root.bounds.size.height,
                x, y, frame.size.width, frame.size.height, LensNeonStack(v), renderer)) {
            [found addObject:v];
            UIView *child = LensNeonChild(v);
            NSObject *token = objc_getAssociatedObject(child, &lensStack) ?: [NSObject new];
            objc_setAssociatedObject(child, &lensStack, token, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(v, &lensStack, token, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            neonFound = YES;
            continue;
        }
        if (shapes && shapes.length < 400 && (marker ||
            paused_lens::pill(root.bounds.size.width, root.bounds.size.height, x, y, frame.size.width, frame.size.height))) {
            [shapes appendFormat:@" %@:%.0fx%.0f@%.0f,%.0f marker=%d touch=%d", NSStringFromClass(v.class),
                frame.size.width, frame.size.height, x, y, marker, v.userInteractionEnabled];
        }
        if (!marker) continue;
        UIView *pill = nil;
        for (UIView *p = v; p && p != root; p = p.superview) {
            CGRect r = [p convertRect:p.bounds toView:root];
            if (r.size.width > 202 || r.size.height > 62) break;
            if (paused_lens::pill(root.bounds.size.width, root.bounds.size.height,
                    CGRectGetMidX(r) - CGRectGetMinX(root.bounds),
                    CGRectGetMidY(r) - CGRectGetMinY(root.bounds), r.size.width, r.size.height)) pill = p;
        }
        if (pill) [found addObject:pill];
    }
    for (UIView *v in lensButtons.allObjects) {
        if (!v.window || ([v isDescendantOfView:root] && ![found containsObject:v] &&
                          views.count < 320 && !HoldLensExit(v))) SetLensButton(v, NO);
    }
    for (UIView *v in found) {
        objc_setAssociatedObject(v, &lensExit, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        SetLensButton(v, YES);
    }
    if (YTKACEDebugLogsEnabled()) {
        NSString *trace = [NSString stringWithFormat:@"root=%@ nodes=%lu candidates=%lu hidden=%lu button=%@ renderer=%d neon=%d",
            NSStringFromClass(root.class), (unsigned long)views.count, (unsigned long)candidates,
            (unsigned long)found.count, found.count ? NSStringFromClass(found.anyObject.class) : @"-", renderer, neonFound];
        if (![trace isEqual:objc_getAssociatedObject(root, &lensLastTrace)]) {
            objc_setAssociatedObject(root, &lensLastTrace, trace, OBJC_ASSOCIATION_COPY_NONATOMIC);
            YTKACEDebugLog(@"shorts-lens", @"%@ shapes=%@", trace, shapes);
        }
    }
}

static void CheckPausedLens(UIView *source) {
    if (!NSThread.isMainThread || !source.window || (!lensButtons.count && !YTKACEFeatureEnabled(@"YTKACE.Preference.Shorts.LensHidden"))) return;
    UIView *root = LensRoot(source);
    if (!root || objc_getAssociatedObject(root, &lensPending)) return;
    objc_setAssociatedObject(root, &lensPending, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    __weak UIView *weak = root;
    // The header changes before the asynchronously bound button arrives.
    const int delays[] = {0, 90, 320};
    for (int delay : delays) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, delay * NSEC_PER_MSEC),
                       dispatch_get_main_queue(), ^{
            UIView *current = weak;
            if (!current) return;
            ScanPausedLens(current);
            if (delay == 320) objc_setAssociatedObject(current, &lensPending, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        });
    }
}

extern "C" void YTKACEApplyShortsTopBarView(UIView *bar) {
    if (bar == nil) return;
    YTKACELogShortsTopBar(bar);
    CheckPausedLens(bar);
    NSMutableArray<UIView *> *icons = [NSMutableArray array];
    for (UIView *child in bar.subviews) {
        if (child.tag == YTKACEShortsSpeedTag) continue;
        CGSize size = child.bounds.size;
        if (size.width > 0.0 && size.width <= 48.0 && size.height <= 48.0) [icons addObject:child];
    }
    [icons sortUsingComparator:^NSComparisonResult(UIView *a, UIView *b) {
        return a.center.x < b.center.x ? NSOrderedAscending
            : (a.center.x > b.center.x ? NSOrderedDescending : NSOrderedSame);
    }];
    NSMutableArray *keys = [NSMutableArray array];
    NSUInteger more = NSNotFound;
    for (UIView *icon in icons) {
        NSString *key = YTKACEShortsTopBarHideKey(icon);
        if ([key isEqualToString:@"YTKACE.Preference.Shorts.MoreHidden"]) more = keys.count;
        [keys addObject:key ?: @""];
    }
    // The "Shorts ▾" title: the wide piece at the far left with no id. It and Mute only show
    // while a Short is paused, so it also tells the two states apart.
    UIView *title = nil;
    for (UIView *child in bar.subviews) {
        if (child.tag == YTKACEShortsSpeedTag || child.accessibilityIdentifier.length != 0) continue;
        if (CGRectGetWidth(child.bounds) > 48.0 && CGRectGetMinX(child.frame) < 40.0) title = child;
    }
    if (title != nil) YTKACESetShortsHidden(title, YTKACEFeatureEnabled(YTKACEShortsTopTitleKey));
    // Icons whose name wasn't caught go by place. YouTube's order is Mute (paused only), Ask (✦),
    // Messages, Search, ⋯: search is just left of ⋯ and messages left of that. Further left,
    // paused: Mute then Ask; playing: only Ask.
    if (more != NSNotFound) {
        NSMutableArray<NSNumber *> *further = [NSMutableArray array];
        for (NSUInteger i = 0; i < more; i++) {
            if ([keys[i] length] != 0) continue;
            NSUInteger fromMore = more - i;
            if (fromMore == 1) keys[i] = @"YTKACE.Preference.Navigation.SearchHidden";
            else if (fromMore == 2) keys[i] = @"YTKACE.Preference.Navigation.MessagesHidden";
            else [further addObject:@(i)];
        }
        if (title != nil) {
            if (further.count >= 1) keys[further[0].unsignedIntegerValue] = YTKACEShortsTopMuteKey;
            if (further.count >= 2) keys[further[1].unsignedIntegerValue] = YTKACEShortsTopAskKey;
        } else if (further.count >= 1) {
            keys[further.lastObject.unsignedIntegerValue] = YTKACEShortsTopAskKey;
        }
    }
    NSMutableSet<UIView *> *removed = [NSMutableSet set];
    for (NSUInteger index = 0; index < icons.count; index++) {
        UIView *icon = icons[index];
        NSString *key = keys[index];
        if (key.length == 0) continue;
        BOOL hidden = YTKACEFeatureEnabled(key);
        if (!hidden) objc_setAssociatedObject(icon, YTKACEShortsTopHiddenKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        YTKACESetShortsHidden(icon, hidden);
        if (hidden) {
            objc_setAssociatedObject(icon, YTKACEShortsTopHiddenKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            [removed addObject:icon];
        }
    }
    // Slide the buttons left of a hidden one over so there's no gap.
    CGFloat shift = 0.0;
    for (NSInteger i = (NSInteger)icons.count - 1; i >= 0; i--) {
        UIView *icon = icons[(NSUInteger)i];
        BOOL gone = [removed containsObject:icon];
        if (gone) {
            shift += (NSUInteger)i + 1 < icons.count
                ? icons[(NSUInteger)i + 1].center.x - icon.center.x
                : CGRectGetWidth(icon.bounds);
        }
        icon.transform = gone || shift == 0.0
            ? CGAffineTransformIdentity
            : CGAffineTransformMakeTranslation(shift, 0.0);
    }
    YTKACEPlaceShortsSpeedButton(bar, icons, removed);
}

// The buttons are often added after this layout, so the display view
// hook in ContentVisibilityHooks also calls in when one is added.
extern "C" void YTKACEShortsTopBarChildMoved(UIView *view) {
    UIView *bar = [view.accessibilityIdentifier isEqualToString:@"eml.top_bar"]
        ? view
        : ([view.superview.accessibilityIdentifier isEqualToString:@"eml.top_bar"] ? view.superview : nil);
    if (bar == nil) return;
    __weak UIView *weakBar = bar;
    [NSOperationQueue.mainQueue addOperationWithBlock:^{
        YTKACEApplyShortsTopBarView(weakBar);
    }];
}

static const void *YTKACELensElementAssociation = &YTKACELensElementAssociation;

// The "Lens" pill YouTube shows in the middle of a paused Short is its own
// element (lens_paused_state.eml). Checked once per renderer, since these
// views are reused for other elements.
static BOOL YTKACEIsLensElement(UIView *receiver) {
    if (![receiver respondsToSelector:@selector(elementRenderer)]) return NO;
    id renderer = ((id (*)(id, SEL))objc_msgSend)(receiver, @selector(elementRenderer));
    if (renderer == nil) return NO;
    NSArray *cached = objc_getAssociatedObject(receiver, YTKACELensElementAssociation);
    if (cached.count == 2 && cached[0] == renderer) return [cached[1] boolValue];
    BOOL lens = NO;
    if ([renderer respondsToSelector:@selector(data)]) {
        NSData *data = ((NSData *(*)(id, SEL))objc_msgSend)(renderer, @selector(data));
        static const char marker[] = "lens_paused_state";
        lens = data.length != 0 && memmem(data.bytes, data.length, marker, sizeof(marker) - 1) != NULL;
    }
    objc_setAssociatedObject(receiver, YTKACELensElementAssociation, @[renderer, @(lens)],
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return lens;
}

// YouTube shows and hides this view itself when you pause, so the element
// inside it is what gets hidden.
static void YTKACEApplyLensVisibility(UIView *receiver) {
    if (![receiver respondsToSelector:@selector(elementView)]) return;
    UIView *element = ((id (*)(id, SEL))objc_msgSend)(receiver, @selector(elementView));
    if (![element isKindOfClass:UIView.class]) {
        [lensRenderers removeObject:receiver];
        return;
    }
    BOOL hide = YTKACEFeatureEnabled(@"YTKACE.Preference.Shorts.LensHidden") && YTKACEIsLensElement(receiver);
    if (hide) {
        if (!lensRenderers) lensRenderers = [NSHashTable weakObjectsHashTable];
        [lensRenderers addObject:receiver];
        CheckPausedLens(receiver);
    } else if (lensRenderers.count) {
        [lensRenderers removeObject:receiver];
    }
    if (hide && objc_getAssociatedObject(element, &lensOwned)) SetLensButton(element, NO);
    if (hide && !element.hidden) YTKACEDebugLog(@"shorts-lens", @"renderer matched class=%@", NSStringFromClass(receiver.class));
    YTKACESetShortsHidden(element, hide);
}

// The Lens pill is swapped into an element view that's already laid out, so
// check again whenever the element changes.
static IMP OriginalElementUpdate;
static void YTKACEElementUpdate(UIView *receiver, SEL selector, id renderer, id responder) {
    ((void (*)(id, SEL, id, id))OriginalElementUpdate)(receiver, selector, renderer, responder);
    objc_setAssociatedObject(receiver, YTKACELensElementAssociation, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    YTKACEApplyLensVisibility(receiver);
    CheckPausedLens(receiver);
    YTKACEPrepareReelSpacing(receiver);
}

static IMP OriginalAsyncElementUpdate;
static void YTKACEAsyncElementUpdate(UIView *receiver, SEL selector, id renderer, id responder, id block) {
    ((void (*)(id, SEL, id, id, id))OriginalAsyncElementUpdate)(receiver, selector, renderer, responder, block);
    objc_setAssociatedObject(receiver, YTKACELensElementAssociation, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    YTKACEApplyLensVisibility(receiver);
    CheckPausedLens(receiver);
    YTKACEPrepareReelSpacing(receiver);
}

static void YTKACEReelElementLayout(UIView *receiver, SEL selector) {
    if (OriginalReelElementLayout != NULL) ((void (*)(id, SEL))OriginalReelElementLayout)(receiver, selector);
    YTKACEApplyLensVisibility(receiver);
    YTKACEApplyShortsTopBarView(YTKACEShortsTopBar(receiver, 0));
    if (receiver.window) {
        UpdateRemixTree(receiver);
        ArrangeRail(RailHost(receiver));
        YTKACEPrepareReelSpacing(receiver);
    }
    if (!YTKACEShortsNewFullscreenActive() || receiver.alpha <= 0.01 || receiver.window == nil) return;
    Class containerClass = NSClassFromString(@"YTReelContainerView");
    UIView *container = receiver.superview;
    for (NSUInteger depth = 0; container != nil && depth < 8 && ![container isKindOfClass:containerClass]; depth++) {
        container = container.superview;
    }
    if (![container isKindOfClass:containerClass]) return;
    YTKACERegisterFadedShortsContainer(container);
    YTKACEFadeShortsElement(receiver);
}

static void YTKACEPrepareNewShortsContainer(UIView *receiver) {
    if (![NSStringFromClass(receiver.class) isEqualToString:@"YTReelContainerView"]) return;
    if (objc_getAssociatedObject(receiver, YTKACEShortsPinchAssociation) == nil) {
        static YTKACEShortsPinchTarget *target;
        if (target == nil) target = [YTKACEShortsPinchTarget new];
        UIPinchGestureRecognizer *pinch = [[UIPinchGestureRecognizer alloc] initWithTarget:target
                                                                                    action:@selector(pinched:)];
        pinch.delegate = target;
        pinch.cancelsTouchesInView = NO;
        [receiver addGestureRecognizer:pinch];
        objc_setAssociatedObject(receiver, YTKACEShortsPinchAssociation, pinch, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}

// The progress bar under a Short.
static IMP OriginalShortsScrubberLayout;

static void YTKACEShortsScrubberLayout(UIView *receiver, SEL selector) {
    ((void (*)(id, SEL))OriginalShortsScrubberLayout)(receiver, selector);
    YTKACESetShortsHidden(receiver, YTKACEFeatureEnabled(@"YTKACE.Preference.Shorts.ProgressHidden"));
    if (!receiver.hidden) YTKACEObserveShortsTrack(receiver);
}

static void YTKACEConfigureReelView(UIView *receiver, BOOL showDownload) {
    YTKACEPrepareNewShortsContainer(receiver);
    if ([receiver isKindOfClass:NSClassFromString(@"YTReelContainerView")]) {
        YTKACEConfigureReelProgress(receiver);
    }
    if (showDownload || RailHost(receiver) == receiver) ArrangeRail(receiver);
    BOOL visibleHost = receiver.window != nil && !receiver.hidden &&
        receiver.alpha > 0.05 && CGRectGetWidth(receiver.bounds) > 200.0 &&
        CGRectGetHeight(receiver.bounds) > 300.0;
    UIView *action = showDownload && visibleHost
        ? YTKACEVisibleShortsAction(receiver)
        : nil;
    UIView *downloadHost = action == nil
        ? YTKACECurrentShortsPlaybackOverlay(receiver)
        : YTKACEShortsPlaybackOverlay(action, receiver);
    if (![NSStringFromClass(downloadHost.class) containsString:@"ReelWatchPlaybackOverlayView"]) {
        Class containerClass = NSClassFromString(@"YTReelContainerView");
        UIView *container = nil;
        for (UIView *candidate = action ?: receiver; candidate != nil; candidate = candidate.superview) {
            if (containerClass != Nil && [candidate isKindOfClass:containerClass]) {
                container = candidate;
                break;
            }
        }
        if (container == nil && containerClass != Nil && [receiver isKindOfClass:containerClass]) container = receiver;
        if (container != nil && showDownload && visibleHost) downloadHost = container;
        else if (container == nil && downloadHost != nil &&
                 ![NSStringFromClass(downloadHost.class) containsString:@"ReelWatchPlaybackOverlayView"]) downloadHost = nil;
    }
    UIButton *download = objc_getAssociatedObject(
        downloadHost, YTKACEShortsDownloadAssociation);
    if (showDownload && visibleHost && downloadHost != nil &&
        download == nil) {
        download = [UIButton buttonWithType:UIButtonTypeSystem];
        download.tag = YTKACEShortsDownloadTag;
        download.accessibilityIdentifier = @"YTKACE Shorts Download";
        download.accessibilityLabel = YTKACELocalized(@"Download Short");
        download.tintColor = UIColor.whiteColor;
        [download setImage:YTKACEDownloadGlyphImage()
                  forState:UIControlStateNormal];
        UIImageSymbolConfiguration *configuration =
            [UIImageSymbolConfiguration configurationWithPointSize:20.0
                                                            weight:UIImageSymbolWeightMedium];
        [download setPreferredSymbolConfiguration:configuration
                                  forImageInState:UIControlStateNormal];
        download.layer.shadowColor = UIColor.blackColor.CGColor;
        download.layer.shadowOpacity = 0.55;
        download.layer.shadowRadius = 4.0;
        download.layer.shadowOffset = CGSizeMake(0.0, 2.0);
        download.translatesAutoresizingMaskIntoConstraints = NO;
        [download addTarget:YTKACEShortsDownloadTarget.sharedTarget
                     action:@selector(downloadTapped:)
           forControlEvents:UIControlEventTouchUpInside];
        if (!shortsDownloadButtons) shortsDownloadButtons = [NSHashTable weakObjectsHashTable];
        [shortsDownloadButtons addObject:download];
        [downloadHost addSubview:download];
        objc_setAssociatedObject(downloadHost, YTKACEShortsDownloadAssociation,
            download, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (download != nil && download.superview == downloadHost) {
        if (action != nil) {
            objc_setAssociatedObject(download,
                YTKACEShortsDownloadAnchoredAssociation, @YES,
                OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        BOOL railMode = [NSUserDefaults.standardUserDefaults
            integerForKey:@"YTKACE.Preference.Shorts.DownloadPosition"] != 0;
        BOOL anchored = [objc_getAssociatedObject(download,
            YTKACEShortsDownloadAnchoredAssociation) boolValue];
        BOOL legacyHost = [NSStringFromClass(downloadHost.class) containsString:@"ReelWatchPlaybackOverlayView"];
        download.hidden = !YTKACEDownloadsEnabled() ||
            (railMode && !anchored && (legacyHost || !YTKACEShortsNewFullscreenActive()));
        YTKACEPositionShortsDownload(downloadHost, action, download);
        if (downloadHost.subviews.lastObject != download) [downloadHost bringSubviewToFront:download];
        if (shortsDownloadButtons.count > 1) {
            for (UIButton *other in shortsDownloadButtons.allObjects) {
                if (other != download && other.tag == YTKACEShortsDownloadTag &&
                    [other isDescendantOfView:downloadHost]) [other removeFromSuperview];
            }
        }
    }
    if (showDownload && download != nil && download.hidden && YTKACEDownloadsEnabled() && action == nil &&
        downloadHost != nil) {
        NSUInteger retries = [objc_getAssociatedObject(downloadHost, YTKACEShortsRetryAssociation) unsignedIntegerValue];
        if (retries < 4) {
            objc_setAssociatedObject(downloadHost, YTKACEShortsRetryAssociation, @(retries + 1),
                                     OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            static const double delays[] = {0.3, 0.7, 1.5, 3.0};
            __weak UIView *weakReceiver = receiver;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delays[retries] * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{
                UIView *strongReceiver = weakReceiver;
                if (strongReceiver.window != nil) YTKACEConfigureReelView(strongReceiver, YES);
            });
        }
    } else if (download != nil && !download.hidden) {
        objc_setAssociatedObject(downloadHost, YTKACEShortsRetryAssociation, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    static NSTimeInterval lastResolve = 0.0;
    NSTimeInterval now = NSDate.date.timeIntervalSince1970;
    if (YTKACELatestShortsPlayerResponse == nil || now - lastResolve > 0.5) {
        lastResolve = now;
        id response = YTKACEShortsPlayerResponseFromObject(receiver);
        if (response != nil) {
            YTKACELatestShortsPlayerResponse = response;
        }
    }
}

// The container can lay out after the overlay on push. Synchronous and
// asynchronous renderers also mount outside the overlay layout callback.
static IMP originalPageLayout, originalSyncComponentLayout;
static void ReelPageLayout(UIView *view, SEL cmd) {
    ((void (*)(id, SEL))originalPageLayout)(view, cmd);
    YTKACEPrepareReelSpacing(view);
}
static void ReelSyncComponentLayout(UIView *view, SEL cmd) {
    ((void (*)(id, SEL))originalSyncComponentLayout)(view, cmd);
    YTKACEPrepareReelSpacing(view);
}

static void YTKACEReelLayout(UIView *receiver, SEL selector) {
    YTKACEInvokeShortsOriginal(receiver, selector);
    YTKACEConfigureReelView(receiver, NO);
}

static void YTKACEReelOverlayLayout(UIView *receiver, SEL selector) {
    YTKACEInvokeShortsOriginal(receiver, selector);
    YTKACEConfigureReelView(receiver, YES);
    YTKACEConfigureReelProgress(receiver);
    YTKACEPrepareReelSpacing(receiver);
}

static void YTKACEShortsControllerLayout(UIViewController *receiver,
                                         SEL selector) {
    YTKACEInvokeShortsOriginal(receiver, selector);
    YTKACEConfigureReelView(receiver.view, YES);
    if (![objc_getAssociatedObject(receiver,
            YTKACEShortsInitialRefreshAssociation) boolValue]) {
        objc_setAssociatedObject(receiver,
            YTKACEShortsInitialRefreshAssociation, @YES,
            OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        __weak UIViewController *weakReceiver = receiver;
        for (NSNumber *delay in @[@0.08, @0.30]) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
                (int64_t)(delay.doubleValue * NSEC_PER_SEC)),
                dispatch_get_main_queue(), ^{
                    UIViewController *controller = weakReceiver;
                    if (controller.view.window != nil) {
                        YTKACEConfigureReelView(controller.view, YES);
                    }
                });
        }
    }
}

static void YTKACEPausedLayout(UIView *receiver, SEL selector) {
    YTKACEInvokeShortsOriginal(receiver, selector);
    CheckPausedLens(receiver);
    BOOL hidden = YTKACEFeatureEnabled(@"YTKACE.Preference.Shorts.PauseCardHidden");
    YTKACESetShortsHidden(receiver, hidden);
}

static void YTKACEInteractiveStickerLayout(UIView *receiver, SEL selector) {
    YTKACEInvokeShortsOriginal(receiver, selector);
    BOOL hideProducts = YTKACEFeatureEnabled(@"YTKACE.Preference.Overlay.ProductsHidden");
    BOOL hideAds = YTKACEFeatureEnabled(@"YTKACE.Preference.Shorts.StickerAdsHidden");
    if (!hideProducts && !hideAds) {
        YTKACESetShortsHidden(receiver, NO);
        return;
    }
    NSString *token = [NSString stringWithFormat:@"%@ %@ %@",
        NSStringFromClass(receiver.class).lowercaseString,
        receiver.accessibilityIdentifier.lowercaseString ?: @"",
        receiver.description.lowercaseString ?: @""];
    BOOL product = hideProducts &&
        ([token containsString:@"product"] ||
         [token containsString:@"shopping"]);
    BOOL stickerAd = hideAds &&
        (([token containsString:@"sticker"] &&
          ([token containsString:@"sponsor"] ||
           [token containsString:@"promot"] ||
           [token containsString:@"brand"] ||
           [token containsString:@"product"])) ||
         [token containsString:@"shorts_ads_shopping"]);
    YTKACESetShortsHidden(receiver, product || stickerAd);
}

static void YTKACEInstallShortsLayout(NSString *className, IMP replacement) {
    Class cls = NSClassFromString(className);
    SEL selector = @selector(layoutSubviews);
    if (YTKACEShortsDirectMethod(cls, selector) == NULL) return;
    NSString *key = YTKACEShortsHookKey(cls, selector);
    if ([YTKACEShortsInstalledHooks containsObject:key]) return;
    IMP current = method_getImplementation(class_getInstanceMethod(cls, selector));
    if (YTKACEShortsIsReplacement(current)) return;
    IMP original = NULL;
    if (YTKACEInstallInstanceHook(className, @"layoutSubviews",
                                  replacement, &original) &&
        original != NULL && !YTKACEShortsIsReplacement(original)) {
        YTKACEShortsOriginals[key] =
            [NSValue valueWithPointer:(const void *)original];
        [YTKACEShortsInstalledHooks addObject:key];
    }
}

static void YTKACEInstallShortsController(NSString *className) {
    SEL selector = @selector(viewDidLayoutSubviews);
    Class cls = NSClassFromString(className);
    if (YTKACEShortsDirectMethod(cls, selector) == NULL) return;
    NSString *key = YTKACEShortsHookKey(cls, selector);
    if ([YTKACEShortsInstalledHooks containsObject:key]) return;
    IMP current = method_getImplementation(class_getInstanceMethod(cls, selector));
    if (YTKACEShortsIsReplacement(current)) return;
    IMP original = NULL;
    if (YTKACEInstallInstanceHook(className,
                                  NSStringFromSelector(selector),
                                  (IMP)YTKACEShortsControllerLayout,
                                  &original) && original != NULL &&
        !YTKACEShortsIsReplacement(original)) {
        YTKACEShortsOriginals[key] =
            [NSValue valueWithPointer:(const void *)original];
        [YTKACEShortsInstalledHooks addObject:key];
    }
}

static const void *YTKACEShortsLoopAssociation = &YTKACEShortsLoopAssociation;

// Comments (or the description) are open over the Short.
static BOOL YTKACEShortsPanelOpen(id shorts) {
    if (!YTKACEFeatureEnabled(@"YTKACE.Preference.Shorts.AutoScrollWaitForComments")) return NO;
    UIWindow *window = [shorts isKindOfClass:UIViewController.class]
        ? ((UIViewController *)shorts).view.window : nil;
    if (window == nil) return NO;
    static Class panelClass;
    if (panelClass == Nil) panelClass = NSClassFromString(@"YTEngagementPanelView");
    if (panelClass == Nil) return NO;
    NSMutableArray<UIView *> *stack = [NSMutableArray arrayWithObject:window];
    while (stack.count != 0) {
        UIView *view = stack.lastObject;
        [stack removeLastObject];
        if (view.hidden || view.alpha < 0.01) continue;
        if ([view isKindOfClass:panelClass]) {
            CGRect frame = [view convertRect:view.bounds toView:nil];
            if (CGRectGetHeight(CGRectIntersection(frame, window.bounds)) > 40.0) return YES;
            continue;
        }
        [stack addObjectsFromArray:view.subviews];
    }
    return NO;
}

static void YTKACEShortsTimeChanged(NSNotification *notification) {
    id player = notification.object;
    id shorts = YTKACEFindShortsController(player);
    if (shorts == nil) {
        return;
    }
    static CFTimeInterval lastLookup = 0.0;
    if (YTKACELatestShortsPlayerResponse == nil ||
        CACurrentMediaTime() - lastLookup > 1.0) {
        lastLookup = CACurrentMediaTime();
        id response = YTKACEShortsPlayerResponseFromObject(player) ?:
            YTKACEShortsPlayerResponseFromObject(shorts);
        if (response != nil) {
            YTKACELatestShortsPlayerResponse = response;
        }
    }
    double time = [notification.userInfo[@"time"] doubleValue];
    double duration = YTKACEShortsDouble(player, @[
        @"currentVideoTotalMediaTime",
        @"currentVideoTotalTime",
        @"currentVideoDuration",
        @"totalMediaTime"
    ]);

    YTKACELastShortsTime = time;
    YTKACELastShortsDuration = duration;
    YTKACEUpdateShortsProgress();

    if (YTKACEShortsLimitReached()) {
        return;
    }
    if (!YTKACEFeatureEnabled(@"autoSkipShorts") && YTKACEFeatureEnabled(@"YTKACE.Preference.Shorts.LoopDisabled") &&
        duration > 1.0) {
        const double previous =
            [objc_getAssociatedObject(shorts, YTKACEShortsLastTimeAssociation) doubleValue];
        objc_setAssociatedObject(shorts, YTKACEShortsLastTimeAssociation, @(time),
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        // The end, or the jump back to the start if the time updates missed it.
        const BOOL ended = time >= duration - 0.3 ||
            (previous >= duration - 1.0 && time < 1.0);
        if (!ended && time < duration * 0.5) {
            objc_setAssociatedObject(shorts, YTKACEShortsLoopAssociation, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        } else if (ended &&
                   ![objc_getAssociatedObject(shorts, YTKACEShortsLoopAssociation) boolValue]) {
            objc_setAssociatedObject(shorts, YTKACEShortsLoopAssociation, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            SEL pause = NSSelectorFromString(@"pause");
            if ([player respondsToSelector:pause]) ((void (*)(id, SEL))objc_msgSend)(player, pause);
        }
        return;
    }
    if (!YTKACEFeatureEnabled(@"autoSkipShorts") || duration <= 1.0) {
        return;
    }
    const double previous =
        [objc_getAssociatedObject(shorts, YTKACEShortsLastTimeAssociation) doubleValue];
    objc_setAssociatedObject(shorts, YTKACEShortsLastTimeAssociation, @(time),
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    // Wait for the real end: either the last frames, or the jump back to the
    // start when the Short loops.
    const BOOL ended = time >= duration - 0.08 ||
        (previous >= duration - 1.0 && time < 1.0);
    // Each Short has its own controller but they share one player, so the last time
    // updates of a Short that just ended can arrive for the next Short's controller and
    // advance again (skipping 2-3). Remember the video we left, app-wide.
    SEL currentVideo = NSSelectorFromString(@"currentVideoID");
    id playingID = [player respondsToSelector:currentVideo]
        ? ((id (*)(id, SEL))objc_msgSend)(player, currentVideo) : nil;
    static id leftVideoID;
    if (!ended) {
        if (time < duration * 0.5 && time >= 1.0) {
            objc_setAssociatedObject(shorts, YTKACEShortsSkipAssociation, nil,
                                     OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        // The next Short is really playing: coming back to the one we left can advance again.
        if (time >= 2.0 && leftVideoID != nil && playingID != nil && ![playingID isEqual:leftVideoID]) leftVideoID = nil;
        return;
    }
    if ([objc_getAssociatedObject(shorts, YTKACEShortsSkipAssociation) boolValue]) {
        return;
    }
    if (playingID != nil && [playingID isEqual:leftVideoID]) return;
    // Hold off while comments are open; the next loop end tries again.
    if (YTKACEShortsPanelOpen(shorts)) return;
    objc_setAssociatedObject(shorts, YTKACEShortsSkipAssociation, @YES,
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (playingID != nil) leftVideoID = playingID;
    id delayValue = YTKACEPreferenceObject(@"YTKACE.Preference.Shorts.AutoScrollDelay");
    const double delay = [delayValue respondsToSelector:@selector(doubleValue)]
        ? MAX(0.0, MIN([delayValue doubleValue], 5.0)) : 0.0;
    if (delay <= 0.0) {
        if (!YTKACEAdvanceShort(shorts, player)) {
            objc_setAssociatedObject(shorts, YTKACEShortsSkipAssociation, nil,
                                     OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            leftVideoID = nil;
        }
        return;
    }
    __weak id weakShorts = shorts;
    __weak id weakPlayer = player;
    SEL videoGetter = NSSelectorFromString(@"currentVideoID");
    id videoID = [player respondsToSelector:videoGetter]
        ? ((id (*)(id, SEL))objc_msgSend)(player, videoGetter) : nil;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        id strongShorts = weakShorts;
        id strongPlayer = weakPlayer;
        if (strongShorts == nil || strongPlayer == nil ||
            !YTKACEFeatureEnabled(@"autoSkipShorts")) {
            return;
        }
        // Skip if the user already moved to another Short.
        id nowID = [strongPlayer respondsToSelector:videoGetter]
            ? ((id (*)(id, SEL))objc_msgSend)(strongPlayer, videoGetter) : nil;
        if (videoID != nil && ![videoID isEqual:nowID]) return;
        if (YTKACEShortsPanelOpen(strongShorts)) {
            objc_setAssociatedObject(strongShorts, YTKACEShortsSkipAssociation, nil,
                                     OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            leftVideoID = nil;
            return;
        }
        if (!YTKACEAdvanceShort(strongShorts, strongPlayer)) {
            objc_setAssociatedObject(strongShorts, YTKACEShortsSkipAssociation, nil,
                                     OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            leftVideoID = nil;
        }
    });
}

void YTKACEInstallShortsHooks(void) {
    YTKACEInstallInstanceHook(@"_ASDisplayView", @"setHidden:",
                              (IMP)YTKACEDisplayViewSetHidden, &YTKACEOrigDisplayViewSetHidden);
    YTKACEInstallInstanceHook(@"_ASDisplayView", @"layoutSubviews",
                              (IMP)YTKACENodeViewLayout, &YTKACEOrigNodeViewLayout);
    YTKACEEnsureElementIconNames();
    if (YTKACEShortsOriginals == nil) {
        YTKACEShortsOriginals = [NSMutableDictionary dictionary];
        YTKACEShortsInstalledHooks = [NSMutableSet set];
        [NSNotificationCenter.defaultCenter
            addObserverForName:@"YTKACEPlaybackTimeDidChange"
            object:nil
            queue:NSOperationQueue.mainQueue
            usingBlock:^(NSNotification *notification) {
                YTKACEShortsTimeChanged(notification);
            }];
    }
    for (NSString *className in @[
        @"YTReelContentView",
        @"YTReelPlayerView",
        @"YTShortsPlayerView",
        @"YTShortsPlayerViewControllerView",
        @"YTShortsPlayerViewSwift"
    ]) {
        YTKACEInstallShortsLayout(className, (IMP)YTKACEReelLayout);
    }
    YTKACEInstallInstanceHook(@"YTReelScrubberHostView", @"layoutSubviews",
                              (IMP)YTKACEShortsScrubberLayout, &OriginalShortsScrubberLayout);
    YTKACEInstallInstanceHook(@"YTReelContainerView", @"layoutSubviews",
                              (IMP)ReelPageLayout, &originalPageLayout);
    YTKACEInstallInstanceHook(@"YTReelElementComponentView", @"layoutSubviews",
                              (IMP)ReelSyncComponentLayout, &originalSyncComponentLayout);
    YTKACEInstallInstanceHook(@"YTReelElementAsyncComponentView", @"didMoveToWindow",
                              (IMP)ReelElementMove, &originalElementMove);
    YTKACEInstallInstanceHook(@"YTReelElementAsyncComponentView", @"layoutSubviews",
                              (IMP)YTKACEReelElementLayout, &OriginalReelElementLayout);
    YTKACEInstallInstanceHook(@"YTReelElementComponentView", @"updateElementRenderer:withParentResponder:",
                              (IMP)YTKACEElementUpdate, &OriginalElementUpdate);
    YTKACEInstallInstanceHook(@"YTReelElementAsyncComponentView",
                              @"updateElementRenderer:withParentResponder:asyncUpdateOnLoad:",
                              (IMP)YTKACEAsyncElementUpdate, &OriginalAsyncElementUpdate);
    YTKACEInstallShortsLayout(@"YTReelWatchPlaybackOverlayView",
                              (IMP)YTKACEReelOverlayLayout);
    for (NSString *className in @[
        @"YTAppReelWatchRootViewController",
        @"YTReelWatchRootViewController",
        @"YTReelContainerViewController",
        @"YTReelPlaybackViewController",
        @"YTReelPlayerViewController",
        @"YTShortsPlayerViewController"
    ]) {
        YTKACEInstallShortsController(className);
    }
    for (NSString *className in @[
        @"YTReelPausedStateCarouselView",
        @"YTReelPlayerPausedStateView"
    ]) {
        YTKACEInstallShortsLayout(className, (IMP)YTKACEPausedLayout);
    }
    for (NSString *className in @[
        @"YTReelInteractiveStickerView",
        @"YTShortsStickersView",
        @"YTShortsStickersViewSwift",
        @"YTReelStickersView"
    ]) {
        YTKACEInstallShortsLayout(className,
                                  (IMP)YTKACEInteractiveStickerLayout);
    }
}
