#import "../../YTKACE.h"
#import "../../Runtime/Hooking.h"
#import "../../Runtime/Preferences.h"

#import <UIKit/UIKit.h>
#import <objc/message.h>
#import <objc/runtime.h>

static IMP OriginalFrostedLayout;
static IMP OriginalFrostedMoveToWindow;
static const void *YTKACEPlayerGlassAssociation = &YTKACEPlayerGlassAssociation;
static const void *YTKACEPlayerGlassStateAssociation = &YTKACEPlayerGlassStateAssociation;

static BOOL YTKACEInPlayerControls(UIView *view) {
    NSUInteger depth = 0;
    for (UIView *current = view.superview; current != nil && depth < 10; current = current.superview, depth++) {
        NSString *name = NSStringFromClass(current.class);
        if ([name containsString:@"Overlay"] || [name containsString:@"Player"] ||
            [name containsString:@"Fullscreen"] || [name containsString:@"Watch"]) return YES;
    }
    return NO;
}

static NSArray<UIView *> *YTKACEFrostedLayers(UIView *frosted) {
    NSMutableArray<UIView *> *views = [NSMutableArray array];
    for (NSString *key in @[@"_blurEffectView", @"_overlayView"]) {
        id view = nil;
        @try { view = [frosted valueForKey:key]; } @catch (__unused NSException *exception) {}
        if ([view isKindOfClass:UIView.class]) [views addObject:view];
    }
    return views;
}

// v5 dark-pill targets, identified structurally from the ovdiag log:
//   - a frosted view that is a direct child of YTPlaybackButton (the
//     centre play / pause button, 56pt) or YTTransportControlsButtonView
//     (the centre prev / next buttons, 40pt)
//   - a frosted view whose direct parent is an _ASDisplayView segment
//     under YTFullscreenActionsView (the fullscreen bottom bar)
// The time pill (WatchTimestampView) and the fullscreen button
// (YTEnterExitFullscreenButtonView) have different parents and are
// never matched here; v4 hides those two outright.
static BOOL YTKACEIsDarkPillTarget(UIView *frosted) {
    UIView *parent = frosted.superview;
    if (parent == nil) return NO;
    NSString *parentName = NSStringFromClass(parent.class);
    if ([parentName isEqualToString:@"YTPlaybackButton"] ||
        [parentName isEqualToString:@"YTTransportControlsButtonView"]) return YES;
    if ([parentName isEqualToString:@"_ASDisplayView"]) {
        NSUInteger depth = 0;
        for (UIView *ancestor = parent.superview; ancestor != nil && depth < 6;
             ancestor = ancestor.superview, depth++) {
            if ([NSStringFromClass(ancestor.class) isEqualToString:@"YTFullscreenActionsView"]) return YES;
        }
    }
    return NO;
}

// v10b: the scrub pill (WatchScrubbedTimestampView, shown at the
// centre of the player while scrubbing: the scrub time, plus the
// chapter name when the video has chapters) always gets the dark
// treatment, independent of the Player Buttons setting — the user's
// explicit choice for this one element, time-only display included.
// Its background is a single direct YTFrostedGlassView child.
static BOOL YTKACEIsScrubPillTarget(UIView *frosted) {
    UIView *parent = frosted.superview;
    if (parent == nil) return NO;
    return [NSStringFromClass(parent.class) isEqualToString:@"WatchScrubbedTimestampView"];
}

static NSMutableDictionary *YTKACEPlayerGlassState(UIView *receiver) {
    NSMutableDictionary *state = objc_getAssociatedObject(receiver, YTKACEPlayerGlassStateAssociation);
    if (state == nil) {
        state = [NSMutableDictionary dictionary];
        objc_setAssociatedObject(receiver, YTKACEPlayerGlassStateAssociation, state,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    return state;
}

// The values YouTube had are remembered per instance before we first
// overwrite them, so leaving a state restores exactly what was there
// instead of assuming clear / 1.0. Our own writes are never recorded:
// background and radius are captured only while no state of ours is
// applied, and each native layer view is recorded the first time it is
// seen, so a layer YouTube swaps in later is captured fresh while it
// still holds its genuine alpha.
static void YTKACEPlayerGlassSaveSurfaceOriginals(UIView *receiver, NSMutableDictionary *state) {
    if (state[@"bg"] == nil) state[@"bg"] = receiver.backgroundColor ?: (id)NSNull.null;
    if (state[@"radius"] == nil) state[@"radius"] = @(receiver.layer.cornerRadius);
}

static void YTKACEPlayerGlassSaveLayerOriginals(UIView *receiver, NSMutableDictionary *state) {
    NSMutableDictionary *layers = state[@"layers"];
    if (layers == nil) {
        layers = [NSMutableDictionary dictionary];
        state[@"layers"] = layers;
    }
    for (UIView *layer in YTKACEFrostedLayers(receiver)) {
        NSValue *key = [NSValue valueWithPointer:(__bridge const void *)layer];
        if (layers[key] == nil) layers[key] = @(layer.alpha);
    }
}

static void YTKACEPlayerGlassRestoreOriginals(UIView *receiver, NSMutableDictionary *state) {
    id bg = state[@"bg"];
    if (bg != nil) receiver.backgroundColor = (bg == (id)NSNull.null) ? nil : (UIColor *)bg;
    if (state[@"radius"] != nil) receiver.layer.cornerRadius = [state[@"radius"] doubleValue];
    NSDictionary *layers = state[@"layers"];
    for (UIView *layer in YTKACEFrostedLayers(receiver)) {
        NSNumber *alpha = layers[[NSValue valueWithPointer:(__bridge const void *)layer]];
        if (alpha != nil) layer.alpha = alpha.doubleValue;
    }
}

static void YTKACEApplyFrostedGlass(UIView *receiver) {
    UIVisualEffectView *glass = objc_getAssociatedObject(receiver, YTKACEPlayerGlassAssociation);
    NSMutableDictionary *state = YTKACEPlayerGlassState(receiver);
    NSString *applied = state[@"applied"] ?: @"none";
    const BOOL inPlayer = YTKACEInPlayerControls(receiver);
    const BOOL glassOn = YTKACELiquidGlassAvailable() &&
        YTKACEFeatureEnabled(@"YTKACE.Preference.Glass.Player");

    // One final state per view, decided here from the current hierarchy
    // and setting: Liquid Glass while Player Buttons is on, a plain
    // dark pill (v5) for the centre buttons and the fullscreen bar
    // while it is off, stock otherwise. Every transition is resolved in
    // this same pass, so no state can be left behind by a toggle.
    NSString *wanted = @"none";
    if (YTKACEIsScrubPillTarget(receiver)) wanted = @"dark";
    else if (inPlayer && glassOn) wanted = @"glass";
    else if (inPlayer && YTKACEIsDarkPillTarget(receiver)) wanted = @"dark";

    if ([wanted isEqualToString:@"none"]) {
        if (![applied isEqualToString:@"none"]) {
            if (glass != nil) {
                [glass removeFromSuperview];
                objc_setAssociatedObject(receiver, YTKACEPlayerGlassAssociation, nil,
                                         OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
            YTKACEPlayerGlassRestoreOriginals(receiver, state);
            [state removeAllObjects];
        }
        return;
    }

    if ([applied isEqualToString:@"none"]) {
        YTKACEPlayerGlassSaveSurfaceOriginals(receiver, state);
    }
    YTKACEPlayerGlassSaveLayerOriginals(receiver, state);

    if ([wanted isEqualToString:@"dark"]) {
        if (glass != nil) {
            [glass removeFromSuperview];
            objc_setAssociatedObject(receiver, YTKACEPlayerGlassAssociation, nil,
                                     OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        for (UIView *layer in YTKACEFrostedLayers(receiver)) layer.alpha = 0.0;
        // Black 0.30 as the colour's own alpha (not the view's): over
        // the 60% overlay scrim this reads as ~72% effective dim, the
        // YTLite-era play-circle measurement. The capsule radius keeps
        // the circle / pill rounding the blur used to provide.
        receiver.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.30];
        const CGFloat capsule = MIN(CGRectGetWidth(receiver.bounds), CGRectGetHeight(receiver.bounds)) * 0.5;
        if (capsule > 0.0) receiver.layer.cornerRadius = capsule;
        state[@"applied"] = @"dark";
        return;
    }

    if (glass == nil) {
        Class effectClass = NSClassFromString(@"UIGlassEffect");
        SEL styleSelector = NSSelectorFromString(@"effectWithStyle:");
        UIVisualEffect *effect = [effectClass respondsToSelector:styleSelector]
            ? ((id (*)(id, SEL, NSInteger))objc_msgSend)(effectClass, styleSelector, 0)
            : [effectClass new];
        if (effect == nil) return;
        glass = [[UIVisualEffectView alloc] initWithEffect:effect];
        glass.userInteractionEnabled = NO;
        glass.layer.cornerCurve = kCACornerCurveContinuous;
        glass.clipsToBounds = YES;
        objc_setAssociatedObject(receiver, YTKACEPlayerGlassAssociation, glass, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    // Wanted glass. Coming from the dark pill, undo its own background
    // first; the native layers stay suppressed, as glass suppresses
    // them too.
    if ([applied isEqualToString:@"dark"]) {
        id bg = state[@"bg"];
        receiver.backgroundColor = (bg == nil || bg == (id)NSNull.null) ? nil : (UIColor *)bg;
        if (state[@"radius"] != nil) receiver.layer.cornerRadius = [state[@"radius"] doubleValue];
    }
    for (UIView *layer in YTKACEFrostedLayers(receiver)) layer.alpha = 0.0;
    if (glass.superview != receiver) [receiver insertSubview:glass atIndex:0];
    glass.frame = receiver.bounds;
    CGFloat radius = receiver.layer.cornerRadius;
    CGFloat capsule = MIN(CGRectGetWidth(receiver.bounds), CGRectGetHeight(receiver.bounds)) * 0.5;
    glass.layer.cornerRadius = radius > 0.0 ? MIN(radius, capsule) : capsule;
    receiver.backgroundColor = UIColor.clearColor;
    state[@"applied"] = @"glass";
}

static void YTKACEFrostedLayout(UIView *receiver, SEL selector) {
    if (OriginalFrostedLayout != NULL) ((void (*)(id, SEL))OriginalFrostedLayout)(receiver, selector);
    YTKACEApplyFrostedGlass(receiver);
}

static void YTKACEFrostedMoveToWindow(UIView *receiver, SEL selector) {
    if (OriginalFrostedMoveToWindow != NULL) ((void (*)(id, SEL))OriginalFrostedMoveToWindow)(receiver, selector);
    if (receiver.window != nil) [receiver setNeedsLayout];
}

__attribute__((constructor)) static void YTKACEInstallPlayerGlass(void) {
    if (!YTKACELiquidGlassAvailable()) return;
    YTKACEInstallInstanceHook(@"YTFrostedGlassView", @"layoutSubviews",
                              (IMP)YTKACEFrostedLayout, &OriginalFrostedLayout);
    YTKACEInstallInstanceHook(@"YTFrostedGlassView", @"didMoveToWindow",
                              (IMP)YTKACEFrostedMoveToWindow, &OriginalFrostedMoveToWindow);
}
