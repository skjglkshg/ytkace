#import "../../YTKACE.h"
#include "WatchInset.hpp"
#import "../../Runtime/Hooking.h"
#import "../../Runtime/Preferences.h"
#import "../Interface/NavigationVisibility.h"
#import "../Downloads/DownloadLog.h"

#import <UIKit/UIKit.h>
#import <objc/message.h>
#import <objc/runtime.h>

static NSMutableDictionary<NSString *, NSValue *> *YTKACEOLEDOriginals;
static IMP OriginalActionSheetDidAppear;
static IMP OriginalActionSheetWillAppear;
static IMP OriginalActionSheetDidLayout;
static IMP OriginalLiveChatDidLayout;
static IMP OriginalFeedBackdropUpdateBackground;
static IMP OriginalFeedHeaderUpdateBackground;
static IMP OriginalHomeHeaderLayout;
static IMP OriginalSubscriptionsAvatarsDidLayout;
static IMP OriginalSubscriptionsDrawerDidLayout;
static IMP OriginalAppTraitChanged;
static IMP OriginalAppStatusBarStyle;
static IMP OriginalWatchLayerLayout;
static IMP OriginalWatchStatusBackground;
static IMP OriginalWatchCinematicSnapshot;
static IMP OriginalWatchCinematicColor;
static IMP OriginalWatchNextBackground;
static IMP OriginalWatchLayout;
static IMP OriginalCinematicAllowed;
static IMP OriginalCinematicAnimate;
static IMP OriginalFullscreenAmbient;
static IMP OriginalFullscreenRotationAmbient;
static char YTKACEBlackWatchStatusKey;
static char YTKACEBlackWatchNextKey;

static NSValue *YTKACEOLEDValue(IMP implementation) {
    return [NSValue value:&implementation withObjCType:@encode(IMP)];
}

static IMP YTKACEOLEDImplementation(NSValue *value) {
    IMP implementation = NULL;
    [value getValue:&implementation];
    return implementation;
}

static NSString *YTKACEOLEDOriginalKey(id receiver, SEL selector) {
    BOOL classMethod = object_isClass(receiver);
    Class cls = classMethod ? receiver : [receiver class];
    return [NSString stringWithFormat:@"%@|%@|%@",
            classMethod ? @"+" : @"-",
            NSStringFromClass(cls),
            NSStringFromSelector(selector)];
}

static UIColor *YTKACEOLEDColor(id receiver, SEL selector) {
    IMP original = YTKACEOLEDImplementation(
        YTKACEOLEDOriginals[YTKACEOLEDOriginalKey(receiver, selector)]
    );
    UIColor *base = original == NULL
        ? nil
        : ((id (*)(id, SEL))original)(receiver, selector);
    // light mode: leave YouTube's colors alone
    if (!YTKACEOLEDActive(nil)) return base;
    __weak id weakReceiver = receiver;
    return [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *traits) {
        if (YTKACEOLEDActive(traits)) return UIColor.blackColor;
        id target = weakReceiver;
        UIColor *current = target == nil || original == NULL
            ? base
            : ((id (*)(id, SEL))original)(target, selector);
        return current == nil ? [UIColor.systemBackgroundColor
            resolvedColorWithTraitCollection:traits]
            : [current resolvedColorWithTraitCollection:traits];
    }];
}

static BOOL YTKACEOLEDViewFlag(UIView *view, SEL selector) {
    return [view respondsToSelector:selector] && ((BOOL (*)(id, SEL))objc_msgSend)(view, selector);
}

static id YTKACEOLEDObject(id receiver, SEL selector) {
    return [receiver respondsToSelector:selector] ? ((id (*)(id, SEL))objc_msgSend)(receiver, selector) : nil;
}

static BOOL YTKACEOLEDLandscape(UIView *view) {
    UIWindow *window = view.window;
    UIInterfaceOrientation orientation = window.windowScene.interfaceOrientation;
    if (orientation == UIInterfaceOrientationUnknown) {
        return CGRectGetWidth(window.bounds) > CGRectGetHeight(window.bounds);
    }
    return UIInterfaceOrientationIsLandscape(orientation);
}

static char portraitTransitionKey, watchLandscapeKey, watchFullscreenKey;
static BOOL ReturningToPortrait(UIView *view) {
    return view.window && objc_getAssociatedObject(view.window, &portraitTransitionKey) &&
           YTKACEOLEDActive(view.traitCollection);
}

static BOOL YTKACEOLEDUseBlackFullscreenBackdrop(UIView *watch) {
    return ReturningToPortrait(watch) || (YTKACEOLEDActive(watch.traitCollection) && YTKACEOLEDLandscape(watch) &&
        YTKACEOLEDViewFlag(watch, NSSelectorFromString(@"isFullscreen")));
}

static BOOL YTKACEOLEDFullscreenAmbient(UIView *watch, SEL selector) {
    return !YTKACEOLEDUseBlackFullscreenBackdrop(watch) &&
        ((BOOL (*)(id, SEL))OriginalFullscreenAmbient)(watch, selector);
}

static BOOL YTKACEOLEDFullscreenRotationAmbient(UIView *watch, SEL selector) {
    return !YTKACEOLEDUseBlackFullscreenBackdrop(watch) &&
        ((BOOL (*)(id, SEL))OriginalFullscreenRotationAmbient)(watch, selector);
}

static BOOL YTKACEOLEDEmbeddedWatch(UIView *watch) {
    if (![watch isKindOfClass:UIView.class] || watch.window == nil || !YTKACEOLEDActive(watch.traitCollection) ||
        YTKACEOLEDViewFlag(watch, NSSelectorFromString(@"isFullscreen"))) return NO;
    id setting = YTKACEPreferenceObject(@"YTKACE.Preference.App.LayoutIdiom");
    NSInteger layout = [setting respondsToSelector:@selector(integerValue)] ? [setting integerValue] : 0;
    BOOL tablet = layout == 2 || (layout == 0 &&
        (watch.traitCollection.userInterfaceIdiom == UIUserInterfaceIdiomPad ||
         YTKACEFeatureEnabled(@"YTKACE.Preference.App.iPadLayout")));
    return tablet || !YTKACEOLEDLandscape(watch);
}

static void YTKACEApplyOLEDBackground(UIView *view, BOOL active, BOOL surface);
static NSHashTable<UIView *> *watchSurfaces;
static char watchWindowKey, watchEffectsKey;
static NSUInteger watchRefreshGeneration;

// Do not paint over controls. Only suppress the native lighting layers owned
// by the watch surfaces, restoring their original visibility on exit.
static void YTKACEWatchEffects(UIView *owner, UIView *surface, BOOL active) {
    NSHashTable<CALayer *> *hidden = objc_getAssociatedObject(owner, &watchEffectsKey);
    if (!active || !surface) {
        for (CALayer *layer in hidden.allObjects) layer.hidden = NO;
        objc_setAssociatedObject(owner, &watchEffectsKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return;
    }
    for (unsigned i = 0; i < (owner == surface ? 1u : 2u); ++i) {
        UIView *host = i == 0 ? owner : surface;
        for (CALayer *layer in host.layer.sublayers) {
            if (layer.hidden) continue;
            NSString *name = NSStringFromClass([layer.delegate class]).lowercaseString;
            BOOL lighting = [name containsString:@"cinematic"] || [name containsString:@"ambient"];
            BOOL gradient = host == surface && [layer isKindOfClass:CAGradientLayer.class] &&
                CGRectGetWidth(layer.frame) >= CGRectGetWidth(host.bounds) * 0.75;
            if ((!lighting && !gradient) || layer == surface.layer) continue;
            if (lighting && [layer.delegate isKindOfClass:UIView.class] &&
                [surface isDescendantOfView:(UIView *)layer.delegate]) continue;
            if (!hidden) {
                hidden = [NSHashTable weakObjectsHashTable];
                objc_setAssociatedObject(owner, &watchEffectsKey, hidden, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
            [hidden addObject:layer];
            layer.hidden = YES;
        }
    }
}

// Layout can finish before YouTube attaches the lighting controller. Give
// newly attached players and foreground transitions a bounded second pass.
static void YTKACETrackWatch(UIView *view) {
    if (!view.window) return;
    if (!watchSurfaces) watchSurfaces = [NSHashTable weakObjectsHashTable];
    if (objc_getAssociatedObject(view, &watchWindowKey)) return;
    [watchSurfaces addObject:view];
    objc_setAssociatedObject(view, &watchWindowKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    __weak UIView *weakView = view;
    for (NSNumber *delay in @[@0.15, @0.7, @2.0]) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay.doubleValue * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            UIView *current = weakView;
            if (current.window && YTKACEOLEDActive(current.traitCollection)) [current setNeedsLayout];
        });
    }
}

static void YTKACERefreshWatchSurfaces(void) {
    NSUInteger generation = ++watchRefreshGeneration;
    for (NSNumber *delay in @[@0, @0.2, @0.85]) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay.doubleValue * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            if (generation != watchRefreshGeneration) return;
            for (UIView *view in watchSurfaces.allObjects) {
                if (view.window) [view setNeedsLayout];
            }
        });
    }
}

// Observe only layers owned by the compact subscriptions header or the
// expanded player's status area. Coalesce changes onto the main queue.
static char surfaceObserverKey;
static void YTKACEPaintStrip(UIView *strip);
static void YTKACEOLEDWatchStatusBackground(UIView *layerView, SEL selector);

@interface YTKACEOLEDSurfaceObserver : NSObject
@property(nonatomic, weak) UIView *owner;
@property(nonatomic, weak) UIView *statusBar;
@property(nonatomic) BOOL watchStatus;
@property(nonatomic) BOOL painting;
- (void)scheduleUpdate;
- (void)trackLayers:(NSSet<CALayer *> *)layers;
@end

@implementation YTKACEOLEDSurfaceObserver {
    NSHashTable<CALayer *> *_observed;
    BOOL _queued;
}

- (void)trackLayers:(NSSet<CALayer *> *)layers {
    // Stable layouts need neither a snapshot array nor a second KVO pass.
    if (_observed.count == layers.count) {
        BOOL same = YES;
        for (CALayer *layer in layers) {
            if (![_observed containsObject:layer]) { same = NO; break; }
        }
        if (same) return;
    }
    if (!_observed) _observed = [NSHashTable weakObjectsHashTable];
    for (CALayer *layer in _observed.allObjects) {
        if ([layers containsObject:layer]) continue;
        [layer removeObserver:self forKeyPath:@"backgroundColor" context:&surfaceObserverKey];
        [layer removeObserver:self forKeyPath:@"sublayers" context:&surfaceObserverKey];
        [layer removeObserver:self forKeyPath:@"hidden" context:&surfaceObserverKey];
        [layer removeObserver:self forKeyPath:@"bounds" context:&surfaceObserverKey];
        [_observed removeObject:layer];
    }
    for (CALayer *layer in layers) {
        if ([_observed containsObject:layer]) continue;
        [layer addObserver:self forKeyPath:@"backgroundColor" options:0 context:&surfaceObserverKey];
        [layer addObserver:self forKeyPath:@"sublayers" options:0 context:&surfaceObserverKey];
        [layer addObserver:self forKeyPath:@"hidden" options:0 context:&surfaceObserverKey];
        [layer addObserver:self forKeyPath:@"bounds" options:(NSKeyValueObservingOptionOld | NSKeyValueObservingOptionNew) context:&surfaceObserverKey];
        [_observed addObject:layer];
    }
}

- (void)scheduleUpdate {
    if (_painting || _queued || !_owner.window) return;
    _queued = YES;
    __weak YTKACEOLEDSurfaceObserver *weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        YTKACEOLEDSurfaceObserver *observer = weakSelf;
        if (!observer) return;
        observer->_queued = NO;
        UIView *owner = observer.owner;
        if (!owner.window || objc_getAssociatedObject(owner, &surfaceObserverKey) != observer) return;
        if (observer.watchStatus) {
            YTKACEOLEDWatchStatusBackground(owner, NSSelectorFromString(@"updateStatusBarBackgroundColor"));
        } else {
            YTKACEPaintStrip(owner);
        }
    });
}

- (void)observeValueForKeyPath:(NSString *)keyPath ofObject:(id)object
                        change:(NSDictionary<NSKeyValueChangeKey, id> *)change context:(void *)context {
    if (context != &surfaceObserverKey) {
        [super observeValueForKeyPath:keyPath ofObject:object change:change context:context];
    } else if ([keyPath isEqualToString:@"bounds"] &&
               [change[NSKeyValueChangeOldKey] isKindOfClass:NSValue.class] &&
               [change[NSKeyValueChangeNewKey] isKindOfClass:NSValue.class] &&
               CGSizeEqualToSize([change[NSKeyValueChangeOldKey] CGRectValue].size,
                                 [change[NSKeyValueChangeNewKey] CGRectValue].size)) {
        return;
    } else if (NSThread.isMainThread) {
        [self scheduleUpdate];
    } else {
        dispatch_async(dispatch_get_main_queue(), ^{ [self scheduleUpdate]; });
    }
}

- (void)dealloc {
    [self trackLayers:nil];
}
@end

static BOOL YTKACEOLEDEmbeddedStatus(UIView *layerView) {
    if (ReturningToPortrait(layerView)) return YES;
    id controller = YTKACEOLEDObject(layerView, NSSelectorFromString(@"watchViewController"));
    UIView *watch = YTKACEOLEDObject(controller, NSSelectorFromString(@"watchView"));
    return YTKACEOLEDViewFlag(layerView, NSSelectorFromString(@"isExpanded")) &&
        YTKACEOLEDEmbeddedWatch(watch);
}

static char rotationCoverKey, portraitInsetKey, watchInsetKey, watchReadyKey;

// Keep a local backing above ambient/snapshot siblings. It follows the
// expanded watch surface instead of covering the application window after
// rotation. The window's actual status area is the only rectangle painted.
static void PaintWatchInset(UIView *owner, UIView *status, BOOL black) {
    UIWindow *window = owner.window;
    CALayer *strip = objc_getAssociatedObject(owner, &watchInsetKey);
    UIView *player = YTKACEOLEDObject(YTKACEOLEDObject(owner, NSSelectorFromString(@"watchViewController")),
                                      NSSelectorFromString(@"watchView"));
    CGSize size = window.bounds.size;
    CGFloat inset = window.safeAreaInsets.top;
    if (inset < 20 && window) inset = [objc_getAssociatedObject(window, &portraitInsetKey) doubleValue];
    BOOL eligible = black && window && !owner.hidden && owner.alpha > .01 &&
        window.traitCollection.userInterfaceIdiom == UIUserInterfaceIdiomPhone &&
        YTKACEOLEDActive(owner.traitCollection) && status.window == window &&
        watch_inset::paint(true, YTKACEOLEDViewFlag(owner, NSSelectorFromString(@"isExpanded")),
            YTKACEOLEDViewFlag(player, NSSelectorFromString(@"isFullscreen")),
            size.width, size.height, inset, owner.bounds.size.width);
    CGRect area = eligible ? [status convertRect:status.bounds toView:window] : CGRectZero;
    if (!eligible || fabs(area.origin.y) > 2 || fabs(area.size.height-inset) > 2 ||
        area.size.width < size.width - 1) {
        if (strip) {
            [strip removeFromSuperlayer];
            objc_setAssociatedObject(owner, &watchInsetKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            YTKACEDebugLog(@"oled-inset", @"released");
        }
        return;
    }
    if (!strip) {
        strip = [CALayer layer];
        strip.zPosition = 1;
        strip.backgroundColor = UIColor.blackColor.CGColor;
        objc_setAssociatedObject(owner, &watchInsetKey, strip, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    CGRect frame = [owner convertRect:CGRectMake(0, 0, size.width, inset) fromView:window];
    if (strip.superlayer != owner.layer || !CGRectEqualToRect(frame,strip.frame)) {
        strip.frame = frame;
        if (strip.superlayer != owner.layer) [owner.layer addSublayer:strip];
        YTKACEDebugLog(@"oled-inset", @"expanded=1 area=%@ local=%d", NSStringFromCGRect(area),
                       strip.superlayer == owner.layer);
    }
}

static void YTKACEOLEDWatchStatusBackground(UIView *layerView, SEL selector) {
    BOOL black = YTKACEOLEDEmbeddedStatus(layerView);
    UIView *statusBar = YTKACEOLEDObject(layerView, NSSelectorFromString(@"statusBarView"));
    YTKACEOLEDSurfaceObserver *observer = objc_getAssociatedObject(layerView, &surfaceObserverKey);
    if (observer.painting) return;
    if (black && !observer) {
        observer = [YTKACEOLEDSurfaceObserver new];
        observer.owner = layerView;
        observer.watchStatus = YES;
        objc_setAssociatedObject(layerView, &surfaceObserverKey, observer, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    BOOL logStatus = YTKACEDebugLogsEnabled() && layerView.window != nil;
    BOOL priorBlack = logStatus && statusBar.layer.backgroundColor &&
        CGColorEqualToColor(statusBar.layer.backgroundColor, UIColor.blackColor.CGColor);
    observer.painting = YES;
    UIView *previous = observer.statusBar;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    if (previous && previous != statusBar) {
        YTKACEApplyOLEDBackground(previous, NO, YES);
        YTKACEWatchEffects(layerView, previous, NO);
    }
    observer.statusBar = statusBar;
    // The status view can be transparent or detached while the fullscreen
    // controller hands off to the embedded one. Paint behind the video too.
    YTKACEApplyOLEDBackground(layerView, ReturningToPortrait(layerView), YES);
    YTKACEApplyOLEDBackground(statusBar, black, YES);
    YTKACEWatchEffects(layerView, statusBar, black);
    PaintWatchInset(layerView, statusBar, black);
    if (black) {
        // A later ambient update can write to the CALayer without changing
        // the UIView's cached background or triggering layout.
        CALayer *layer = statusBar.layer;
        NSMutableSet<CALayer *> *layers = [NSMutableSet setWithObject:layerView.layer];
        if (layer && layer != layerView.layer) {
            [layers addObject:layer];
            if ([layer animationForKey:@"backgroundColor"]) [layer removeAnimationForKey:@"backgroundColor"];
            if (!layer.backgroundColor || !CGColorEqualToColor(layer.backgroundColor, UIColor.blackColor.CGColor))
                layer.backgroundColor = UIColor.blackColor.CGColor;
        }
        NSHashTable<CALayer *> *lighting = objc_getAssociatedObject(layerView, &watchEffectsKey);
        for (CALayer *effect in lighting) {
            if (effect.superlayer == layerView.layer || effect.superlayer == layer) [layers addObject:effect];
        }
        [observer trackLayers:layers];
    } else {
        [observer trackLayers:nil];
        objc_setAssociatedObject(layerView, &surfaceObserverKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    [CATransaction commit];
    observer.painting = NO;
    if (!black && OriginalWatchStatusBackground)
        ((void (*)(id, SEL))OriginalWatchStatusBackground)(layerView, selector);
    if (logStatus) {
        static char statusTraceKey;
        BOOL actual = statusBar.layer.backgroundColor &&
            CGColorEqualToColor(statusBar.layer.backgroundColor, UIColor.blackColor.CGColor);
        UIView *player = YTKACEOLEDObject(YTKACEOLEDObject(layerView, NSSelectorFromString(@"watchViewController")),
                                          NSSelectorFromString(@"watchView"));
        NSInteger bits = (black ? 1 : 0) | (priorBlack ? 2 : 0) | (actual ? 4 : 0) |
            (statusBar.window ? 8 : 0) | (statusBar.hidden ? 16 : 0) |
            (YTKACEOLEDViewFlag(layerView, NSSelectorFromString(@"isExpanded")) ? 32 : 0) |
            (YTKACEOLEDViewFlag(player, NSSelectorFromString(@"isFullscreen")) ? 64 : 0) |
            (YTKACEOLEDLandscape(layerView) ? 128 : 0);
        NSNumber *prior = objc_getAssociatedObject(layerView, &statusTraceKey);
        if (!prior || prior.integerValue != bits || (black && previous != statusBar)) {
            objc_setAssociatedObject(layerView, &statusTraceKey, @(bits), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            YTKACEDebugLog(@"oled-watch", @"target=%d before=%d after=%d attached=%d hidden=%d expanded=%d fullscreen=%d landscape=%d frame=%@ alpha=%.2f",
                black, priorBlack, actual, !!(bits&8), !!(bits&16), !!(bits&32), !!(bits&64),
                !!(bits&128), NSStringFromCGRect(statusBar.frame), statusBar.alpha);
        }
    }
    objc_setAssociatedObject(layerView, &YTKACEBlackWatchStatusKey, black ? @YES : nil,
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

// During rotation the player snapshot can be above the black statusBarView.
// Cover only the portrait status inset, without creating a touch target.
static void RotationCover(UIWindow *window, UIView *owner, NSString *phase) {
    if (!window) return;
    CALayer *cover = objc_getAssociatedObject(window, &rotationCoverKey);
    CGSize size = window.bounds.size;
    CGFloat inset = window.safeAreaInsets.top;
    if (inset < 20) inset = [objc_getAssociatedObject(window, &portraitInsetKey) doubleValue];
    BOOL show = owner && owner.window == window && !owner.hidden && owner.alpha > .01 &&
        size.height > size.width && inset >= 20 && inset <= 100 &&
        objc_getAssociatedObject(window, &portraitTransitionKey) && YTKACEOLEDActive(window.traitCollection);
    if (!show && !cover) return;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    if (show) {
        if (!cover) {
            cover = [CALayer layer];
            cover.backgroundColor = UIColor.blackColor.CGColor;
            cover.zPosition = 1;
            objc_setAssociatedObject(window, &rotationCoverKey, cover, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        cover.frame = CGRectMake(0, 0, size.width, inset);
        if (cover.superlayer != window.layer) [window.layer addSublayer:cover];
    } else {
        [cover removeFromSuperlayer];
        objc_setAssociatedObject(window, &rotationCoverKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    [CATransaction commit];
    if (YTKACEDebugLogsEnabled()) {
        UIView *status = YTKACEOLEDObject(owner, NSSelectorFromString(@"statusBarView"));
        YTKACEDebugLog(@"oled-cover", @"phase=%@ portrait=%d inset=%.1f attached=%d status=%@ top=%@",
            phase, size.height > size.width, inset, cover.superlayer == window.layer,
            NSStringFromCGRect([status convertRect:status.bounds toView:window]),
            NSStringFromClass(window.subviews.lastObject.class));
    }
}

static void RefreshRotationStatus(UIWindow *window, NSString *phase) {
    NSUInteger count = 0;
    UIView *owner = nil;
    for (UIView *view in watchSurfaces.allObjects) {
        if (![view isKindOfClass:NSClassFromString(@"YTWatchLayerView")]) continue;
        if (view.window != window) {
            if (!view.window) YTKACEApplyOLEDBackground(view, NO, YES);
            continue;
        }
        YTKACEOLEDWatchStatusBackground(view, NSSelectorFromString(@"updateStatusBarBackgroundColor"));
        if (!view.hidden && view.alpha > .01 &&
            (!owner || objc_getAssociatedObject(view, &watchInsetKey))) owner = view;
        ++count;
    }
    id token = objc_getAssociatedObject(window, &portraitTransitionKey);
    if (token && owner) {
        UIView *player = YTKACEOLEDObject(YTKACEOLEDObject(owner, NSSelectorFromString(@"watchViewController")),
                                          NSSelectorFromString(@"watchView"));
        CALayer *strip = objc_getAssociatedObject(owner, &watchInsetKey);
        BOOL ready = player && objc_getAssociatedObject(player, &watchReadyKey) == token;
        if (watch_inset::handoff(ready, YTKACEOLEDEmbeddedWatch(player), strip.superlayer == owner.layer,
                                 !YTKACEOLEDLandscape(owner))) {
            objc_setAssociatedObject(window, &portraitTransitionKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            YTKACEOLEDWatchStatusBackground(owner, NSSelectorFromString(@"updateStatusBarBackgroundColor"));
            phase = @"embedded";
        }
    }
    RotationCover(window, owner, phase);
    YTKACEDebugLog(@"oled-rotation", @"phase=%@ active=%d layers=%lu size=%@",
        phase, objc_getAssociatedObject(window, &portraitTransitionKey) != nil, (unsigned long)count, NSStringFromCGSize(window.bounds.size));
}

static void WatchRotation(UIWindow *window, BOOL portrait, BOOL confirmedExit, NSString *source,
                          id<UIViewControllerTransitionCoordinator> coordinator) {
    if (!window || !NSThread.isMainThread) return;
    if (!portrait) {
        if (objc_getAssociatedObject(window, &portraitTransitionKey)) {
            objc_setAssociatedObject(window, &portraitTransitionKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            RefreshRotationStatus(window, @"reverse");
        }
        return;
    }
    if (window.traitCollection.userInterfaceIdiom != UIUserInterfaceIdiomPhone ||
        !YTKACEOLEDActive(window.traitCollection)) return;
    BOOL landscape = window.bounds.size.width > window.bounds.size.height || YTKACEOLEDLandscape(window);
    if (!confirmedExit && !landscape && !ReturningToPortrait(window)) return;
    if (!coordinator && objc_getAssociatedObject(window, &portraitTransitionKey)) {
        RefreshRotationStatus(window, @"geometry");
        return;
    }
    YTKACEDebugLog(@"oled-rotation", @"trigger=%@ landscape=%d coordinator=%d", source, landscape, coordinator != nil);
    NSObject *token = [NSObject new];
    objc_setAssociatedObject(window, &portraitTransitionKey, token, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    RefreshRotationStatus(window, @"begin");
    __weak UIWindow *weakWindow = window;
    // Reacquire newly attached watch layers after an internal player swap.
    for (NSNumber *delay in @[@0, @80, @250, @500, @1000, @2000, @3200]) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, delay.intValue * NSEC_PER_MSEC),
                       dispatch_get_main_queue(), ^{
            UIWindow *current = weakWindow;
            if (current && objc_getAssociatedObject(current, &portraitTransitionKey) == token)
                RefreshRotationStatus(current, @"recheck");
        });
    }
    void (^finish)(NSString *) = ^(NSString *phase) {
        UIWindow *current = weakWindow;
        if (!current || objc_getAssociatedObject(current, &portraitTransitionKey) != token) return;
        objc_setAssociatedObject(current, &portraitTransitionKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        RefreshRotationStatus(current, phase);
    };
    [coordinator animateAlongsideTransition:^(id<UIViewControllerTransitionCoordinatorContext> context) {
        (void)context;
        UIWindow *current = weakWindow;
        if (current && objc_getAssociatedObject(current, &portraitTransitionKey) == token)
            RefreshRotationStatus(current, @"rotate");
    } completion:^(id<UIViewControllerTransitionCoordinatorContext> context) {
        if (context.isCancelled) finish(@"cancel");
        else {
            UIWindow *current = weakWindow;
            if (current && objc_getAssociatedObject(current, &portraitTransitionKey) == token)
                RefreshRotationStatus(current, @"coordinator");
        }
    }];
    // This is only a leak guard for an interrupted dismissal. A healthy
    // rotation releases the window cover in the embedded layout callback.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 5LL * NSEC_PER_SEC),
                   dispatch_get_main_queue(), ^{ finish(@"abandoned"); });
}

void YTKACEOLEDWatchTransition(UIWindow *window, CGSize size,
                               id<UIViewControllerTransitionCoordinator> coordinator) {
    // UIKit can already report portrait bounds at callback time.
    BOOL previousLandscape = [objc_getAssociatedObject(window, &watchLandscapeKey) boolValue];
    WatchRotation(window, size.height > size.width, previousLandscape, @"resize", coordinator);
}

void YTKACEOLEDOrientationIntent(UIWindow *window, BOOL portrait, NSString *source) {
    WatchRotation(window, portrait, [objc_getAssociatedObject(window, &watchFullscreenKey) boolValue], source, nil);
}

static void ObserveWatchGeometry(UIView *view, BOOL player) {
    UIWindow *window = view.window;
    if (!window || !YTKACEOLEDActive(view.traitCollection)) return;
    BOOL landscape = window.bounds.size.width > window.bounds.size.height;
    if (!landscape && window.safeAreaInsets.top >= 20 &&
        [objc_getAssociatedObject(window, &portraitInsetKey) doubleValue] != window.safeAreaInsets.top)
        objc_setAssociatedObject(window, &portraitInsetKey, @(window.safeAreaInsets.top), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    NSNumber *last = objc_getAssociatedObject(window, &watchLandscapeKey);
    if (!last || last.boolValue != landscape) {
        objc_setAssociatedObject(window, &watchLandscapeKey, @(landscape), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (last) WatchRotation(window, !landscape, YES, @"window", nil);
    }
    if (!player) return;
    BOOL fullscreen = YTKACEOLEDViewFlag(view, NSSelectorFromString(@"isFullscreen"));
    NSNumber *previous = objc_getAssociatedObject(window, &watchFullscreenKey);
    if (previous && previous.boolValue == fullscreen) return;
    objc_setAssociatedObject(window, &watchFullscreenKey, @(fullscreen), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    YTKACEDebugLog(@"oled-rotation", @"fullscreen=%d landscape=%d", fullscreen, landscape);
    if (fullscreen && objc_getAssociatedObject(window, &portraitTransitionKey))
        WatchRotation(window, NO, YES, @"fullscreen-enter", nil);
    if (previous.boolValue && !fullscreen)
        WatchRotation(window, YES, YES, @"fullscreen-exit", nil);
}

static void YTKACEOLEDWatchLayerLayout(UIView *layerView, SEL selector) {
    ObserveWatchGeometry(layerView, NO);
    BOOL hadInset = objc_getAssociatedObject(layerView, &watchInsetKey) != nil;
    ((void (*)(id, SEL))OriginalWatchLayerLayout)(layerView, selector);
    YTKACETrackWatch(layerView);
    // A user can minimize immediately while the old transition is still
    // running. Do not leave a window-level cover over the feed.
    if (hadInset && ReturningToPortrait(layerView) &&
        !YTKACEOLEDViewFlag(layerView, NSSelectorFromString(@"isExpanded"))) {
        WatchRotation(layerView.window, NO, YES, @"minimized", nil);
    }
    SEL update = NSSelectorFromString(@"updateStatusBarBackgroundColor");
    if (YTKACEOLEDEmbeddedStatus(layerView) || objc_getAssociatedObject(layerView, &YTKACEBlackWatchStatusKey)) {
        YTKACEOLEDWatchStatusBackground(layerView, update);
    }
}

static void YTKACEOLEDWatchCinematicSnapshot(UIView *layerView, SEL selector) {
    if (!YTKACEOLEDEmbeddedStatus(layerView)) {
        ((void (*)(id, SEL))OriginalWatchCinematicSnapshot)(layerView, selector);
    }
}

static UIColor *YTKACEOLEDWatchCinematicColor(UIView *watch, SEL selector) {
    if (ReturningToPortrait(watch) || YTKACEOLEDEmbeddedWatch(watch)) return UIColor.blackColor;
    return ((id (*)(id, SEL))OriginalWatchCinematicColor)(watch, selector);
}

static void YTKACEApplyWatchNext(UIView *watch, BOOL embedded) {
    BOOL owned = objc_getAssociatedObject(watch, &YTKACEBlackWatchNextKey) != nil;
    if (!embedded && !owned) return;
    UIView *wrapper = YTKACEOLEDObject(watch, NSSelectorFromString(@"watchNextWrapperView"));
    YTKACEApplyOLEDBackground(wrapper, embedded, YES);
    YTKACEWatchEffects(watch, wrapper, embedded);
    if (owned != embedded) objc_setAssociatedObject(watch, &YTKACEBlackWatchNextKey, embedded ? @YES : nil,
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static void YTKACEOLEDWatchNextBackground(UIView *watch, SEL selector) {
    ((void (*)(id, SEL))OriginalWatchNextBackground)(watch, selector);
    YTKACEApplyWatchNext(watch, YTKACEOLEDEmbeddedWatch(watch));
}

static void YTKACEOLEDWatchLayout(UIView *watch, SEL selector) {
    ObserveWatchGeometry(watch, YES);
    ((void (*)(id, SEL))OriginalWatchLayout)(watch, selector);
    if (!YTKACEOLEDViewFlag(watch, NSSelectorFromString(@"isFullscreen"))) {
        UIView *wrapper = YTKACEOLEDObject(watch, NSSelectorFromString(@"watchNextWrapperView"));
        if ([wrapper isKindOfClass:UIView.class]) YTKACERefreshInitialTitle(wrapper);
    }
    YTKACETrackWatch(watch);
    BOOL embedded = YTKACEOLEDEmbeddedWatch(watch);
    UIWindow *window = watch.window;
    id token = window ? objc_getAssociatedObject(window, &portraitTransitionKey) : nil;
    if (token && embedded && !YTKACEOLEDLandscape(watch) &&
        objc_getAssociatedObject(watch, &watchReadyKey) != token) {
        objc_setAssociatedObject(watch, &watchReadyKey, token, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        RefreshRotationStatus(window, @"watch-layout");
    }
    // The watch layer can finish layout before the player clears fullscreen.
    // Revisit the status surface only on transitions, never on every frame.
    static char embeddedTransitionKey;
    NSNumber *previousMode = objc_getAssociatedObject(watch, &embeddedTransitionKey);
    if (!previousMode || previousMode.boolValue != embedded) {
        objc_setAssociatedObject(watch, &embeddedTransitionKey, @(embedded), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (embedded && watch.window) YTKACERefreshWatchSurfaces();
    }
    if (YTKACEDebugLogsEnabled()) {
        static char watchStateKey;
        NSNumber *last = objc_getAssociatedObject(watch, &watchStateKey);
        if (!last || last.boolValue != embedded) {
            YTKACEDebugLog(@"feed-player", @"embeddedOLED=%d watch=%.0fx%.0f", embedded,
                           CGRectGetWidth(watch.bounds), CGRectGetHeight(watch.bounds));
            objc_setAssociatedObject(watch, &watchStateKey, @(embedded), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    }
    YTKACEApplyWatchNext(watch, embedded);
}

static BOOL YTKACEOLEDWatchCinematicDisabled(id controller) {
    id responder = YTKACEOLEDObject(controller, NSSelectorFromString(@"parentResponder"));
    UIView *watch = YTKACEOLEDObject(responder, NSSelectorFromString(@"watchView"));
    if (![watch isKindOfClass:UIView.class]) {
        UIView *view = YTKACEOLEDObject(controller, @selector(viewIfLoaded));
        Class watchClass = NSClassFromString(@"YTWatchView");
        while (view && ![view isKindOfClass:watchClass]) view = view.superview;
        watch = view;
    }
    return ReturningToPortrait(watch) || YTKACEOLEDEmbeddedWatch(watch);
}

static BOOL YTKACEOLEDCinematicAllowed(id controller, SEL selector) {
    return !YTKACEOLEDWatchCinematicDisabled(controller) &&
        ((BOOL (*)(id, SEL))OriginalCinematicAllowed)(controller, selector);
}

static void YTKACEOLEDCinematicAnimate(id controller, SEL selector, double alpha, double duration) {
    if (YTKACEOLEDWatchCinematicDisabled(controller)) {
        alpha = 0.0;
        duration = 0.0;
    }
    ((void (*)(id, SEL, double, double))OriginalCinematicAnimate)(controller, selector, alpha, duration);
}

static void YTKACERefreshStatusBars(UIViewController *controller) {
    if (controller == nil) return;
    [controller setNeedsStatusBarAppearanceUpdate];
    if ([controller isKindOfClass:UINavigationController.class]) {
        YTKACERefreshStatusBars(((UINavigationController *)controller).visibleViewController);
    } else if ([controller isKindOfClass:UITabBarController.class]) {
        YTKACERefreshStatusBars(((UITabBarController *)controller).selectedViewController);
    }
    YTKACERefreshStatusBars(controller.presentedViewController);
}

static NSInteger YTKACEAppStatusBarStyle(UIViewController *receiver,
                                         SEL selector) {
    NSInteger original = OriginalAppStatusBarStyle == NULL
        ? UIStatusBarStyleDefault
        : ((NSInteger (*)(id, SEL))OriginalAppStatusBarStyle)(receiver, selector);
    if (!YTKACEFeatureEnabled(YTKACEOLEDKey)) return original;
    UIUserInterfaceStyle style = receiver.traitCollection.userInterfaceStyle;
    NSInteger result = style == UIUserInterfaceStyleDark
        ? UIStatusBarStyleLightContent
        : UIStatusBarStyleDarkContent;
    return result;
}

static void YTKACEAppTraitChanged(UIViewController *receiver,
                                  SEL selector,
                                  UITraitCollection *previous) {
    if (OriginalAppTraitChanged != NULL) {
        ((void (*)(id, SEL, id))OriginalAppTraitChanged)(receiver, selector, previous);
    }
    if (previous != nil &&
        ![receiver.traitCollection
            hasDifferentColorAppearanceComparedToTraitCollection:previous]) return;
    if (!YTKACEFeatureEnabled(YTKACEOLEDKey)) return;
    [receiver setNeedsStatusBarAppearanceUpdate];
    [receiver.view setNeedsLayout];
    YTKACERefreshNavigationAppearance();
    dispatch_async(dispatch_get_main_queue(), ^{
        for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
            if (![scene isKindOfClass:UIWindowScene.class] ||
                scene.activationState != UISceneActivationStateForegroundActive) continue;
            for (UIWindow *window in ((UIWindowScene *)scene).windows) {
                YTKACERefreshStatusBars(window.rootViewController);
                [window setNeedsLayout];
            }
        }
        YTKACERefreshNavigationAppearance();
    });
}

static void YTKACEInstallColorHook(NSString *className,
                                   NSString *selectorName,
                                   BOOL classMethod) {
    IMP original = NULL;
    BOOL installed = classMethod
        ? YTKACEInstallClassHook(className,
                                selectorName,
                                (IMP)YTKACEOLEDColor,
                                &original)
        : YTKACEInstallInstanceHook(className,
                                   selectorName,
                                   (IMP)YTKACEOLEDColor,
                                   &original);
    if (!installed || original == NULL) return;
    NSString *key = [NSString stringWithFormat:@"%@|%@|%@",
                     classMethod ? @"+" : @"-",
                     className,
                     selectorName];
    if (YTKACEOLEDOriginals[key] == nil) {
        YTKACEOLEDOriginals[key] = YTKACEOLEDValue(original);
    }
}

static void YTKACECollectQualityLabels(UIView *view,
                                       NSMutableArray<UILabel *> *labels) {
    if ([view isKindOfClass:UILabel.class]) {
        UILabel *label = (UILabel *)view;
        NSString *text = label.text ?: @"";
        NSRegularExpression *pattern = [NSRegularExpression
            regularExpressionWithPattern:@"^\\s*\\d{3,4}p(?:60)?" options:0 error:nil];
        if ([text localizedCaseInsensitiveContainsString:@"quality"] ||
            [pattern firstMatchInString:text options:0
                range:NSMakeRange(0, text.length)] != nil) {
            [labels addObject:label];
        }
    }
    for (UIView *child in view.subviews) {
        YTKACECollectQualityLabels(child, labels);
    }
}

static UIView *YTKACECommonAncestor(NSArray<UIView *> *views, UIView *limit) {
    UIView *candidate = views.firstObject;
    while (candidate != nil && candidate != limit.superview) {
        BOOL containsAll = YES;
        for (UIView *view in views) {
            if (view != candidate && ![view isDescendantOfView:candidate]) {
                containsAll = NO;
                break;
            }
        }
        if (containsAll) return candidate;
        candidate = candidate.superview;
    }
    return nil;
}

static void YTKACEBlackenQualitySurface(UIView *view) {
    if ([view isKindOfClass:UIVisualEffectView.class]) {
        UIVisualEffectView *effect = (UIVisualEffectView *)view;
        effect.effect = nil;
        effect.contentView.backgroundColor = UIColor.blackColor;
    }
    UIColor *background = view.backgroundColor;
    CGFloat alpha = background == nil ? 0.0 : CGColorGetAlpha(background.CGColor);
    if (alpha > 0.01 || [view isKindOfClass:UITableView.class] ||
        [view isKindOfClass:UICollectionView.class]) {
        view.backgroundColor = UIColor.blackColor;
    }
    if ([view isKindOfClass:UILabel.class]) {
        ((UILabel *)view).textColor = UIColor.whiteColor;
    }
    for (UIView *child in view.subviews) {
        YTKACEBlackenQualitySurface(child);
    }
}

// The sheet's own dark gray surface: opaque, neutral and dark. Filled buttons (white in dark
// mode), highlighted rows and thumbnails aren't, so they keep their colors.
static BOOL YTKACEIsDarkGraySurface(UIColor *color, UITraitCollection *traits) {
    if (color == nil) return NO;
    color = [color resolvedColorWithTraitCollection:traits];
    CGFloat red = 0.0, green = 0.0, blue = 0.0, alpha = 0.0, white = 0.0;
    if ([color getRed:&red green:&green blue:&blue alpha:&alpha]) {
        if (fabs(red - green) > 0.04 || fabs(green - blue) > 0.04) return NO;
        white = (red + green + blue) / 3.0;
    } else if (![color getWhite:&white alpha:&alpha]) {
        return NO;
    }
    return alpha > 0.9 && white > 0.01 && white < 0.25;
}

static void YTKACEBlackenELMSurface(UIView *view,
                                    CGFloat minimumWidth,
                                    CGFloat minimumHeight) {
    if ([NSStringFromClass(view.class) isEqualToString:@"_ASDisplayView"] &&
        CGRectGetWidth(view.bounds) >= minimumWidth &&
        CGRectGetHeight(view.bounds) >= minimumHeight &&
        YTKACEIsDarkGraySurface(view.backgroundColor, view.traitCollection)) {
        view.backgroundColor = UIColor.blackColor;
        @try {
            id node = [view valueForKey:@"asyncdisplaykit_node"];
            [node setValue:UIColor.blackColor forKey:@"backgroundColor"];
        } @catch (__unused NSException *exception) {
        }
    }
    for (UIView *child in view.subviews) {
        YTKACEBlackenELMSurface(child, minimumWidth, minimumHeight);
    }
}

static void YTKACEStyleELM(UIViewController *controller) {
    if (!YTKACEOLEDActive(controller.traitCollection)) return;
    if (YTKACELiquidGlassAvailable() &&
        YTKACEFeatureEnabled(@"YTKACE.Preference.Glass.Menus")) return;
    UIView *root = controller.view;
    YTKACEBlackenELMSurface(root, MIN(CGRectGetWidth(root.bounds) * 0.9, 280.0), 40.0);
}

static void YTKACEStyleLegacyQualitySurface(UIViewController *controller) {
    if (!YTKACEOLEDActive(controller.traitCollection)) return;
    if (YTKACELiquidGlassAvailable() &&
        YTKACEFeatureEnabled(@"YTKACE.Preference.Glass.Menus")) return;
    UIView *root = controller.view;
    dispatch_async(dispatch_get_main_queue(), ^{
        NSMutableArray<UILabel *> *labels = [NSMutableArray array];
        YTKACECollectQualityLabels(root, labels);
        NSUInteger qualityRows = 0;
        for (UILabel *label in labels) {
            if ([label.text rangeOfString:@"p"].location != NSNotFound) qualityRows++;
        }
        if (qualityRows < 2) return;
        UIView *surface = YTKACECommonAncestor(labels, root);
        if (surface == nil || surface == root) return;
        surface.backgroundColor = UIColor.blackColor;
        YTKACEBlackenQualitySurface(surface);
    });
}

static void YTKACEActionSheetWillAppear(id receiver, SEL selector, BOOL animated) {
    if (OriginalActionSheetWillAppear != NULL) {
        ((void (*)(id, SEL, BOOL))OriginalActionSheetWillAppear)(
            receiver, selector, animated);
    }
    if (![receiver isKindOfClass:UIViewController.class]) return;
    YTKACEStyleELM(receiver);
}

static void YTKACEActionSheetDidLayout(id receiver, SEL selector) {
    if (OriginalActionSheetDidLayout != NULL) {
        ((void (*)(id, SEL))OriginalActionSheetDidLayout)(receiver, selector);
    }
    if (![receiver isKindOfClass:UIViewController.class]) return;
    YTKACEStyleELM(receiver);
}

static void YTKACEActionSheetDidAppear(id receiver, SEL selector, BOOL animated) {
    if (OriginalActionSheetDidAppear != NULL) {
        ((void (*)(id, SEL, BOOL))OriginalActionSheetDidAppear)(
            receiver, selector, animated);
    }
    if (![receiver isKindOfClass:UIViewController.class]) return;
    YTKACEStyleLegacyQualitySurface(receiver);
}

static BOOL YTKACEIsDarkSurfaceColor(UIColor *color, UITraitCollection *traits) {
    CGFloat red, green, blue, alpha;
    UIColor *resolved = [color resolvedColorWithTraitCollection:traits];
    if (![resolved getRed:&red green:&green blue:&blue alpha:&alpha] || alpha < 0.95) return NO;
    const CGFloat lightest = MAX(red, MAX(green, blue));
    const CGFloat darkest = MIN(red, MIN(green, blue));
    return lightest <= 0.30 && lightest - darkest <= 0.02;
}

static void YTKACEApplyOLEDBackground(UIView *view, BOOL active, BOOL surface) {
    static char baselineKey;
    if (!view) return;
    id baseline = objc_getAssociatedObject(view, &baselineKey);
    if (!active && !baseline) return;
    UIColor *color = view.backgroundColor;
    if (active && color == UIColor.blackColor) return;

    if (!active || (!surface && !YTKACEIsDarkSurfaceColor(color, view.traitCollection))) {
        if (baseline) {
            if ([color isEqual:UIColor.blackColor]) view.backgroundColor = baseline == NSNull.null ? nil : baseline;
            objc_setAssociatedObject(view, &baselineKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        return;
    }

    if (![color isEqual:UIColor.blackColor]) {
        // YouTube can reset the surface when it reloads the chat or changes theme.
        objc_setAssociatedObject(view, &baselineKey, color ?: (id)NSNull.null, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        view.backgroundColor = UIColor.blackColor;
    }
}

static UIView *YTKACEOLEDViewIvar(UIView *owner, const char *name) {
    Ivar field = class_getInstanceVariable(owner.class, name);
    id value = field && ivar_getTypeEncoding(field)[0] == '@'
        ? object_getIvar(owner, field) : nil;
    return [value isKindOfClass:UIView.class] ? value : nil;
}

static void YTKACEBlackenFeedHeaderTint(UIView *view) {
    if (view == nil || !YTKACEOLEDActive(view.traitCollection)) return;
    UIColor *color = [view.backgroundColor resolvedColorWithTraitCollection:view.traitCollection];
    CGFloat red, green, blue, alpha;
    if (![color getRed:&red green:&green blue:&blue alpha:&alpha] || alpha <= 0.0) return;
    CGFloat lightest = MAX(red, MAX(green, blue));
    CGFloat darkest = MIN(red, MIN(green, blue));
    if (lightest > 0.0 && lightest <= 0.30 && lightest - darkest <= 0.02) {
        view.backgroundColor = [UIColor.blackColor colorWithAlphaComponent:alpha];
    }
}

static void YTKACEFeedBackdropUpdateBackground(UIView *combo, SEL selector) {
    ((void (*)(id, SEL))OriginalFeedBackdropUpdateBackground)(combo, selector);
    // The tint sits behind the header. YouTube animates its opacity and mask.
    YTKACEBlackenFeedHeaderTint(YTKACEOLEDViewIvar(combo, "_blurOpacityView"));
}

static void YTKACEFeedHeaderUpdateBackground(UIView *header, SEL selector) {
    ((void (*)(id, SEL))OriginalFeedHeaderUpdateBackground)(header, selector);
    // In the frosted style the header's own background is clear.
    YTKACEBlackenFeedHeaderTint(header);
    if (YTKACEDebugLogsEnabled() && header.window != nil) {
        static char headerSeenKey;
        if (objc_getAssociatedObject(header, &headerSeenKey) == nil) {
            objc_setAssociatedObject(header, &headerSeenKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            YTKACEDebugLog(@"oled-home", @"native header class=%@ host=%@",
                           NSStringFromClass(header.class), NSStringFromClass(header.superview.class));
        }
    }
}

// A short fade only blends the opaque top-of-feed background into the
// native gradient. The blur and its scroll animation remain on their own views.
static char YTKACEHomeHeaderOffsetContext;
static char YTKACEHomeHeaderBackdropKey;

@interface YTKACEHomeHeaderBackdrop : NSObject
- (instancetype)initWithHeader:(UIView *)header scrollView:(UIScrollView *)scrollView;
- (BOOL)matchesHeader:(UIView *)header scrollView:(UIScrollView *)scrollView;
- (void)refresh;
@end

@implementation YTKACEHomeHeaderBackdrop {
    __weak UIView *_header;
    __weak UIScrollView *_scrollView;
    CALayer *_background;
    NSInteger _loggedScrollPhase;
}

- (instancetype)initWithHeader:(UIView *)header scrollView:(UIScrollView *)scrollView {
    self = [super init];
    if (self == nil) return nil;
    _header = header;
    _scrollView = scrollView;
    _background = [CALayer layer];
    _background.backgroundColor = UIColor.blackColor.CGColor;
    _background.opacity = 0.0f;
    [header.layer insertSublayer:_background atIndex:0];
    [scrollView addObserver:self forKeyPath:@"contentOffset" options:0
                    context:&YTKACEHomeHeaderOffsetContext];
    return self;
}

- (BOOL)matchesHeader:(UIView *)header scrollView:(UIScrollView *)scrollView {
    return _header == header && _scrollView == scrollView;
}

- (void)refresh {
    UIView *header = _header;
    UIScrollView *scrollView = _scrollView;
    if (header == nil || scrollView == nil) return;

    const CGFloat fadeDistance = 12.0;
    CGFloat scrollDistance = scrollView.contentOffset.y + scrollView.adjustedContentInset.top;
    if (scrollDistance >= fadeDistance && _background.opacity == 0.0f) return;
    float opacity = YTKACEOLEDActive(header.traitCollection)
        ? (float)(1.0 - MIN(MAX(scrollDistance, 0.0) / fadeDistance, 1.0)) : 0.0f;
    CGRect frame = header.bounds;
    if (YTKACEDebugLogsEnabled()) {
        NSInteger phase = opacity >= 1.0f ? 1 : (opacity > 0.0f ? 2 : 3);
        if (_loggedScrollPhase != phase) {
            _loggedScrollPhase = phase;
            YTKACEDebugLog(@"oled-home",
                @"scroll offset=%.2f inset=%.2f backdrop=%.2f header=%@ headerAlpha=%.2f",
                scrollView.contentOffset.y, scrollView.adjustedContentInset.top,
                (double)opacity, NSStringFromCGRect(frame), header.alpha);
        }
    }
    if (_background.opacity == opacity && CGRectEqualToRect(_background.frame, frame)) return;

    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _background.frame = frame;
    _background.opacity = opacity;
    [CATransaction commit];
}

- (void)observeValueForKeyPath:(NSString *)keyPath ofObject:(id)object
                        change:(NSDictionary<NSKeyValueChangeKey, id> *)change context:(void *)context {
    if (context == &YTKACEHomeHeaderOffsetContext) {
        [self refresh];
    } else {
        [super observeValueForKeyPath:keyPath ofObject:object change:change context:context];
    }
}

- (void)dealloc {
    [_scrollView removeObserver:self forKeyPath:@"contentOffset" context:&YTKACEHomeHeaderOffsetContext];
    [_background removeFromSuperlayer];
}

@end

static id YTKACEHomeHeaderObject(id object, SEL selector) {
    return [object respondsToSelector:selector]
        ? ((id (*)(id, SEL))objc_msgSend)(object, selector) : nil;
}

static id YTKACEHomeHeaderOwner(UIView *combo) {
    id parent = YTKACEHomeHeaderObject(combo, @selector(parentResponder));
    if ([YTKACEHomeHeaderObject(parent, @selector(browseIdentifier)) isKindOfClass:NSString.class]) {
        return parent;
    }
    // The combo can already contain its header when the browse controller is
    // installed. In that case the delegate still owns the current content.
    id delegate = YTKACEHomeHeaderObject(combo, @selector(headerContentComboViewDelegate));
    return YTKACEHomeHeaderObject(delegate, @selector(viewController)) ?: parent;
}

static NSString *YTKACEHomeHeaderColorDescription(UIView *view) {
    UIColor *color = [view.backgroundColor resolvedColorWithTraitCollection:view.traitCollection];
    CGFloat red, green, blue, alpha;
    if (![color getRed:&red green:&green blue:&blue alpha:&alpha]) return @"none";
    return [NSString stringWithFormat:@"%.2f,%.2f,%.2f,%.2f", red, green, blue, alpha];
}

static void YTKACELogHomeHeader(UIView *combo, id owner, BOOL isHome,
                               UIView *header, UIScrollView *feed) {
    if (!YTKACEDebugLogsEnabled() || combo.window == nil) return;

    UIView *tint = YTKACEOLEDViewIvar(combo, "_blurOpacityView");
    NSString *message = [NSString stringWithFormat:
        @"layout owner=%@ home=%d active=%d header=%@ feed=%@ headerColor=%@ tintColor=%@ tintAlpha=%.2f",
        owner ? NSStringFromClass([owner class]) : @"none", isHome,
        YTKACEOLEDActive(combo.traitCollection),
        header ? NSStringFromClass(header.class) : @"none",
        feed ? NSStringFromClass(feed.class) : @"none",
        YTKACEHomeHeaderColorDescription(header), YTKACEHomeHeaderColorDescription(tint),
        tint.alpha];
    static char lastLayoutKey;
    if (![message isEqualToString:objc_getAssociatedObject(combo, &lastLayoutKey)]) {
        objc_setAssociatedObject(combo, &lastLayoutKey, message, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        YTKACEDebugLog(@"oled-home", @"%@", message);
    }
}

void YTKACEUpdateHomeIndicator(UIScrollView *feed);

static void YTKACEHomeHeaderLayout(UIView *combo, SEL selector) {
    ((void (*)(id, SEL))OriginalHomeHeaderLayout)(combo, selector);
    YTKACEHomeHeaderBackdrop *backdrop = objc_getAssociatedObject(combo, &YTKACEHomeHeaderBackdropKey);
    if (combo.window == nil) {
        if (backdrop != nil) {
            objc_setAssociatedObject(combo, &YTKACEHomeHeaderBackdropKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        return;
    }

    id owner = YTKACEHomeHeaderOwner(combo);
    id identifier = YTKACEHomeHeaderObject(owner, @selector(browseIdentifier));
    BOOL isHome = [identifier isKindOfClass:NSString.class] && [identifier isEqualToString:@"FEwhat_to_watch"];
    UIView *header = YTKACEOLEDViewIvar(combo, "_headerView");
    id feedView = YTKACEOLEDViewIvar(combo, "_collectionView");
    if (isHome && feedView == nil) {
        id response = YTKACEHomeHeaderObject(owner, @selector(responseViewController));
        feedView = YTKACEHomeHeaderObject(response, @selector(collectionView));
    }
    UIScrollView *feed = [feedView isKindOfClass:UIScrollView.class] ? feedView : nil;
    // Footer changes can relayout the feed without another didScroll callback.
    if (isHome && feed != nil) YTKACEUpdateHomeIndicator(feed);
    YTKACELogHomeHeader(combo, owner, isHome, header, feed);
    if (!isHome || !YTKACEOLEDActive(combo.traitCollection) || header == nil || feed == nil) {
        if (backdrop != nil) {
            objc_setAssociatedObject(combo, &YTKACEHomeHeaderBackdropKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        return;
    }

    if (![backdrop matchesHeader:header scrollView:feed]) {
        backdrop = [[YTKACEHomeHeaderBackdrop alloc] initWithHeader:header scrollView:feed];
        objc_setAssociatedObject(combo, &YTKACEHomeHeaderBackdropKey, backdrop, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    [backdrop refresh];
}

static char YTKACELiveChatCollectionKey;
static char YTKACEDarkStripLayerColorsKey;

static void YTKACERestoreDarkStripLayers(UIView *row) {
    NSMapTable<CALayer *, UIColor *> *colors = objc_getAssociatedObject(row, &YTKACEDarkStripLayerColorsKey);
    if (colors == nil) return;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    for (CALayer *layer in colors) {
        CGColorRef current = layer.backgroundColor;
        if (current && CGColorEqualToColor(current, UIColor.blackColor.CGColor)) {
            layer.backgroundColor = [colors objectForKey:layer].CGColor;
        }
    }
    [CATransaction commit];
    objc_setAssociatedObject(row, &YTKACEDarkStripLayerColorsKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static void YTKACEApplyDarkStripLayers(UIView *cell, NSMutableSet<CALayer *> *headerLayers = nil) {
    // Layer-backed renderers can paint the surface below the UIKit view.
    // The horizontally scrolling avatar list can end before the "All" button.
    CGFloat minimumWidth = CGRectGetWidth(cell.bounds) * (headerLayers ? 0.65 : 0.9);
    if (minimumWidth <= 0.0) return;
    NSMapTable<CALayer *, UIColor *> *colors = objc_getAssociatedObject(cell, &YTKACEDarkStripLayerColorsKey);
    NSMutableArray<CALayer *> *pending = [NSMutableArray arrayWithObject:cell.layer];
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    for (NSUInteger i = 0; i < pending.count; i++) {
        CALayer *layer = pending[i];
        // Keep unmeasured containers in the subscription observer until layout.
        // Ignore origin-only scroll events in the observer.
        if (headerLayers && layer != cell.layer &&
            ![layer.delegate isKindOfClass:UICollectionViewCell.class] &&
            (layer.bounds.size.width <= 0 || layer.bounds.size.height <= 0 ||
             (layer.bounds.size.width >= minimumWidth && layer.bounds.size.height <= 240))) {
            [headerLayers addObject:layer];
        }
        // The filter bar collapses to 52pt independently of the avatar row.
        // Follow row-sized cells and their backgrounds, never the avatar image.
        CGFloat h = layer.bounds.size.height, w = layer.bounds.size.width;
        BOOL avatar = headerLayers && h >= 58 && h <= 124 && w >= 44 && w <= 120 && h >= w * 0.76;
        // The fixed All button is about 52x100pt on a 402pt header.
        // Keep narrow wrappers traversable as well, but never recolor glyphs.
        BOOL trailing = NO;
        if (headerLayers && layer != cell.layer && cell.bounds.size.width >= 180 &&
            w >= 28 && w <= 120 && h >= 44 && h <= 124) {
            CGRect r = [layer convertRect:layer.bounds toLayer:cell.layer];
            BOOL rtl = cell.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft;
            CGFloat inset = rtl ? CGRectGetMinX(r)-CGRectGetMinX(cell.bounds)
                                : CGRectGetMaxX(cell.bounds)-CGRectGetMaxX(r);
            trailing = fabs(inset) <= 8 && CGRectIntersectsRect(r, cell.bounds);
        }
        if (w < minimumWidth && !avatar && !trailing) continue;
        if (headerLayers && layer != cell.layer) {
            // The subscriptions drawer also hosts the scrolling list mid-transition.
            if (h > MAX(152.0, cell.bounds.size.height + 1.0) ||
                (!avatar && [layer.delegate isKindOfClass:UICollectionViewCell.class] && h > 124)) continue;
            [headerLayers addObject:layer];
        }
        if (layer.hidden) continue;
        if (layer.sublayers.count != 0) [pending addObjectsFromArray:layer.sublayers];

        if (headerLayers && (layer.contents || layer.cornerRadius > 12 ||
            [layer.delegate isKindOfClass:UIImageView.class] ||
            ([layer.delegate isKindOfClass:UIControl.class] && !trailing))) continue;
        CGColorRef background = layer.backgroundColor;
        if (background == NULL || CGColorEqualToColor(background, UIColor.blackColor.CGColor)) continue;
        UIColor *original = [UIColor colorWithCGColor:background];
        CGFloat red, green, blue, alpha;
        if (![original getRed:&red green:&green blue:&blue alpha:&alpha] || alpha < (headerLayers ? 0.35 : 0.95)) continue;
        const CGFloat lightest = MAX(red, MAX(green, blue));
        const CGFloat darkest = MIN(red, MIN(green, blue));
        if (lightest < 0.025 || lightest > (headerLayers ? 0.16 : 0.10) || lightest - darkest > 0.01) continue;
        if (colors == nil) {
            colors = [NSMapTable weakToStrongObjectsMapTable];
            objc_setAssociatedObject(cell, &YTKACEDarkStripLayerColorsKey, colors, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        [colors setObject:original forKey:layer];
        layer.backgroundColor = UIColor.blackColor.CGColor;
    }
    [CATransaction commit];
}

void YTKACERestoreLiveChatRow(UIView *row) {
    YTKACERestoreDarkStripLayers(row);
}

// Track only compact subscription surfaces, never a whole feed or window.
static NSHashTable<UIView *> *subscriptionStrips;
static char stripStateKey, stripRetryKey, stripTraceKey;

static void YTKACEPaintStrip(UIView *strip) {
    if (strip == nil) return;
    // A drawer wrapper may briefly fill the viewport as the header collapses.
    // Never turn such a wrapper into an opaque sheet above the video list.
    CGFloat height = CGRectGetHeight(strip.bounds);
    BOOL compact = strip.window != nil && height > 0.0 &&
        height <= MIN(240.0, CGRectGetHeight(strip.window.bounds) * 0.55);
    BOOL active = compact && YTKACEOLEDActive(strip.traitCollection);
    if (YTKACEDebugLogsEnabled()) {
        NSNumber *last = objc_getAssociatedObject(strip, &stripStateKey);
        if (!last || last.boolValue != active || (active && ![strip.backgroundColor isEqual:UIColor.blackColor])) {
            YTKACEDebugLog(@"feed-oled", @"%@ height=%.0f active=%d wasBlack=%d",
                           NSStringFromClass(strip.class), height, active, [strip.backgroundColor isEqual:UIColor.blackColor]);
            objc_setAssociatedObject(strip, &stripStateKey, @(active), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    }
    YTKACEOLEDSurfaceObserver *observer = objc_getAssociatedObject(strip, &surfaceObserverKey);
    if (active && !observer) {
        observer = [YTKACEOLEDSurfaceObserver new];
        observer.owner = strip;
        objc_setAssociatedObject(strip, &surfaceObserverKey, observer, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (observer.painting) return;
    observer.painting = YES;
    [UIView performWithoutAnimation:^{
        if (!active) {
            [observer trackLayers:nil];
            objc_setAssociatedObject(strip, &surfaceObserverKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            YTKACERestoreDarkStripLayers(strip);
        }
        YTKACEApplyOLEDBackground(strip, active, YES);
        if (active) {
            NSMutableSet<CALayer *> *layers = [NSMutableSet setWithObject:strip.layer];
            CALayer *root = strip.layer;
            BOOL reset = !root.backgroundColor || !CGColorEqualToColor(root.backgroundColor, UIColor.blackColor.CGColor);
            [CATransaction begin];
            [CATransaction setDisableActions:YES];
            if (reset) root.backgroundColor = UIColor.blackColor.CGColor;
            if ([root animationForKey:@"backgroundColor"]) [root removeAnimationForKey:@"backgroundColor"];
            [CATransaction commit];
            YTKACEApplyDarkStripLayers(strip, layers);
            if (YTKACEDebugLogsEnabled()) {
                NSMapTable *colors = objc_getAssociatedObject(strip, &YTKACEDarkStripLayerColorsKey);
                NSString *state = [NSString stringWithFormat:@"%@ %.0fx%.0f tracked=%lu corrected=%lu rootReset=%d",
                    NSStringFromClass(strip.class), strip.bounds.size.width, strip.bounds.size.height,
                    (unsigned long)layers.count, (unsigned long)colors.count, reset];
                if (![state isEqualToString:objc_getAssociatedObject(strip, &stripTraceKey)]) {
                    YTKACEDebugLog(@"subs-oled", @"%@", state);
                    objc_setAssociatedObject(strip, &stripTraceKey, state, OBJC_ASSOCIATION_COPY_NONATOMIC);
                }
            }
            [observer trackLayers:layers];
        }
    }];
    observer.painting = NO;
}

// Async renderers can replace the background after layout. Coalesce callbacks
// and read the current bounds/theme again, including when a view was recycled.
static void YTKACERecheckStrip(UIView *strip) {
    if (!strip.window || objc_getAssociatedObject(strip, &stripRetryKey) ||
        !YTKACEOLEDActive(strip.traitCollection)) return;
    objc_setAssociatedObject(strip, &stripRetryKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    __weak UIView *weakStrip = strip;
    const int delays[] = {80, 600};
    for (int delay : delays) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, delay * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
            UIView *current = weakStrip;
            if (!current) return;
            if (delay == 600) objc_setAssociatedObject(current, &stripRetryKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            if (current.window) YTKACEPaintStrip(current);
        });
    }
}

void YTKACERefreshSubscriptionStrips(UICollectionView *feed) {
    if (!feed.window) return;
    for (UIView *strip in subscriptionStrips.allObjects) {
        if (strip.window != feed.window) continue;
        YTKACEPaintStrip(strip);
        YTKACERecheckStrip(strip);
    }
}

static void YTKACEApplySubscriptionsStrip(UIView *strip) {
    if (!strip) return;
    if (!subscriptionStrips) subscriptionStrips = [NSHashTable weakObjectsHashTable];
    BOOL first = ![subscriptionStrips containsObject:strip];
    if (first) [subscriptionStrips addObject:strip];
    BOOL reset = ![strip.backgroundColor isEqual:UIColor.blackColor] && YTKACEOLEDActive(strip.traitCollection);
    YTKACEOLEDSurfaceObserver *observer = objc_getAssociatedObject(strip, &surfaceObserverKey);
    if (!first && !reset && observer && strip.window && YTKACEOLEDActive(strip.traitCollection)) {
        // Header, drawer and avatar callbacks can all fire in one scroll frame.
        [observer scheduleUpdate];
        return;
    }
    YTKACEPaintStrip(strip);
    if (strip.window && (first || reset)) YTKACERecheckStrip(strip);
}

void YTKACEStyleSubscriptionsHeader(UIView *header) {
    if (!header) return;
    if (!NSThread.isMainThread) {
        __weak UIView *weakHeader = header;
        dispatch_async(dispatch_get_main_queue(), ^{ YTKACEApplySubscriptionsStrip(weakHeader); });
        return;
    }
    YTKACEApplySubscriptionsStrip(header);
}

static void YTKACESubscriptionsAvatarsDidLayout(UIView *row, SEL selector) {
    ((void (*)(id, SEL))OriginalSubscriptionsAvatarsDidLayout)(row, selector);
    // The legacy avatar list has a scroll view inside its outer row.
    UIView *scroll = YTKACEOLEDViewIvar(row, "_scrollView");
    YTKACEApplySubscriptionsStrip(row);
    YTKACEApplySubscriptionsStrip(scroll);
}

static void YTKACESubscriptionsDrawerDidLayout(UIView *drawer, SEL selector) {
    ((void (*)(id, SEL))OriginalSubscriptionsDrawerDidLayout)(drawer, selector);
    if (YTKACEOLEDViewFlag(drawer, @selector(isMySubsAvatarRowV2Enabled))) {
        // The compact drawer embeds the avatar collection in this wrapper.
        YTKACEApplySubscriptionsStrip(YTKACEOLEDViewIvar(drawer, "_panelWrapperView"));
    }
}

void YTKACEApplyLiveChatRows(UICollectionView *collection) {
    BOOL active = YTKACEOLEDActive(collection.traitCollection);
    if (!objc_getAssociatedObject(collection, &YTKACELiveChatCollectionKey)) {
        if (!active) return;
        Class chatController = NSClassFromString(@"YCHAsyncLiveChatCollectionViewController");
        UIResponder *owner = collection.nextResponder;
        while (owner && ![owner isKindOfClass:UIViewController.class]) owner = owner.nextResponder;
        if (![owner isKindOfClass:chatController]) return;
        objc_setAssociatedObject(collection, &YTKACELiveChatCollectionKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }

    for (UICollectionViewCell *cell in collection.visibleCells) {
        if (active) YTKACEApplyDarkStripLayers(cell);
        else YTKACERestoreLiveChatRow(cell);
    }
}

static void YTKACEApplyLiveChatSurfaces(UIView *view, BOOL active, BOOL root) {
    if ([view isKindOfClass:UICollectionViewCell.class] || [view isKindOfClass:UIControl.class] ||
        [view isKindOfClass:UILabel.class] || [view isKindOfClass:UIImageView.class]) return;

    BOOL isCollection = [view isKindOfClass:UICollectionView.class];
    YTKACEApplyOLEDBackground(view, active, root || isCollection);
    if (isCollection) {
        UICollectionView *collection = (UICollectionView *)view;
        UIView *background = collection.backgroundView;
        if (background) YTKACEApplyOLEDBackground(background, active, YES);
        if (!objc_getAssociatedObject(collection, &YTKACELiveChatCollectionKey))
            objc_setAssociatedObject(collection, &YTKACELiveChatCollectionKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        YTKACEApplyLiveChatRows(collection);
        return;
    }
    for (UIView *child in view.subviews) {
        YTKACEApplyLiveChatSurfaces(child, active, NO);
    }
}

static void YTKACELiveChatDidLayout(UIViewController *receiver, SEL selector) {
    ((void (*)(id, SEL))OriginalLiveChatDidLayout)(receiver, selector);
    UIView *root = receiver.viewIfLoaded;
    if (root == nil) return;
    BOOL active = YTKACEOLEDActive(root.traitCollection);
    YTKACEApplyLiveChatSurfaces(root, active, YES);
    // The chat panel can supply its own gray surface around the collection.
    for (UIView *host = root.superview; host != nil; host = host.superview) {
        NSString *name = NSStringFromClass(host.class);
        if (![name hasPrefix:@"YCH"] || ![name containsString:@"Chat"] ||
            [name containsString:@"Overlay"]) break;
        YTKACEApplyOLEDBackground(host, active, NO);
    }
}

// Some live players bypass YTWatchLayerViewController during dismissal.
// Prime the watch surface from the root transition, before child layout.
static IMP originalAppRotation;
static void AppRotation(UIViewController *app, SEL cmd, CGSize size,
                        id<UIViewControllerTransitionCoordinator> coordinator) {
    UIWindow *window = app.viewIfLoaded.window;
    if (window && (objc_getAssociatedObject(window, &portraitTransitionKey) ||
                   [objc_getAssociatedObject(window, &watchFullscreenKey) boolValue])) {
        for (UIView *view in watchSurfaces.allObjects) {
            if (view.window == window && !view.hidden && [view isKindOfClass:NSClassFromString(@"YTWatchLayerView")]) {
                WatchRotation(window, size.height > size.width, YES, @"app", coordinator);
                break;
            }
        }
    }
    ((void (*)(id, SEL, CGSize, id))originalAppRotation)(app, cmd, size, coordinator);
}

void YTKACEInstallOLEDHooks(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        YTKACEOLEDOriginals = [NSMutableDictionary dictionary];
        YTKACEInstallInstanceHook(@"YTAppViewController", @"viewWillTransitionToSize:withTransitionCoordinator:",
            (IMP)AppRotation, &originalAppRotation);
        for (NSString *event in @[UIApplicationDidBecomeActiveNotification, UISceneDidActivateNotification,
                                   YTKACEPreferencesDidChangeNotification]) {
            [NSNotificationCenter.defaultCenter addObserverForName:event object:nil
                queue:NSOperationQueue.mainQueue usingBlock:^(__unused NSNotification *note) {
                    YTKACERefreshWatchSurfaces();
                    for (UIView *strip in subscriptionStrips.allObjects) {
                        if (strip.window) YTKACEPaintStrip(strip);
                    }
                }];
        }
    });

    for (NSString *selector in @[@"black0", @"black1", @"black2", @"black3", @"black4"]) {
        YTKACEInstallColorHook(@"YTColor", selector, YES);
    }

    NSArray<NSString *> *paletteSelectors = @[
        @"baseBackground",
        @"brandBackgroundPrimary",
        @"brandBackgroundSecondary",
        @"brandBackgroundSolid",
        @"brandSurfaceContainer",
        @"brandSurfaceContainerHigh",
        @"brandSurfaceContainerHighest",
        @"raisedBackground",
        @"staticBrandBlack",
        @"generalBackgroundA",
        @"generalBackgroundB",
        @"generalBackgroundC",
        @"menuBackground",
        @"dialogBackgroundColor",
        @"elevatedBackgroundColor"
    ];
    for (NSString *selector in paletteSelectors) {
        YTKACEInstallColorHook(@"YTCommonColorPalette", selector, NO);
        YTKACEInstallColorHook(@"YTCommonColorPalette", selector, YES);
    }

    YTKACEInstallInstanceHook(@"YTHeaderContentComboView", @"updateBackgroundColor",
                              (IMP)YTKACEFeedBackdropUpdateBackground, &OriginalFeedBackdropUpdateBackground);
    YTKACEInstallInstanceHook(@"YTHeaderView", @"updateBackgroundColor",
                              (IMP)YTKACEFeedHeaderUpdateBackground, &OriginalFeedHeaderUpdateBackground);
    YTKACEInstallInstanceHook(@"YTHeaderContentComboView", @"layoutSubviews",
                              (IMP)YTKACEHomeHeaderLayout, &OriginalHomeHeaderLayout);
    YTKACEInstallInstanceHook(@"YTChannelListSubMenuView", @"layoutSubviews",
                              (IMP)YTKACESubscriptionsAvatarsDidLayout, &OriginalSubscriptionsAvatarsDidLayout);
    YTKACEInstallInstanceHook(@"YTSectionListDrawerView", @"layoutSubviews",
                              (IMP)YTKACESubscriptionsDrawerDidLayout, &OriginalSubscriptionsDrawerDidLayout);

    // YouTube paints the fullscreen player backdrop pure black when these
    // ambient modes are inactive, including the padding outside the picture.
    YTKACEInstallInstanceHook(@"YTWatchView", @"isFullScreenAmbientModeActive",
                              (IMP)YTKACEOLEDFullscreenAmbient, &OriginalFullscreenAmbient);
    YTKACEInstallInstanceHook(@"YTWatchView", @"isFullScreenAmbientModeActiveForRotationEverywhere",
                              (IMP)YTKACEOLEDFullscreenRotationAmbient, &OriginalFullscreenRotationAmbient);
    YTKACEInstallInstanceHook(@"YTWatchLayerView", @"layoutSubviews",
                              (IMP)YTKACEOLEDWatchLayerLayout, &OriginalWatchLayerLayout);
    YTKACEInstallInstanceHook(@"YTWatchLayerView", @"updateStatusBarBackgroundColor",
                              (IMP)YTKACEOLEDWatchStatusBackground, &OriginalWatchStatusBackground);
    YTKACEInstallInstanceHook(@"YTWatchLayerView", @"addCinematicSnapshotView",
                              (IMP)YTKACEOLEDWatchCinematicSnapshot, &OriginalWatchCinematicSnapshot);
    YTKACEInstallInstanceHook(@"YTWatchView", @"cinematicBackgroundColor",
                              (IMP)YTKACEOLEDWatchCinematicColor, &OriginalWatchCinematicColor);
    YTKACEInstallInstanceHook(@"YTWatchView", @"updateIphoneWatchNextBackgroundColor",
                              (IMP)YTKACEOLEDWatchNextBackground, &OriginalWatchNextBackground);
    YTKACEInstallInstanceHook(@"YTWatchView", @"layoutSubviews",
                              (IMP)YTKACEOLEDWatchLayout, &OriginalWatchLayout);
    YTKACEInstallInstanceHook(@"YTWatchCinematicContainerController", @"isCinematicLightingAllowed",
                              (IMP)YTKACEOLEDCinematicAllowed, &OriginalCinematicAllowed);
    YTKACEInstallInstanceHook(@"YTWatchCinematicContainerController", @"animateCinematicContainerAlphaValue:duration:",
                              (IMP)YTKACEOLEDCinematicAnimate, &OriginalCinematicAnimate);
    YTKACEInstallInstanceHook(@"YCHAsyncLiveChatCollectionViewController",
                              @"viewDidLayoutSubviews",
                              (IMP)YTKACELiveChatDidLayout,
                              &OriginalLiveChatDidLayout);
    YTKACEInstallInstanceHook(@"YTActionSheetDialogViewController",
                              @"viewWillAppear:",
                              (IMP)YTKACEActionSheetWillAppear,
                              &OriginalActionSheetWillAppear);
    YTKACEInstallInstanceHook(@"YTActionSheetDialogViewController",
                              @"viewDidLayoutSubviews",
                              (IMP)YTKACEActionSheetDidLayout,
                              &OriginalActionSheetDidLayout);
    YTKACEInstallInstanceHook(@"YTActionSheetDialogViewController",
                              @"viewDidAppear:",
                              (IMP)YTKACEActionSheetDidAppear,
                              &OriginalActionSheetDidAppear);
    YTKACEInstallInstanceHook(@"YTAppViewController",
                              @"traitCollectionDidChange:",
                              (IMP)YTKACEAppTraitChanged,
                              &OriginalAppTraitChanged);
    YTKACEInstallInstanceHook(@"YTAppViewController",
                              @"preferredStatusBarStyle",
                              (IMP)YTKACEAppStatusBarStyle,
                              &OriginalAppStatusBarStyle);
}
