#import "../../YTKACE.h"
#import "../../Runtime/Hooking.h"
#import "../../Runtime/Preferences.h"

#import <UIKit/UIKit.h>
#import <objc/message.h>
#import <objc/runtime.h>

static IMP OriginalFrostedLayout;
static IMP OriginalFrostedMoveToWindow;
static const void *YTKACEPlayerGlassAssociation = &YTKACEPlayerGlassAssociation;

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

static void YTKACEApplyFrostedGlass(UIView *receiver) {
    UIVisualEffectView *glass = objc_getAssociatedObject(receiver, YTKACEPlayerGlassAssociation);
    BOOL enabled = YTKACELiquidGlassAvailable() && YTKACEFeatureEnabled(@"YTKACE.Preference.Glass.Player");
    UIView *parent = receiver.superview;
    BOOL scrubbing = [parent isKindOfClass:NSClassFromString(@"WatchScrubbedTimestampView")];
    BOOL dark = scrubbing;
    if (!enabled) {
        for (UIView *v = parent; v && !dark; v = v.superview) {
            dark = [v isKindOfClass:NSClassFromString(@"YTPlaybackButton")] ||
                   [v isKindOfClass:NSClassFromString(@"YTTransportControlsButtonView")] ||
                   [v isKindOfClass:NSClassFromString(@"YTFullscreenActionsView")];
        }
    }
    BOOL wanted = enabled && !scrubbing && YTKACEInPlayerControls(receiver);
    static char originalColorKey, originalAlphaKey, radiusKey;
    id color = objc_getAssociatedObject(receiver, &originalColorKey);
    NSNumber *savedRadius = objc_getAssociatedObject(receiver, &radiusKey);
    if (savedRadius && !dark) {
        receiver.layer.cornerRadius = savedRadius.doubleValue;
        objc_setAssociatedObject(receiver, &radiusKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    NSMapTable *alphas = objc_getAssociatedObject(receiver, &originalAlphaKey);
    if (!wanted && !dark) {
        [glass removeFromSuperview];
        if (color) receiver.backgroundColor = color == NSNull.null ? nil : color;
        for (UIView *layer in alphas) layer.alpha = [[alphas objectForKey:layer] doubleValue];
        objc_setAssociatedObject(receiver, &originalColorKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(receiver, &originalAlphaKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return;
    }
    if (!color) {
        objc_setAssociatedObject(receiver, &originalColorKey, receiver.backgroundColor ?: (id)NSNull.null, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        alphas = [NSMapTable weakToStrongObjectsMapTable];
        objc_setAssociatedObject(receiver, &originalAlphaKey, alphas, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    for (UIView *layer in YTKACEFrostedLayers(receiver)) {
        if (![alphas objectForKey:layer]) [alphas setObject:@(layer.alpha) forKey:layer];
        layer.alpha = 0;
    }
    if (dark) {
        [glass removeFromSuperview];
        if (!savedRadius) objc_setAssociatedObject(receiver, &radiusKey, @(receiver.layer.cornerRadius), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        receiver.layer.cornerRadius = MIN(CGRectGetWidth(receiver.bounds), CGRectGetHeight(receiver.bounds)) / 2;
        receiver.backgroundColor = [UIColor colorWithWhite:0 alpha:scrubbing ? 0.68 : 0.30];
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
    for (UIView *layer in YTKACEFrostedLayers(receiver)) layer.alpha = 0.0;
    if (glass.superview != receiver) [receiver insertSubview:glass atIndex:0];
    glass.frame = receiver.bounds;
    CGFloat radius = receiver.layer.cornerRadius;
    CGFloat capsule = MIN(CGRectGetWidth(receiver.bounds), CGRectGetHeight(receiver.bounds)) * 0.5;
    glass.layer.cornerRadius = radius > 0.0 ? MIN(radius, capsule) : capsule;
    receiver.backgroundColor = UIColor.clearColor;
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
    YTKACEInstallInstanceHook(@"YTFrostedGlassView", @"layoutSubviews",
                              (IMP)YTKACEFrostedLayout, &OriginalFrostedLayout);
    YTKACEInstallInstanceHook(@"YTFrostedGlassView", @"didMoveToWindow",
                              (IMP)YTKACEFrostedMoveToWindow, &OriginalFrostedMoveToWindow);
}
