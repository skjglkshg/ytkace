#import "../../YTKACE.h"
#import "../../Runtime/Hooking.h"
#import "../../Runtime/Preferences.h"

#import <UIKit/UIKit.h>
#import <objc/message.h>
#import <objc/runtime.h>

static NSMutableDictionary<NSString *, NSValue *> *YTKACEStartupOriginals;

static IMP YTKACEStartupOriginal(id receiver, SEL selector) {
    for (Class cls = [receiver class]; cls != Nil; cls = class_getSuperclass(cls)) {
        NSString *key = [NSString stringWithFormat:@"%@|%@",
                         NSStringFromClass(cls),
                         NSStringFromSelector(selector)];
        NSValue *value = YTKACEStartupOriginals[key];
        if (value == nil) continue;
        IMP implementation = NULL;
        [value getValue:&implementation];
        return implementation;
    }
    return NULL;
}

static void YTKACEStartupBlacken(UIView *view) {
    if (view == nil) return;
    UIColor *background = view.backgroundColor;
    if (background != nil && CGColorGetAlpha(background.CGColor) > 0.01) {
        view.backgroundColor = UIColor.blackColor;
    }
    for (UIView *child in view.subviews) {
        YTKACEStartupBlacken(child);
    }
}

static UIUserInterfaceStyle YTKACEStoredStartupStyle(void) {
    // Read the preference from the same store used by YouTube's General settings.
    id delegate = UIApplication.sharedApplication.delegate;
    Ivar field = class_getInstanceVariable([delegate class], "_userDefaults");
    id defaults = field != NULL && ivar_getTypeEncoding(field)[0] == '@'
        ? object_getIvar(delegate, field) : nil;
    SEL selector = @selector(appThemeSetting);
    NSInteger setting = [defaults respondsToSelector:selector]
        ? ((NSInteger (*)(id, SEL))objc_msgSend)(defaults, selector)
        : [NSUserDefaults.standardUserDefaults integerForKey:@"app_theme_setting_v3"];
    switch (setting) {
        case 2: return UIUserInterfaceStyleLight;
        case 3: return UIUserInterfaceStyleDark;
        default: return UIUserInterfaceStyleUnspecified;
    }
}

static void YTKACEApplyStartupAppearance(UIViewController *controller) {
    UIUserInterfaceStyle overrideStyle = YTKACEStoredStartupStyle();
    if (overrideStyle != UIUserInterfaceStyleUnspecified &&
        controller.overrideUserInterfaceStyle != overrideStyle) {
        controller.overrideUserInterfaceStyle = overrideStyle;
        [controller setNeedsStatusBarAppearanceUpdate];
    }

    UITraitCollection *traits = overrideStyle == UIUserInterfaceStyleUnspecified
        ? controller.traitCollection
        : [UITraitCollection traitCollectionWithUserInterfaceStyle:overrideStyle];
    BOOL oled = YTKACEOLEDActive(traits);
    if (!oled && overrideStyle == UIUserInterfaceStyleUnspecified) return;

    // LaunchCairo uses systemGray6Color for both its light and dark backgrounds.
    UIColor *background = oled ? UIColor.blackColor
        : [UIColor.systemGray6Color resolvedColorWithTraitCollection:traits];
    controller.view.backgroundColor = background;
    if (oled) YTKACEStartupBlacken(controller.view);

    SEL windowSelector = @selector(startupAnimationWindow);
    if ([controller respondsToSelector:windowSelector]) {
        UIWindow *window = ((id (*)(id, SEL))objc_msgSend)(controller, windowSelector);
        if ([window isKindOfClass:UIWindow.class] && window.rootViewController == controller) {
            window.backgroundColor = background;
        }
    }
}

static void YTKACEStartupViewDidLoad(UIViewController *receiver, SEL selector) {
    IMP original = YTKACEStartupOriginal(receiver, selector);
    if (original != NULL) ((void (*)(id, SEL))original)(receiver, selector);
    YTKACEApplyStartupAppearance(receiver);
}

static void YTKACEStartupCopyLaunchBackground(UIViewController *receiver, SEL selector) {
    IMP original = YTKACEStartupOriginal(receiver, selector);
    if (original != NULL) ((void (*)(id, SEL))original)(receiver, selector);
    YTKACEApplyStartupAppearance(receiver);
}

static void YTKACEStartupViewWillAppear(UIViewController *receiver, SEL selector, BOOL animated) {
    IMP original = YTKACEStartupOriginal(receiver, selector);
    if (original != NULL) ((void (*)(id, SEL, BOOL))original)(receiver, selector, animated);
    YTKACEApplyStartupAppearance(receiver);
}

static NSInteger YTKACEStartupStatusBarStyle(UIViewController *receiver, SEL selector) {
    switch (YTKACEStoredStartupStyle()) {
        case UIUserInterfaceStyleLight: return UIStatusBarStyleDarkContent;
        case UIUserInterfaceStyleDark: return UIStatusBarStyleLightContent;
        default: {
            IMP original = YTKACEStartupOriginal(receiver, selector);
            return original != NULL ? ((NSInteger (*)(id, SEL))original)(receiver, selector)
                : UIStatusBarStyleDefault;
        }
    }
}

static void YTKACEFinishStartup(UIViewController *receiver) {
    SEL delegateSelector = NSSelectorFromString(@"delegate");
    id delegate = [receiver respondsToSelector:delegateSelector]
        ? ((id (*)(id, SEL))objc_msgSend)(receiver, delegateSelector)
        : nil;
    SEL completionSelector = NSSelectorFromString(@"startupAnimationDidComplete");
    if ([delegate respondsToSelector:completionSelector]) {
        ((void (*)(id, SEL))objc_msgSend)(delegate, completionSelector);
        return;
    }
    SEL forceSelector =
        NSSelectorFromString(@"forceDismissStartupAnimationAnimated:");
    if ([delegate respondsToSelector:forceSelector]) {
        ((void (*)(id, SEL, BOOL))objc_msgSend)(delegate, forceSelector, NO);
        return;
    }
    [receiver dismissViewControllerAnimated:NO completion:nil];
}

static void YTKACEStartupViewDidAppear(UIViewController *receiver,
                                       SEL selector,
                                       BOOL animated) {
    IMP original = YTKACEStartupOriginal(receiver, selector);
    if (original != NULL) {
        ((void (*)(id, SEL, BOOL))original)(receiver, selector, animated);
    }
    YTKACEApplyStartupAppearance(receiver);
    if (YTKACEFeatureEnabled(@"YTKACE.Preference.Appearance.LaunchAnimationDisabled")) {
        dispatch_async(dispatch_get_main_queue(), ^{
            YTKACEFinishStartup(receiver);
        });
    }
}

static void YTKACEInstallStartupHook(NSString *className,
                                     NSString *selectorName,
                                     IMP replacement) {
    IMP original = NULL;
    if (!YTKACEInstallInstanceHook(className, selectorName,
                                   replacement, &original) ||
        original == NULL || original == replacement) {
        return;
    }
    YTKACEStartupOriginals[
        [NSString stringWithFormat:@"%@|%@", className, selectorName]
    ] = [NSValue value:&original withObjCType:@encode(IMP)];
}

void YTKACEInstallStartupHooks(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        YTKACEStartupOriginals = [NSMutableDictionary dictionary];
    });

    YTKACEInstallStartupHook(@"YTStartupAnimationViewController",
                             @"copyLaunchStoryboardBackgroundColor",
                             (IMP)YTKACEStartupCopyLaunchBackground);
    for (NSString *className in @[
        @"YTStartupAnimationViewController",
        @"YTRiveStartupAnimationViewController",
        @"YTRiveStartupAnimationViewControllerV2"
    ]) {
        YTKACEInstallStartupHook(className, @"viewDidLoad",
                                 (IMP)YTKACEStartupViewDidLoad);
        YTKACEInstallStartupHook(className, @"viewWillAppear:",
                                 (IMP)YTKACEStartupViewWillAppear);
        YTKACEInstallStartupHook(className, @"preferredStatusBarStyle",
                                 (IMP)YTKACEStartupStatusBarStyle);
        YTKACEInstallStartupHook(className, @"viewDidAppear:",
                                 (IMP)YTKACEStartupViewDidAppear);
    }
}
