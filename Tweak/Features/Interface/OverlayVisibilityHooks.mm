#import "../../YTKACE.h"
#import "../../Runtime/Hooking.h"
#import "../../Runtime/Preferences.h"
#import "../../UI/OverlayButtonHost.h"

#import <objc/message.h>
#import "../Downloads/DownloadLog.h"
#import <objc/runtime.h>
extern "C" NSArray<NSString *> *YTKACEFullscreenBarNames(void);
#import <math.h>
#import <QuartzCore/QuartzCore.h>

static NSString *const YTKACEFullscreenActionsKey =
    @"YTKACE.Preference.Overlay.FullscreenActionsHidden";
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
static IMP OriginalSetBackgroundVisible;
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

static BOOL YTKACEOverlayPreference(NSString *key) {
    return YTKACEFeatureEnabled(key);
}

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
    return @[
        @"id.player.previous.button", @"id.player.next.button",
        @"previous.button", @"next.button",
        @"previousbutton", @"nextbutton", @"previous_button", @"next_button",
        @"previous button", @"next button", @"skipprevious", @"skipnext",
        @"replaynextbutton", @"replay_next_button"
    ];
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

// The scrim is the overlay's own background view, and it is only ever
// touched after a positive identification: the view sits in an ivar on
// the overlay, and the strict structural check above is the fallback.
// v2 loosened this to "any full-size view low in the subview order" and
// hid the match's children; on device that could pick a container and
// hide the controls inside it, so the loose matching is gone.
static const char *const YTKACEOverlayScrimIvarNames[] = {
    "_backgroundView", "backgroundView", "_backgroundOverlayView",
    "_overlayBackgroundView", "_gradientBackgroundView", "_scrimView",
    "_dimmingView", "_overlayDimmingView",
};
static const NSUInteger YTKACEOverlayScrimIvarNameCount =
    sizeof(YTKACEOverlayScrimIvarNames) / sizeof(YTKACEOverlayScrimIvarNames[0]);

static UIView *YTKACEOverlayScrimIvarProbe(UIView *overlay, const char *name) {
    if (class_getInstanceVariable(object_getClass(overlay), name) == NULL) return nil;
    id value = YTKACEOverlayIvarView(overlay, name);
    return [value isKindOfClass:UIView.class] ? (UIView *)value : nil;
}

static BOOL YTKACEOverlayScrimSizeMatches(UIView *candidate, UIView *overlay) {
    return candidate.superview == overlay &&
        fabs(CGRectGetWidth(candidate.bounds) - CGRectGetWidth(overlay.bounds)) < 2.0 &&
        fabs(CGRectGetHeight(candidate.bounds) - CGRectGetHeight(overlay.bounds)) < 2.0;
}

static UIView *YTKACEOverlayScrimView(UIView *overlay) {
    for (NSUInteger i = 0; i < YTKACEOverlayScrimIvarNameCount; i++) {
        UIView *candidate = YTKACEOverlayScrimIvarProbe(overlay, YTKACEOverlayScrimIvarNames[i]);
        if (candidate != nil && YTKACEOverlayScrimSizeMatches(candidate, overlay)) {
            return candidate;
        }
    }
    for (UIView *subview in overlay.subviews) {
        if (YTKACEIsDarkOverlayView(subview)) return subview;
    }
    return nil;
}

// One uniform dim over the whole picture while the controls are up:
// hide or flatten the scrim's gradient pieces and give the view itself
// a black fill; YouTube still fades the view in and out with the
// controls. The colour alpha is 1.0 because the scrim view's own alpha
// multiplies it (on device a 0.75 colour read back as a 45% dim), so
// 1.0 lands near the ~60% effective dim of the YTLite-era player.
static void YTKACEFlattenOverlayScrim(UIView *overlay) {
    UIView *scrim = YTKACEOverlayScrimView(overlay);
    if (scrim == nil) return;
    UIColor *dim = [UIColor colorWithWhite:0.0 alpha:1.0];
    for (UIView *child in scrim.subviews) child.hidden = YES;
    for (CALayer *layer in scrim.layer.sublayers) {
        if ([layer isKindOfClass:CAGradientLayer.class]) layer.hidden = YES;
    }
    if ([scrim.layer isKindOfClass:CAGradientLayer.class]) {
        ((CAGradientLayer *)scrim.layer).colors = @[(id)dim.CGColor, (id)dim.CGColor];
    }
    scrim.backgroundColor = dim;
}

// MARK: Bottom pill backgrounds (v4)
//
// ovdiag proved both bottom pills draw their background with a direct
// YTFrostedGlassView child, not a background colour — which is why v2's
// colour stripping did nothing useful and broke rendering:
//   - WatchTimestampView (acc id.timestamp.toggle.view, the bottom-left
//     "0:03 / 17:34" pill) has YTFrostedGlassView as subview idx 0,
//     with the time labels as siblings at idx 2 and 4.
//   - YTEnterExitFullscreenButtonView (inside
//     YTWatchPlayerControlsRightIcons, bottom-right) has
//     YTFrostedGlassView as subview idx 0, with the YTQTMButton
//     (acc id.player.watch.exit_fullscreen.button) as sibling idx 1.
// Only the glass child of exactly these two parent classes is hidden;
// the labels and buttons underneath are untouched. The like/dislike/
// share pill under YTFullscreenActionsView also has a YTFrostedGlassView,
// but it is deliberately left alone (those bottom-left action buttons
// need no change). Runs from the overlay layout hook, so it re-applies
// whenever YouTube rebuilds or re-shows the pills.
static BOOL YTKACEIsBottomPillGlassParent(UIView *view) {
    NSString *name = NSStringFromClass(view.class);
    if ([name isEqualToString:@"WatchTimestampView"]) {
        // GPT review: confirm the accessibility identifier too, so a
        // same-named view anywhere else is never touched.
        return [view.accessibilityIdentifier
            isEqualToString:@"id.timestamp.toggle.view"];
    }
    if ([name isEqualToString:@"YTEnterExitFullscreenButtonView"]) {
        // The sibling button's identifier flips between the enter and
        // exit forms, so confirm structure instead: a direct YTQTMButton
        // child must be present.
        for (UIView *child in view.subviews) {
            if ([NSStringFromClass(child.class)
                    isEqualToString:@"YTQTMButton"]) {
                return YES;
            }
        }
    }
    return NO;
}

static void YTKACEHideBottomPillGlassIn(UIView *view, NSUInteger depth) {
    if (view == nil || depth > 8) return;
    if (YTKACEIsBottomPillGlassParent(view)) {
        UIView *glass = nil;
        NSUInteger glassCount = 0;
        for (UIView *child in view.subviews) {
            if ([NSStringFromClass(child.class)
                    isEqualToString:@"YTFrostedGlassView"]) {
                glass = child;
                glassCount++;
            }
        }
        // Only touch the pill when the structure matches the log exactly:
        // exactly one direct glass child. Anything else is left alone,
        // and no stale view references are kept between layouts.
        if (glassCount == 1 && glass != nil && !glass.hidden) {
            glass.hidden = YES;
        }
    }
    for (UIView *subview in view.subviews) {
        YTKACEHideBottomPillGlassIn(subview, depth + 1);
    }
}

static void YTKACEHideBottomPillGlass(UIView *view) {
    YTKACEHideBottomPillGlassIn(view, 0);
}

// v10j (GPT's plan): glass hide and bg clear stay on (both proven
// innocent). For the shadow layer, the v10i paint clear (contents /
// shadowOpacity) kept the tap alive but did NOT stop the pill from
// rendering, so the layer paints through some other route. This
// step changes ONLY the shadow treatment to a fully transparent
// mask: hidden and opacity stay untouched, but compositing draws
// nothing. The mask is ours alone (tracked per layer instance via
// an associated object) and is only ever removed when the layer's
// current mask is still exactly that instance.
static const BOOL YTKACEChapterBGClearEnabled = YES;
static const BOOL YTKACEChapterGlassHideEnabled = YES;
static const BOOL YTKACEChapterShadowMaskEnabled = YES;
static const void *YTKACEChapterShadowMaskAssociation =
    &YTKACEChapterShadowMaskAssociation;

// The one shadow layer that belongs to the chapter button: class and
// exact frame match against the button's frame in parent coordinates,
// unique match only (GPT's rule, kept since v10c). Already-hidden
// layers still count as candidates.
static CALayer *YTKACEChapterShadowMatch(UIView *button) {
    UIView *parent = button.superview;
    if (parent == nil) return nil;
    CALayer *match = nil;
    NSUInteger matchCount = 0;
    for (CALayer *sub in parent.layer.sublayers) {
        if ([NSStringFromClass(sub.class) isEqualToString:@"YTLightweightShadowLayer"] &&
            CGRectEqualToRect(sub.frame, button.frame)) {
            match = sub;
            matchCount++;
        }
    }
    return matchCount == 1 ? match : nil;
}

// Attach or detach our transparent mask on the shadow layer. Ours is
// tracked per instance via the association; a foreign mask is never
// touched (our claim is dropped instead). Detaching keeps the
// instance, so re-attaching reuses it.
static void YTKACEChapterShadowMaskApply(CALayer *match, BOOL on) {
    if (match == nil || match.hidden) return;
    CALayer *ours = objc_getAssociatedObject(match,
        YTKACEChapterShadowMaskAssociation);
    if (on) {
        if (match.mask != nil && match.mask == ours) {
            // Already masked by us: keep the mask sized to the layer
            // (the title length can change it).
            CGRect wanted = CGRectMake(0, 0,
                match.bounds.size.width, match.bounds.size.height);
            if (!CGRectEqualToRect(ours.frame, wanted)) {
                ours.frame = wanted;
            }
        } else if (match.mask == nil) {
            CALayer *mask = ours;
            if (mask == nil) {
                mask = [CALayer layer];
                mask.backgroundColor = [UIColor clearColor].CGColor;
                objc_setAssociatedObject(match,
                    YTKACEChapterShadowMaskAssociation, mask,
                    OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
            mask.frame = CGRectMake(0, 0,
                match.bounds.size.width, match.bounds.size.height);
            if (YTKACEDebugLogsEnabled()) {
                YTKACEDebugLogWrite(@"ovdiag",
                    @"shadowmask: attach layer=%p contents=%d so=%.2f",
                    match, match.contents != nil ? 1 : 0,
                    match.shadowOpacity);
            }
            match.mask = mask;
        } else if (ours != nil) {
            // The layer carries someone else's mask now; it was
            // repurposed. Drop our claim and leave it alone.
            if (YTKACEDebugLogsEnabled()) {
                YTKACEDebugLogWrite(@"ovdiag",
                    @"shadowmask: foreign mask on layer=%p, claim dropped",
                    match);
            }
            objc_setAssociatedObject(match,
                YTKACEChapterShadowMaskAssociation, nil,
                OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    } else if (match.mask != nil && match.mask == ours) {
        if (YTKACEDebugLogsEnabled()) {
            YTKACEDebugLogWrite(@"ovdiag",
                @"shadowmask: detach (highlight) layer=%p", match);
        }
        match.mask = nil;
    }
}

// v10b: the resting chapter title (YTLightweightQTMButton,
// id.player.current.chapter.title.view) draws its pill background two
// ways at once: the button's own backgroundColor (black 0.30 in
// landscape) and a single direct YTFrostedGlassView child (present in
// both orientations). Remove both, on the strictly identified button
// only; the title label, the ripple view and taps are left alone. The
// writes are conditional, so repeat layout passes are no-ops once the
// background is gone.
static void YTKACEChapterTitleBackgroundIn(UIView *view, NSUInteger depth) {
    if (view == nil || depth > 8) return;
    if ([NSStringFromClass(view.class) isEqualToString:@"YTLightweightQTMButton"] &&
        [view.accessibilityIdentifier isEqualToString:@"id.player.current.chapter.title.view"]) {
        UIColor *bg = view.backgroundColor;
        if (YTKACEChapterBGClearEnabled && bg != nil &&
            CGColorGetAlpha(bg.CGColor) > 0.0) {
            view.backgroundColor = UIColor.clearColor;
        }
        UIView *glass = nil;
        NSUInteger glassCount = 0;
        for (UIView *child in view.subviews) {
            if ([NSStringFromClass(child.class)
                    isEqualToString:@"YTFrostedGlassView"]) {
                glass = child;
                glassCount++;
            }
        }
        if (YTKACEChapterGlassHideEnabled && glassCount == 1 &&
            glass != nil && !glass.hidden) {
            glass.hidden = YES;
        }
        // v10c identified this layer as the pill's remaining drawer.
        // v10j: instead of hiding it (which made YouTube hide the
        // button itself) or clearing its paint (v10i: no effect on
        // the rendering), attach a fully transparent mask so the
        // layer composites to nothing while hidden/opacity stay
        // stock. v10k: the same layer also carries the pressed-state
        // highlight, so the mask follows the button's highlight
        // state — off while pressed (stock feedback), on at rest.
        if (YTKACEChapterShadowMaskEnabled) {
            CALayer *match = YTKACEChapterShadowMatch(view);
            if (match != nil) {
                BOOL highlighted = [view isKindOfClass:UIControl.class] &&
                    ((UIControl *)view).highlighted;
                YTKACEChapterShadowMaskApply(match, !highlighted);
            }
        }
    }
    for (UIView *subview in view.subviews) {
        YTKACEChapterTitleBackgroundIn(subview, depth + 1);
    }
}

static void YTKACEChapterTitleBackground(UIView *view) {
    static BOOL logged = NO;
    if (!logged && YTKACEDebugLogsEnabled()) {
        logged = YES;
        YTKACEDebugLogWrite(@"ovdiag",
            @"chapterbg: flags bgClear=%d glassHide=%d shadowMask=%d",
            YTKACEChapterBGClearEnabled, YTKACEChapterGlassHideEnabled,
            YTKACEChapterShadowMaskEnabled);
    }
    if (!YTKACEChapterBGClearEnabled && !YTKACEChapterGlassHideEnabled &&
        !YTKACEChapterShadowMaskEnabled) {
        return;
    }
    YTKACEChapterTitleBackgroundIn(view, 0);
}

// v10k: while the chapter button is highlighted, drop our mask so
// the stock press highlight (drawn by the same shadow layer) shows;
// re-attach when the highlight ends. The layout walk applies the
// same rule, so a missed transition self-heals on the next layout.
static IMP OriginalChapterSetHighlighted;

static void YTKACEChapterSetHighlighted(id receiver, SEL selector,
                                        BOOL highlighted) {
    if (OriginalChapterSetHighlighted != NULL) {
        ((void (*)(id, SEL, BOOL))OriginalChapterSetHighlighted)(
            receiver, selector, highlighted);
    }
    if (!YTKACEChapterShadowMaskEnabled) return;
    UIView *button = (UIView *)receiver;
    if (![button.accessibilityIdentifier
            isEqualToString:@"id.player.current.chapter.title.view"]) {
        return;
    }
    CALayer *match = YTKACEChapterShadowMatch(button);
    if (match != nil) {
        YTKACEChapterShadowMaskApply(match, !highlighted);
    }
}

// v6: the prev/next glyphs grew in YouTube 21.x (ink 13pt -> 17.4pt). The
// glyph is a 24x24 image on a visible YTQTMButton; swap in a derived image
// with the artwork redrawn at 0.75x centred on a same-size canvas, so no
// layout dimension changes and no transform is involved. Derived images
// are remembered so they are never shrunk twice; when YouTube supplies a
// fresh original (state artwork), it is derived on sight.
static NSHashTable<UIImage *> *YTKACETransportDerivedImages(void) {
    static NSHashTable<UIImage *> *table = nil;
    if (table == nil) table = [NSHashTable weakObjectsHashTable];
    return table;
}

static UIImage *YTKACETransportShrunkImage(UIImage *image) {
    if (image == nil) return nil;
    if ([YTKACETransportDerivedImages() containsObject:image]) return image;
    const CGSize size = image.size;
    if (size.width < 8.0 || size.height < 8.0) return image;
    UIGraphicsImageRendererFormat *format =
        [UIGraphicsImageRendererFormat defaultFormat];
    format.scale = image.scale;
    format.opaque = NO;
    UIGraphicsImageRenderer *renderer =
        [[UIGraphicsImageRenderer alloc] initWithSize:size format:format];
    UIImage *derived = [renderer imageWithActions:
        ^(UIGraphicsImageRendererContext *context) {
            (void)context;
            const CGSize drawn = CGSizeMake(size.width * 0.75,
                                            size.height * 0.75);
            [image drawInRect:CGRectMake((size.width - drawn.width) / 2.0,
                                         (size.height - drawn.height) / 2.0,
                                         drawn.width, drawn.height)];
        }];
    derived = [derived imageWithRenderingMode:image.renderingMode];
    [YTKACETransportDerivedImages() addObject:derived];
    return derived;
}

static void YTKACEShrinkTransportGlyphsIn(UIView *view, NSUInteger depth) {
    if (view == nil || depth > 8) return;
    if ([view isKindOfClass:UIButton.class]) {
        NSString *acc = view.accessibilityIdentifier;
        if ([acc isEqualToString:@"id.player.previous.button"] ||
            [acc isEqualToString:@"id.player.next.button"]) {
            UIButton *button = (UIButton *)view;
            const UIControlState states[] = {
                UIControlStateNormal, UIControlStateHighlighted,
                UIControlStateSelected, UIControlStateDisabled};
            for (NSUInteger i = 0; i < 4; i++) {
                UIImage *image = [button imageForState:states[i]];
                UIImage *shrunk = YTKACETransportShrunkImage(image);
                if (shrunk != nil && shrunk != image) {
                    [button setImage:shrunk forState:states[i]];
                }
            }
        }
    }
    for (UIView *subview in view.subviews) {
        YTKACEShrinkTransportGlyphsIn(subview, depth + 1);
    }
}

static void YTKACEShrinkTransportGlyphs(UIView *view) {
    YTKACEShrinkTransportGlyphsIn(view, 0);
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

static BOOL YTKACEOverlayShouldHide(UIView *view) {
    NSString *token = YTKACEOverlayToken(view);
    if (YTKACEOverlayPreference(@"YTKACE.Preference.Overlay.DimmingRemoved") &&
        YTKACEIsDarkOverlayView(view)) {
        return YES;
    }
    if (YTKACEOverlayPreference(@"YTKACE.Preference.Overlay.QuickActionsHidden") &&
        YTKACEOverlayTokenMatches(token, @[
            @"quickaction", @"quick_action", @"actionbar", @"action_bar"
        ])) {
        return YES;
    }
    if (YTKACEFeatureEnabled(@"YTKACE.Preference.Overlay.ContinueWatchingDisabled") &&
        YTKACEOverlayTokenMatches(token, @[
            @"continuewatching", @"continue_watching"
        ])) {
        return YES;
    }
    if (YTKACEFeatureEnabled(@"YTKACE.Preference.Overlay.AutoplayHidden") &&
        YTKACEOverlayTokenMatches(token, @[@"autoplay", @"autonav"])) {
        return YES;
    }
    if (YTKACEFeatureEnabled(@"YTKACE.Preference.Overlay.CaptionsButtonHidden") &&
        YTKACEOverlayTokenMatches(token, @[@"caption", @"subtitle", @"closedcaption"])) {
        return YES;
    }
    if (YTKACEFeatureEnabled(@"YTKACE.Preference.Overlay.CastHidden") &&
        (YTKACEOverlayTokenMatches(token, @[@"cast", @"airplay", @"routebutton"]) ||
         YTKACEMatchesAncestorButton(view, @"playbackRouteButton"))) {
        return YES;
    }
    if (YTKACEFeatureEnabled(@"YTKACE.Preference.Overlay.WatermarkHidden") &&
        YTKACEOverlayTokenMatches(token, @[@"watermark", @"branding"])) {
        return YES;
    }
    if (YTKACEFeatureEnabled(@"YTKACE.Preference.Overlay.InfoCardsHidden") &&
        YTKACEOverlayTokenMatches(token, @[@"infocard", @"info_card", @"cardsbutton"])) {
        return YES;
    }
    if (YTKACEFeatureEnabled(@"YTKACE.Preference.Overlay.EndScreenHidden") &&
        YTKACEOverlayTokenMatches(token, @[@"endscreen", @"end_screen"])) {
        return YES;
    }
    if (YTKACEFeatureEnabled(@"YTKACE.Preference.Overlay.PlayPauseHidden") &&
        YTKACEOverlayTokenMatches(token, @[@"playpause", @"play_pause"])) {
        return YES;
    }
    if (YTKACEFeatureEnabled(@"YTKACE.Preference.Overlay.MoreButtonHidden") &&
        YTKACEOverlayTokenMatches(token, @[@"overflowbutton", @"settingsbutton", @"morebutton"])) {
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

static void YTKACEApplyOverlayBehavior(UIView *view) {
    NSString *token = YTKACEOverlayToken(view);
    BOOL playPause = YTKACEOverlayTokenMatches(token, @[
        @"playpause", @"play_pause", @"playbackbutton"
    ]);
    BOOL control = [view isKindOfClass:UIControl.class] ||
        YTKACEOverlayTokenMatches(token, @[@"control", @"button"]);
    BOOL force = (YTKACEOverlayPreference(@"YTKACE.Preference.Overlay.AlwaysShowPlayPause") && playPause) ||
        (YTKACEOverlayPreference(@"YTKACE.Preference.Overlay.AlwaysShowControls") && control);
    YTKACESetOverlayForcedVisible(view, force);

    BOOL previousNext = YTKACEOverlayTokenMatches(
        token, YTKACEPreviousNextTokens());
    BOOL disablePreviousNext = YTKACEOverlayPreference(
        @"YTKACE.Preference.Overlay.PreviousNextDisabled");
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
            controlView.enabled = NO;
            controlView.alpha = 0.35;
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
    if (YTKACEOverlayPreference(@"YTKACE.Preference.Overlay.CompactPreviousNext") && previousNext) {
        if (transform == nil) {
            objc_setAssociatedObject(view,
                                     YTKACEOverlayTransformAssociation,
                                     [NSValue valueWithCGAffineTransform:view.transform],
                                     OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        view.transform = CGAffineTransformScale(
            transform != nil ? transform.CGAffineTransformValue : view.transform,
            0.78,
            0.78
        );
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
        if (YTKACEFeatureEnabled(@"YTKACE.Preference.Overlay.DoubleTapDisabled")) {
            if (baseline == nil) {
                objc_setAssociatedObject(recognizer,
                                         YTKACEDoubleTapAssociation,
                                         @(recognizer.enabled),
                                         OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
            recognizer.enabled = NO;
        } else if (baseline != nil) {
            recognizer.enabled = baseline.boolValue;
            objc_setAssociatedObject(recognizer,
                                     YTKACEDoubleTapAssociation,
                                     nil,
                                     OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    }
}

static void YTKACEApplyOverlayTree(UIView *view) {
    YTKACEApplyOverlayBehavior(view);
    YTKACESetOverlayHidden(view, YTKACEOverlayShouldHide(view));
    for (UIView *subview in view.subviews) {
        YTKACEApplyOverlayTree(subview);
    }
}

static void YTKACEApplyOverlaySelectors(id overlay) {
    NSDictionary<NSString *, NSString *> *selectors = @{
        @"autoplaySwitch": @"YTKACE.Preference.Overlay.AutoplayHidden",
        @"autoplayButton": @"YTKACE.Preference.Overlay.AutoplayHidden",
        @"captionsButton": @"YTKACE.Preference.Overlay.CaptionsButtonHidden",
        @"closedCaptionsButton": @"YTKACE.Preference.Overlay.CaptionsButtonHidden",
        @"castButton": @"YTKACE.Preference.Overlay.CastHidden",
        @"playbackRouteButton": @"YTKACE.Preference.Overlay.CastHidden",
        @"closedCaptionsOrSubtitlesButton": @"YTKACE.Preference.Overlay.CaptionsButtonHidden",
        @"infoCardButton": @"YTKACE.Preference.Overlay.InfoCardsHidden",
        @"watermarkView": @"YTKACE.Preference.Overlay.WatermarkHidden",
        @"featuredChannelWatermarkImageView": @"YTKACE.Preference.Overlay.WatermarkHidden",
        @"endscreenView": @"YTKACE.Preference.Overlay.EndScreenHidden",
        @"creatorEndscreenView": @"YTKACE.Preference.Overlay.EndScreenHidden",
        @"playPauseButton": @"YTKACE.Preference.Overlay.PlayPauseHidden",
        @"overflowButton": @"YTKACE.Preference.Overlay.MoreButtonHidden",
        @"settingsButton": @"YTKACE.Preference.Overlay.MoreButtonHidden"
    };
    for (NSString *name in selectors) {
        SEL selector = NSSelectorFromString(name);
        if (![overlay respondsToSelector:selector]) {
            continue;
        }
        id value = ((id (*)(id, SEL))objc_msgSend)(overlay, selector);
        if ([value isKindOfClass:UIView.class]) {
            YTKACESetOverlayHidden(value,
                                   YTKACEFeatureEnabled(selectors[name]));
        }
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

static BOOL YTKACENodeIsInVideoSubtitle(id node) {
    id controller = YTKACEElementsValue(node, @"nodeController");
    for (NSUInteger depth = 0; controller != nil && depth < 8; depth++) {
        id component = YTKACEElementsValue(controller, @"owningComponent");
        if (component != nil) {
            NSString *uri = [YTKACEElementsValue(component, @"templateURI") description];
            return [uri hasPrefix:@"video_subtitle.eml"];
        }
        controller = YTKACEElementsValue(controller, @"parent");
    }
    return NO;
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
    if (counts.count == 0 || !YTKACENodeIsInVideoSubtitle(node)) return text;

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
    NSAttributedString *filtered = YTKACESubtitleWithoutProductCount(receiver, text);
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

// MARK: Overlay diagnostics (v3)
//
// Read-only logging for the overlay problems that cannot be reproduced
// off device. v1 scaled whole controls and v2 scaled glyphs, both via
// transforms that YouTube's own layout then fought (icons drifted away
// from their glass pills while the tap targets stayed put), so v3
// writes no transforms at all; the bottom background stripping is also
// removed until the logs identify what actually draws those pills.
// Everything in this section is inert unless YTKACE's debug logging is
// on, and it never writes to the view tree. Captures land in the shared
// debug log under the "ovdiag" identifier.

static const void *YTKACEDiagLastCaptureAssociation = &YTKACEDiagLastCaptureAssociation;
static const void *YTKACEDiagSignatureAssociation = &YTKACEDiagSignatureAssociation;
static const void *YTKACEDiagSigCheckAssociation = &YTKACEDiagSigCheckAssociation;
static const void *YTKACEDiagDidUpdateAssociation = &YTKACEDiagDidUpdateAssociation;

static NSString *YTKACEDiagClean(NSString *value, NSUInteger limit) {
    if (value == nil) return @"";
    NSString *clean = [[value componentsSeparatedByCharactersInSet:
        NSCharacterSet.newlineCharacterSet] componentsJoinedByString:@" "];
    if (clean.length > limit) {
        clean = [[clean substringToIndex:limit] stringByAppendingString:@"~"];
    }
    return clean;
}

static NSString *YTKACEDiagLineForView(UIView *view, UIView *root) {
    NSMutableString *line = [NSMutableString string];
    CGRect inRoot = view == root ? view.bounds : [view convertRect:view.bounds toView:root];
    NSUInteger index = view.superview != nil
        ? [view.superview.subviews indexOfObjectIdenticalTo:view] : NSNotFound;
    [line appendFormat:@"%@ %p sup=%p idx=%lu root={%.0f,%.0f,%.0f,%.0f} ctr={%.0f,%.0f} b={%.0f,%.0f} hid=%d a=%.2f tr=%@",
        NSStringFromClass(view.class), view, view.superview, (unsigned long)index,
        inRoot.origin.x, inRoot.origin.y, inRoot.size.width, inRoot.size.height,
        CGRectGetMidX(inRoot), CGRectGetMidY(inRoot),
        CGRectGetWidth(view.bounds), CGRectGetHeight(view.bounds),
        view.hidden ? 1 : 0, view.alpha,
        CGAffineTransformIsIdentity(view.transform) ? @"I" : @"X"];
    if (view.accessibilityIdentifier.length > 0) {
        [line appendFormat:@" acc=%@", YTKACEDiagClean(view.accessibilityIdentifier, 80)];
    }
    CGFloat bgAlpha = -1.0;
    if (view.backgroundColor != nil) bgAlpha = CGColorGetAlpha(view.backgroundColor.CGColor);
    NSUInteger gradients = 0;
    for (CALayer *layer in view.layer.sublayers) {
        if ([layer isKindOfClass:CAGradientLayer.class]) gradients++;
    }
    [line appendFormat:@" bgA=%.2f grad=%lu%@", bgAlpha, (unsigned long)gradients,
        [view.layer isKindOfClass:CAGradientLayer.class] ? @"+self" : @""];
    if ([view isKindOfClass:UILabel.class]) {
        [line appendFormat:@" txt=\"%@\"", YTKACEDiagClean(((UILabel *)view).text, 48)];
    }
    if ([view isKindOfClass:UIImageView.class]) {
        UIImage *image = ((UIImageView *)view).image;
        if (image != nil) {
            [line appendFormat:@" img={%.0f,%.0f} sym=%d cm=%ld", image.size.width,
                image.size.height, image.isSymbolImage ? 1 : 0,
                (long)((UIImageView *)view).contentMode];
        }
    }
    if ([view isKindOfClass:UIControl.class]) {
        UIControl *control = (UIControl *)view;
        [line appendFormat:@" ctl en=%d sel=%d hi=%d", control.enabled ? 1 : 0,
            control.selected ? 1 : 0, control.highlighted ? 1 : 0];
        if (control.accessibilityLabel.length > 0) {
            [line appendFormat:@" a11y=\"%@\"", YTKACEDiagClean(control.accessibilityLabel, 48)];
        }
        if ([control isKindOfClass:UIButton.class]) {
            UIButton *button = (UIButton *)control;
            UIImage *image = button.currentImage;
            if (image != nil) {
                [line appendFormat:@" btn img={%.0f,%.0f} sym=%d cfg=%d", image.size.width,
                    image.size.height, image.isSymbolImage ? 1 : 0,
                    button.configuration != nil ? 1 : 0];
            }
            if (button.currentTitle.length > 0) {
                [line appendFormat:@" title=\"%@\"", YTKACEDiagClean(button.currentTitle, 48)];
            }
        }
    }
    if ([view isKindOfClass:UIVisualEffectView.class]) {
        [line appendFormat:@" fx=%d", ((UIVisualEffectView *)view).effect != nil ? 1 : 0];
    }
    if ([view isKindOfClass:UIStackView.class]) {
        NSMutableArray<NSString *> *ids = [NSMutableArray array];
        for (UIView *arranged in ((UIStackView *)view).arrangedSubviews) {
            [ids addObject:[NSString stringWithFormat:@"%p", arranged]];
        }
        [line appendFormat:@" arranged=[%@]", [ids componentsJoinedByString:@","]];
    }
    return line;
}

// v6 diagnostics: the play/pause glyph is not a view (the YTQTMButton
// inside YTPlaybackButton is hidden in both states), so dump the button's
// layer tree to find what actually draws it.
static void YTKACEDiagDumpLayer(CALayer *layer, int depth,
                                NSMutableArray<NSString *> *lines,
                                int *budget) {
    if (layer == nil || *budget <= 0 || depth > 16) return;
    (*budget)--;
    NSMutableString *line = [NSMutableString stringWithString:@"layer "];
    for (int i = 0; i < depth; i++) [line appendString:@"  "];
    [line appendFormat:@"%p %@ b={%.1f,%.1f,%.1f,%.1f} pos={%.1f,%.1f} anch={%.2f,%.2f}",
        layer, NSStringFromClass(layer.class),
        layer.bounds.origin.x, layer.bounds.origin.y,
        layer.bounds.size.width, layer.bounds.size.height,
        layer.position.x, layer.position.y,
        layer.anchorPoint.x, layer.anchorPoint.y];
    CATransform3D transform = layer.transform;
    if (!CATransform3DIsIdentity(transform)) {
        [line appendFormat:@" tr=[%.2f,%.2f,%.2f,%.2f,%.1f,%.1f]",
            transform.m11, transform.m12, transform.m21, transform.m22,
            transform.m41, transform.m42];
    }
    [line appendFormat:@" hid=%d op=%.2f", layer.hidden ? 1 : 0,
        layer.opacity];
    if ([layer.delegate isKindOfClass:UIView.class]) {
        [line appendFormat:@" view=%@",
            NSStringFromClass(((UIView *)layer.delegate).class)];
    }
    if (layer.contents != nil) {
        id contents = layer.contents;
        [line appendFormat:@" contents=%@", NSStringFromClass([contents class])];
        if (CFGetTypeID((__bridge CFTypeRef)layer.contents) ==
                CGImageGetTypeID()) {
            CGImageRef image = (__bridge CGImageRef)layer.contents;
            [line appendFormat:@" imgpx={%zu,%zu}",
                CGImageGetWidth(image), CGImageGetHeight(image)];
        }
        [line appendFormat:@" cscale=%.1f cgrav=%@ crect={%.2f,%.2f,%.2f,%.2f}",
            layer.contentsScale, layer.contentsGravity,
            layer.contentsRect.origin.x, layer.contentsRect.origin.y,
            layer.contentsRect.size.width, layer.contentsRect.size.height];
    }
    if ([layer isKindOfClass:CAShapeLayer.class]) {
        CAShapeLayer *shape = (CAShapeLayer *)layer;
        if (shape.path != NULL) {
            CGRect box = CGPathGetBoundingBox(shape.path);
            [line appendFormat:@" pathbb={%.1f,%.1f,%.1f,%.1f}",
                box.origin.x, box.origin.y, box.size.width, box.size.height];
        }
        [line appendFormat:@" fill=%d stroke=%d lw=%.2f",
            shape.fillColor != NULL ? 1 : 0,
            shape.strokeColor != NULL ? 1 : 0, shape.lineWidth];
    }
    NSArray<NSString *> *keys = layer.animationKeys;
    if (keys.count > 0) {
        [line appendFormat:@" anim=[%@]", [keys componentsJoinedByString:@","]];
    }
    CALayer *presentation = layer.presentationLayer;
    if (presentation != nil && presentation != layer) {
        [line appendFormat:@" presOp=%.2f presHid=%d",
            presentation.opacity, presentation.hidden ? 1 : 0];
    }
    [lines addObject:line];
    for (CALayer *sublayer in layer.sublayers) {
        YTKACEDiagDumpLayer(sublayer, depth + 1, lines, budget);
    }
}

static void YTKACEDiagDumpView(UIView *view, UIView *root, int depth,
                               NSMutableArray<NSString *> *lines, int *budget) {
    if (*budget <= 0) return;
    (*budget)--;
    NSMutableString *line = [NSMutableString string];
    for (int i = 0; i < depth; i++) [line appendString:@"  "];
    [line appendString:YTKACEDiagLineForView(view, root)];
    [lines addObject:line];
    if ([NSStringFromClass(view.class) isEqualToString:@"YTPlaybackButton"]) {
        int layerBudget = 80;
        YTKACEDiagDumpLayer(view.layer, depth + 1, lines, &layerBudget);
    }
    if (depth >= 10) return;
    for (UIView *subview in view.subviews) {
        YTKACEDiagDumpView(subview, root, depth + 1, lines, budget);
    }
}

// Replays the shipped v2 glyph rule without writing anything, so the
// log shows whether it would have caught the centre buttons too.
static void YTKACEDiagRuleWalk(UIView *view, UIView *overlay, BOOL insideYTKACE,
                               NSMutableArray<NSString *> *lines) {
    insideYTKACE = insideYTKACE ||
        [view.accessibilityIdentifier isEqualToString:@"YTKACEOverlayControls"];
    if (!insideYTKACE && [view isKindOfClass:UIControl.class]) {
        CGRect frame = [view convertRect:view.bounds toView:overlay];
        CGFloat width = CGRectGetWidth(frame);
        CGFloat height = CGRectGetHeight(frame);
        BOOL fullscreen = [view.accessibilityIdentifier isEqualToString:@"id.player.watch.fullscreen.button"] ||
            [view.accessibilityIdentifier isEqualToString:@"id.player.watch.exit_fullscreen.button"];
        BOOL topRow = CGRectGetMidY(frame) < CGRectGetHeight(overlay.bounds) * 0.35;
        BOOL candidate = width >= 24.0 && width <= 64.0 && height >= 24.0 && height <= 64.0 &&
            width / MAX(1.0, height) > 0.6 && width / MAX(1.0, height) < 1.6 &&
            (topRow || fullscreen);
        [lines addObject:[NSString stringWithFormat:
            @"rule %p %@ ctr={%.0f,%.0f} size={%.0f,%.0f} top=%d fs=%d v2glyph=%d",
            view, NSStringFromClass(view.class), CGRectGetMidX(frame), CGRectGetMidY(frame),
            width, height, topRow ? 1 : 0, fullscreen ? 1 : 0, candidate ? 1 : 0]];
    }
    for (UIView *subview in view.subviews) {
        YTKACEDiagRuleWalk(subview, overlay, insideYTKACE, lines);
    }
}

static void YTKACEDiagScrim(UIView *overlay, NSMutableArray<NSString *> *lines) {
    for (NSUInteger i = 0; i < YTKACEOverlayScrimIvarNameCount; i++) {
        const char *name = YTKACEOverlayScrimIvarNames[i];
        UIView *candidate = YTKACEOverlayScrimIvarProbe(overlay, name);
        [lines addObject:[NSString stringWithFormat:@"scrim ivar %s -> %@ %p sizeOK=%d",
            name, candidate != nil ? NSStringFromClass(candidate.class) : @"nil", candidate,
            candidate != nil && YTKACEOverlayScrimSizeMatches(candidate, overlay) ? 1 : 0]];
    }
    UIView *scrim = YTKACEOverlayScrimView(overlay);
    if (scrim == nil) {
        [lines addObject:@"scrim identified none"];
        return;
    }
    NSMutableString *alphas = [NSMutableString string];
    for (UIView *node = scrim; node != nil; node = node.superview) {
        [alphas appendFormat:@" %.2f", node.alpha];
        if (node == overlay) break;
    }
    [lines addObject:[NSString stringWithFormat:@"scrim identified %p %@ alphas:%@",
        scrim, NSStringFromClass(scrim.class), alphas]];
}

// v10 diagnostics: chapter titles and the scrub UI. The resting chapter
// button's background drawer is still unknown (no direct frosted-glass
// child in the v3 logs), and the chapter title shown in the middle of
// the video while scrubbing may be a different view entirely. These
// helpers record the extra state GPT asked for (button background image
// and configuration, layer background/corner/mask, sublayers) for the
// chapter button's family and the scrub views, plus any other label
// carrying the same title text.
static UIView *YTKACEDiagFindByAccessibilityId(UIView *view, NSString *identifier, int depth) {
    if (depth > 16) return nil;
    if ([view.accessibilityIdentifier isEqualToString:identifier]) return view;
    for (UIView *subview in view.subviews) {
        UIView *hit = YTKACEDiagFindByAccessibilityId(subview, identifier, depth + 1);
        if (hit != nil) return hit;
    }
    return nil;
}

static UIView *YTKACEDiagFindByClassName(UIView *view, NSString *name, int depth) {
    if (depth > 16) return nil;
    if ([NSStringFromClass(view.class) isEqualToString:name]) return view;
    for (UIView *subview in view.subviews) {
        UIView *hit = YTKACEDiagFindByClassName(subview, name, depth + 1);
        if (hit != nil) return hit;
    }
    return nil;
}

static NSString *YTKACEDiagChapterTitleText(UIView *button) {
    if ([button isKindOfClass:UIButton.class] &&
        ((UIButton *)button).currentTitle.length > 0) {
        return ((UIButton *)button).currentTitle;
    }
    NSMutableArray<UIView *> *queue = [NSMutableArray arrayWithObject:button];
    while (queue.count > 0) {
        UIView *view = queue.firstObject;
        [queue removeObjectAtIndex:0];
        if ([view isKindOfClass:UILabel.class] && ((UILabel *)view).text.length > 0) {
            return ((UILabel *)view).text;
        }
        [queue addObjectsFromArray:view.subviews];
    }
    return nil;
}

static NSString *YTKACEDiagExtendedLineForView(UIView *view, UIView *root, NSString *role) {
    NSMutableString *line = [NSMutableString stringWithFormat:@"[%@] %@",
        role, YTKACEDiagLineForView(view, root)];
    CALayer *layer = view.layer;
    [line appendFormat:@" layerBgA=%.2f layerCR=%.1f masks=%d mask=%@",
        layer.backgroundColor != nil ? CGColorGetAlpha(layer.backgroundColor) : -1.0,
        layer.cornerRadius, layer.masksToBounds ? 1 : 0,
        layer.mask != nil ? NSStringFromClass(layer.mask.class) : @"nil"];
    if (layer.sublayers.count > 0) {
        [line appendString:@" subs:"];
        for (CALayer *sub in layer.sublayers) {
            [line appendFormat:@" %@ f={%.0f,%.0f,%.0f,%.0f} bgA=%.2f cr=%.1f hid=%d op=%.2f",
                NSStringFromClass(sub.class),
                sub.frame.origin.x, sub.frame.origin.y,
                sub.frame.size.width, sub.frame.size.height,
                sub.backgroundColor != nil ? CGColorGetAlpha(sub.backgroundColor) : -1.0,
                sub.cornerRadius, sub.hidden ? 1 : 0, sub.opacity];
            if ([NSStringFromClass(sub.class) isEqualToString:@"YTLightweightShadowLayer"]) {
                // v10j diagnostics (GPT): how does the shadow layer
                // paint, and is our mask still on it? Kept to shadow
                // layers only so the log stays small.
                [line appendFormat:@" ct=%d so=%.2f scA=%.2f sp=%d mk=%p",
                    sub.contents != nil ? 1 : 0, sub.shadowOpacity,
                    sub.shadowColor != NULL ? CGColorGetAlpha(sub.shadowColor) : -1.0,
                    sub.shadowPath != NULL ? 1 : 0, sub.mask];
            }
        }
    }
    if ([view isKindOfClass:UIButton.class]) {
        UIButton *button = (UIButton *)view;
        [line appendFormat:@" btnBg=%@",
            button.currentBackgroundImage != nil
                ? NSStringFromCGSize(button.currentBackgroundImage.size) : @"nil"];
        if (button.configuration != nil) {
            UIBackgroundConfiguration *background = button.configuration.background;
            [line appendFormat:@" cfgBgA=%.2f cfgBgImg=%@ cfgCR=%.1f",
                background.backgroundColor != nil
                    ? CGColorGetAlpha(background.backgroundColor.CGColor) : -1.0,
                background.image != nil
                    ? NSStringFromCGSize(background.image.size) : @"nil",
                background.cornerRadius];
        }
    }
    return line;
}

static void YTKACEDiagCollectTitleMatches(UIView *view, UIView *overlay, UIView *chapterButton,
                                          NSString *title, NSMutableArray<NSString *> *hits,
                                          int depth) {
    if (depth > 16 || hits.count >= 6) return;
    if ([view isKindOfClass:UILabel.class] &&
        [((UILabel *)view).text isEqualToString:title]) {
        BOOL inside = NO;
        for (UIView *node = view; node != nil; node = node.superview) {
            if (node == chapterButton) { inside = YES; break; }
        }
        if (!inside) {
            NSMutableArray<NSString *> *chain = [NSMutableArray array];
            for (UIView *node = view; node != nil && node != overlay; node = node.superview) {
                [chain addObject:NSStringFromClass(node.class)];
            }
            [hits addObject:[NSString stringWithFormat:@"titlematch chain=%@",
                [chain componentsJoinedByString:@"<"]]];
            [hits addObject:YTKACEDiagExtendedLineForView(view, overlay, @"titlematch")];
        }
    }
    for (UIView *subview in view.subviews) {
        YTKACEDiagCollectTitleMatches(subview, overlay, chapterButton, title, hits, depth + 1);
    }
}

static void YTKACEDiagChapterFocus(UIView *overlay, NSMutableArray<NSString *> *lines) {
    UIView *button = YTKACEDiagFindByAccessibilityId(overlay,
        @"id.player.current.chapter.title.view", 0);
    if (button != nil) {
        [lines addObject:@"--- chapterfocus ---"];
        UIView *parent = button.superview;
        if (parent != nil) {
            [lines addObject:YTKACEDiagExtendedLineForView(parent, overlay, @"chapter-parent")];
            for (UIView *sibling in parent.subviews) {
                [lines addObject:YTKACEDiagExtendedLineForView(sibling, overlay,
                    sibling == button ? @"chapter" : @"chapter-sibling")];
            }
        } else {
            [lines addObject:YTKACEDiagExtendedLineForView(button, overlay, @"chapter")];
        }
        for (UIView *child in button.subviews) {
            [lines addObject:YTKACEDiagExtendedLineForView(child, overlay, @"chapter-child")];
        }
        NSString *title = YTKACEDiagChapterTitleText(button);
        if (title.length > 0) {
            NSMutableArray<NSString *> *hits = [NSMutableArray array];
            YTKACEDiagCollectTitleMatches(overlay, overlay, button, title, hits, 0);
            [lines addObjectsFromArray:hits];
        }
    }
    UIView *filmstrip = YTKACEDiagFindByClassName(overlay, @"YTFineScrubberFilmstripView", 0);
    UIView *scrubTime = YTKACEDiagFindByClassName(overlay, @"WatchScrubbedTimestampView", 0);
    if (filmstrip != nil || scrubTime != nil) {
        [lines addObject:@"--- scrubfocus ---"];
        if (filmstrip != nil) {
            [lines addObject:YTKACEDiagExtendedLineForView(filmstrip, overlay, @"filmstrip")];
            NSUInteger shown = 0;
            for (UIView *child in filmstrip.subviews) {
                if (shown++ >= 8) break;
                [lines addObject:YTKACEDiagExtendedLineForView(child, overlay, @"filmstrip-child")];
            }
        }
        if (scrubTime != nil) {
            [lines addObject:YTKACEDiagExtendedLineForView(scrubTime, overlay, @"scrubtime")];
            for (UIView *child in scrubTime.subviews) {
                [lines addObject:YTKACEDiagExtendedLineForView(child, overlay, @"scrubtime-child")];
            }
        }
    }
}

static void YTKACEDiagCapture(UIView *overlay, NSString *tag) {
    if (!YTKACEDebugLogsEnabled() || overlay == nil) return;
    NSMutableArray<NSString *> *lines = [NSMutableArray array];
    [lines addObject:[NSString stringWithFormat:@"=== capture %@ %@ %@ %p size={%.0f,%.0f} ===",
        tag, NSDate.date, NSStringFromClass(overlay.class), overlay,
        CGRectGetWidth(overlay.bounds), CGRectGetHeight(overlay.bounds)]];
    YTKACEDiagScrim(overlay, lines);
    YTKACEDiagChapterFocus(overlay, lines);
    YTKACEDiagRuleWalk(overlay, overlay, NO, lines);
    int budget = 600;
    YTKACEDiagDumpView(overlay, overlay, 0, lines, &budget);
    if (budget <= 0) [lines addObject:@"(dump truncated)"];
    for (NSString *line in lines) YTKACEDebugLogWrite(@"ovdiag", @"%@", line);
}

static const void *YTKACEDiagScrubActiveAssociation = &YTKACEDiagScrubActiveAssociation;
static const void *YTKACEDiagScrubTitleAssociation = &YTKACEDiagScrubTitleAssociation;
static const void *YTKACEDiagScrubLastAssociation = &YTKACEDiagScrubLastAssociation;

// v10 diagnostics: capture the overlay while the seek bar is being
// scrubbed, before the finger lifts — at scrub start, whenever the
// chapter title changes mid-scrub (a boundary crossing), and at scrub
// end. Scrubbing is detected from the fine scrubber's on-screen state:
// its filmstrip gains height and the scrubbed timestamp unhides.
static void YTKACEDiagScrubCheck(UIView *overlay) {
    if (!YTKACEDebugLogsEnabled() || overlay == nil) return;
    UIView *filmstrip = YTKACEDiagFindByClassName(overlay, @"YTFineScrubberFilmstripView", 0);
    UIView *scrubTime = YTKACEDiagFindByClassName(overlay, @"WatchScrubbedTimestampView", 0);
    BOOL filmstripShown = filmstrip != nil && !filmstrip.hidden &&
        CGRectGetHeight([filmstrip convertRect:filmstrip.bounds toView:overlay]) > 0.5;
    BOOL timeShown = scrubTime != nil && !scrubTime.hidden;
    BOOL active = filmstripShown || timeShown;
    BOOL was = [objc_getAssociatedObject(overlay, YTKACEDiagScrubActiveAssociation) boolValue];
    NSString *tag = nil;
    if (active && !was) {
        tag = @"scrub:begin";
    } else if (!active && was) {
        tag = @"scrub:end";
    } else if (active) {
        UIView *button = YTKACEDiagFindByAccessibilityId(overlay,
            @"id.player.current.chapter.title.view", 0);
        NSString *title = button != nil ? YTKACEDiagChapterTitleText(button) : nil;
        NSString *old = objc_getAssociatedObject(overlay, YTKACEDiagScrubTitleAssociation);
        if (title.length > 0) {
            if (old != nil && ![title isEqualToString:old]) tag = @"scrub:chapter";
            objc_setAssociatedObject(overlay, YTKACEDiagScrubTitleAssociation, title,
                                     OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    }
    if (!active) {
        objc_setAssociatedObject(overlay, YTKACEDiagScrubTitleAssociation, nil,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    objc_setAssociatedObject(overlay, YTKACEDiagScrubActiveAssociation, @(active),
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (tag == nil) return;
    NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
    NSNumber *last = objc_getAssociatedObject(overlay, YTKACEDiagScrubLastAssociation);
    if (last != nil && now - last.doubleValue < 0.4) return;
    objc_setAssociatedObject(overlay, YTKACEDiagScrubLastAssociation, @(now),
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    YTKACEDiagCapture(overlay, tag);
}

static void YTKACEDiagCollectTopControls(UIView *view, UIView *overlay,
                                         NSMutableArray<NSString *> *parts) {
    if ([view isKindOfClass:UIControl.class]) {
        CGRect frame = [view convertRect:view.bounds toView:overlay];
        if (CGRectGetMidY(frame) < CGRectGetHeight(overlay.bounds) * 0.35) {
            [parts addObject:[NSString stringWithFormat:@"%p", view]];
        }
    }
    for (UIView *subview in view.subviews) {
        YTKACEDiagCollectTopControls(subview, overlay, parts);
    }
}

static void YTKACEDiagLayoutCapture(UIView *overlay) {
    if (!YTKACEDebugLogsEnabled()) return;
    NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
    NSNumber *sigCheck = objc_getAssociatedObject(overlay, YTKACEDiagSigCheckAssociation);
    if (sigCheck != nil && now - sigCheck.doubleValue < 1.5) return;
    objc_setAssociatedObject(overlay, YTKACEDiagSigCheckAssociation, @(now),
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    YTKACEDiagCollectTopControls(overlay, overlay, parts);
    NSString *signature = [parts componentsJoinedByString:@","];
    NSString *oldSignature = objc_getAssociatedObject(overlay, YTKACEDiagSignatureAssociation);
    NSNumber *last = objc_getAssociatedObject(overlay, YTKACEDiagLastCaptureAssociation);
    BOOL first = last == nil;
    BOOL changed = oldSignature != nil && ![signature isEqualToString:oldSignature];
    BOOL periodic = last != nil && now - last.doubleValue > 20.0;
    if (!first && !changed && !periodic) return;
    objc_setAssociatedObject(overlay, YTKACEDiagLastCaptureAssociation, @(now),
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(overlay, YTKACEDiagSignatureAssociation, signature,
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    YTKACEDiagCapture(overlay, first ? @"layout:first" :
        (changed ? @"layout:set-changed" : @"layout:periodic"));
}

static void YTKACEDiagDidUpdateCapture(UIView *overlay) {
    if (!YTKACEDebugLogsEnabled()) return;
    NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
    NSNumber *last = objc_getAssociatedObject(overlay, YTKACEDiagDidUpdateAssociation);
    if (last != nil && now - last.doubleValue < 5.0) return;
    objc_setAssociatedObject(overlay, YTKACEDiagDidUpdateAssociation, @(now),
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    YTKACEDiagCapture(overlay, @"didUpdate");
}

// v10d diagnostics: where does a tap on the chapter cluster actually
// land? hitTest is the one place every touch passes through; log only
// touches whose point falls on the chapter half of the bottom bar,
// with the hit view's ancestor chain, the recognizers on that chain,
// and the cluster's interaction states.
static IMP OriginalOverlayHitTest;
static const void *YTKACEDiagTapLastAssociation = &YTKACEDiagTapLastAssociation;

static NSString *YTKACEDiagViewState(UIView *view) {
    if (view == nil) return @"nil";
    return [NSString stringWithFormat:@"%@ hid=%d a=%.2f uie=%d",
        NSStringFromClass(view.class), view.hidden, view.alpha,
        view.userInteractionEnabled];
}

static UIView *YTKACEOverlayHitTest(UIView *receiver, SEL selector, CGPoint point, UIEvent *event) {
    UIView *hit = nil;
    if (OriginalOverlayHitTest != NULL) {
        hit = ((UIView *(*)(id, SEL, CGPoint, UIEvent *))OriginalOverlayHitTest)(
            receiver, selector, point, event);
    }
    if (!YTKACEDebugLogsEnabled() || hit == nil) return hit;
    UIView *button = YTKACEDiagFindByAccessibilityId(receiver,
        @"id.player.current.chapter.title.view", 0);
    if (button == nil || button.superview == nil) return hit;
    UIView *bar = button.superview;
    CGRect barFrame = [bar convertRect:bar.bounds toView:receiver];
    CGRect buttonFrame = [button convertRect:button.bounds toView:receiver];
    // v10e: log taps anywhere on the bottom bar (not just the chapter
    // half) so a tap on the working timestamp view is captured as a
    // control alongside the chapter name / chevron taps.
    if (!CGRectContainsPoint(CGRectInset(barFrame, 0, -6), point)) return hit;
    NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
    NSNumber *last = objc_getAssociatedObject(receiver, YTKACEDiagTapLastAssociation);
    if (last != nil && now - last.doubleValue < 0.35) return hit;
    objc_setAssociatedObject(receiver, YTKACEDiagTapLastAssociation, @(now),
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    NSMutableArray<NSString *> *chain = [NSMutableArray array];
    NSMutableArray<NSString *> *recognizers = [NSMutableArray array];
    UIView *cursor = hit;
    int steps = 0;
    while (cursor != nil && steps < 10) {
        [chain addObject:[NSString stringWithFormat:@"%@ %p",
            NSStringFromClass(cursor.class), cursor]];
        for (UIGestureRecognizer *rec in cursor.gestureRecognizers) {
            [recognizers addObject:[NSString stringWithFormat:@"%@@%@ en=%d st=%ld",
                NSStringFromClass(rec.class), NSStringFromClass(cursor.class),
                rec.enabled, (long)rec.state]];
        }
        if (cursor == receiver) break;
        cursor = cursor.superview;
        steps++;
    }
    UIView *glass = nil;
    for (UIView *child in button.subviews) {
        if ([NSStringFromClass(child.class) isEqualToString:@"YTFrostedGlassView"]) {
            glass = child;
            break;
        }
    }
    NSMutableArray<NSString *> *siblings = [NSMutableArray array];
    for (UIView *sib in bar.subviews) {
        if (sib == button) continue;
        [siblings addObject:[NSString stringWithFormat:@"%@ hid=%d uie=%d",
            NSStringFromClass(sib.class), sib.hidden, sib.userInteractionEnabled]];
    }
    YTKACEDebugLogWrite(@"ovdiag", @"tap point={%.0f,%.0f} hit=%@ chain=%@ rec=%@",
        point.x, point.y, YTKACEDiagViewState(hit),
        [chain componentsJoinedByString:@" < "],
        recognizers.count > 0 ? [recognizers componentsJoinedByString:@", "] : @"none");
    YTKACEDebugLogWrite(@"ovdiag", @"tap cluster btnid=%p glassid=%p barid=%p btnframe={%.0f,%.0f,%.0f,%.0f} button=%@ en=%d glass=%@ bar=%@ sibs=%@",
        button, glass, bar,
        buttonFrame.origin.x, buttonFrame.origin.y,
        buttonFrame.size.width, buttonFrame.size.height,
        YTKACEDiagViewState(button),
        [button isKindOfClass:UIControl.class] ? (int)((UIControl *)button).enabled : -1,
        YTKACEDiagViewState(glass), YTKACEDiagViewState(bar),
        [siblings componentsJoinedByString:@" | "]);
    return hit;
}

// v11 diagnostics (live badges): the viewer-count chip is not in the
// overlay tree, so probe at window level (GPT's plan: reverse from
// the real touch). Log the hit view and its ancestor chain for taps
// on the live badge or in the fullscreen bottom-right, plus every
// view whose window frame covers the tap point (the drawing host
// may differ from the hit view). Also log the live badge's
// highlight transitions together with its glass child's state.
static IMP OriginalWindowHitTest;
static const void *YTKACEWindowTapLastAssociation =
    &YTKACEWindowTapLastAssociation;

static BOOL YTKACEIsLiveBadgeButton(UIView *view) {
    if (![NSStringFromClass(view.class) isEqualToString:@"YTQTMButton"]) {
        return NO;
    }
    if (![view isKindOfClass:UIButton.class]) return NO;
    NSString *title = [(UIButton *)view currentTitle];
    return [title isEqualToString:@"ライブ"] ||
        [view.accessibilityLabel isEqualToString:@"ライブ"];
}

static NSString *YTKACELayerBrief(CALayer *layer) {
    CGFloat bgA = -1.0;
    if (layer.backgroundColor != NULL) {
        bgA = CGColorGetAlpha(layer.backgroundColor);
    }
    return [NSString stringWithFormat:
        @"%@ f={%.0f,%.0f,%.0f,%.0f} bgA=%.2f cr=%.1f hid=%d op=%.2f ct=%d",
        NSStringFromClass(layer.class),
        layer.frame.origin.x, layer.frame.origin.y,
        layer.frame.size.width, layer.frame.size.height,
        bgA, layer.cornerRadius, layer.hidden ? 1 : 0, layer.opacity,
        layer.contents != nil ? 1 : 0];
}

static void YTKACEDiagCoverWalk(UIView *view, CGRect probe, int depth,
                                int *budget) {
    if (view == nil || depth > 12 || *budget <= 0) return;
    (*budget)--;
    CGRect wf = [view convertRect:view.bounds toView:nil];
    if (CGRectIntersectsRect(wf, probe) && !view.hidden && view.alpha > 0.01) {
        NSMutableArray<NSString *> *subs = [NSMutableArray array];
        for (CALayer *sub in view.layer.sublayers) {
            [subs addObject:YTKACELayerBrief(sub)];
            if (subs.count >= 6) break;
        }
        NSString *extra = @"";
        if ([view isKindOfClass:UIButton.class]) {
            UIButton *b = (UIButton *)view;
            extra = [NSString stringWithFormat:@" title=\"%@\" hi=%d sel=%d",
                b.currentTitle ?: @"", b.highlighted ? 1 : 0,
                b.selected ? 1 : 0];
        } else if ([view isKindOfClass:UILabel.class]) {
            extra = [NSString stringWithFormat:@" txt=\"%@\"",
                ((UILabel *)view).text ?: @""];
        }
        YTKACEDebugLogWrite(@"ovdiag",
            @"cover %p %@ wf={%.0f,%.0f,%.0f,%.0f} hid=%d a=%.2f acc=%@%@ subs: %@",
            view, NSStringFromClass(view.class),
            wf.origin.x, wf.origin.y, wf.size.width, wf.size.height,
            view.hidden ? 1 : 0, view.alpha,
            view.accessibilityIdentifier ?: @"-", extra,
            subs.count ? [subs componentsJoinedByString:@" | "] : @"none");
    }
    for (UIView *sub in view.subviews) {
        YTKACEDiagCoverWalk(sub, probe, depth + 1, budget);
    }
}

static UIView *YTKACEWindowHitTest(UIWindow *receiver, SEL selector,
                                   CGPoint point, UIEvent *event) {
    UIView *hit = nil;
    if (OriginalWindowHitTest != NULL) {
        hit = ((UIView *(*)(id, SEL, CGPoint, UIEvent *))OriginalWindowHitTest)(
            receiver, selector, point, event);
    }
    if (!YTKACEDebugLogsEnabled() || hit == nil) return hit;
    NSMutableArray<NSString *> *chain = [NSMutableArray array];
    UIView *liveBadge = nil;
    UIView *cursor = hit;
    int steps = 0;
    while (cursor != nil && steps < 16) {
        CGRect wf = [cursor convertRect:cursor.bounds toView:nil];
        [chain addObject:[NSString stringWithFormat:
            @"%@ %p wf={%.0f,%.0f,%.0f,%.0f} hid=%d a=%.2f",
            NSStringFromClass(cursor.class), cursor,
            wf.origin.x, wf.origin.y, wf.size.width, wf.size.height,
            cursor.hidden ? 1 : 0, cursor.alpha]];
        if (liveBadge == nil && YTKACEIsLiveBadgeButton(cursor)) {
            liveBadge = cursor;
        }
        cursor = cursor.superview;
        steps++;
    }
    CGSize w = receiver.bounds.size;
    BOOL bottomRight = w.width > w.height &&
        point.x > w.width * 0.62 && point.y > w.height * 0.68;
    if (liveBadge == nil && !bottomRight) return hit;
    NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
    NSNumber *last = objc_getAssociatedObject(receiver,
        YTKACEWindowTapLastAssociation);
    if (last != nil && now - last.doubleValue < 0.5) return hit;
    objc_setAssociatedObject(receiver, YTKACEWindowTapLastAssociation,
                             @(now), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    YTKACEDebugLogWrite(@"ovdiag",
        @"livetap point={%.0f,%.0f} hit=%@ livebadge=%p chain=%@",
        point.x, point.y, YTKACEDiagViewState(hit), liveBadge,
        [chain componentsJoinedByString:@" < "]);
    int budget = 4000;
    CGRect probe = CGRectInset(CGRectMake(point.x, point.y, 1, 1), -45, -45);
    YTKACEDiagCoverWalk(receiver, probe, 0, &budget);
    return hit;
}

static void YTKACELiveBadgeApplyGlass(UIView *button) {
    UIView *glass = nil;
    NSUInteger glassCount = 0;
    for (UIView *child in button.subviews) {
        if ([NSStringFromClass(child.class)
                isEqualToString:@"YTFrostedGlassView"]) {
            glass = child;
            glassCount++;
        }
    }
    if (glassCount != 1 || glass == nil) return;
    // v11: the live badge's pill is drawn by its only glass child.
    // Hide it at rest and restore it while highlighted, so the
    // stock press feedback still shows (v10k's rule). Captures show
    // the glass view takes no touches (userInteractionEnabled NO),
    // so hiding it cannot break the tap.
    BOOL wantHidden = ![button isKindOfClass:UIControl.class] ||
        !((UIControl *)button).highlighted;
    if (glass.hidden != wantHidden) glass.hidden = wantHidden;
}

static IMP OriginalLiveBadgeSetHighlighted;

static void YTKACELiveBadgeSetHighlighted(id receiver, SEL selector,
                                          BOOL highlighted) {
    if (OriginalLiveBadgeSetHighlighted != NULL) {
        ((void (*)(id, SEL, BOOL))OriginalLiveBadgeSetHighlighted)(
            receiver, selector, highlighted);
    }
    UIView *button = (UIView *)receiver;
    if (!YTKACEIsLiveBadgeButton(button)) return;
    YTKACELiveBadgeApplyGlass(button);
    if (YTKACEDebugLogsEnabled()) {
        UIView *glass = nil;
        for (UIView *child in button.subviews) {
            if ([NSStringFromClass(child.class)
                    isEqualToString:@"YTFrostedGlassView"]) {
                glass = child;
                break;
            }
        }
        YTKACEDebugLogWrite(@"ovdiag",
            @"livebadge hi=%d btn=%p glass=%p glassstate=%@",
            highlighted ? 1 : 0, button, glass,
            YTKACEDiagViewState(glass));
    }
}

static void YTKACELiveChipBackgroundsIn(UIView *view, NSUInteger depth,
                                        BOOL inBar) {
    if (view == nil || depth > 10) return;
    if ([NSStringFromClass(view.class)
            isEqualToString:@"YTInlinePlayerBarContainerView"]) {
        inBar = YES;
    }
    if (inBar && YTKACEIsLiveBadgeButton(view)) {
        YTKACELiveBadgeApplyGlass(view);
    }
    if ([NSStringFromClass(view.class)
            isEqualToString:@"YTMutedPlaybackButtonView"] &&
        [NSStringFromClass(view.superview.class)
            isEqualToString:@"YTWatchPlayerControlsRightIcons"] &&
        !view.hidden) {
        // v11b: the stock unmute button shown while playback is
        // muted. The user asked for it gone entirely; the class and
        // its direct parent identify it (GPT's rule). Width and
        // position are left alone, so the fullscreen button next
        // to it keeps its place.
        view.hidden = YES;
    }
    if ([view.accessibilityIdentifier
            isEqualToString:@"id.livechat.fullscreen_entrypoint"]) {
        UIView *glass = nil;
        NSUInteger glassCount = 0;
        for (UIView *child in view.subviews) {
            if ([NSStringFromClass(child.class)
                    isEqualToString:@"YTFrostedGlassView"]) {
                glass = child;
                glassCount++;
            }
        }
        // v11: the viewer-count chip (the fullscreen live chat
        // entrypoint) draws its pill with this one glass child. The
        // dot, icon and count are ASDK layers of the host view, and
        // its press feedback is drawn there too, so hiding the
        // glass removes only the pill.
        if (glassCount == 1 && glass != nil && !glass.hidden) {
            glass.hidden = YES;
        }
    }
    for (UIView *subview in view.subviews) {
        YTKACELiveChipBackgroundsIn(subview, depth + 1, inBar);
    }
}

static void YTKACELiveChipBackgrounds(UIView *view) {
    YTKACELiveChipBackgroundsIn(view, 0, NO);
}

static BOOL YTKACEDiagSubtreeHasPremiumLabel(UIView *view, int depth) {
    if (depth > 6) return NO;
    if ([view isKindOfClass:UILabel.class] &&
        [((UILabel *)view).text containsString:@"Premium"]) return YES;
    if ([view isKindOfClass:UIControl.class] &&
        [((UIControl *)view).accessibilityLabel containsString:@"Premium"]) return YES;
    for (UIView *subview in view.subviews) {
        if (YTKACEDiagSubtreeHasPremiumLabel(subview, depth + 1)) return YES;
    }
    return NO;
}

static UIView *YTKACEDiagFindPremiumControl(UIView *view, int depth) {
    if (depth > 14) return nil;
    if ([view isKindOfClass:UIControl.class] && YTKACEDiagSubtreeHasPremiumLabel(view, 0)) {
        return view;
    }
    for (UIView *subview in view.subviews) {
        UIView *hit = YTKACEDiagFindPremiumControl(subview, depth + 1);
        if (hit != nil) return hit;
    }
    return nil;
}

static UIViewController *YTKACEDiagFrontController(void) {
    UIWindow *window = nil;
    UIWindow *firstWindow = nil;
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class]) continue;
        for (UIWindow *candidate in ((UIWindowScene *)scene).windows) {
            if (firstWindow == nil) firstWindow = candidate;
            if (candidate.isKeyWindow) window = candidate;
        }
    }
    if (window == nil) window = firstWindow;
    UIViewController *top = window.rootViewController;
    for (int i = 0; i < 6 && top != nil; i++) {
        if (top.presentedViewController != nil) {
            top = top.presentedViewController;
        } else if ([top isKindOfClass:UINavigationController.class] &&
                   ((UINavigationController *)top).visibleViewController != nil) {
            top = ((UINavigationController *)top).visibleViewController;
        } else if ([top isKindOfClass:UITabBarController.class] &&
                   ((UITabBarController *)top).selectedViewController != nil) {
            top = ((UITabBarController *)top).selectedViewController;
        } else {
            break;
        }
    }
    return top;
}

static NSTimeInterval YTKACEDiagLastHeaderDump = 0.0;

static void YTKACEDiagHeaderTick(void) {
    if (!YTKACEDebugLogsEnabled()) return;
    NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
    if (now - YTKACEDiagLastHeaderDump < 30.0) return;
    UIViewController *front = YTKACEDiagFrontController();
    if (front == nil || !front.isViewLoaded || front.view.window == nil) return;
    UIView *hit = YTKACEDiagFindPremiumControl(front.view, 0);
    if (hit == nil) return;
    YTKACEDiagLastHeaderDump = now;
    NSMutableArray<NSString *> *lines = [NSMutableArray array];
    [lines addObject:[NSString stringWithFormat:@"=== capture header %@ front=%@ hit=%p ===",
        NSDate.date, NSStringFromClass(front.class), hit]];
    for (UIView *node = hit; node != nil; node = node.superview) {
        [lines addObject:[NSString stringWithFormat:@"chain %@",
            YTKACEDiagLineForView(node, front.view)]];
        if (node == front.view) break;
    }
    UIView *dumpRoot = hit;
    for (int i = 0; i < 3 && dumpRoot.superview != nil; i++) dumpRoot = dumpRoot.superview;
    int budget = 300;
    YTKACEDiagDumpView(dumpRoot, front.view, 0, lines, &budget);
    if (budget <= 0) [lines addObject:@"(dump truncated)"];
    for (NSString *line in lines) YTKACEDebugLogWrite(@"ovdiag", @"%@", line);
}

static void YTKACEDiagStartHeaderTimer(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        dispatch_async(dispatch_get_main_queue(), ^{
            [NSTimer scheduledTimerWithTimeInterval:8.0 repeats:YES
                block:^(NSTimer *timer) {
                    (void)timer;
                    YTKACEDiagHeaderTick();
                }];
        });
    });
}

// YTLite's only dimming hook, carried over: YouTube's overlay background
// takes a gradient flag, so ask for the plain background instead. If the
// method is gone in this YouTube version the install below just fails
// and the layout hook's scrim flattening remains as the fallback.
static void YTKACEOverlaySetBackgroundVisible(id receiver, SEL selector, BOOL visible, BOOL gradient) {
    // gradient is intentionally ignored: always force the plain background.
    (void)gradient;
    if (OriginalSetBackgroundVisible != NULL) {
        ((void (*)(id, SEL, BOOL, BOOL))OriginalSetBackgroundVisible)(receiver, selector, visible, NO);
    }
    // Restyle the scrim at the moment YouTube shows it, not only on
    // the next layout pass.
    if ([receiver isKindOfClass:UIView.class] &&
        !YTKACEOverlayPreference(@"YTKACE.Preference.Overlay.DimmingRemoved")) {
        YTKACEFlattenOverlayScrim((UIView *)receiver);
    }
}

static void YTKACEVideoOverlayLayout(UIView *receiver, SEL selector) {
    if (OriginalVideoOverlayLayout != NULL) {
        ((void (*)(id, SEL))OriginalVideoOverlayLayout)(receiver, selector);
    }
    YTKACEApplyOverlaySelectors(receiver);
    YTKACEApplyProductVisibility(receiver);
    if (YTKACEOverlayPreference(@"YTKACE.Preference.Overlay.DimmingRemoved")) {
        UIView *scrim = YTKACEOverlayScrimView(receiver);
        if (scrim != nil) YTKACESetOverlayHidden(scrim, YES);
    } else {
        YTKACEFlattenOverlayScrim(receiver);
    }
    YTKACEHideBottomPillGlass(receiver);
    YTKACEChapterTitleBackground(receiver);
    YTKACELiveChipBackgrounds(receiver);
    YTKACEShrinkTransportGlyphs(receiver);
    YTKACEDiagLayoutCapture(receiver);
    YTKACEDiagScrubCheck(receiver);
}

static void YTKACEDidUpdatePlayerOverlayContent(id receiver, SEL selector,
                                                 id provider, id overlay) {
    YTKACEForwardProductOverlay(receiver, selector, provider, overlay,
                                 OriginalDidUpdatePlayerOverlayContent);
    // A layout change rebuilds the overlay's buttons; capture the new
    // tree (debug logging only) so a bad rebuild can be told apart from
    // a bad write on our side.
    UIView *view = [overlay isKindOfClass:UIView.class] ? overlay :
        ([receiver isKindOfClass:UIView.class] ? (UIView *)receiver : nil);
    if (view != nil &&
        [NSStringFromClass(view.class) containsString:@"VideoPlayerOverlayView"]) {
        YTKACEDiagDidUpdateCapture(view);
    }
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
    if (![identifier isKindOfClass:NSString.class] || ![identifier isEqualToString:@"watermark_image"]) return;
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
        YTKACEDimension value = {1, 0};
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

static BOOL YTKACEFullscreenGroupHasButtonID(id group, NSString *identifier) {
    for (id slot in YTKACEFullscreenChildren(group)) {
        if ([YTKACEFullscreenID(YTKACEFullscreenButton(slot)) isEqualToString:identifier]) return YES;
    }
    return NO;
}

// Width a group node currently occupies, from its own frame or its
// loaded view. Zero for groups that never materialised (empty
// groups have neither a frame nor a host view).
static CGFloat YTKACEFullscreenNodeWidth(id node) {
    SEL frameSel = NSSelectorFromString(@"frame");
    if ([node respondsToSelector:frameSel]) {
        CGRect frame = ((CGRect (*)(id, SEL))objc_msgSend)(node, frameSel);
        if (frame.size.width > 0.0) return (CGFloat)frame.size.width;
    }
    SEL loadedSel = NSSelectorFromString(@"isNodeLoaded");
    SEL viewSel = NSSelectorFromString(@"view");
    if ([node respondsToSelector:loadedSel] &&
        ((BOOL (*)(id, SEL))objc_msgSend)(node, loadedSel) &&
        [node respondsToSelector:viewSel]) {
        id view = ((id (*)(id, SEL))objc_msgSend)(node, viewSel);
        if ([view isKindOfClass:UIView.class]) {
            return (CGFloat)CGRectGetWidth(((UIView *)view).bounds);
        }
    }
    return 0.0;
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
    for (id slot in slots) {
        if (![sequence containsObject:slot]) [sequence addObject:slot];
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
    BOOL hideMore = YTKACEFeatureEnabled(@"YTKACE.Preference.Overlay.MoreVideosHidden");
    if (pill == nil) {
        // Live bars have no like pill, so the collapse loop below
        // never runs and More Videos used to leak through on live.
        // Run this path only for the confirmed live configuration:
        // some group must carry the live chat toggle button. A VOD
        // bar whose pill is built from generic id.elements.button
        // slots fails the pill search too, and collapsing its
        // groups erased the whole bar (v11 regression) — with no
        // chat group present, keep the stock do-nothing return.
        BOOL hasChat = NO;
        for (id group in groups) {
            if (YTKACEFullscreenGroupHasButtonID(group,
                    @"id.player.chat.toggle.button")) {
                hasChat = YES;
                break;
            }
        }
        if (YTKACEDebugLogsEnabled()) {
            NSMutableArray<NSString *> *desc = [NSMutableArray array];
            for (id group in groups) {
                NSMutableArray<NSString *> *ids = [NSMutableArray array];
                for (id slot in YTKACEFullscreenChildren(group)) {
                    [ids addObject:YTKACEFullscreenID(
                        YTKACEFullscreenButton(slot)) ?: @"-"];
                }
                [desc addObject:[ids componentsJoinedByString:@","]];
            }
            YTKACEDebugLogWrite(@"fsbar",
                @"nopill groups=%lu hideMore=%d chat=%d [%@]",
                (unsigned long)groups.count, hideMore ? 1 : 0,
                hasChat ? 1 : 0,
                [desc componentsJoinedByString:@" | "]);
        }
        if (hasChat) {
            BOOL liveChanged = NO;
            for (id group in groups) {
                if (YTKACEFullscreenChildren(group).count == 0) continue;
                if (YTKACEFullscreenGroupHasButtonID(group,
                        @"id.player.chat.toggle.button")) continue;
                liveChanged |= YTKACEFullscreenCollapse(group, hideMore);
            }
            if (liveChanged) YTKACEFullscreenRelayout(root);
        } else if (groups.count > 1) {
            // Generic-ID bars (some VODs, chat-less live): group 0
            // is the engagement pill built from generic slots, so
            // the pill search missed it and the More Videos segment
            // behind it is never collapsed. Identify the segment
            // directly (v11d, from the 2026-12-03 capture): a later
            // group with no button in any slot but a materialised
            // frame — the right-side host with the label/thumb.
            // Fire only when exactly one such group exists.
            BOOL genChanged = NO;
            // Re-apply our state to groups collapsed here before,
            // so turning the setting off restores them even though
            // a collapsed group no longer has a frame to find.
            for (NSUInteger i = 1; i < groups.count; i++) {
                if (objc_getAssociatedObject(groups[i],
                        YTKACEFullscreenCollapsedKey) != nil) {
                    genChanged |= YTKACEFullscreenCollapse(groups[i],
                                                            hideMore);
                }
            }
            if (hideMore) {
                BOOL pillHasButton = NO;
                for (id slot in YTKACEFullscreenChildren(groups[0])) {
                    if (YTKACEFullscreenButton(slot) != nil) {
                        pillHasButton = YES;
                        break;
                    }
                }
                id segment = nil;
                NSUInteger segmentIndex = NSNotFound;
                NSUInteger candidates = 0;
                if (pillHasButton) {
                    for (NSUInteger i = 1; i < groups.count; i++) {
                        id group = groups[i];
                        BOOL hasButton = NO;
                        for (id slot in
                                 YTKACEFullscreenChildren(group)) {
                            if (YTKACEFullscreenButton(slot) != nil) {
                                hasButton = YES;
                                break;
                            }
                        }
                        if (hasButton) continue;
                        if (YTKACEFullscreenNodeWidth(group) <= 0.0) {
                            continue;
                        }
                        segment = group;
                        segmentIndex = i;
                        candidates++;
                    }
                }
                BOOL fired = candidates == 1 && segment != nil;
                if (fired) {
                    genChanged |= YTKACEFullscreenCollapse(segment, YES);
                }
                if (YTKACEDebugLogsEnabled()) {
                    YTKACEDebugLogWrite(@"fsbar",
                        @"genseg pillbtn=%d cand=%lu fired=%d seg=%lu",
                        pillHasButton ? 1 : 0,
                        (unsigned long)candidates, fired ? 1 : 0,
                        (unsigned long)(fired ? segmentIndex : 0));
                }
            }
            if (genChanged) YTKACEFullscreenRelayout(root);
        }
        return;
    }
    BOOL changed = NO;
    for (id group in groups) {
        if (group == pill || YTKACEFullscreenChildren(group).count == 0) continue;
        changed |= YTKACEFullscreenCollapse(group, hideMore);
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
    for (NSString *name in YTKACEFullscreenBarNames() ?: @[]) {
        if (![@[@"Like", @"Dislike", @"Save", @"Share"] containsObject:name]) {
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

static void YTKACEFullscreenActionsLayout(UIView *receiver, SEL selector) {
    if (OriginalFullscreenActionsLayout != NULL) {
        ((void (*)(id, SEL))OriginalFullscreenActionsLayout)(receiver, selector);
    }
    YTKACEApplyHidden(receiver, YTKACEFullscreenActionsKey);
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
    YTKACEInstallInstanceHook(@"YTEngagementPanelViewControllerManager",
                              @"createNavigationControllerWithRootShowCommand:parentResponder:delegate:",
                              (IMP)YTKACECreatePanelNavigation, &OriginalCreatePanelNavigation);
    YTKACEInstallInstanceHook(@"ELMTextNode", @"__setNodeController:",
                              (IMP)YTKACETextNodeSetNodeController,
                              &OriginalTextNodeSetNodeController);
    YTKACEInstallInstanceHook(@"YTFullscreenActionsView", @"layoutSubviews",
                              (IMP)YTKACEFullscreenActionsLayout,
                              &OriginalFullscreenActionsLayout);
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
        for (UIView *subview in overlay.subviews) {
            if (subview != stack) {
                YTKACEApplyOverlayTree(subview);
            }
        }
        YTKACEApplyOverlaySelectors(overlay);
        YTKACEApplyProductVisibility(overlay);
        YTKACEApplyPreviousNextVisibility(
            overlay,
            YTKACEFeatureEnabled(@"YTKACE.Preference.Overlay.PreviousNextHidden"));
    });
    YTKACEInstallInstanceHook(@"YTMainAppVideoPlayerOverlayView",
                              @"layoutSubviews",
                              (IMP)YTKACEVideoOverlayLayout,
                              &OriginalVideoOverlayLayout);
    YTKACEInstallInstanceHook(@"YTMainAppVideoPlayerOverlayView",
                              @"hitTest:withEvent:",
                              (IMP)YTKACEOverlayHitTest,
                              &OriginalOverlayHitTest);
    YTKACEInstallInstanceHook(@"UIWindow",
                              @"hitTest:withEvent:",
                              (IMP)YTKACEWindowHitTest,
                              &OriginalWindowHitTest);
    YTKACEInstallInstanceHook(@"YTQTMButton",
                              @"setHighlighted:",
                              (IMP)YTKACELiveBadgeSetHighlighted,
                              &OriginalLiveBadgeSetHighlighted);
    YTKACEInstallInstanceHook(@"YTLightweightQTMButton",
                              @"setHighlighted:",
                              (IMP)YTKACEChapterSetHighlighted,
                              &OriginalChapterSetHighlighted);
    YTKACEInstallInstanceHook(@"YTMainAppVideoPlayerOverlayView",
                              @"setBackgroundVisible:isGradientBackground:",
                              (IMP)YTKACEOverlaySetBackgroundVisible,
                              &OriginalSetBackgroundVisible);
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
    YTKACEDiagStartHeaderTimer();
}
