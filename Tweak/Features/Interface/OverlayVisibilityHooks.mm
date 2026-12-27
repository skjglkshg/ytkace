#include "../../Runtime/LayoutWork.hpp"
#import "../../YTKACE.h"
#import "../../Runtime/Hooking.h"
#import "../../Runtime/Preferences.h"
#import "../../UI/OverlayButtonHost.h"

#import <objc/message.h>
#import "../Downloads/DownloadLog.h"
#import <objc/runtime.h>
extern "C" NSArray<NSString *> *YTKACEFullscreenBarNames(void);
#import <math.h>
#import <string.h>
#include "HomeThumbnailGeometry.hpp"
#import <QuartzCore/QuartzCore.h>
#include "RowMotion.inc"
#include "FeedExtras.hpp"

static const void *YTKACEOverlayHiddenAssociation = &YTKACEOverlayHiddenAssociation;
static const void *YTKACEOverlayForcedAssociation = &YTKACEOverlayForcedAssociation;
static const void *YTKACEOverlayEnabledAssociation = &YTKACEOverlayEnabledAssociation;
static const void *YTKACEOverlayTransformAssociation = &YTKACEOverlayTransformAssociation;
static const void *YTKACEDoubleTapAssociation = &YTKACEDoubleTapAssociation;
static const void *YTKACEPrevNextParentAssociation = &YTKACEPrevNextParentAssociation;
static const void *YTKACEProductHiddenAssociation = &YTKACEProductHiddenAssociation;
static const void *YTKACETimelyShelfProductAssociation = &YTKACETimelyShelfProductAssociation;
static const NSInteger YTKACETimelyShelfStateHidden = 2;
static IMP OriginalVideoOverlayLayout;
static IMP OriginalShouldHidePreviousButton;
static IMP OriginalShouldHideNextButton;
static IMP OriginalSetPreviousButtonEnabled;
static IMP OriginalSetNextButtonEnabled;
static IMP OriginalDidUpdatePlayerOverlayContent;
static IMP OriginalHasProductsInVideoOverlay;
static IMP OriginalProductsInVideoOverlay;
static IMP OriginalProductPillOverlayDidAddSubview;
static IMP OriginalProductPillControlsDidAddSubview;
static IMP OriginalTimelyShelfDidInsert;
static IMP OriginalTimelyShelfDidUpdate;
static IMP OriginalUpdateTimelyShelfOverlay;
static IMP OriginalUpdateTimelyShelfStateWith;
static IMP OriginalTimelyShelfFrame;
static IMP OriginalTimelyShelfHeightVC;
static IMP OriginalTimelyShelfHeightBar;
static IMP OriginalTimelyShelfHeightInput;
static IMP OriginalPlayerBarShouldShow;
static IMP OriginalAutonavShowEndscreen;
static IMP OriginalWatermarkNodeApply;
static const void *YTKACEWatermarkNodeAssociation = &YTKACEWatermarkNodeAssociation;

static NSUInteger YTKACEProductHiddenCount = 0;

static void YTKACESweepProductViews(UIView *root, BOOL hide);
static void YTKACEApplyProductVisibility(UIView *root);

static NSString *YTKACEOverlayToken(UIView *view) {
    return [[NSString stringWithFormat:@"%@ %@ %@",
             NSStringFromClass(view.class),
             view.accessibilityIdentifier ?: @"",
             view.accessibilityLabel ?: @""] lowercaseString];
}

static BOOL YTKACEOverlayTokenMatches(NSString *token,
                                      NSArray<NSString *> *needles) {
    for (NSString *needle in needles) {
        if ([token containsString:needle]) {
            return YES;
        }
    }
    return NO;
}

static NSArray<NSString *> *YTKACEPreviousNextTokens(void) {
    static NSArray<NSString *> *const tokens = @[
        @"id.player.previous.button", @"id.player.next.button",
        @"previous.button", @"next.button",
        @"previousbutton", @"nextbutton", @"previous_button", @"next_button",
        @"previous button", @"next button", @"skipprevious", @"skipnext",
        @"replaynextbutton", @"replay_next_button"
    ];
    return tokens;
}

static void YTKACESetPreviousNextContainerEnabled(UIView *view, BOOL enabled) {
    if (view == nil) return;
    NSDictionary *baseline = objc_getAssociatedObject(view,
                                                       YTKACEPrevNextParentAssociation);
    if (!enabled) {
        if (baseline == nil) {
            baseline = @{@"interaction": @(view.userInteractionEnabled),
                         @"alpha": @(view.alpha)};
            objc_setAssociatedObject(view, YTKACEPrevNextParentAssociation,
                                     baseline, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        view.userInteractionEnabled = NO;
        view.alpha = 0.35;
    } else if (baseline != nil) {
        view.userInteractionEnabled = [baseline[@"interaction"] boolValue];
        view.alpha = [baseline[@"alpha"] doubleValue];
        objc_setAssociatedObject(view, YTKACEPrevNextParentAssociation, nil,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}

static void YTKACESetOverlayHidden(UIView *view, BOOL hidden) {
    if (view == nil ||
        [view.accessibilityIdentifier hasPrefix:@"YTKACE"]) {
        return;
    }

    NSNumber *baseline = objc_getAssociatedObject(
        view,
        YTKACEOverlayHiddenAssociation
    );
    if (hidden) {
        if (baseline == nil) {
            objc_setAssociatedObject(view,
                                     YTKACEOverlayHiddenAssociation,
                                     @(view.hidden),
                                     OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        view.hidden = YES;
        view.userInteractionEnabled = NO;
    } else if (baseline != nil) {
        view.hidden = baseline.boolValue;
        view.userInteractionEnabled = YES;
        objc_setAssociatedObject(view,
                                 YTKACEOverlayHiddenAssociation,
                                 nil,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}

static UIView *YTKACEOverlayIvarView(id owner, const char *ivarName) {
    Ivar ivar = class_getInstanceVariable(object_getClass(owner), ivarName);
    return object_getIvar(owner, ivar);
}

static void YTKACEApplyPreviousNextVisibility(id controlsOverlay, BOOL hidden) {
    YTKACESetOverlayHidden(
        YTKACEOverlayIvarView(controlsOverlay, "_previousButtonView"), hidden);
    YTKACESetOverlayHidden(
        YTKACEOverlayIvarView(controlsOverlay, "_nextButtonView"), hidden);
    YTKACESetOverlayHidden(
        YTKACEOverlayIvarView(controlsOverlay, "_previousButtonViewFrostedGlassView"),
        hidden);
    YTKACESetOverlayHidden(
        YTKACEOverlayIvarView(controlsOverlay, "_nextButtonViewFrostedGlassView"),
        hidden);
}

static BOOL YTKACEIsDarkOverlayView(UIView *view) {
    UIView *root = view.superview;
    if (view.class != UIView.class ||
        ![NSStringFromClass(root.class)
            isEqualToString:@"YTMainAppVideoPlayerOverlayView"] ||
        fabs(CGRectGetWidth(view.bounds) - CGRectGetWidth(root.bounds)) >= 2.0 ||
        fabs(CGRectGetHeight(view.bounds) - CGRectGetHeight(root.bounds)) >= 2.0) {
        return NO;
    }
    NSUInteger index = [root.subviews indexOfObjectIdenticalTo:view];
    if (index == NSNotFound || index + 1 >= root.subviews.count) return NO;
    return [NSStringFromClass(root.subviews[index + 1].class)
        isEqualToString:@"YTMainAppVideoOverlayAccessibilityGlassContainerView"];
}

static BOOL YTKACEMatchesAncestorButton(UIView *view, NSString *accessor) {
    SEL selector = NSSelectorFromString(accessor);
    for (UIView *ancestor = view.superview; ancestor != nil;
         ancestor = ancestor.superview) {
        if (![ancestor respondsToSelector:selector]) continue;
        UIView *button = ((id (*)(id, SEL))objc_msgSend)(ancestor, selector);
        if (![button isKindOfClass:UIView.class]) return NO;
        return button == view || [view isDescendantOfView:button];
    }
    return NO;
}

// Only the preference values are reusable. Accessibility strings and
// targets must be read again when YouTube rebinds its controls.
struct YTKACEOverlayOptions {
    BOOL dimmingRemoved = YTKACEFeatureEnabled(@"YTKACE.Preference.Overlay.DimmingRemoved");
    BOOL quickActionsHidden = YTKACEFeatureEnabled(@"YTKACE.Preference.Overlay.QuickActionsHidden");
    BOOL continueWatchingDisabled = YTKACEFeatureEnabled(@"YTKACE.Preference.Overlay.ContinueWatchingDisabled");
    BOOL autoplayHidden = YTKACEFeatureEnabled(@"YTKACE.Preference.Overlay.AutoplayHidden");
    BOOL captionsButtonHidden = YTKACEFeatureEnabled(@"YTKACE.Preference.Overlay.CaptionsButtonHidden");
    BOOL castHidden = YTKACEFeatureEnabled(@"YTKACE.Preference.Overlay.CastHidden");
    BOOL watermarkHidden = YTKACEFeatureEnabled(@"YTKACE.Preference.Overlay.WatermarkHidden");
    BOOL infoCardsHidden = YTKACEFeatureEnabled(@"YTKACE.Preference.Overlay.InfoCardsHidden");
    BOOL endScreenHidden = YTKACEFeatureEnabled(@"YTKACE.Preference.Overlay.EndScreenHidden");
    BOOL playPauseHidden = YTKACEFeatureEnabled(@"YTKACE.Preference.Overlay.PlayPauseHidden");
    BOOL moreButtonHidden = YTKACEFeatureEnabled(@"YTKACE.Preference.Overlay.MoreButtonHidden");
    BOOL alwaysShowPlayPause = YTKACEFeatureEnabled(@"YTKACE.Preference.Overlay.AlwaysShowPlayPause");
    BOOL alwaysShowControls = YTKACEFeatureEnabled(@"YTKACE.Preference.Overlay.AlwaysShowControls");
    BOOL previousNextDisabled = YTKACEFeatureEnabled(@"YTKACE.Preference.Overlay.PreviousNextDisabled");
    BOOL compactPreviousNext = YTKACEFeatureEnabled(@"YTKACE.Preference.Overlay.CompactPreviousNext");
    BOOL doubleTapDisabled = YTKACEFeatureEnabled(@"YTKACE.Preference.Overlay.DoubleTapDisabled");
};

static YTKACEOverlayOptions ReadOverlayOptions() { return {}; }

static BOOL YTKACEOverlayShouldHide(UIView *view, NSString *token,
                                      const YTKACEOverlayOptions &options) {
    static NSArray<NSString *> *const quickActionsTokens = @[@"quickaction", @"quick_action", @"actionbar", @"action_bar"];
    static NSArray<NSString *> *const continueWatchingTokens = @[@"continuewatching", @"continue_watching"];
    static NSArray<NSString *> *const autoplayTokens = @[@"autoplay", @"autonav"];
    static NSArray<NSString *> *const captionsTokens = @[@"caption", @"subtitle", @"closedcaption"];
    static NSArray<NSString *> *const castTokens = @[@"cast", @"airplay", @"routebutton"];
    static NSArray<NSString *> *const watermarkTokens = @[@"watermark", @"branding"];
    static NSArray<NSString *> *const cardsTokens = @[@"infocard", @"info_card", @"cardsbutton"];
    static NSArray<NSString *> *const endScreenTokens = @[@"endscreen", @"end_screen"];
    static NSArray<NSString *> *const playPauseTokens = @[@"playpause", @"play_pause"];
    static NSArray<NSString *> *const moreTokens = @[@"overflowbutton", @"settingsbutton", @"morebutton"];
    if (options.dimmingRemoved &&
        YTKACEIsDarkOverlayView(view)) {
        return YES;
    }
    if (options.quickActionsHidden &&
        YTKACEOverlayTokenMatches(token, quickActionsTokens)) {
        return YES;
    }
    if (options.continueWatchingDisabled &&
        YTKACEOverlayTokenMatches(token, continueWatchingTokens)) {
        return YES;
    }
    if (options.autoplayHidden &&
        YTKACEOverlayTokenMatches(token, autoplayTokens)) {
        return YES;
    }
    if (options.captionsButtonHidden &&
        YTKACEOverlayTokenMatches(token, captionsTokens)) {
        return YES;
    }
    if (options.castHidden &&
        (YTKACEOverlayTokenMatches(token, castTokens) ||
         YTKACEMatchesAncestorButton(view, @"playbackRouteButton"))) {
        return YES;
    }
    if (options.watermarkHidden &&
        YTKACEOverlayTokenMatches(token, watermarkTokens)) {
        return YES;
    }
    if (options.infoCardsHidden &&
        YTKACEOverlayTokenMatches(token, cardsTokens)) {
        return YES;
    }
    if (options.endScreenHidden &&
        YTKACEOverlayTokenMatches(token, endScreenTokens)) {
        return YES;
    }
    if (options.playPauseHidden &&
        YTKACEOverlayTokenMatches(token, playPauseTokens)) {
        return YES;
    }
    if (options.moreButtonHidden &&
        YTKACEOverlayTokenMatches(token, moreTokens)) {
        return YES;
    }
    return NO;
}

static id YTKACEProductOverlayModelValue(id object, NSString *key) {
    if (object == nil || key.length == 0) return nil;
    @try {
        SEL selector = NSSelectorFromString(key);
        if ([object respondsToSelector:selector]) {
            return ((id (*)(id, SEL))objc_msgSend)(object, selector);
        }
        return [object valueForKey:key];
    } @catch (__unused NSException *exception) {
        return nil;
    }
}

static BOOL YTKACEProductOverlayBoolValue(id object, NSString *key) {
    if (object == nil || key.length == 0) return NO;
    @try {
        return [[object valueForKey:key] boolValue];
    } @catch (__unused NSException *exception) {
        return NO;
    }
}

static BOOL YTKACEIsProductOverlayIdentifier(NSString *identifier) {
    if (identifier.length == 0) return NO;
    NSString *token = [identifier lowercaseString];
    if ([token isEqualToString:@"player_overlay_product_in_video"]) return YES;
    if ([token containsString:@"player_overlay"] &&
        [token containsString:@"product"]) {
        return YES;
    }
    return NO;
}

static BOOL YTKACEIsTimelyShelfOverlayIdentifier(NSString *identifier) {
    if (identifier.length == 0) return NO;
    NSString *token = [identifier lowercaseString];
    if ([token isEqualToString:@"player_overlay_timely_shelf"]) return YES;
    if ([token containsString:@"player_overlay"] &&
        [token containsString:@"timely_shelf"]) {
        return YES;
    }
    return NO;
}

static BOOL YTKACEProductPayloadMatches(id object) {
    if (object == nil || [object isKindOfClass:UIView.class]) return NO;
    for (NSString *key in @[@"productsInVideoOverlayRenderer",
                            @"productsInVideoEntity",
                            @"productsInVideoEntityModel",
                            @"productCard",
                            @"shoppingAdInfoCardContentRenderer",
                            @"infoCardProduct"]) {
        if (YTKACEProductOverlayModelValue(object, key) != nil) return YES;
    }
    if (YTKACEProductOverlayBoolValue(object, @"hasProductCard")) {
        return YES;
    }
    if (YTKACEProductOverlayBoolValue(
            object, @"hasShoppingAdInfoCardContentRenderer")) {
        return YES;
    }
    NSString *classToken = [NSStringFromClass([object class]) lowercaseString];
    if (classToken.length != 0 &&
        ([classToken containsString:@"productsinvideo"] ||
         [classToken containsString:@"productinvideo"] ||
         [classToken containsString:@"infocardproduct"] ||
         [classToken containsString:@"shoppingadinfocard"])) {
        return YES;
    }
    return NO;
}

static BOOL YTKACETimelyShelfShoppingPayloadMatches(id object) {
    if (object == nil || [object isKindOfClass:UIView.class]) return NO;
    if (YTKACEProductPayloadMatches(object)) return YES;
    for (NSString *key in @[@"taggedProducts",
                            @"creatorProduct",
                            @"shoppingData"]) {
        if (YTKACEProductOverlayModelValue(object, key) != nil) return YES;
    }
    if (YTKACEProductOverlayBoolValue(object, @"hasTaggedProducts")) {
        return YES;
    }
    NSString *classToken = [NSStringFromClass([object class]) lowercaseString];
    if (classToken.length != 0 &&
        ([classToken containsString:@"shopping"] ||
         [classToken containsString:@"taggedproduct"] ||
         [classToken containsString:@"creatorproduct"] ||
         [classToken containsString:@"merchandise"])) {
        return YES;
    }
    for (NSString *key in @[@"overlayIdentifier", @"elementIdentifier"]) {
        id raw = YTKACEProductOverlayModelValue(object, key);
        if ([raw isKindOfClass:NSString.class] &&
            [[raw lowercaseString] containsString:@"shopping"]) {
            return YES;
        }
    }
    return NO;
}

static id YTKACETimelyShelfElementsRenderer(id overlay) {
    id controller =
        YTKACEProductOverlayModelValue(overlay, @"elementsOverlayViewController");
    return YTKACEProductOverlayModelValue(controller, @"renderer");
}

static BOOL YTKACETimelyShelfElementsShopping(id overlay) {
    NSData *data = YTKACEProductOverlayModelValue(
        YTKACETimelyShelfElementsRenderer(overlay), @"data");
    if (![data isKindOfClass:NSData.class] || data.length == 0) return NO;
    NSData *marker =
        [@"shopping_timely_shelf" dataUsingEncoding:NSASCIIStringEncoding];
    return [data rangeOfData:marker
                     options:0
                       range:NSMakeRange(0, data.length)].location != NSNotFound;
}

BOOL YTKACEProductOverlayMatches(id overlay) {
    if (overlay == nil) return NO;
    NSString *identifier =
        YTKACEProductOverlayModelValue(overlay, @"overlayIdentifier");
    if ([identifier isKindOfClass:NSString.class] &&
        YTKACEIsProductOverlayIdentifier(identifier)) {
        return YES;
    }
    if (YTKACEProductPayloadMatches(overlay)) return YES;
    id renderer = YTKACEProductOverlayModelValue(overlay, @"renderer");
    if (renderer == overlay) renderer = nil;
    NSString *rendererIdentifier = nil;
    if (renderer != nil) {
        rendererIdentifier =
            YTKACEProductOverlayModelValue(renderer, @"overlayIdentifier");
        if ([rendererIdentifier isKindOfClass:NSString.class] &&
            YTKACEIsProductOverlayIdentifier(rendererIdentifier)) {
            return YES;
        }
        if (YTKACEProductPayloadMatches(renderer)) return YES;
    }
    BOOL timely =
        ([identifier isKindOfClass:NSString.class] &&
         YTKACEIsTimelyShelfOverlayIdentifier(identifier)) ||
        ([rendererIdentifier isKindOfClass:NSString.class] &&
         YTKACEIsTimelyShelfOverlayIdentifier(rendererIdentifier));
    if (timely &&
        (YTKACETimelyShelfShoppingPayloadMatches(overlay) ||
         (renderer != nil && YTKACETimelyShelfShoppingPayloadMatches(renderer)) ||
         YTKACETimelyShelfElementsShopping(overlay))) {
        return YES;
    }
    return NO;
}

static BOOL YTKACEShouldDropProductOverlay(id overlay) {
    return YTKACEFeatureEnabled(@"YTKACE.Preference.Overlay.ProductsHidden") &&
        YTKACEProductOverlayMatches(overlay);
}

static void YTKACEForwardProductOverlay(id receiver, SEL selector,
                                         id provider, id overlay,
                                         IMP original) {
    if (YTKACEShouldDropProductOverlay(overlay)) return;
    if (original != NULL) {
        ((void (*)(id, SEL, id, id))original)(
            receiver, selector, provider, overlay);
    }
}

static void YTKACEProductPillDidAddSubviewHook(UIView *receiver, SEL selector,
                                                UIView *subview) {
    static Class controlsClass;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        controlsClass = NSClassFromString(@"YTMainAppControlsOverlayView");
    });
    IMP original = (controlsClass != Nil &&
                    [receiver isKindOfClass:controlsClass])
        ? OriginalProductPillControlsDidAddSubview
        : OriginalProductPillOverlayDidAddSubview;
    if (original != NULL) {
        ((void (*)(id, SEL, id))original)(receiver, selector, subview);
    }
    YTKACEApplyProductVisibility(subview);
}

static NSArray<NSString *> *YTKACEProductPillTokens(void) {
    static NSArray<NSString *> *tokens;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        tokens = @[
            @"product_in_video", @"products_in_video",
            @"tagged_product", @"creator_product",
            @"shopping", @"merchandise",
            @"products", @"tagged"
        ];
    });
    return tokens;
}

// "product" only as the start of a word: labels are localized, and Spanish
// "reproductor" (the player's gear is "Configuración del reproductor")
// would otherwise hide it.
static BOOL YTKACEProductTokenHasBareProduct(NSString *token) {
    NSUInteger start = 0;
    while (start < token.length) {
        const NSRange found = [token rangeOfString:@"product" options:0
                                             range:NSMakeRange(start, token.length - start)];
        if (found.location == NSNotFound) return NO;
        start = NSMaxRange(found);
        if (found.location > 0 &&
            [NSCharacterSet.letterCharacterSet characterIsMember:[token characterAtIndex:found.location - 1]]) {
            continue;
        }
        NSString *rest = [token substringFromIndex:found.location];
        if ([rest hasPrefix:@"production"] || [rest hasPrefix:@"producer"] || [rest hasPrefix:@"productivity"]) continue;
        return YES;
    }
    return NO;
}

static BOOL YTKACEViewLooksLikeProductPill(UIView *view) {
    if (view == nil) return NO;
    // YouTube's own player buttons are never product pills.
    NSString *identifier = view.accessibilityIdentifier;
    if ([identifier hasPrefix:@"id.player."] || [identifier hasPrefix:@"id.autoplay."] ||
        [identifier hasPrefix:@"id.mdx."]) {
        return NO;
    }
    NSString *token = YTKACEOverlayToken(view);
    return YTKACEOverlayTokenMatches(token, YTKACEProductPillTokens()) ||
        YTKACEProductTokenHasBareProduct(token);
}

static void YTKACEProductHiddenCounted(UIView *view, BOOL willHide) {
    NSNumber *baseline = objc_getAssociatedObject(
        view, YTKACEProductHiddenAssociation);
    if (willHide) {
        if (baseline == nil && !view.hidden) YTKACEProductHiddenCount++;
    } else if (baseline != nil) {
        if (YTKACEProductHiddenCount > 0) YTKACEProductHiddenCount--;
    }
}

static BOOL YTKACEProductTokenInString(NSString *string) {
    if (string.length == 0) return NO;
    NSString *token = [string lowercaseString];
    return YTKACEOverlayTokenMatches(token, YTKACEProductPillTokens()) ||
        YTKACEProductTokenHasBareProduct(token);
}

static void YTKACEProductSetHidden(UIView *view, BOOL hidden) {
    if (view == nil ||
        [view.accessibilityIdentifier hasPrefix:@"YTKACE"]) {
        return;
    }

    NSNumber *baseline = objc_getAssociatedObject(
        view,
        YTKACEProductHiddenAssociation
    );
    if (hidden) {
        if (baseline == nil) {
            objc_setAssociatedObject(view,
                                     YTKACEProductHiddenAssociation,
                                     @(view.hidden),
                                     OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        view.hidden = YES;
        view.userInteractionEnabled = NO;
    } else if (baseline != nil) {
        view.hidden = baseline.boolValue;
        view.userInteractionEnabled = YES;
        objc_setAssociatedObject(view,
                                 YTKACEProductHiddenAssociation,
                                 nil,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}

static UIView *YTKACEFindForeignTextExcept(UIView *view, UIView *skip,
                                               NSUInteger depth) {
    if (view == nil || view == skip || depth > 4) return nil;
    if (view.hidden) return nil;
    if (depth == 0) {
        if (!YTKACEProductTokenInString(view.accessibilityLabel) &&
            view.accessibilityLabel.length > 1) {
            return view;
        }
    } else {
        if (YTKACEProductTokenInString(view.accessibilityLabel)) {
            return nil;
        }
        if (view.accessibilityLabel.length > 1) return view;
    }
    if (depth > 0) {
        if ([view isKindOfClass:UILabel.class]) {
            if (!YTKACEProductTokenInString(((UILabel *)view).text) &&
                ((UILabel *)view).text.length > 1) {
                return view;
            }
        } else if ([view isKindOfClass:UIButton.class]) {
            UIButton *button = (UIButton *)view;
            if (!YTKACEProductTokenInString(button.currentTitle) &&
                button.currentTitle.length > 1) {
                return view;
            }
            if (!YTKACEProductTokenInString(button.accessibilityIdentifier) &&
                button.accessibilityIdentifier.length > 1) {
                return view;
            }
        } else if ([view isKindOfClass:UIControl.class]) {
            if (!YTKACEProductTokenInString(view.accessibilityIdentifier) &&
                view.accessibilityIdentifier.length > 1) {
                return view;
            }
        }
    }
    for (UIView *subview in view.subviews) {
        UIView *found = YTKACEFindForeignTextExcept(subview, skip, depth + 1);
        if (found != nil) return found;
    }
    return nil;
}

static void YTKACEHideProductPill(UIView *pill, BOOL hide) {
    YTKACEProductHiddenCounted(pill, hide);
    YTKACEProductSetHidden(pill, hide);
    if (!hide) return;
    UIView *child = pill;
    for (NSUInteger level = 0; level < 4; level++) {
        UIView *parent = child.superview;
        if (parent == nil || parent == child) break;
        NSString *parentClass = NSStringFromClass(parent.class);
        if ([parentClass containsString:@"VideoPlayerOverlay"] ||
            [parentClass containsString:@"ControlsOverlay"]) {
            break;
        }
        CGFloat h = CGRectGetHeight(parent.bounds);
        if (h <= 0.5 || h > 320.0) {
            if (!YTKACEViewLooksLikeProductPill(parent)) break;
        }
        if (YTKACEFindForeignTextExcept(parent, child, 0) != nil) break;
        YTKACEProductHiddenCounted(parent, YES);
        YTKACEProductSetHidden(parent, YES);
        child = parent;
    }
    if (child.superview != nil) {
        [child.superview setNeedsLayout];
    }
}

static void YTKACESetOverlayForcedVisible(UIView *view, BOOL forced) {
    NSDictionary *baseline = objc_getAssociatedObject(
        view,
        YTKACEOverlayForcedAssociation
    );
    if (forced) {
        if (baseline == nil) {
            baseline = @{@"hidden": @(view.hidden), @"alpha": @(view.alpha)};
            objc_setAssociatedObject(view,
                                     YTKACEOverlayForcedAssociation,
                                     baseline,
                                     OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        view.hidden = NO;
        view.alpha = 1.0;
    } else if (baseline != nil) {
        view.hidden = [baseline[@"hidden"] boolValue];
        view.alpha = [baseline[@"alpha"] doubleValue];
        objc_setAssociatedObject(view,
                                 YTKACEOverlayForcedAssociation,
                                 nil,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}

// Debug only. Never read labels or video titles into the diagnostic.
void YTKACETraceSeekFeedback(UIView *source, NSString *event);
void YTKACETraceSeekFeedback(UIView *source, NSString *event) {
    if (!YTKACEDebugLogsEnabled() || !NSThread.isMainThread || !source.window) return;
    __weak UIView *weakSource = source;
    // Rate-limit independent bursts so quick releases are still captured.
    static CFTimeInterval nextSample[3];
    int kind = [event isEqualToString:@"hold"] ? 0 : [event isEqualToString:@"hold-release"] ? 1 : 2;
    CFTimeInterval now = CACurrentMediaTime();
    if (now < nextSample[kind]) return;
    nextSample[kind] = now + .5;
    const int delays[] = {0, 65, 220, 400};
    for (int ms : delays) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, ms * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
            UIView *view = weakSource;
            if (!view.window || !YTKACEDebugLogsEnabled()) return;
            UIView *root = view;
            for (UIView *p = view; p && p != view.window; p = p.superview) {
                if (p.bounds.size.height > view.window.bounds.size.height * .85 &&
                    root.bounds.size.height >= 140) break;
                root = p;
                if (p.bounds.size.height >= 140 &&
                    [NSStringFromClass(p.class) containsString:@"PlayerView"]) break;
            }
            NSMutableArray<CALayer *> *layers = [NSMutableArray arrayWithObject:root.layer];
            NSMutableString *items = [NSMutableString string];
            static NSRegularExpression *pattern;
            if (!pattern) pattern = [NSRegularExpression regularExpressionWithPattern:
                @"seek|scrub|skip|rewind|forward|doubletap|speed|progress|feedback|indicator"
                options:NSRegularExpressionCaseInsensitive error:nil];
            for (NSUInteger i = 0; i < layers.count; ++i) {
                CALayer *l = layers[i];
                if (l.hidden || l.opacity < .01) continue;
                for (CALayer *child in l.sublayers) {
                    if (layers.count >= 420) break;
                    [layers addObject:child];
                }
                NSString *name = NSStringFromClass([l.delegate class] ?: l.class);
                // The 24 individual arrow glyphs crowd out the scrubber. Keep their containers.
                if ([name hasSuffix:@"DoubleTapChevronView"]) continue;
                CGSize size = l.bounds.size;
                BOOL badge = size.width >= 32 && size.width <= 165 && size.height >= 12 &&
                    size.height <= 46 && (l.cornerRadius > 3 || [l.delegate isKindOfClass:UILabel.class] ||
                                         [l isKindOfClass:CATextLayer.class]);
                if (!badge && ![pattern firstMatchInString:name options:0 range:NSMakeRange(0, name.length)]) continue;
                CGRect frame = [l convertRect:l.bounds toLayer:root.layer];
                if (!CGRectIntersectsRect(CGRectInset(root.bounds, -12, -32), frame)) continue;
                [items appendFormat:@" %@[%@]=%@", name,
                    CGRectGetMidY(frame) >= CGRectGetMaxY(root.bounds)-40 ? @"bottom" :
                    (CGRectGetMidY(frame) <= CGRectGetMinY(root.bounds)+65 ? @"top" : @"middle"),
                    NSStringFromCGRect(CGRectIntegral(frame))];
                if ([name containsString:@"ScrubberDotView"] || [name containsString:@"ScrubberLabelView"]) {
                    [items appendFormat:@" mask=%d shown=%@", l.mask != nil,
                        NSStringFromCGRect(l.presentationLayer.frame)];
                }
                if (items.length > 1300) break;
            }
            YTKACEDebugLog(@"seek-ui", @"%@ +%dms root=%@ %@ layers=%lu candidates=%@", event, ms,
                NSStringFromClass(root.class), NSStringFromCGSize(root.bounds.size), (unsigned long)layers.count, items);
        });
    }
}

// Some builds use custom recognizers for skip. Sample a second touch on
// the player, then reject every touch before UIKit can recognize or delay it.
@interface YTKACESeekTapProbe : NSObject <UIGestureRecognizerDelegate>
@property(nonatomic, strong) UITapGestureRecognizer *tap;
@end
@implementation YTKACESeekTapProbe
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gesture shouldReceiveTouch:(UITouch *)touch {
    if (touch.tapCount == 2 && YTKACEDebugLogsEnabled()) {
        UIView *view = gesture.view;
        CGFloat x = [touch locationInView:view].x;
        YTKACETraceSeekFeedback(view, x < CGRectGetMidX(view.bounds) ? @"double-left" : @"double-right");
    }
    return NO;
}
- (void)dealloc {
    [_tap.view removeGestureRecognizer:_tap];
}
@end

static void YTKACEWatchSeekTap(UIView *overlay, BOOL enabled) {
    static char key;
    YTKACESeekTapProbe *probe = objc_getAssociatedObject(overlay, &key);
    if (!enabled || !overlay.window) {
        if (probe) objc_setAssociatedObject(overlay, &key, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return;
    }
    UIView *root = overlay;
    for (UIView *v = overlay.superview; v && v != overlay.window; v = v.superview) {
        NSString *name = NSStringFromClass(v.class);
        if ([name isEqualToString:@"YTPlayerView"]) { root = v; break; }
        if ([name isEqualToString:@"YTMainAppVideoPlayerOverlayView"]) root = v;
    }
    if (!probe) {
        probe = [YTKACESeekTapProbe new];
        probe.tap = [[UITapGestureRecognizer alloc] initWithTarget:nil action:NULL];
        probe.tap.cancelsTouchesInView = NO;
        probe.tap.delaysTouchesBegan = NO;
        probe.tap.delaysTouchesEnded = NO;
        probe.tap.delegate = probe;
        objc_setAssociatedObject(overlay, &key, probe, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (probe.tap.view != root) [root addGestureRecognizer:probe.tap];
}

static void YTKACEApplyOverlayBehavior(UIView *view, NSString *token,
                                       const YTKACEOverlayOptions &options) {
    static NSArray<NSString *> *const transportTokens = @[@"playpause", @"play_pause", @"playbackbutton"];
    static NSArray<NSString *> *const controlsTokens = @[@"control", @"button"];
    BOOL force = (options.alwaysShowPlayPause && YTKACEOverlayTokenMatches(token, transportTokens)) || (options.alwaysShowControls && ([view isKindOfClass:UIControl.class] ||
        YTKACEOverlayTokenMatches(token, controlsTokens)));
    YTKACESetOverlayForcedVisible(view, force);

    BOOL previousNext = YTKACEOverlayTokenMatches(
        token, YTKACEPreviousNextTokens());
    BOOL disablePreviousNext = options.previousNextDisabled;
    if ([view isKindOfClass:UIControl.class]) {
        UIControl *controlView = (UIControl *)view;
        NSNumber *baseline = objc_getAssociatedObject(
            view,
            YTKACEOverlayEnabledAssociation
        );
        if (disablePreviousNext && previousNext) {
            if (baseline == nil) {
                objc_setAssociatedObject(view,
                                         YTKACEOverlayEnabledAssociation,
                                         @(controlView.enabled),
                                         OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
            if (controlView.enabled) controlView.enabled = NO;
            if (controlView.alpha != 0.35) controlView.alpha = 0.35;
        } else if (baseline != nil) {
            controlView.enabled = baseline.boolValue;
            controlView.alpha = 1.0;
            objc_setAssociatedObject(view,
                                     YTKACEOverlayEnabledAssociation,
                                     nil,
                                     OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    }
    if (previousNext) {
        UIView *container = view.superview;
        if ([NSStringFromClass(container.class)
                containsString:@"TransportControlsButtonView"]) {
            YTKACESetPreviousNextContainerEnabled(container,
                                                   !disablePreviousNext);
        }
    }

    NSValue *transform = objc_getAssociatedObject(
        view,
        YTKACEOverlayTransformAssociation
    );
    if (options.compactPreviousNext && previousNext) {
        if (transform == nil) {
            objc_setAssociatedObject(view,
                                     YTKACEOverlayTransformAssociation,
                                     [NSValue valueWithCGAffineTransform:view.transform],
                                     OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        CGAffineTransform scaled = CGAffineTransformScale(
            transform != nil ? transform.CGAffineTransformValue : view.transform,
            0.78,
            0.78
        );
        if (!CGAffineTransformEqualToTransform(view.transform, scaled)) view.transform = scaled;
    } else if (transform != nil) {
        view.transform = transform.CGAffineTransformValue;
        objc_setAssociatedObject(view,
                                 YTKACEOverlayTransformAssociation,
                                 nil,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }

    for (UIGestureRecognizer *recognizer in view.gestureRecognizers) {
        if (![recognizer isKindOfClass:UITapGestureRecognizer.class] ||
            ((UITapGestureRecognizer *)recognizer).numberOfTapsRequired < 2) {
            continue;
        }
        NSNumber *baseline = objc_getAssociatedObject(
            recognizer,
            YTKACEDoubleTapAssociation
        );
        if (options.doubleTapDisabled) {
            if (baseline == nil) {
                objc_setAssociatedObject(recognizer,
                                         YTKACEDoubleTapAssociation,
                                         @(recognizer.enabled),
                                         OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
            if (recognizer.enabled) recognizer.enabled = NO;
        } else if (baseline != nil) {
            recognizer.enabled = baseline.boolValue;
            objc_setAssociatedObject(recognizer,
                                     YTKACEDoubleTapAssociation,
                                     nil,
                                     OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    }
}

static void YTKACEApplyOverlayTree(UIView *view, const YTKACEOverlayOptions &options) {
    NSString *token = YTKACEOverlayToken(view);
    YTKACEApplyOverlayBehavior(view, token, options);
    YTKACESetOverlayHidden(view, YTKACEOverlayShouldHide(view, token, options));
    for (UIView *subview in view.subviews) {
        YTKACEApplyOverlayTree(subview, options);
    }
}

static void YTKACEApplyOverlaySelectors(id overlay, const YTKACEOverlayOptions &options) {
    static const struct { SEL selector; BOOL YTKACEOverlayOptions::*hidden; } bindings[] = {
        { NSSelectorFromString(@"autoplaySwitch"), &YTKACEOverlayOptions::autoplayHidden },
        { NSSelectorFromString(@"autoplayButton"), &YTKACEOverlayOptions::autoplayHidden },
        { NSSelectorFromString(@"captionsButton"), &YTKACEOverlayOptions::captionsButtonHidden },
        { NSSelectorFromString(@"closedCaptionsButton"), &YTKACEOverlayOptions::captionsButtonHidden },
        { NSSelectorFromString(@"castButton"), &YTKACEOverlayOptions::castHidden },
        { NSSelectorFromString(@"playbackRouteButton"), &YTKACEOverlayOptions::castHidden },
        { NSSelectorFromString(@"closedCaptionsOrSubtitlesButton"), &YTKACEOverlayOptions::captionsButtonHidden },
        { NSSelectorFromString(@"infoCardButton"), &YTKACEOverlayOptions::infoCardsHidden },
        { NSSelectorFromString(@"watermarkView"), &YTKACEOverlayOptions::watermarkHidden },
        { NSSelectorFromString(@"featuredChannelWatermarkImageView"), &YTKACEOverlayOptions::watermarkHidden },
        { NSSelectorFromString(@"endscreenView"), &YTKACEOverlayOptions::endScreenHidden },
        { NSSelectorFromString(@"creatorEndscreenView"), &YTKACEOverlayOptions::endScreenHidden },
        { NSSelectorFromString(@"playPauseButton"), &YTKACEOverlayOptions::playPauseHidden },
        { NSSelectorFromString(@"overflowButton"), &YTKACEOverlayOptions::moreButtonHidden },
        { NSSelectorFromString(@"settingsButton"), &YTKACEOverlayOptions::moreButtonHidden },
    };
    for (const auto &binding : bindings) {
        SEL selector = binding.selector;
        if (![overlay respondsToSelector:selector]) continue;
        id value = ((id (*)(id, SEL))objc_msgSend)(overlay, selector);
        if ([value isKindOfClass:UIView.class]) YTKACESetOverlayHidden(value, (options.*binding.hidden));
    }
}

static void YTKACESweepProductViews(UIView *root, BOOL hide) {
    if (root == nil) return;
    NSMutableArray<UIView *> *stack = [NSMutableArray arrayWithObject:root];
    while (stack.count != 0) {
        UIView *view = stack.lastObject;
        [stack removeLastObject];
        if (view.hidden &&
            objc_getAssociatedObject(view,
                                     YTKACEProductHiddenAssociation) != nil) {
            if (!hide) {
                YTKACEProductHiddenCounted(view, NO);
                YTKACEProductSetHidden(view, NO);
            } else {
                continue;
            }
        }
        if (hide && YTKACEViewLooksLikeProductPill(view)) {
            YTKACEHideProductPill(view, YES);
            continue;
        }
        if (!hide &&
            objc_getAssociatedObject(view,
                                     YTKACEProductHiddenAssociation) != nil) {
            YTKACEProductHiddenCounted(view, NO);
            YTKACEProductSetHidden(view, NO);
        }
        [stack addObjectsFromArray:view.subviews];
    }
}

static void YTKACEApplyProductVisibility(UIView *root) {
    if (root == nil) return;
    if (YTKACEFeatureEnabled(@"YTKACE.Preference.Overlay.ProductsHidden")) {
        YTKACESweepProductViews(root, YES);
    } else if (YTKACEProductHiddenCount > 0) {
        YTKACESweepProductViews(root, NO);
        if (YTKACEProductHiddenCount > 0) {
            YTKACEProductHiddenCount = 0;
        }
    }
}

BOOL YTKACEProductIdentifierMatches(NSString *identifier) {
    if (identifier.length == 0) return NO;
    return YTKACEProductTokenInString(identifier);
}

static id YTKACEElementsValue(id object, NSString *selectorName) {
    SEL selector = NSSelectorFromString(selectorName);
    if (object == nil || ![object respondsToSelector:selector]) return nil;
    return ((id (*)(id, SEL))objc_msgSend)(object, selector);
}

static NSString *YTKACEElementsTemplateURI(id node) {
    id controller = YTKACEElementsValue(node, @"nodeController");
    for (NSUInteger depth = 0; controller != nil && depth < 8; depth++) {
        id component = YTKACEElementsValue(controller, @"owningComponent");
        if (component != nil) {
            return [YTKACEElementsValue(component, @"templateURI") description];
        }
        controller = YTKACEElementsValue(controller, @"parent");
    }
    return nil;
}

// During an optimistic watch-page load the leaf can belong to a generic
// text component. Check its owner chain as well as the final template.
static BOOL WatchTitleContext(id node) {
    id controller = YTKACEElementsValue(node, @"nodeController");
    for (unsigned depth = 0; controller && depth < 10; ++depth) {
        id component = YTKACEElementsValue(controller, @"owningComponent");
        NSString *uri = [YTKACEElementsValue(component, @"templateURI") description];
        if ([uri hasPrefix:@"video_metadata"] || [uri hasPrefix:@"video_description_header."] ||
            [uri hasPrefix:@"watch_metadata"] || [uri hasPrefix:@"watch_next_metadata"] ||
            [uri hasPrefix:@"slim_video_metadata"] || [uri hasPrefix:@"video_primary_info."]) return YES;
        controller = YTKACEElementsValue(controller, @"parent");
    }
    return NO;
}

static NSAttributedString *WatchTitleFont(id node, NSAttributedString *text, BOOL knownTitle) {
    if (YTKACEFeatureEnabled(@"YTKACE.Preference.Appearance.ClassicFont")) return text;
    if (![text isKindOfClass:NSAttributedString.class] || text.length == 0) return text;

    static NSCharacterSet *japaneseCharacters;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSMutableCharacterSet *characters =
            [[NSCharacterSet characterSetWithRange:NSMakeRange(0x3040, 0x3100 - 0x3040)] mutableCopy]; // Kana
        [characters addCharactersInRange:NSMakeRange(0x3400, 0x4DC0 - 0x3400)]; // Han Extension A
        [characters addCharactersInRange:NSMakeRange(0x4E00, 0xA000 - 0x4E00)]; // Han
        [characters addCharactersInRange:NSMakeRange(0xFF66, 0xFFA0 - 0xFF66)]; // Half-width kana
        japaneseCharacters = [characters copy];
    });
    if ([text.string rangeOfCharacterFromSet:japaneseCharacters].location == NSNotFound ||
        !YTKACEMasterEnabled()) return text;

    if (!knownTitle && !WatchTitleContext(node)) return text;

    __block NSMutableAttributedString *result = nil;
    [text enumerateAttribute:NSFontAttributeName inRange:NSMakeRange(0, text.length)
                     options:0 usingBlock:^(id value, NSRange range, __unused BOOL *stop) {
        if (![value isKindOfClass:UIFont.class]) return;
        UIFont *font = value;
        NSString *name = font.fontName;
        // Match the larger YouTube display type used for the title in these templates.
        if (font.pointSize < 16.0 ||
            (!knownTitle && ![name hasPrefix:@"YouTubeSans"] && ![name hasPrefix:@"YouTubeMarquee"] &&
             ![name hasPrefix:@"YTSans"])) return;
        UIFont *bold = [UIFont boldSystemFontOfSize:font.pointSize];
        if ([font isEqual:bold] || [name containsString:@"Emoji"]) return;
        if (result == nil) result = [text mutableCopy];
        [result addAttribute:NSFontAttributeName value:bold
                       range:range];
    }];
    return result ?: text;
}

NSAttributedString *YTKACEWatchTitleWithSystemFont(id node, NSAttributedString *text) {
    return WatchTitleFont(node, text, NO);
}

static BOOL DurationString(NSString *text) {
    if (text.length < 4 || text.length > 9) return NO;
    static NSRegularExpression *clock;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        clock = [NSRegularExpression regularExpressionWithPattern:
            @"^([0-9]{1,3}:)?[0-5]?[0-9]:[0-5][0-9]$" options:0 error:NULL];
    });
    return [clock firstMatchInString:text options:0 range:NSMakeRange(0, text.length)] != nil;
}

static char badgeOpaque;
static char durationOriginal, durationTarget, durationEffects, durationApplied;

static char livePlateKey;

static void RemoveLivePlate(CALayer *badge) {
    CALayer *plate = objc_getAssociatedObject(badge, &livePlateKey);
    if (!plate) return;
    [plate removeFromSuperlayer];
    objc_setAssociatedObject(badge, &livePlateKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

// A node's rasterized contents paint over its backgroundColor. Put the
// solid fill above that surface but below both native foreground layers.
static void UpdateLivePlate(CALayer *badge, CALayer *text, UIColor *fill) {
    CALayer *label = text;
    while (label && label.superlayer != badge) label = label.superlayer;
    if (!label || CGRectIsEmpty(badge.bounds)) {
        RemoveLivePlate(badge);
        return;
    }
    CALayer *plate = objc_getAssociatedObject(badge, &livePlateKey);
    CALayer *front = label;
    for (CALayer *child in badge.sublayers) {
        if (child == label) break;
        if (child == plate || child.hidden) continue;
        // Even a not-yet-sized child can be the broadcast icon.
        if (child.bounds.size.width < badge.bounds.size.width * .78 ||
            child.bounds.size.height < badge.bounds.size.height * .72) {
            front = child;
            break;
        }
    }
    if (!plate) {
        plate = [CALayer layer];
        plate.name = @"YTKACE.ThumbnailLiveFill";
        plate.backgroundColor = fill.CGColor;
        plate.contentsScale = badge.contentsScale;
        objc_setAssociatedObject(badge, &livePlateKey, plate, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (!CGRectEqualToRect(plate.frame, badge.bounds)) plate.frame = badge.bounds;
    CGFloat radius = badge.cornerRadius > 0 ? badge.cornerRadius :
        MIN(4.0, CGRectGetHeight(badge.bounds) * .2);
    if (plate.cornerRadius != radius) plate.cornerRadius = radius;
    if (plate.maskedCorners != badge.maskedCorners) plate.maskedCorners = badge.maskedCorners;
    if (![plate.cornerCurve isEqualToString:badge.cornerCurve]) plate.cornerCurve = badge.cornerCurve;
    NSArray<CALayer *> *children = badge.sublayers;
    NSUInteger pos = [children indexOfObjectIdenticalTo:front];
    if (pos == NSNotFound) return;
    if (pos == 0 || children[pos - 1] != plate) {
        [plate removeFromSuperlayer];
        [badge insertSublayer:plate below:front];
        if (YTKACEDebugLogsEnabled()) {
            YTKACEDebugLog(@"thumb-badge", @"live fill installed size=%@ contents=%d opacity=%.2f children=%lu",
                NSStringFromCGSize(badge.bounds.size), badge.contents != nil, badge.opacity,
                (unsigned long)badge.sublayers.count);
        }
    }
}

static void RestoreDuration(CALayer *badge) {
    RemoveLivePlate(badge);
    id saved = objc_getAssociatedObject(badge, &durationOriginal);
    if (!saved) return;
    UIColor *applied = objc_getAssociatedObject(badge, &durationApplied);
    if (badge.backgroundColor && CGColorEqualToColor(badge.backgroundColor, applied.CGColor))
        badge.backgroundColor = saved == NSNull.null ? NULL : [(UIColor *)saved CGColor];
    if (objc_getAssociatedObject(badge, &badgeOpaque)) {
        badge.opaque = YES;
        objc_setAssociatedObject(badge, &badgeOpaque, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    NSHashTable *effects = objc_getAssociatedObject(badge, &durationEffects);
    for (CALayer *effect in effects) effect.hidden = NO;
    [effects removeAllObjects];
    objc_setAssociatedObject(badge, &durationOriginal, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(badge, &durationApplied, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static char badgeNodes, badgePending, badgeLinked;

static BOOL BadgeLive(NSString *label) {
    return [label isEqualToString:@"ライブ"] || [label.uppercaseString isEqualToString:@"LIVE"] ||
           [label isEqualToString:@"ライブ配信中"];
}

static NSString *BadgeLabel(NSString *raw) {
    static NSCharacterSet *trim;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSMutableCharacterSet *set = [NSCharacterSet.whitespaceAndNewlineCharacterSet mutableCopy];
        [set addCharactersInString:@"\uFFFC\u200E\u200F\u200B"];
        trim = set;
    });
    return [raw stringByTrimmingCharactersInSet:trim];
}

// A text layer may be installed before the thumbnail has a frame. Keep
// weak references on its nearest containers for subsequent image callbacks.
static void LinkBadge(id node, CALayer *text) {
    CALayer *p = text.superlayer;
    for (int i = 0; p && i < 24; ++i, p = p.superlayer) {
        if ([p.delegate isKindOfClass:UIWindow.class] ||
            [p.delegate isKindOfClass:UIScrollView.class]) break;
        NSHashTable *nodes = objc_getAssociatedObject(p, &badgeNodes);
        if (!nodes) {
            nodes = [NSHashTable weakObjectsHashTable];
            objc_setAssociatedObject(p, &badgeNodes, nodes, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        if (![nodes containsObject:node]) [nodes addObject:node];
        if ([p.delegate isKindOfClass:UICollectionViewCell.class]) break;
    }
}

static BOOL LiveSurface(CALayer *part) {
    CGColorRef color = part.backgroundColor;
    if (!color || CGColorGetNumberOfComponents(color) != 4) return NO;
    const CGFloat *v = CGColorGetComponents(color);
    return v && v[0] > .65 && v[1] < .5 && v[2] < .65 && v[3] > .1;
}


// Texture resolves the parent's size range before applying the node's style.
// An exact 4:5 range from Elements wins over all three style heights. Only
// adjust nodes identified on the main thread, never inspect UIKit here.
struct HomeSizeRange { CGSize min, max; };
static NSString *const ShortenHomeKey = @"YTKACE.Preference.Feed.HomeShortenChannelName";
static NSString *const CompactHomeKey = @"YTKACE.Preference.Feed.HomeCompactSpacing";
static NSString *const HomeSeparatorsKey = @"YTKACE.Preference.Feed.HomeCompactSeparators";
static char homeThumbSize, homePaddingOwner, homePaddingBlocked, homeRowHeight;
static NSHashTable<UICollectionView *> *homeSpacingFeeds;
@interface YTKACEHomeSpacing : NSObject
@property(nonatomic, weak) UICollectionViewCell *cell;
@property(nonatomic, weak) id node;
@property(nonatomic, weak) UIView *renderer;
@property(nonatomic, weak) UICollectionView *feed;
@property(nonatomic, copy) NSIndexPath *path;
// Published once on the node for Texture's off-main measurement path.
@property(nonatomic) CGSize natural;
@property(nonatomic) CGFloat thumb, cut;
@property(nonatomic) BOOL raisedClip, preserving, expanded, listOnly, tight, spacer;
@end
@implementation YTKACEHomeSpacing
@end
static char extraKey, extraViewKey, extraSlotKey;
@interface YTKACEExtraExtent : NSObject
@property(nonatomic, weak) UICollectionViewCell *cell;
@property(nonatomic, weak) id slot;
@property(nonatomic, copy) NSArray *savedStyle;
@property(nonatomic) CGSize natural;
@property(nonatomic) CGFloat cut;
@property(nonatomic) BOOL listOnly;
@property(nonatomic, weak) id node;
@property(nonatomic, weak) UIView *view;
@property(nonatomic, weak) UICollectionView *feed;
@property(nonatomic, copy) NSIndexPath *path;
@end
@implementation YTKACEExtraExtent
@end
static IMP originalCardSize, originalListSize;
static char homeExtentMap, homeListDelegateSeen;

// A cell's own layout (and all of its children) stays at natural size.
// Never feed a smaller min/max style back to Texture's flex calculation.
static CGSize HomeListExtent(id node, CGSize size, BOOL fromList) {
    YTKACEExtraExtent *extra = node ? objc_getAssociatedObject(node, &extraKey) : nil;
    if (extra && feed_extras::standalone(extra.natural.height, extra.cut) && (fromList || !extra.listOnly)) {
        CGSize original = extra.natural;
        size.height = feed_extras::extent(size.width,size.height,original.width,original.height,extra.cut);
        return size;
    }
    YTKACEHomeSpacing *marker = node ? objc_getAssociatedObject(node, &homePaddingOwner) : nil;
    if (marker && (fromList || !marker.listOnly)) {
        CGSize natural = marker.natural;
        if (marker.spacer) {
            size.height = home_thumbnail::stripHeight(natural.width, natural.height, size.width, size.height);
            return size;
        }
        size.height = home_thumbnail::listHeight(natural.width, natural.height, size.width, size.height, marker.cut);
    }
    return size;
}
static CGSize HomeCalculatedSize(id node, SEL cmd) {
    CGSize native = ((CGSize (*)(id,SEL))originalCardSize)(node, cmd);
    return HomeListExtent(node, native, NO);
}
static void PrepareHomeStrip(UICollectionView *feed, NSIndexPath *path, id node, CGSize size);
static CGSize HomeListSize(id owner, SEL cmd, UICollectionView *list, UICollectionViewLayout *layout, NSIndexPath *path) {
    CGSize size = ((CGSize (*)(id,SEL,id,id,id))originalListSize)(owner,cmd,list,layout,path);
    if (!NSThread.isMainThread || size.width < 240 || !path) return size;
    // Some collections implement the delegate but use a different layout.
    // Select this path only after the actual feed has called it.
    if (!objc_getAssociatedObject(list, &homeListDelegateSeen))
        objc_setAssociatedObject(list, &homeListDelegateSeen, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    NSMapTable *bindings = objc_getAssociatedObject(list, &homeExtentMap);
    id node = [bindings objectForKey:path];
    SEL nodeAt = NSSelectorFromString(@"nodeForItemAtIndexPath:");
    BOOL strip = home_thumbnail::emptyStrip(size.width, size.height, list.bounds.size.width, 0, 0);
    if ((!node && (!strip || !YTKACEFeatureEnabled(HomeSeparatorsKey))) ||
        ![list respondsToSelector:nodeAt]) return size;
    id actual = ((id (*)(id,SEL,id))objc_msgSend)(list, nodeAt, path);
    if (!actual) return size;
    if (actual != node) {
        if (!strip) return size;
        PrepareHomeStrip(list, path, actual, size);
        YTKACEHomeSpacing *marker = objc_getAssociatedObject(actual, &homePaddingOwner);
        if (!marker.spacer || marker.feed != list || ![marker.path isEqual:path]) return size;
    }
    return HomeListExtent(actual, size, YES);
}
static void InstallHomeSizing(NSString *name, NSString *selector, unsigned args, IMP hook, IMP *original) {
    Method m = class_getInstanceMethod(NSClassFromString(name), NSSelectorFromString(selector));
    if (!m || method_getNumberOfArguments(m) != args) return;
    char result[64] = {};
    method_getReturnType(m, result, sizeof(result));
    if (!strcmp(result, @encode(CGSize)))
        YTKACEInstallInstanceHook(name, selector, hook, original);
}
static IMP originalHomeMeasure;

extern "C" BOOL YTKACEIsCollapsedGIFNode(id node, CGFloat minimum, CGFloat maximum);
extern "C" void YTKACEPrepareCommentImage(id image);
static id HomeMeasure(id node, SEL cmd, HomeSizeRange range, CGSize parent) {
    if (range.max.width >= 240 && objc_getAssociatedObject(node, &extraSlotKey))
        range.min.height = range.max.height = 0;
    if (range.max.height > 0 && YTKACEIsCollapsedGIFNode(node, range.min.height, range.max.height)) {
        range.min.height = range.max.height = 0;
    }
    if (range.max.width >= 240 && range.min.height > home_thumbnail::height(range.max.width)) {
        NSValue *value = objc_getAssociatedObject(node, &homeThumbSize);
        if (value) {
            CGSize before = value.CGSizeValue;
            if (home_thumbnail::forcedPortrait(before.width, before.height, range.max.width,
                                               range.min.height, range.max.height)) {
                range.min.height = range.max.height = home_thumbnail::height(range.max.width);
                if (fabs(parent.height - before.height) <= 2) parent.height = range.max.height;
            }
        }
    }
    // A collection can ask the root to fit its already-trimmed extent.
    // Give the renderer the original budget, including the last text line.
    if (range.max.width >= 240) {
        YTKACEExtraExtent *extra = objc_getAssociatedObject(node, &extraKey);
        if (extra && feed_extras::standalone(extra.natural.height, extra.cut) && fabs(extra.natural.width-range.max.width)<1 &&
            fabs(extra.natural.height-extra.cut-range.max.height)<.6) {
            if (fabs(parent.height-range.max.height)<.6) parent.height = extra.natural.height;
            if (fabs(range.min.height-range.max.height)<.6) range.min.height = extra.natural.height;
            range.max.height = extra.natural.height;
        }
        YTKACEHomeSpacing *marker = objc_getAssociatedObject(node, &homePaddingOwner);
        if (marker) {
            CGSize natural = marker.natural;
            if (home_thumbnail::compactExtent(natural.width, natural.height, range.max.width, range.max.height, marker.cut)) {
                if (fabs(parent.height - range.max.height) <= 1) parent.height = natural.height;
                if (fabs(range.min.height - range.max.height) < 1) range.min.height = natural.height;
                range.max.height = natural.height;
            }
        }
    }
    return ((id (*)(id, SEL, HomeSizeRange, CGSize))originalHomeMeasure)(node, cmd, range, parent);
}

static void InstallHomeMeasure(void) {
    // Prefer the list delegate so the renderer never reads a shorter calculatedSize.
    if ([NSClassFromString(@"ASCollectionView") instancesRespondToSelector:NSSelectorFromString(@"nodeForItemAtIndexPath:")])
        InstallHomeSizing(@"ASCollectionView", @"collectionView:layout:sizeForItemAtIndexPath:", 5,
                      (IMP)HomeListSize, &originalListSize);
    InstallHomeSizing(@"ASCellNode", @"calculatedSize", 2, (IMP)HomeCalculatedSize, &originalCardSize);
    NSString *name = @"layoutThatFits:parentSize:";
    Method m = class_getInstanceMethod(NSClassFromString(@"ASDisplayNode"), NSSelectorFromString(name));
    if (!m || method_getNumberOfArguments(m) != 4) return;
    char result[32] = {}, range[128] = {}, parent[64] = {};
    method_getReturnType(m, result, sizeof(result));
    method_getArgumentType(m, 2, range, sizeof(range));
    method_getArgumentType(m, 3, parent, sizeof(parent));
    const char *fields = strchr(range, '=');
    if (result[0] != '@' || strcmp(parent, @encode(CGSize)) != 0 || range[0] != '{' ||
        !fields || strcmp(fields, "={CGSize=dd}{CGSize=dd}}") != 0) return;
    YTKACEInstallInstanceHook(@"ASDisplayNode", name, (IMP)HomeMeasure, &originalHomeMeasure);
}

// Texture uses {unit, value} for style dimensions. Constrain the thumbnail
// wrappers rather than resizing the cell or stretching its bitmap.
typedef struct { NSInteger unit; CGFloat value; } HomeThumbDimension;
static char homeThumbState, homeLastReason, homeAttempts, homeSample;
static IMP originalHomeHit;
static void HomeReason(UICollectionViewCell *cell, NSString *reason) {
    if (!YTKACEDebugLogsEnabled() || [objc_getAssociatedObject(cell, &homeLastReason) isEqual:reason]) return;
    objc_setAssociatedObject(cell, &homeLastReason, reason, OBJC_ASSOCIATION_COPY_NONATOMIC);
    YTKACEDebugLog(@"home-thumbnail", @"reason=%@ row=%.1fx%.1f", reason,
                   cell.bounds.size.width, cell.bounds.size.height);
}

static BOOL HomeMoving(UICollectionView *feed) {
    return feed.tracking || feed.dragging || feed.decelerating || feed.hasUncommittedUpdates;
}

@class YTKACEWideFlight;
@interface YTKACEHomeThumbState : NSObject
@property(nonatomic, weak) CALayer *media;
@property(nonatomic, weak) YTKACEWideFlight *wideTask;
@property(nonatomic, weak) CALayer *timeText;
@property(nonatomic, weak) CALayer *movedBadge;
@property(nonatomic) CGPoint originalBadgePosition;
@property(nonatomic) CGPoint appliedBadgePosition;
@property(nonatomic) BOOL artworkOnly;
@property(nonatomic, strong) UIImage *wideImage;
@property(nonatomic, copy) NSString *wideID;
@property(nonatomic, strong) CALayer *wideLayer;
@property(nonatomic, strong) id handoffBitmap;
@property(nonatomic) BOOL attachmentPending;
@property(nonatomic, weak) CALayer *artwork;
@property(nonatomic) BOOL verifiedTemplate;
@property(nonatomic) BOOL verifying;
@property(nonatomic) BOOL search;
@property(nonatomic) CGFloat originalRow;
@property(nonatomic) CFTimeInterval discovered;
@property(nonatomic) NSUInteger imageChecks;
@property(nonatomic) BOOL provisional;
@property(nonatomic) BOOL prepared;
@property(nonatomic) unsigned idChecks;
@property(nonatomic) unsigned rebindChecks;
@property(nonatomic, copy) NSString *reservation;
@property(nonatomic, strong) NSNumber *deadline;
@property(nonatomic, weak) UICollectionViewCell *cell;
@property(nonatomic, weak) CALayer *outer;
@property(nonatomic) BOOL attempted;
@property(nonatomic) BOOL pending;
@property(nonatomic) BOOL restored;
@property(nonatomic, copy) NSIndexPath *path;
@property(nonatomic, weak) id firstNode;
@property(nonatomic, weak) id searchRoot;
@property(nonatomic) unsigned attachmentRetries;
@property(nonatomic, weak) UICollectionView *feed;
@property(nonatomic) CGFloat width;
@property(nonatomic, strong) NSMapTable<id, NSArray<NSValue *> *> *saved;
@end
@implementation YTKACEHomeThumbState
@end

// Only the main results list qualifies. A nested carousel, chip list or
// watch-next overlay must never enter the search thumbnail pipeline.
static BOOL IsSearchResultsFeed(UICollectionView *feed) {
    if (!feed.window || feed.bounds.size.height < 300 ||
        feed.bounds.size.width < feed.window.bounds.size.width * .85) return NO;
    for (UIResponder *r = feed.nextResponder; r; r = r.nextResponder) {
        if ([r isKindOfClass:UICollectionViewCell.class] || [r isKindOfClass:UICollectionView.class] ||
            [r isKindOfClass:NSClassFromString(@"YTWatchNextResultsViewController")]) return NO;
        if ([r isKindOfClass:NSClassFromString(@"YTSearchResultsViewController")]) return YES;
    }
    return NO;
}

static NSString *const WideHomeKey = @"YTKACE.Preference.Feed.HomeWideThumbnails";
static NSString *const WideSearchKey = @"YTKACE.Preference.Feed.SearchWideThumbnails";
struct CardSettings { BOOL home, search, shorten; home_thumbnail::Spacing spacing; };
static CardSettings ReadCardSettings() {
    return {YTKACEFeatureEnabled(WideHomeKey), YTKACEFeatureEnabled(WideSearchKey),
            YTKACEFeatureEnabled(ShortenHomeKey),
            {YTKACEFeatureEnabled(CompactHomeKey) != NO, YTKACEFeatureEnabled(HomeSeparatorsKey) != NO}};
}
static NSHashTable<UICollectionView *> *wideFeeds;
// Resolve a feed only once per operation. Do not persist its surface
// across reparenting, rotation, or a new search.
static BOOL HomeCardFeed(UICollectionView *feed, BOOL *isSearch = nullptr) {
    UIWindow *window = feed.window;
    if (!window || window.bounds.size.height <= window.bounds.size.width || !YTKACEMasterEnabled()) return NO;
    BOOL search = IsSearchResultsFeed(feed);
    if (isSearch) *isSearch = search;
    return search || YTKACEIsHomeThumbnailFeed(feed);
}

static BOOL HomeThumbFeed(UICollectionView *feed, BOOL *isSearch = nullptr) {
    BOOL search = NO;
    if (!HomeCardFeed(feed, &search)) return NO;
    if (isSearch) *isSearch = search;
    if (!wideFeeds) wideFeeds = [NSHashTable weakObjectsHashTable];
    if (![wideFeeds containsObject:feed]) [wideFeeds addObject:feed];
    const auto flags = layout_work::settings<ReadCardSettings>();
    return search ? flags.search : flags.home;
}

static BOOL SameThumbnailFeed(YTKACEHomeThumbState *state) {
    BOOL search = NO;
    return HomeThumbFeed(state.feed, &search) && state.search == search;
}

static BOOL HomeMediaAttached(YTKACEHomeThumbState *state) {
    UICollectionViewCell *cell = state.cell;
    if (!cell || !state.feed || ![cell isDescendantOfView:state.feed]) return NO;
    CALayer *layer = state.media;
    while (layer && layer != cell.layer) layer = layer.superlayer;
    return layer != nil && fabs(state.width - state.media.bounds.size.width) <= 2;
}

// A row can be rebound to another cell by Texture while the previous
// measurement is being committed. Bound that case across cell lifetimes.
static BOOL HomeReserveResize(YTKACEHomeThumbState *state) {
    UICollectionView *feed = state.feed;
    NSIndexPath *path = state.path;
    NSString *videoID = state.wideID;
    // Search often reuses the same index path for a different query.
    NSString *slot = [NSString stringWithFormat:@"%ld/%ld/%@", (long)path.section, (long)path.item, videoID ?: @"-"];
    NSMutableDictionary<NSString *, NSNumber *> *times = objc_getAssociatedObject(feed, &homeAttempts);
    if (!times) {
        times = [NSMutableDictionary dictionary];
        objc_setAssociatedObject(feed, &homeAttempts, times, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    CFTimeInterval now = CACurrentMediaTime();
    // Throttle an interrupted measurement, not a confirmed video returning from cache.
    if (times[slot].doubleValue > now) return NO;
    if (!times[slot] && times.count >= 24) {
        for (NSString *old in times.allKeys)
            if (times[old].doubleValue <= now) [times removeObjectForKey:old];
        if (times.count >= 24) return NO;
    }
    state.reservation = slot;
    state.deadline = @(now + (videoID.length ? .18 : 4.0));
    times[slot] = state.deadline;
    return YES;
}

static BOOL HomeThumbRemeasure(id node, UICollectionView *feed) {
    // Invalidate the measured *row* too. Merely asking the thumbnail views
    // to lay out leaves the old row height and title origin in ASCollectionView.
    id root = node;
    SEL invalidate = NSSelectorFromString(@"invalidateCalculatedLayout");
    for (int i = 0; node && i < 24; ++i, node = YTKACEElementsValue(node, @"supernode")) {
        root = node;
        if ([node respondsToSelector:invalidate]) ((void (*)(id, SEL))objc_msgSend)(node, invalidate);
        if ([node respondsToSelector:@selector(setNeedsLayout)]) [node setNeedsLayout];
        if ([node isKindOfClass:NSClassFromString(@"ASCellNode")]) break;
    }
    SEL resize = NSSelectorFromString(@"nodeDidInvalidateSize:");
    if ([root isKindOfClass:NSClassFromString(@"ASCellNode")] && [feed respondsToSelector:resize]) {
        ((void (*)(id, SEL, id))objc_msgSend)(feed, resize, root);
        return YES;
    }
    return NO;
}

static NSArray<NSString *> *HomeThumbKeys(void) {
    static NSArray *keys;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ keys = @[@"height", @"minHeight", @"maxHeight"]; });
    return keys;
}

@interface YTKACEWideFlight : NSObject
@property(nonatomic, strong) NSURLSessionDataTask *task;
@property(nonatomic, strong) NSHashTable<YTKACEHomeThumbState *> *listeners;
@end
@implementation YTKACEWideFlight
@end

// Main queue only. Allow the incoming cell to take over the in-flight request.
static NSMutableDictionary<NSString *, YTKACEWideFlight *> *wideFlights;
static NSCache<NSString *, UIImage *> *wideCache;
static NSURLSession *wideSession;
static void LeaveWideFlight(YTKACEHomeThumbState *state) {
    YTKACEWideFlight *flight = state.wideTask;
    if (!flight) return;
    state.wideTask = nil;
    [flight.listeners removeObject:state];
    if (flight.listeners.count) return;
    NSString *key = state.wideID;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 150 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        if (wideFlights[key] != flight || flight.listeners.allObjects.count) return;
        [wideFlights removeObjectForKey:key];
        [flight.task cancel];
    });
}

static void ResetWideBadge(YTKACEHomeThumbState *state) {
    CALayer *badge = state.movedBadge;
    if (badge && CGPointEqualToPoint(badge.position, state.appliedBadgePosition)) {
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        badge.position = state.originalBadgePosition;
        [CATransaction commit];
    }
    state.movedBadge = nil;
}

static void RestoreHomeThumb(YTKACEHomeThumbState *state, BOOL rollback) {
    if (state.restored && rollback) return;
    // Interrupted search measurements retain the short same-ID cooldown
    // so that a new cell cannot restart the resize on every display frame.
    if (!rollback && !state.restored && state.reservation &&
        !(state.search && state.verifying && state.wideID)) {
        NSMutableDictionary *times = objc_getAssociatedObject(state.feed, &homeAttempts);
        if (times[state.reservation] == state.deadline) {
            [times removeObjectForKey:state.reservation];
            YTKACEDebugLog(@"thumb-rebind", @"surface=%@ row=%ld released=1 verifying=%d",
                state.search ? @"search" : @"home", (long)state.path.section, state.verifying);
        }
    }
    state.restored = YES;
    state.verifying = NO;
    LeaveWideFlight(state);
    ResetWideBadge(state);
    [state.wideLayer removeFromSuperlayer];
    state.wideLayer = nil;
    state.handoffBitmap = nil;
    state.wideImage = nil;
    UICollectionViewCell *cell = state.cell;
    if (cell && !rollback && objc_getAssociatedObject(cell, &homeThumbState) == state)
        objc_setAssociatedObject(cell, &homeThumbState, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    id first = state.firstNode;
    for (id node in state.saved) {
        if (!first) first = node;
        objc_setAssociatedObject(node, &homeThumbSize, nil, OBJC_ASSOCIATION_RETAIN);
        NSArray *old = [state.saved objectForKey:node];
        id style = YTKACEElementsValue(node, @"style");
        @try {
            for (NSUInteger i = 0; i < old.count; ++i)
                [style setValue:old[i] forKey:HomeThumbKeys()[i]];
        } @catch (__unused NSException *e) {}
    }
    [state.saved removeAllObjects];
    state.firstNode = nil;
    if (first && rollback && cell && [cell isDescendantOfView:state.feed] &&
        (!state.path || [state.path isEqual:[state.feed indexPathForCell:cell]]))
        HomeThumbRemeasure(first, state.feed);
}

// The search collection can recycle its UIKit cell while committing the
// same Texture node's new height. Save only a short-lived bitmap along
// with the size. Layers, badges and callbacks always stay cell-local.
static char searchTransfer;
static NSHashTable *searchHeldNodes;
static void EndSearchTransfer(id root, YTKACEHomeThumbState *next) {
    YTKACEHomeThumbState *held = root ? objc_getAssociatedObject(root, &searchTransfer) : nil;
    if (!held) return;
    objc_setAssociatedObject(root, &searchTransfer, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [searchHeldNodes removeObject:root];
    if (next && home_thumbnail::canTransfer(next.feed == held.feed, [next.path isEqual:held.path],
        [next.wideID isEqualToString:held.wideID], held.width, next.width)) {
        if (!next.wideImage) next.handoffBitmap = held.handoffBitmap;
        next.saved = held.saved;
        next.firstNode = held.firstNode;
        next.searchRoot = root;
        held.saved = nil;
        held.firstNode = nil;
        YTKACEDebugLog(@"search-bind", @"inherited row=%ld/%ld", (long)next.path.section, (long)next.path.item);
    } else {
        RestoreHomeThumb(held, NO);
    }
}
static void HoldSearchSize(YTKACEHomeThumbState *state) {
    id root = state.searchRoot;
    if (!root || !state.search || !state.wideID || !state.saved.count || !state.firstNode ||
        objc_getAssociatedObject(root, &searchTransfer)) return;
    YTKACEHomeThumbState *held = [YTKACEHomeThumbState new];
    held.saved = state.saved;
    held.firstNode = state.firstNode;
    held.feed = state.feed;
    held.path = state.path;
    held.width = state.width;
    held.wideID = state.wideID;
    id pixels = state.wideLayer.contents;
    if (pixels && CFGetTypeID((__bridge CFTypeRef)pixels) == CGImageGetTypeID()) {
        held.handoffBitmap = pixels;
        // The node may outlive the visible page. Don't pin decoded images
        // to the lifetime of every row or bypass the shared cache budget.
        __weak YTKACEHomeThumbState *weakHeld = held;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 250*NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
            weakHeld.handoffBitmap = nil;
        });
    }
    state.saved = nil;
    state.firstNode = nil;
    objc_setAssociatedObject(root, &searchTransfer, held, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    // A 350ms timer restored old styles as the next page arrived, even
    // while the scroll offset was constant. Bind lifetime to the row node,
    // with weak references back to it. Never retain the recycled cell.
    if (!searchHeldNodes) searchHeldNodes = [NSHashTable weakObjectsHashTable];
    [searchHeldNodes addObject:root];
}

static BOOL SetMeasuredHeight(id node, NSMapTable *saved, CGFloat target) {
    id style = YTKACEElementsValue(node, @"style");
    if (!style || [saved objectForKey:node]) return NO;
    NSMutableArray<NSValue *> *values = [NSMutableArray arrayWithCapacity:3];
    @try {
        for (NSString *key in HomeThumbKeys()) {
            NSValue *v = [style valueForKey:key];
            if (![v isKindOfClass:NSValue.class] || v.objCType[0] != '{') return NO;
            NSUInteger bytes = 0;
            NSGetSizeAndAlignment(v.objCType, &bytes, NULL);
            if (bytes != sizeof(HomeThumbDimension)) return NO;
            [values addObject:v];
        }
        [saved setObject:values forKey:node];
        HomeThumbDimension dim = {1, target};
        for (NSString *key in HomeThumbKeys()) {
            NSValue *v = [NSValue valueWithBytes:&dim objCType:values.firstObject.objCType];
            [style setValue:v forKey:key];
        }
        return YES;
    } @catch (__unused NSException *e) {
        for (NSUInteger i = 0; i < values.count; ++i) {
            @try { [style setValue:values[i] forKey:HomeThumbKeys()[i]]; }
            @catch (__unused NSException *ignored) {}
        }
        [saved removeObjectForKey:node];
        return NO;
    }
}

static BOOL HomeThumbExcluded(id node, CALayer *text, CALayer *media) {
    for (CALayer *layer = text; layer; layer = layer.superlayer) {
        UIView *view = [layer.delegate isKindOfClass:UIView.class] ? (UIView *)layer.delegate : nil;
        NSString *key = view.accessibilityIdentifier.lowercaseString;
        if ([key containsString:@"player_overlay"] || [key containsString:@"reel_"] ||
            [key containsString:@"shorts"] || [key containsString:@"playlist"] ||
            [key containsString:@"live_badge"] || [key containsString:@"channel_icon"]) return YES;
        if (layer == media) break;
    }
    id controller = YTKACEElementsValue(node, @"nodeController");
    for (int depth = 0; controller && depth < 12; ++depth) {
        id component = YTKACEElementsValue(controller, @"owningComponent");
        NSString *uri = [YTKACEElementsValue(component, @"templateURI") description].lowercaseString;
        if ([uri containsString:@"shorts"] || [uri containsString:@"reel"] ||
            [uri containsString:@"playlist"] || [uri containsString:@"promoted"] ||
            [uri containsString:@"live_stream"] || [uri containsString:@"upcoming"]) return YES;
        controller = YTKACEElementsValue(controller, @"parent");
    }
    return NO;
}

static id HomeThumbNode(CALayer *layer) {
    id node = YTKACEElementsValue(layer.delegate, @"asyncdisplaykit_node") ?:
              YTKACEElementsValue(layer, @"asyncdisplaykit_node");
    if (!node && [layer.delegate isKindOfClass:NSClassFromString(@"ASDisplayNode")]) node = layer.delegate;
    return node;
}

// Inspect only the visible card, once it stops moving. Keep the UIKit image
// and the layer's rendered backing separate: Texture can crop the latter.
static id HomeImageField(id object, NSString *name) {
    if (!object) return nil;
    @try {
        if ([object isKindOfClass:NSDictionary.class]) return [object objectForKey:name];
        SEL selector = NSSelectorFromString(name);
        if (![object respondsToSelector:selector]) return nil;
        Method method = class_getInstanceMethod(object_getClass(object), selector);
        if (!method || method_getNumberOfArguments(method) != 2) return nil;
        char result[32] = {};
        method_getReturnType(method, result, sizeof(result));
        if (result[0] == '@') return ((id (*)(id, SEL))objc_msgSend)(object, selector);
        if (result[0] && strchr("sSiIlLqQfd", result[0])) return [object valueForKey:name];
    } @catch (__unused NSException *exception) {}
    return nil;
}

static id ThumbnailCellNode(UICollectionViewCell *cell) {
    id root = HomeImageField(cell, @"node") ?: HomeThumbNode(cell.contentView.layer);
    Class cls = NSClassFromString(@"ASCellNode");
    for (int i=0; root && i<12; ++i) {
        if ([root isKindOfClass:cls]) return root;
        root = YTKACEElementsValue(root, @"supernode");
    }
    return nil;
}

// Only follow image metadata, never request a second feed or log URLs.
// No accessible sizes means unknown, not that YouTube sent no wide image.
static NSString *HomeImageOptions(id node) {
    if (!node) return @"unknown";
    NSMutableArray *queue = [NSMutableArray arrayWithObject:node];
    NSMutableOrderedSet<NSString *> *sizes = [NSMutableOrderedSet orderedSet];
    BOOL wide = NO;
    for (NSUInteger i = 0; i < queue.count && i < 18; ++i) {
        id model = queue[i];
        for (NSString *field in @[@"thumbnailsArray", @"sourcesArray", @"thumbnails", @"sources"]) {
            id list = HomeImageField(model, field);
            if (![list isKindOfClass:NSArray.class]) continue;
            NSUInteger count = MIN([(NSArray *)list count], (NSUInteger)16);
            for (NSUInteger j = 0; j < count; ++j) {
                id item = [(NSArray *)list objectAtIndex:j];
                id w = HomeImageField(item, @"width"), h = HomeImageField(item, @"height");
                if (![w isKindOfClass:NSNumber.class] || ![h isKindOfClass:NSNumber.class]) continue;
                double width = [w doubleValue], height = [h doubleValue];
                if (!(width > 0 && height > 0 && width <= 32768 && height <= 32768)) continue;
                if (width > height) wide = YES;
                if (sizes.count < 8) [sizes addObject:[NSString stringWithFormat:@"%.0fx%.0f", width, height]];
            }
        }
        for (NSString *field in @[@"imageModel", @"imageSource", @"thumbnail", @"thumbnailDetails",
                                  @"nodeController", @"owningComponent", @"model", @"renderer", @"thumbnailModel"]) {
            if (queue.count >= 18) break;
            id value = HomeImageField(model, field);
            if (!value || [value isKindOfClass:NSData.class] || [value isKindOfClass:NSString.class] ||
                [value isKindOfClass:NSNumber.class] || [value isKindOfClass:UIImage.class]) continue;
            if ([queue indexOfObjectIdenticalTo:value] == NSNotFound) [queue addObject:value];
        }
    }
    return sizes.count ? [NSString stringWithFormat:@"%@ sizes=%@", wide ? @"yes" : @"no",
                          [sizes.array componentsJoinedByString:@","]] : @"unknown";
}

static CGSize HomeDecodedPixels(id node, CALayer *layer) {
    UIImage *image = [layer.delegate isKindOfClass:UIImageView.class]
        ? [(UIImageView *)layer.delegate image] : HomeImageField(node, @"image");
    if (![image isKindOfClass:UIImage.class]) return CGSizeZero;
    return CGSizeMake(image.size.width * image.scale, image.size.height * image.scale);
}

static CALayer *HomeImageLayer(YTKACEHomeThumbState *state, CGSize *pixels) {
    CALayer *root = state.cell.contentView.layer;
    if (!root) return nil;
    NSMutableArray<CALayer *> *layers = [NSMutableArray arrayWithObject:root];
    CALayer *fallback = nil;
    for (NSUInteger i = 0; i < layers.count && i < 48; ++i) {
        CALayer *layer = layers[i];
        if (layer.hidden || layer.opacity < 0.01 || layer == state.wideLayer) continue;
        for (CALayer *child in layer.sublayers) {
            if (layers.count >= 48) break;
            if (child.bounds.size.width >= state.width * (state.verifying ? .30 : .80)) [layers addObject:child];
        }
        if (layer == root || layer.bounds.size.height < state.width * 0.45) continue;
        CGRect rect = [layer convertRect:layer.bounds toLayer:state.media];
        if (fabs(CGRectGetMidX(rect) - CGRectGetMidX(state.media.bounds)) > 8) continue;
        if (state.media == root) {
            if (fabs(rect.origin.y) > 24) continue;
            if (state.verifying) {
                if (fabs(rect.size.height - home_thumbnail::height(state.width)) > 2) continue;
            } else if (rect.size.height < state.width * 1.05) continue;
        } else if (fabs(CGRectGetMidY(rect) - CGRectGetMidY(state.media.bounds)) > 24) continue;
        id node = HomeThumbNode(layer);
        BOOL imageNode = [node isKindOfClass:NSClassFromString(@"ELMImageNode")] ||
                         [node isKindOfClass:NSClassFromString(@"ASImageNode")] ||
                         [layer.delegate isKindOfClass:UIImageView.class];
        if (imageNode) {
            CGSize size = HomeDecodedPixels(node, layer);
            if (size.width >= 100 && size.height > 0) {
                *pixels = size;
                return layer;
            }
            fallback = layer;
        } else if (!fallback && layer.contents) fallback = layer;
    }
    return fallback;
}

static void HomeLogImage(YTKACEHomeThumbState *state, CALayer *art, CGSize pixels, NSString *stage) {
    if (!YTKACEDebugLogsEnabled()) return;
    id node = HomeThumbNode(art);
    CGSize backing = CGSizeZero;
    id contents = art.contents;
    if (contents && CFGetTypeID((__bridge CFTypeRef)contents) == CGImageGetTypeID()) {
        CGImageRef raster = (__bridge CGImageRef)contents;
        backing = CGSizeMake(CGImageGetWidth(raster), CGImageGetHeight(raster));
    }
    NSString *options = HomeImageOptions(node);
    if ([options isEqualToString:@"unknown"] && art != state.outer)
        options = HomeImageOptions(HomeThumbNode(state.outer));
    CGRect bounds = art ? art.bounds : CGRectZero;
    CGRect crop = art ? art.contentsRect : CGRectZero;
    CGRect visible = art ? CGRectIntersection(bounds, [state.media convertRect:state.media.bounds toLayer:art]) : CGRectZero;
    YTKACEDebugLog(@"home-image", @"%@ row=%ld/%ld node=%@ decoded=%.0fx%.0f ratio=%.3f backing=%.0fx%.0f media=%@ image=%@ visible=%@ contentsRect=%@ gravity=%@ mask=%d wideCandidate=%@",
        stage, (long)state.path.section, (long)state.path.item, NSStringFromClass([node class]) ?: @"unknown",
        pixels.width, pixels.height, pixels.height > 0 ? pixels.width / pixels.height : 0.0,
        backing.width, backing.height, NSStringFromCGSize(state.media.bounds.size), NSStringFromCGSize(bounds.size),
        NSStringFromCGRect(visible), NSStringFromCGRect(crop), art.contentsGravity, art.masksToBounds, options);
}

// The duration is evidence of a standard video, not a measurement of the
// image itself. It may be backed by a UILabel, and its badge may not have
// a background, or may already have been styled on an earlier layout pass.
// Inspect the two full-size shells used for video thumbnails, without depending on the
// duration badge being a child of the image. Restrict traversal to this card.
static BOOL ConfirmThumbnailShell(CALayer *root, CGSize size) {
    if (!root) return NO;
    NSMutableArray<CALayer *> *queue = [NSMutableArray arrayWithObject:root];
    for (NSUInteger i = 0; i < queue.count; ++i) {
        CALayer *layer = queue[i];
        id node = HomeThumbNode(layer);
        if ([node isKindOfClass:NSClassFromString(@"YTInlinePlaybackPlayerNode")] ||
            [layer.delegate isKindOfClass:NSClassFromString(@"YTElementsInlineMutedPlaybackView")]) return YES;
        if ([node isKindOfClass:NSClassFromString(@"ELMContainerNode")] &&
            ([HomeImageField(node, @"debugName") isEqual:@"eml.thumbnail"] ||
             [HomeImageField(node, @"accessibilityIdentifier") isEqual:@"eml.thumbnail"])) return YES;
        for (CALayer *child in layer.sublayers) {
            if (queue.count >= 12) break;
            if (!child.hidden && fabs(child.bounds.size.height - size.height) < 2 &&
                fabs(child.bounds.size.width - size.width) < 2) [queue addObject:child];
        }
    }
    return NO;
}

static BOOL SearchMayChangeHeight(YTKACEHomeThumbState *state) {
    if (!state.search) return YES;
    UICollectionView *feed = state.feed;
    UICollectionViewCell *cell = state.cell;
    if (!feed.window || !cell.window) return NO;
    CGFloat top = cell.frame.origin.y - feed.bounds.origin.y;
    if (home_thumbnail::firstSearchPass(
        top, feed.bounds.size.height, CACurrentMediaTime()-state.discovered, feed.hasUncommittedUpdates,
        HomeMoving(feed), state.verifiedTemplate)) return YES;
    return home_thumbnail::searchCanSize(top, feed.bounds.size.height,
        cell.layer.presentationLayer != nil, feed.hasUncommittedUpdates);
}
static void ScheduleHomeResize(YTKACEHomeThumbState *state, unsigned attempt);
static void ApplyHomeResize(YTKACEHomeThumbState *state, BOOL mayResize);
static void BindMeasuredWideCard(UICollectionViewCell *cell, UICollectionView *feed, CALayer *text);
static void AlignWideBadge(YTKACEHomeThumbState *state);
static void FitHomeThumb(id textNode, CALayer *text, NSString *label) {
    if (!text || !NSThread.isMainThread) return;
    UICollectionViewCell *cell = nil;
    CALayer *media = nil, *outer = nil;
    CALayer *p = text.superlayer;
    for (int depth = 0; p && depth < 24; ++depth, p = p.superlayer) {
        if ([p.delegate isKindOfClass:UICollectionViewCell.class]) { cell = (UICollectionViewCell *)p.delegate; break; }
        if ([p.delegate isKindOfClass:UIScrollView.class]) return;
        CGSize size = p.bounds.size;
        if (!media && size.width >= 240 && size.height >= size.width * 1.05 && size.height <= size.width * 1.82) {
            CGRect time = [text convertRect:text.bounds toLayer:p];
            CGFloat margin = CGRectGetMaxY(p.bounds) - CGRectGetMaxY(time);
            if (margin < -2 || margin > 56) continue;
            media = p;
        }
        if (media && fabs(size.width - media.bounds.size.width) <= 2 &&
            fabs(size.height - media.bounds.size.height) <= 2) outer = p;
    }
    if (!cell || cell.bounds.size.width < 240) return;
    YTKACEHomeThumbState *existing = objc_getAssociatedObject(cell, &homeThumbState);
    if (existing && !existing.restored) {
        if (existing.timeText != text) {
            ResetWideBadge(existing);
            existing.timeText = text;
        }
        if (existing.wideLayer.superlayer && !existing.wideLayer.hidden) AlignWideBadge(existing);
        return;
    }
    UIView *parent = cell.superview;
    while (parent && ![parent isKindOfClass:UICollectionView.class]) parent = parent.superview;
    UICollectionView *feed = (UICollectionView *)parent;
    if (!feed.window || !YTKACEMasterEnabled()) return;
    BOOL search = NO;
    if (!HomeThumbFeed(feed, &search)) { HomeReason(cell, @"surface-or-orientation"); return; }
    if (cell.bounds.size.height <= cell.bounds.size.width) {
        if (DurationString(label) && !HomeThumbExcluded(textNode, text, cell.layer))
            BindMeasuredWideCard(cell, feed, text);
        return;
    }
    if (existing) return;
    // In some templates the time layer is a sibling of the image. Follow
    // only the leading, full-width wrappers above the metadata row.
    if (!media || cell.bounds.size.height - media.bounds.size.height < 28) {
        media = outer = nil;
        CALayer *container = cell.contentView.layer;
        for (int depth = 0; container && depth < 10; ++depth) {
            CALayer *next = nil;
            for (CALayer *child in container.sublayers) {
                if (child.bounds.size.width < cell.bounds.size.width * 0.85 ||
                    child.bounds.size.height < child.bounds.size.width * 1.05) continue;
                CGRect frame = [child convertRect:child.bounds toLayer:cell.layer];
                if (frame.origin.y < -2 || frame.origin.y > 24) continue;
                next = child;
                if (cell.bounds.size.height - CGRectGetMaxY(frame) < 28) continue;
                CGRect time = [text convertRect:text.bounds toLayer:child];
                CGFloat gap = CGRectGetMaxY(child.bounds) - CGRectGetMaxY(time);
                if (gap >= -2 && gap <= 56) {
                    if (!outer) outer = child;
                    media = child;
                    break;
                }
            }
            container = next;
        }
        if (!media || !outer) { HomeReason(cell, @"missing-media"); return; }
    }
    CGRect rect = [media convertRect:media.bounds toLayer:cell.layer];
    CGFloat width = media.bounds.size.width;
    if (!DurationString(label)) { HomeReason(cell, @"duration"); return; }
    if (HomeThumbExcluded(textNode, text, cell.layer)) { HomeReason(cell, @"excluded-template"); return; }
    if (!home_thumbnail::candidate(feed.bounds.size.width, cell.bounds.size.width, cell.bounds.size.height,
                                   rect.origin.x, rect.origin.y, width, media.bounds.size.height,
                                   feed.window.bounds.size.height > feed.window.bounds.size.width,
                                   true, false)) { HomeReason(cell, @"geometry"); return; }
    // Track the actual artwork, not the transient duration label. YouTube
    // removes the label when it inserts its inline preview, even when muted.
    YTKACEHomeThumbState *state = [YTKACEHomeThumbState new];
    state.timeText = text;
    state.discovered = CACurrentMediaTime();
    state.search = search;
    state.media = media;
    state.width = width;
    state.feed = feed;
    state.cell = cell;
    state.path = [feed indexPathForCell:cell];
    state.outer = outer;
    state.verifiedTemplate = ConfirmThumbnailShell(outer, media.bounds.size);
    objc_setAssociatedObject(cell, &homeThumbState, state, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    YTKACEDebugLog(@"home-first", @"detect row=%ld top=%.1f height=%.1f moving=%d",
        (long)state.path.section, cell.frame.origin.y - feed.bounds.origin.y,
        feed.bounds.size.height, HomeMoving(feed));
    // Reserve styles in the first layout. The collection invalidation itself
    // must run outside the callback, when the index path is stable.
    BOOL immediate = state.path && !feed.hasUncommittedUpdates &&
        home_thumbnail::reserve(0, cell.frame.origin.y - feed.bounds.origin.y,
                                feed.bounds.size.height, NO);
    YTKACEDebugLog(@"thumb-layout", @"surface=%@ section=%ld immediate=%d h=%.1f target=%.1f",
        state.search ? @"search" : @"home", (long)state.path.section, immediate,
        cell.bounds.size.height, home_thumbnail::height(width));
    if (immediate) [UIView performWithoutAnimation:^{ ApplyHomeResize(state, YES); }];
    else ScheduleHomeResize(state, 0);
}

static BOOL HomeNearby(YTKACEHomeThumbState *state) {
    CGRect viewport = state.feed.bounds;
    return state.feed.window && CGRectIntersectsRect(state.cell.frame,
        CGRectInset(viewport, 0, -viewport.size.height));
}

static void ScheduleHomeResize(YTKACEHomeThumbState *state, unsigned attempt) {
    if (state.pending || state.attempted || state.restored) return;
    state.pending = YES;
    __weak YTKACEHomeThumbState *weak = state;
    CGFloat offset = state.feed.contentOffset.y;
    unsigned delay = home_thumbnail::retryDelay(attempt);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, delay * NSEC_PER_MSEC),
                   dispatch_get_main_queue(), ^{
        YTKACEHomeThumbState *current = weak;
        if (!current || current.restored) return;
        current.pending = NO;
        UICollectionView *feed = current.feed;
        if (!HomeMediaAttached(current) || !HomeNearby(current) ||
            objc_getAssociatedObject(current.cell, &homeThumbState) != current) return;
        auto work = home_thumbnail::work(feed.contentOffset.y - offset, feed.tracking,
            feed.dragging, feed.decelerating, feed.hasUncommittedUpdates, current.prepared);
        if (work != home_thumbnail::Work::resize && (attempt == 0 || attempt == 10 || attempt == 24)) {
            YTKACEDebugLog(@"home-wide", @"row=%ld wait=%u tracking=%d drag=%d decel=%d updates=%d delta=%.1f prepared=%d",
                (long)current.path.section, attempt, feed.tracking, feed.dragging, feed.decelerating,
                feed.hasUncommittedUpdates, feed.contentOffset.y - offset, current.prepared);
        }
        if (home_thumbnail::reserve(CACurrentMediaTime() - current.discovered,
                current.cell.frame.origin.y - feed.bounds.origin.y, feed.bounds.size.height,
                feed.hasUncommittedUpdates, current.wideImage != nil)) work = home_thumbnail::Work::resize;
        if (feed.hasUncommittedUpdates || ![feed indexPathForCell:current.cell])
            work = home_thumbnail::Work::wait;
        if (work == home_thumbnail::Work::wait) {
            // Back off while a visible card is busy. A subsequent layout
            // can also resume it without waiting for another duration badge.
            if (attempt < 24) ScheduleHomeResize(current, attempt + 1);
            else HomeReason(current.cell, @"deferred-until-layout");
            return;
        }
        ApplyHomeResize(current, work == home_thumbnail::Work::resize);
    });
}

// Resolve only the current card. Never infer an ID from a previous player,
// a feed-wide position or another cell. No signed URLs leave the renderer.
static NSString *HomeArtworkID(YTKACEHomeThumbState *state, CALayer *art) {
    NSMutableArray *objects = [NSMutableArray array];
    for (CALayer *p = art; p && p != state.cell.layer && objects.count < 8; p = p.superlayer) {
        id node = HomeThumbNode(p);
        if (node && [objects indexOfObjectIdenticalTo:node] == NSNotFound) [objects addObject:node];
    }
    id cellNode = HomeImageField(state.cell, @"node");
    if (cellNode && [objects indexOfObjectIdenticalTo:cellNode] == NSNotFound) [objects addObject:cellNode];
    NSMutableArray<UIView *> *views = [NSMutableArray arrayWithObject:state.cell.contentView];
    Class preview = NSClassFromString(@"YTElementsInlineMutedPlaybackView");
    for (NSUInteger i = 0; i < views.count; ++i) {
        UIView *v = views[i];
        if ([v isKindOfClass:preview]) [objects addObject:v];
        for (UIView *child in v.subviews) {
            if (views.count >= 48) break;
            if (child.bounds.size.width >= state.width * .75) [views addObject:child];
        }
    }
    NSString *found = nil;
    for (NSUInteger i = 0; i < objects.count && i < 32; ++i) {
        id obj = objects[i];
        if (![obj isKindOfClass:NSData.class] && ![obj isKindOfClass:NSString.class] &&
            ![obj isKindOfClass:NSURL.class]) {
            id direct = HomeImageField(obj, @"videoId") ?: HomeImageField(obj, @"videoID");
            if ([direct isKindOfClass:NSString.class] && [direct length] == 11 &&
                home_thumbnail::validID([(NSString *)direct UTF8String] ?: "")) {
                if (found && ![found isEqualToString:direct]) return nil;
                found = direct;
            }
            static NSArray<NSString *> *fields = @[@"URL", @"url", @"imageURL", @"imageUrl", @"imageSource",
                    @"imageModel", @"nodeController", @"owningComponent", @"thumbnail", @"model",
                    @"videoRenderer", @"videoDetails", @"viewModel", @"elementRenderer", @"imageSources",
                    @"renderer", @"watchEndpoint", @"navigationEndpoint", @"sourcesArray",
                    @"thumbnailsArray", @"sources", @"thumbnails", @"properties", @"data"];
            for (NSString *field in fields) {
                if (objects.count >= 32) break;
                id value = HomeImageField(obj, field);
                if (!value || [value isKindOfClass:NSNumber.class] || [value isKindOfClass:UIImage.class]) continue;
                if ([value isKindOfClass:NSArray.class]) value = [(NSArray *)value firstObject];
                if (value && [objects indexOfObjectIdenticalTo:value] == NSNotFound) [objects addObject:value];
            }
            continue;
        }
        if ([obj isKindOfClass:NSURL.class]) obj = [(NSURL *)obj absoluteString];
        NSData *data = [obj isKindOfClass:NSString.class] ? [obj dataUsingEncoding:NSUTF8StringEncoding] : obj;
        if (!data.length || data.length > 256 * 1024) continue;
        std::string_view key;
        if (!home_thumbnail::collectID(std::string_view((const char *)data.bytes, data.length), key)) return nil;
        if (key.empty()) continue;
        NSString *candidate = [[NSString alloc] initWithBytes:key.data() length:key.size() encoding:NSASCIIStringEncoding];
        if (found && ![found isEqualToString:candidate]) return nil;
        found = candidate;
    }
    return found;
}

static BOOL RepairWideArtwork(YTKACEHomeThumbState *state);
static BOOL RetryArtworkAttachment(YTKACEHomeThumbState *state);
static void ReceiveHomeWide(YTKACEHomeThumbState *current, NSString *key, UIImage *image) {
    current.wideTask = nil;
    if (current.restored || ![key isEqualToString:current.wideID] ||
        objc_getAssociatedObject(current.cell, &homeThumbState) != current) return;
    BOOL sameFeed = SameThumbnailFeed(current);
    if (!image || !sameFeed) {
        HomeReason(current.cell, @"wide-unavailable");
        if (!image && current.search && current.provisional && current.wideLayer.contents &&
            sameFeed &&
            [current.path isEqual:[current.feed indexPathForCell:current.cell]] &&
            [key isEqualToString:HomeArtworkID(current, current.artwork)]) {
            current.provisional = NO;
            return; // retain the local bitmap without a second height change
        }
        RestoreHomeThumb(current, !current.search || SearchMayChangeHeight(current));
        return;
    }
    current.wideImage = image;
    current.prepared = YES;
    if (current.artworkOnly) {
        if (!RepairWideArtwork(current) &&
            !(current.search && RetryArtworkAttachment(current))) RestoreHomeThumb(current, NO);
        return;
    }
    if (!current.provisional) {
        current.attempted = NO;
        ScheduleHomeResize(current, 0);
        return;
    }
    BOOL bound = [current.path isEqual:[current.feed indexPathForCell:current.cell]] &&
                 [key isEqualToString:HomeArtworkID(current, current.artwork)];
    YTKACEDebugLog(@"home-first", @"swap row=%ld ms=%.1f bound=%d",
        (long)current.path.section, (CACurrentMediaTime()-current.discovered)*1000, bound);
    // A temporarily unbound cell must pass verification before we draw.
    if (!bound) {
        if (current.search && (RepairWideArtwork(current) || RetryArtworkAttachment(current))) return;
        if (!current.verifying) RestoreHomeThumb(current, SearchMayChangeHeight(current));
        return;
    }
    if (current.search && RepairWideArtwork(current)) return;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    current.wideLayer.contents = (__bridge id)image.CGImage;
    current.wideLayer.backgroundColor = NULL;
    [CATransaction commit];
    current.provisional = NO;
}

static void FetchWideTier(NSString *key, YTKACEWideFlight *flight, BOOL high) {
    NSString *tier = high ? @"maxresdefault.jpg" : @"mqdefault.jpg";
    NSURL *url = [NSURL URLWithString:[NSString stringWithFormat:@"https://i.ytimg.com/vi/%@/%@", key, tier]];
    __weak YTKACEWideFlight *weakFlight = flight;
    flight.task = [wideSession dataTaskWithURL:url completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        NSInteger status = [response isKindOfClass:NSHTTPURLResponse.class] ? [(NSHTTPURLResponse *)response statusCode] : 0;
        UIImage *image = nil;
        CGSize actual = CGSizeZero;
        if (!error && status == 200 && data.length && data.length <= 2 * 1024 * 1024) {
            UIImage *decoded = [UIImage imageWithData:data];
            if (decoded.CGImage) actual = CGSizeMake(CGImageGetWidth(decoded.CGImage), CGImageGetHeight(decoded.CGImage));
            if (home_thumbnail::usableDownload(actual.width, actual.height, high)) image = decoded;
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            YTKACEWideFlight *live = weakFlight;
            if (!live || wideFlights[key] != live) return;
            NSArray *listeners = live.listeners.allObjects;
            YTKACEDebugLog(@"home-wide", @"tier=%@ status=%ld error=%ld pixels=%.0fx%.0f accepted=%d subscribers=%lu",
                tier, (long)status, (long)error.code, actual.width, actual.height, image != nil, (unsigned long)listeners.count);
            if (!image && high && listeners.count) {
                FetchWideTier(key, live, NO);
                return;
            }
            [wideFlights removeObjectForKey:key];
            if (image) [wideCache setObject:image forKey:key cost:(NSUInteger)(actual.width * actual.height * 4)];
            for (YTKACEHomeThumbState *listener in listeners)
                if (listener.wideTask == live) ReceiveHomeWide(listener, key, image);
        });
    }];
    [flight.task resume];
}

static void RequestHomeWide(YTKACEHomeThumbState *state, CALayer *art) {
    NSString *key = HomeArtworkID(state, art);
    if (!key) {
        if (!state.artworkOnly && state.idChecks < 7) {
            state.idChecks += 1;
            state.attempted = NO;
            ScheduleHomeResize(state, state.idChecks - 1);
        } else HomeReason(state.cell, @"wide-id-unavailable");
        return;
    }
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        wideCache = [NSCache new];
        wideCache.totalCostLimit = 48 * 1024 * 1024;
        wideCache.countLimit = 36;
        [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidReceiveMemoryWarningNotification
            object:nil queue:NSOperationQueue.mainQueue usingBlock:^(__unused NSNotification *note) {
                // Visible rows keep their image. Never cancel a shared in-flight request.
                [wideCache removeAllObjects];
            }];
        wideFlights = [NSMutableDictionary dictionary];
        NSURLSessionConfiguration *config = NSURLSessionConfiguration.ephemeralSessionConfiguration;
        config.HTTPShouldSetCookies = NO;
        config.HTTPMaximumConnectionsPerHost = 3;
        config.timeoutIntervalForResource = 5;
        wideSession = [NSURLSession sessionWithConfiguration:config];
    });
    state.wideID = key;
    state.wideImage = [wideCache objectForKey:key];
    if (state.wideImage) {
        YTKACEDebugLog(@"home-wide", @"row=%ld cached", (long)state.path.section);
        state.prepared = YES;
        return;
    }
    YTKACEWideFlight *flight = wideFlights[key];
    if (!flight) {
        flight = [YTKACEWideFlight new];
        flight.listeners = [NSHashTable weakObjectsHashTable];
        wideFlights[key] = flight;
    }
    [flight.listeners addObject:state];
    state.wideTask = flight;
    YTKACEDebugLog(@"home-wide", @"row=%ld %@", (long)state.path.section, flight.task ? @"joined" : @"request");
    if (!flight.task) FetchWideTier(key, flight, YES);
}

static BOOL HomeLayerInCard(CALayer *layer, UICollectionViewCell *cell) {
    if (!cell) return NO;
    for (int i = 0; layer && i < 32; i++, layer = layer.superlayer)
        if (layer == cell.layer) return YES;
    return NO;
}

// The portrait bitmap can retain its intrinsic width (181pt on a 402pt
// card) even when its parent and metadata have already settled at 16:9.
// Keep the replacement inside the image branch, below all badge siblings.
static CALayer *HomeWideHost(YTKACEHomeThumbState *state, CALayer *art) {
    if (!HomeLayerInCard(art, state.cell)) return nil;
    for (CALayer *p = art; p && p != state.cell.layer; p = p.superlayer) {
        if (p.hidden || p.opacity <= .01) return nil;
        if (!home_thumbnail::fillsRow(state.width, p.bounds.size.width, p.bounds.size.height)) continue;
        CGRect rect = [p convertRect:p.bounds toLayer:state.cell.layer];
        if (fabs(CGRectGetMidX(rect) - CGRectGetMidX(state.cell.bounds)) <= 4 &&
            rect.origin.y >= -2 && rect.origin.y <= 24) return p;
    }
    return nil;
}

// Only move a compact duration pill anchored to the narrowed image.
// Keep it in its own hierarchy so native updates and touches still work.
static void AlignWideBadge(YTKACEHomeThumbState *state) {
    CALayer *text = state.timeText, *host = state.wideLayer.superlayer;
    if (!host || !text || !HomeLayerInCard(text, state.cell) || !HomeLayerInCard(host, state.cell)) return;
    CALayer *badge = text;
    for (CALayer *p = text.superlayer; p && p != host; p = p.superlayer) {
        CGSize size = p.bounds.size;
        if (size.width > 132 || size.height > 40 || size.width < 12 || size.height < 8) break;
        badge = p;
    }
    if (badge != state.movedBadge) ResetWideBadge(state);
    CGRect rect = [badge convertRect:badge.bounds toLayer:host];
    CGFloat right = CGRectGetMaxX(rect), bottom = CGRectGetMaxY(rect);
    CGFloat width = host.bounds.size.width;
    if (right < width * .28 || right > width * .77 || bottom < host.bounds.size.height - 36 ||
        bottom > host.bounds.size.height + 2 || badge.bounds.size.width > 132) return;
    for (CALayer *p = badge.superlayer; p && p != state.cell.layer; p = p.superlayer)
        if (p.masksToBounds && p.bounds.size.width < width - 2) return;
    CGPoint anchor = [badge.superlayer convertPoint:badge.position toLayer:host];
    anchor.x += width - 8 - right;
    CGPoint target = [host convertPoint:anchor toLayer:badge.superlayer];
    if (!std::isfinite(target.x) || !std::isfinite(target.y)) return;
    state.movedBadge = badge;
    state.originalBadgePosition = badge.position;
    state.appliedBadgePosition = target;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    badge.position = target;
    [CATransaction commit];
}

static char searchArtworkRows;
static BOOL HomePlaceArtwork(YTKACEHomeThumbState *state, CALayer *art, CALayer *host) {
    CALayer *replacement = state.wideLayer;
    if (!replacement || !art || !host || replacement == host || replacement == art) return NO;
    CALayer *branch = art;
    while (branch && branch != host && branch.superlayer != host) branch = branch.superlayer;
    if (!branch) return NO;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    if (replacement.superlayer != host ||
        (branch != host && [host.sublayers indexOfObjectIdenticalTo:replacement] !=
                           [host.sublayers indexOfObjectIdenticalTo:branch] + 1)) {
        [replacement removeFromSuperlayer];
        if (branch == host) [host insertSublayer:replacement atIndex:0];
        else [host insertSublayer:replacement above:branch];
    }
    replacement.frame = host.bounds;
    if (state.wideImage) {
        replacement.contents = (__bridge id)state.wideImage.CGImage;
        replacement.backgroundColor = NULL;
        state.provisional = NO;
    }
    replacement.opacity = 1;
    replacement.hidden = NO;
    if (state.search && state.wideID && state.feed) {
        NSHashTable *rows = objc_getAssociatedObject(state.feed, &searchArtworkRows);
        if (!rows) {
            rows = [NSHashTable weakObjectsHashTable];
            objc_setAssociatedObject(state.feed, &searchArtworkRows, rows, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        [rows addObject:state];
    }
    AlignWideBadge(state);
    [CATransaction commit];
    return YES;
}

// A recycled Texture row may keep a 16:9 size while losing only its
// replacement. Discover the original image even if it is left-aligned.
static CALayer *NarrowWideImage(YTKACEHomeThumbState *state) {
    UICollectionViewCell *cell = state.cell;
    if (!cell || !cell.contentView) return nil;
    NSMutableArray<CALayer *> *layers = [NSMutableArray arrayWithObject:cell.contentView.layer];
    for (NSUInteger i = 0; i < layers.count; ++i) {
        CALayer *layer = layers[i];
        if (layer == state.wideLayer || layer.hidden || layer.opacity < .01) continue;
        CGSize size = layer.bounds.size;
        if (size.width < state.width * .30 || size.height < state.width * .45) continue;
        if (size.width < state.width * .6) {
            CGRect r = [layer convertRect:layer.bounds toLayer:cell.layer];
            if (home_thumbnail::narrowArtwork(state.width, cell.bounds.size.height, r.origin.x, r.origin.y,
                    r.size.width, r.size.height) && HomeWideHost(state, layer)) {
                id node = HomeThumbNode(layer);
                if ([node isKindOfClass:NSClassFromString(@"ELMImageNode")] ||
                    [node isKindOfClass:NSClassFromString(@"ASImageNode")] ||
                    [layer.delegate isKindOfClass:UIImageView.class]) return layer;
            }
        }
        for (CALayer *child in layer.sublayers) {
            if (layers.count >= 48) break;
            if (child.bounds.size.height >= state.width * .45) [layers addObject:child];
        }
    }
    return nil;
}

// A local crop bridges the time between Texture binding a 4:5 bitmap
// and the shared wide download completing. Never use another cell's pixels.
static id SearchLocalBitmap(CALayer *art) {
    if (art.contents && CFGetTypeID((__bridge CFTypeRef)art.contents) == CGImageGetTypeID())
        return art.contents;
    UIImage *image = [art.delegate isKindOfClass:UIImageView.class] ?
        [(UIImageView *)art.delegate image] : HomeImageField(HomeThumbNode(art), @"image");
    return [image isKindOfClass:UIImage.class] ? (__bridge id)image.CGImage : nil;
}

static BOOL RepairWideArtwork(YTKACEHomeThumbState *state) {
    if ((!state.wideImage && !state.search) || !state.wideID || state.restored || !SameThumbnailFeed(state) ||
        ![state.path isEqual:[state.feed indexPathForCell:state.cell]]) return NO;
    CALayer *art = state.artwork;
    CALayer *host = HomeWideHost(state, art);
    if (!host) {
        art = NarrowWideImage(state);
        host = HomeWideHost(state, art);
    }
    if (!host || ![state.wideID isEqualToString:HomeArtworkID(state, art)]) return NO;
    id local = state.wideImage ? nil : (state.handoffBitmap ?: SearchLocalBitmap(art) ?: state.wideLayer.contents);
    state.handoffBitmap = nil;
    if (!state.wideImage && !local) return NO;
    if (!state.wideLayer) {
        CALayer *layer = [CALayer layer];
        layer.contentsGravity = kCAGravityResizeAspectFill;
        layer.masksToBounds = YES;
        state.wideLayer = layer;
    }
    if (local) {
        state.provisional = YES;
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        state.wideLayer.contents = local;
        [CATransaction commit];
    }
    if (!HomePlaceArtwork(state, art, host)) return NO;
    if (!state.wideLayer.contents || state.wideLayer.superlayer != host ||
        state.wideLayer.hidden || !CGRectEqualToRect(state.wideLayer.frame, host.bounds)) return NO;
    state.media = host;
    state.artwork = art;
    YTKACEDebugLog(@"thumb-rebind", @"surface=%@ artwork restored item=%ld width=%.1f",
        state.search ? @"search" : @"home", (long)state.path.item, host.bounds.size.width);
    return YES;
}

static BOOL RetryArtworkAttachment(YTKACEHomeThumbState *state) {
    if (state.restored || (!state.wideImage && !state.search) || !state.wideID ||
        !state.cell.window) return NO;
    if (state.attachmentPending) return YES;
    if (state.attachmentRetries >= 3) return NO;
    NSString *key = HomeLayerInCard(state.artwork, state.cell) ? HomeArtworkID(state, state.artwork) : nil;
    if (key && ![key isEqualToString:state.wideID]) return NO;
    state.attachmentPending = YES;
    unsigned delay = ++state.attachmentRetries * 16;
    __weak YTKACEHomeThumbState *weak = state;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, delay*NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        YTKACEHomeThumbState *current = weak;
        if (!current || current.restored || objc_getAssociatedObject(current.cell, &homeThumbState) != current) return;
        current.attachmentPending = NO;
        if (current.search && RepairWideArtwork(current)) { current.attachmentRetries = 0; return; }
        [current.cell setNeedsLayout];
    });
    return YES;
}

// Only retry a known narrow image (or an already measured transfer).
// The ticket expires on reuse. Never poll ordinary search cards.
static char searchBindAttempt, searchBindTicket;
static void RetrySearchBind(YTKACEHomeThumbState *state) {
    UICollectionViewCell *cell = state.cell;
    if (!state.search || !cell.window || objc_getAssociatedObject(cell, &searchBindTicket)) return;
    NSNumber *count = objc_getAssociatedObject(cell, &searchBindAttempt);
    unsigned n = count.unsignedIntValue;
    if (n >= 3) return;
    NSObject *ticket = [NSObject new];
    objc_setAssociatedObject(cell, &searchBindAttempt, @(n+1), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(cell, &searchBindTicket, ticket, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    __weak UICollectionViewCell *weak = cell;
    __weak UICollectionView *feed = state.feed;
    __weak id node = ThumbnailCellNode(cell);
    NSIndexPath *path = state.path;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (n==0 ? 24 : n==1 ? 80 : 180)*NSEC_PER_MSEC),
                   dispatch_get_main_queue(), ^{
        UICollectionViewCell *current = weak;
        if (!current || objc_getAssociatedObject(current, &searchBindTicket) != ticket) return;
        objc_setAssociatedObject(current, &searchBindTicket, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (current.window && !objc_getAssociatedObject(current, &homeThumbState) &&
            [path isEqual:[feed indexPathForCell:current]] && node && node == ThumbnailCellNode(current))
            [current setNeedsLayout];
    });
}

static void BindMeasuredWideCard(UICollectionViewCell *cell, UICollectionView *feed, CALayer *text) {
    CGFloat width = cell.bounds.size.width;
    if (fabs(width - feed.bounds.size.width) > 8 || !cell.window) return;
    NSIndexPath *path = [feed indexPathForCell:cell];
    if (!path) return;
    YTKACEHomeThumbState *state = [YTKACEHomeThumbState new];
    state.discovered = CACurrentMediaTime();
    state.width = width;
    state.cell = cell;
    state.path = path;
    state.feed = feed;
    state.timeText = text;
    state.search = IsSearchResultsFeed(feed);
    state.artworkOnly = state.attempted = YES;
    CALayer *art = NarrowWideImage(state);
    if (!HomeNearby(state)) return;
    if (!art) {
        if (state.search && objc_getAssociatedObject(ThumbnailCellNode(cell), &searchTransfer))
            RetrySearchBind(state);
        return;
    }
    state.artwork = art;
    state.media = HomeWideHost(state, art);
    if (state.search && !text && !objc_getAssociatedObject(ThumbnailCellNode(cell), &searchTransfer) &&
        (!ConfirmThumbnailShell(state.media, state.media.bounds.size) ||
         HomeThumbExcluded(HomeThumbNode(art), art, cell.layer))) return;
    RequestHomeWide(state, art);
    if (!state.wideID) { RetrySearchBind(state); return; }
    if (state.search) EndSearchTransfer(ThumbnailCellNode(cell), state);
    objc_setAssociatedObject(cell, &homeThumbState, state, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (state.search) {
        if (!RepairWideArtwork(state) && !RetryArtworkAttachment(state) && !state.wideTask)
            RestoreHomeThumb(state, NO);
    } else if (state.wideImage && !RepairWideArtwork(state)) RestoreHomeThumb(state, NO);
}

#include "FeedExtras.inc"
static void ScheduleCardSpacing(UICollectionViewCell *cell, UICollectionView *feed, NSIndexPath *path);
static void VerifyHomeResize(YTKACEHomeThumbState *state, CGFloat oldHeight, CGFloat oldRow, unsigned pass) {
    UICollectionViewCell *cell = state.cell;
    UICollectionView *feed = state.feed;
    if (!cell || state.restored || objc_getAssociatedObject(cell, &homeThumbState) != state) return;
    NSIndexPath *path = [feed indexPathForCell:cell];
    BOOL mismatch = path && ![state.path isEqual:path];
    BOOL same = path && !mismatch && [cell isDescendantOfView:feed] && SameThumbnailFeed(state);
    CALayer *art = state.artwork;
    CALayer *host = HomeWideHost(state, art);
    CGSize pixels = CGSizeZero;
    if (same && !host) {
        // Reacquire a replaced image only from this cell.
        if (!HomeMediaAttached(state)) state.media = cell.contentView.layer;
        CALayer *fresh = NarrowWideImage(state) ?: HomeImageLayer(state, &pixels);
        if (fresh && HomeWideHost(state, fresh) &&
            (state.wideID || home_thumbnail::landscapeSource(pixels.width, pixels.height))) {
            art = fresh;
            host = HomeWideHost(state, fresh);
        }
    }
    CGFloat actual = host ? host.bounds.size.height : state.media.bounds.size.height;
    CGFloat effectiveRow = cell.bounds.size.height;
    BOOL geometry = home_thumbnail::settled(state.width, oldHeight, oldRow, actual, effectiveRow);
    NSString *key = same && state.wideID && host ? HomeArtworkID(state, art) : nil;
    BOOL conflict = key && ![key isEqualToString:state.wideID];
    BOOL identity = !state.wideID || (key && !conflict);
    BOOL validArt = host && identity && (state.wideLayer || host == art);
    if (state.search && same && geometry && validArt && state.wideLayer) {
        CALayer *layer = state.wideLayer;
        if (state.verifiedTemplate && state.provisional && !layer.contents)
            layer.contents = SearchLocalBitmap(art);
        validArt = HomePlaceArtwork(state, art, host) && layer.superlayer == host &&
            !layer.hidden && layer.opacity > .01 && layer.contents &&
            CGRectEqualToRect(layer.frame, host.bounds);
        if (!validArt) YTKACEDebugLog(@"search-bind", @"waiting for visible artwork pass=%u", pass);
    }
    auto result = home_thumbnail::check(mismatch || conflict, same, geometry, validArt, pass);
    YTKACEDebugLog(@"home-verify", @"section=%ld pass=%u path=%d same=%d attached=%d artInCell=%d art=%@ host=%@ row=%.1f->%.1f geometry=%d id=%d conflict=%d result=%@",
        (long)state.path.section, pass, path != nil, same, HomeMediaAttached(state), HomeLayerInCard(art, cell),
        NSStringFromCGSize(art.bounds.size), NSStringFromCGSize(host.bounds.size), oldRow, cell.bounds.size.height,
        geometry, identity, conflict, result == home_thumbnail::Check::accept ? @"accept" :
        (result == home_thumbnail::Check::retry ? @"retry" : @"revert"));
    if (same && geometry) {
        CGFloat gap = oldRow - cell.bounds.size.height;
        if (!state.search && state.verifiedTemplate && host && host != cell.layer &&
            home_thumbnail::fillsRow(state.width, host.bounds.size.width, host.bounds.size.height))
            SettleRowGeometry(host, oldHeight-actual, YES, @"thumb-layout");
        unsigned removed = SettleResizedCell(cell, gap, @"thumb-layout",
            !state.search && layout_work::settings<ReadCardSettings>().spacing.padding);
        YTKACEDebugLog(@"thumb-layout", @"surface=%@ row=%ld pass=%u gap=%.1f rendered=%.1f removed=%u",
            state.search ? @"search" : @"home", (long)path.section, pass, gap,
            cell.layer.presentationLayer.bounds.size.height, removed);
    }
    if (result == home_thumbnail::Check::retry) {
        const int delays[] = {12, 36, 96, 180, 340};
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, delays[MIN(pass,4u)] * NSEC_PER_MSEC),
                       dispatch_get_main_queue(), ^{ VerifyHomeResize(state, oldHeight, oldRow, pass + 1); });
        return;
    }
    state.verifying = NO;
    if (state.search && same) ScheduleExtra(cell, NO);
    YTKACEDebugLog(@"home-first", @"layout row=%ld ms=%.1f pass=%u preliminary=%d",
        (long)state.path.section, (CACurrentMediaTime()-state.discovered)*1000, pass, state.provisional);
    BOOL ok = result == home_thumbnail::Check::accept;
    if (ok && state.wideLayer && !state.search) ok = HomePlaceArtwork(state, art, host);
    if (ok) {
        state.artwork = art;
        state.media = host;
        if (!state.search && (layout_work::settings<ReadCardSettings>().shorten ||
                              layout_work::settings<ReadCardSettings>().spacing.any()))
            ScheduleCardSpacing(cell, feed, path);
    }
    if (YTKACEDebugLogsEnabled() && same && art && HomeLayerInCard(art, cell) && HomeMediaAttached(state))
        HomeLogImage(state, art, HomeDecodedPixels(HomeThumbNode(art), art), ok ? @"applied" : @"rollback");
    YTKACEDebugLog(@"home-thumbnail", @"before=%.1f target=%.1f actual=%.1f row=%.1f nodes=%lu ok=%d",
        oldHeight, home_thumbnail::height(state.width), actual, cell.bounds.size.height,
        (unsigned long)state.saved.count, ok);
    if (!ok && state.search && !path && !conflict) HoldSearchSize(state);
    if (!ok) [UIView performWithoutAnimation:^{
        RestoreHomeThumb(state, !mismatch && !conflict && SearchMayChangeHeight(state));
    }];
}

static void ApplyHomeResize(YTKACEHomeThumbState *state, BOOL mayResize) {
    CALayer *inner = state.media, *last = state.outer;
    CGFloat width = state.width;
    CALayer *end = inner;
    while (end && end != last) end = end.superlayer;
    NSIndexPath *now = [state.feed indexPathForCell:state.cell];
    if (!now || (state.path && ![state.path isEqual:now]) || !SameThumbnailFeed(state) ||
        !end || !last || inner.bounds.size.height <= width ||
        !HomeNearby(state)) {
        HomeReason(state.cell, @"detached-or-rebound");
        return;
    }
    state.path = now;
    if (state.search && !state.verifiedTemplate &&
        CACurrentMediaTime()-state.discovered <= .12)
        state.verifiedTemplate = ConfirmThumbnailShell(last, inner.bounds.size);
    state.attempted = YES;
    if (!SearchMayChangeHeight(state)) {
        // Freeze this binding at the current size. A late or cached
        // completion must not repeatedly attempt to resize it on scroll.
        state.prepared = NO;
        state.wideImage = nil;
        LeaveWideFlight(state);
        HomeReason(state.cell, @"search-keep-native");
        return;
    }
    CGSize pixels = CGSizeZero;
    CALayer *art = HomeImageLayer(state, &pixels);
    HomeLogImage(state, art, pixels, state.wideImage ? @"wide-ready" : @"before");
    BOOL early = home_thumbnail::reserve(CACurrentMediaTime() - state.discovered,
        state.cell.frame.origin.y - state.feed.bounds.origin.y, state.feed.bounds.size.height,
        state.feed.hasUncommittedUpdates, state.wideImage != nil);
    // The card has already passed the Home, duration and template filters.
    // Start independent image I/O even if the first bitmap is still decoding.
    BOOL pendingImage = art && !pixels.width && [HomeThumbNode(art) isKindOfClass:NSClassFromString(@"ELMImageNode")];
    if (!art || (!pixels.width && !pendingImage)) {
        if (state.imageChecks < 6) {
            state.imageChecks += 1;
            state.attempted = NO;
            ScheduleHomeResize(state, (unsigned)state.imageChecks - 1);
        } else HomeReason(state.cell, @"no-decoded-artwork");
        return;
    }
    if (!home_thumbnail::landscapeSource(pixels.width, pixels.height)) {
        // A low-resolution placeholder can arrive before the portrait art.
        // The duration, template, card geometry and ID gates still apply.
        if (!pendingImage && pixels.width >= pixels.height && pixels.width >= 320) return;
        if (!state.wideImage && !state.wideTask) RequestHomeWide(state, art);
        if (!state.wideID && state.idChecks == 1)
            YTKACEDebugLog(@"home-first", @"waiting for ID section=%ld item=%ld search=%d", (long)now.section, (long)now.item, state.search);
        // A decoded local image can fill the reserved frame immediately.
        // If neither source is ready by the first commit, keep native size.
        if (!state.wideImage && (!early || !state.wideTask || (state.search && !art.contents && !state.verifiedTemplate))) return;
        if (state.wideImage && !state.feed.hasUncommittedUpdates) early = YES;
        if (![state.wideID isEqualToString:HomeArtworkID(state, art)]) {
            HomeReason(state.cell, @"wide-rebound");
            return;
        }
    } else {
        LeaveWideFlight(state);
        state.wideImage = nil;
        state.wideID = nil;
    }
    if (!early && (!mayResize || HomeMoving(state.feed))) {
        state.prepared = YES;
        state.attempted = NO;
        ScheduleHomeResize(state, 1);
        return;
    }
    if (!HomeReserveResize(state)) {
        // A second Texture cell can arrive before the first is recycled.
        // Retry only within this binding, even if no new badge is emitted.
        unsigned retry = home_thumbnail::rebindAttempt(state.rebindChecks, state.wideImage != nil);
        if (retry) {
            state.attempted = NO;
            ++state.rebindChecks;
            YTKACEDebugLog(@"thumb-rebind", @"surface=%@ row=%ld retry=%u",
                state.search ? @"search" : @"home", (long)now.section, state.rebindChecks);
            ScheduleHomeResize(state, retry);
            return;
        }
        HomeReason(state.cell, @"native-rebind");
        return;
    }
    UICollectionViewCell *cell = state.cell;
    if (state.search) {
        state.searchRoot = ThumbnailCellNode(cell);
        EndSearchTransfer(state.searchRoot, nil);
    }
    state.saved = [NSMapTable weakToStrongObjectsMapTable];
    CGSize original = inner.bounds.size;
    CGFloat rowBefore = state.cell.bounds.size.height;
    state.originalRow = rowBefore;
    id first = nil;
    for (CALayer *layer = inner; layer; layer = layer.superlayer) {
        if (fabs(layer.bounds.size.height - original.height) > 2) break;
        id node = HomeThumbNode(layer);
        if (node && ![state.saved objectForKey:node]) {
            BOOL styled = SetMeasuredHeight(node, state.saved, home_thumbnail::height(state.width));
            if (originalHomeMeasure && [node isKindOfClass:NSClassFromString(@"ASDisplayNode")]) {
                objc_setAssociatedObject(node, &homeThumbSize, [NSValue valueWithCGSize:original], OBJC_ASSOCIATION_RETAIN);
                if (!styled) [state.saved setObject:@[] forKey:node];
            }
            if (!first && [state.saved objectForKey:node]) first = node;
        }
        if (layer == last) break;
    }
    state.firstNode = first;
    if (!first) {
        HomeReason(state.cell, @"no-size-node");
        RestoreHomeThumb(state, YES);
        return;
    }
    if (state.wideImage || state.wideTask) {
        state.provisional = !state.wideImage;
        // Keep badges, the inline player and hit-testing above the artwork.
        // Never mutate Texture's original bitmap or the video player.
        CALayer *replacement = [CALayer layer];
        replacement.contents = state.wideImage ? (__bridge id)state.wideImage.CGImage : (state.search ? SearchLocalBitmap(art) : art.contents);
        replacement.contentsGravity = kCAGravityResizeAspectFill;
        replacement.masksToBounds = YES;
        // Leave a pending layer transparent so a native preview or a
        // restored thumbnail can show through until the bitmap arrives.
        // Leave the original visible until the measured bounds actually change.
        replacement.hidden = YES;
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        [art insertSublayer:replacement atIndex:0];
        [CATransaction commit];
        state.wideLayer = replacement;
    }
    state.artwork = art;
    state.verifying = YES;
    YTKACEDebugLog(@"home-first", @"reserve row=%ld ms=%.1f early=%d pending=%d moving=%d",
        (long)state.path.section, (CACurrentMediaTime()-state.discovered)*1000,
        early, state.provisional, HomeMoving(state.feed));
    dispatch_async(dispatch_get_main_queue(), ^{
        if (state.restored || objc_getAssociatedObject(state.cell, &homeThumbState) != state) return;
        NSIndexPath *currentPath = [state.feed indexPathForCell:state.cell];
        if (![state.path isEqual:currentPath] || !SameThumbnailFeed(state)) {
            if (!currentPath && state.search) HoldSearchSize(state);
            RestoreHomeThumb(state, NO);
            return;
        }
        if (!SearchMayChangeHeight(state)) {
            // The first commit may have occurred while waiting for the
            // collection callback. Do not invalidate its visible neighbors.
            if (state.cell.bounds.size.height >= state.originalRow - 1) {
                RestoreHomeThumb(state, NO);
                HomeReason(state.cell, @"search-published");
                return;
            }
            VerifyHomeResize(state, original.height, rowBefore, 0);
            return;
        }
        [UIView performWithoutAnimation:^{
            HomeThumbRemeasure(first, state.feed);
            // Forcing search layout here synchronously recycles neighboring
            // cells, repeatedly undoing each other's pending measurements.
            if (!state.search && !state.feed.hasUncommittedUpdates) [state.feed layoutIfNeeded];
        }];
        if (state.search) {
            dispatch_async(dispatch_get_main_queue(), ^{
                VerifyHomeResize(state, original.height, rowBefore, 0);
            });
        } else VerifyHomeResize(state, original.height, rowBefore, 0);
    });
}

// Retry only a background miss inside this card. Prefer the same native
// inline player that accepted successful taps in the trace. Never synthesize
// selection, call the delegate, or route a title tap to a different point.
static UIView *HomeNativeTarget(UIView *view, CGPoint point, UIEvent *event, int depth, int *budget) {
    if (--*budget < 0 || depth > 14 || view.hidden || view.alpha <= .01 ||
        !view.userInteractionEnabled || !CGRectContainsPoint(view.bounds, point) ||
        [view isKindOfClass:UIScrollView.class]) return nil;
    if ([view isKindOfClass:UIControl.class]) return [view hitTest:point withEvent:event];
    if ([view isKindOfClass:NSClassFromString(@"YTElementsInlineMutedPlaybackView")]) {
        return [view hitTest:point withEvent:event] ?: view;
    }
    for (UIView *child in view.subviews.reverseObjectEnumerator) {
        if (*budget <= 0) break;
        UIView *target = HomeNativeTarget(child, [child convertPoint:point fromView:view], event, depth+1, budget);
        if (target) return target;
    }
    for (UIGestureRecognizer *g in view.gestureRecognizers)
        if (g.enabled && [g isKindOfClass:UITapGestureRecognizer.class]) return view;
    return nil;
}

// Playback can detach the entire image branch without sending another
// duration or layout callback. Keep only the tapped video's identity and
// artwork. No player, controller or cell is kept alive by this ticket.
static __weak UICollectionView *returnFeed;
static __weak UICollectionViewCell *returnCell;
static NSIndexPath *returnPath;
static NSString *returnID;
static UIImage *returnArt;
static NSUInteger returnGeneration;
static BOOL returnArmed, homeMiniAttached;
static void ClearReturnTicket(void) {
    ++returnGeneration;
    returnFeed = nil;
    returnCell = nil;
    returnPath = nil;
    returnID = nil;
    returnArt = nil;
    returnArmed = NO;
}
static void RecoverTappedHomeCard(unsigned pass) {
    UICollectionView *feed = returnFeed;
    BOOL search = NO;
    if (!returnID || !returnPath || !HomeThumbFeed(feed, &search) || search) return;
    UICollectionViewCell *cell = returnCell;
    if (!cell || ![returnPath isEqual:[feed indexPathForCell:cell]])
        cell = [feed cellForItemAtIndexPath:returnPath];
    NSIndexPath *path = cell ? [feed indexPathForCell:cell] : nil;
    if (!path || !cell.window) return;
    YTKACEHomeThumbState *state = objc_getAssociatedObject(cell, &homeThumbState);
    if (state && (state.search || state.verifying || ![state.path isEqual:path] ||
                  (state.wideID && ![returnID isEqualToString:state.wideID]))) return;
    if (!state || state.restored) {
        state = [YTKACEHomeThumbState new];
        state.cell = cell;
        state.feed = feed;
        state.path = path;
        state.width = cell.bounds.size.width;
        state.artworkOnly = state.attempted = YES;
    }
    CALayer *art = HomeLayerInCard(state.artwork,cell) ? state.artwork : NarrowWideImage(state);
    NSString *identity = HomeArtworkID(state,art);
    if (!home_thumbnail::canRestore([returnPath isEqual:path], CGRectIntersectsRect(cell.frame,feed.bounds),
                                    returnID.UTF8String ?: "", identity.UTF8String ?: "")) {
        YTKACEDebugLog(@"home-return", @"pass=%u identity=%@",pass,identity ? @"changed" : @"pending");
        return;
    }
    UIImage *image = state.wideImage ?: returnArt ?: [wideCache objectForKey:identity];
    if (!image.CGImage) { [cell setNeedsLayout]; return; }
    state.wideID = identity;
    state.wideImage = image;
    state.artwork = art;
    BOOL placed = RepairWideArtwork(state);
    if (!placed) {
        // The inline player sometimes removes the image node altogether.
        // Use the same video's wide media wrapper below its badge siblings.
        CALayer *wrapper = state.media;
        if (!HomeLayerInCard(wrapper, cell) || !HomeWideHost(state,wrapper)) {
            wrapper = nil;
            NSMutableArray<CALayer *> *layers = [NSMutableArray arrayWithObject:cell.contentView.layer];
            for (NSUInteger i=0; i<layers.count && !wrapper; ++i) {
                CALayer *p = layers[i];
                if (p.hidden || p.opacity <= .01 || p.bounds.size.width < state.width - 3) continue;
                if (HomeWideHost(state,p) == p) { wrapper = p; break; }
                for (CALayer *child in p.sublayers) {
                    if (layers.count >= 48) break;
                    if (child != state.wideLayer) [layers addObject:child];
                }
            }
        }
        if (wrapper && wrapper != state.wideLayer) {
            state.artwork = wrapper;
            placed = RepairWideArtwork(state);
        }
    }
    if (placed) {
        // A dismissed inline preview may leave an empty, opaque player
        // above an otherwise valid image. Cover only the inactive backing,
        // keeping the native preview, badges and hit targets intact.
        CALayer *slot = state.wideLayer.superlayer;
        CALayer *blank = nil;
        for (CALayer *sibling in slot.sublayers) {
            if (sibling == state.wideLayer) continue;
            if (![sibling.delegate isKindOfClass:NSClassFromString(@"YTElementsInlineMutedPlaybackView")] ||
                sibling.hidden || sibling.opacity < .01 || sibling.contents ||
                !CGRectEqualToRect(sibling.frame, slot.bounds)) continue;
            BOOL empty = YES;
            for (CALayer *child in sibling.sublayers) {
                if (!child.hidden && child.opacity > .01 && child.bounds.size.width >= state.width*.8 &&
                    child.bounds.size.height >= state.width*.4) { empty = NO; break; }
            }
            if (empty && sibling.backgroundColor && CGColorGetAlpha(sibling.backgroundColor) > .99)
                blank = sibling;
        }
        if (blank && [slot.sublayers indexOfObjectIdenticalTo:blank] >
                     [slot.sublayers indexOfObjectIdenticalTo:state.wideLayer]) {
            [CATransaction begin];
            [CATransaction setDisableActions:YES];
            [slot insertSublayer:state.wideLayer above:blank];
            [CATransaction commit];
        }
        objc_setAssociatedObject(cell, &homeThumbState, state, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [state.media setNeedsLayout];
    } else [cell setNeedsLayout];
    YTKACEDebugLog(@"home-return", @"pass=%u placed=%d bitmap=%d hidden=%d alpha=%.2f",
        pass, placed, state.wideLayer.contents != nil, state.wideLayer.hidden, state.wideLayer.opacity);
}

extern "C" void YTKACEHomePlayerChanged(BOOL attached) {
    if (!NSThread.isMainThread) return;
    homeMiniAttached = attached;
    if (!returnID) return;
    if (attached) {
        ++returnGeneration;
        returnArmed = YES;
        return;
    }
    if (!returnArmed) return;
    returnArmed = NO;
    NSUInteger ticket = ++returnGeneration;
    // Covers the immediate close and the end of the native dismissal.
    for (NSNumber *delay in @[@0, @100, @450]) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, delay.intValue*NSEC_PER_MSEC),
                       dispatch_get_main_queue(), ^{
            if (ticket != returnGeneration) return;
            RecoverTappedHomeCard(delay.unsignedIntValue);
            if (delay.intValue == 450 && ticket == returnGeneration) ClearReturnTicket();
        });
    }
}

static UIView *HomeFeedHit(UICollectionView *feed, SEL cmd, CGPoint point, UIEvent *event) {
    UIView *hit = ((UIView *(*)(id, SEL, CGPoint, UIEvent *))originalHomeHit)(feed, cmd, point, event);
    if (!event || event.type != UIEventTypeTouches || !feed.window || feed.hidden ||
        !feed.userInteractionEnabled || feed.alpha <= .01 || !CGRectContainsPoint(feed.bounds, point) ||
        feed.bounds.size.height < 300 || !YTKACEMasterEnabled()) return hit;
    NSIndexPath *path = [feed indexPathForItemAtPoint:point];
    UICollectionViewCell *cell = path ? [feed cellForItemAtIndexPath:path] : nil;
    if (!cell || cell.hidden || cell.alpha <= .01 || cell.bounds.size.width < 240) return hit;
    YTKACEHomeThumbState *state = objc_getAssociatedObject(cell, &homeThumbState);
    BOOL portrait = state && !state.restored && state.feed == feed && HomeMediaAttached(state) &&
        (!state.path || [path isEqual:state.path]);
    if (portrait && !state.search && state.wideID && !feed.dragging && !feed.decelerating &&
        (!returnArmed || returnCell != cell)) {
        ClearReturnTicket();
        returnArmed = homeMiniAttached;
        returnFeed = feed;
        returnCell = cell;
        returnPath = path;
        returnID = state.wideID;
        returnArt = state.wideImage;
        NSUInteger ticket = returnGeneration;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 4LL*NSEC_PER_SEC), dispatch_get_main_queue(), ^{
            if (!returnArmed && ticket == returnGeneration) ClearReturnTicket();
        });
    }
    if ((!portrait && !YTKACEDebugLogsEnabled()) || !HomeThumbFeed(feed)) return hit;
    CGPoint local = [cell convertPoint:point fromView:feed];
    UIView *result = hit;
    BOOL missed = !hit || hit == feed || hit == cell || hit == cell.contentView;
    if (home_thumbnail::retryTap(portrait, missed, CGRectContainsPoint(cell.bounds, local),
        feed.dragging || feed.decelerating || feed.editing || feed.hasUncommittedUpdates,
        cell.userInteractionEnabled && cell.contentView.userInteractionEnabled)) {
        UIView *content = cell.contentView;
        CGPoint inner = [content convertPoint:local fromView:cell];
        UIView *native = [content hitTest:inner withEvent:event];
        if (native && native != content && [native isDescendantOfView:cell]) result = native;
        if (!native || native == content) {
            int budget = 64;
            UIView *target = HomeNativeTarget(content, inner, event, 0, &budget);
            if (target) result = target;
            else if (native && feed.allowsSelection) result = native;
        }
    }
    if (portrait) YTKACEDebugLog(@"home-tap", @"section=%ld item=%ld y=%.0f height=%.0f hit=%@ routed=%@ resizing=%d",
        (long)path.section, (long)path.item, local.y, cell.bounds.size.height,
        NSStringFromClass(hit.class), NSStringFromClass(result.class), state.pending);
    return result;
}

static CALayer *ThumbnailBadge(CALayer *text, id node, BOOL live) {
    CALayer *badge = nil;
    NSString *uri = YTKACEElementsTemplateURI(node).lowercaseString;
    BOOL status = [uri containsString:@"time_status"] || [uri containsString:@"thumbnail_badge"] ||
                  [uri containsString:@"thumbnail_overlay"];
    CALayer *part = text;
    for (int depth = 0; part && depth < 12; ++depth, part = part.superlayer) {
        CGFloat w = part.bounds.size.width, h = part.bounds.size.height;
        UIView *view = [part.delegate isKindOfClass:UIView.class] ? (UIView *)part.delegate : nil;
        NSString *key = view.accessibilityIdentifier.lowercaseString;
        if ([key containsString:@"player_overlay"] || [key containsString:@"reel_"]) return nil;
        if ([key containsString:@"avatar"] || [key containsString:@"channel_icon"]) return nil;
        if (w >= 16 && w <= (live ? 136 : 184) && h >= 9 && h <= 42 &&
            (part != text || part.backgroundColor || part.cornerRadius > 0) &&
            (!badge || (live && LiveSurface(part)) ||
             (!(live && LiveSurface(badge)) && (!badge.cornerRadius || part.cornerRadius ||
             (live && w > badge.bounds.size.width + 8))))) badge = part;
        if (!badge) continue;
        if ([key containsString:@"time_status"]) return badge;
        if (w < 72 || h < 40 || part == badge) continue;
        CGRect r = [badge convertRect:badge.bounds toLayer:part];
        CGFloat dx = CGRectGetMaxX(part.bounds) - CGRectGetMaxX(r);
        CGFloat dy = CGRectGetMaxY(part.bounds) - CGRectGetMaxY(r);
        BOOL wide = w >= h * 1.15 && w <= h * 2.7;
        BOOL media = [key containsString:@"thumbnail"] || status ||
                      [NSStringFromClass(view.class).lowercaseString containsString:@"thumbnail"];
        if (dx >= -2 && dx <= 26 && dy >= -2 && dy <= 26 && (wide || media)) return badge;
        // Some feed cards attach the overlay directly to the whole cell.
        CGFloat videoBottom = CGRectGetMinY(part.bounds) + w * 9.0 / 16.0;
        CGFloat inset = videoBottom - CGRectGetMaxY(r);
        if (w >= 150 && dx >= -2 && dx <= 28 && inset >= -4 && inset <= 24 &&
            h >= w * .55 && h <= w * 1.7) return badge;
        if ([view isKindOfClass:UICollectionViewCell.class]) break;
    }
    return nil;
}

// Walk only the badge. Never hide the path to the text or a small live glyph.
static void RemoveBadgeEffects(CALayer *layer, CALayer *text, CALayer *badge,
                               NSHashTable *effects, int depth) {
    if (!depth || layer == text) return;
    CALayer *plate = objc_getAssociatedObject(badge, &livePlateKey);
    for (CALayer *child in layer.sublayers) {
        if (child == plate) continue;
        BOOL path = NO;
        for (CALayer *p = text; p && p != layer; p = p.superlayer)
            if (p == child) { path = YES; break; }
        BOOL covers = child.bounds.size.width >= badge.bounds.size.width * .78 &&
                      child.bounds.size.height >= badge.bounds.size.height * .72;
        BOOL backdrop = [child.delegate isKindOfClass:UIVisualEffectView.class] ||
            [child isKindOfClass:CAGradientLayer.class] ||
            [NSStringFromClass(child.class) containsString:@"Backdrop"] ||
            (!child.sublayers.count && (child.backgroundColor || child.contents ||
                                       [child isKindOfClass:CAShapeLayer.class]));
        if (!path && covers && backdrop && !child.hidden) {
            [effects addObject:child];
            child.hidden = YES;
        } else if (!child.hidden) {
            RemoveBadgeEffects(child, text, badge, effects, depth - 1);
        }
    }
}

static void QueueBadge(id node);

static void ApplyThumbnailFill(id node, CALayer *foreground, CALayer *badge, BOOL live) {
    NSHashTable<CALayer *> *targets = objc_getAssociatedObject(node, &durationTarget);
    CALayer *old = targets.anyObject;
    if (!old && !badge) return;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    if (old && old != badge) {
        RestoreDuration(old);
        [targets removeAllObjects];
    }
    if (badge) {
        static UIColor *const liveFill = [UIColor colorWithRed:230.0/255.0 green:0 blue:35.0/255.0 alpha:1];
        static UIColor *const timeFill = [UIColor colorWithWhite:0 alpha:0.50];
        UIColor *fill = live ? liveFill : timeFill;
        if (!live && badge.opaque) {
            objc_setAssociatedObject(badge, &badgeOpaque, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            badge.opaque = NO;
        }
        if (!targets) {
            targets = [NSHashTable weakObjectsHashTable];
            objc_setAssociatedObject(node, &durationTarget, targets, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        if (badge != old) [targets addObject:badge];
        NSHashTable *effects = objc_getAssociatedObject(badge, &durationEffects);
        if (!effects) {
            effects = [NSHashTable weakObjectsHashTable];
            objc_setAssociatedObject(badge, &durationEffects, effects, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        if (!live) RemoveLivePlate(badge);
        RemoveBadgeEffects(badge, foreground, badge, effects, 4);
        if (live) UpdateLivePlate(badge, foreground, fill);
        UIColor *previous = objc_getAssociatedObject(badge, &durationApplied);
        CGColorRef bg = badge.backgroundColor;
        if (!previous || !bg || !CGColorEqualToColor(bg, previous.CGColor)) {
            id original = bg ? (id)[UIColor colorWithCGColor:bg] : (id)NSNull.null;
            objc_setAssociatedObject(badge, &durationOriginal, original, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        if (!bg || !CGColorEqualToColor(bg, fill.CGColor)) badge.backgroundColor = fill.CGColor;
        if (previous != fill) objc_setAssociatedObject(badge, &durationApplied, fill, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    [CATransaction commit];
}

static BOOL ThumbnailCaption(NSString *label) {
    if (!label.length || label.length > 32) return NO;
    // Most labels on a feed are unrelated to badges. Avoid running two
    // regular expressions on each title or piece of metadata.
    unichar first = [label characterAtIndex:0];
    BOOL digits = (first >= '0' && first <= '9') || (first >= 0xff10 && first <= 0xff19);
    if (!digits && first != 'M' && first != 'm' && first != 0x30df &&
        first != 0x266b && first != 0x266a && first != 0xd83c) return NO;
    if (digits && [label containsString:@":"]) return DurationString(label);
    static NSRegularExpression *caption;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        caption = [NSRegularExpression regularExpressionWithPattern:
            @"^(?:[0-9０-９][0-9０-９,，.]* *[+]? *(?:本 *の *動画|videos?|episodes?|曲|本|話|エピソード)|ミックス(?:リスト)?|mix(?: playlist)?|[♫♪🎵] *([0-9]{1,3}:)?[0-5]?[0-9]:[0-5][0-9])$"
            options:NSRegularExpressionCaseInsensitive error:NULL];
    });
    return [caption firstMatchInString:label options:0 range:NSMakeRange(0, label.length)] != nil;
}

static void ApplyDuration(id node, CALayer *text, NSString *string) {
    NSString *label = BadgeLabel(string);
    BOOL live = BadgeLive(label);
    BOOL match = text && (live || ThumbnailCaption(label)) && YTKACEMasterEnabled();
    if (match) {
        // A recycled text layer can retain its immediate parent while
        // moving to another cell. Keep the ancestor bindings current.
        LinkBadge(node, text);
        if (!objc_getAssociatedObject(node, &badgeLinked)) {
            objc_setAssociatedObject(node, &badgeLinked, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            QueueBadge(node);
        }
    } else {
        if (objc_getAssociatedObject(node, &badgeLinked))
            objc_setAssociatedObject(node, &badgeLinked, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (!objc_getAssociatedObject(node, &durationTarget)) return;
    }
    if (match && !live && [label containsString:@":"]) FitHomeThumb(node, text, label);
    CALayer *badge = match ? ThumbnailBadge(text, node, live) : nil;
    static unsigned int samples[4];
    unsigned int index = (live ? 2 : 0) + (badge ? 1 : 0);
    if (match && YTKACEDebugLogsEnabled() && samples[index] < 16 &&
        (!badge || badge != [objc_getAssociatedObject(node, &durationTarget) anyObject])) {
        ++samples[index];
        NSMutableString *trail = [NSMutableString string];
        CALayer *p = text;
        for (int i = 0; p && i < 9; i++, p = p.superlayer)
            [trail appendFormat:@" %@:%@%@",
                NSStringFromClass([p.delegate class]) ?: NSStringFromClass(p.class),
                NSStringFromCGRect(p.frame), p == badge ? @"*" : @""];
        YTKACEDebugLog(@"thumb-badge", @"live=%d found=%d layers=%@", live, badge != nil, trail);
    }
    ApplyThumbnailFill(node, text, badge, live);
}

// Shorts and library shelves use a single centered glyph instead of a time label.
// Check the padded container, not the glyph or the entire thumbnail.
static CALayer *ThumbnailIconBadge(id node, CALayer *icon) {
    CGSize size = icon.bounds.size;
    if (size.width < 9 || size.width > 24 || size.height < 9 || size.height > 24 ||
        fabs(size.width - size.height) > 5 || !YTKACEMasterEnabled()) return nil;
    CALayer *badge = nil;

    CALayer *part = icon.superlayer;
    for (int i = 0; part && i < 12; ++i, part = part.superlayer) {
        if ([part.delegate isKindOfClass:UIScrollView.class]) break;
        CGFloat w = part.bounds.size.width, h = part.bounds.size.height;
        if (!badge && w >= 72 && h >= 40) return nil;
        UIView *owner = [part.delegate isKindOfClass:UIView.class] ? (UIView *)part.delegate : nil;
        NSString *key = owner.accessibilityIdentifier.lowercaseString;
        if ([key containsString:@"player_overlay"] || [key containsString:@"avatar"] ||
            [key containsString:@"channel_icon"] || [key containsString:@"reel_player"]) return nil;
        if (w >= 20 && w <= 44 && h >= 14 && h <= 30 && w >= h * 1.12 && w <= h * 1.85) {
            if (LiveSurface(part) || objc_getAssociatedObject(part, &livePlateKey)) return nil;
            CGRect glyph = [icon convertRect:icon.bounds toLayer:part];
            if (CGRectGetWidth(glyph) + 4 <= w && CGRectGetHeight(glyph) <= h + 1 &&
                fabs(CGRectGetMidX(glyph) - CGRectGetMidX(part.bounds)) <= 2 &&
                fabs(CGRectGetMidY(glyph) - CGRectGetMidY(part.bounds)) <= 2 &&
                (!badge || part.cornerRadius > 0 ||
                 (part.backgroundColor && CGColorGetAlpha(part.backgroundColor) > 0))) badge = part;
        }
        // Bind before the first thumbnail frame is known. The existing
        // image callbacks then retry only icons inside that thumbnail.
        if (badge == part && !objc_getAssociatedObject(node, &badgeLinked)) {
            LinkBadge(node, icon);
            objc_setAssociatedObject(node, &badgeLinked, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            QueueBadge(node);
        }
        if (badge && w >= 72 && h >= 40) {
            CGRect r = [badge convertRect:badge.bounds toLayer:part];
            CGFloat dx = CGRectGetMaxX(part.bounds) - CGRectGetMaxX(r);
            CGFloat dy = CGRectGetMaxY(part.bounds) - CGRectGetMaxY(r);
            // A history card may include the title below its 16:9 image.
            CGFloat inset = CGRectGetMinY(part.bounds) + w * 9.0 / 16.0 - CGRectGetMaxY(r);
            BOOL thumbnail = w >= h * 1.35 && w <= h * 2.2 && dy >= -1 && dy <= 18;
            BOOL card = h >= w * 0.55 && h <= w * 1.6 && inset >= -1 && inset <= 18;
            if (dx >= -1 && dx <= 18 && (thumbnail || card))
                return badge;
        }
        if ([part.delegate isKindOfClass:UICollectionViewCell.class]) break;
    }
    return nil;
}

static IMP originalIconExit;
static void ExitThumbnailIcon(id node, SEL cmd) {
    if (NSThread.isMainThread && objc_getAssociatedObject(node, &badgeLinked)) {
        objc_setAssociatedObject(node, &badgeLinked, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        ApplyThumbnailFill(node, nil, nil, NO);
    }
    ((void (*)(id, SEL))originalIconExit)(node, cmd);
}

static void RefreshThumbnailIcon(id node, CALayer *icon) {
    CALayer *badge = icon.superlayer ? ThumbnailIconBadge(node, icon) : nil;
    if (badge || objc_getAssociatedObject(node, &durationTarget))
        ApplyThumbnailFill(node, icon, badge, NO);
}

static void RefreshBadgeNode(id node, CALayer *ancestor) {
    if (!node || !NSThread.isMainThread) return;
    SEL loaded = NSSelectorFromString(@"isNodeLoaded");
    if ([node respondsToSelector:loaded] && !((BOOL (*)(id, SEL))objc_msgSend)(node, loaded)) return;
    CALayer *layer = YTKACEElementsValue(node, @"layer");
    if (!layer.superlayer) return;
    if (ancestor) {
        CALayer *p = layer;
        while (p && p != ancestor) p = p.superlayer;
        if (!p) return;
    }
    if ([node isKindOfClass:NSClassFromString(@"ELMImageNode")] || [node isKindOfClass:UIImageView.class]) {
        RefreshThumbnailIcon(node, layer);
        return;
    }
    id value = YTKACEElementsValue(node, @"attributedText");
    NSString *raw = [value isKindOfClass:NSAttributedString.class] ? [value string] : nil;
    if (!raw && [node isKindOfClass:UILabel.class]) raw = ((UILabel *)node).text;
    if (raw.length <= 32 || objc_getAssociatedObject(node, &durationTarget))
        ApplyDuration(node, layer, raw);
}

// Remove only measured whitespace. Reuse invalidates the association, even
// if the ASCellNode is recycled separately from its collection view cell.
// Batch neighboring rows into one layout invalidation. Do not force a
// synchronous collection reload while Texture is committing its own update.
static char homeListDirty;
static void RefreshHomeExtent(UICollectionView *feed) {
    if (!feed || objc_getAssociatedObject(feed, &homeListDirty)) return;
    objc_setAssociatedObject(feed, &homeListDirty, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    dispatch_async(dispatch_get_main_queue(), ^{
        objc_setAssociatedObject(feed, &homeListDirty, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (!feed.window || YTKACEIsHomeThumbnailFeed(feed))
            [UIView performWithoutAnimation:^{ [feed.collectionViewLayout invalidateLayout]; }];
    });
}
static void ForgetHomeExtent(YTKACEHomeSpacing *owner) {
    id node = owner.node;
    NSMapTable *bindings = objc_getAssociatedObject(owner.feed, &homeExtentMap);
    if (owner.path && [bindings objectForKey:owner.path] == node) [bindings removeObjectForKey:owner.path];
    if (node && objc_getAssociatedObject(node, &homePaddingOwner) == owner)
        objc_setAssociatedObject(node, &homePaddingOwner, nil, OBJC_ASSOCIATION_RETAIN);
}

static void ReleaseHomePadding(UICollectionViewCell *cell, BOOL recycling = NO) {
    YTKACEHomeSpacing *owner = objc_getAssociatedObject(cell, &homePaddingOwner);
    if (!owner) return;
    objc_setAssociatedObject(cell, &homePaddingOwner, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (owner.cell != cell) return;
    owner.cell = nil;
    owner.renderer = nil;
    if (owner.raisedClip) cell.clipsToBounds = NO;
    if (owner.expanded && fabs(cell.contentView.frame.size.height - owner.natural.height) < 1 &&
        fabs(cell.contentView.frame.size.width - owner.natural.width) < 1)
        cell.contentView.frame = cell.bounds;
    owner.raisedClip = owner.expanded = NO;
    // The collection still owns the same node when it scrolls offscreen.
    // Keep only the measurement, never a view or a path-only size override.
    if (!recycling || !owner.feed || !layout_work::settings<ReadCardSettings>().spacing.enabled(owner.spacer))
        ForgetHomeExtent(owner);
}

static UIView *HomeRenderer(UICollectionViewCell *cell, id node) {
    for (UIView *view in cell.contentView.subviews)
        if (HomeThumbNode(view.layer) == node) return view;
    SEL loaded = NSSelectorFromString(@"isNodeLoaded");
    if ([node respondsToSelector:loaded] && ((BOOL (*)(id, SEL))objc_msgSend)(node, loaded)) {
        id view = HomeImageField(node, @"view");
        if ([view isKindOfClass:UIView.class] && [(UIView *)view superview] == cell.contentView) return view;
    }
    return nil;
}

// Texture derives the image size from contentView.bounds. Supply its original
// budget BEFORE layout, including on the first pass back through the top edge.
// Only the cell masks the verified empty tail. Keep its hit region unchanged.
void YTKACEPrepareHomeCell(UICollectionViewCell *cell) {
    if (!cell.window || !layout_work::settings<ReadCardSettings>().spacing.padding ||
        !homeSpacingFeeds.count || objc_getAssociatedObject(cell, &homePaddingBlocked)) return;
    YTKACEHomeSpacing *owner = objc_getAssociatedObject(cell, &homePaddingOwner);
    if (owner.preserving) return;
    if (!owner) {
        UIView *parent = cell.superview;
        while (parent && ![parent isKindOfClass:UICollectionView.class]) parent = parent.superview;
        UICollectionView *feed = (UICollectionView *)parent;
        NSMapTable *bindings = objc_getAssociatedObject(feed, &homeExtentMap);
        if (!bindings.count) return;
        NSIndexPath *path = [feed indexPathForCell:cell];
        if (!path) return;
        id node = [bindings objectForKey:path];
        if (!node || node != ThumbnailCellNode(cell)) return;
        owner = objc_getAssociatedObject(node, &homePaddingOwner);
        if (!owner || owner.spacer || owner.cell || owner.feed != feed || ![owner.path isEqual:path] ||
            !YTKACEIsHomeThumbnailFeed(feed)) return;
        UIView *host = HomeRenderer(cell, node);
        if (!host) return;
        owner.renderer = host;
        owner.cell = cell;
        objc_setAssociatedObject(cell, &homePaddingOwner, owner, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    CGSize natural = owner.natural, size = cell.bounds.size;
    if (!home_thumbnail::compactExtent(natural.width, natural.height, size.width, size.height, owner.cut) ||
        !owner.node || owner.node != ThumbnailCellNode(cell) || owner.renderer.superview != cell.contentView ||
        !CGAffineTransformIsIdentity(cell.contentView.transform)) return;
    CGRect frame = cell.contentView.frame;
    if (!home_thumbnail::rendererFits(natural.width, natural.height, frame.origin.x, frame.origin.y,
                                      frame.size.width, frame.size.height, owner.cut)) return;
    if (!cell.clipsToBounds) {
        owner.raisedClip = YES;
        cell.clipsToBounds = YES;
    }
    if (fabs(frame.size.height - natural.height) > 1) {
        owner.preserving = YES;
        owner.expanded = YES;
        frame.size.height = natural.height;
        [UIView performWithoutAnimation:^{ cell.contentView.frame = frame; }];
        owner.preserving = NO;
    }
}

// Texture may give an empty ELM container a transparent backing image.
// Inspect only the 8pt strip, and only after checking its view hierarchy.
static BOOL BlankStripPixels(UIView *root) {
    CGSize size = root.bounds.size;
    if (size.width < 240 || size.width > 1600 || size.height <= 0 || size.height > 9) return NO;
    size_t w = (size_t)ceil(size.width), h = (size_t)ceil(size.height);
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(NULL,w,h,8,w*4,space,
        kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(space);
    if (!ctx) return NO;
    CGContextClearRect(ctx, CGRectMake(0,0,w,h));
    CGContextTranslateCTM(ctx,-root.bounds.origin.x,-root.bounds.origin.y);
    [root.layer renderInContext:ctx];
    const unsigned char *pixels = (const unsigned char *)CGBitmapContextGetData(ctx);
    BOOL blank = feed_extras::blankPixels(pixels,w*h);
    CGContextRelease(ctx);
    return blank;
}

static BOOL EmptyHomeStrip(UICollectionViewCell *cell) {
    UIView *v = cell.contentView;
    BOOL checkPixels = NO;
    for (int depth=0; v && depth<7; ++depth) {
        id node = HomeThumbNode(v.layer);
        // The plain contentView has a collection gesture even on a blank
        // strip. Never exempt a gesture on the renderer or its descendants.
        if (v.hidden || !home_thumbnail::stripTouches(depth, node != nil, v.subviews.count, v.gestureRecognizers.count) ||
            v.isAccessibilityElement || v.accessibilityLabel.length || v.accessibilityHint.length ||
            v.accessibilityValue.length || v.layer.borderWidth || v.subviews.count>1 ||
            [v isKindOfClass:UIControl.class] || [v isKindOfClass:UILabel.class] ||
            [v isKindOfClass:UIImageView.class] ||
            fabs(v.bounds.size.width-cell.bounds.size.width)>1 ||
            (depth && ![node isKindOfClass:NSClassFromString(depth==1 ? @"ELMCellNode" : @"ELMContainerNode")])) {
            return NO;
        }
        if (v.layer.contents || v.layer.mask || v.layer.sublayers.count != v.subviews.count ||
            (v.layer.backgroundColor && CGColorGetAlpha(v.layer.backgroundColor)>.01)) checkPixels = YES;
        if (!v.subviews.count) {
            if (depth<2) return NO;
            if (!checkPixels || BlankStripPixels(cell.contentView)) return YES;
            return NO;
        }
        v = v.subviews.firstObject;
    }
    return NO;
}

static BOOL PreserveHomeRenderer(UICollectionViewCell *cell, YTKACEHomeSpacing *owner) {
    if (owner.preserving) return YES;
    UIView *host = owner.renderer;
    UICollectionView *feed = owner.feed;
    id node = owner.node;
    if (!feed || !host || host.superview != cell.contentView || !CGAffineTransformIsIdentity(host.transform) ||
        !node || objc_getAssociatedObject(node, &homePaddingOwner) != owner ||
        ![cell isDescendantOfView:feed] || !layout_work::settings<ReadCardSettings>().spacing.enabled(owner.spacer) ||
        ThumbnailCellNode(cell) != node) return NO;
    NSIndexPath *path = [feed indexPathForCell:cell];
    if (path && ![owner.path isEqual:path]) return NO;
    CGSize natural = owner.natural, current = cell.bounds.size;
    if (owner.spacer) return fabs(current.width-natural.width) <= 1 &&
        (fabs(current.height-natural.height) < .5 || fabs(current.height-1) < .5) && EmptyHomeStrip(cell);
    if (home_thumbnail::sameCard(natural.width, natural.height, current.width, current.height)) return YES;
    CGRect frame = host.frame;
    if (!home_thumbnail::compactExtent(natural.width, natural.height, current.width, current.height, owner.cut) ||
        !home_thumbnail::rendererFits(natural.width, natural.height, frame.origin.x, frame.origin.y,
                                      frame.size.width, frame.size.height, owner.cut)) return NO;
    if (fabs(frame.size.height - natural.height) > 1) {
        owner.preserving = YES;
        frame.size.height = natural.height;
        [UIView performWithoutAnimation:^{
            host.frame = frame;
            [host setNeedsLayout];
            [host layoutIfNeeded];
        }];
        owner.preserving = NO;
    }
    return YES;
}

// Small rows skip YTKACEPrepareHomeCell. Reattach after Texture has bound
// the renderer, without changing the height of a different row at this path.
static YTKACEHomeSpacing *RebindHomeStrip(UICollectionViewCell *cell, UICollectionView *feed,
                                         NSIndexPath *path) {
    if (!path || objc_getAssociatedObject(cell, &homePaddingBlocked)) return nil;
    id node = ThumbnailCellNode(cell);
    YTKACEHomeSpacing *owner = node ? objc_getAssociatedObject(node, &homePaddingOwner) : nil;
    if (!owner.spacer || owner.cell) return nil;
    NSMapTable *bindings = objc_getAssociatedObject(feed, &homeExtentMap);
    if (owner.feed == feed && owner.node == node && [owner.path isEqual:path] &&
        [bindings objectForKey:path] == node) {
        owner.renderer = HomeRenderer(cell, node);
        if (PreserveHomeRenderer(cell, owner)) {
            owner.cell = cell;
            objc_setAssociatedObject(cell, &homePaddingOwner, owner, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            return owner;
        }
    }
    ForgetHomeExtent(owner);
    if (fabs(cell.bounds.size.height - 1) < .5) RefreshHomeExtent(feed);
    return nil;
}

// Before the first size is published, recognize only the simple, empty
// ELM chain observed between two single-video sections. Never load a view
// here or ask the collection to lay itself out during a size callback.
static BOOL BareHomeNode(id node) {
    if (![node isKindOfClass:NSClassFromString(@"ELMCellNode")]) return NO;
    for (int depth = 0; depth < 6; ++depth) {
        if (depth && ![node isKindOfClass:NSClassFromString(@"ELMContainerNode")]) return NO;
        if ([HomeImageField(node, @"isAccessibilityElement") boolValue] ||
            [HomeImageField(node, @"accessibilityLabel") length] ||
            [HomeImageField(node, @"accessibilityHint") length] ||
            [HomeImageField(node, @"accessibilityValue") length] ||
            HomeImageField(node, @"attributedText") || HomeImageField(node, @"image") ||
            HomeImageField(node, @"navigationEndpoint")) return NO;
        NSArray *children = HomeImageField(node, @"subnodes");
        if (!children && ![node respondsToSelector:NSSelectorFromString(@"subnodes")]) return NO;
        if (children && ![children isKindOfClass:NSArray.class]) return NO;
        if (!children.count) return depth >= 2;
        if (children.count != 1) return NO;
        node = children.firstObject;
    }
    return NO;
}

static BOOL VideoBeyondStrips(UICollectionView *feed, NSInteger section, NSInteger step) {
    SEL get = NSSelectorFromString(@"nodeForItemAtIndexPath:");
    NSInteger count = feed.numberOfSections;
    for (int i = 0; i < 8; ++i) {
        section += step;
        if (section < 0 || section >= count || [feed numberOfItemsInSection:section] != 1) return NO;
        NSIndexPath *path = [NSIndexPath indexPathForItem:0 inSection:section];
        id node = ((id (*)(id,SEL,id))objc_msgSend)(feed, get, path);
        if ([node isKindOfClass:NSClassFromString(@"YTVideoWithContextNode")]) return YES;
        if (!BareHomeNode(node) || !originalCardSize) return NO;
        CGSize natural = ((CGSize (*)(id,SEL))originalCardSize)(node, @selector(calculatedSize));
        if (!home_thumbnail::emptyStrip(natural.width,natural.height,feed.bounds.size.width,0,0)) return NO;
    }
    return NO;
}

static char stripPresented;
static void PrepareHomeStrip(UICollectionView *feed, NSIndexPath *path, id node, CGSize size) {
    if (path.item || !feed.window || feed.hasUncommittedUpdates ||
        !layout_work::settings<ReadCardSettings>().spacing.separators ||
        objc_getAssociatedObject(node, &stripPresented) || objc_getAssociatedObject(node, &homePaddingOwner) ||
        !YTKACEIsHomeThumbnailFeed(feed) || feed.window.bounds.size.width >= feed.window.bounds.size.height ||
        path.section >= feed.numberOfSections || [feed numberOfItemsInSection:path.section] != 1 ||
        !BareHomeNode(node) || !VideoBeyondStrips(feed,path.section,-1) ||
        !VideoBeyondStrips(feed,path.section,1)) return;
    NSMapTable *bindings = objc_getAssociatedObject(feed, &homeExtentMap);
    if (!bindings) {
        bindings = [NSMapTable strongToWeakObjectsMapTable];
        objc_setAssociatedObject(feed, &homeExtentMap, bindings, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if ([bindings objectForKey:path]) return;
    if (!homeSpacingFeeds) homeSpacingFeeds = [NSHashTable weakObjectsHashTable];
    [homeSpacingFeeds addObject:feed];
    YTKACEHomeSpacing *owner = [YTKACEHomeSpacing new];
    owner.node = node;
    owner.feed = feed;
    owner.path = path;
    owner.spacer = YES;
    owner.listOnly = YES;
    owner.natural = size;
    owner.cut = size.height - 1;
    [bindings setObject:node forKey:path];
    objc_setAssociatedObject(node, &homePaddingOwner, owner, OBJC_ASSOCIATION_RETAIN);
}

// Keep a weak queue only for measured cards waiting above the upper edge.
// Scroll callbacks arm one deferred check per feed, never a full feed scan.
static char tailRetry, tailCells, tailScheduled;
@interface YTKACEHomeTailRequest : NSObject
@property(nonatomic, weak) UICollectionViewCell *cell;
@property(nonatomic, weak) id node;
@property(nonatomic, copy) NSIndexPath *path;
@end
@implementation YTKACEHomeTailRequest
@end

static BOOL CheckHomeTail(YTKACEHomeTailRequest *request, UICollectionView *list) {
    UICollectionViewCell *cell = request.cell;
    if (!cell.window || objc_getAssociatedObject(cell, &tailRetry) != request ||
        ![cell isDescendantOfView:list] || objc_getAssociatedObject(cell, &homePaddingOwner) ||
        objc_getAssociatedObject(cell, &homePaddingBlocked) ||
        !layout_work::settings<ReadCardSettings>().spacing.padding)
        return YES;
    CGFloat top = CGRectGetMinY(cell.frame)-CGRectGetMinY(list.bounds);
    if (top >= list.bounds.size.height) return YES;
    if (!home_thumbnail::readyForTail(top, cell.bounds.size.height, HomeMoving(list),
                                       list.hasUncommittedUpdates)) return NO;
    id expected = request.node;
    if (expected && expected == ThumbnailCellNode(cell) && [request.path isEqual:[list indexPathForCell:cell]]) {
        ScheduleCardSpacing(cell, list, request.path);
    }
    return YES;
}

static void QueueTailCheck(UICollectionView *feed, unsigned pass) {
    NSHashTable *pending = objc_getAssociatedObject(feed, &tailCells);
    if (!pending.count || objc_getAssociatedObject(feed, &tailScheduled)) return;
    objc_setAssociatedObject(feed, &tailScheduled, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    __weak UICollectionView *weak = feed;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (pass ? 100 : 32)*NSEC_PER_MSEC),
                   dispatch_get_main_queue(), ^{
        UICollectionView *list = weak;
        if (!list) return;
        objc_setAssociatedObject(list, &tailScheduled, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        for (YTKACEHomeTailRequest *request in pending.allObjects) {
            if (!CheckHomeTail(request, list)) continue;
            [pending removeObject:request];
            UICollectionViewCell *cell = request.cell;
            if (cell && objc_getAssociatedObject(cell, &tailRetry) == request)
                objc_setAssociatedObject(cell, &tailRetry, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        if (!pending.count) objc_setAssociatedObject(list, &tailCells, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        else if (pass < 3) QueueTailCheck(list, pass+1);
    });
}

static BOOL SearchArtCovered(YTKACEHomeThumbState *state, CALayer *host) {
    if (!host || host == state.artwork || state.wideLayer.superlayer != host) return NO;
    CALayer *branch = state.artwork;
    while (branch && branch.superlayer != host) branch = branch.superlayer;
    return branch && [host.sublayers indexOfObjectIdenticalTo:branch] >
                     [host.sublayers indexOfObjectIdenticalTo:state.wideLayer];
}

// Texture sometimes changes the image branch without laying out its
// enclosing cell. Inspect only already placed search thumbnails. The
// common path does not walk the view tree, decode IDs, or resize rows.
static void CheckSearchArtwork(UIScrollView *scrollView) {
    NSHashTable *rows = objc_getAssociatedObject(scrollView, &searchArtworkRows);
    if (!rows.count || !scrollView.window) return;
    for (YTKACEHomeThumbState *state in rows.allObjects) {
        UICollectionViewCell *cell = state.cell;
        if (!cell.window || state.restored || state.feed != scrollView || state.attachmentPending ||
            !CGRectIntersectsRect(cell.frame, scrollView.bounds) ||
            objc_getAssociatedObject(cell, &homeThumbState) != state) continue;
        CALayer *layer = state.wideLayer;
        CALayer *host = HomeWideHost(state, state.artwork);
        if (host && layer.superlayer == host && !layer.hidden && layer.opacity > .01 &&
            layer.contents && CGRectEqualToRect(layer.frame, host.bounds) && !SearchArtCovered(state, host)) {
            state.attachmentRetries = 0;
            continue;
        }
        if (state.attachmentRetries >= 3 || state.verifying) continue;
        if (RepairWideArtwork(state)) state.attachmentRetries = 0;
        else RetryArtworkAttachment(state);
    }
}

void YTKACECheckPendingHomeSpacing(UIScrollView *scrollView) {
    CheckSearchArtwork(scrollView);
    if (objc_getAssociatedObject(scrollView, &tailCells))
        QueueTailCheck((UICollectionView *)scrollView, 0);
}

static void WaitForHomeTail(UICollectionViewCell *cell, UICollectionView *feed, NSIndexPath *path, id node) {
    if (!path || !node) return;
    NSHashTable *pending = objc_getAssociatedObject(feed, &tailCells);
    if (!pending) {
        pending = [NSHashTable weakObjectsHashTable];
        objc_setAssociatedObject(feed, &tailCells, pending, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    YTKACEHomeTailRequest *request = [YTKACEHomeTailRequest new];
    request.cell = cell;
    request.node = node;
    request.path = path;
    objc_setAssociatedObject(cell, &tailRetry, request, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [pending addObject:request];
    QueueTailCheck(feed, 0);
}

static void TrimHomePadding(UICollectionViewCell *cell, UICollectionView *feed, NSIndexPath *path,
                            CGFloat bottom, CGFloat end, BOOL spacer = NO) {
    CGSize size = cell.bounds.size;
    YTKACEHomeThumbState *wide = objc_getAssociatedObject(cell, &homeThumbState);
    CGFloat target = spacer ? 1 : home_thumbnail::trimmedRow(size.width, size.height, bottom, end, true);
    BOOL moving = HomeMoving(feed);
    if (!(target < size.height) || (!originalCardSize && !originalListSize) ||
        !path || objc_getAssociatedObject(cell, &homePaddingBlocked) ||
        !layout_work::settings<ReadCardSettings>().spacing.enabled(spacer) ||
        (spacer && !home_thumbnail::stripBelowViewport(CGRectGetMinY(cell.frame),
            CGRectGetMaxY(feed.bounds), feed.hasUncommittedUpdates)) ||
        !YTKACEIsHomeThumbnailFeed(feed)) return;
    id node = ThumbnailCellNode(cell);
    if (!node) return;
    if (!spacer && wide.verifiedTemplate && !wide.search &&
        !home_thumbnail::readyForTail(CGRectGetMinY(cell.frame)-CGRectGetMinY(feed.bounds),
                                     size.height, moving, feed.hasUncommittedUpdates)) {
        WaitForHomeTail(cell, feed, path, node);
        return;
    }
    if (feed.hasUncommittedUpdates) return;
    YTKACEHomeSpacing *prior = objc_getAssociatedObject(node, &homePaddingOwner);
    if (prior.cell) return;
    if (prior) ForgetHomeExtent(prior);
    UIView *host = HomeRenderer(cell, node);
    if (!host || !CGAffineTransformIsIdentity(host.transform)) return;
    CGRect frame = host.frame;
    // TrimBetweenVideos has just validated the whole group, including the pixel check.
    if ((spacer ? (fabs(frame.size.width-size.width) > 1 || fabs(frame.size.height-size.height) > .5) :
         !home_thumbnail::sameCard(size.width, size.height, frame.size.width, frame.size.height)) ||
        fabs(frame.origin.x)>1 || fabs(frame.origin.y)>1) return;
    NSMapTable *bindings = objc_getAssociatedObject(feed, &homeExtentMap);
    if (!bindings) {
        bindings = [NSMapTable strongToWeakObjectsMapTable];
        objc_setAssociatedObject(feed, &homeExtentMap, bindings, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    id old = [bindings objectForKey:path];
    if (old && old != node) {
        YTKACEHomeSpacing *previous = objc_getAssociatedObject(old, &homePaddingOwner);
        if (previous.cell) ReleaseHomePadding(previous.cell);
        else if (previous) ForgetHomeExtent(previous);
    }
    [bindings setObject:node forKey:path];
    YTKACEHomeSpacing *owner = [YTKACEHomeSpacing new];
    owner.cell = cell;
    owner.node = node;
    owner.feed = feed;
    owner.path = path;
    owner.renderer = host;
    owner.thumb = bottom;
    owner.spacer = spacer;
    owner.tight = !spacer && target - end < 10;
    owner.natural = size;
    owner.cut = size.height - target;
    owner.listOnly = objc_getAssociatedObject(feed, &homeListDelegateSeen) != nil;
    objc_setAssociatedObject(cell, &homePaddingOwner, owner, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(node, &homePaddingOwner, owner, OBJC_ASSOCIATION_RETAIN);
    YTKACEDebugLog(@"feed-padding", @"home natural=%.1f textEnd=%.1f target=%.1f", size.height, end, target);
    RefreshHomeExtent(feed);
}

static char measuredHomeVideo;
// Fallback for layouts without a delegate size callback. Inspect only
// preloaded groups. Never wait for a drag or deceleration to end.
static char stripTicket;
static void TrimBetweenVideos(UICollectionView *feed) {
    if (!feed.window || feed.hasUncommittedUpdates ||
        !layout_work::settings<ReadCardSettings>().spacing.separators ||
        !YTKACEIsHomeThumbnailFeed(feed)) return;
    NSMutableArray<UICollectionViewCell *> *rows = [NSMutableArray array];
    for (UIView *v in feed.subviews) {
        if ([v isKindOfClass:UICollectionViewCell.class] && !v.hidden &&
            fabs(v.bounds.size.width-feed.bounds.size.width) <= 1 &&
            [feed indexPathForCell:(UICollectionViewCell *)v]) [rows addObject:(UICollectionViewCell *)v];
    }
    [rows sortUsingComparator:^NSComparisonResult(UICollectionViewCell *a, UICollectionViewCell *b) {
        CGFloat dy = CGRectGetMinY(a.frame)-CGRectGetMinY(b.frame);
        return dy < 0 ? NSOrderedAscending : dy > 0 ? NSOrderedDescending : NSOrderedSame;
    }];
    NSInteger first = -1;
    for (NSUInteger i=0; i<rows.count; ++i) {
        UICollectionViewCell *row = rows[i];
        NSValue *mark = objc_getAssociatedObject(row, &measuredHomeVideo);
        if (!mark || mark.pointerValue != (__bridge void *)ThumbnailCellNode(row)) {
            continue;
        }
        if (first >= 0 && i > (NSUInteger)first+1 && i <= (NSUInteger)first+9) {
            BOOL safe = YES;
            for (NSUInteger j=first+1; j<=i; ++j) {
                UICollectionViewCell *part = rows[j], *prev = rows[j-1];
                if (fabs(CGRectGetMinY(part.frame)-CGRectGetMaxY(prev.frame)) > .5 ||
                    fabs(part.frame.origin.x-row.frame.origin.x) > 1) { safe = NO; break; }
                if (j == i) break;
                YTKACEHomeSpacing *owner = objc_getAssociatedObject(part, &homePaddingOwner);
                if (owner.spacer && owner.node == ThumbnailCellNode(part) &&
                    fabs(part.bounds.size.height-1)<.5) continue;
                if (!home_thumbnail::emptyStrip(part.bounds.size.width, part.bounds.size.height,
                    feed.bounds.size.width, part.frame.origin.x-row.frame.origin.x, 0)) { safe = NO; break; }
                if (!home_thumbnail::stripBelowViewport(CGRectGetMinY(part.frame),
                        CGRectGetMaxY(feed.bounds), feed.hasUncommittedUpdates)) {
                    safe = NO;
                    break;
                }
                if (!EmptyHomeStrip(part) || !ThumbnailCellNode(part)) { safe = NO; break; }
            }
            if (safe) {
                for (NSUInteger j=first+1; j<i; ++j) {
                    UICollectionViewCell *strip = rows[j];
                    YTKACEHomeSpacing *owner = objc_getAssociatedObject(strip, &homePaddingOwner);
                    if (!owner)
                        TrimHomePadding(strip, feed, [feed indexPathForCell:strip], 0, 0, YES);
                }
            }
        }
        first = (NSInteger)i;
    }
}

static void QueueHomeStrips(UICollectionView *feed) {
    if (!feed.window || !layout_work::settings<ReadCardSettings>().spacing.separators ||
        objc_getAssociatedObject(feed, &stripTicket)) return;
    NSObject *ticket = [NSObject new];
    objc_setAssociatedObject(feed, &stripTicket, ticket, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    __weak UICollectionView *weak = feed;
    dispatch_async(dispatch_get_main_queue(), ^{
        UICollectionView *list = weak;
        if (!list || objc_getAssociatedObject(list, &stripTicket) != ticket) return;
        objc_setAssociatedObject(list, &stripTicket, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        TrimBetweenVideos(list);
    });
}

static char spacingTicket, pendingSpacingPath;
#include "HomeByline.inc"

// Texture can retain an empty text box below the byline after an accessory
// disappears. Keep opaque content and real buttons even without a label.
static BOOL EmptyHomeText(CALayer *layer, id node) {
    id text = nil;
    if ([layer.delegate isKindOfClass:UILabel.class]) {
        UILabel *label = (UILabel *)layer.delegate;
        text = label.attributedText ?: (id)label.text;
    } else if ([layer isKindOfClass:CATextLayer.class]) {
        text = ((CATextLayer *)layer).string;
    } else {
        text = YTKACEElementsValue(node, @"attributedText");
    }
    if ([text isKindOfClass:NSAttributedString.class]) text = [text string];
    if (!text) return !layer.contents;
    if (![text isKindOfClass:NSString.class]) return NO;
    return ![text length] || ![[text stringByTrimmingCharactersInSet:
        NSCharacterSet.whitespaceAndNewlineCharacterSet] length];
}

static void TraceCardSpacing(UICollectionViewCell *cell, UICollectionView *feed, NSIndexPath *path,
                             NSString *phase) {
    BOOL trace = YTKACEDebugLogsEnabled(), search = NO;
    const auto flags = layout_work::settings<ReadCardSettings>();
    BOOL shorten = flags.shorten;
    if (!trace && !shorten && !objc_getAssociatedObject(cell, &homePaddingOwner) &&
        ([phase isEqualToString:@"settled"] || !flags.spacing.any())) return;
    if (!cell.window || !feed || ![cell isDescendantOfView:feed] || ![path isEqual:[feed indexPathForCell:cell]] ||
        !HomeCardFeed(feed, &search) || fabs(cell.bounds.size.width - feed.bounds.size.width) > 8) return;
    // Search never uses Home spacing. Skip its diagnostic layer walk
    // even when a Home-only switch is on.
    if (!trace && search && !objc_getAssociatedObject(cell, &homePaddingOwner)) return;
    CGFloat width = cell.bounds.size.width, row = cell.bounds.size.height;
    if (row < width * .5 || row > width * 2.2) return;
    YTKACEHomeThumbState *state = objc_getAssociatedObject(cell, &homeThumbState);
    CGFloat bottom = -1, metaTop = row, metaEnd = -1, hiddenEnd = -1;
    NSUInteger hidden = 0;
    YTKACEHomeSpacing *owner = objc_getAssociatedObject(cell, &homePaddingOwner);
    CGFloat limit = owner ? MAX(owner.natural.height, row) : row;
    NSMutableArray<CALayer *> *layers = [NSMutableArray arrayWithObject:cell.contentView.layer];
    for (NSUInteger i = 0; i < layers.count; ++i) {
        CALayer *layer = layers[i];
        if (layer.hidden || layer.opacity < .01) continue;
        for (CALayer *child in layer.sublayers) {
            if (layers.count >= 100) break;
            [layers addObject:child];
        }
        if (layer.bounds.size.width < width * .84 || layer.bounds.size.height < width * .44) continue;
        CGRect r = [layer convertRect:layer.bounds toLayer:cell.layer];
        if (r.origin.y < -2 || r.origin.y > 24 || CGRectGetMaxY(r) > row - 24) continue;
        if (layer == state.media || fabs(r.size.height-home_thumbnail::height(r.size.width)) <= 3 ||
            (r.size.height >= r.size.width * 1.05 && r.size.height <= r.size.width * 1.82))
            bottom = MAX(bottom, CGRectGetMaxY(r));
    }
    if (bottom < 0) {
        if ([phase isEqualToString:@"settled"] && objc_getAssociatedObject(cell, &homePaddingOwner)) {
            objc_setAssociatedObject(cell, &homePaddingBlocked, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            ReleaseHomePadding(cell);
            RefreshHomeExtent(feed);
        }
        return;
    }
    NSMutableString *lines = trace ? [NSMutableString string] : nil;
    BOOL hasText = NO, clipped = NO;
    // HomeCardFeed already excluded non-home controllers above.
    shorten = shorten && !search && !state.verifying && !feed.hasUncommittedUpdates;
    for (CALayer *layer in layers) {
        CGRect r = [layer convertRect:layer.bounds toLayer:cell.layer];
        if (r.origin.y < bottom - 2 || r.size.height < 3 || r.size.width < 3 ||
            r.origin.y > limit + 2 || CGRectGetMaxX(r) <= 0 || r.origin.x >= width) continue;
        id textNode = HomeThumbNode(layer);
        BOOL label = [layer.delegate isKindOfClass:UILabel.class] ||
            [layer isKindOfClass:CATextLayer.class] || [textNode respondsToSelector:@selector(attributedText)];
        BOOL control = [layer.delegate isKindOfClass:UIControl.class];
        if (layer.hidden || layer.opacity < .01 || (label && !control && EmptyHomeText(layer, textNode))) {
            ++hidden;
            hiddenEnd = MAX(hiddenEnd, CGRectGetMaxY(r));
            continue;
        }
        if (!label && !control && (!layer.contents || layer.sublayers.count)) continue;
        // Ignore wholly clipped accessories. A partly clipped label or
        // button is ambiguous: leave the original height in place.
        BOOL outside = NO;
        for (CALayer *p = layer.superlayer; p && p != cell.layer; p = p.superlayer) {
            if (!p.masksToBounds) continue;
            CGRect local = [layer convertRect:layer.bounds toLayer:p];
            if (!CGRectIntersectsRect(local, p.bounds)) { outside = YES; break; }
            if ((label || control) && (CGRectGetMaxY(local) > CGRectGetMaxY(p.bounds) + 1 ||
                CGRectGetMinY(local) < CGRectGetMinY(p.bounds) - 1)) clipped = YES;
        }
        if (outside) continue;
        if (label && shorten && ShortenHomeByline(cell, feed, layer, r, bottom)) {
            // Let Texture remeasure the text before deciding how much
            // padding is safe. Never use the old two-line measurement.
            ReleaseHomePadding(cell);
            objc_setAssociatedObject(cell, &homeRowHeight, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            [cell setNeedsLayout];
            RefreshHomeExtent(feed);
            return;
        }
        if (label) hasText = YES;
        if (label && trace && lines.length < 100) [lines appendFormat:@" %.1f+%.1f", r.origin.y-bottom, r.size.height];
        metaTop = MIN(metaTop, r.origin.y);
        metaEnd = MAX(metaEnd, CGRectGetMaxY(r));
    }
    if (!search && hasText && !clipped && layers.count < 100 && !state.verifying &&
        flags.spacing.separators &&
        home_thumbnail::fillsRow(width, width, bottom) && metaEnd >= bottom + 28 &&
        [phase isEqualToString:@"layout"]) {
        id videoNode = ThumbnailCellNode(cell);
        NSValue *identity = objc_getAssociatedObject(cell, &measuredHomeVideo);
        if (videoNode && identity.pointerValue != (__bridge void *)videoNode) {
            objc_setAssociatedObject(cell, &measuredHomeVideo, [NSValue valueWithPointer:(__bridge void *)videoNode],
                                     OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            if (CGRectGetMinY(cell.frame) >= CGRectGetMaxY(feed.bounds)) QueueHomeStrips(feed);
        }
    }
    CGFloat initial = owner.thumb;
    // A just-attached renderer can report 221pt for one pass before its
    // normal 226pt layout. Validate the image again at the settled pass.
    BOOL transient = owner && !clipped && row - metaEnd >= (owner.tight ? 7 : 15) &&
        fabs(initial - bottom) >= 2 && [phase isEqualToString:@"layout"];
    if (owner && !transient && ((hasText && !home_thumbnail::safePadding(owner.natural.height, row,
                    metaEnd, bottom, initial, clipped, owner.cut, owner.tight)) || (!hasText && [phase isEqualToString:@"settled"]))) {
        objc_setAssociatedObject(cell, &homePaddingBlocked, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        ReleaseHomePadding(cell);
        RefreshHomeExtent(feed);
        YTKACEDebugLog(@"feed-padding", @"restore row=%ld clip=%d bottom=%.1f end=%.1f", (long)path.section, clipped, bottom, metaEnd);
    } else if (flags.spacing.padding && !owner && hasText && !clipped && !state.verifying && [phase isEqualToString:@"layout"] &&
               layers.count < 100 && !search) {
        // A delayed validation can restore an unsafe row, never initiate a
        // visible shrink a quarter second after it appeared.
        TrimHomePadding(cell, feed, path, bottom, metaEnd);
    }
    if (!trace) return;
    CGFloat next = CGFLOAT_MAX;
    for (UICollectionViewCell *other in feed.visibleCells) {
        if (other != cell && other.frame.origin.y > cell.frame.origin.y &&
            fabs(other.bounds.size.width - width) < 8) next = MIN(next, other.frame.origin.y);
    }
    CGFloat gap = next == CGFLOAT_MAX ? -1 : next - CGRectGetMaxY(cell.frame);
    YTKACEDebugLog(@"feed-spacing",
        @"%@ row=%ld/%ld phase=%@ height=%.1f rendered=%.1f thumbEnd=%.1f meta=%.1f bottomPad=%.1f interCell=%.1f thumbToNext=%.1f hidden=%lu hiddenEnd=%.1f wide=%d moving=%d textOffsets=%@",
        search ? @"search" : @"home", (long)path.section, (long)path.item,
        phase, row, cell.layer.presentationLayer.bounds.size.height, bottom,
        metaEnd < 0 ? -1.0 : metaEnd-metaTop, metaEnd < 0 ? -1.0 : row-metaEnd, gap,
        next == CGFLOAT_MAX ? -1.0 : row-bottom+gap, (unsigned long)hidden, hiddenEnd,
        state.saved.count > 0, HomeMoving(feed), lines);
}

static void ScheduleCardSpacing(UICollectionViewCell *cell, UICollectionView *feed, NSIndexPath *path) {
    if (path && [objc_getAssociatedObject(cell, &pendingSpacingPath) isEqual:path]) return;
    objc_setAssociatedObject(cell, &pendingSpacingPath, path, OBJC_ASSOCIATION_COPY_NONATOMIC);
    NSObject *ticket = [NSObject new];
    objc_setAssociatedObject(cell, &spacingTicket, ticket, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    __weak UICollectionViewCell *weakCell = cell;
    __weak UICollectionView *weakFeed = feed;
    // Only schedule the settled check for the ticket whose first
    // measurement actually ran. Resizing/reuse can supersede it immediately.
    dispatch_async(dispatch_get_main_queue(), ^{
        UICollectionViewCell *current = weakCell;
        UICollectionView *list = weakFeed;
        if (!current || objc_getAssociatedObject(current, &spacingTicket) != ticket) return;
        objc_setAssociatedObject(current, &pendingSpacingPath, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (!list) return;
        TraceCardSpacing(current, list, path ?: [list indexPathForCell:current], @"layout");
        if (objc_getAssociatedObject(current, &spacingTicket) != ticket) return;
        if (!YTKACEDebugLogsEnabled() && !objc_getAssociatedObject(current, &homePaddingOwner) &&
            (!layout_work::settings<ReadCardSettings>().shorten ||
             IsSearchResultsFeed(list))) return;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 250 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
            UICollectionViewCell *bound = weakCell;
            UICollectionView *feedNow = weakFeed;
            if (bound && feedNow && objc_getAssociatedObject(bound, &spacingTicket) == ticket)
                TraceCardSpacing(bound, feedNow, path ?: [feedNow indexPathForCell:bound], @"settled");
        });
    });
}

// A badge may enter the hierarchy before the cell has its final bounds.
// Recheck only the already-linked labels, never traverse the entire feed.
void YTKACEHomeThumbnailCell(UICollectionViewCell *cell, BOOL reuse) {
    if (reuse) {
        objc_setAssociatedObject(cell, &searchBindTicket, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(cell, &searchBindAttempt, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (reuse) objc_setAssociatedObject(cell, &tailRetry, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    ScheduleExtra(cell, reuse);
    YTKACEHomeSpacing *owner = objc_getAssociatedObject(cell, &homePaddingOwner);
    if (!reuse && cell.window && owner && !PreserveHomeRenderer(cell, owner)) {
        objc_setAssociatedObject(cell, &homePaddingBlocked, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        ReleaseHomePadding(cell);
        RefreshHomeExtent(owner.feed);
    }
    YTKACEHomeByline *byline = objc_getAssociatedObject(cell, &homeBylineKey);
    if (byline && (reuse || !cell.window || !byline.feed || ![cell isDescendantOfView:byline.feed] ||
                   fabs(byline.cardWidth - cell.bounds.size.width) > 1 ||
                   cell.window.bounds.size.width >= cell.window.bounds.size.height ||
                   !layout_work::settings<ReadCardSettings>().shorten)) {
        if (RestoreHomeByline(cell)) ReleaseHomePadding(cell);
        objc_setAssociatedObject(cell, &homeRowHeight, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (reuse || !cell.window) {
        objc_setAssociatedObject(cell, &measuredHomeVideo, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(cell, &homeRowHeight, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (!reuse) ReleaseHomePadding(cell, YES);
    } else if (cell.bounds.size.width >= 240) {
        NSNumber *old = objc_getAssociatedObject(cell, &homeRowHeight);
        CGFloat now = cell.bounds.size.height;
        if (!old || fabs(old.doubleValue - now) >= 2) {
            UIView *v = cell.superview;
            while (v && ![v isKindOfClass:UICollectionView.class]) v = v.superview;
            UICollectionView *list = (UICollectionView *)v;
            BOOL search = NO;
            if (HomeCardFeed(list, &search)) {
                NSIndexPath *path = [list indexPathForCell:cell];
                const auto flags = layout_work::settings<ReadCardSettings>();
                if (!search && flags.spacing.separators && !owner && (fabs(now-1)<.5 || fabs(now-8)<.5))
                    owner = RebindHomeStrip(cell, list, path);
                if (old && owner && owner.cell == cell &&
                    fabs(old.doubleValue - now - owner.cut) <= 1) {
                    SettleResizedCell(cell, owner.cut, @"feed-padding");
                    YTKACEDebugLog(@"feed-padding", @"home applied row=%ld delta=%.1f", (long)path.section, old.doubleValue-now);
                }
                if (old && search) {
                    YTKACEExtraExtent *entry = objc_getAssociatedObject(cell, &extraBinding);
                    if (entry.slot && entry.cell == cell && entry.feed == list && [entry.path isEqual:path] &&
                        feed_extras::collapsed(old.doubleValue, now, entry.cut))
                        SettleResizedCell(cell, entry.cut, @"feed-extra");
                }
                if (!search) {
                    if (!homeSpacingFeeds) homeSpacingFeeds = [NSHashTable weakObjectsHashTable];
                    [homeSpacingFeeds addObject:list];
                    if (fabs(now-8)<.5) {
                        id stripNode = ThumbnailCellNode(cell);
                        if (stripNode) objc_setAssociatedObject(stripNode, &stripPresented, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                        if (flags.spacing.separators && CGRectGetMinY(cell.frame) >= CGRectGetMaxY(list.bounds))
                            QueueHomeStrips(list);
                    }
                }
                CGFloat extra = now - home_thumbnail::height(cell.bounds.size.width);
                BOOL shorten = !search && flags.shorten;
                BOOL eligible = !search && extra >= 52 && (extra <= 200 || (shorten && now <= cell.bounds.size.width*2.2)) &&
                    home_thumbnail::inspectDetails(flags.spacing.any(),
                        objc_getAssociatedObject(cell, &homePaddingBlocked) != nil, shorten);
                if (!owner.spacer && (owner || eligible || YTKACEDebugLogsEnabled()) &&
                    !(now < 120 && !owner))
                    ScheduleCardSpacing(cell, list, path);
                if (old && YTKACEDebugLogsEnabled()) YTKACEDebugLog(@"feed-resize", @"%@ row=%ld/%ld %.1f->%.1f y=%.1f moving=%d wide=%d",
                    search ? @"search" : @"home", (long)path.section, (long)path.item,
                    old.doubleValue, now, cell.frame.origin.y-list.bounds.origin.y,
                    HomeMoving(list), objc_getAssociatedObject(cell, &homeThumbState)!=nil);
            }
            objc_setAssociatedObject(cell, &homeRowHeight, @(now), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    }
    if (reuse) {
        if (cell == returnCell) returnCell = nil;
        ReleaseHomePadding(cell, YES);
        objc_setAssociatedObject(cell, &homePaddingBlocked, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(cell, &spacingTicket, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(cell, &pendingSpacingPath, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(cell, &homeSample, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(cell, &homeLastReason, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    YTKACEHomeThumbState *state = objc_getAssociatedObject(cell, &homeThumbState);
    if (state) {
        NSIndexPath *path = reuse ? nil : [state.feed indexPathForCell:cell];
        BOOL moved = path && state.path && ![state.path isEqual:path];
        if (!reuse && !moved && !state.restored && !SameThumbnailFeed(state)) {
            RestoreHomeThumb(state, YES);
            objc_setAssociatedObject(cell, &homeThumbState, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            return;
        }
        if (!reuse && !moved && state.verifying) {
            if (path && state.originalRow > cell.bounds.size.height + 8) {
                CGFloat gap = state.originalRow - cell.bounds.size.height;
                SettleResizedCell(cell, gap, @"thumb-layout",
                    !state.search && layout_work::settings<ReadCardSettings>().spacing.padding);
                CALayer *host = HomeWideHost(state, state.artwork);
                if (host && state.wideLayer && state.wideLayer.hidden &&
                    [state.wideID isEqualToString:HomeArtworkID(state, state.artwork)])
                    HomePlaceArtwork(state, state.artwork, host);
            }
            return;
        }
        if (!reuse && !moved && !path && RetryArtworkAttachment(state)) return;
        BOOL searchRepair = state.search && state.wideID &&
            (state.artworkOnly || state.wideLayer);
        if (!reuse && !moved && path && !state.restored &&
            ((state.wideImage && state.wideLayer) || searchRepair)) {
            CALayer *host = HomeWideHost(state, state.artwork);
            // A replacement can still have the right frame but be under
            // the newly inserted narrow image. Check only the image branch.
            BOOL covered = searchRepair && SearchArtCovered(state, host);
            if (covered || !host || state.wideLayer.superlayer != host || state.wideLayer.hidden ||
                state.wideLayer.opacity <= .01 || !state.wideLayer.contents ||
                !CGRectEqualToRect(state.wideLayer.frame, host.bounds)) {
                if (RepairWideArtwork(state)) { state.attachmentRetries = 0; return; }
                if (RetryArtworkAttachment(state)) return;
                if (searchRepair && state.wideTask && HomeMediaAttached(state)) return;
                if (searchRepair) HoldSearchSize(state);
                RestoreHomeThumb(state, NO);
                state = nil;
            } else { state.attachmentRetries = 0; AlignWideBadge(state); }
        }
        if (!state || reuse || moved || !HomeMediaAttached(state) || (state.path && !path)) {
            if ((reuse || !path) && state.search && !state.restored) HoldSearchSize(state);
            if (state.saved.count) YTKACEDebugLog(@"home-verify", @"release reuse=%d moved=%d path=%d attached=%d verifying=%d",
                reuse, moved, path != nil, HomeMediaAttached(state), state.verifying);
            if (state) RestoreHomeThumb(state, NO);
        } else {
            CALayer *replacement = state.wideLayer;
            CALayer *art = replacement.superlayer;
            if (art && !HomeLayerInCard(state.artwork, cell)) {
                HomeReason(cell, @"artwork-replaced");
                RestoreHomeThumb(state, YES);
                return;
            }
            if (art) {
                BOOL fits = home_thumbnail::fillsRow(state.width, art.bounds.size.width, art.bounds.size.height);
                if (replacement.hidden == fits || !CGRectEqualToRect(replacement.frame, art.bounds)) {
                    [CATransaction begin];
                    [CATransaction setDisableActions:YES];
                    replacement.hidden = !fits;
                    replacement.frame = art.bounds;
                    [CATransaction commit];
                }
            }
            if (!state.attempted && !state.pending && !state.restored &&
                (state.wideImage || !HomeMoving(state.feed) ||
                 home_thumbnail::reserve(CACurrentMediaTime() - state.discovered,
                    cell.frame.origin.y - state.feed.bounds.origin.y, state.feed.bounds.size.height,
                    state.feed.hasUncommittedUpdates))) ScheduleHomeResize(state, 0);
            return;
        }
    }
    UIWindow *homeWindow = cell.window ?: cell.superview.window;
    if (reuse || !homeWindow || cell.bounds.size.width < 240 ||
        cell.bounds.size.height < cell.bounds.size.width * .60 || homeWindow.bounds.size.height <= homeWindow.bounds.size.width)
        return;
    // A recycled row that no longer belongs to this feed or preference
    // must not inherit a previous search result's dimensions.
    if (searchHeldNodes.count && cell.window) {
        id node = ThumbnailCellNode(cell);
        YTKACEHomeThumbState *held = node ? objc_getAssociatedObject(node, &searchTransfer) : nil;
        if (held) {
            UICollectionView *feed = held.feed;
            NSIndexPath *path = [feed indexPathForCell:cell];
            if (!feed || ![cell isDescendantOfView:feed] || !layout_work::settings<ReadCardSettings>().search ||
                !IsSearchResultsFeed(feed) || fabs(held.width - cell.bounds.size.width) > 1 ||
                (path && ![held.path isEqual:path])) {
                EndSearchTransfer(node, nil);
            } else if (cell.bounds.size.height <= cell.bounds.size.width && [wideFeeds containsObject:feed]) {
                // Search may rebind a measured row without re-emitting its
                // duration. BindMeasuredWideCard still checks artwork and ID.
                BindMeasuredWideCard(cell, feed, nil);
                if (objc_getAssociatedObject(cell, &homeThumbState)) return;
            }
        }
    }
    // Rows returning during a fast fling can lack both the held node
    // and a duration callback. A narrow image inside a confirmed thumbnail
    // is sufficient to restore artwork, never to trigger another resize.
    if (layout_work::settings<ReadCardSettings>().search &&
        cell.bounds.size.height <= cell.bounds.size.width && !objc_getAssociatedObject(cell, &homeThumbState)) {
        UICollectionView *list = [cell.superview isKindOfClass:UICollectionView.class] ?
            (UICollectionView *)cell.superview : nil;
        BOOL search = NO;
        if (list && HomeThumbFeed(list, &search) && search) {
            BindMeasuredWideCard(cell, list, nil);
            if (objc_getAssociatedObject(cell, &homeThumbState)) return;
        }
    }
    NSHashTable *labels = objc_getAssociatedObject(cell.layer, &badgeNodes);
    if (!YTKACEMasterEnabled()) return;
    // A label first measured offscreen may have linked only as far as
    // the card root. Look through the wide wrappers, never into a shelf.
    CALayer *parent = cell.contentView.layer;
    for (int i = 0; !labels.count && parent && i < 10; ++i) {
        labels = objc_getAssociatedObject(parent, &badgeNodes);
        CALayer *next = nil;
        for (CALayer *child in parent.sublayers) {
            if (child.bounds.size.width >= cell.bounds.size.width * 0.85 &&
                child.bounds.size.height >= cell.bounds.size.width * .50) { next = child; break; }
        }
        parent = next;
    }
    if (!labels.count && YTKACEDebugLogsEnabled() && cell.bounds.size.height > cell.bounds.size.width) HomeReason(cell, @"no-badge-yet");
    for (id label in labels.allObjects) {
        RefreshBadgeNode(label, cell.layer);
        if (objc_getAssociatedObject(cell, &homeThumbState)) break;
    }
    // Some Home templates have no usable duration badge. Sample once after
    // layout, with no tap routing or resizing for these unclassified rows.
    if (cell.bounds.size.height < cell.bounds.size.width || !YTKACEDebugLogsEnabled() || objc_getAssociatedObject(cell, &homeThumbState) ||
        objc_getAssociatedObject(cell, &homeSample)) return;
    UIView *parentView = cell.superview;
    while (parentView && ![parentView isKindOfClass:UICollectionView.class]) parentView = parentView.superview;
    UICollectionView *feed = (UICollectionView *)parentView;
    if (!feed || fabs(cell.bounds.size.width - feed.bounds.size.width) > 8 || !HomeThumbFeed(feed)) return;
    NSIndexPath *path = [feed indexPathForCell:cell];
    if (!path) return;
    YTKACEHomeThumbState *probe = [YTKACEHomeThumbState new];
    probe.cell = cell;
    probe.feed = feed;
    probe.path = path;
    probe.media = probe.outer = cell.contentView.layer;
    probe.width = cell.bounds.size.width;
    objc_setAssociatedObject(cell, &homeSample, probe, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 400 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        UICollectionViewCell *target = probe.cell;
        if (!target.window || !YTKACEDebugLogsEnabled() ||
            objc_getAssociatedObject(target, &homeSample) != probe ||
            objc_getAssociatedObject(target, &homeThumbState) || !HomeMediaAttached(probe) ||
            ![probe.path isEqual:[probe.feed indexPathForCell:target]] || !HomeThumbFeed(probe.feed)) return;
        if (HomeMoving(probe.feed)) {
            objc_setAssociatedObject(target, &homeSample, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            return;
        }
        CGSize pixels = CGSizeZero;
        CALayer *art = HomeImageLayer(probe, &pixels);
        if (art) HomeLogImage(probe, art, pixels, @"unclassified");
    });
}

static void QueueBadge(id node) {
    if (objc_getAssociatedObject(node, &badgePending)) return;
    objc_setAssociatedObject(node, &badgePending, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    __weak id weakNode = node;
    dispatch_async(dispatch_get_main_queue(), ^{
        id target = weakNode;
        if (!target) return;
        objc_setAssociatedObject(target, &badgePending, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (objc_getAssociatedObject(target, &badgeLinked)) RefreshBadgeNode(target, nil);
    });
}

void YTKACEBadgeImageChanged(id node) {
    if (!NSThread.isMainThread) {
        __weak id weakImage = node;
        dispatch_async(dispatch_get_main_queue(), ^{ if (weakImage) YTKACEBadgeImageChanged(weakImage); });
        return;
    }
    SEL loaded = NSSelectorFromString(@"isNodeLoaded");
    if (![node respondsToSelector:loaded] || !((BOOL (*)(id, SEL))objc_msgSend)(node, loaded)) return;
    CALayer *layer = YTKACEElementsValue(node, @"layer");
    if (layer.bounds.size.width < 72 || layer.bounds.size.height < 40) {
        RefreshThumbnailIcon(node, layer);
        return;
    }
    // A search refresh can replace the artwork without changing the
    // index path or laying out the cell. Revalidate on image delivery.
    if (layer.bounds.size.height >= 110 && layer.bounds.size.width >= 90) {
        for (CALayer *parent = layer; parent; parent = parent.superlayer) {
            if ([parent.delegate isKindOfClass:UIScrollView.class]) break;
            if (![parent.delegate isKindOfClass:UICollectionViewCell.class]) continue;
            UICollectionViewCell *cell = (UICollectionViewCell *)parent.delegate;
            YTKACEHomeThumbState *state = objc_getAssociatedObject(cell, &homeThumbState);
            if (state.wideID && !state.restored && !state.verifying) {
                NSString *key = HomeArtworkID(state, layer);
                if (key && ![key isEqualToString:state.wideID]) {
                    YTKACEDebugLog(@"thumb-rebind", @"image identity changed");
                    RestoreHomeThumb(state, NO);
                    [cell setNeedsLayout];
                } else if (state.search && key && [key isEqualToString:state.wideID] &&
                           (state.artwork == layer || NarrowWideImage(state) == layer) &&
                           HomeWideHost(state, layer) &&
                           (state.artwork != layer || state.wideLayer.superlayer != HomeWideHost(state, layer) ||
                            SearchArtCovered(state, state.wideLayer.superlayer) ||
                            state.wideLayer.hidden || !state.wideLayer.contents || state.provisional ||
                            !CGRectEqualToRect(state.wideLayer.frame, state.wideLayer.superlayer.bounds))) {
                    state.artwork = layer;
                    state.attachmentRetries = 0;
                    if (!RepairWideArtwork(state)) [cell setNeedsLayout];
                } else if (state.wideImage && (!HomeLayerInCard(state.artwork, cell) ||
                          !state.wideLayer.superlayer)) {
                    [cell setNeedsLayout];
                }
            } else if (!state &&
                       layout_work::settings<ReadCardSettings>().search && cell.window &&
                       [cell.superview isKindOfClass:UICollectionView.class] &&
                       layer.bounds.size.width < cell.bounds.size.width*.60 &&
                       IsSearchResultsFeed((UICollectionView *)cell.superview)) {
                [cell setNeedsLayout];
            }
            break;
        }
    }
    if (objc_getAssociatedObject(node, &badgeLinked)) {
        objc_setAssociatedObject(node, &badgeLinked, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        ApplyThumbnailFill(node, nil, nil, NO);
    }
    NSMutableSet *seen = nil;
    CALayer *p = layer;
    for (int i = 0; p && i < 8; i++, p = p.superlayer) {
        if ([p.delegate isKindOfClass:UIScrollView.class]) break;
        NSHashTable *nodes = objc_getAssociatedObject(p, &badgeNodes);
        for (id target in nodes.allObjects) {
            if (!objc_getAssociatedObject(target, &badgeLinked) || [seen containsObject:target]) continue;
            if (!seen) seen = [NSMutableSet set];
            [seen addObject:target];
            RefreshBadgeNode(target, p);
            QueueBadge(target);
        }
        if ([p.delegate isKindOfClass:UICollectionViewCell.class]) break;
    }
}

static IMP originalBadgeLayout;
void YTKACERefreshVisibleBadge(id node) {
    RefreshBadgeNode(node, nil);
}
static void BadgeLayout(id node, SEL cmd) {
    ((void (*)(id, SEL))originalBadgeLayout)(node, cmd);
    RefreshBadgeNode(node, nil);
}

static void RefreshVideoText(id node, CALayer *layer) {
    id value = YTKACEElementsValue(node, @"attributedText");
    NSAttributedString *text = [value isKindOfClass:NSAttributedString.class] ? value : nil;
    if (text.length <= 32 || objc_getAssociatedObject(node, &durationTarget))
        ApplyDuration(node, layer, text.string);
    if (!text.length || ![node respondsToSelector:@selector(setAttributedText:)]) return;
    UIFont *font = [text attribute:NSFontAttributeName atIndex:0 effectiveRange:NULL];
    if (![font isKindOfClass:UIFont.class] || font.pointSize < 16) return;
    // The first title is sometimes rendered before the full metadata arrives.
    // Restrict the system-font fallback to the title row of an embedded watch.
    BOOL title = NO;
    if (layer && layer.bounds.size.width > 160 && layer.bounds.size.height <= 64) {
        CALayer *parent = layer;
        for (int depth = 0; parent && depth < 16; ++depth, parent = parent.superlayer) {
            UIView *v = [parent.delegate isKindOfClass:UIView.class] ? (UIView *)parent.delegate : nil;
            NSString *key = v.accessibilityIdentifier.lowercaseString;
            if ([key containsString:@"video_metadata"] || [key containsString:@"watch_metadata"] ||
                [key containsString:@"slim_video_title"]) { title = YES; break; }
            if ([v isKindOfClass:UICollectionViewCell.class]) break;
        }
    }
    NSAttributedString *fixed = WatchTitleFont(node, text, title);
    if (fixed != text)
        ((void (*)(id, SEL, id))objc_msgSend)(node, @selector(setAttributedText:), fixed);
}

void YTKACEUpdateVideoText(UIView *view) {
    id node = YTKACEElementsValue(view, @"asyncdisplaykit_node");
    if ([node isKindOfClass:NSClassFromString(@"ELMTextNode")]) {
        RefreshVideoText(node, view.layer);
    } else if (view.bounds.size.width <= 184 && view.bounds.size.height <= 42) {
        if ([node isKindOfClass:NSClassFromString(@"ELMImageNode")])
            RefreshThumbnailIcon(node, view.layer);
        for (UIView *child in view.subviews) {
            if ([child isKindOfClass:UILabel.class])
                ApplyDuration(child, child.layer, ((UILabel *)child).text);
            else if ([child isKindOfClass:UIImageView.class] && view.bounds.size.width <= 44)
                RefreshThumbnailIcon(child, child.layer);
        }
    }
}

// The optimistic title can precede the Elements metadata controller. Only
// inspect the wide, leading line at the top of an unscrolled watch wrapper.
static BOOL FindInitialTitle(UIView *view, UIView *wrapper, int *budget) {
    if (--*budget < 0 || view.hidden || view.alpha <= 0.01) return NO;
    if ([view isKindOfClass:UIScrollView.class]) {
        UIScrollView *scroll = (UIScrollView *)view;
        if (scroll.contentOffset.y + scroll.adjustedContentInset.top > 2) return NO;
    }
    CGRect rect = [view convertRect:view.bounds toView:wrapper];
    if (CGRectGetMinY(rect) > 32 || CGRectGetMaxY(rect) < 0 || rect.size.width < 145) return NO;
    if (rect.size.height >= 16 && rect.size.height <= 64 && CGRectGetMinY(rect) >= -1 &&
        CGRectGetMinX(rect) >= 0 && CGRectGetMinX(rect) <= 32) {
        id target = [view isKindOfClass:UILabel.class] ? (id)view : YTKACEElementsValue(view, @"asyncdisplaykit_node");
        if ([target isKindOfClass:UILabel.class] || [target isKindOfClass:NSClassFromString(@"ELMTextNode")]) {
            NSAttributedString *text = YTKACEElementsValue(target, @"attributedText");
            if ([text isKindOfClass:NSAttributedString.class] && text.length) {
                NSAttributedString *fixed = WatchTitleFont(target, text, YES);
                if (fixed != text && [target respondsToSelector:@selector(setAttributedText:)])
                    ((void (*)(id, SEL, id))objc_msgSend)(target, @selector(setAttributedText:), fixed);
                return YES;
            }
        }
    }
    for (UIView *child in view.subviews) {
        if (*budget <= 0) break;
        if (FindInitialTitle(child, wrapper, budget)) return YES;
    }
    return NO;
}

void YTKACERefreshInitialTitle(UIView *wrapper) {
    if (!wrapper.window || !YTKACEMasterEnabled()) return;
    int budget = 40;
    FindInitialTitle(wrapper, wrapper, &budget);
}

static IMP originalTextEntry, originalTextExit;
static void EnterVideoText(id node, SEL cmd) {
    ((void (*)(id, SEL))originalTextEntry)(node, cmd);
    // ASDisplayNode also supports layer-backed text without a UIView.
    if (NSThread.isMainThread) {
        id layer = YTKACEElementsValue(node, @"layer");
        if ([layer isKindOfClass:CALayer.class]) RefreshVideoText(node, layer);
    }
}

static void ExitVideoText(id node, SEL cmd) {
    if (NSThread.isMainThread && objc_getAssociatedObject(node, &badgeLinked))
        ApplyDuration(node, nil, nil);
    ((void (*)(id, SEL))originalTextExit)(node, cmd);
}

static BOOL YTKACESubtitleSeparatorCharacter(unichar character, BOOL *bullet) {
    if (character == 0x2022 || character == 0x00B7) {
        *bullet = YES;
        return YES;
    }
    return [NSCharacterSet.whitespaceCharacterSet characterIsMember:character];
}

static NSArray<NSValue *> *YTKACESubtitleSeparators(NSString *string) {
    NSMutableArray<NSValue *> *separators = [NSMutableArray array];
    NSUInteger length = string.length;
    for (NSUInteger index = 0; index < length;) {
        BOOL bullet = NO;
        NSUInteger start = index;
        while (index < length &&
               YTKACESubtitleSeparatorCharacter([string characterAtIndex:index], &bullet)) {
            index++;
        }
        if (index == start) {
            index++;
            continue;
        }
        if (index - start >= 2 || bullet) {
            [separators addObject:[NSValue valueWithRange:NSMakeRange(start, index - start)]];
        }
    }
    return separators;
}

static BOOL YTKACEIsProductCount(NSString *segment) {
    NSString *text = [segment lowercaseString];
    if (text.length == 0 ||
        ![NSCharacterSet.decimalDigitCharacterSet characterIsMember:[text characterAtIndex:0]] ||
        !YTKACEProductTokenHasBareProduct(text)) {
        return NO;
    }
    NSArray<NSString *> *words = [text componentsSeparatedByCharactersInSet:
        NSCharacterSet.whitespaceCharacterSet];
    return words.count <= 2;
}

NSAttributedString *YTKACESubtitleWithoutProductCount(id node, NSAttributedString *text) {
    if (![text isKindOfClass:NSAttributedString.class] || text.length == 0 ||
        [text.string rangeOfString:@"product"
                           options:NSCaseInsensitiveSearch].location == NSNotFound ||
        !YTKACEFeatureEnabled(@"YTKACE.Preference.Overlay.ProductsHidden")) {
        return text;
    }
    NSString *string = text.string;
    NSArray<NSValue *> *separators = YTKACESubtitleSeparators(string);
    NSMutableArray<NSValue *> *pieces = [NSMutableArray array];
    NSMutableIndexSet *counts = [NSMutableIndexSet indexSet];
    NSMutableIndexSet *gaps = [NSMutableIndexSet indexSet];
    NSUInteger start = 0;
    for (NSUInteger slot = 0; slot <= separators.count; slot++) {
        NSRange separator = slot < separators.count ? separators[slot].rangeValue
                                                    : NSMakeRange(string.length, 0);
        NSRange segment = NSMakeRange(start, separator.location - start);
        if (segment.length != 0) {
            if (YTKACEIsProductCount([string substringWithRange:segment])) {
                [counts addIndex:pieces.count];
            }
            [pieces addObject:[NSValue valueWithRange:segment]];
        }
        if (separator.length != 0) {
            [gaps addIndex:pieces.count];
            [pieces addObject:[NSValue valueWithRange:separator]];
        }
        start = NSMaxRange(separator);
    }
    if (counts.count == 0 || ![YTKACEElementsTemplateURI(node) hasPrefix:@"video_subtitle.eml"]) return text;

    NSMutableAttributedString *filtered = [NSMutableAttributedString new];
    BOOL leading = separators.count != 0 && separators.firstObject.rangeValue.location == 0;
    BOOL kept = NO;
    NSRange pending = NSMakeRange(NSNotFound, 0);
    for (NSUInteger index = 0; index < pieces.count; index++) {
        NSRange range = pieces[index].rangeValue;
        if ([gaps containsIndex:index]) {
            pending = range;
            continue;
        }
        if ([counts containsIndex:index]) continue;
        if (pending.location != NSNotFound && (kept || leading)) {
            [filtered appendAttributedString:[text attributedSubstringFromRange:pending]];
        }
        [filtered appendAttributedString:[text attributedSubstringFromRange:range]];
        kept = YES;
        pending = NSMakeRange(NSNotFound, 0);
    }
    BOOL trailing = separators.count != 0 &&
        NSMaxRange(separators.lastObject.rangeValue) == string.length;
    if (trailing && pending.location != NSNotFound && (kept || leading)) {
        [filtered appendAttributedString:[text attributedSubstringFromRange:pending]];
    }
    return filtered;
}

static IMP OriginalTextNodeSetNodeController;

static void YTKACETextNodeSetNodeController(id receiver, SEL selector, id controller) {
    if (OriginalTextNodeSetNodeController != NULL) {
        ((void (*)(id, SEL, id))OriginalTextNodeSetNodeController)(receiver, selector,
                                                                   controller);
    }
    NSAttributedString *text = YTKACEElementsValue(receiver, @"attributedText");
    NSAttributedString *filtered = YTKACEWatchTitleWithSystemFont(receiver,
        YTKACESubtitleWithoutProductCount(receiver, text));
    if (filtered != text) {
        ((void (*)(id, SEL, id))objc_msgSend)(
            receiver, NSSelectorFromString(@"setAttributedText:"), filtered);
    }
}

BOOL YTKACEViewIsInsidePlayerOverlay(UIView *view) {
    NSUInteger depth = 0;
    for (UIView *node = view; node != nil && depth < 12;
         node = node.superview, depth++) {
        NSString *className = NSStringFromClass(node.class);
        if ([className isEqualToString:@"YTMainAppVideoPlayerOverlayView"] ||
            [className isEqualToString:@"YTMainAppControlsOverlayView"]) {
            return YES;
        }
    }
    return NO;
}

void YTKACEHideProductSubtree(UIView *root) {
    if (root == nil || !YTKACEViewIsInsidePlayerOverlay(root)) return;
    YTKACESweepProductViews(root, YES);
}

void YTKACEApplyPlayerChips(UIView *view);

static void YTKACEVideoOverlayLayout(UIView *receiver, SEL selector) {
    if (OriginalVideoOverlayLayout != NULL) {
        ((void (*)(id, SEL))OriginalVideoOverlayLayout)(receiver, selector);
    }
    YTKACEApplyPlayerChips(receiver);
    YTKACELayoutPlayerBackdrop(receiver);
    auto options = layout_work::settings<ReadOverlayOptions>();
    YTKACEApplyOverlaySelectors(receiver, options);
    YTKACEApplyProductVisibility(receiver);
    if (options.dimmingRemoved) {
        for (UIView *subview in receiver.subviews) {
            if (YTKACEIsDarkOverlayView(subview)) {
                YTKACESetOverlayHidden(subview, YES);
            }
        }
    }
}

static void YTKACEDidUpdatePlayerOverlayContent(id receiver, SEL selector,
                                                 id provider, id overlay) {
    YTKACEForwardProductOverlay(receiver, selector, provider, overlay,
                                 OriginalDidUpdatePlayerOverlayContent);
}

static BOOL YTKACEHasProductsInVideoOverlay(id receiver, SEL selector) {
    if (YTKACEFeatureEnabled(@"YTKACE.Preference.Overlay.ProductsHidden")) return NO;
    return OriginalHasProductsInVideoOverlay != NULL &&
        ((BOOL (*)(id, SEL))OriginalHasProductsInVideoOverlay)(receiver, selector);
}

static id YTKACEProductsInVideoOverlay(id receiver, SEL selector) {
    if (YTKACEFeatureEnabled(@"YTKACE.Preference.Overlay.ProductsHidden")) return nil;
    return OriginalProductsInVideoOverlay == NULL ? nil :
        ((id (*)(id, SEL))OriginalProductsInVideoOverlay)(receiver, selector);
}

static void YTKACETimelyShelfDidInsert(id receiver, SEL selector,
                                         id provider, id overlay) {
    YTKACEForwardProductOverlay(receiver, selector, provider, overlay,
                                 OriginalTimelyShelfDidInsert);
}

static void YTKACETimelyShelfDidUpdate(id receiver, SEL selector,
                                        id provider, id overlay) {
    YTKACEForwardProductOverlay(receiver, selector, provider, overlay,
                                 OriginalTimelyShelfDidUpdate);
}

static void YTKACEUpdateTimelyShelfOverlay(id receiver, SEL selector,
                                            id overlay) {
    if (YTKACEShouldDropProductOverlay(overlay)) {
        return;
    }
    if (OriginalUpdateTimelyShelfOverlay != NULL) {
        ((void (*)(id, SEL, id))OriginalUpdateTimelyShelfOverlay)(
            receiver, selector, overlay);
    }
}

static BOOL YTKACETimelyShelfOverlayIsProduct(id overlay) {
    if (overlay == nil) return NO;
    id renderer = YTKACETimelyShelfElementsRenderer(overlay);
    if (renderer == nil) return YTKACEProductOverlayMatches(overlay);
    NSNumber *cached =
        objc_getAssociatedObject(renderer, YTKACETimelyShelfProductAssociation);
    if (cached == nil) {
        cached = @(YTKACEProductOverlayMatches(overlay));
        objc_setAssociatedObject(renderer, YTKACETimelyShelfProductAssociation,
                                 cached, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    return cached.boolValue;
}

static BOOL YTKACETimelyShelfShowsProduct(id manager) {
    if (manager == nil) return NO;
    id active =
        YTKACEProductOverlayModelValue(manager, @"activeTimelyShelfOverlay");
    if (active != nil) return YTKACETimelyShelfOverlayIsProduct(active);
    if (YTKACEProductOverlayBoolValue(manager,
                                      @"isIosMultipleTimelyShelvesEnabled")) {
        return NO;
    }
    NSDictionary *shelves =
        YTKACEProductOverlayModelValue(manager, @"timelyShelfDictionary");
    if (![shelves isKindOfClass:NSDictionary.class]) return NO;
    for (id overlay in shelves.allValues) {
        if (YTKACETimelyShelfOverlayIsProduct(overlay)) return YES;
    }
    return NO;
}

static id YTKACETimelyShelfManagerForOwner(id owner) {
    SEL managerSelector = NSSelectorFromString(@"timelyShelfStateManager");
    if (![owner respondsToSelector:managerSelector] &&
        [owner respondsToSelector:@selector(delegate)]) {
        owner = ((id (*)(id, SEL))objc_msgSend)(owner, @selector(delegate));
    }
    if (![owner respondsToSelector:managerSelector]) return nil;
    return ((id (*)(id, SEL))objc_msgSend)(owner, managerSelector);
}

static void YTKACEUpdateTimelyShelfStateWith(id receiver, SEL selector,
                                              NSInteger state) {
    if (state != YTKACETimelyShelfStateHidden &&
        YTKACEFeatureEnabled(@"YTKACE.Preference.Overlay.ProductsHidden") &&
        YTKACETimelyShelfShowsProduct(receiver)) {
        state = YTKACETimelyShelfStateHidden;
    }
    if (OriginalUpdateTimelyShelfStateWith != NULL) {
        ((void (*)(id, SEL, NSInteger))OriginalUpdateTimelyShelfStateWith)(
            receiver, selector, state);
    }
}

static void YTKACETimelyShelfFrame(id receiver, SEL selector,
                                    id shelf, CGRect overlayBounds) {
    if (YTKACEFeatureEnabled(@"YTKACE.Preference.Overlay.ProductsHidden") &&
        YTKACETimelyShelfOverlayIsProduct(shelf)) {
        id view = YTKACEProductOverlayModelValue(shelf, @"overlayView");
        if ([view isKindOfClass:UIView.class]) {
            UIView *shelfView = (UIView *)view;
            YTKACEProductHiddenCounted(shelfView, YES);
            YTKACEProductSetHidden(shelfView, YES);
            shelfView.frame = CGRectZero;
        }
        return;
    }
    if (OriginalTimelyShelfFrame != NULL) {
        ((void (*)(id, SEL, id, CGRect))OriginalTimelyShelfFrame)(
            receiver, selector, shelf, overlayBounds);
    }
}

static CGFloat YTKACETimelyShelfHeightHook(id receiver, SEL selector) {
    if (YTKACEFeatureEnabled(@"YTKACE.Preference.Overlay.ProductsHidden") &&
        YTKACETimelyShelfShowsProduct(
            YTKACETimelyShelfManagerForOwner(receiver))) {
        return 0.0;
    }
    static Class barClass;
    static Class inputClass;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        barClass = NSClassFromString(@"YTPlayerBarController");
        inputClass = NSClassFromString(@"YTPlayerBarLayoutInput");
    });
    IMP original = OriginalTimelyShelfHeightVC;
    if (barClass != Nil && [receiver isKindOfClass:barClass]) {
        original = OriginalTimelyShelfHeightBar;
    } else if (inputClass != Nil && [receiver isKindOfClass:inputClass]) {
        original = OriginalTimelyShelfHeightInput;
    }
    return original == NULL ? 0.0 :
        ((CGFloat (*)(id, SEL))original)(receiver, selector);
}

static BOOL YTKACEShouldHidePreviousButton(id receiver, SEL selector) {
    if (YTKACEFeatureEnabled(@"YTKACE.Preference.Overlay.PreviousNextHidden")) return YES;
    // seeking works without a previous video
    if (YTKACEPreviousNextSeekSeconds() > 0) return NO;
    return OriginalShouldHidePreviousButton == NULL
        ? NO
        : ((BOOL (*)(id, SEL))OriginalShouldHidePreviousButton)(
            receiver, selector);
}

static BOOL YTKACEShouldHideNextButton(id receiver, SEL selector) {
    if (YTKACEFeatureEnabled(@"YTKACE.Preference.Overlay.PreviousNextHidden")) return YES;
    if (YTKACEPreviousNextSeekSeconds() > 0) return NO;
    return OriginalShouldHideNextButton == NULL
        ? NO
        : ((BOOL (*)(id, SEL))OriginalShouldHideNextButton)(
            receiver, selector);
}

static void YTKACESetPreviousButtonEnabled(id receiver, SEL selector, BOOL enabled) {
    ((void (*)(id, SEL, BOOL))OriginalSetPreviousButtonEnabled)(
        receiver, selector, enabled || YTKACEPreviousNextSeekSeconds() > 0);
    YTKACEApplyPreviousNextVisibility(
        receiver,
        YTKACEFeatureEnabled(@"YTKACE.Preference.Overlay.PreviousNextHidden"));
}

static void YTKACESetNextButtonEnabled(id receiver, SEL selector, BOOL enabled) {
    ((void (*)(id, SEL, BOOL))OriginalSetNextButtonEnabled)(
        receiver, selector, enabled || YTKACEPreviousNextSeekSeconds() > 0);
    YTKACEApplyPreviousNextVisibility(
        receiver,
        YTKACEFeatureEnabled(@"YTKACE.Preference.Overlay.PreviousNextHidden"));
}

static BOOL YTKACEPlayerBarShouldShow(id receiver, SEL selector, id controller) {
    if (YTKACEFeatureEnabled(@"YTKACE.Preference.Overlay.ProgressAlwaysVisible")) {
        return YES;
    }
    return ((BOOL (*)(id, SEL, id))OriginalPlayerBarShouldShow)(receiver, selector, controller);
}

static BOOL YTKACEAutonavFlag(id object, NSString *name) {
    SEL selector = NSSelectorFromString(name);
    return [object respondsToSelector:selector] && ((BOOL (*)(id, SEL))objc_msgSend)(object, selector);
}

static void YTKACEAutonavShowEndscreen(id receiver, SEL selector) {
    if (!YTKACEFeatureEnabled(@"YTKACE.Preference.Overlay.AutoplayPromptHidden")) {
        if (OriginalAutonavShowEndscreen != NULL) {
            ((void (*)(id, SEL))OriginalAutonavShowEndscreen)(receiver, selector);
        }
        return;
    }
    SEL delegateGetter = NSSelectorFromString(@"endscreenDelegate");
    id delegate = [receiver respondsToSelector:delegateGetter] ?
        ((id (*)(id, SEL))objc_msgSend)(receiver, delegateGetter) : nil;
    SEL play = NSSelectorFromString(@"playAutonav");
    if ((YTKACEAutonavFlag(receiver, @"shouldAutonavInBackground") ||
         YTKACEAutonavFlag(receiver, @"shouldStartCountdown")) &&
        !YTKACEAutonavFlag(delegate, @"isVideoInSingleLoop") &&
        [receiver respondsToSelector:play]) {
        ((void (*)(id, SEL))objc_msgSend)(receiver, play);
    }
}

static void YTKACEApplyWatermarkNode(id node) {
    BOOL hide = YTKACEFeatureEnabled(@"YTKACE.Preference.Overlay.WatermarkHidden");
    if (!hide && objc_getAssociatedObject(node, YTKACEWatermarkNodeAssociation) == nil) return;
    objc_setAssociatedObject(node, YTKACEWatermarkNodeAssociation, hide ? @YES : nil,
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    ((void (*)(id, SEL, BOOL))objc_msgSend)(node, NSSelectorFromString(@"setHidden:"), hide);
}

static void YTKACEWatermarkNodeApply(id receiver, SEL selector) {
    if (OriginalWatermarkNodeApply != NULL) {
        ((void (*)(id, SEL))OriginalWatermarkNodeApply)(receiver, selector);
    }
    SEL getter = NSSelectorFromString(@"accessibilityIdentifier");
    if (![receiver respondsToSelector:getter] ||
        ![receiver respondsToSelector:NSSelectorFromString(@"setHidden:")]) {
        return;
    }
    id identifier = ((id (*)(id, SEL))objc_msgSend)(receiver, getter);
    if (![identifier isKindOfClass:NSString.class]) return;
    if ([identifier hasPrefix:@"id.comment_image_attachment"]) {
        YTKACEPrepareCommentImage(receiver);
        return;
    }
    if (![identifier isEqualToString:@"watermark_image"]) return;
    if (NSThread.isMainThread) {
        YTKACEApplyWatermarkNode(receiver);
        return;
    }
    __weak id weakNode = receiver;
    dispatch_async(dispatch_get_main_queue(), ^{
        id node = weakNode;
        if (node != nil) YTKACEApplyWatermarkNode(node);
    });
}

static NSString *const YTKACEFullscreenActionsKey =
    @"YTKACE.Preference.Overlay.FullscreenActionsHidden";

static CGFloat const YTKACEFullscreenActionsReservedHeight = 34.0;

static IMP OriginalFullscreenActionsLayout;
static IMP OriginalFullscreenEngagementLayout;
static IMP OriginalFullscreenActionBarHeight;
static IMP OriginalFullscreenActionsSizeThatFits;
static void YTKACEApplyHidden(UIView *view, NSString *key) {
    const BOOL hidden = YTKACEFeatureEnabled(key);
    if (view.hidden != hidden) view.hidden = hidden;
}

// Fullscreen bar (under the progress bar): a pill of buttons on the left and
// More videos on the right, both built from Elements nodes. Hidden buttons are
// collapsed to zero width so the pill shrinks to the ones left.
typedef struct { NSInteger unit; CGFloat value; } YTKACEDimension;
static const void *YTKACEFullscreenCollapsedKey = &YTKACEFullscreenCollapsedKey;
static const void *YTKACEFullscreenWidthsKey = &YTKACEFullscreenWidthsKey;

static id YTKACEFullscreenGet(id object, NSString *name) {
    SEL selector = NSSelectorFromString(name);
    return object != nil && [object respondsToSelector:selector]
        ? ((id (*)(id, SEL))objc_msgSend)(object, selector) : nil;
}

static void YTKACEFullscreenRelayout(id node) {
    for (id current = node; current != nil; current = YTKACEFullscreenGet(current, @"supernode")) {
        SEL invalidate = NSSelectorFromString(@"invalidateCalculatedLayout");
        if ([current respondsToSelector:invalidate]) ((void (*)(id, SEL))objc_msgSend)(current, invalidate);
        SEL needs = NSSelectorFromString(@"setNeedsLayout");
        if ([current respondsToSelector:needs]) ((void (*)(id, SEL))objc_msgSend)(current, needs);
    }
}

static BOOL YTKACEFullscreenCollapse(id node, BOOL collapse) {
    if (node == nil) return NO;
    if ([objc_getAssociatedObject(node, YTKACEFullscreenCollapsedKey) boolValue] == collapse) return NO;
    id style = YTKACEFullscreenGet(node, @"style");
    NSArray<NSString *> *names = @[@"width", @"minWidth", @"maxWidth"];
    if (collapse) {
        NSMutableArray *saved = [NSMutableArray array];
        for (NSString *name in names) {
            SEL getter = NSSelectorFromString(name);
            YTKACEDimension value = {0, 0};
            if ([style respondsToSelector:getter]) {
                value = ((YTKACEDimension (*)(id, SEL))objc_msgSend)(style, getter);
            }
            [saved addObject:[NSValue valueWithBytes:&value objCType:@encode(YTKACEDimension)]];
        }
        objc_setAssociatedObject(node, YTKACEFullscreenWidthsKey, saved, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    NSArray<NSValue *> *saved = objc_getAssociatedObject(node, YTKACEFullscreenWidthsKey);
    for (NSUInteger index = 0; index < names.count; index++) {
        NSString *name = names[index];
        SEL setter = NSSelectorFromString([NSString stringWithFormat:@"set%@%@:",
            [name substringToIndex:1].uppercaseString, [name substringFromIndex:1]]);
        if (![style respondsToSelector:setter]) continue;
        YTKACEDimension value = {1, 1};
        if (!collapse) {
            value = (YTKACEDimension){0, 0};
            if (index < saved.count) [saved[index] getValue:&value];
        }
        ((void (*)(id, SEL, YTKACEDimension))objc_msgSend)(style, setter, value);
    }
    SEL hidden = NSSelectorFromString(@"setHidden:");
    if ([node respondsToSelector:hidden]) ((void (*)(id, SEL, BOOL))objc_msgSend)(node, hidden, collapse);
    objc_setAssociatedObject(node, YTKACEFullscreenCollapsedKey, @(collapse), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return YES;
}

static NSString *YTKACEFullscreenID(id node) {
    id value = YTKACEFullscreenGet(node, @"accessibilityIdentifier");
    return [value isKindOfClass:NSString.class] ? value : @"";
}

static NSArray *YTKACEFullscreenChildren(id node) {
    NSArray *children = YTKACEFullscreenGet(node, @"yogaChildren");
    return [children isKindOfClass:NSArray.class] ? children : @[];
}

// The bar's nodes:
//   root > wrapper > [pill, spacer, More videos]
//   pill > [glass, wrapper > like, wrapper > dislike, ..., wrapper > ⋯]
// Wrappers have no size of their own; each button is the one node inside.
static id YTKACEFullscreenButton(id slot) {
    if (YTKACEFullscreenID(slot).length != 0) return slot;
    for (id child in YTKACEFullscreenChildren(slot)) {
        if (YTKACEFullscreenID(child).length != 0) return child;
    }
    return nil;
}

static BOOL YTKACEFullscreenIsPill(id group) {
    for (id slot in YTKACEFullscreenChildren(group)) {
        if ([YTKACEFullscreenID(YTKACEFullscreenButton(slot)) isEqualToString:@"id.video.like.button"]) return YES;
    }
    return NO;
}

// Some bars have no Like button (iPad, some videos: just ⋯ and chat). Then the pill is the
// first group holding any of YouTube's bar buttons.
static BOOL YTKACEFullscreenHasBarButton(id group) {
    static NSSet<NSString *> *ids;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        ids = [NSSet setWithArray:@[@"id.video.like.button", @"id.video.dislike.button", @"id.video.add_to.button",
                                    @"id.video.share.button", @"id.player.chat.toggle.button", @"id.elements.button"]];
    });
    for (id slot in YTKACEFullscreenChildren(group)) {
        NSString *identifier = YTKACEFullscreenID(YTKACEFullscreenButton(slot));
        if (identifier != nil && [ids containsObject:identifier]) return YES;
    }
    return NO;
}

static const void *YTKACEFullscreenNameKey = &YTKACEFullscreenNameKey;

// YTKACE's buttons in the fullscreen zone, as [{id, width}] in their own
// order. Each gets a gap of that width in YouTube's pill, placed by the saved
// order (which names YouTube's buttons and ours), and OverlayButtonHost lays
// the button over it. The gap is a margin on the YouTube button next to it.
// Extra nodes in the pill never become real subnodes, and Texture crashes
// when it later inserts a button at a position counted with them.
NSArray<NSDictionary *> *YTKACEFullscreenGroups = nil;

typedef struct {
    YTKACEDimension top, left, bottom, right, start, end, horizontal, vertical, all;
} YTKACEEdgeInsets;

static const void *YTKACEFullscreenMarginKey = &YTKACEFullscreenMarginKey;
static const void *YTKACEFullscreenGapKey = &YTKACEFullscreenGapKey;
static __weak id YTKACEFullscreenLivePill;
// group id -> {slot, offset, width, gap, after}
static NSDictionary<NSString *, NSDictionary *> *YTKACEFullscreenAnchors;

// Finds element's spot in a layout tree, relative to the tree's node.
static BOOL YTKACEFindInLayout(id layout, id element, CGPoint origin, int depth, CGRect *frame) {
    if (layout == nil || depth > 6) return NO;
    for (id sublayout in YTKACEFullscreenGet(layout, @"sublayouts")) {
        CGPoint position = ((CGPoint (*)(id, SEL))objc_msgSend)(sublayout, NSSelectorFromString(@"position"));
        CGSize size = ((CGSize (*)(id, SEL))objc_msgSend)(sublayout, NSSelectorFromString(@"size"));
        CGPoint at = CGPointMake(origin.x + (isfinite(position.x) ? position.x : 0.0),
                                 origin.y + (isfinite(position.y) ? position.y : 0.0));
        if (YTKACEFullscreenGet(sublayout, @"layoutElement") == element) {
            *frame = (CGRect){at, size};
            return YES;
        }
        if (YTKACEFindInLayout(sublayout, element, at, depth + 1, frame)) return YES;
    }
    return NO;
}

// Where the gap for one of our buttons is, in view's coordinates. It comes
// from the spot of the YouTube button it sits beside in the pill's last layout.
BOOL YTKACEFullscreenGroupFrame(NSString *group, UIView *view, CGRect *frame) {
    NSDictionary *anchor = YTKACEFullscreenAnchors[group];
    id pill = YTKACEFullscreenLivePill;
    id slot = anchor[@"slot"];
    if (slot == nil || pill == nil || view == nil) return NO;
    SEL loaded = NSSelectorFromString(@"isNodeLoaded");
    if (![pill respondsToSelector:loaded] || !((BOOL (*)(id, SEL))objc_msgSend)(pill, loaded)) return NO;
    CALayer *layer = YTKACEFullscreenGet(pill, @"layer");
    if (![layer isKindOfClass:CALayer.class]) return NO;
    BOOL inside = NO;
    for (CALayer *current = layer; current != nil; current = current.superlayer) {
        if (current == view.layer) { inside = YES; break; }
    }
    id layout = YTKACEFullscreenGet(pill, @"calculatedLayout");
    CGRect local;
    if (!inside || !YTKACEFindInLayout(layout, slot, CGPointZero, 0, &local)) return NO;
    const CGFloat width = [anchor[@"width"] doubleValue];
    const CGFloat offset = [anchor[@"offset"] doubleValue];
    if (width < 1.0) return NO;
    const CGFloat x = [anchor[@"after"] boolValue] ? CGRectGetMaxX(local) + offset
                                                  : CGRectGetMinX(local) - [anchor[@"gap"] doubleValue] + offset;
    CGFloat midY = CGRectGetMidY(local);
    if (CGRectGetHeight(local) < 1.0 && layout != nil) {
        midY = ((CGSize (*)(id, SEL))objc_msgSend)(layout, NSSelectorFromString(@"size")).height / 2.0;
    }
    *frame = [layer convertRect:CGRectMake(x, midY - 24.0, width, 48.0) toLayer:view.layer];
    return YES;
}

// Adds our gap to the margin YouTube gave the button. Yoga uses start/end
// over left/right when they're set. Returns YES when it changed.
static BOOL YTKACESetSlotGap(id slot, CGFloat before, CGFloat after) {
    NSValue *applied = objc_getAssociatedObject(slot, YTKACEFullscreenGapKey);
    if (CGSizeEqualToSize(applied != nil ? applied.CGSizeValue : CGSizeZero, CGSizeMake(before, after))) return NO;
    id style = YTKACEFullscreenGet(slot, @"style");
    SEL getter = NSSelectorFromString(@"margin");
    SEL setter = NSSelectorFromString(@"setMargin:");
    if (![style respondsToSelector:getter] || ![style respondsToSelector:setter]) return NO;
    YTKACEEdgeInsets margin;
    NSValue *saved = objc_getAssociatedObject(slot, YTKACEFullscreenMarginKey);
    if (saved == nil) {
        margin = ((YTKACEEdgeInsets (*)(id, SEL))objc_msgSend)(style, getter);
        objc_setAssociatedObject(slot, YTKACEFullscreenMarginKey,
                                 [NSValue valueWithBytes:&margin objCType:@encode(YTKACEEdgeInsets)],
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    } else {
        [saved getValue:&margin];
    }
    YTKACEDimension *leading = margin.start.unit != 0 ? &margin.start : &margin.left;
    YTKACEDimension *trailing = margin.end.unit != 0 ? &margin.end : &margin.right;
    if (before > 0.0) *leading = (YTKACEDimension){1, (leading->unit == 1 ? leading->value : 0.0) + before};
    if (after > 0.0) *trailing = (YTKACEDimension){1, (trailing->unit == 1 ? trailing->value : 0.0) + after};
    ((void (*)(id, SEL, YTKACEEdgeInsets))objc_msgSend)(style, setter, margin);
    objc_setAssociatedObject(slot, YTKACEFullscreenGapKey, [NSValue valueWithCGSize:CGSizeMake(before, after)],
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return YES;
}

// Puts YouTube's buttons in the saved order and gives ours their gaps. Buttons
// the order doesn't name keep their place after the named ones; ours not named
// go last. The reorder is done after the current layout pass. Returns YES when
// a gap changed.
static BOOL YTKACEOrderFullscreenPill(id pill, NSArray *slots, NSArray<NSString *> *keys) {
    NSArray *children = YTKACEFullscreenChildren(pill);
    NSArray *order = YTKACEPreferenceObject(@"YTKACE.Preference.Fullscreen.Order");
    if (![order isKindOfClass:NSArray.class]) order = @[];
    NSMutableDictionary<NSString *, NSNumber *> *widths = [NSMutableDictionary dictionary];
    for (NSDictionary *group in YTKACEFullscreenGroups) {
        NSString *identifier = group[@"id"];
        if (identifier.length != 0 && [group[@"width"] doubleValue] > 0.0) widths[identifier] = group[@"width"];
    }
    NSMutableArray *sequence = [NSMutableArray array];
    for (id name in order) {
        if (![name isKindOfClass:NSString.class]) continue;
        id item = widths[name] != nil ? name : nil;
        if (item == nil && slots.count == keys.count) {
            NSUInteger index = [keys indexOfObject:name];
            if (index != NSNotFound) item = slots[index];
        }
        if (item != nil && ![sequence containsObject:item]) [sequence addObject:item];
    }
    // YouTube buttons the saved order doesn't name (e.g. live chat replay) go just before ⋯,
    // which YouTube always keeps last, instead of after it.
    NSUInteger overflowIndex = slots.count == keys.count ? [keys indexOfObject:@"Overflow"] : NSNotFound;
    id overflowSlot = overflowIndex != NSNotFound ? slots[overflowIndex] : nil;
    for (id slot in slots) {
        if ([sequence containsObject:slot]) continue;
        NSUInteger at = overflowSlot != nil ? [sequence indexOfObject:overflowSlot] : NSNotFound;
        if (at != NSNotFound) [sequence insertObject:slot atIndex:at];
        else [sequence addObject:slot];
    }
    for (NSDictionary *group in YTKACEFullscreenGroups) {
        NSString *identifier = group[@"id"];
        if (widths[identifier] != nil && ![sequence containsObject:identifier]) [sequence addObject:identifier];
    }
    // Our groups run up to the next YouTube button, or after the last one.
    NSMutableDictionary<NSString *, NSDictionary *> *anchors = [NSMutableDictionary dictionary];
    NSMapTable *before = [NSMapTable strongToStrongObjectsMapTable];
    NSMutableArray *sorted = [NSMutableArray array];
    NSMutableArray<NSDictionary *> *pending = [NSMutableArray array];
    CGFloat run = 0.0;
    for (id item in sequence) {
        if ([item isKindOfClass:NSString.class]) {
            [pending addObject:@{@"id": item, @"offset": @(run)}];
            run += widths[item].doubleValue;
            continue;
        }
        for (NSDictionary *entry in pending) {
            anchors[entry[@"id"]] = @{@"slot": item, @"offset": entry[@"offset"], @"width": widths[entry[@"id"]],
                                      @"gap": @(run), @"after": @NO};
        }
        if (run > 0.0) [before setObject:@(run) forKey:item];
        [pending removeAllObjects];
        run = 0.0;
        [sorted addObject:item];
    }
    id last = sorted.lastObject;
    if (last != nil) {
        for (NSDictionary *entry in pending) {
            anchors[entry[@"id"]] = @{@"slot": last, @"offset": entry[@"offset"], @"width": widths[entry[@"id"]],
                                      @"gap": @(run), @"after": @YES};
        }
    }
    BOOL changed = NO;
    for (id slot in slots) {
        changed |= YTKACESetSlotGap(slot, [[before objectForKey:slot] doubleValue],
                                    slot == last && pending.count != 0 ? run : 0.0);
    }
    YTKACEFullscreenAnchors = anchors;

    // Everything else (the glass) keeps its side of the buttons.
    NSMutableArray *leading = [NSMutableArray array];
    NSMutableArray *trailing = [NSMutableArray array];
    BOOL seen = NO;
    for (id child in children) {
        if ([slots containsObject:child]) seen = YES;
        else [seen ? trailing : leading addObject:child];
    }
    NSMutableArray *next = [leading mutableCopy];
    [next addObjectsFromArray:sorted];
    [next addObjectsFromArray:trailing];
    if ([next isEqualToArray:children]) return changed;
    __weak id weakPill = pill;
    dispatch_async(dispatch_get_main_queue(), ^{
        id strongPill = weakPill;
        if (![YTKACEFullscreenChildren(strongPill) isEqualToArray:children]) return;
        SEL set = NSSelectorFromString(@"setYogaChildren:");
        if (![strongPill respondsToSelector:set]) return;
        @try {
            ((void (*)(id, SEL, id))objc_msgSend)(strongPill, set, next);
        } @catch (NSException *exception) {
            YTKACEDebugLog(@"fsbar", @"reorder threw %@", exception.reason);
            return;
        }
        YTKACEFullscreenRelayout(strongPill);
    });
    return changed;
}

static void YTKACEApplyFullscreenBar(UIView *bar) {
    id root = nil;
    for (UIView *subview in bar.subviews) {
        root = YTKACEFullscreenGet(subview, @"keepalive_node");
        if (root != nil) break;
    }
    // Step through single-child wrappers to the row of groups.
    NSArray *groups = YTKACEFullscreenChildren(root);
    for (NSUInteger step = 0; groups.count == 1 && step < 3; step++) {
        groups = YTKACEFullscreenChildren(groups.firstObject);
    }
    id pill = nil;
    for (id group in groups) {
        if (YTKACEFullscreenIsPill(group)) pill = group;
    }
    NSArray<NSString *> *modelNames = YTKACEFullscreenBarNames();
    for (id group in groups) {
        if (pill != nil) break;
        if (YTKACEFullscreenHasBarButton(group)) pill = group;
    }
    BOOL changed = NO;
    BOOL hideMore = YTKACEFeatureEnabled(@"YTKACE.Preference.Overlay.MoreVideosHidden");
    static char groupKey;
    id chat = nil, candidate = nil;
    NSUInteger candidates = 0;
    BOOL leadingButtons = NO;
    for (id group in groups) {
        BOOL hasButton = NO;
        for (id slot in YTKACEFullscreenChildren(group)) {
            id button = YTKACEFullscreenButton(slot);
            if (!button) continue;
            hasButton = YES;
            if ([YTKACEFullscreenID(button) isEqualToString:@"id.player.chat.toggle.button"]) chat = group;
        }
        if (group == groups.firstObject) { leadingButtons = hasButton; continue; }
        if (hasButton) continue;
        CGFloat width = 0;
        if ([group respondsToSelector:@selector(frame)]) width = CGRectGetWidth([(UIView *)group frame]);
        if (!(width > 0) && [group respondsToSelector:NSSelectorFromString(@"isNodeLoaded")] &&
            ((BOOL (*)(id, SEL))objc_msgSend)(group, NSSelectorFromString(@"isNodeLoaded"))) {
            UIView *loaded = YTKACEFullscreenGet(group, @"view");
            if ([loaded isKindOfClass:UIView.class]) width = CGRectGetWidth(loaded.bounds);
        }
        if (width > 0 || objc_getAssociatedObject(group, &groupKey)) { candidate = group; candidates++; }
    }
    BOOL afterPill = NO;
    for (id group in groups) {
        BOOL target = pill ? afterPill : chat ? group != chat : leadingButtons && candidates == 1 && group == candidate;
        if (hideMore && target) {
            changed |= YTKACEFullscreenCollapse(group, YES);
            objc_setAssociatedObject(group, &groupKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        } else if (objc_getAssociatedObject(group, &groupKey)) {
            changed |= YTKACEFullscreenCollapse(group, NO);
            objc_setAssociatedObject(group, &groupKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        if (group == pill) afterPill = YES;
    }
    if (!pill) {
        YTKACEFullscreenLivePill = nil;
        YTKACEFullscreenAnchors = nil;
        if (changed) YTKACEFullscreenRelayout(root);
        return;
    }
    NSMutableArray *buttons = [NSMutableArray array];
    NSMutableArray *slots = [NSMutableArray array];
    for (id slot in YTKACEFullscreenChildren(pill)) {
        id button = YTKACEFullscreenButton(slot);
        if (button == nil) continue;
        [buttons addObject:button];
        [slots addObject:slot];
    }
    // Comments, Ask and ⋯ share an id; in YouTube's order Comments follows
    // dislike and ⋯ is last. Each button is named the first time it's seen,
    // before any reordering, and keeps that name.
    NSUInteger last = NSNotFound;
    for (NSUInteger index = 0; index < buttons.count; index++) {
        if ([YTKACEFullscreenID(buttons[index]) isEqualToString:@"id.elements.button"]) last = index;
    }
    // When the response's bar was read, the shared-id buttons are named in
    // the order it listed them; that also works when Dislike isn't there.
    NSMutableArray<NSString *> *elementNames = [NSMutableArray array];
    for (NSString *name in modelNames ?: @[]) {
        if (![@[@"Like", @"Dislike", @"Save", @"Share", @"LiveChat"] containsObject:name]) {
            [elementNames addObject:[name isEqualToString:@"?"] ? @"" : name];
        }
    }
    NSUInteger elementCount = 0;
    for (id button in buttons) {
        if ([YTKACEFullscreenID(button) isEqualToString:@"id.elements.button"]) elementCount++;
    }
    if (elementNames.count != elementCount) [elementNames removeAllObjects];
    NSUInteger elementIndex = 0;
    BOOL afterDislike = NO;
    NSUInteger shown = 0;
    NSMutableArray<NSString *> *keys = [NSMutableArray array];
    for (NSUInteger index = 0; index < buttons.count; index++) {
        id button = buttons[index];
        NSString *identifier = YTKACEFullscreenID(button);
        NSString *key = objc_getAssociatedObject(button, YTKACEFullscreenNameKey);
        if (key == nil) {
            if ([identifier isEqualToString:@"id.video.like.button"]) key = @"Like";
            else if ([identifier isEqualToString:@"id.video.dislike.button"]) key = @"Dislike";
            else if ([identifier isEqualToString:@"id.video.add_to.button"]) key = @"Save";
            else if ([identifier isEqualToString:@"id.video.share.button"]) key = @"Share";
            else if ([identifier isEqualToString:@"id.player.chat.toggle.button"]) key = @"LiveChat";
            else if ([identifier isEqualToString:@"id.elements.button"]) {
                key = elementIndex < elementNames.count ? elementNames[elementIndex]
                    : (afterDislike ? @"Comments" : (index == last ? @"Overflow" : @"Ask"));
            }
            if (key != nil) objc_setAssociatedObject(button, YTKACEFullscreenNameKey, key, OBJC_ASSOCIATION_COPY_NONATOMIC);
        }
        if ([identifier isEqualToString:@"id.elements.button"]) elementIndex++;
        [keys addObject:key ?: @""];
        afterDislike = [identifier isEqualToString:@"id.video.dislike.button"];
        BOOL hide = key != nil && YTKACEFeatureEnabled(
            [NSString stringWithFormat:@"YTKACE.Preference.Fullscreen.%@Hidden", key]);
        changed |= YTKACEFullscreenCollapse(button, hide);
        if (slots[index] != button) changed |= YTKACEFullscreenCollapse(slots[index], hide);
        if (!hide) shown++;
    }
    // Nothing left in the pill: hide its glass too, unless YTKACE's buttons use it.
    changed |= YTKACEFullscreenCollapse(pill, buttons.count != 0 && shown == 0 && YTKACEFullscreenGroups.count == 0);
    YTKACEFullscreenLivePill = pill;
    changed |= YTKACEOrderFullscreenPill(pill, slots, keys);
    if (changed) YTKACEFullscreenRelayout(root);
}

// Fullscreen's More videos cards wait below the screen until you swipe them up. For some
// accounts YouTube rests them a little higher, so their top peeks over the fullscreen button
// bar and covers its buttons. A peek of up to 40pt is pushed down below the bar; the push
// eases off over the next 40pt of a swipe, and cards pulled up further aren't touched.
// Only the contents move (sublayerTransform): YouTube's swipe reads the cards view's frame.
static __weak UIView *YTKACELiveFullscreenBar;
static IMP OriginalRelatedVideosLayout;
static const CGFloat YTKACECardsPeekLimit = 40.0;

static void YTKACEKeepCardsBelowBar(UIView *related) {
    UIView *cards = related.subviews.firstObject;
    UIWindow *window = related.window;
    if (cards == nil || window == nil) return;
    UIView *bar = YTKACELiveFullscreenBar;
    CGFloat push = 0.0;
    if (bar.window == window && !bar.hidden) {
        // The cards' place as YouTube set it, without our push.
        CGRect laid = CGRectMake(cards.center.x - cards.bounds.size.width * 0.5,
                                 cards.center.y - cards.bounds.size.height * 0.5,
                                 cards.bounds.size.width, cards.bounds.size.height);
        CGFloat top = CGRectGetMinY([cards.superview convertRect:laid toView:nil]);
        CGFloat barBottom = MIN(CGRectGetMaxY([bar convertRect:bar.bounds toView:nil]), CGRectGetHeight(window.bounds));
        // Covering the bar by up to the limit: pushed fully; up to twice that: easing off.
        push = MAX(0.0, MIN(YTKACECardsPeekLimit, top - (barBottom - 2.0 * YTKACECardsPeekLimit)));
        if (top >= barBottom) push = 0.0;
    }
    CATransform3D shift = push > 0.0 ? CATransform3DMakeTranslation(0.0, push, 0.0) : CATransform3DIdentity;
    if (CATransform3DEqualToTransform(cards.layer.sublayerTransform, shift)) return;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    cards.layer.sublayerTransform = shift;
    [CATransaction commit];
}

static void YTKACERelatedVideosLayout(UIView *receiver, SEL selector) {
    ((void (*)(id, SEL))OriginalRelatedVideosLayout)(receiver, selector);
    YTKACEKeepCardsBelowBar(receiver);
}

static void YTKACEFullscreenActionsLayout(UIView *receiver, SEL selector) {
    if (OriginalFullscreenActionsLayout != NULL) {
        ((void (*)(id, SEL))OriginalFullscreenActionsLayout)(receiver, selector);
    }
    YTKACEApplyHidden(receiver, YTKACEFullscreenActionsKey);
    YTKACELiveFullscreenBar = receiver;
    if (!receiver.hidden) {
        YTKACEApplyFullscreenBar(receiver);
        YTKACEFullscreenBarDidLayout(receiver);
    }
}

static void YTKACEFullscreenEngagementLayout(UIView *receiver, SEL selector) {
    if (OriginalFullscreenEngagementLayout != NULL) {
        ((void (*)(id, SEL))OriginalFullscreenEngagementLayout)(receiver, selector);
    }
    YTKACEApplyHidden(receiver, YTKACEFullscreenActionsKey);
}

static CGFloat YTKACEFullscreenActionBarHeight(id receiver, SEL selector) {
    if (YTKACEFeatureEnabled(YTKACEFullscreenActionsKey)) return 0.0;
    return ((CGFloat (*)(id, SEL))OriginalFullscreenActionBarHeight)(
        receiver, selector);
}

static CGSize YTKACEFullscreenActionsSizeThatFits(id receiver, SEL selector,
                                                   CGSize size) {
    CGSize fitted = ((CGSize (*)(id, SEL, CGSize))
        OriginalFullscreenActionsSizeThatFits)(receiver, selector, size);
    if (!YTKACEFeatureEnabled(YTKACEFullscreenActionsKey)) return fitted;
    return CGSizeMake(fitted.width, YTKACEFullscreenActionsReservedHeight);
}

static IMP OriginalCreatePanelNavigation;

// Products panels ("PAproduct_list") can open on their own when a video
// loads (the landscape and iPad sidebar). With Remove Products on, the
// panel isn't created.
static BOOL YTKACEIsProductsPanelCommand(id command) {
    if (!YTKACEFeatureEnabled(@"YTKACE.Preference.Overlay.ProductsHidden")) return NO;
    NSString *text = [command description];
    return [text containsString:@"PAproduct_list"] || [text containsString:@"shopping_panel"];
}

static id YTKACECreatePanelNavigation(id self, SEL _cmd, id command, id parent, id delegate) {
    if (YTKACEIsProductsPanelCommand(command)) {
        YTKACEDebugLog(@"products", @"blocked products panel");
        return nil;
    }
    return ((id (*)(id, SEL, id, id, id))OriginalCreatePanelNavigation)(self, _cmd, command, parent, delegate);
}

void YTKACEInstallOverlayVisibilityHooks(void) {
    InstallHomeMeasure();
    [NSNotificationCenter.defaultCenter addObserverForName:YTKACEPreferencesDidChangeNotification
        object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note) {
        NSString *key = note.userInfo[@"key"];
        UpdateExtras(key);
        BOOL bylineChanged = [key isEqualToString:ShortenHomeKey] || [key isEqualToString:YTKACEMasterEnabledKey];
        if (bylineChanged && !YTKACEFeatureEnabled(ShortenHomeKey)) {
            for (UICollectionViewCell *cell in shortenedHomeCells.allObjects) {
                YTKACEHomeByline *saved = objc_getAssociatedObject(cell, &homeBylineKey);
                // The original text can require two lines even when the
                // spacing toggle never installed a padding binding.
                if (RestoreHomeByline(cell)) RefreshHomeExtent(saved.feed);
            }
        }
        const home_thumbnail::Spacing changed = {
            [key isEqualToString:CompactHomeKey] || bylineChanged,
            [key isEqualToString:HomeSeparatorsKey] || [key isEqualToString:YTKACEMasterEnabledKey]
        };
        if (changed.any()) {
            for (UICollectionView *feed in homeSpacingFeeds.allObjects) {
                if (changed.separators)
                    objc_setAssociatedObject(feed, &stripTicket, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                // Include preloaded and temporarily detached cells. The map is
                // mutated by ReleaseHomePadding, so iterate over a snapshot.
                NSMapTable *bindings = objc_getAssociatedObject(feed, &homeExtentMap);
                BOOL restore = NO;
                for (id node in bindings.objectEnumerator.allObjects) {
                    YTKACEHomeSpacing *owner = objc_getAssociatedObject(node, &homePaddingOwner);
                    if (!owner || owner.feed != feed || !changed.enabled(owner.spacer)) continue;
                    restore = YES;
                    UICollectionViewCell *bound = owner.cell;
                    if (bound && objc_getAssociatedObject(bound, &homePaddingOwner) == owner) {
                        ReleaseHomePadding(bound);
                    } else {
                        ForgetHomeExtent(owner);
                    }
                }
                for (UICollectionViewCell *cell in feed.visibleCells) {
                    YTKACEHomeSpacing *owner = objc_getAssociatedObject(cell, &homePaddingOwner);
                    if (owner && changed.enabled(owner.spacer)) {
                        ReleaseHomePadding(cell);
                        restore = YES;
                    }
                    if (changed.enabled(cell.bounds.size.height < 10))
                        objc_setAssociatedObject(cell, &homePaddingBlocked, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                    objc_setAssociatedObject(cell, &homeRowHeight, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                    objc_setAssociatedObject(cell, &spacingTicket, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                    objc_setAssociatedObject(cell, &pendingSpacingPath, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                    objc_setAssociatedObject(cell, &measuredHomeVideo, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                    YTKACEHomeTailRequest *request = objc_getAssociatedObject(cell, &tailRetry);
                    if (request && changed.padding)
                        objc_setAssociatedObject(cell, &tailRetry, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                    [cell setNeedsLayout];
                }
                if (restore) RefreshHomeExtent(feed);
            }
            return;
        }
        BOOL search = [key isEqualToString:WideSearchKey];
        if (!search && ![key isEqualToString:WideHomeKey]) return;
        if (search) for (id node in searchHeldNodes.allObjects) EndSearchTransfer(node, nil);
        for (UICollectionView *feed in wideFeeds.allObjects) {
            if (!feed.window || IsSearchResultsFeed(feed) != search) continue;
            for (UICollectionViewCell *cell in feed.visibleCells) {
                YTKACEHomeThumbState *state = objc_getAssociatedObject(cell, &homeThumbState);
                if (state && state.search == search) {
                    RestoreHomeThumb(state, YES);
                    objc_setAssociatedObject(cell, &homeThumbState, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                }
                [cell setNeedsLayout];
            }
        }
    }];
    YTKACEInstallInstanceHook(@"YTAsyncCollectionView", @"hitTest:withEvent:", (IMP)HomeFeedHit, &originalHomeHit);
    YTKACEInstallInstanceHook(@"YTEngagementPanelViewControllerManager",
                              @"createNavigationControllerWithRootShowCommand:parentResponder:delegate:",
                              (IMP)YTKACECreatePanelNavigation, &OriginalCreatePanelNavigation);
    YTKACEInstallInstanceHook(@"ELMTextNode", @"layoutDidFinish", (IMP)BadgeLayout, &originalBadgeLayout);
    YTKACEInstallInstanceHook(@"ELMTextNode", @"didEnterHierarchy", (IMP)EnterVideoText, &originalTextEntry);
    YTKACEInstallInstanceHook(@"ELMTextNode", @"didExitHierarchy", (IMP)ExitVideoText, &originalTextExit);
    YTKACEInstallInstanceHook(@"ELMImageNode", @"didExitHierarchy", (IMP)ExitThumbnailIcon, &originalIconExit);
    YTKACEInstallInstanceHook(@"ELMTextNode", @"__setNodeController:",
                              (IMP)YTKACETextNodeSetNodeController,
                              &OriginalTextNodeSetNodeController);
    YTKACEInstallInstanceHook(@"YTFullscreenActionsView", @"layoutSubviews",
                              (IMP)YTKACEFullscreenActionsLayout,
                              &OriginalFullscreenActionsLayout);
    YTKACEInstallInstanceHook(@"YTRelatedVideosView", @"layoutSubviews",
                              (IMP)YTKACERelatedVideosLayout, &OriginalRelatedVideosLayout);
    YTKACEInstallInstanceHook(@"YTFullscreenEngagementActionBarView",
                              @"layoutSubviews",
                              (IMP)YTKACEFullscreenEngagementLayout,
                              &OriginalFullscreenEngagementLayout);
    YTKACEInstallInstanceHook(@"YTFullscreenEngagementActionBarView",
                              @"actionBarHeight",
                              (IMP)YTKACEFullscreenActionBarHeight,
                              &OriginalFullscreenActionBarHeight);
    YTKACEInstallInstanceHook(@"YTFullscreenActionsView",
                              @"sizeThatFits:",
                              (IMP)YTKACEFullscreenActionsSizeThatFits,
                              &OriginalFullscreenActionsSizeThatFits);
    YTKACERegisterOverlayConfigurator(@"visibility", ^(UIView *overlay,
                                                        UIStackView *stack) {
        const auto options = layout_work::settings<ReadOverlayOptions>();
        YTKACEWatchSeekTap(overlay, YTKACEDebugLogsEnabled() && !options.doubleTapDisabled);
        for (UIView *subview in overlay.subviews) {
            if (subview != stack) {
                YTKACEApplyOverlayTree(subview, options);
            }
        }
        YTKACEApplyOverlaySelectors(overlay, options);
        YTKACEApplyProductVisibility(overlay);
        YTKACEApplyPreviousNextVisibility(
            overlay,
            YTKACEFeatureEnabled(@"YTKACE.Preference.Overlay.PreviousNextHidden"));
    });
    YTKACEInstallInstanceHook(@"YTMainAppVideoPlayerOverlayView",
                              @"layoutSubviews",
                              (IMP)YTKACEVideoOverlayLayout,
                              &OriginalVideoOverlayLayout);
    YTKACEInstallInstanceHook(@"YTMainAppVideoPlayerOverlayViewController",
                              @"playerOverlayProvider:didUpdateContentForPlayerOverlay:",
                              (IMP)YTKACEDidUpdatePlayerOverlayContent,
                              &OriginalDidUpdatePlayerOverlayContent);
    YTKACEInstallInstanceHook(@"YTIPlayerOverlayRenderer",
                              @"hasProductsInVideoOverlayRenderer",
                              (IMP)YTKACEHasProductsInVideoOverlay,
                              &OriginalHasProductsInVideoOverlay);
    YTKACEInstallInstanceHook(@"YTIPlayerOverlayRenderer",
                              @"productsInVideoOverlayRenderer",
                              (IMP)YTKACEProductsInVideoOverlay,
                              &OriginalProductsInVideoOverlay);
    YTKACEInstallInstanceHook(@"YTMainAppVideoPlayerOverlayView",
                              @"didAddSubview:",
                              (IMP)YTKACEProductPillDidAddSubviewHook,
                              &OriginalProductPillOverlayDidAddSubview);
    YTKACEInstallInstanceHook(@"YTMainAppControlsOverlayView",
                              @"didAddSubview:",
                              (IMP)YTKACEProductPillDidAddSubviewHook,
                              &OriginalProductPillControlsDidAddSubview);
    YTKACEInstallInstanceHook(@"YTTimelyShelfStateManager",
                              @"playerOverlayProvider:didInsertPlayerOverlay:",
                              (IMP)YTKACETimelyShelfDidInsert,
                              &OriginalTimelyShelfDidInsert);
    YTKACEInstallInstanceHook(@"YTTimelyShelfStateManager",
                              @"playerOverlayProvider:didUpdateContentForPlayerOverlay:",
                              (IMP)YTKACETimelyShelfDidUpdate,
                              &OriginalTimelyShelfDidUpdate);
    YTKACEInstallInstanceHook(@"YTTimelyShelfStateManager",
                              @"updateTimelyShelfOverlay:",
                              (IMP)YTKACEUpdateTimelyShelfOverlay,
                              &OriginalUpdateTimelyShelfOverlay);
    YTKACEInstallInstanceHook(@"YTTimelyShelfStateManager",
                              @"updateTimelyShelfState:",
                              (IMP)YTKACEUpdateTimelyShelfStateWith,
                              &OriginalUpdateTimelyShelfStateWith);
    YTKACEInstallInstanceHook(@"YTMainAppVideoPlayerOverlayView",
                              @"setTimelyShelfFrame:fromOverlayBounds:",
                              (IMP)YTKACETimelyShelfFrame,
                              &OriginalTimelyShelfFrame);
    YTKACEInstallInstanceHook(@"YTMainAppVideoPlayerOverlayViewController",
                              @"timelyShelfHeight",
                              (IMP)YTKACETimelyShelfHeightHook,
                              &OriginalTimelyShelfHeightVC);
    YTKACEInstallInstanceHook(@"YTPlayerBarController",
                              @"timelyShelfHeight",
                              (IMP)YTKACETimelyShelfHeightHook,
                              &OriginalTimelyShelfHeightBar);
    YTKACEInstallInstanceHook(@"YTPlayerBarLayoutInput",
                              @"timelyShelfHeight",
                              (IMP)YTKACETimelyShelfHeightHook,
                              &OriginalTimelyShelfHeightInput);
    YTKACEInstallInstanceHook(@"YTMainAppVideoPlayerOverlayViewController",
                              @"shouldHidePreviousButton",
                              (IMP)YTKACEShouldHidePreviousButton,
                              &OriginalShouldHidePreviousButton);
    YTKACEInstallInstanceHook(@"YTMainAppVideoPlayerOverlayViewController",
                              @"shouldHideNextButton",
                              (IMP)YTKACEShouldHideNextButton,
                              &OriginalShouldHideNextButton);
    YTKACEInstallInstanceHook(@"YTMainAppControlsOverlayView",
                              @"setPreviousButtonEnabled:",
                              (IMP)YTKACESetPreviousButtonEnabled,
                              &OriginalSetPreviousButtonEnabled);
    YTKACEInstallInstanceHook(@"YTMainAppControlsOverlayView",
                              @"setNextButtonEnabled:",
                              (IMP)YTKACESetNextButtonEnabled,
                              &OriginalSetNextButtonEnabled);
    YTKACEInstallInstanceHook(@"YTMainAppVideoPlayerOverlayViewController",
                              @"playerBarControllerShouldShowPlayerBarView:",
                              (IMP)YTKACEPlayerBarShouldShow,
                              &OriginalPlayerBarShouldShow);
    YTKACEInstallInstanceHook(@"YTAutonavEndscreenController",
                              @"showEndscreen",
                              (IMP)YTKACEAutonavShowEndscreen,
                              &OriginalAutonavShowEndscreen);
    YTKACEInstallInstanceHook(@"ELMImageNode",
                              @"controllerDidApplyProperties",
                              (IMP)YTKACEWatermarkNodeApply,
                              &OriginalWatermarkNodeApply);
}
