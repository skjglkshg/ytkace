#include "../../Runtime/LayoutWork.hpp"
#import "../../YTKACE.h"
#import "../../Runtime/Hooking.h"
#import "../../Runtime/Localization.h"
#import "../../Runtime/Preferences.h"
#import "../Downloads/DownloadLog.h"
#import "AiSList.h"

#import <UIKit/UIKit.h>
#import <math.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <stdatomic.h>

static BOOL YTKACEShortsSuggestionPillHidden(void) {
    id stored = [NSUserDefaults.standardUserDefaults objectForKey:@"YTKACE.Preference.Shorts.SuggestionPillHidden"];
    if (stored == nil) {
        BOOL legacy = [NSUserDefaults.standardUserDefaults boolForKey:@"YTKACE.Preference.Overlay.CommentPreviewsHidden"];
        [NSUserDefaults.standardUserDefaults setBool:legacy forKey:@"YTKACE.Preference.Shorts.SuggestionPillHidden"];
    }
    return YTKACEFeatureEnabled(@"YTKACE.Preference.Shorts.SuggestionPillHidden");
}

static IMP OriginalDisplayViewDidMove;
static IMP OriginalActionCellPrepareForReuse;
static IMP OriginalDisplayViewSetIdentifier;
static IMP OriginalAddSections;
static IMP OriginalSectionControllers;
static IMP OriginalEnableSubheaderBar;
static IMP OriginalChipBarUpdate;
static IMP OriginalChipCloudSetEntry;
static IMP OriginalSubsChipFilter;
static IMP OriginalChipCloudLayout;
static IMP OriginalSubsSetChipFilterView;
static IMP OriginalMaximumSubheaderHeight;
static IMP OriginalMaximumSubheaderHeightGetter;
static IMP OriginalSubheaderDefaultHeight;
static IMP OriginalSetHeaderHeights;
static IMP OriginalShouldHideSubheader;
static IMP OriginalPaidContentLayout;
static IMP OriginalPaidContentDidAppear;
static IMP OriginalPaidContentPlaybackStarted;
static IMP OriginalSetPaidContentPlayerData;
static IMP OriginalSetPaidContentRenderer;
static IMP OriginalHasPaidContentOverlay;
static IMP OriginalPaidContentOverlay;
static IMP OriginalOverlayPaidContentPlayerData;
static IMP OriginalInlinePaidContentPlayerData;
static IMP OriginalDidInsertPlayerOverlay;
static IMP OriginalScrollableActionButtonsArray;
static IMP OriginalScrollableActionBarButtonsArray;
static IMP OriginalScrollableButtonsArray;
static IMP OriginalScrollableActionsArray;
static IMP OriginalActionButtonsArray;
static IMP OriginalActionBarButtonsArray;
static IMP OriginalButtonsArray;
static IMP OriginalActionsArray;
static IMP OriginalActionViewDidMove;
static IMP OriginalActionsViewDidMove;
static IMP OriginalActionCellDidMove;
static IMP OriginalCreateActionViews;
static IMP OriginalActionCellControllerInit;
static IMP OriginalActionCellSize;
static IMP OriginalActionCellSizeWithInsets;
static IMP OriginalASCollectionViewLayout;
static char feedNameKey, feedProbeKey;
static NSHashTable<UICollectionView *> *observedFeeds;
static void YTKACERecordFeedReuse(UIView *cell);
static IMP OriginalFeedReload;
static void YTKACEObserveFeed(UICollectionView *feed, BOOL reload);
static void YTKACEFeedReload(UICollectionView *feed, SEL selector);
static void YTKACEFeedDidLayout(UICollectionView *feed);
static IMP OriginalContentHostCellLayout;
static const void *YTKACEContentHiddenAssociation = &YTKACEContentHiddenAssociation;
static const void *YTKACEHostCellAssociation = &YTKACEHostCellAssociation;
static _Atomic NSUInteger YTKACEHostCellCount;
static NSString *YTKACENormalizedDescription(id object);
static const void *YTKACEActionCellPreferenceAssociation =
    &YTKACEActionCellPreferenceAssociation;
static const void *YTKACEActionLayoutRefreshAssociation =
    &YTKACEActionLayoutRefreshAssociation;
static const void *YTKACEActionGroupCompactAssociation =
    &YTKACEActionGroupCompactAssociation;
static BOOL YTKACEContentContains(NSString *token,
                                  NSArray<NSString *> *needles);
static id YTKACEContentValue(id object, NSString *key);
static NSArray<NSString *> *YTKACEProductsMarkers(void);
static BOOL YTKACEHideTopics(void);
static BOOL YTKACEEnsureStructuralActionHook(void);
static BOOL YTKACEEnsureActionCellControllerHooks(void);
static BOOL YTKACEEnsureActionCollectionLayoutHook(void);

static BOOL YTKACEViewIsInsideWatchActionBar(UIView *view) {
    for (UIView *candidate = view; candidate != nil; candidate = candidate.superview) {
        NSString *identifier = [candidate.accessibilityIdentifier lowercaseString] ?: @"";
        NSString *className = NSStringFromClass(candidate.class) ?: @"";
        if ([identifier containsString:@"scrollable_action_bar"] ||
            [className containsString:@"SlimVideoScrollableDetailsActionsView"] ||
            [className containsString:@"SlimVideoScrollableActionBarCell"]) {
            return YES;
        }
        // Small collections also host the swipeable Hype/comment preview.
        // Only match a watch action row, never the preview's buttons.
        if ([className containsString:@"SlimVideoDetailsActionView"]) return YES;
        if ([className containsString:@"Comment"] || [className containsString:@"Carousel"] ||
            [identifier containsString:@"comments_entry_point"] ||
            [identifier containsString:@"comments_composite"]) return NO;
    }
    return NO;
}

static NSString *YTKACEActionPreference(id item) {
    NSString *token = [[[NSString stringWithFormat:@"%@ %@",
        NSStringFromClass([item class]), YTKACENormalizedDescription(item)] lowercaseString]
        stringByReplacingOccurrencesOfString:@"." withString:@"_"];
    static NSArray<NSArray<NSString *> *> *rules;
    static dispatch_once_t rulesOnce;
    dispatch_once(&rulesOnce, ^{
        rules = @[
            @[@"YTKACE.Preference.ActionBar.DislikeHidden", @"dislike"],
            @[@"YTKACE.Preference.ActionBar.ShareHidden", @"share"],
            @[@"YTKACE.Preference.ActionBar.DownloadHidden", @"offline", @"download"],
            @[@"YTKACE.Preference.ActionBar.SaveHidden", @"save", @"add_to"],
            @[@"YTKACE.Preference.ActionBar.ClipHidden", @"clip"],
            @[@"YTKACE.Preference.ActionBar.RemixHidden", @"remix"],
            @[@"YTKACE.Preference.ActionBar.ThanksHidden", @"thanks"],
            @[@"YTKACE.Preference.ActionBar.HypeHidden", @"hype"],
            @[@"YTKACE.Preference.ActionBar.ReportHidden", @"id_player_watch_flag_button", @"report"],
            @[@"YTKACE.Preference.ActionBar.AskHidden", @"ask", @"gemini"],
            @[@"YTKACE.Preference.ActionBar.OverflowHidden", @"overflow"],
            @[@"YTKACE.Preference.ActionBar.LikeHidden", @"like"]
        ];
    });
    for (NSArray<NSString *> *rule in rules) {
        for (NSUInteger index = 1; index < rule.count; index++) {
            if ([token containsString:rule[index]]) return rule.firstObject;
        }
    }
    return nil;
}

static BOOL YTKACEAnyActionPreferenceEnabled(void) {
    for (NSString *key in @[
        @"YTKACE.Preference.ActionBar.LikeHidden",
        @"YTKACE.Preference.ActionBar.DislikeHidden",
        @"YTKACE.Preference.ActionBar.ShareHidden",
        @"YTKACE.Preference.ActionBar.DownloadHidden",
        @"YTKACE.Preference.ActionBar.SaveHidden",
        @"YTKACE.Preference.ActionBar.ClipHidden",
        @"YTKACE.Preference.ActionBar.RemixHidden",
        @"YTKACE.Preference.ActionBar.ThanksHidden",
        @"YTKACE.Preference.ActionBar.HypeHidden",
        @"YTKACE.Preference.ActionBar.ReportHidden",
        @"YTKACE.Preference.ActionBar.AskHidden",
        @"YTKACE.Preference.ActionBar.OverflowHidden"
    ]) {
        if (YTKACEFeatureEnabled(key)) return YES;
    }
    return NO;
}

static NSString *YTKACEIconPreferenceInView(UIView *view);

static NSString *YTKACEActionPreferenceForView(UIView *view) {
    if (view == nil || !YTKACEViewIsInsideWatchActionBar(view)) return nil;
    for (NSString *name in @[@"entry", @"renderer", @"buttonRenderer",
                             @"model", @"elementRenderer"]) {
        SEL selector = NSSelectorFromString(name);
        if (![view respondsToSelector:selector]) continue;
        id related = ((id (*)(id, SEL))objc_msgSend)(view, selector);
        if (related == nil || [related isKindOfClass:UIView.class]) continue;
        NSString *preference = YTKACEActionPreference(related);
        if (preference.length != 0) {
            return preference;
        }
    }
    NSString *token = [[[NSString stringWithFormat:@"%@ %@",
        NSStringFromClass(view.class), view.accessibilityIdentifier ?: @""]
        lowercaseString]
        stringByReplacingOccurrencesOfString:@"." withString:@"_"];
    NSString *wide = [[NSString stringWithFormat:@"%@ %@", token,
        view.accessibilityLabel ?: @""] lowercaseString];
    static NSArray<NSArray<NSString *> *> *rules;
    static dispatch_once_t rulesOnce;
    dispatch_once(&rulesOnce, ^{
        rules = @[
            @[@"YTKACE.Preference.ActionBar.DislikeHidden", @"id_video_dislike_button", @"dislike"],
            @[@"YTKACE.Preference.ActionBar.ShareHidden", @"id_video_share_button", @"share"],
            @[@"YTKACE.Preference.ActionBar.DownloadHidden", @"offline", @"download"],
            @[@"YTKACE.Preference.ActionBar.SaveHidden", @"save", @"add_to"],
            @[@"YTKACE.Preference.ActionBar.ClipHidden", @"clip"],
            @[@"YTKACE.Preference.ActionBar.RemixHidden", @"remix"],
            @[@"YTKACE.Preference.ActionBar.ThanksHidden", @"thanks"],
            @[@"YTKACE.Preference.ActionBar.HypeHidden", @"hype"],
            @[@"YTKACE.Preference.ActionBar.ReportHidden", @"id_player_watch_flag_button", @"report"],
            @[@"YTKACE.Preference.ActionBar.AskHidden", @"ask", @"gemini"],
            @[@"YTKACE.Preference.ActionBar.LikeHidden", @"id_video_like_button", @"like"]
        ];
    });
    BOOL dislikeToken = [token containsString:@"dislike"] ||
        [wide containsString:@"dislike"];
    for (NSArray<NSString *> *rule in rules) {
        if (dislikeToken &&
            [rule.firstObject isEqualToString:
                @"YTKACE.Preference.ActionBar.LikeHidden"]) {
            continue;
        }
        for (NSUInteger index = 1; index < rule.count; index++) {
            if ([token containsString:rule[index]]) {
                return rule.firstObject;
            }
        }
    }
    NSString *iconPreference = YTKACEIconPreferenceInView(view);
    if (iconPreference.length != 0) return iconPreference;
    for (NSArray<NSString *> *rule in rules) {
        if (dislikeToken &&
            [rule.firstObject isEqualToString:
                @"YTKACE.Preference.ActionBar.LikeHidden"]) {
            continue;
        }
        for (NSUInteger index = 1; index < rule.count; index++) {
            if ([wide containsString:rule[index]]) {
                return rule.firstObject;
            }
        }
    }
    return nil;
}

static void YTKACECreateActionViews(id receiver, SEL selector,
                                    NSArray *renderers) {
    NSArray *filtered = renderers;
    if ([renderers isKindOfClass:NSArray.class] &&
        renderers.count != 0 && YTKACEAnyActionPreferenceEnabled()) {
        NSMutableArray *kept = [NSMutableArray arrayWithCapacity:renderers.count];
        for (id renderer in renderers) {
            NSString *preference = YTKACEActionPreference(renderer);
            if (preference.length != 0 && YTKACEFeatureEnabled(preference)) {
                continue;
            }
            [kept addObject:renderer];
        }
        if (kept.count != renderers.count) filtered = kept;
    }
    if (OriginalCreateActionViews != NULL) {
        ((void (*)(id, SEL, id))OriginalCreateActionViews)(
            receiver, selector, filtered);
    }
}

static void YTKACEEnsureActionCellReuseHook(void);

static BOOL YTKACEEnsureStructuralActionHook(void) {
    YTKACEEnsureActionCellReuseHook();
    if (OriginalCreateActionViews != NULL) return YES;

    BOOL installed = YTKACEInstallInstanceHook(
        @"YTSlimVideoScrollableDetailsActionsView",
        @"createActionViewsFromSupportedRenderers:",
        (IMP)YTKACECreateActionViews,
        &OriginalCreateActionViews
    );
    if (installed && OriginalCreateActionViews != NULL) return YES;
    return NO;
}

static NSString *YTKACEActionPreferenceForController(id controller) {
    NSString *cached = objc_getAssociatedObject(
        controller, YTKACEActionCellPreferenceAssociation);
    if (cached.length != 0) return cached;

    for (Class cls = [controller class]; cls != Nil; cls = class_getSuperclass(cls)) {
        unsigned int count = 0;
        Ivar *ivars = class_copyIvarList(cls, &count);
        for (unsigned int index = 0; index < count; index++) {
            const char *type = ivar_getTypeEncoding(ivars[index]);
            const char *name = ivar_getName(ivars[index]);
            if (type == NULL || type[0] != '@' || name == NULL) continue;
            NSString *ivarName = [[NSString stringWithUTF8String:name] lowercaseString];
            if (![ivarName containsString:@"entry"] &&
                ![ivarName containsString:@"render"] &&
                ![ivarName containsString:@"button"] &&
                ![ivarName containsString:@"cell"]) {
                continue;
            }
            id value = object_getIvar(controller, ivars[index]);
            if (value == nil) continue;
            NSString *preference = [value isKindOfClass:UIView.class]
                ? YTKACEActionPreferenceForView(value)
                : YTKACEActionPreference(value);
            if (preference.length == 0) continue;
            free(ivars);
            objc_setAssociatedObject(controller,
                                     YTKACEActionCellPreferenceAssociation,
                                     preference,
                                     OBJC_ASSOCIATION_COPY_NONATOMIC);
            return preference;
        }
        free(ivars);
    }
    return nil;
}

static id YTKACEActionCellControllerInit(id receiver, SEL selector,
                                          id entry, id parentResponder) {
    id result = OriginalActionCellControllerInit == NULL ? receiver :
        ((id (*)(id, SEL, id, id))OriginalActionCellControllerInit)(
            receiver, selector, entry, parentResponder);
    NSString *preference = YTKACEActionPreference(entry);
    if (result != nil && preference.length != 0) {
        objc_setAssociatedObject(result,
                                 YTKACEActionCellPreferenceAssociation,
                                 preference,
                                 OBJC_ASSOCIATION_COPY_NONATOMIC);
    }
    return result;
}

static NSArray<NSString *> *YTKACEActionButtonIdentifiers(UIView *view);
static BOOL YTKACEIsActionButtonIdentifier(NSString *identifier);

// YouTube's server-driven buttons (Ask, Report, ...) have no identifier and a
// translated label, but every icon is loaded by a fixed resource name such as
// "youtube_fill_experimental/spark_24pt". Remember that name on the image node
// that asked for it, so buttons can be matched in any language.
static IMP OriginalLocalImage;
static IMP OriginalResourceImage;
static IMP OriginalResourceImageBoost;
extern "C" void YTKACEShortsTopBarChildMoved(UIView *view);

static __thread void *YTKACELoadingImageNode;
static const void *YTKACEIconNameAssociation = &YTKACEIconNameAssociation;

static BOOL YTKACEIsShortsTopBarIcon(NSString *name) {
    NSString *icon = name.lastPathComponent.lowercaseString;
    return [icon hasPrefix:@"bubble_stack"] || [icon containsString:@"search"];
}

static void YTKACETagLoadingNode(NSString *name) {
    void *node = YTKACELoadingImageNode;
    if (node == NULL || ![name isKindOfClass:NSString.class]) return;
    objc_setAssociatedObject((__bridge id)node, YTKACEIconNameAssociation,
                             name, OBJC_ASSOCIATION_COPY_NONATOMIC);
    // The icon can arrive after the button is on screen.
    if (YTKACEIsShortsTopBarIcon(name)) {
        __weak id weakNode = (__bridge id)node;
        [NSOperationQueue.mainQueue addOperationWithBlock:^{
            id strongNode = weakNode;
            if (strongNode == nil ||
                !((BOOL (*)(id, SEL))objc_msgSend)(strongNode, NSSelectorFromString(@"isNodeLoaded"))) return;
            UIView *view = ((UIView *(*)(id, SEL))objc_msgSend)(strongNode, NSSelectorFromString(@"view"));
            if (view.window != nil) YTKACEShortsTopBarChildMoved(view);
        }];
    }
}

extern "C" NSString *YTKACEElementIconName(UIView *view) {
    if (![view respondsToSelector:NSSelectorFromString(@"asyncdisplaykit_node")]) return nil;
    id node = ((id (*)(id, SEL))objc_msgSend)(view, NSSelectorFromString(@"asyncdisplaykit_node"));
    return node == nil ? nil : objc_getAssociatedObject(node, YTKACEIconNameAssociation);
}

static id YTKACELocalImage(id node, SEL selector, const void *image,
                           BOOL *boosted) {
    void *previous = YTKACELoadingImageNode;
    YTKACELoadingImageNode = (__bridge void *)node;
    id result = ((id (*)(id, SEL, const void *, BOOL *))OriginalLocalImage)(
        node, selector, image, boosted);
    YTKACELoadingImageNode = previous;
    return result;
}

static id YTKACEResourceImage(id loader, SEL selector, NSString *name,
                              id color, id bundle) {
    YTKACETagLoadingNode(name);
    return ((id (*)(id, SEL, id, id, id))OriginalResourceImage)(
        loader, selector, name, color, bundle);
}

static id YTKACEResourceImageBoost(id loader, SEL selector, NSString *name,
                                   id color, id bundle, float ratio) {
    YTKACETagLoadingNode(name);
    return ((id (*)(id, SEL, id, id, id, float))OriginalResourceImageBoost)(
        loader, selector, name, color, bundle, ratio);
}

static void YTKACEEnsureIconNameHooks(void);
extern "C" void YTKACEEnsureElementIconNames(void) { YTKACEEnsureIconNameHooks(); }

static void YTKACEEnsureIconNameHooks(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        Class node = NSClassFromString(@"ELMImageNode");
        Method local = node == Nil ? NULL : class_getInstanceMethod(node,
            NSSelectorFromString(@"localImageWithImage:boosted:"));
        const char *types = local == NULL ? NULL : method_getTypeEncoding(local);
        // Only hook the shape this was written for: (const void *, BOOL *).
        if (types == NULL || strcmp(types, "@32@0:8r^v16^B24") != 0) return;
        YTKACEInstallInstanceHook(@"YTELMResourceLoaderImpl",
                                  @"imageWithName:color:bundleId:",
                                  (IMP)YTKACEResourceImage,
                                  &OriginalResourceImage);
        YTKACEInstallInstanceHook(@"YTELMResourceLoaderImpl",
                                  @"imageWithName:color:bundleId:hdrUIBoostRatio:",
                                  (IMP)YTKACEResourceImageBoost,
                                  &OriginalResourceImageBoost);
        YTKACEInstallInstanceHook(@"ELMImageNode",
                                  @"localImageWithImage:boosted:",
                                  (IMP)YTKACELocalImage,
                                  &OriginalLocalImage);
    });
}

static NSString *YTKACEPreferenceForIconName(NSString *name) {
    NSString *icon = name.lastPathComponent.lowercaseString;
    if (icon.length == 0) return nil;
    static NSArray<NSArray<NSString *> *> *rules;
    static dispatch_once_t rulesOnce;
    dispatch_once(&rulesOnce, ^{
        rules = @[
            @[@"YTKACE.Preference.ActionBar.DislikeHidden", @"thumb_down", @"dislike"],
            @[@"YTKACE.Preference.ActionBar.LikeHidden", @"thumb_up", @"like"],
            @[@"YTKACE.Preference.ActionBar.ShareHidden", @"share"],
            @[@"YTKACE.Preference.ActionBar.DownloadHidden", @"download", @"offline"],
            @[@"YTKACE.Preference.ActionBar.SaveHidden", @"bookmark", @"playlist_add", @"library_add", @"save"],
            @[@"YTKACE.Preference.ActionBar.ClipHidden", @"scissors", @"clip"],
            @[@"YTKACE.Preference.ActionBar.RemixHidden", @"remix"],
            @[@"YTKACE.Preference.ActionBar.ThanksHidden", @"thanks", @"money_heart"],
            @[@"YTKACE.Preference.ActionBar.HypeHidden", @"hype"],
            @[@"YTKACE.Preference.ActionBar.ReportHidden", @"flag", @"report"],
            @[@"YTKACE.Preference.ActionBar.AskHidden", @"spark", @"gemini"],
            @[@"YTKACE.Preference.ActionBar.OverflowHidden", @"overflow"]
        ];
    });
    for (NSArray<NSString *> *rule in rules) {
        for (NSUInteger index = 1; index < rule.count; index++) {
            if ([icon hasPrefix:rule[index]]) return rule.firstObject;
        }
    }
    return nil;
}

// ELM images may be layer-backed, so walk Texture nodes as well as UIViews.
static NSArray *YTKACEImageNodesInView(UIView *view) {
    Class imageClass = NSClassFromString(@"ELMImageNode");
    if (view == nil || imageClass == Nil) return @[];
    SEL nodeSelector = NSSelectorFromString(@"asyncdisplaykit_node");
    id root = nil;
    NSMutableArray<UIView *> *views = [NSMutableArray arrayWithObject:view];
    for (NSUInteger index = 0; views.count != 0 && index < 8 && root == nil; index++) {
        UIView *candidate = views.firstObject;
        [views removeObjectAtIndex:0];
        if ([candidate respondsToSelector:nodeSelector]) {
            root = ((id (*)(id, SEL))objc_msgSend)(candidate, nodeSelector);
        }
        [views addObjectsFromArray:candidate.subviews];
    }
    if (root == nil) return @[];
    SEL subnodesSelector = NSSelectorFromString(@"subnodes");
    NSMutableArray *images = [NSMutableArray array];
    NSMutableArray *pending = [NSMutableArray arrayWithObject:root];
    NSUInteger visited = 0;
    while (pending.count != 0 && visited < 48) {
        id node = pending.firstObject;
        [pending removeObjectAtIndex:0];
        visited++;
        if ([node isKindOfClass:imageClass]) [images addObject:node];
        if (![node respondsToSelector:subnodesSelector]) continue;
        NSArray *subnodes = ((id (*)(id, SEL))objc_msgSend)(node, subnodesSelector);
        if ([subnodes isKindOfClass:NSArray.class]) [pending addObjectsFromArray:subnodes];
    }
    return images;
}

static NSArray<NSString *> *YTKACEIconNamesInView(UIView *view) {
    if (OriginalLocalImage == NULL) return @[];
    NSMutableArray<NSString *> *names = [NSMutableArray array];
    for (id node in YTKACEImageNodesInView(view)) {
        NSString *name = objc_getAssociatedObject(node, YTKACEIconNameAssociation);
        if (name.length != 0) [names addObject:name];
    }
    return names;
}

static NSString *YTKACEIconPreferenceInView(UIView *view) {
    for (NSString *name in YTKACEIconNamesInView(view)) {
        NSString *preference = YTKACEPreferenceForIconName(name);
        if (preference.length != 0) return preference;
    }
    return nil;
}

static NSString *YTKACEPreferenceForButtonIdentifier(NSString *identifier) {
    NSString *token = [[identifier lowercaseString]
        stringByReplacingOccurrencesOfString:@"." withString:@"_"];
    if (token.length == 0) return nil;
    if ([token containsString:@"dislike"]) {
        return @"YTKACE.Preference.ActionBar.DislikeHidden";
    }
    if ([token containsString:@"like"]) {
        return @"YTKACE.Preference.ActionBar.LikeHidden";
    }
    if ([token containsString:@"share"]) {
        return @"YTKACE.Preference.ActionBar.ShareHidden";
    }
    if ([token containsString:@"offline"] || [token containsString:@"download"]) {
        return @"YTKACE.Preference.ActionBar.DownloadHidden";
    }
    if ([token containsString:@"add_to"] || [token containsString:@"save"]) {
        return @"YTKACE.Preference.ActionBar.SaveHidden";
    }
    if ([token containsString:@"clip"]) {
        return @"YTKACE.Preference.ActionBar.ClipHidden";
    }
    if ([token containsString:@"remix"]) {
        return @"YTKACE.Preference.ActionBar.RemixHidden";
    }
    if ([token containsString:@"thanks"]) {
        return @"YTKACE.Preference.ActionBar.ThanksHidden";
    }
    if ([token containsString:@"hype"]) {
        return @"YTKACE.Preference.ActionBar.HypeHidden";
    }
    return nil;
}

static NSArray<NSString *> *YTKACEControllerButtonIdentifiers(id controller) {
    NSMutableOrderedSet<NSString *> *found = [NSMutableOrderedSet orderedSet];
    for (Class cls = [controller class]; cls != Nil;
         cls = class_getSuperclass(cls)) {
        unsigned int count = 0;
        Ivar *ivars = class_copyIvarList(cls, &count);
        for (unsigned int index = 0; index < count; index++) {
            const char *type = ivar_getTypeEncoding(ivars[index]);
            if (type == NULL || type[0] != '@') continue;
            id value = object_getIvar(controller, ivars[index]);
            if (![value isKindOfClass:UIView.class]) continue;
            [found addObjectsFromArray:
                YTKACEActionButtonIdentifiers((UIView *)value)];
        }
        free(ivars);
    }
    return found.array;
}

static BOOL YTKACEControllerCellCollapsed(id receiver) {
    static NSUInteger logged = 0;
    NSString *preference = YTKACEActionPreferenceForController(receiver);
    NSArray<NSString *> *identifiers = YTKACEControllerButtonIdentifiers(receiver);
    BOOL collapsed = preference.length != 0 && YTKACEFeatureEnabled(preference);
    if (identifiers.count > 1) {
        collapsed = YES;
        for (NSString *identifier in identifiers) {
            NSString *key = YTKACEPreferenceForButtonIdentifier(identifier);
            if (key.length == 0 || !YTKACEFeatureEnabled(key)) {
                collapsed = NO;
                break;
            }
        }
    }
    if (logged < 60) {
        logged++;
    }
    return collapsed;
}

static CGSize YTKACEActionCellSize(id receiver, SEL selector, CGSize size) {
    CGSize result = OriginalActionCellSize == NULL ? size :
        ((CGSize (*)(id, SEL, CGSize))OriginalActionCellSize)(
            receiver, selector, size);
    if (YTKACEControllerCellCollapsed(receiver)) {
        result.width = 0.0;
    }
    return result;
}

static CGSize YTKACEActionCellSizeWithInsets(id receiver, SEL selector,
                                               CGSize size,
                                               UIEdgeInsets insets) {
    CGSize result = OriginalActionCellSizeWithInsets == NULL ? size :
        ((CGSize (*)(id, SEL, CGSize, UIEdgeInsets))
            OriginalActionCellSizeWithInsets)(receiver, selector, size, insets);
    if (YTKACEControllerCellCollapsed(receiver)) {
        result.width = 0.0;
    }
    return result;
}

static BOOL YTKACEEnsureActionCellControllerHooks(void) {
    if (OriginalActionCellSize != NULL ||
        OriginalActionCellSizeWithInsets != NULL) return YES;

    YTKACEInstallInstanceHook(
        @"YTSlimVideoScrollableActionBarCellController",
        @"initWithEntry:parentResponder:",
        (IMP)YTKACEActionCellControllerInit,
        &OriginalActionCellControllerInit);
    YTKACEInstallInstanceHook(
        @"YTSlimVideoScrollableActionBarCellController",
        @"cellSizeWithSize:",
        (IMP)YTKACEActionCellSize,
        &OriginalActionCellSize);
    YTKACEInstallInstanceHook(
        @"YTSlimVideoScrollableActionBarCellController",
        @"cellSizeWithSize:safeAreaInsets:",
        (IMP)YTKACEActionCellSizeWithInsets,
        &OriginalActionCellSizeWithInsets);
    return OriginalActionCellSize != NULL ||
        OriginalActionCellSizeWithInsets != NULL;
}

static NSSet<NSString *> *YTKACEActionPreferencesInCell(UIView *cell) {
    NSMutableSet<NSString *> *preferences = [NSMutableSet set];
    NSMutableArray<UIView *> *pending = [NSMutableArray arrayWithObject:cell];
    NSUInteger visited = 0;
    while (pending.count != 0 && visited < 120) {
        UIView *candidate = pending.firstObject;
        [pending removeObjectAtIndex:0];
        visited++;
        NSString *identifier = candidate.accessibilityIdentifier ?: @"";
        NSString *label = candidate.accessibilityLabel ?: @"";
        if (identifier.length != 0 || label.length != 0) {
            NSString *preference = YTKACEActionPreference(
                [NSString stringWithFormat:@"%@ %@", identifier, label]);
            if (preference.length != 0) [preferences addObject:preference];
        }
        [pending addObjectsFromArray:candidate.subviews];
    }
    for (NSString *name in YTKACEIconNamesInView(cell)) {
        NSString *preference = YTKACEPreferenceForIconName(name);
        if (preference.length != 0) [preferences addObject:preference];
    }
    return preferences;
}

static void YTKACEHiddenActionWidths(UIView *cell,
                                     CGFloat *outTotal,
                                     CGFloat *outLeading,
                                     NSUInteger *outVisible,
                                     CGFloat *outVisibleRight,
                                     CGFloat *outInset) {
    NSMutableArray<UIView *> *buttons = [NSMutableArray array];
    NSMutableArray<UIView *> *pending = [NSMutableArray arrayWithObject:cell];
    NSUInteger visited = 0;
    while (pending.count != 0 && visited < 160) {
        UIView *node = pending.firstObject;
        [pending removeObjectAtIndex:0];
        visited++;
        if (YTKACEIsActionButtonIdentifier(node.accessibilityIdentifier)) {
            [buttons addObject:node];
        }
        [pending addObjectsFromArray:node.subviews];
    }
    buttons = [[buttons sortedArrayUsingComparator:
        ^NSComparisonResult(UIView *left, UIView *right) {
            CGFloat leftX = [left convertPoint:CGPointZero toView:cell].x;
            CGFloat rightX = [right convertPoint:CGPointZero toView:cell].x;
            if (leftX < rightX) return NSOrderedAscending;
            if (leftX > rightX) return NSOrderedDescending;
            return NSOrderedSame;
        }] mutableCopy];

    CGFloat separators = 0.0;
    UIView *group = buttons.firstObject.superview;
    for (UIView *child in group.subviews) {
        CGFloat width = CGRectGetWidth(child.bounds);
        if (width > 0.0 && width <= 3.0 &&
            CGRectGetHeight(child.bounds) >= 6.0) {
            separators += width;
        }
    }

    CGFloat total = 0.0;
    CGFloat leading = 0.0;
    NSUInteger visible = 0;
    CGFloat visibleRight = 0.0;
    BOOL seenVisible = NO;
    for (UIView *button in buttons) {
        NSString *key = YTKACEPreferenceForButtonIdentifier(
            button.accessibilityIdentifier);
        BOOL hidden = key.length != 0 && YTKACEFeatureEnabled(key);
        CGFloat width = CGRectGetWidth(button.bounds);
        if (!hidden) {
            visible++;
            seenVisible = YES;
            CGRect inCell = [button convertRect:button.bounds toView:cell];
            visibleRight = MAX(visibleRight, CGRectGetMaxX(inCell));
            continue;
        }
        total += width;
        if (!seenVisible) leading += width;
    }
    CGFloat inset = 0.0;
    if (group != nil) {
        inset = MAX(0.0, CGRectGetMinX([group convertRect:group.bounds
                                                  toView:cell]));
    }
    if (outVisibleRight != NULL) *outVisibleRight = visibleRight;
    if (outInset != NULL) *outInset = inset;
    if (total > 0.0) total += separators;
    if (leading > 0.0) leading += separators;
    if (outTotal != NULL) *outTotal = total;
    if (outLeading != NULL) *outLeading = leading;
    if (outVisible != NULL) *outVisible = visible;
}

// The like/dislike pill is one cell holding [like, separator, dislike] in a
// Yoga row. Hiding one half by shrinking the cell's frame left a hole (like)
// or squashed the other half (dislike). Collapse the hidden half and the
// separator inside Yoga instead, so the pill measures itself correctly.
typedef struct { NSInteger unit; CGFloat value; } YTKACEActionDimension;
typedef struct {
    YTKACEActionDimension top, left, bottom, right, start, end, horizontal, vertical, all;
} YTKACEActionEdges;
static const void *YTKACEActionCollapsedKey = &YTKACEActionCollapsedKey;
static const void *YTKACEActionWidthsKey = &YTKACEActionWidthsKey;
static const void *YTKACEActionEdgesKey = &YTKACEActionEdgesKey;

static id YTKACEActionNodeGet(id object, NSString *name) {
    SEL selector = NSSelectorFromString(name);
    return object != nil && [object respondsToSelector:selector]
        ? ((id (*)(id, SEL))objc_msgSend)(object, selector) : nil;
}

static void YTKACEActionNodeRelayout(id node) {
    for (id current = node; current != nil; current = YTKACEActionNodeGet(current, @"supernode")) {
        SEL invalidate = NSSelectorFromString(@"invalidateCalculatedLayout");
        if ([current respondsToSelector:invalidate]) ((void (*)(id, SEL))objc_msgSend)(current, invalidate);
        SEL needs = NSSelectorFromString(@"setNeedsLayout");
        if ([current respondsToSelector:needs]) ((void (*)(id, SEL))objc_msgSend)(current, needs);
    }
}

static BOOL YTKACEActionNodeCollapse(id node, BOOL collapse) {
    if (node == nil) return NO;
    if ([objc_getAssociatedObject(node, YTKACEActionCollapsedKey) boolValue] == collapse) return NO;
    id style = YTKACEActionNodeGet(node, @"style");
    NSArray<NSString *> *names = @[@"width", @"minWidth", @"maxWidth"];
    if (collapse) {
        NSMutableArray *saved = [NSMutableArray array];
        for (NSString *name in names) {
            SEL getter = NSSelectorFromString(name);
            YTKACEActionDimension value = {0, 0};
            if ([style respondsToSelector:getter]) {
                value = ((YTKACEActionDimension (*)(id, SEL))objc_msgSend)(style, getter);
            }
            [saved addObject:[NSValue valueWithBytes:&value objCType:@encode(YTKACEActionDimension)]];
        }
        objc_setAssociatedObject(node, YTKACEActionWidthsKey, saved, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    NSArray<NSValue *> *saved = objc_getAssociatedObject(node, YTKACEActionWidthsKey);
    for (NSUInteger index = 0; index < names.count; index++) {
        NSString *name = names[index];
        SEL setter = NSSelectorFromString([NSString stringWithFormat:@"set%@%@:",
            [name substringToIndex:1].uppercaseString, [name substringFromIndex:1]]);
        if (![style respondsToSelector:setter]) continue;
        YTKACEActionDimension value = {1, 0};
        if (!collapse) {
            value = (YTKACEActionDimension){0, 0};
            if (index < saved.count) [saved[index] getValue:&value];
        }
        ((void (*)(id, SEL, YTKACEActionDimension))objc_msgSend)(style, setter, value);
    }
    // Padding and margin would keep a zero-width node from shrinking fully.
    NSArray<NSString *> *edgeNames = @[@"padding", @"margin"];
    if (collapse) {
        NSMutableArray *savedEdges = [NSMutableArray array];
        for (NSString *name in edgeNames) {
            SEL getter = NSSelectorFromString(name);
            YTKACEActionEdges value = {};
            if ([style respondsToSelector:getter]) {
                value = ((YTKACEActionEdges (*)(id, SEL))objc_msgSend)(style, getter);
            }
            [savedEdges addObject:[NSValue valueWithBytes:&value objCType:@encode(YTKACEActionEdges)]];
        }
        objc_setAssociatedObject(node, YTKACEActionEdgesKey, savedEdges, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    NSArray<NSValue *> *savedEdges = objc_getAssociatedObject(node, YTKACEActionEdgesKey);
    for (NSUInteger index = 0; index < edgeNames.count; index++) {
        NSString *name = edgeNames[index];
        SEL setter = NSSelectorFromString([NSString stringWithFormat:@"set%@%@:",
            [name substringToIndex:1].uppercaseString, [name substringFromIndex:1]]);
        if (![style respondsToSelector:setter]) continue;
        YTKACEActionEdges value = {};
        if (collapse) {
            YTKACEActionDimension zero = {1, 0};
            value = (YTKACEActionEdges){zero, zero, zero, zero, zero, zero, zero, zero, zero};
        } else if (index < savedEdges.count) {
            [savedEdges[index] getValue:&value];
        }
        ((void (*)(id, SEL, YTKACEActionEdges))objc_msgSend)(style, setter, value);
    }
    SEL hidden = NSSelectorFromString(@"setHidden:");
    if ([node respondsToSelector:hidden]) ((void (*)(id, SEL, BOOL))objc_msgSend)(node, hidden, collapse);
    objc_setAssociatedObject(node, YTKACEActionCollapsedKey, @(collapse), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return YES;
}

static id YTKACECellRootNode(UIView *cell) {
    SEL nodeSelector = NSSelectorFromString(@"asyncdisplaykit_node");
    NSMutableArray<UIView *> *views = [NSMutableArray arrayWithObject:cell];
    for (NSUInteger index = 0; views.count != 0 && index < 12; index++) {
        UIView *candidate = views.firstObject;
        [views removeObjectAtIndex:0];
        if ([candidate respondsToSelector:nodeSelector]) {
            id node = ((id (*)(id, SEL))objc_msgSend)(candidate, nodeSelector);
            if (node != nil) return node;
        }
        [views addObjectsFromArray:candidate.subviews];
    }
    return nil;
}

// Returns YES when the cell is the like/dislike pill. bothHidden says whether
// the whole pill should go (left to the normal cell collapse).
static BOOL YTKACEApplyPillHiding(UIView *cell, BOOL *bothHidden) {
    if (bothHidden != NULL) *bothHidden = NO;
    id root = YTKACECellRootNode(cell);
    if (root == nil) return NO;
    id like = nil, dislike = nil;
    NSMutableArray *pending = [NSMutableArray arrayWithObject:root];
    NSUInteger visited = 0;
    while (pending.count != 0 && visited < 40 && (like == nil || dislike == nil)) {
        id node = pending.firstObject;
        [pending removeObjectAtIndex:0];
        visited++;
        id identifier = YTKACEActionNodeGet(node, @"accessibilityIdentifier");
        if ([identifier isEqual:@"id.video.like.button"]) like = node;
        else if ([identifier isEqual:@"id.video.dislike.button"]) dislike = node;
        NSArray *subnodes = YTKACEActionNodeGet(node, @"subnodes");
        if ([subnodes isKindOfClass:NSArray.class]) [pending addObjectsFromArray:subnodes];
    }
    id pill = YTKACEActionNodeGet(like, @"supernode");
    if (like == nil || dislike == nil || pill == nil ||
        YTKACEActionNodeGet(dislike, @"supernode") != pill) return NO;
    BOOL likeHidden = YTKACEFeatureEnabled(@"YTKACE.Preference.ActionBar.LikeHidden");
    BOOL dislikeHidden = YTKACEFeatureEnabled(@"YTKACE.Preference.ActionBar.DislikeHidden");
    BOOL both = likeHidden && dislikeHidden;
    if (bothHidden != NULL) *bothHidden = both;
    // When both go, the cell itself collapses; keep the halves intact so the
    // pill comes back whole if a setting is turned off.
    BOOL hideLike = likeHidden && !both;
    BOOL hideDislike = dislikeHidden && !both;
    BOOL changed = NO;
    changed |= YTKACEActionNodeCollapse(like, hideLike);
    changed |= YTKACEActionNodeCollapse(dislike, hideDislike);
    NSArray *children = YTKACEActionNodeGet(pill, @"subnodes");
    if ([children isKindOfClass:NSArray.class]) {
        for (id child in children) {
            if (child == like || child == dislike) continue;
            changed |= YTKACEActionNodeCollapse(child, hideLike || hideDislike);
        }
    }
    if (changed) YTKACEActionNodeRelayout(pill);
    return YES;
}

// The first cell (the like/dislike pill) carries the row's leading inset
// inside itself. When it collapses, the next visible cell should keep it.
static CGFloat YTKACECellLeadingInset(UIView *cell) {
    id node = YTKACECellRootNode(cell);
    for (NSUInteger depth = 0; node != nil && depth < 2; depth++) {
        NSArray *subnodes = YTKACEActionNodeGet(node, @"subnodes");
        node = [subnodes isKindOfClass:NSArray.class] ? subnodes.firstObject : nil;
    }
    if (node == nil || ![node respondsToSelector:@selector(frame)]) return 0.0;
    CGFloat inset = ((CGRect (*)(id, SEL))objc_msgSend)(node, @selector(frame)).origin.x;
    return inset > 0.5 && inset <= 32.0 ? inset : 0.0;
}

extern "C" void YTKACENoteActionBarButtons(NSArray<NSString *> *names);

// Which action bar this device gets, for the editor's mock: "fixed" (the
// iPhone row of icons) or "chips" (the scrolling row of chips).
static void YTKACENoteActionBarLayout(NSString *kind) {
    static NSString *noted;
    // The fixed row wins if both show up in one launch.
    if ([noted isEqualToString:kind] || [noted isEqualToString:@"fixed"]) return;
    noted = kind;
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    NSString *key = @"YTKACE.State.ActionBarLayout";
    if (![[defaults stringForKey:key] isEqualToString:kind]) [defaults setObject:kind forKey:key];
}

static void TraceWatchRow(UIView *marker);
static void YTKACECheckAvatarCollection(UICollectionView *row);

static void YTKACEASCollectionViewLayout(UICollectionView *receiver,
                                          SEL selector) {
    if (OriginalASCollectionViewLayout != NULL) {
        ((void (*)(id, SEL))OriginalASCollectionViewLayout)(receiver, selector);
    }
    if (receiver.window == nil) return;
    if (CGRectGetHeight(receiver.bounds) > 160) YTKACEFeedDidLayout(receiver);
    else if (receiver.bounds.size.height >= 64 && YTKACEDebugLogsEnabled() &&
             !receiver.tracking && !receiver.decelerating) TraceWatchRow(receiver);
    YTKACECheckAvatarCollection(receiver);
    YTKACEApplyLiveChatRows(receiver);
    if (YTKACEDebugLogsEnabled() && CGRectGetHeight(receiver.bounds) > 160)
        YTKACEObserveFeed(receiver, NO);
    CGFloat height = CGRectGetHeight(receiver.bounds);
    if (height < 36.0 || height > 68.0) return;
    // Do not let a previous watch page opt every short collection into bar layout.
    NSArray<UICollectionViewCell *> *cells = receiver.visibleCells;
    if (cells.count == 0) return;
    BOOL isActionRow = YTKACEViewIsInsideWatchActionBar(receiver);
    if (!isActionRow) {
        for (UICollectionViewCell *cell in cells) {
            for (NSString *identifier in YTKACEActionButtonIdentifiers(cell)) {
                if ([identifier isEqualToString:@"id.video.like.button"] ||
                    [identifier isEqualToString:@"id.video.dislike.button"]) {
                    isActionRow = YES;
                    break;
                }
            }
            if (isActionRow) break;
        }
    }
    if (!isActionRow) return;
    YTKACENoteActionBarLayout(@"chips");
    NSMapTable *cellPreferences = [NSMapTable strongToStrongObjectsMapTable];
    NSMutableArray<NSString *> *names = [NSMutableArray array];
    for (UICollectionViewCell *cell in cells) {
        NSSet *keys = YTKACEActionPreferencesInCell(cell);
        [cellPreferences setObject:keys forKey:cell];
        for (NSString *preference in keys) {
            NSString *name = [[preference componentsSeparatedByString:@"."].lastObject
                stringByReplacingOccurrencesOfString:@"Hidden" withString:@""];
            if (name.length != 0) [names addObject:name];
        }
    }
    YTKACENoteActionBarButtons(names);
    if (!YTKACEAnyActionPreferenceEnabled()) return;

    NSArray<UICollectionViewCell *> *visible = [cells
        sortedArrayUsingComparator:^NSComparisonResult(UICollectionViewCell *left,
                                                       UICollectionViewCell *right) {
            NSIndexPath *leftPath = [receiver indexPathForCell:left];
            NSIndexPath *rightPath = [receiver indexPathForCell:right];
            if (leftPath != nil && rightPath != nil) {
                return [leftPath compare:rightPath];
            }
            CGFloat leftX = CGRectGetMinX(left.frame);
            CGFloat rightX = CGRectGetMinX(right.frame);
            if (leftX < rightX) return NSOrderedAscending;
            if (leftX > rightX) return NSOrderedDescending;
            return NSOrderedSame;
        }];
    if (visible.count == 0) return;

    CGFloat removedWidth = 0.0;
    NSUInteger matchedCells = 0;
    CGFloat leadingInset = 0.0;
    BOOL seenVisibleCell = NO;
    NSUInteger cellIndex = 0;
    for (UICollectionViewCell *cell in visible) {
        CGRect frame = cell.frame;
        frame.origin.x -= removedWidth;
        BOOL pillBothHidden = NO;
        BOOL pill = YTKACEApplyPillHiding(cell, &pillBothHidden);
        NSSet<NSString *> *preferences = [cellPreferences objectForKey:cell];
        if (pill && !pillBothHidden) {
            // Yoga already resized the pill; undo any old frame changes.
            preferences = [NSSet set];
            cell.hidden = NO;
            cell.userInteractionEnabled = YES;
            cell.clipsToBounds = NO;
            cell.contentView.clipsToBounds = NO;
        }
        if (preferences.count != 0) {
            matchedCells++;
            NSUInteger hiddenCount = 0;
            for (NSString *preference in preferences) {
                if (YTKACEFeatureEnabled(preference)) hiddenCount++;
            }
            if (hiddenCount != 0) {
                CGFloat oldWidth = CGRectGetWidth(frame);
                CGFloat measuredTotal = 0.0;
                CGFloat measuredLeading = 0.0;
                NSUInteger visibleButtons = 0;
                YTKACEHiddenActionWidths(cell, &measuredTotal,
                                         &measuredLeading, &visibleButtons,
                                         NULL, NULL);
                CGFloat newWidth = oldWidth;
                BOOL collapse = visibleButtons == 0;
                BOOL trailingOnly = measuredLeading <= 0.5 &&
                    measuredTotal > 0.5;
                if (collapse) {
                    newWidth = 0.0;
                } else if (trailingOnly) {
                    newWidth = floor(MAX(0.0, oldWidth - measuredTotal));
                }
                removedWidth += oldWidth - newWidth;
                frame.size.width = newWidth;
                cell.hidden = collapse;
                cell.userInteractionEnabled = !collapse;
                cell.clipsToBounds = trailingOnly && !collapse;
                cell.contentView.clipsToBounds = cell.clipsToBounds;
                cell.contentView.transform = CGAffineTransformIdentity;
            } else {
                cell.hidden = NO;
                cell.userInteractionEnabled = YES;
                cell.clipsToBounds = NO;
                cell.contentView.clipsToBounds = NO;
                cell.contentView.transform = CGAffineTransformIdentity;
            }
        }
        if (cellIndex == 0) leadingInset = YTKACECellLeadingInset(cell);
        if (!seenVisibleCell && !cell.hidden && CGRectGetWidth(frame) > 0.5) {
            seenVisibleCell = YES;
            if (cellIndex > 0 && leadingInset > 0.0 && removedWidth >= leadingInset) {
                frame.origin.x += leadingInset;
                removedWidth -= leadingInset;
            }
        }
        cellIndex++;
        cell.frame = frame;
    }

    if (matchedCells == 0 || removedWidth <= 0.0) return;

    CGSize contentSize = receiver.contentSize;
    contentSize.width = MAX(CGRectGetWidth(receiver.bounds),
                            contentSize.width - removedWidth);
    receiver.contentSize = contentSize;
}

static BOOL YTKACEEnsureActionCollectionLayoutHook(void) {
    if (OriginalASCollectionViewLayout != NULL) return YES;
    BOOL installed = YTKACEInstallInstanceHook(
        @"ASCollectionView", @"layoutSubviews",
        (IMP)YTKACEASCollectionViewLayout,
        &OriginalASCollectionViewLayout);
    if (installed && OriginalASCollectionViewLayout != NULL) {
        YTKACEInstallInstanceHook(@"ASCollectionView", @"reloadData", (IMP)YTKACEFeedReload, &OriginalFeedReload);
        return YES;
    }
    return NO;
}

static void YTKACERetryMissingActionHooks(NSUInteger attempt) {
    static const double delays[] = {0.5, 1.0, 1.5, 3.0, 3.0, 3.0, 6.0};
    if (OriginalCreateActionViews != NULL && OriginalASCollectionViewLayout != NULL &&
        (OriginalActionCellSize != NULL || OriginalActionCellSizeWithInsets != NULL)) return;
    if (attempt >= sizeof(delays) / sizeof(delays[0])) return;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delays[attempt] * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        YTKACEEnsureStructuralActionHook();
        YTKACEEnsureActionCellControllerHooks();
        YTKACEEnsureActionCollectionLayoutHook();
        YTKACERetryMissingActionHooks(attempt + 1);
    });
}

static UICollectionView *YTKACEActionCollectionView(UIView *view) {
    for (UIView *candidate = view; candidate != nil; candidate = candidate.superview) {
        if ([candidate isKindOfClass:UICollectionView.class]) {
            return (UICollectionView *)candidate;
        }
    }
    return nil;
}

static void YTKACERefreshActionCollection(UIView *view) {
    if (!YTKACEEnsureActionCellControllerHooks()) return;
    UICollectionView *collectionView = YTKACEActionCollectionView(view);
    if (collectionView == nil || CGRectGetHeight(collectionView.bounds) < 36.0 ||
        CGRectGetHeight(collectionView.bounds) > 68.0 ||
        !YTKACEViewIsInsideWatchActionBar(collectionView) ||
        objc_getAssociatedObject(collectionView, YTKACEActionLayoutRefreshAssociation) != nil) {
        return;
    }
    objc_setAssociatedObject(collectionView,
                             YTKACEActionLayoutRefreshAssociation,
                             @YES,
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    dispatch_async(dispatch_get_main_queue(), ^{
        if (collectionView.window == nil || CGRectGetHeight(collectionView.bounds) > 68.0 ||
            !YTKACEViewIsInsideWatchActionBar(collectionView)) return;
        [collectionView.collectionViewLayout invalidateLayout];
        [collectionView setNeedsLayout];
    });
}

static BOOL YTKACEIsActionButtonIdentifier(NSString *identifier) {
    if (identifier.length == 0) return NO;
    NSString *lower = identifier.lowercaseString;
    if (![lower hasPrefix:@"id."]) return NO;
    return [lower containsString:@"button"];
}

static NSArray<NSString *> *YTKACEActionButtonIdentifiers(UIView *view) {
    NSMutableOrderedSet<NSString *> *found = [NSMutableOrderedSet orderedSet];
    NSMutableArray<UIView *> *pending = [NSMutableArray arrayWithObject:view];
    NSUInteger visited = 0;
    while (pending.count != 0 && visited < 160) {
        UIView *node = pending.firstObject;
        [pending removeObjectAtIndex:0];
        visited++;
        if (YTKACEIsActionButtonIdentifier(node.accessibilityIdentifier)) {
            [found addObject:node.accessibilityIdentifier];
        }
        [pending addObjectsFromArray:node.subviews];
    }
    return found.array;
}

static void YTKACEHostCellCollapse(UIView *cell, BOOL firstCollapse) {
    CGRect frame = cell.frame;
    if (frame.size.height == 0.0 && cell.hidden) return;
    frame.size.height = 0.0;
    cell.frame = frame;
    cell.hidden = YES;
    cell.userInteractionEnabled = NO;
    // The section filter already drops posts. For a late-rendered fallback
    // update just its own item; full-list invalidation can blank unrelated rows.
    if (!firstCollapse) return;
    YTKACEDebugLog(@"feed-cell", @"collapse %@", NSStringFromClass(cell.class));
    __weak UIView *weakCell = cell;
    dispatch_async(dispatch_get_main_queue(), ^{
        UIView *current = weakCell;
        if (!current.window || !objc_getAssociatedObject(current, YTKACEHostCellAssociation) ||
            ![current isKindOfClass:UICollectionViewCell.class]) return;
        UICollectionView *feed = YTKACEActionCollectionView(current);
        NSIndexPath *path = [feed indexPathForCell:(UICollectionViewCell *)current];
        UICollectionViewLayout *layout = feed.collectionViewLayout;
        if (!path || !layout || feed.hasUncommittedUpdates) return;
        UICollectionViewLayoutInvalidationContext *context = [[[[layout class] invalidationContextClass] alloc] init];
        [context invalidateItemsAtIndexPaths:@[path]];
        [layout invalidateLayoutWithContext:context];
        YTKACEDebugLog(@"feed-cell", @"invalidate section=%ld item=%ld", (long)path.section, (long)path.item);
    });
}

static void YTKACECollapseHostCell(UIView *view) {
    if (view == nil) return;
    UIView *cell = view;
    while (cell != nil &&
           ![cell isKindOfClass:UICollectionViewCell.class] &&
           ![NSStringFromClass([cell class]) hasSuffix:@"CollectionViewCell"]) {
        cell = cell.superview;
    }
    view.hidden = YES;
    // No host yet. Do not asynchronously remove a view that may already
    // have been rebound by the time the next main-queue block runs.
    if (cell == nil) return;
    BOOL associated = [objc_getAssociatedObject(
        cell, YTKACEHostCellAssociation) boolValue];
    objc_setAssociatedObject(cell, YTKACEHostCellAssociation, @YES,
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (!associated) atomic_fetch_add(&YTKACEHostCellCount, 1);
    YTKACEHostCellCollapse(cell, !associated);
}

static void YTKACEHostCellLayout(UIView *receiver, SEL selector) {
    if (receiver.bounds.size.width >= 240 && receiver.bounds.size.height >= 180)
        YTKACEPrepareHomeCell((UICollectionViewCell *)receiver);
    if (OriginalContentHostCellLayout != NULL) {
        ((void (*)(id, SEL))OriginalContentHostCellLayout)(receiver, selector);
    }
    YTKACEHomeThumbnailCell((UICollectionViewCell *)receiver, NO);
    if (atomic_load(&YTKACEHostCellCount) == 0) return;
    if ([objc_getAssociatedObject(receiver, YTKACEHostCellAssociation) boolValue]) {
        YTKACEHostCellCollapse(receiver, NO);
    }
}

static void YTKACERestoreHiddenView(UIView *view) {
    NSNumber *baseline = objc_getAssociatedObject(
        view, YTKACEContentHiddenAssociation);
    if (baseline == nil) return;
    view.hidden = NO;
    view.userInteractionEnabled = YES;
    objc_setAssociatedObject(view,
                             YTKACEContentHiddenAssociation,
                             nil,
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static NSUInteger YTKACESizableChildCount(UIView *view) {
    NSUInteger count = 0;
    for (UIView *child in view.subviews) {
        if (child.hidden) continue;
        if (CGRectGetWidth(child.bounds) >= 40.0 &&
            CGRectGetHeight(child.bounds) >= 28.0) {
            count++;
        }
    }
    return count;
}

static void YTKACEActionCellPrepareForReuse(UIView *receiver, SEL selector) {
    YTKACEHomeThumbnailCell((UICollectionViewCell *)receiver, YES);
    if (YTKACEDebugLogsEnabled()) YTKACERecordFeedReuse(receiver);
    YTKACERestoreLiveChatRow(receiver);
    if ([objc_getAssociatedObject(receiver, YTKACEHostCellAssociation) boolValue]) {
        objc_setAssociatedObject(receiver, YTKACEHostCellAssociation, nil,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        atomic_fetch_sub(&YTKACEHostCellCount, 1);
        YTKACEDebugLog(@"feed-cell", @"reuse collapsed cell");
        receiver.hidden = NO;
        receiver.userInteractionEnabled = YES;
    }
    NSNumber *baseline = objc_getAssociatedObject(
        receiver, YTKACEContentHiddenAssociation);
    if (baseline != nil) {
        receiver.hidden = NO;
        receiver.userInteractionEnabled = YES;
        objc_setAssociatedObject(receiver,
                                 YTKACEContentHiddenAssociation,
                                 nil,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (OriginalActionCellPrepareForReuse != NULL) {
        ((void (*)(id, SEL))OriginalActionCellPrepareForReuse)(receiver, selector);
    }
}

static NSString *YTKACEBarSlotPreference(UIView *slot) {
    NSMutableArray<UIView *> *pending = [NSMutableArray arrayWithObject:slot];
    NSMutableArray<NSString *> *labels = [NSMutableArray array];
    NSUInteger visited = 0;
    while (pending.count != 0 && visited < 40) {
        UIView *node = pending.firstObject;
        [pending removeObjectAtIndex:0];
        visited++;
        NSString *identifier = node.accessibilityIdentifier;
        if (YTKACEIsActionButtonIdentifier(identifier)) {
            NSString *preference =
                YTKACEPreferenceForButtonIdentifier(identifier);
            if (preference.length != 0) return preference;
        }
        if (node.accessibilityLabel.length != 0) {
            [labels addObject:node.accessibilityLabel.lowercaseString];
        }
        [pending addObjectsFromArray:node.subviews];
    }
    NSString *icon = YTKACEIconPreferenceInView(slot);
    if (icon.length != 0) return icon;
    NSString *joined = [labels componentsJoinedByString:@" "];
    if (joined.length == 0) return nil;
    static NSArray<NSArray<NSString *> *> *rules;
    static dispatch_once_t rulesOnce;
    dispatch_once(&rulesOnce, ^{
        rules = @[
            @[@"YTKACE.Preference.ActionBar.DislikeHidden", @"dislike"],
            @[@"YTKACE.Preference.ActionBar.ShareHidden", @"share"],
            @[@"YTKACE.Preference.ActionBar.DownloadHidden", @"download"],
            @[@"YTKACE.Preference.ActionBar.SaveHidden", @"save"],
            @[@"YTKACE.Preference.ActionBar.ClipHidden", @"clip"],
            @[@"YTKACE.Preference.ActionBar.RemixHidden", @"remix"],
            @[@"YTKACE.Preference.ActionBar.ThanksHidden", @"thanks"],
            @[@"YTKACE.Preference.ActionBar.HypeHidden", @"hype"],
            @[@"YTKACE.Preference.ActionBar.ReportHidden", @"report"],
            @[@"YTKACE.Preference.ActionBar.AskHidden", @"ask"],
            @[@"YTKACE.Preference.ActionBar.OverflowHidden", @"overflow"],
            @[@"YTKACE.Preference.ActionBar.LikeHidden", @"like"]
        ];
    });
    for (NSArray<NSString *> *rule in rules) {
        for (NSUInteger index = 1; index < rule.count; index++) {
            if ([joined containsString:rule[index]]) return rule.firstObject;
        }
    }
    return nil;
}

static void YTKACECenterFixedDownloadIcon(UIView *slot) {
    NSArray *images = YTKACEImageNodesInView(slot);
    id glyph = nil;
    for (id node in images) {
        NSString *icon = objc_getAssociatedObject(node, YTKACEIconNameAssociation);
        if ([YTKACEPreferenceForIconName(icon) isEqualToString:@"YTKACE.Preference.ActionBar.DownloadHidden"]) {
            glyph = node;
            break;
        }
    }
    // A promoted icon-only Download can have no resource name on some
    // versions. Its sole image is still unambiguous.
    if (!glyph && images.count == 1) glyph = images.firstObject;
    SEL loaded = NSSelectorFromString(@"isNodeLoaded");
    if (![glyph respondsToSelector:loaded] || !((BOOL (*)(id, SEL))objc_msgSend)(glyph, loaded)) return;
    CALayer *layer = YTKACEActionNodeGet(glyph, @"layer");
    CGRect bounds = layer.bounds;
    if (CGRectIsEmpty(bounds) || CGRectGetWidth(bounds) >= CGRectGetWidth(slot.bounds)) return;
    CALayer *parent = layer.superlayer;
    CALayer *ancestor = parent;
    while (ancestor && ancestor != slot.layer) ancestor = ancestor.superlayer;
    if (!ancestor) return;
    CGPoint centerInSlot = [layer convertPoint:CGPointMake(CGRectGetMidX(bounds), CGRectGetMidY(bounds))
                                       toLayer:slot.layer];
    const CGFloat offset = CGRectGetMidX(slot.bounds) - centerInSlot.x;
    if (!isfinite(offset) || fabs(offset) < 0.5) return;
    CGPoint current = [slot.layer convertPoint:centerInSlot toLayer:parent];
    centerInSlot.x += offset;
    CGPoint desired = [slot.layer convertPoint:centerInSlot toLayer:parent];
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    layer.position = CGPointMake(layer.position.x + desired.x - current.x, layer.position.y);
    [CATransaction commit];
}

// Called after the original layout by the shared Texture hook in ShortsHooks.mm.
void YTKACEContentNodeLayout(UIView *receiver) {
    CGFloat height = CGRectGetHeight(receiver.bounds);
    if (height > 0 && height <= 6 && receiver.window) YTKACEUpdateThumbnailTrack(receiver.layer);
    if (height >= 9 && height <= 42 && receiver.window) YTKACEUpdateVideoText(receiver);
    if (height < 36.0 || height > 68.0) return;
    NSArray<UIView *> *slots = receiver.subviews;
    if (slots.count < 3 || slots.count > 10) return;
    NSString *identifier = receiver.accessibilityIdentifier;
    if (![identifier containsString:@"non_scrollable_action_bar"]) return;
    YTKACENoteActionBarLayout(@"fixed");
    NSArray *order = YTKACEPreferenceObject(@"YTKACE.Preference.ActionBar.Order");
    if (![order isKindOfClass:NSArray.class]) order = nil;
    if (order.count == 0 && !YTKACEAnyActionPreferenceEnabled()) return;

    CGFloat barWidth = CGRectGetWidth(receiver.bounds);
    if (barWidth <= 0.0) return;
    // Buttons that didn't fit are zero wide (they're in ⋯); only the
    // laid-out ones count.
    NSMutableArray<UIView *> *laidOut = [NSMutableArray array];
    CGFloat naturalSlot = 0.0;
    for (UIView *slot in slots) {
        if (CGRectGetWidth(slot.frame) < 1.0) continue;
        [laidOut addObject:slot];
        naturalSlot = MAX(naturalSlot, CGRectGetWidth(slot.frame));
    }
    if (laidOut.count == 0) return;
    slots = laidOut;
    // ⋯ items moved into the bar (ActionBarModel.mm) are menu rows with 16pt
    // side padding; a bar button's icon sits about 8.5pt in.
    for (UIView *slot in slots) {
        NSMutableArray<UIView *> *pending = [NSMutableArray arrayWithObject:slot];
        for (NSUInteger visited = 0; pending.count != 0 && visited < 12; visited++) {
            UIView *view = pending.firstObject;
            [pending removeObjectAtIndex:0];
            if ([view.accessibilityIdentifier isEqualToString:@"id.elements.list_item"]) {
                id node = YTKACEActionNodeGet(view, @"asyncdisplaykit_node");
                id style = YTKACEActionNodeGet(node, @"style");
                SEL getter = NSSelectorFromString(@"padding"), setter = NSSelectorFromString(@"setPadding:");
                if ([style respondsToSelector:getter] && [style respondsToSelector:setter]) {
                    YTKACEActionEdges padding = ((YTKACEActionEdges (*)(id, SEL))objc_msgSend)(style, getter);
                    if (padding.horizontal.unit == 1 && padding.horizontal.value > 9.0) {
                        padding.horizontal.value = 8.5;
                        ((void (*)(id, SEL, YTKACEActionEdges))objc_msgSend)(style, setter, padding);
                        YTKACEActionNodeRelayout(node);
                    }
                }
                break;
            }
            [pending addObjectsFromArray:view.subviews];
        }
    }
    NSMutableArray<UIView *> *keep = [NSMutableArray array];
    NSMapTable<UIView *, NSString *> *names = [NSMapTable strongToStrongObjectsMapTable];
    NSMutableArray<NSString *> *trace = YTKACEDebugLogsEnabled() ? [NSMutableArray array] : nil;
    for (UIView *slot in slots) {
        NSString *preference = YTKACEBarSlotPreference(slot);
        BOOL hidden = preference.length != 0 &&
            YTKACEFeatureEnabled(preference);
        if (trace != nil) [trace addObject:[NSString stringWithFormat:@"%@%@",
            preference.length == 0 ? @"-"
                : [preference componentsSeparatedByString:@"."].lastObject,
            hidden ? @"!" : @""]];
        if (!hidden) [keep addObject:slot];
        // "YTKACE.Preference.ActionBar.LikeHidden" -> "Like"
        NSString *name = [[preference componentsSeparatedByString:@"."].lastObject
            stringByReplacingOccurrencesOfString:@"Hidden" withString:@""];
        if (name.length != 0) [names setObject:name forKey:slot];
        // Hide here too: a button matched by its icon name may only be
        // recognised after the other hiding paths have already run.
        slot.hidden = hidden;
        slot.userInteractionEnabled = !hidden;
    }
    if (keep.count == 0 || (keep.count == slots.count && order.count == 0)) return;

    // Saved order first; buttons the order doesn't name keep YouTube's order
    // after them. Slots we can't name (⋯ items the model already moved into
    // place) stay where they are; only the named ones swap among themselves.
    if (order.count != 0) {
        NSMutableArray<UIView *> *named = [NSMutableArray array];
        NSMutableIndexSet *namedPositions = [NSMutableIndexSet indexSet];
        for (NSUInteger index = 0; index < keep.count; index++) {
            // ⋯ stays where YouTube put it, at the end.
            NSString *name = [names objectForKey:keep[index]];
            if (name == nil || [name isEqualToString:@"Overflow"]) continue;
            [named addObject:keep[index]];
            [namedPositions addIndex:index];
        }
        NSArray<UIView *> *natural = [named copy];
        [named sortUsingComparator:^NSComparisonResult(UIView *left, UIView *right) {
            NSUInteger leftRank = [order indexOfObject:[names objectForKey:left] ?: @""];
            NSUInteger rightRank = [order indexOfObject:[names objectForKey:right] ?: @""];
            if (leftRank == NSNotFound) leftRank = order.count + [natural indexOfObject:left];
            if (rightRank == NSNotFound) rightRank = order.count + [natural indexOfObject:right];
            if (leftRank < rightRank) return NSOrderedAscending;
            if (leftRank > rightRank) return NSOrderedDescending;
            return NSOrderedSame;
        }];
        [keep replaceObjectsAtIndexes:namedPositions withObjects:named];
    }

    // Keep YouTube's slot width and pack the remaining buttons to the right
    // edge, instead of stretching them across the whole bar.
    CGFloat x = barWidth - (CGFloat)keep.count * naturalSlot;
    for (UIView *slot in keep) {
        CGRect frame = slot.frame;
        frame.size.width = naturalSlot;
        frame.origin.x = x;
        x += naturalSlot;
        slot.frame = frame;
        if ([[names objectForKey:slot] isEqualToString:@"Download"]) {
            YTKACECenterFixedDownloadIcon(slot);
        }
    }

    if (trace == nil) return;
    static NSTimeInterval lastLog = 0.0;
    NSTimeInterval now = NSDate.timeIntervalSinceReferenceDate;
    static NSString *lastTrace = nil;
    NSMutableArray<NSString *> *final = [NSMutableArray array];
    for (UIView *slot in keep) [final addObject:[names objectForKey:slot] ?: @"?"];
    NSString *line = [NSString stringWithFormat:@"fixed slots=%@ final=%@ order=%@",
        [trace componentsJoinedByString:@","], [final componentsJoinedByString:@","],
        [order componentsJoinedByString:@","]];
    if (now - lastLog > 2.0 || ![line isEqualToString:lastTrace]) {
        lastLog = now;
        lastTrace = line;
        YTKACEDebugLog(@"actionbar", @"%@", line);
    }
}

static void YTKACEEnsureActionCellReuseHook(void) {
    YTKACEEnsureIconNameHooks();
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        YTKACEInstallInstanceHook(
            @"_ASCollectionViewCell",
            @"layoutSubviews",
            (IMP)YTKACEHostCellLayout,
            &OriginalContentHostCellLayout
        );
        YTKACEInstallInstanceHook(
            @"_ASCollectionViewCell",
            @"prepareForReuse",
            (IMP)YTKACEActionCellPrepareForReuse,
            &OriginalActionCellPrepareForReuse
        );
    });
}

static UIView *YTKACEActionContainer(UIView *view) {
    if (YTKACEIsActionButtonIdentifier(view.accessibilityIdentifier)) {
        return view;
    }
    UIView *candidate = view;
    UIView *best = view;
    for (NSUInteger index = 0; candidate.superview != nil && index < 7; index++) {
        UIView *parent = candidate.superview;
        NSArray<NSString *> *buttons = YTKACEActionButtonIdentifiers(parent);
        NSUInteger sizable = YTKACESizableChildCount(parent);
        if ([parent isKindOfClass:UIStackView.class]) {
            YTKACERestoreHiddenView(parent);
            best = candidate;
            break;
        }
        CGFloat width = CGRectGetWidth(parent.bounds);
        CGFloat height = CGRectGetHeight(parent.bounds);
        if (width <= 0.0 || height <= 0.0) {
            break;
        }
        if (width > 180.0 || height > 130.0) {
            break;
        }
        if (buttons.count > 1 || sizable > 1) {
            YTKACERestoreHiddenView(parent);
            break;
        }
        best = parent;
        candidate = parent;
    }
    return best;
}

static void YTKACECompactFixedActionGroup(UIView *target) {
    UIView *group = target.superview;
    if (group == nil || CGRectGetHeight(group.bounds) < 40.0 ||
        CGRectGetHeight(group.bounds) > 56.0 ||
        CGRectGetWidth(group.bounds) < 160.0 ||
        CGRectGetWidth(group.bounds) > 260.0) {
        return;
    }
    if (objc_getAssociatedObject(group,
            YTKACEActionGroupCompactAssociation) != nil) {
        return;
    }
    objc_setAssociatedObject(group,
                             YTKACEActionGroupCompactAssociation,
                             @YES,
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    __weak UIView *weakGroup = group;
    dispatch_async(dispatch_get_main_queue(), ^{
        UIView *strongGroup = weakGroup;
        if (strongGroup == nil) return;
        NSArray<UIView *> *slots = [strongGroup.subviews
            filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:
                ^BOOL(UIView *view, __unused NSDictionary *bindings) {
                    CGFloat width = CGRectGetWidth(view.frame);
                    CGFloat height = CGRectGetHeight(view.frame);
                    return width >= 32.0 && width <= 56.0 &&
                           height >= 40.0 && height <= 56.0;
                }]];
        slots = [slots sortedArrayUsingComparator:
            ^NSComparisonResult(UIView *left, UIView *right) {
                CGFloat leftX = CGRectGetMinX(left.frame);
                CGFloat rightX = CGRectGetMinX(right.frame);
                if (leftX < rightX) return NSOrderedAscending;
                if (leftX > rightX) return NSOrderedDescending;
                return NSOrderedSame;
            }];
        if (slots.count < 3) {
            objc_setAssociatedObject(strongGroup,
                                     YTKACEActionGroupCompactAssociation,
                                     nil,
                                     OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            return;
        }
        CGFloat cursor = CGRectGetMinX(slots.firstObject.frame);
        for (UIView *slot in slots) {
            if (slot.hidden || slot.alpha <= 0.01) continue;
            CGRect frame = slot.frame;
            frame.origin.x = cursor;
            slot.frame = frame;
            cursor += CGRectGetWidth(frame);
        }
        objc_setAssociatedObject(strongGroup,
                                 YTKACEActionGroupCompactAssociation,
                                 nil,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    });
}

static NSArray *YTKACEFilterActionButtons(id receiver, SEL selector,
                                           IMP original) {
    NSArray *items = original == NULL ? nil :
        ((id (*)(id, SEL))original)(receiver, selector);
    if (![items isKindOfClass:NSArray.class] || items.count == 0) return items;
    if (!YTKACEAnyActionPreferenceEnabled()) return items;
    NSMutableArray *filtered = [NSMutableArray arrayWithCapacity:items.count];
    for (id item in items) {
        NSString *preference = YTKACEActionPreference(item);
        if (preference.length != 0 && YTKACEFeatureEnabled(preference)) continue;
        [filtered addObject:item];
    }
    return filtered.count == items.count ? items : filtered;
}

static void YTKACEActionViewDidMove(UIView *receiver, SEL selector) {
    if (OriginalActionViewDidMove != NULL) {
        ((void (*)(id, SEL))OriginalActionViewDidMove)(receiver, selector);
    }
}

static void YTKACEActionsViewDidMove(UIView *receiver, SEL selector) {
    if (OriginalActionsViewDidMove != NULL) {
        ((void (*)(id, SEL))OriginalActionsViewDidMove)(receiver, selector);
    }
}

static void YTKACEActionCellDidMove(UIView *receiver, SEL selector) {
    if (OriginalActionCellDidMove != NULL) {
        ((void (*)(id, SEL))OriginalActionCellDidMove)(receiver, selector);
    }
}

#define YTKACE_ACTION_WRAPPER(name, storage) \
static NSArray *name(id receiver, SEL selector) { \
    return YTKACEFilterActionButtons(receiver, selector, storage); \
}

YTKACE_ACTION_WRAPPER(YTKACEScrollableActionButtonsArray, OriginalScrollableActionButtonsArray)
YTKACE_ACTION_WRAPPER(YTKACEScrollableActionBarButtonsArray, OriginalScrollableActionBarButtonsArray)
YTKACE_ACTION_WRAPPER(YTKACEScrollableButtonsArray, OriginalScrollableButtonsArray)
YTKACE_ACTION_WRAPPER(YTKACEScrollableActionsArray, OriginalScrollableActionsArray)
YTKACE_ACTION_WRAPPER(YTKACEActionButtonsArray, OriginalActionButtonsArray)
YTKACE_ACTION_WRAPPER(YTKACEActionBarButtonsArray, OriginalActionBarButtonsArray)
YTKACE_ACTION_WRAPPER(YTKACEButtonsArray, OriginalButtonsArray)
YTKACE_ACTION_WRAPPER(YTKACEActionsArray, OriginalActionsArray)

static id YTKACEContentValue(id object, NSString *key) {
    if (object == nil || key.length == 0) {
        return nil;
    }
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

static BOOL YTKACEClassContains(id object, NSArray<NSString *> *needles);


/// Field names on `cls` whose name matches something we filter, paired with the
/// generated -has<Field> selector. Computed once per class.



static const void *YTKACEStructuralTokenAssociation =
    &YTKACEStructuralTokenAssociation;




static const void *YTKACEClassTokenAssociation = &YTKACEClassTokenAssociation;

static NSString *YTKACEClassToken(id object) {
    if (object == nil) return @"";
    // The lowercased name is shared by all instances, including recycled rows.
    Class cls = [object class];
    if (!cls) return @"";
    NSString *cached = objc_getAssociatedObject(cls, YTKACEClassTokenAssociation);
    if (cached != nil) return cached;
    NSString *value = NSStringFromClass(cls).lowercaseString ?: @"";
    objc_setAssociatedObject(cls, YTKACEClassTokenAssociation, value, OBJC_ASSOCIATION_COPY);
    return value;
}

__attribute__((unused))
static BOOL YTKACEClassLooksLikeContainer(id object) {
    NSString *token = YTKACEClassToken(object);
    return [token containsString:@"shelfrenderer"] ||
           [token containsString:@"richsectionrenderer"] ||
           [token containsString:@"itemsectionrenderer"] ||
           [token containsString:@"richshelfrenderer"] ||
           [token containsString:@"sectionrenderer"] ||
           [token containsString:@"elementrenderer"];
}

static BOOL YTKACEClassContains(id object, NSArray<NSString *> *needles) {
    NSString *token = YTKACEClassToken(object);
    if (token.length == 0) return NO;
    for (NSString *needle in needles) {
        if ([token containsString:needle]) return YES;
    }
    return NO;
}

__attribute__((unused))
static BOOL YTKACEChildClassContains(id section, NSArray<NSString *> *needles) {
    NSArray *entries = YTKACEContentValue(section, @"contentsArray");
    if ([entries isKindOfClass:NSArray.class]) {
        for (id entry in entries) {
            if (YTKACEClassContains(entry, needles)) return YES;
        }
    }
    return NO;
}

static const NSUInteger YTKACEFeedChildScanLimit = 64;

static _Atomic BOOL YTKACEFeedHideShorts = NO;
static _Atomic BOOL YTKACEFeedKeepHomeShorts = NO;
static _Atomic BOOL YTKACEFeedKeepSubsShorts = NO;
static _Atomic BOOL YTKACEFeedKeepSearchShorts = NO;
static _Atomic BOOL YTKACEFeedKeepChannelShorts = NO;
static _Atomic BOOL YTKACEFeedHideProducts = NO;
static _Atomic BOOL YTKACEFeedHideCommunity = NO;
static _Atomic BOOL YTKACEFeedHideHorizontalShelves = NO;
static _Atomic BOOL YTKACEFeedHideMixes = NO;
static _Atomic BOOL YTKACEFeedHideHomeLive = NO;
static _Atomic BOOL YTKACEFeedHideUpcoming = NO;
static _Atomic BOOL YTKACEFeedHidePlayables = NO;
static _Atomic BOOL YTKACEFeedHideAIBlock = NO;
static _Atomic BOOL YTKACEFeedHideAIWarn = NO;
static _Atomic BOOL YTKACEFeedHideAny = NO;
static _Atomic BOOL YTKACEFeedActionHideAny = NO;
static _Atomic BOOL YTKACEContentHideAny = NO;

static void YTKACEFeedRefreshFlags(void) {
    BOOL hideShorts =
        YTKACEFeatureEnabled(@"YTKACE.Preference.Shorts.FeedHidden");
    BOOL hideProducts =
        YTKACEFeatureEnabled(@"YTKACE.Preference.Overlay.ProductsHidden");
    BOOL hideCommunity =
        YTKACEFeatureEnabled(@"YTKACE.Preference.Feed.CommunityPostsHidden");
    BOOL hideHorizontalShelves =
        YTKACEFeatureEnabled(@"YTKACE.Preference.Feed.HorizontalShelvesHidden");
    BOOL hideMixes =
        YTKACEFeatureEnabled(@"YTKACE.Preference.Feed.MixesHidden");
    BOOL hideHomeLive =
        YTKACEFeatureEnabled(@"YTKACE.Preference.Feed.HomeLiveHidden");
    BOOL hidePlayables =
        YTKACEFeatureEnabled(@"YTKACE.Preference.Feed.PlayablesHidden");
    BOOL hideUpcoming = YTKACEFeatureEnabled(@"YTKACE.Preference.Feed.UpcomingHidden");
    BOOL hideAIBlock = YTKACEFeatureEnabled(@"YTKACE.Preference.Feed.AIChannelsHidden");
    BOOL hideAIWarn = YTKACEFeatureEnabled(@"YTKACE.Preference.Feed.SuspectedAIChannelsHidden");
    if (hideAIBlock || hideAIWarn) YTKACEAiSListRefreshIfStale();
    BOOL hideAny = (hideShorts || hideProducts || hideHomeLive || hideUpcoming ||
        hideCommunity || hideHorizontalShelves || hideMixes || hidePlayables || hideAIBlock || hideAIWarn);
    BOOL actionHideAny = YTKACEAnyActionPreferenceEnabled();
    BOOL contentHideAny = (hideAny ||
        actionHideAny ||
        YTKACEFeatureEnabled(@"YTKACE.Preference.Overlay.CommentsHidden") ||
        YTKACEFeatureEnabled(@"YTKACE.Preference.Overlay.CommentPreviewsHidden") ||
        YTKACEShortsSuggestionPillHidden() ||
        YTKACEFeatureEnabled(@"YTKACE.Preference.Overlay.CommentGuidelinesHidden") ||
        YTKACEFeatureEnabled(@"YTKACE.Preference.Navigation.TopicsHidden") ||
        YTKACEFeatureEnabled(@"YTKACE.Preference.Privacy.SearchHistoryDisabled") ||
        YTKACEFeatureEnabled(@"YTKACE.Preference.Overlay.PaidPromotionHidden") ||
        YTKACEFeatureEnabled(@"YTKACE.Preference.Ads.PremiumPromosHidden") ||
        YTKACEFeatureEnabled(@"YTKACE.Preference.App.UpdatePromptHidden") ||
        YTKACEFeatureEnabled(@"YTKACE.Preference.Overlay.SuggestedVideosHidden") ||
        YTKACEFeatureEnabled(@"YTKACE.Preference.Overlay.ContinueWatchingDisabled") ||
        YTKACEFeatureEnabled(@"YTKACE.Preference.Shorts.PauseCardHidden") ||
        YTKACEFeatureEnabled(@"YTKACE.Preference.Shorts.StickerAdsHidden"));
    atomic_store(&YTKACEFeedHideShorts, hideShorts);
    atomic_store(&YTKACEFeedKeepHomeShorts,
        YTKACEFeatureEnabled(@"YTKACE.Preference.Shorts.HomeKept"));
    atomic_store(&YTKACEFeedKeepSubsShorts,
        YTKACEFeatureEnabled(@"YTKACE.Preference.Shorts.SubscriptionsKept"));
    atomic_store(&YTKACEFeedKeepSearchShorts,
        YTKACEFeatureEnabled(@"YTKACE.Preference.Shorts.SearchKept"));
    atomic_store(&YTKACEFeedKeepChannelShorts,
        YTKACEFeatureEnabled(@"YTKACE.Preference.Shorts.ChannelsKept"));
    atomic_store(&YTKACEFeedHideProducts, hideProducts);
    atomic_store(&YTKACEFeedHideCommunity, hideCommunity);
    atomic_store(&YTKACEFeedHideHorizontalShelves, hideHorizontalShelves);
    atomic_store(&YTKACEFeedHideMixes, hideMixes);
    atomic_store(&YTKACEFeedHideHomeLive, hideHomeLive);
    atomic_store(&YTKACEFeedHideUpcoming, hideUpcoming);
    atomic_store(&YTKACEFeedHidePlayables, hidePlayables);
    atomic_store(&YTKACEFeedHideAIBlock, hideAIBlock);
    atomic_store(&YTKACEFeedHideAIWarn, hideAIWarn);
    atomic_store(&YTKACEFeedHideAny, hideAny);
    atomic_store(&YTKACEFeedActionHideAny, actionHideAny);
    atomic_store(&YTKACEContentHideAny, contentHideAny);
}

static void YTKACEFeedScheduleRefresh(void) {
    static BOOL pending = NO;
    if (pending) return;
    pending = YES;
    dispatch_async(dispatch_get_main_queue(), ^{
        pending = NO;
        YTKACEFeedRefreshFlags();
    });
}

static void YTKACEFeedEnsureFlagObserver(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        YTKACEFeedRefreshFlags();
        NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
        [center addObserverForName:YTKACEPreferencesDidChangeNotification
                            object:nil
                             queue:NSOperationQueue.mainQueue
                        usingBlock:^(__unused NSNotification *note) {
                            YTKACEFeedScheduleRefresh();
                        }];
        [center addObserverForName:UIApplicationWillEnterForegroundNotification
                            object:nil
                             queue:NSOperationQueue.mainQueue
                        usingBlock:^(__unused NSNotification *note) {
                            YTKACEFeedScheduleRefresh();
                        }];
    });
}

static SEL YTKACESelContentsArray;
static SEL YTKACESelItemsArray;
static SEL YTKACESelContent;
static SEL YTKACESelElementRenderer;
static SEL YTKACESelShelfRenderer;
static SEL YTKACESelHorizontalListRenderer;
static SEL YTKACESelItemSectionRenderer;
static SEL YTKACESelExpandedShelfContentsRenderer;
static SEL YTKACESelElementIdentifier;
static SEL YTKACESelSharedElementIdentifier;
static SEL YTKACESelData;
static SEL YTKACESelHasReelItemRenderer;
static SEL YTKACESelHasMerchShelfRenderer;
static SEL YTKACESelHasMerchItemRenderer;
static SEL YTKACESelHasCommunity[5];
static SEL YTKACESelHasGame[2];
static SEL YTKACEFeedContainerSels[8];

static void YTKACEFeedInitSels(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        YTKACESelContentsArray = @selector(contentsArray);
        YTKACESelItemsArray = @selector(itemsArray);
        YTKACESelContent = @selector(content);
        YTKACESelElementRenderer = @selector(elementRenderer);
        YTKACESelShelfRenderer = @selector(shelfRenderer);
        YTKACESelHorizontalListRenderer = @selector(horizontalListRenderer);
        YTKACESelItemSectionRenderer = @selector(itemSectionRenderer);
        YTKACESelExpandedShelfContentsRenderer =
            @selector(expandedShelfContentsRenderer);
        YTKACESelElementIdentifier = @selector(elementIdentifier);
        YTKACESelSharedElementIdentifier = @selector(sharedElementIdentifier);
        YTKACESelData = @selector(data);
        YTKACESelHasReelItemRenderer = @selector(hasReelItemRenderer);
        YTKACESelHasMerchShelfRenderer =
            @selector(hasMerchandiseShelfRenderer);
        YTKACESelHasMerchItemRenderer =
            @selector(hasMerchandiseItemRenderer);
        YTKACESelHasCommunity[0] =
            @selector(hasCommunityPostSectionRenderer);
        YTKACESelHasCommunity[1] = @selector(hasCommunityPost);
        YTKACESelHasCommunity[2] =
            @selector(hasBackstagePostElementRenderer);
        YTKACESelHasCommunity[3] = @selector(hasPostsContainerRenderer);
        YTKACESelHasCommunity[4] =
            @selector(hasChannelPostBulletinRenderer);
        YTKACESelHasGame[0] = @selector(hasGameCardRenderer);
        YTKACESelHasGame[1] = @selector(hasGameDetailsRenderer);
        YTKACEFeedContainerSels[0] = YTKACESelContentsArray;
        YTKACEFeedContainerSels[1] = YTKACESelItemsArray;
        YTKACEFeedContainerSels[2] = YTKACESelContent;
        YTKACEFeedContainerSels[3] = YTKACESelElementRenderer;
        YTKACEFeedContainerSels[4] = YTKACESelShelfRenderer;
        YTKACEFeedContainerSels[5] = YTKACESelHorizontalListRenderer;
        YTKACEFeedContainerSels[6] = YTKACESelItemSectionRenderer;
        YTKACEFeedContainerSels[7] =
            YTKACESelExpandedShelfContentsRenderer;
    });
}

static inline BOOL YTKACEFastHasSel(id object, SEL selector) {
    if (object == nil || selector == NULL) return NO;
    if (![object respondsToSelector:selector]) return NO;
    @try {
        return ((BOOL (*)(id, SEL))objc_msgSend)(object, selector);
    } @catch (__unused NSException *exception) {
        return NO;
    }
}

static inline BOOL YTKACEFastHasAnySel(id object, SEL *selectors,
                                       NSUInteger count) {
    for (NSUInteger i = 0; i < count; i++) {
        if (YTKACEFastHasSel(object, selectors[i])) return YES;
    }
    return NO;
}

static inline id YTKACEFastChildSel(id object, SEL selector) {
    if (object == nil || selector == NULL) return nil;
    if (![object respondsToSelector:selector]) return nil;
    @try {
        return ((id (*)(id, SEL))objc_msgSend)(object, selector);
    } @catch (__unused NSException *exception) {
        return nil;
    }
}

static NSArray *YTKACEFastContents(id object) {
    if (object == nil) return nil;
    YTKACEFeedInitSels();
    id value = YTKACEFastChildSel(object, YTKACESelContentsArray);
    return [value isKindOfClass:NSArray.class] ? value : nil;
}

static BOOL YTKACEFastEntryMatchesSel(id entry,
                                      SEL *flags, NSUInteger flagCount,
                                      NSArray<NSString *> *classes) {
    if (entry == nil) return NO;
    if (classes != nil && YTKACEClassContains(entry, classes)) return YES;
    if (flags != NULL && flagCount != 0 &&
        YTKACEFastHasAnySel(entry, flags, flagCount)) {
        return YES;
    }
    id nested = YTKACEFastChildSel(entry, YTKACESelElementRenderer);
    if (nested != nil && nested != entry) {
        if (classes != nil && YTKACEClassContains(nested, classes)) return YES;
        if (flags != NULL && flagCount != 0 &&
            YTKACEFastHasAnySel(nested, flags, flagCount)) {
            return YES;
        }
    }
    return NO;
}

static BOOL YTKACEFastIdentifierMatches(id object,
                                         NSArray<NSString *> *markers) {
    if (object == nil || markers == nil || markers.count == 0) return NO;
    YTKACEFeedInitSels();
    SEL keys[2] = { YTKACESelElementIdentifier,
                    YTKACESelSharedElementIdentifier };
    for (NSUInteger k = 0; k < 2; k++) {
        id value = YTKACEFastChildSel(object, keys[k]);
        if (![value isKindOfClass:NSString.class] ||
            ((NSString *)value).length == 0) {
            continue;
        }
        NSString *valueStr = (NSString *)value;
        if ([valueStr rangeOfString:@"."].location == NSNotFound &&
            [valueStr canBeConvertedToEncoding:NSASCIIStringEncoding]) {
            for (NSString *marker in markers) {
                if (marker.length != 0 &&
                    [valueStr rangeOfString:marker
                                    options:NSCaseInsensitiveSearch].location != NSNotFound) return YES;
            }
        } else {
            NSString *token = [[valueStr lowercaseString]
                stringByReplacingOccurrencesOfString:@"." withString:@"_"];
            for (NSString *marker in markers) {
                if (marker.length != 0 && [token containsString:marker]) return YES;
            }
        }
    }
    return NO;
}

typedef NS_OPTIONS(NSUInteger, YTKACEFeedKind) {
    YTKACEFeedKindShorts    = 1 << 0,
    YTKACEFeedKindProducts  = 1 << 1,
    YTKACEFeedKindCommunity = 1 << 2,
    YTKACEFeedKindPlayable  = 1 << 3,
    YTKACEFeedKindHorizontalShelves = 1 << 4,
    YTKACEFeedKindLive      = 1 << 5,
    YTKACEFeedKindUpcoming  = 1 << 6,
};

static NSArray<NSString *> *YTKACEShortsClasses(void) {
    static NSArray<NSString *> *v;
    static dispatch_once_t t;
    dispatch_once(&t, ^{ v = @[@"reelitemrenderer"]; });
    return v;
}
static NSArray<NSString *> *YTKACEShortsIdentifiers(void) {
    static NSArray<NSString *> *v;
    static dispatch_once_t t;
    dispatch_once(&t, ^{ v = @[@"shorts_shelf", @"reel_shelf",
        @"shorts_lockup", @"shortslockup",
        @"shorts_video_cell", @"reelwatchendpoint"]; });
    return v;
}
static NSArray<NSString *> *YTKACEProductsClasses(void) {
    static NSArray<NSString *> *v;
    static dispatch_once_t t;
    dispatch_once(&t, ^{ v = @[@"merchandiseshelfrenderer",
        @"merchandiseitemrenderer"]; });
    return v;
}
static NSArray<NSString *> *YTKACEProductsIdentifiers(void) {
    static NSArray<NSString *> *v;
    static dispatch_once_t t;
    dispatch_once(&t, ^{ v = @[@"merchandise_shelf", @"merchandise_item",
        @"product_shelf", @"products_shelf", @"shopping_shelf",
        @"product_in_video", @"products_in_video",
        @"promoted_sparkles_text_product"]; });
    return v;
}
static NSArray<NSString *> *YTKACECommunityClasses(void) {
    static NSArray<NSString *> *v;
    static dispatch_once_t t;
    dispatch_once(&t, ^{ v = @[@"communitypostsectionrenderer",
        @"postscontainerrenderer", @"communitypostrenderer",
        @"backstagepostrenderer", @"backstageimagerenderer",
        @"sharedpostrenderer"]; });
    return v;
}
static NSArray<NSString *> *YTKACECommunityIdentifiers(void) {
    static NSArray<NSString *> *v;
    static dispatch_once_t t;
    dispatch_once(&t, ^{ v = @[@"community_post", @"communitypost",
        @"backstage"]; });
    return v;
}
static NSArray<NSString *> *YTKACEPlayableClasses(void) {
    static NSArray<NSString *> *v;
    static dispatch_once_t t;
    dispatch_once(&t, ^{ v = @[@"playablesshelfrenderer",
        @"playableitemrenderer", @"compactboxgamerenderer",
        @"playablegamerenderer", @"gamecardrenderer",
        @"gamedetailsrenderer"]; });
    return v;
}
static NSArray<NSString *> *YTKACEPlayableIdentifiers(void) {
    static NSArray<NSString *> *v;
    static dispatch_once_t t;
    dispatch_once(&t, ^{ v = @[@"playables_shelf", @"playableshelf",
        @"playable_game", @"playablegame",
        @"horizontal_gaming_shelf", @"mini_game_card"]; });
    return v;
}

static BOOL YTKACEFastShouldDescend(id object) {
    if (object == nil) return NO;
    if ([object isKindOfClass:NSString.class] ||
        [object isKindOfClass:NSNumber.class] ||
        [object isKindOfClass:NSData.class] ||
        [object isKindOfClass:NSDate.class] ||
        [object isKindOfClass:NSValue.class] ||
        [object isKindOfClass:NSURL.class]) {
        return NO;
    }
    return YES;
}

static inline YTKACEFeedKind YTKACEFeedKindForNode(id node,
                                                  YTKACEFeedKind wanted) {
    YTKACEFeedKind found = 0;
    if (wanted & YTKACEFeedKindShorts) {
        if (YTKACEClassContains(node, YTKACEShortsClasses()) ||
            YTKACEFastHasSel(node, YTKACESelHasReelItemRenderer) ||
            YTKACEFastIdentifierMatches(node, YTKACEShortsIdentifiers())) {
            found |= YTKACEFeedKindShorts;
        } else {
            id nested = YTKACEFastChildSel(node, YTKACESelElementRenderer);
            if (nested != nil && nested != node &&
                (YTKACEClassContains(nested, YTKACEShortsClasses()) ||
                 YTKACEFastHasSel(nested, YTKACESelHasReelItemRenderer))) {
                found |= YTKACEFeedKindShorts;
            }
        }
    }
    if ((wanted & YTKACEFeedKindProducts) && !(found & YTKACEFeedKindProducts)) {
        SEL f[2] = { YTKACESelHasMerchShelfRenderer,
                     YTKACESelHasMerchItemRenderer };
        if (YTKACEFastEntryMatchesSel(node, f, 2,
                                      YTKACEProductsClasses()) ||
            YTKACEFastIdentifierMatches(node,
                                        YTKACEProductsIdentifiers())) {
            found |= YTKACEFeedKindProducts;
        }
    }
    if ((wanted & YTKACEFeedKindCommunity) &&
        !(found & YTKACEFeedKindCommunity)) {
        if (YTKACEFastEntryMatchesSel(node, YTKACESelHasCommunity, 5,
                                      YTKACECommunityClasses()) ||
            YTKACEFastIdentifierMatches(node,
                                        YTKACECommunityIdentifiers())) {
            found |= YTKACEFeedKindCommunity;
        }
    }
    if ((wanted & YTKACEFeedKindPlayable) &&
        !(found & YTKACEFeedKindPlayable)) {
        if (YTKACEFastEntryMatchesSel(node, YTKACESelHasGame, 2,
                                      YTKACEPlayableClasses()) ||
            YTKACEFastIdentifierMatches(node,
                                        YTKACEPlayableIdentifiers())) {
            found |= YTKACEFeedKindPlayable;
        }
    }
    return found;
}

static YTKACEFeedKind YTKACEFeedKindStructural(id section,
                                              YTKACEFeedKind wanted,
                                              BOOL *outTruncated) {
    if (outTruncated != NULL) *outTruncated = NO;
    if (section == nil || wanted == 0) return 0;
    YTKACEFeedInitSels();
    NSHashTable *visited = [NSHashTable hashTableWithOptions:
        NSPointerFunctionsObjectPointerPersonality |
        NSPointerFunctionsWeakMemory];
    NSMutableArray *pending = [NSMutableArray arrayWithObject:section];
    NSMutableArray *depths = [NSMutableArray arrayWithObject:@0];
    YTKACEFeedKind found = 0;
    NSUInteger scanned = 0;
    while (pending.count != 0 && pending.count < 4096) {
        if (scanned >= YTKACEFeedChildScanLimit) {
            if (outTruncated != NULL) *outTruncated = YES;
            break;
        }
        id node = pending.lastObject;
        [pending removeLastObject];
        NSNumber *depth = depths.lastObject;
        [depths removeLastObject];
        if (node == nil || [visited containsObject:node]) continue;
        [visited addObject:node];
        scanned++;
        found |= YTKACEFeedKindForNode(node, wanted & ~found);
        if ((found & wanted) == wanted) return found;
        if (depth.unsignedIntegerValue >= 3) continue;
        NSNumber *next = @(depth.unsignedIntegerValue + 1);
        if ([node isKindOfClass:NSArray.class]) {
            for (id child in (NSArray *)node) {
                if (!YTKACEFastShouldDescend(child)) continue;
                if ([visited containsObject:child]) continue;
                [pending addObject:child];
                [depths addObject:next];
            }
            continue;
        }
        if (!YTKACEFastShouldDescend(node)) continue;
        for (NSUInteger i = 0; i < 8; i++) {
            id child = YTKACEFastChildSel(node, YTKACEFeedContainerSels[i]);
            if (child == nil || child == node) continue;
            if ([child isKindOfClass:NSArray.class]) {
                for (id grand in (NSArray *)child) {
                    if (!YTKACEFastShouldDescend(grand)) continue;
                    if ([visited containsObject:grand]) continue;
                    [pending addObject:grand];
                    [depths addObject:next];
                }
            } else {
                if (!YTKACEFastShouldDescend(child)) continue;
                if ([visited containsObject:child]) continue;
                [pending addObject:child];
                [depths addObject:next];
            }
        }
    }
    return found;
}

static BOOL YTKACEFastEntryIsReel(id entry) {
    if (entry == nil) return NO;
    YTKACEFeedInitSels();
    if (YTKACEClassContains(entry, YTKACEShortsClasses())) return YES;
    if (YTKACEFastHasSel(entry, YTKACESelHasReelItemRenderer)) return YES;
    id nested = YTKACEFastChildSel(entry, YTKACESelElementRenderer);
    if (nested != nil && nested != entry) {
        if (YTKACEClassContains(nested, YTKACEShortsClasses())) return YES;
        if (YTKACEFastHasSel(nested, YTKACESelHasReelItemRenderer)) return YES;
    }
    return NO;
}

static BOOL YTKACEFastAllChildrenReel(id section) {
    NSArray *entries = YTKACEFastContents(section);
    if (![entries isKindOfClass:NSArray.class] || entries.count == 0) return NO;
    for (id entry in entries) {
        if (!YTKACEFastEntryIsReel(entry)) return NO;
    }
    return YES;
}



static const void *YTKACENormalizedDescriptionAssociation =
    &YTKACENormalizedDescriptionAssociation;

static NSString *YTKACENormalizedDescription(id object) {
    if (object == nil) return @"";
    NSString *cached = objc_getAssociatedObject(
        object, YTKACENormalizedDescriptionAssociation);
    if (cached != nil) return cached;
    NSString *value = [[[object description] lowercaseString]
        stringByReplacingOccurrencesOfString:@"." withString:@"_"];
    if (value == nil) value = @"";
    objc_setAssociatedObject(object, YTKACENormalizedDescriptionAssociation, value,
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return value;
}

static const void *YTKACESectionBytesAssociation =
    &YTKACESectionBytesAssociation;

static NSData *YTKACESectionBytes(id section) {
    if (section == nil) return nil;
    NSData *cached = objc_getAssociatedObject(section,
                                              YTKACESectionBytesAssociation);
    if (cached != nil) {
        return cached.length == 0 ? nil : cached;
    }
    YTKACEFeedInitSels();
    id data = YTKACEFastChildSel(section, YTKACESelData);
    if (![data isKindOfClass:NSData.class]) data = nil;
    objc_setAssociatedObject(section, YTKACESectionBytesAssociation,
                             data ?: [NSData data],
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return data;
}

static NSData *YTKACEDescendantBytes(id section) {
    YTKACEFeedInitSels();
    NSMutableData *combined = nil;
    for (NSUInteger i = 0; i < 8; i++) {
        id child = YTKACEFastChildSel(section, YTKACEFeedContainerSels[i]);
        if (child == nil) continue;
        NSArray *entries = [child isKindOfClass:NSArray.class]
            ? (NSArray *)child : @[child];
        NSUInteger taken = 0;
        for (id entry in entries) {
            if (taken >= 12) break;
            taken++;
            NSData *bytes = YTKACESectionBytes(entry);
            if (bytes.length == 0) continue;
            if (combined == nil) combined = [NSMutableData data];
            [combined appendData:bytes];
        }
    }
    return combined;
}


static BOOL YTKACEBytesContain(NSData *haystack, NSArray<NSString *> *needles) {
    if (haystack.length == 0) return NO;
    for (NSString *needle in needles) {
        if ([needle containsString:@"renderer"] &&
            ![needle containsString:@"_"]) {
            continue;  // class-name style marker, never present in the wire form
        }
        NSData *pattern = [needle dataUsingEncoding:NSUTF8StringEncoding];
        if (pattern.length == 0) continue;
        if ([haystack rangeOfData:pattern
                           options:0
                             range:NSMakeRange(0, haystack.length)].location
                != NSNotFound) {
            return YES;
        }
    }
    return NO;
}

static NSArray<NSString *> *YTKACEProductsMarkers(void) {
    static NSArray<NSString *> *v;
    static dispatch_once_t t;
    dispatch_once(&t, ^{ v = @[
        @"merchandise_shelf", @"merchandise_item",
        @"product_shelf", @"products_shelf", @"shopping_shelf",
        @"shopping_description_shelf",
        @"promoted_sparkles_text_product_watch",
        @"product_in_video", @"products_in_video"
    ]; });
    return v;
}

static NSArray<NSString *> *YTKACEShortsBytesMarkers(void) {
    static NSArray<NSString *> *v;
    static dispatch_once_t t;
    dispatch_once(&t, ^{ v = @[
        @"/frame0.jpg",
        @"/oar1.jpg",
        @"/oar2.jpg",
        @"/oar3.jpg",
        @"/oardefault.jpg",
        @"inline_shorts",
        @"reel_carousel",
        @"reel_item",
        @"reel_shelf",
        @"reelitem",
        @"reelwatchendpoint",
        @"shorts-shelf-item",
        @"shorts_grid",
        @"shorts_lockup",
        @"shorts_lockup_cell",
        @"shorts_pivot_item",
        @"shorts_shelf",
        @"shorts_shelf_carousel",
        @"shorts_video_cell",
        @"shortslockup",
        @"shortslockupviewmodel",
        @"shortsshelfeml"
    ]; });
    return v;
}
static NSArray<NSString *> *YTKACECommunityBytesMarkers(void) {
    static NSArray<NSString *> *v;
    static dispatch_once_t t;
    dispatch_once(&t, ^{ v = @[
        @"backstage_post",
        @"community_post",
        @"community_post_section",
        @"id.ui.backstage.original_post",
        @"id.ui.backstage.post",
        @"id.ui.backstage.post_menu_button",
        @"id_ui_backstage_original_post",
        @"image_post_root.eml",
        @"image_post_responsive_root",
        @"backstage.post",
        @"images_post_responsive_root",
        @"images_post_responsive_root.eml",
        @"images_post_root",
        @"images_post_root.eml",
        @"images_post_root_slim",
        @"images_post_root_slim.eml",
        @"images_post_slim",
        @"options_post_responsive_root",
        @"options_post_responsive_root.eml",
        @"options_post_root",
        @"poll_post_responsive_root",
        @"poll_post_responsive_root.eml",
        @"poll_post_root",
        @"post_base_wrapper",
        @"post_base_wrapper.eml",
        @"post_base_wrapper_slim",
        @"post_base_wrapper_slim.eml",
        @"post_shelf",
        @"post_shelf_slim",
        @"post_shelf_slim.eml",
        @"shared_post_responsive_root",
        @"shared_post_responsive_root.eml",
        @"shared_post_root",
        @"shared_post_root.eml",
        @"text_post_responsive_root",
        @"text_post_responsive_root.eml",
        @"text_post_root",
        @"text_post_root.eml",
        @"text_post_root_slim",
        @"videos_post_responsive_root",
        @"videos_post_responsive_root.eml",
        @"videos_post_root",
        @"videos_post_root.eml",
        @"channel_post_bulletin",
        @"FEpost_home",
        @"PostItemIndicatorState",
        @"posts_lockup"
    ]; });
    return v;
}
static NSArray<NSString *> *YTKACEMixBytesMarkers(void) {
    static NSArray<NSString *> *v;
    static dispatch_once_t t;
    dispatch_once(&t, ^{ v = @[
        @"&list=RD"
    ]; });
    return v;
}
static NSArray<NSString *> *YTKACEPlayableBytesMarkers(void) {
    static NSArray<NSString *> *v;
    static dispatch_once_t t;
    dispatch_once(&t, ^{ v = @[
        @"playables_shelf", @"playableshelf",
        @"playable_game", @"playablegame",
        @"playables.shelf", @"playable.game",
        @".com/playables/", @"playables_shelf.eml",
        @"playable_card.eml",
        @"horizontal_gaming_shelf", @"mini_game_card"
    ]; });
    return v;
}

// Live videos carry the LIVE badge's icon; their view count reads "N
// watching". The Live filter chip carries the icon too, but chip bars are
// never filtered (YTKACEFeedKindForSection).
static NSArray<NSString *> *YTKACELiveBytesMarkers(void) {
    static NSArray<NSString *> *v;
    static dispatch_once_t t;
    dispatch_once(&t, ^{ v = @[
        @"youtube_outline_experimental/live_24pt"
    ]; });
    return v;
}

// Scheduled streams and premieres have a Notify me button whose command is the
// reminder endpoint, field 123790168 (key bytes c2 b5 9c d8 03). Nothing else
// in a feed carries it, and it's the same in every language.
static BOOL YTKACEBytesHaveReminder(NSData *bytes) {
    static NSData *key;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        const unsigned char raw[] = {0xc2, 0xb5, 0x9c, 0xd8, 0x03};
        key = [NSData dataWithBytes:raw length:sizeof(raw)];
    });
    return bytes.length != 0 && [bytes rangeOfData:key options:0 range:NSMakeRange(0, bytes.length)].location != NSNotFound;
}

static NSArray<NSString *> *YTKACEHorizontalShelfBytesMarkers(void) {
    static NSArray<NSString *> *v;
    static dispatch_once_t t;
    dispatch_once(&t, ^{ v = @[
        @"horizontal_shelf.eml",
        // Top news rows, with clips that play in the feed.
        @"news_shelf_inline_playback",
    ]; });
    return v;
}

static const void *YTKACEFeedKindKey = &YTKACEFeedKindKey;
static const void *YTKACEFeedSearchedKey = &YTKACEFeedSearchedKey;


static YTKACEFeedKind YTKACEFeedKindForSection(id section,
                                              YTKACEFeedKind wanted) {
    if (section == nil || wanted == 0) return 0;
    if ([NSStringFromClass([section class])
            isEqualToString:@"YTIFeedFilterChipBarRenderer"]) {
        return 0;
    }
    NSNumber *memo = objc_getAssociatedObject(section, YTKACEFeedKindKey);
    YTKACEFeedKind cached = memo.unsignedIntegerValue;
    YTKACEFeedKind searched = [objc_getAssociatedObject(
        section, YTKACEFeedSearchedKey) unsignedIntegerValue];
    if (memo != nil && ((searched & wanted) == wanted)) {
        return cached & wanted;
    }
    BOOL truncated = NO;
    YTKACEFeedKind structural = YTKACEFeedKindStructural(
        section, wanted & ~(YTKACEFeedKindHorizontalShelves | YTKACEFeedKindLive | YTKACEFeedKindUpcoming), &truncated);
    if ((wanted & YTKACEFeedKindShorts) &&
        !(structural & YTKACEFeedKindShorts)) {
        if (YTKACEFastAllChildrenReel(section)) {
            structural |= YTKACEFeedKindShorts;
        }
    }
    YTKACEFeedKind missing = wanted & ~structural;
    if (missing != 0) {
        NSData *bytes = YTKACESectionBytes(section);
        if (bytes.length == 0) bytes = YTKACEDescendantBytes(section);
        if (bytes.length != 0) {
            if ((missing & YTKACEFeedKindShorts) &&
                YTKACEBytesContain(bytes, YTKACEShortsBytesMarkers())) {
                structural |= YTKACEFeedKindShorts;
            }
            if ((missing & YTKACEFeedKindProducts) &&
                YTKACEBytesContain(bytes, YTKACEProductsMarkers())) {
                structural |= YTKACEFeedKindProducts;
            }
            if ((missing & YTKACEFeedKindCommunity) &&
                YTKACEBytesContain(bytes, YTKACECommunityBytesMarkers())) {
                structural |= YTKACEFeedKindCommunity;
            }
            if ((missing & YTKACEFeedKindPlayable) &&
                YTKACEBytesContain(bytes, YTKACEPlayableBytesMarkers())) {
                structural |= YTKACEFeedKindPlayable;
            }
            if ((missing & YTKACEFeedKindLive) &&
                YTKACEBytesContain(bytes, YTKACELiveBytesMarkers())) {
                structural |= YTKACEFeedKindLive;
            }
            if ((missing & YTKACEFeedKindUpcoming) && YTKACEBytesHaveReminder(bytes)) {
                structural |= YTKACEFeedKindUpcoming;
            }

            if ((missing & YTKACEFeedKindHorizontalShelves) &&
                YTKACEBytesContain(bytes,
                                   YTKACEHorizontalShelfBytesMarkers())) {
                structural |= YTKACEFeedKindHorizontalShelves;
            }
        }
    }
    // Calls asking for just Shorts or Live must not erase previously matched kinds.
    structural |= (cached & ~wanted);
    objc_setAssociatedObject(section, YTKACEFeedKindKey, @(structural),
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    const YTKACEFeedKind settled =
        truncated ? (searched | (wanted & structural)) : (searched | wanted);
    objc_setAssociatedObject(section, YTKACEFeedSearchedKey, @(settled),
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return structural & wanted;
}

static BOOL YTKACEIsGuidelinesSection(id section);
static BOOL YTKACEIsPremiumFeaturedSection(id section);

typedef NS_ENUM(NSUInteger, YTKACEFeedSurface) {
    YTKACEFeedSurfaceUnknown = 0,
    YTKACEFeedSurfaceHome,
    YTKACEFeedSurfaceSubscriptions,
    YTKACEFeedSurfaceSearch,
    YTKACEFeedSurfaceChannel,
};

static NSString *YTKACEBrowseID(id object) {
    if (object == nil) return nil;
    static SEL browseSel;
    if (browseSel == NULL) browseSel = NSSelectorFromString(@"browseID");
    static SEL identifierSel;
    if (identifierSel == NULL) {
        identifierSel = NSSelectorFromString(@"browseIdentifier");
    }
    for (NSUInteger index = 0; index < 2; index++) {
        SEL selector = index == 0 ? browseSel : identifierSel;
        if (selector == NULL || ![object respondsToSelector:selector]) continue;
        id value = ((id (*)(id, SEL))objc_msgSend)(object, selector);
        if ([value isKindOfClass:NSString.class] && ((NSString *)value).length != 0) {
            return (NSString *)value;
        }
    }
    return nil;
}

static BOOL YTKACEIsChannelBrowseID(NSString *browseID) {
    if ([browseID hasPrefix:@"UC"] || [browseID hasPrefix:@"@"]) return YES;
    // channels opened from a Short report this instead of the channel ID
    if ([browseID isEqualToString:@"CHANNELS"]) return YES;
    NSRange slash = [browseID rangeOfString:@"/" options:NSBackwardsSearch];
    if (slash.location == NSNotFound) return NO;
    static NSSet<NSString *> *tabs;
    if (tabs == nil) {
        tabs = [NSSet setWithArray:@[@"videos", @"shorts", @"streams", @"live",
            @"community", @"playlists", @"featured", @"home"]];
    }
    NSString *tab = [[browseID substringFromIndex:slash.location + 1]
        lowercaseString];
    return [tabs containsObject:tab];
}

static YTKACEFeedSurface YTKACESurfaceForBrowseID(NSString *browseID) {
    if (browseID.length == 0) return YTKACEFeedSurfaceUnknown;
    if ([browseID isEqualToString:@"FEwhat_to_watch"]) {
        return YTKACEFeedSurfaceHome;
    }
    if ([browseID isEqualToString:@"FEsubscriptions"]) {
        return YTKACEFeedSurfaceSubscriptions;
    }
    if (YTKACEIsChannelBrowseID(browseID)) {
        return YTKACEFeedSurfaceChannel;
    }
    return YTKACEFeedSurfaceUnknown;
}

static id YTKACESurfaceAncestor(id receiver, NSString *className) {
    if (receiver == nil || className.length == 0) return nil;
    Class cls = NSClassFromString(className);
    if (cls == Nil) return nil;
    SEL parentSel = NSSelectorFromString(@"parentViewController");
    id walk = receiver;
    for (NSUInteger depth = 0; walk != nil && depth < 12; depth++) {
        if ([walk isKindOfClass:cls]) return walk;
        id parent = [walk respondsToSelector:parentSel]
            ? ((id (*)(id, SEL))objc_msgSend)(walk, parentSel) : nil;
        if (parent == nil && [walk isKindOfClass:UIResponder.class]) {
            parent = ((UIResponder *)walk).nextResponder;
        }
        if (parent == walk) break;
        walk = parent;
    }
    return nil;
}

static const void *YTKACEFeedSurfaceAssociation = &YTKACEFeedSurfaceAssociation;

static YTKACEFeedSurface YTKACEShortsSurface(id receiver) {
    if (receiver == nil) return YTKACEFeedSurfaceUnknown;
    NSNumber *memo = objc_getAssociatedObject(receiver, YTKACEFeedSurfaceAssociation);
    if (memo != nil) return (YTKACEFeedSurface)memo.unsignedIntegerValue;

    YTKACEFeedSurface surface = YTKACESurfaceForBrowseID(YTKACEBrowseID(receiver));
    if (surface == YTKACEFeedSurfaceUnknown) {
        if (YTKACESurfaceAncestor(receiver, @"YTSearchResultsViewController") != nil) {
            surface = YTKACEFeedSurfaceSearch;
        }
    }
    if (surface == YTKACEFeedSurfaceUnknown) {
        surface = YTKACESurfaceForBrowseID(
            YTKACEBrowseID(YTKACESurfaceAncestor(receiver, @"YTBrowseViewController")));
    }
    if (surface != YTKACEFeedSurfaceUnknown) {
        objc_setAssociatedObject(receiver, YTKACEFeedSurfaceAssociation,
                                 @(surface), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    return surface;
}

static BOOL YTKACEKeepsShortsForBrowseID(NSString *browseID) {
    // Opened playlists use a VL browse ID, including Saved Shorts. Their
    // contents may be delivered by a child collection or a continuation.
    return [browseID hasPrefix:@"VL"] || [browseID isEqualToString:@"FEhistory"] ||
        [browseID isEqualToString:@"FElibrary"] || [browseID isEqualToString:@"FEplaylist_aggregation"];
}

static BOOL YTKACEKeepsShortsInFeed(id receiver, YTKACEFeedSurface surface) {
    NSString *browseID = YTKACEBrowseID(receiver);
    if (YTKACEKeepsShortsForBrowseID(browseID)) return YES;
    id browse = YTKACESurfaceAncestor(receiver, @"YTBrowseViewController");
    if (browse != receiver && YTKACEKeepsShortsForBrowseID(YTKACEBrowseID(browse))) return YES;
    BOOL keep = NO;
    switch (surface) {
        case YTKACEFeedSurfaceHome:
            keep = atomic_load(&YTKACEFeedKeepHomeShorts);
            break;
        case YTKACEFeedSurfaceSubscriptions:
            keep = atomic_load(&YTKACEFeedKeepSubsShorts);
            break;
        case YTKACEFeedSurfaceSearch:
            keep = atomic_load(&YTKACEFeedKeepSearchShorts);
            break;
        case YTKACEFeedSurfaceChannel:
            keep = atomic_load(&YTKACEFeedKeepChannelShorts);
            break;
        case YTKACEFeedSurfaceUnknown:
            // Initial playlist batches can precede both the browse ID and the
            // parent controller. Don't destructively filter an unidentified page.
            keep = YES;
            break;
    }
    static NSString *const names[] = { @"unknown", @"home", @"subscriptions",
        @"search", @"channel" };
    YTKACEDebugLog(@"shorts", @"surface=%@ browse=%@ keep=%@ class=%@",
        names[surface], browseID.length == 0 ? @"-" : browseID,
        keep ? @"yes" : @"no", NSStringFromClass([receiver class]));
    return keep;
}

static BOOL YTKACEKeepsShelvesInFeed(id receiver) {
    return YTKACEKeepsShortsForBrowseID(YTKACEBrowseID(receiver)) ||
        YTKACEKeepsShortsForBrowseID(YTKACEBrowseID(YTKACESurfaceAncestor(receiver, @"YTBrowseViewController")));
}

static const void *YTKACEAIChannelKey = &YTKACEAIChannelKey;

static BOOL YTKACESectionIsAIChannel(id receiver, id section, BOOL blocklist, BOOL warnlist) {
    NSString *mode = blocklist && warnlist ? @"both" : blocklist ? @"block" : @"warn";
    NSString *memo = objc_getAssociatedObject(section, YTKACEAIChannelKey);
    if ([memo hasPrefix:mode]) return memo.length > mode.length;
    if (!YTKACEAiSListReady()) return NO;
    NSData *bytes = YTKACESectionBytes(section);
    if (bytes.length == 0) bytes = YTKACEDescendantBytes(section);
    NSString *matched = nil;
    BOOL hit = YTKACEAiSListMatches(bytes, blocklist, warnlist, &matched);
    objc_setAssociatedObject(section, YTKACEAIChannelKey, hit ? [mode stringByAppendingString:matched] : mode,
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (!hit) {
        YTKACEFeedInitSels();
        id contents = YTKACEFastChildSel(section, YTKACESelContentsArray);
        if ([contents isKindOfClass:NSMutableArray.class] && [contents count] > 1) {
            NSMutableIndexSet *drop = [NSMutableIndexSet indexSet];
            NSMutableArray<NSString *> *names = [NSMutableArray array];
            [(NSArray *)contents enumerateObjectsUsingBlock:^(id entry, NSUInteger index, __unused BOOL *stop) {
                NSString *entryMatch = nil;
                if (YTKACEAiSListMatches(YTKACESectionBytes(entry), blocklist, warnlist, &entryMatch)) {
                    [drop addIndex:index];
                    [names addObject:entryMatch];
                }
            }];
            if (drop.count != 0 && drop.count < [contents count]) {
                [(NSMutableArray *)contents removeObjectsAtIndexes:drop];
                YTKACEDebugLog(@"aislist", @"hid %lu of %lu items [%@] class=%@", (unsigned long)drop.count,
                                  (unsigned long)([contents count] + drop.count), [names componentsJoinedByString:@","],
                                  NSStringFromClass([section class]));
            } else if (drop.count != 0) {
                hit = YES;
                matched = names.firstObject;
                objc_setAssociatedObject(section, YTKACEAIChannelKey, [mode stringByAppendingString:matched],
                                         OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
        }
    }
    if (hit) {
        YTKACEDebugLog(@"aislist", @"hid %@ in %@ (%@) class=%@", matched,
                          YTKACEBrowseID(receiver) ?: @"-",
                          NSStringFromClass([receiver class]), NSStringFromClass([section class]));
    }
    return hit;
}

// A Mix entry: a Mix playlist link (IDs start with RD), or the Mix lockup's
// own id with a playlist link in it.
static BOOL YTKACEBytesAreMix(NSData *bytes) {
    static NSArray<NSString *> *mixWatch, *list;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        mixWatch = @[@"mix-watch"];
        list = @[@"&list="];
    });
    return YTKACEBytesContain(bytes, YTKACEMixBytesMarkers()) ||
        (YTKACEBytesContain(bytes, mixWatch) && YTKACEBytesContain(bytes, list));
}

static BOOL YTKACEEntryIsMix(id entry) {
    NSData *bytes = YTKACESectionBytes(entry);
    if (bytes.length == 0) return NO;
    return YTKACEBytesAreMix(bytes);
}

static BOOL YTKACEMixFilteredEntries(id section) {
    YTKACEFeedInitSels();
    NSData *bytes = YTKACESectionBytes(section);
    if (bytes.length != 0 && !YTKACEBytesAreMix(bytes)) {
        return NO;
    }
    id contents = YTKACEFastChildSel(section, YTKACESelContentsArray);
    if (![contents isKindOfClass:NSMutableArray.class]) return NO;
    NSMutableIndexSet *drop = [NSMutableIndexSet indexSet];
    [(NSArray *)contents enumerateObjectsUsingBlock:^(id entry, NSUInteger index,
                                                      __unused BOOL *stop) {
        if (YTKACEEntryIsMix(entry)) [drop addIndex:index];
    }];
    if (drop.count == 0) return NO;
    YTKACEDebugLog(@"feed", @"removed %lu of %lu mixes", (unsigned long)drop.count, (unsigned long)[(NSArray *)contents count]);
    [(NSMutableArray *)contents removeObjectsAtIndexes:drop];
    return [(NSArray *)contents count] == 0;
}

// Members-only videos carry the members badge icon. Only video entries count
// (a watch link), so a channel's Join button or a members shelf header doesn't.
static BOOL YTKACEBytesAreMembersOnly(NSData *bytes) {
    static NSArray<NSString *> *badge, *video;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        badge = @[@"star_circle_36pt", @"yt_fill_memberships_36pt"];
        video = @[@"watch?v="];
    });
    return bytes.length != 0 && YTKACEBytesContain(bytes, badge) && YTKACEBytesContain(bytes, video);
}

static BOOL YTKACEMembersFilteredEntries(id section) {
    YTKACEFeedInitSels();
    NSData *bytes = YTKACESectionBytes(section);
    if (bytes.length != 0 && !YTKACEBytesAreMembersOnly(bytes)) return NO;
    id contents = YTKACEFastChildSel(section, YTKACESelContentsArray);
    if (![contents isKindOfClass:NSMutableArray.class]) return NO;
    NSMutableIndexSet *drop = [NSMutableIndexSet indexSet];
    [(NSArray *)contents enumerateObjectsUsingBlock:^(id entry, NSUInteger index, __unused BOOL *stop) {
        if (YTKACEBytesAreMembersOnly(YTKACESectionBytes(entry))) [drop addIndex:index];
    }];
    if (drop.count == 0) return NO;
    YTKACEDebugLog(@"feed", @"removed %lu of %lu members-only videos", (unsigned long)drop.count,
                   (unsigned long)[(NSArray *)contents count]);
    [(NSMutableArray *)contents removeObjectsAtIndexes:drop];
    return [(NSArray *)contents count] == 0;
}

// Home, Subscriptions and Search only: Library and channel pages keep them.
static NSArray *YTKACEMembersFilteredFeedSections(id receiver, NSArray *sections) {
    if (![sections isKindOfClass:NSArray.class] || sections.count == 0 ||
        !YTKACEFeatureEnabled(@"YTKACE.Preference.Feed.MembersOnlyHidden")) {
        return sections;
    }
    const YTKACEFeedSurface surface = YTKACEShortsSurface(receiver);
    if (surface != YTKACEFeedSurfaceHome && surface != YTKACEFeedSurfaceSubscriptions &&
        surface != YTKACEFeedSurfaceSearch) {
        return sections;
    }
    NSMutableIndexSet *empty = [NSMutableIndexSet indexSet];
    for (NSUInteger index = 0; index < sections.count; index++) {
        if (YTKACEMembersFilteredEntries(sections[index])) [empty addIndex:index];
    }
    if (empty.count == 0) return sections;
    NSMutableArray *kept = [sections mutableCopy];
    [kept removeObjectsAtIndexes:empty];
    return kept;
}

static NSArray *YTKACEMixFilteredFeedSections(NSArray *sections) {
    if (!atomic_load(&YTKACEFeedHideMixes)) return sections;
    if (![sections isKindOfClass:NSArray.class]) return sections;
    NSMutableIndexSet *empty = [NSMutableIndexSet indexSet];
    for (NSUInteger index = 0; index < sections.count; index++) {
        if (YTKACEMixFilteredEntries(sections[index])) {
            [empty addIndex:index];
        }
    }
    if (empty.count == 0) return sections;
    NSMutableArray *kept = [sections mutableCopy];
    [kept removeObjectsAtIndexes:empty];
    return kept;
}

BOOL YTKACEHomeLiveFilterActive(void);
BOOL YTKACEHomeTabsLayoutActive(void);

// Home tabs: each tab is a YTTabViewController whose tab renderer names its
// filter. Without tabs, the Live chip's request says it's the Live filter.
static BOOL YTKACEOnHomeLivePage(id receiver) {
    // Without Home tabs, the Live chip reloads the same list, so go by the
    // last Home request.
    if (!YTKACEHomeTabsLayoutActive()) return YTKACEHomeLiveFilterActive();
    id controller = receiver;
    for (NSInteger i = 0; i < 8 && controller != nil; i++) {
        if ([NSStringFromClass([controller class]) isEqualToString:@"YTTabViewController"]) {
            Ivar ivar = class_getInstanceVariable([controller class], "_model");
            id model = ivar != NULL ? object_getIvar(controller, ivar) : nil;
            NSString *identifier = [model respondsToSelector:@selector(tabIdentifier)]
                ? ((id (*)(id, SEL))objc_msgSend)(model, @selector(tabIdentifier)) : nil;
            return [identifier isKindOfClass:NSString.class] &&
                [identifier isEqualToString:@"ATTRIBUTE_FILTER_TYPE_LIVE"];
        }
        controller = [controller respondsToSelector:@selector(parentViewController)]
            ? [controller parentViewController] : nil;
    }
    return NO;
}

BOOL YTKACEIsHomeThumbnailFeed(UICollectionView *feed) {
    if (YTKACEHomeLiveFilterActive()) return NO;
    // The collection's controller and the enclosing browse controller can
    // be different. Reject carousels and search before falling back to Home.
    for (UIResponder *r = feed.nextResponder; r; r = r.nextResponder) {
        if ([r isKindOfClass:UICollectionViewCell.class] ||
            [r isKindOfClass:NSClassFromString(@"YTWatchNextResultsViewController")] ||
            [r isKindOfClass:NSClassFromString(@"YTWatchViewController")] ||
            [r isKindOfClass:NSClassFromString(@"YTSearchResultsViewController")]) return NO;
        if ([r isKindOfClass:NSClassFromString(@"YTHeaderContentComboView")]) {
            id owner = YTKACEFastChildSel(r, NSSelectorFromString(@"parentResponder"));
            if (!YTKACEBrowseID(owner).length) {
                id delegate = YTKACEFastChildSel(r, NSSelectorFromString(@"headerContentComboViewDelegate"));
                owner = YTKACEFastChildSel(delegate, NSSelectorFromString(@"viewController"));
            }
            NSString *key = YTKACEBrowseID(owner);
            if (key.length) return [key isEqualToString:@"FEwhat_to_watch"] || [key isEqualToString:@"FEmini_feed_what_to_watch"];
        }
        if (![r isKindOfClass:UIViewController.class]) continue;
        NSString *key = YTKACEBrowseID(r);
        if ([key hasPrefix:@"FE"] || YTKACEIsChannelBrowseID(key))
            return [key isEqualToString:@"FEwhat_to_watch"] || [key isEqualToString:@"FEmini_feed_what_to_watch"];
        if (YTKACEShortsSurface(r) == YTKACEFeedSurfaceHome) return YES;
    }
    return NO;
}

static BOOL YTKACEIsWebSearchCard(id entry) {
    NSData *bytes = YTKACESectionBytes(entry);
    if (!YTKACEBytesContain(bytes, @[@"ウェブの検索結果", @"Web results", @"Web search results"])) {
        return NO;
    }
    // Require the Google search action as well as the heading on the card.
    return YTKACEBytesContain(bytes, @[@"google.com/search", @"google.co.jp/search",
                                      @"Google で", @"Search on Google", @"Search Google for"]) &&
        !YTKACEBytesContain(bytes, @[@"compact_video.eml", @"video_lockup.eml"]);
}

// A short protobuf string is prefixed with its byte length. Match the entire
// badge string so words in a longer video title or description do not qualify.
static BOOL YTKACEHasFromYouTubeBadge(NSData *bytes) {
    static NSArray<NSData *> *markers;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSMutableArray<NSData *> *values = [NSMutableArray array];
        for (NSString *label in @[@"YouTube より", @"YouTubeより", @"From YouTube", @"FROM YOUTUBE",
                                  @"YouTube より"]) {
            NSData *value = [label dataUsingEncoding:NSUTF8StringEncoding];
            uint8_t size = (uint8_t)value.length;
            NSMutableData *marker = [NSMutableData dataWithBytes:&size length:1];
            [marker appendData:value];
            [values addObject:marker];
        }
        markers = [values copy];
    });
    for (NSData *marker in markers) {
        if (bytes.length >= marker.length &&
            [bytes rangeOfData:marker options:0 range:NSMakeRange(0, bytes.length)].location
                != NSNotFound) return YES;
    }
    return NO;
}

static BOOL YTKACEIsFromYouTubePromo(id entry) {
    return YTKACEHasFromYouTubeBadge(YTKACESectionBytes(entry)) ||
        YTKACEHasFromYouTubeBadge(YTKACEDescendantBytes(entry));
}

static BOOL YTKACEIsHomeJoinPromo(id entry) {
    if (YTKACEFastHasSel(entry, @selector(hasYpcPromotionRenderer)) ||
        YTKACEFastHasSel(entry, @selector(hasSponsorshipsOfferListRenderer)) ||
        YTKACEFastHasSel(entry, @selector(hasMembershipOfferRenderer))) return YES;

    NSData *bytes = YTKACESectionBytes(entry) ?: YTKACEDescendantBytes(entry);
    BOOL premium = YTKACEBytesContain(bytes, @[@"YouTube Premium に登録",
        @"YouTube Premiumに登録", @"Join YouTube Premium", @"Get YouTube Premium"]);
    BOOL membership = YTKACEBytesContain(bytes, @[@"メンバーになる",
        @"Join this channel", @"Become a member"]) &&
        YTKACEBytesContain(bytes, @[@"メンバーシップ", @"チャンネルのメンバー",
                                   @"channel membership", @"members-only perks"]);
    BOOL family = YTKACEBytesContain(bytes, @[@"Premium を家族", @"Premiumを家族",
        @"Premium with your family", @"Premium with the family"]) &&
        YTKACEBytesContain(bytes, @[@"ファミリー プランを購入", @"ファミリープランを購入",
            @"Get a family plan", @"Buy a family plan"]);
    return premium || membership || family;
}

static BOOL YTKACEIsHomePromotion(id entry) {
    return YTKACEIsFromYouTubePromo(entry) || YTKACEIsHomeJoinPromo(entry);
}

static BOOL YTKACESectionHasContinuation(id section) {
    return YTKACEFastHasSel(section, @selector(hasContinuationEndpoint)) ||
        [YTKACEFastChildSel(section, @selector(continuationsArray)) count] != 0;
}

static NSArray *YTKACEFilterFeedCards(NSArray *sections, BOOL (*isCard)(id), NSUInteger *removed = NULL) {
    YTKACEFeedInitSels();
    NSMutableIndexSet *emptySections = [NSMutableIndexSet indexSet];
    for (NSUInteger index = 0; index < sections.count; index++) {
        id section = sections[index];
        id itemSection = YTKACEFastHasSel(section, @selector(hasItemSectionRenderer))
            ? YTKACEFastChildSel(section, YTKACESelItemSectionRenderer) : section;
        NSArray *contents = YTKACEFastContents(itemSection);
        if (contents == nil && itemSection == section && isCard(section) &&
            !YTKACESectionHasContinuation(section)) {
            [emptySections addIndex:index];
            if (removed != NULL) (*removed)++;
            continue;
        }
        if (![contents isKindOfClass:NSMutableArray.class] || contents.count == 0) continue;

        NSIndexSet *cards = [contents indexesOfObjectsPassingTest:
            ^BOOL(id entry, __unused NSUInteger itemIndex, __unused BOOL *stop) {
                return !YTKACESectionHasContinuation(entry) && isCard(entry);
            }];
        if (cards.count == 0) continue;

        [(NSMutableArray *)contents removeObjectsAtIndexes:cards];
        if (removed != NULL) *removed += cards.count;
        if (contents.count == 0 && !YTKACESectionHasContinuation(itemSection) &&
            !YTKACESectionHasContinuation(section)) [emptySections addIndex:index];
    }
    if (emptySections.count == 0) return sections;
    NSMutableArray *kept = [sections mutableCopy];
    [kept removeObjectsAtIndexes:emptySections];
    return kept;
}

static BOOL YTKACEPlaylistRows(id section) {
    YTKACEFeedInitSels();
    id item = YTKACEFastHasSel(section, @selector(hasItemSectionRenderer))
        ? YTKACEFastChildSel(section, YTKACESelItemSectionRenderer) : section;
    if (YTKACEFastHasSel(section, @selector(hasPlaylistVideoListRenderer)) ||
        YTKACEFastHasSel(item, @selector(hasPlaylistVideoListRenderer)) ||
        [NSStringFromClass([item class]) containsString:@"PlaylistVideoList"]) return YES;
    id first = YTKACEFastContents(item).firstObject;
    return YTKACEFastHasSel(first, @selector(hasPlaylistVideoListRenderer)) ||
           YTKACEFastHasSel(first, @selector(hasPlaylistVideoRenderer));
}

static NSArray *YTKACEFilteredFeedSectionsImpl(id receiver, NSArray *sections) {
    if (![sections isKindOfClass:NSArray.class]) return sections;
    YTKACEFeedSurface surface = YTKACEShortsSurface(receiver);
    YTKACEFeedEnsureFlagObserver();
    // Both the initial list and subsequent pages can contain a web card.
    if (surface == YTKACEFeedSurfaceSearch &&
        YTKACEFeatureEnabled(@"YTKACE.Preference.Feed.WebSearchResultsHidden")) {
        sections = YTKACEFilterFeedCards(sections, YTKACEIsWebSearchCard);
    }
    if (surface == YTKACEFeedSurfaceHome &&
        YTKACEFeatureEnabled(@"YTKACE.Preference.Feed.HomeJoinPromosHidden")) {
        NSUInteger removed = 0;
        sections = YTKACEFilterFeedCards(sections, YTKACEIsHomePromotion, &removed);
        YTKACEDebugLog(@"home-promos", @"home=1 enabled=1 removed=%lu", (unsigned long)removed);
    }
    NSArray *adFiltered = YTKACEMembersFilteredFeedSections(receiver, YTKACEMixFilteredFeedSections(
        YTKACEFilterAdSections(sections)));
    if ([adFiltered isKindOfClass:NSArray.class] && adFiltered.count != 0 &&
        YTKACEFeatureEnabled(@"YTKACE.Preference.Overlay.CommentGuidelinesHidden")) {
        NSIndexSet *guidelines = [adFiltered indexesOfObjectsPassingTest:
            ^BOOL(id section, __unused NSUInteger index, __unused BOOL *stop) {
            return YTKACEIsGuidelinesSection(section);
        }];
        if (guidelines.count != 0) {
            NSMutableArray *kept = [adFiltered mutableCopy];
            [kept removeObjectsAtIndexes:guidelines];
            adFiltered = kept;
        }
    }
    if ([adFiltered isKindOfClass:NSArray.class] && adFiltered.count != 0 &&
        YTKACEFeatureEnabled(@"YTKACE.Preference.Ads.PremiumPromosHidden")) {
        NSIndexSet *premium = [adFiltered indexesOfObjectsPassingTest:
            ^BOOL(id section, __unused NSUInteger index, __unused BOOL *stop) {
            return YTKACEIsPremiumFeaturedSection(section);
        }];
        if (premium.count != 0) {
            NSMutableArray *kept = [adFiltered mutableCopy];
            [kept removeObjectsAtIndexes:premium];
            adFiltered = kept;
            YTKACEDebugLog(@"promo", @"removed Premium featured shelf from feed");
        }
    }
    BOOL searchToggle = surface == YTKACEFeedSurfaceSearch &&
        YTKACEFeatureEnabled(@"YTKACE.Preference.Shorts.SearchButton");
    if ((!searchToggle && !atomic_load(&YTKACEFeedHideAny)) ||
        ![adFiltered isKindOfClass:NSArray.class]) {
        return adFiltered;
    }
    BOOL hideShorts = (searchToggle || atomic_load(&YTKACEFeedHideShorts)) && !YTKACEKeepsShortsInFeed(receiver, surface);
    BOOL hideProducts = atomic_load(&YTKACEFeedHideProducts);
    BOOL hideCommunity = atomic_load(&YTKACEFeedHideCommunity) &&
        !(surface == YTKACEFeedSurfaceChannel &&
          YTKACEFeatureEnabled(@"YTKACE.Preference.Feed.ChannelPostsKept"));
    BOOL hideHorizontalShelves = atomic_load(&YTKACEFeedHideHorizontalShelves) &&
        !YTKACEKeepsShelvesInFeed(receiver);
    BOOL hidePlayables = atomic_load(&YTKACEFeedHidePlayables);
    BOOL hideLive = atomic_load(&YTKACEFeedHideHomeLive) &&
        surface == YTKACEFeedSurfaceHome;
    // The Live tab or chip on Home is a page of live streams the user opened.
    if (hideLive && YTKACEOnHomeLivePage(receiver)) hideLive = NO;
    BOOL hideUpcoming = atomic_load(&YTKACEFeedHideUpcoming) &&
        (surface == YTKACEFeedSurfaceHome || surface == YTKACEFeedSurfaceSubscriptions);
    YTKACEFeedKind wanted = 0;
    if (hideUpcoming) wanted |= YTKACEFeedKindUpcoming;
    if (hideShorts) wanted |= YTKACEFeedKindShorts;
    if (hideProducts) wanted |= YTKACEFeedKindProducts;
    if (hideCommunity) wanted |= YTKACEFeedKindCommunity;
    if (hidePlayables) wanted |= YTKACEFeedKindPlayable;
    if (hideLive) wanted |= YTKACEFeedKindLive;
    if (hideHorizontalShelves) wanted |= YTKACEFeedKindHorizontalShelves;
    BOOL hideAIBlock = atomic_load(&YTKACEFeedHideAIBlock);
    BOOL hideAIWarn = atomic_load(&YTKACEFeedHideAIWarn);
    if (wanted == 0 && !hideAIBlock && !hideAIWarn) return adFiltered;
    // Most pagination batches are unchanged. Keep their native array without
    // building a replacement and comparing every object again.
    NSMutableIndexSet *removed = nil;
    NSUInteger index = 0;
    for (id section in adFiltered) {
        NSUInteger current = index++;
        // The playlist's actual list can arrive before the controller has
        // its browse ID. Treat it like the rest of an opened playlist.
        YTKACEFeedKind sectionWanted = wanted;
        if ((hideShorts || hideHorizontalShelves) &&
            (surface == YTKACEFeedSurfaceUnknown || surface == YTKACEFeedSurfaceChannel) &&
            (YTKACEPlaylistRows(section) ||
             (surface == YTKACEFeedSurfaceUnknown && YTKACEFastAllChildrenReel(section)))) {
            sectionWanted &= ~(YTKACEFeedKindShorts | YTKACEFeedKindHorizontalShelves);
        }
        YTKACEFeedKind kind = sectionWanted != 0 ? YTKACEFeedKindForSection(section, sectionWanted) : 0;
        NSString *cut = nil;
        if ((hideAIBlock || hideAIWarn) && YTKACESectionIsAIChannel(receiver, section, hideAIBlock, hideAIWarn)) {
            if (!removed) removed = [NSMutableIndexSet indexSet];
            [removed addIndex:current];
            continue;
        }
        if (kind != 0) {
            // Search may package several results together. Preserve the container
            // and clear its cached classification when only some rows change.
            NSArray *contents = YTKACEFastContents(section);
            if (contents.count > 1) {
                if (![contents isKindOfClass:NSMutableArray.class]) continue;
                NSMutableIndexSet *drop = [NSMutableIndexSet indexSet];
                for (NSUInteger i = 0; i < contents.count; i++) {
                    if (YTKACEFeedKindForSection(contents[i], sectionWanted) & sectionWanted) [drop addIndex:i];
                }
                if (!drop.count) continue;
                if (drop.count < contents.count) {
                    [(NSMutableArray *)contents removeObjectsAtIndexes:drop];
                    objc_setAssociatedObject(section, YTKACESectionBytesAssociation, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                    objc_setAssociatedObject(section, YTKACEFeedKindKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                    objc_setAssociatedObject(section, YTKACEFeedSearchedKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                    continue;
                }
            }
        }
        if (hideShorts && (kind & YTKACEFeedKindShorts)) cut = @"shorts";
        else if (hideProducts && (kind & YTKACEFeedKindProducts)) cut = @"products";
        else if (hideCommunity && (kind & YTKACEFeedKindCommunity)) cut = @"community";
        else if (hidePlayables && (kind & YTKACEFeedKindPlayable)) cut = @"playables";
        else if (hideLive && (kind & YTKACEFeedKindLive)) cut = @"live";
        else if (hideUpcoming && (kind & YTKACEFeedKindUpcoming)) cut = @"upcoming";
        else if (hideHorizontalShelves &&
            (kind & YTKACEFeedKindHorizontalShelves)) cut = @"shelves";
        if (cut != nil) {
            YTKACEDebugLog(@"feed", @"removed %@ from %@", cut, YTKACEBrowseID(receiver) ?: @"-");
            if (!removed) removed = [NSMutableIndexSet indexSet];
            [removed addIndex:current];
        }
    }
    if (!removed) return adFiltered;
    NSMutableArray *filtered = [adFiltered mutableCopy];
    [filtered removeObjectsAtIndexes:removed];
    return filtered;
}

// Only coalesce two matching structural dividers made adjacent by a
// removal. An unknown Elements card, a continuation or an existing pair
// is not evidence of a redundant row.
static id YTKACEHomeSingleEntry(id section) {
    if (YTKACESectionHasContinuation(section)) return nil;
    id group = YTKACEFastHasSel(section, @selector(hasItemSectionRenderer))
        ? YTKACEFastChildSel(section, YTKACESelItemSectionRenderer) : section;
    if (!group || YTKACESectionHasContinuation(group) ||
        YTKACEFastHasSel(group, @selector(hasHeader)) ||
        YTKACEFastHasSel(group, @selector(hasFooter))) return nil;
    NSArray *items = YTKACEFastContents(group);
    if (items && items.count != 1) return nil;
    id entry = items ? items.firstObject : group;
    if (YTKACESectionHasContinuation(entry) ||
        YTKACEFastHasSel(entry, @selector(hasNavigationEndpoint))) return nil;
    return entry;
}

static SEL YTKACEHomeDividerKind(id section) {
    id entry = YTKACEHomeSingleEntry(section);
    for (NSString *name in @[@"hasDividerRenderer", @"hasFeedDividerRenderer", @"hasSpacerRenderer"]) {
        SEL flag = NSSelectorFromString(name);
        if (YTKACEFastHasSel(entry, flag)) return flag;
    }
    return NULL;
}

static BOOL YTKACEHomeVideoEntry(id section) {
    id entry = YTKACEHomeSingleEntry(section);
    return YTKACEFastHasSel(entry, NSSelectorFromString(@"hasVideoRenderer")) ||
           YTKACEFastHasSel(entry, NSSelectorFromString(@"hasVideoWithContextRenderer"));
}

static void YTKACEMergeHomeDividers(NSArray *before, NSMutableArray *after) {
    if (after.count < 4 || after.count >= before.count ||
        !YTKACEFeatureEnabled(@"YTKACE.Preference.Feed.HomeCompactSeparators")) return;
    YTKACEFeedInitSels();
    NSMutableIndexSet *drop = [NSMutableIndexSet indexSet];
    NSUInteger j = 0, previous = 0;
    for (NSUInteger i = 0; i < before.count && j < after.count; ++i) {
        if (before[i] != after[j]) continue;
        if (j >= 2 && j+1 < after.count && i > previous+1) {
            SEL kind = YTKACEHomeDividerKind(after[j]);
            if (kind && kind == YTKACEHomeDividerKind(after[j-1]) &&
                YTKACEHomeVideoEntry(after[j-2]) && YTKACEHomeVideoEntry(after[j+1]))
                [drop addIndex:j];
        }
        previous = i;
        ++j;
    }
    if (j == after.count && drop.count) {
        [after removeObjectsAtIndexes:drop];
        YTKACEDebugLog(@"feed", @"home redundant dividers=%lu", (unsigned long)drop.count);
    }
}

static NSArray *YTKACEFilteredFeedSections(id receiver, NSArray *sections) {
    NSArray *filtered = YTKACEFilteredFeedSectionsImpl(receiver, sections);
    if (filtered == sections) return sections;
    if (![sections isKindOfClass:NSArray.class] || ![filtered isKindOfClass:NSArray.class]) return filtered;
    // Keep the original batch identity for an unchanged renderer sequence.
    if (filtered.count == sections.count) {
        for (NSUInteger i = 0; i < sections.count; ++i)
            if (sections[i] != filtered[i]) return filtered;
        return sections;
    }
    YTKACEFeedSurface surface = YTKACEShortsSurface(receiver);
    if (surface != YTKACEFeedSurfaceHome && surface != YTKACEFeedSurfaceSubscriptions) return filtered;
    YTKACEFeedInitSels();

    // Keep pagination alive on both feeds when a filtered page carries the next token.
    NSHashTable *kept = [NSHashTable hashTableWithOptions:NSPointerFunctionsObjectPointerPersonality];
    for (id section in filtered) [kept addObject:section];
    NSMutableArray *result = [NSMutableArray arrayWithCapacity:filtered.count];
    for (id section in sections) {
        id itemSection = YTKACEFastChildSel(section, YTKACESelItemSectionRenderer);
        if ([kept containsObject:section] || YTKACESectionHasContinuation(section) ||
            YTKACESectionHasContinuation(itemSection)) [result addObject:section];
    }
    if (surface == YTKACEFeedSurfaceHome) YTKACEMergeHomeDividers(sections, result);
    return result;
}



#include "SearchChipSpace.inc"
#include "SearchControls.inc"

static NSString *YTKACEFeedName(id owner) {
    if ([owner isKindOfClass:NSClassFromString(@"YTSearchResultsViewController")]) return @"search";
    NSString *key = YTKACEBrowseID(owner);
    if ([key isEqualToString:@"FEsubscriptions"]) return @"subs";
    if ([key isEqualToString:@"FElibrary"] || [key isEqualToString:@"FEyou"] ||
        [key isEqualToString:@"FEaccount"] || [key isEqualToString:@"FEhistory"]) return @"library";
    return nil;
}

#include "SubscriptionRecovery.inc"

static void YTKACEStyleAvatarRow(UICollectionView *row) {
    YTKACEStyleSubscriptionsHeader(row);
    UIView *parent = row.superview;
    for (int i = 0; parent && i < 3; ++i, parent = parent.superview) {
        if ([parent isKindOfClass:UIScrollView.class] || [parent isKindOfClass:UIWindow.class] ||
            parent.bounds.size.height > row.bounds.size.height + 6) break;
        if (parent.bounds.size.height < row.bounds.size.height - 6 ||
            parent.bounds.size.width < 180) continue;
        if (parent.subviews.count > 1) {
            YTKACEStyleSubscriptionsHeader(parent);
            break;
        }
    }
}

// Some builds mount the horizontal avatar collection beside the filter header.
static void YTKACECheckAvatarCollection(UICollectionView *row) {
    CGFloat h = row.bounds.size.height;
    if (h < 58 || h > 124 || row.bounds.size.width < row.window.bounds.size.width * .55 ||
        row.dragging || row.decelerating || !YTKACEMasterEnabled()) return;
    if (YTKACESurfaceAncestor(row, @"YTMySubsFilterHeaderView")) {
        YTKACEStyleAvatarRow(row);
        return;
    }
    if (row.contentSize.width <= row.bounds.size.width ||
        CGRectGetMinY([row convertRect:row.bounds toView:row.window]) > 185 ||
        ![YTKACEBrowseID(YTKACESurfaceAncestor(row, @"YTBrowseViewController")) isEqualToString:@"FEsubscriptions"]) return;
    NSUInteger avatars = 0;
    for (UICollectionViewCell *item in row.visibleCells) {
        if (item.bounds.size.width >= 44 && item.bounds.size.width <= 104 &&
            item.bounds.size.height >= 58 && ++avatars >= 3) {
            YTKACEStyleAvatarRow(row);
            break;
        }
    }
}

static NSString *YTKACEVisibleFeedName(UICollectionView *feed) {
    NSString *name = objc_getAssociatedObject(feed, &feedNameKey);
    if (name) return name;
    UIResponder *owner = feed.nextResponder;
    for (int i = 0; owner && i < 18; ++i, owner = owner.nextResponder) {
        if (![owner isKindOfClass:UIViewController.class]) continue;
        name = YTKACEFeedName(owner);
        if (name) {
            objc_setAssociatedObject(feed, &feedNameKey, name, OBJC_ASSOCIATION_COPY_NONATOMIC);
            break;
        }
    }
    return name;
}

// History can be a horizontal collection nested in the library feed.
// Only resolve the screen after finding a thumbnail-sized badge candidate.
BOOL YTKACEIsLibraryThumbnail(CALayer *layer) {
    for (int i = 0; layer && i < 32; ++i, layer = layer.superlayer) {
        id owner = layer.delegate;
        if (![owner isKindOfClass:UIView.class]) continue;
        UIResponder *responder = owner;
        for (int depth = 0; responder && depth < 48; ++depth, responder = responder.nextResponder) {
            if ([responder isKindOfClass:UICollectionView.class]) {
                NSString *name = objc_getAssociatedObject(responder, &feedNameKey);
                if (name) return [name isEqualToString:@"library"];
            } else if ([responder isKindOfClass:UIViewController.class]) {
                NSString *name = YTKACEFeedName(responder);
                if (name) return [name isEqualToString:@"library"];
                if ([YTKACEBrowseID(responder) isEqualToString:@"FEplaylist_aggregation"]) return YES;
            }
        }
        break;
    }
    return NO;
}

// Bounded sampling of rendered content. No images, titles or URLs are saved.
static int YTKACEFeedImages(CALayer *layer, int *budget, BOOL firstOnly = NO) {
    if (*budget <= 0 || layer.hidden || layer.opacity < 0.05f) return 0;
    --*budget;
    int count = layer.contents && CGRectGetWidth(layer.bounds) >= 72 && CGRectGetHeight(layer.bounds) >= 40 ? 1 : 0;
    for (CALayer *child in layer.sublayers) {
        if (*budget <= 0 || (firstOnly && count)) break;
        count += YTKACEFeedImages(child, budget, firstOnly);
    }
    return count;
}

// Texture can recycle every visible cell between two layout passes, even
// without a reloadData call. Preserve only the last committed viewport for
// that gap. Never retain cells, delay data-source callbacks or stop scrolling.
static char feedContinuityKey, feedLookupKey;
@interface YTKACEFeedContinuity : NSObject
@property(nonatomic, weak) UICollectionView *feed;
@property(nonatomic, weak) UIWindow *window;
@property(nonatomic, strong) UIView *previous;
@property(nonatomic, strong) CADisplayLink *link;
@property(nonatomic) CGRect lastBounds;
@property(nonatomic) CFTimeInterval captured, shown;
@property(nonatomic) BOOL populated, busy;
@property(nonatomic, weak) YTKACESearchControls *search;
@property(nonatomic, copy) NSString *lastQuery;
@property(nonatomic) BOOL results;
- (BOOL)sameSearch;
- (void)stage:(NSString *)reason;
- (void)check;
- (void)finish:(NSString *)reason;
@end

@implementation YTKACEFeedContinuity
- (void)finish:(NSString *)reason {
    if (self.shown) {
        YTKACEDebugLog(@"feed-gap", @"%@ id=%p end=%@ duration=%.1fms",
            objc_getAssociatedObject(self.feed, &feedNameKey), self.feed, reason,
            (CACurrentMediaTime() - self.shown) * 1000);
    }
    [self.link invalidate];
    self.link = nil;
    self.shown = 0;
    UIView *old = self.previous;
    self.previous = nil;
    [old removeFromSuperview];
}
- (void)tick:(CADisplayLink *)sender {
    if (sender == self.link) [self check];
}
- (BOOL)sameSearch {
    if (!self.results) return YES;
    NSString *query = self.search.query;
    if (self.search.visible && query.length && [query isEqualToString:self.lastQuery]) return YES;
    if (self.populated) YTKACEDebugLog(@"feed-search", @"reset id=%p hasQuery=%d", self.feed, query.length > 0);
    self.populated = NO;
    self.lastQuery = nil;
    if (self.previous) [self finish:@"query-change"];
    return NO;
}
- (void)stage:(NSString *)reason {
    if (![self sameSearch]) return;
    UICollectionView *feed = self.feed;
    if (self.previous || self.busy || !feed.window || !self.populated ||
        feed.hidden || feed.alpha < 0.05 || !YTKACEMasterEnabled() ||
        !CGSizeEqualToSize(self.lastBounds.size, feed.bounds.size)) return;
    self.busy = YES;
    UIView *view = [feed snapshotViewAfterScreenUpdates:NO];
    self.busy = NO;
    if (!view) return;
    view.userInteractionEnabled = NO;
    view.accessibilityElementsHidden = YES;
    view.frame = self.lastBounds;
    self.previous = view;
    self.captured = CACurrentMediaTime();
    self.link = [CADisplayLink displayLinkWithTarget:self selector:@selector(tick:)];
    [self.link addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
    YTKACEDebugLog(@"feed-gap", @"%@ id=%p staged=%@ y=%.0f",
        objc_getAssociatedObject(feed, &feedNameKey), feed, reason, self.lastBounds.origin.y);
}
- (void)check {
    if (self.busy) return;
    UICollectionView *feed = self.feed;
    CFTimeInterval now = CACurrentMediaTime();
    if (!feed.window || feed.window != self.window || feed.hidden || feed.alpha < 0.05 ||
        !CGSizeEqualToSize(self.lastBounds.size, feed.bounds.size) ||
        (self.previous && (!YTKACEMasterEnabled() ||
            fabs(feed.contentOffset.y - self.previous.frame.origin.y) > CGRectGetHeight(feed.bounds) * 0.35))) {
        self.populated = NO;
        [self finish:@"transition"];
        return;
    }
    if (self.previous && (self.shown ? now - self.shown > 0.15 : now - self.captured > 0.18))
        [self finish:@"timeout"];
    NSArray<UICollectionViewCell *> *cells = feed.visibleCells;
    BOOL populated = cells.count != 0;
    if (self.results) {
        if (![self sameSearch]) {
            if (!self.search.visible || !cells.count) return;
            self.lastQuery = self.search.query;
            if (!self.lastQuery.length) return;
        }
        // Search can leave just a loading cell (or hidden cells) on screen
        // when replacing the initial batch. Avoid scanning offscreen content.
        populated = NO;
        for (UICollectionViewCell *cell in cells) {
            if (!cell.hidden && cell.alpha > 0.05 && CGRectGetHeight(cell.bounds) > 60) {
                populated = YES;
                break;
            }
        }
    }
    if (populated) {
        self.populated = YES;
        self.lastBounds = feed.bounds;
        if (self.shown) {
            // A replacement cell may still be waiting for its first render.
            BOOL ready = NO;
            for (UICollectionViewCell *cell in cells) {
                int budget = 36;
                if (!cell.hidden && cell.alpha > 0.05 && YTKACEFeedImages(cell.layer, &budget, YES)) {
                    ready = YES;
                    break;
                }
            }
            if (ready || now - self.shown > 0.08) [self finish:ready ? @"ready" : @"rows"];
        }
        return;
    }
    if (!self.populated || self.shown) return;
    // On the library tab the first notification can be the empty layout
    // itself. NO reads the prior screen before this transaction commits.
    if (!self.previous && fabs(feed.contentOffset.y - self.lastBounds.origin.y) <= CGRectGetHeight(feed.bounds) * 0.35)
        [self stage:@"layout"];
    self.populated = NO;
    if (!self.previous) return;
    self.shown = now;
    // Content coordinates keep the old rows moving with the gesture.
    [UIView performWithoutAnimation:^{ [feed addSubview:self.previous]; }];
    YTKACEDebugLog(@"feed-gap", @"%@ id=%p begin y=%.0f age=%.1fms",
        objc_getAssociatedObject(feed, &feedNameKey), feed, feed.contentOffset.y,
        (now - self.captured) * 1000);
}
@end

static void YTKACEFeedDidLayout(UICollectionView *feed) {
    YTKACEFeedContinuity *state = objc_getAssociatedObject(feed, &feedContinuityKey);
    if (!state) {
        if (CGRectGetHeight(feed.bounds) < CGRectGetHeight(feed.window.bounds) * 0.45) return;
        // Avoid walking the responder chain on every scroll of unrelated tabs.
        if (!objc_getAssociatedObject(feed, &feedNameKey)) {
            NSNumber *retry = objc_getAssociatedObject(feed, &feedLookupKey);
            if (retry && CACurrentMediaTime() < retry.doubleValue) return;
            if (!YTKACEVisibleFeedName(feed)) {
                objc_setAssociatedObject(feed, &feedLookupKey, @(CACurrentMediaTime() + 0.5),
                                         OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                return;
            }
        }
        if (!YTKACEMasterEnabled()) return;
        // Exclude the horizontal rows embedded in the feed.
        for (UIView *v = feed.superview; v; v = v.superview)
            if ([v isKindOfClass:UICollectionViewCell.class]) return;
        state = [YTKACEFeedContinuity new];
        state.feed = feed;
        state.results = [objc_getAssociatedObject(feed, &feedNameKey) isEqualToString:@"search"];
        if (state.results) {
            UIViewController *controller = YTKACESurfaceAncestor(feed, @"YTSearchResultsViewController");
            if (!controller) return;
            state.search = YTKACESearchState(controller);
            state.search.feed = feed;
            YTKACEDebugLog(@"feed-search", @"attached id=%p hasQuery=%d", feed, state.search.query.length > 0);
        }
        objc_setAssociatedObject(feed, &feedContinuityKey, state, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (state.window != feed.window || !CGSizeEqualToSize(state.lastBounds.size, feed.bounds.size)) {
        [state finish:@"resize"];
        state.window = feed.window;
        state.populated = NO;
        state.lastBounds = feed.bounds;
        state.lastQuery = nil;
    }
    if (state.results) UpdateSearchChipSpace(feed);
    [state check];
}

static void YTKACEStageFeed(UICollectionView *feed, NSString *reason) {
    YTKACEFeedContinuity *state = objc_getAssociatedObject(feed, &feedContinuityKey);
    [state stage:reason];
}

@interface YTKACEFeedProbe : NSObject
@property(nonatomic, weak) UICollectionView *feed;
@property(nonatomic, strong) CADisplayLink *link;
@property(nonatomic) CFTimeInterval until;
@property(nonatomic) CFTimeInterval last, lastScan;
@property(nonatomic) NSUInteger scannedLayouts;
@property(nonatomic) CGFloat scannedOffset;
@property(nonatomic) NSInteger cells, images, hidden;
@property(nonatomic) NSUInteger layouts, reused;
@end

@implementation YTKACEFeedProbe
- (void)tick:(CADisplayLink *)link {
    UICollectionView *feed = self.feed;
    if (!feed.window || link.timestamp > self.until || !YTKACEDebugLogsEnabled()) {
        [link invalidate];
        self.link = nil;
        self.last = 0;
        return;
    }
    // Keep frame timing at the display rate. Only throttle the recursive
    // image count when stationary and no layout or reuse has occurred.
    BOOL first = !self.last;
    double dt = first ? 0 : (link.timestamp - self.last) * 1000.0;
    self.last = link.timestamp;
    if (!layout_work::scanImages(first, dt, self.reused != 0, self.layouts != self.scannedLayouts,
        feed.tracking || feed.dragging || feed.decelerating || self.scannedOffset != feed.contentOffset.y,
        link.timestamp - self.lastScan)) return;
    self.lastScan = link.timestamp;
    self.scannedOffset = feed.contentOffset.y;
    NSArray *cells = feed.visibleCells;
    NSInteger images = 0, hidden = 0;
    for (UICollectionViewCell *cell in cells) {
        if (cell.hidden || cell.alpha < 0.05) { ++hidden; continue; }
        int budget = 36;
        images += YTKACEFeedImages(cell.layer, &budget);
    }
    if (first || dt > 40 || self.cells != (NSInteger)cells.count ||
        self.images != images || self.hidden != hidden || self.reused) {
        YTKACEDebugLog(@"feed-frame", @"%@ y=%.0f cells=%lu hidden=%ld imageLayers=%ld layouts=%lu reuse=%lu dt=%.1fms refreshing=%d id=%p h=%.0f",
            objc_getAssociatedObject(feed, &feedNameKey), feed.contentOffset.y, (unsigned long)cells.count,
            (long)hidden, (long)images, (unsigned long)self.layouts, (unsigned long)self.reused, dt, feed.refreshControl.refreshing,
            feed, CGRectGetHeight(feed.bounds));
        self.layouts = self.reused = 0;
    }
    self.scannedLayouts = self.layouts;
    self.cells = cells.count;
    self.images = images;
    self.hidden = hidden;
}
@end

static void YTKACERecordFeedReuse(UIView *cell) {
    YTKACEFeedProbe *probe = objc_getAssociatedObject(YTKACEActionCollectionView(cell), &feedProbeKey);
    if (probe.link) probe.reused++;
}

static void YTKACEObserveFeed(UICollectionView *feed, BOOL reload) {
    if (!feed.window || !YTKACEDebugLogsEnabled() || !YTKACEVisibleFeedName(feed)) return;
    YTKACEFeedProbe *probe = objc_getAssociatedObject(feed, &feedProbeKey);
    if (!probe) {
        probe = [YTKACEFeedProbe new];
        probe.feed = feed;
        if (!observedFeeds) observedFeeds = [NSHashTable weakObjectsHashTable];
        [observedFeeds addObject:feed];
        objc_setAssociatedObject(feed, &feedProbeKey, probe, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (!reload) probe.layouts++;
    probe.until = MAX(probe.until, CACurrentMediaTime() + (reload ? 2.0 : 0.6));
    if (!probe.link) {
        probe.link = [CADisplayLink displayLinkWithTarget:probe selector:@selector(tick:)];
        [probe.link addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
    }
}

extern "C" void YTKACEHomePlayerChanged(BOOL attached);
void YTKACETraceMiniTransition(UIView *mini) {
    YTKACEHomePlayerChanged(mini.window != nil);
    if (!YTKACEDebugLogsEnabled()) return;
    YTKACEDebugLog(@"feed-player", @"mini attached=%d", mini.window != nil);
    for (UICollectionView *feed in observedFeeds.allObjects) {
        if (feed.window && (!mini.window || mini.window == feed.window)) YTKACEObserveFeed(feed, YES);
    }
}

static void YTKACEFeedReload(UICollectionView *feed, SEL selector) {
    NSString *name = NSThread.isMainThread && feed.window && CGRectGetHeight(feed.bounds) > 160
        ? YTKACEVisibleFeedName(feed) : nil;
    if (!name || !YTKACEMasterEnabled()) {
        ((void (*)(id, SEL))OriginalFeedReload)(feed, selector);
        return;
    }
    YTKACEStageFeed(feed, @"reload");
    YTKACEDebugLog(@"feed-reload", @"%@ y=%.0f id=%p", name, feed.contentOffset.y, feed);
    [UIView performWithoutAnimation:^{
        ((void (*)(id, SEL))OriginalFeedReload)(feed, selector);
    }];
    if ([name isEqualToString:@"subs"]) {
        YTKACERefreshSubscriptionStrips(feed);
        if ([subsFeeds containsObject:feed]) SubsScheduleCheck();
    }
    YTKACEObserveFeed(feed, YES);
}

static IMP OriginalFeedScrollViewDidScroll;

// The loading footer contributes to adjustedContentInset but is not chrome.
// Keep native contentOffset, scroll range, pagination and thumb dragging intact.
void YTKACEUpdateHomeIndicator(UIScrollView *feed) {
    UIWindow *window = feed.window;
    if (window == nil || CGRectGetHeight(feed.bounds) < 160.0) return;
    UIEdgeInsets insets = feed.verticalScrollIndicatorInsets;
    if (insets.bottom <= 0.0) return;
    CGFloat limit = 0.0;
    if (!feed.automaticallyAdjustsScrollIndicatorInsets) {
        CGRect frame = [feed convertRect:feed.bounds toView:window];
        CGFloat safeEdge = CGRectGetMaxY(window.bounds) - window.safeAreaInsets.bottom;
        limit = MAX(0.0, MIN(window.safeAreaInsets.bottom, CGRectGetMaxY(frame) - safeEdge));
    }
    if (insets.bottom <= limit + 0.5 || !YTKACEMasterEnabled()) return;
    insets.bottom = limit;
    feed.verticalScrollIndicatorInsets = insets;
}

static void YTKACEFeedScrollViewDidScroll(id receiver, SEL selector, UIScrollView *scrollView) {
    ((void (*)(id, SEL, id))OriginalFeedScrollViewDidScroll)(receiver, selector, scrollView);
    YTKACECheckPendingHomeSpacing(scrollView);
    if (scrollView.verticalScrollIndicatorInsets.bottom <= 0.0 ||
        scrollView != YTKACEFastChildSel(receiver, @selector(collectionView)) ||
        YTKACEShortsSurface(receiver) != YTKACEFeedSurfaceHome) return;
    YTKACEUpdateHomeIndicator(scrollView);
}

// YouTube inserts some ad sections into the middle of a feed later on. Removing only the
// ad inside them left YouTube's own list showing a row that vanished on the next page,
// which made the feed jump. The whole section comes out of YouTube's list here instead.
static void YTKACEDropInsertedAdSections(id receiver, NSArray *sections) {
    if (![sections isKindOfClass:NSMutableArray.class] || sections.count == 0) return;
    NSIndexSet *ads = [sections indexesOfObjectsPassingTest:^BOOL(id section, __unused NSUInteger index, __unused BOOL *stop) {
        return YTKACESectionIsAllAds(section);
    }];
    if (!ads.count) return;
    NSArray *before = YTKACEFeatureEnabled(@"YTKACE.Preference.Feed.HomeCompactSeparators") &&
        YTKACEShortsSurface(receiver) == YTKACEFeedSurfaceHome ? [sections copy] : nil;
    [(NSMutableArray *)sections removeObjectsAtIndexes:ads];
    if (before) YTKACEMergeHomeDividers(before, (NSMutableArray *)sections);
}

static id YTKACESectionControllers(id receiver, SEL selector,
                                   NSArray *sections, id reloadMap) {
    if (OriginalSectionControllers == NULL) return nil;
    YTKACEEnsureStructuralActionHook();
    YTKACEDropInsertedAdSections(receiver, sections);
    NSArray *filtered = YTKACEFilteredFeedSections(receiver, sections);
    if (NSThread.isMainThread && (YTKACEMasterEnabled() || YTKACEDebugLogsEnabled())) {
        NSString *name = YTKACEShortsSurface(receiver) == YTKACEFeedSurfaceSearch ? @"search" :
            (YTKACEFeedName(receiver) ?: YTKACEFeedName(YTKACESurfaceAncestor(receiver, @"YTBrowseViewController")));
        BOOL loaded = ![receiver isKindOfClass:UIViewController.class] || [(UIViewController *)receiver isViewLoaded];
        id feed = loaded && name ? YTKACEFastChildSel(receiver, @selector(collectionView)) : nil;
        if ([feed isKindOfClass:UICollectionView.class]) {
            objc_setAssociatedObject(feed, &feedNameKey, name, OBJC_ASSOCIATION_COPY_NONATOMIC);
            YTKACEStageFeed(feed, @"sections");
            if ([name isEqualToString:@"subs"]) {
                if ([receiver isKindOfClass:NSClassFromString(@"YTAppCollectionViewController")])
                    SubsRememberFeed(feed);
                YTKACERefreshSubscriptionStrips(feed);
            } else if ([subsFeeds containsObject:feed]) {
                [subsFeeds removeObject:feed];
                objc_setAssociatedObject(feed, &subsWasScrollable, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
            YTKACEObserveFeed(feed, YES);
        }
        if (name)
            YTKACEDebugLog(@"feed-sections", @"%@ %@ before=%lu after=%lu reloadMap=%d",
                name ?: @"other", NSStringFromClass([receiver class]), (unsigned long)sections.count,
                (unsigned long)filtered.count, reloadMap != nil);
    }
    return ((id (*)(id, SEL, id, id))OriginalSectionControllers)(
        receiver, selector, filtered, reloadMap);
}

static BOOL YTKACEContentContains(NSString *token,
                                  NSArray<NSString *> *needles) {
    for (NSString *needle in needles) {
        if ([token containsString:needle]) {
            return YES;
        }
    }
    return NO;
}

static BOOL YTKACEViewInsideReelOverlay(UIView *view);

static BOOL YTKACEContentShouldHide(UIView *view, BOOL *hideSuperview) {
    NSString *identifier = [view.accessibilityIdentifier.lowercaseString
        stringByReplacingOccurrencesOfString:@"." withString:@"_"];
    NSString *token = [NSString stringWithFormat:@"%@ %@ %@",
                       identifier ?: @"",
                       view.accessibilityLabel.lowercaseString ?: @"",
                       NSStringFromClass(view.class).lowercaseString];
    if (YTKACEFeatureEnabled(@"YTKACE.Preference.Overlay.CommentsHidden")) {
        // The comments box under the video is now a carousel card.
        if ([identifier isEqualToString:@"id_elements_video_metadata_carousel"]) {
            YTKACECollapseHostCell(view);
            return YES;
        }
        if ([identifier isEqualToString:@"id_comment_guidelines_text"]) {
            if (hideSuperview != NULL) {
                *hideSuperview = YES;
            }
            return YES;
        }
        if (YTKACEContentContains(token, @[
            @"id_ui_comments_composite_entry_point_teaser",
            @"id_ui_comments_entry_point_teaser",
            @"id_comment_channel_guidelines_bottom_sheet_container",
            @"id_comment_channel_guidelines_entry_banner_container"
        ])) {
            return YES;
        }
    }
    if (YTKACEFeatureEnabled(@"YTKACE.Preference.Overlay.CommentPreviewsHidden") &&
        [identifier isEqualToString:@"id_ui_comments_entry_point_teaser"]) {
        return YES;
    }
    // The channel membership "Join" button, under videos and on Shorts.
    if (YTKACEFeatureEnabled(@"YTKACE.Preference.Overlay.JoinHidden") &&
        ([identifier isEqualToString:@"id_sponsor_button"] ||
         [identifier isEqualToString:@"eml_reel_sponsor_button"])) {
        return YES;
    }
    if (YTKACEShortsSuggestionPillHidden() &&
        [identifier isEqualToString:
            @"id_elements_components_suggested_action"] &&
        YTKACEViewInsideReelOverlay(view)) {
        return YES;
    }
    if (YTKACEFeatureEnabled(@"YTKACE.Preference.Overlay.CommentGuidelinesHidden") &&
        YTKACEContentContains(token, @[
            @"id_comment_guidelines_text",
            @"id_comment_channel_guidelines_bottom_sheet_container",
            @"id_comment_channel_guidelines_entry_banner_container",
            @"channel_guidelines_entry_banner",
            @"community_guidelines",
            @"viewer_engagement_message"
        ])) {
        if ([identifier isEqualToString:@"id_comment_guidelines_text"] &&
            hideSuperview != NULL) {
            *hideSuperview = YES;
        }
        return YES;
    }
    if (YTKACEFeatureEnabled(@"YTKACE.Preference.Navigation.TopicsHidden") &&
        YTKACEContentContains(token, @[@"topic_chip", @"feed_filter", @"chip_cloud"])) {
        return YES;
    }
    if (YTKACEFeatureEnabled(@"YTKACE.Preference.Privacy.SearchHistoryDisabled") &&
        YTKACEContentContains(token, @[@"search_history", @"history_suggestion"])) {
        return YES;
    }
    if (YTKACEFeatureEnabled(@"YTKACE.Preference.Overlay.PaidPromotionHidden") &&
        YTKACEContentContains(token, @[@"paid_promotion", @"paidpromotion"])) {
        return YES;
    }
    if (YTKACEFeatureEnabled(@"YTKACE.Preference.Ads.PremiumPromosHidden") &&
        YTKACEContentContains(token, @[@"premium_upsell", @"premium_promo"])) {
        return YES;
    }
    if ((YTKACEFeatureEnabled(@"YTKACE.Preference.Ads.PremiumPromosHidden") ||
         YTKACEFeatureEnabled(@"YTKACE.Preference.App.UpdatePromptHidden")) &&
        YTKACEContentContains(token, @[@"update_dialog", @"upgrade_dialog"])) {
        return YES;
    }
    if (YTKACEFeatureEnabled(@"YTKACE.Preference.Overlay.SuggestedVideosHidden") &&
        YTKACEContentContains(token, @[@"suggested_video", @"related_video"])) {
        return YES;
    }
    if (YTKACEFeatureEnabled(@"YTKACE.Preference.Overlay.ContinueWatchingDisabled") &&
        YTKACEContentContains(token, @[
            @"continue_watching", @"continuewatching", @"resume_watching"
        ])) {
        return YES;
    }
    if (YTKACEFeatureEnabled(@"YTKACE.Preference.Shorts.PauseCardHidden") &&
        YTKACEContentContains(token, @[
            @"shorts_pause", @"reel_pause", @"pause_card", @"pausecard",
            @"paused_state_carousel", @"reelpausedstatecarousel"
        ])) {
        return YES;
    }
    if (YTKACEFeatureEnabled(@"YTKACE.Preference.Overlay.ProductsHidden") &&
        YTKACEContentContains(token, @[
            @"shorts_product", @"product_sticker", @"shopping_carousel",
            @"shopping_destination", @"tagged_product", @"creator_product"
        ])) {
        return YES;
    }
    if (YTKACEFeatureEnabled(@"YTKACE.Preference.Shorts.StickerAdsHidden") &&
        YTKACEContentContains(token, @[
            @"brand_link_sticker", @"product_sticker", @"promoted_sticker",
            @"sponsored_sticker", @"shorts_ads_shopping"
        ])) {
        return YES;
    }
    if (YTKACEFeatureEnabled(@"YTKACE.Preference.Overlay.ProductsHidden") &&
        YTKACEContentContains(token, YTKACEProductsMarkers())) {
        return YES;
    }
    if (YTKACEFeatureEnabled(@"YTKACE.Preference.Feed.MixesHidden") &&
        [identifier isEqualToString:@"feed_nudge_view"]) {
        return YES;
    }
    return NO;
}

static void YTKACEScheduleFixedBarLayout(UIView *view) {
    UIView *bar = nil;
    UIView *walk = view;
    for (NSUInteger depth = 0; walk != nil && depth < 8; depth++) {
        if ([walk.accessibilityIdentifier
                containsString:@"non_scrollable_action_bar"]) {
            bar = walk;
            break;
        }
        walk = walk.superview;
    }
    if (bar == nil) return;
    // UIKit coalesces requests from all sibling buttons before the next draw.
    [bar setNeedsLayout];
}

static void YTKACEApplyContentVisibility(UIView *view) {
    YTKACEFeedEnsureFlagObserver();
    if (!atomic_load(&YTKACEContentHideAny) &&
        !atomic_load(&YTKACEFeedActionHideAny)) {
        NSNumber *idleBaseline = objc_getAssociatedObject(
            view, YTKACEContentHiddenAssociation);
        if (idleBaseline == nil) return;
        view.hidden = NO;
        view.userInteractionEnabled = YES;
        objc_setAssociatedObject(view, YTKACEContentHiddenAssociation, nil,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return;
    }
    NSString *actionPreference = atomic_load(&YTKACEFeedActionHideAny)
        ? YTKACEActionPreferenceForView(view) : nil;
    if (actionPreference.length != 0) {
        YTKACEEnsureStructuralActionHook();
        UIView *target = YTKACEActionContainer(view);
        BOOL hidden = YTKACEFeatureEnabled(actionPreference);
        NSNumber *baseline = objc_getAssociatedObject(
            target,
            YTKACEContentHiddenAssociation
        );
        if (hidden) {
            if (baseline == nil) {
                objc_setAssociatedObject(target,
                                         YTKACEContentHiddenAssociation, @YES,
                                         OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
            target.hidden = YES;
            target.userInteractionEnabled = NO;
            YTKACERefreshActionCollection(view);
        } else if (baseline != nil) {
            target.hidden = NO;
            target.userInteractionEnabled = YES;
            objc_setAssociatedObject(target,
                                     YTKACEContentHiddenAssociation,
                                     nil,
                                     OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        YTKACECompactFixedActionGroup(target);
        YTKACEScheduleFixedBarLayout(view);
        return;
    }

    BOOL hideSuperview = NO;
    BOOL hidden = YTKACEContentShouldHide(view, &hideSuperview);

    UIView *target = hideSuperview ? view.superview : view;
    if (target == nil) {
        return;
    }

    NSNumber *baseline = objc_getAssociatedObject(
        target,
        YTKACEContentHiddenAssociation
    );
    if (hidden) {
        if (baseline == nil) {
            objc_setAssociatedObject(target,
                                     YTKACEContentHiddenAssociation, @YES,
                                     OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        target.hidden = YES;
        target.userInteractionEnabled = NO;
    } else if (baseline != nil) {
        target.hidden = NO;
        target.userInteractionEnabled = YES;
        objc_setAssociatedObject(target,
                                 YTKACEContentHiddenAssociation,
                                 nil,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}

static void YTKACEConsiderProductDisplayView(UIView *view, NSString *identifier) {
    if (YTKACEFeatureEnabled(@"YTKACE.Preference.Overlay.ProductsHidden") &&
        YTKACEProductIdentifierMatches(identifier)) {
        YTKACEHideProductSubtree(view);
    }
}




#include "WatchRowDiagnostics.inc"

static void YTKACEDisplayViewDidMove(UIView *receiver, SEL selector) {
    if (OriginalDisplayViewDidMove != NULL) {
        ((void (*)(id, SEL))OriginalDisplayViewDidMove)(receiver, selector);
    }
    if (!receiver.window) {
        if (WatchPageID(receiver.accessibilityIdentifier))
            objc_setAssociatedObject(receiver, &watchSampleKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return;
    }
    YTKACEApplyContentVisibility(receiver);
    TraceWatchRow(receiver);
    YTKACEConsiderProductDisplayView(receiver, receiver.accessibilityIdentifier);
    YTKACEReturnDislikeConsiderView(receiver);
    if (receiver.window != nil) YTKACEShortsTopBarChildMoved(receiver);
    YTKACEUpdateRemixButton(receiver);
    YTKACEUpdateVideoText(receiver);
}




static BOOL YTKACEViewInsideReelOverlay(UIView *view) {
    UIView *walker = view;
    for (NSUInteger depth = 0; depth < 12 && walker != nil; depth++) {
        if ([walker.accessibilityIdentifier isEqualToString:@"id.reel_overlay"]) {
            return YES;
        }
        walker = walker.superview;
    }
    return NO;
}




static void YTKACEDisplayViewSetIdentifier(UIView *receiver,
                                           SEL selector,
                                           NSString *identifier) {
    if (OriginalDisplayViewSetIdentifier != NULL) {
        ((void (*)(id, SEL, id))OriginalDisplayViewSetIdentifier)(
            receiver,
            selector,
            identifier
        );
    }
    YTKACEApplyContentVisibility(receiver);
    TraceWatchRow(receiver);
    YTKACEConsiderProductDisplayView(receiver, identifier);
    YTKACEUpdateRemixButton(receiver);
}

static BOOL ReadTopicsHidden() {
    return YTKACEFeatureEnabled(@"YTKACE.Preference.Navigation.TopicsHidden");
}
static BOOL YTKACEHideTopics(void) {
    return layout_work::settings<ReadTopicsHidden>();
}

// The header hooks fold away the bar under the top bar. With the Home and
// Subscriptions tabs layout that bar holds the tabs, and folding it hangs or
// crashes YouTube at launch.
static BOOL YTKACEHideTopicsHeader(void) {
    if (!YTKACEHideTopics()) return NO;
    if (YTKACEHomeTabsLayoutActive()) {
        static dispatch_once_t once;
        dispatch_once(&once, ^{ YTKACEDebugLog(@"topics", @"tabs layout, header left alone"); });
        return NO;
    }
    return YES;
}

static char YTKACETabsHeaderKey;

static BOOL YTKACEIsTabTitlesView(id view) {
    if (![view isKindOfClass:UIView.class]) return NO;
    if ([NSStringFromClass([view class]) containsString:@"TabTitles"]) return YES;
    for (UIResponder *r = view; r; r = r.nextResponder) {
        if ([r isKindOfClass:UIViewController.class]) {
            return [NSStringFromClass(r.class) containsString:@"TabTitles"];
        }
    }
    return NO;
}

// Same as above for one header: also leaves it alone when its bar holds the
// Home and Subscriptions tabs, which YouTube can turn on from the server.
static BOOL YTKACEHideTopicsHeaderFor(id header) {
    if (!YTKACEHideTopicsHeader()) return NO;
    if (header == nil) return YES;
    if (objc_getAssociatedObject(header, &YTKACETabsHeaderKey) != nil) return NO;
    SEL subheader = NSSelectorFromString(@"subheaderView");
    if ([header respondsToSelector:subheader] &&
        YTKACEIsTabTitlesView(((id (*)(id, SEL))objc_msgSend)(header, subheader))) {
        return NO;
    }
    return YES;
}

static void YTKACECollapseSubheader(id receiver, BOOL search) {
    SEL height = NSSelectorFromString(@"setMaximumSubheaderHeight:");
    if ([receiver respondsToSelector:height]) {
        ((void (*)(id, SEL, double))objc_msgSend)(receiver, height, 0.0);
    }
    for (NSString *name in @[@"hideSubheaderBar", @"disableSubheaderBar",
                             @"setSubheaderHeightToZero",
                             @"resetScrollViewInsetOffset"]) {
        // Search owns the measured inset below its bar. Resetting the
        // entire scroll offset here can subtract it again during refresh.
        if (search && [name isEqualToString:@"resetScrollViewInsetOffset"]) continue;
        SEL selector = NSSelectorFromString(name);
        if ([receiver respondsToSelector:selector]) {
            ((void (*)(id, SEL))objc_msgSend)(receiver, selector);
        }
    }
    SEL enabled = NSSelectorFromString(@"setSubheaderBarEnabled:");
    if ([receiver respondsToSelector:enabled]) {
        ((void (*)(id, SEL, BOOL))objc_msgSend)(receiver, enabled, NO);
    }
}

static double YTKACEMaximumSubheaderHeightGetter(id receiver, SEL selector) {
    if (YTKACEHideTopicsHeaderFor(receiver)) return 0.0;
    return OriginalMaximumSubheaderHeightGetter == NULL
        ? 0.0
        : ((double (*)(id, SEL))OriginalMaximumSubheaderHeightGetter)(
            receiver, selector);
}

static double YTKACESubheaderDefaultHeight(id receiver, SEL selector) {
    if (YTKACEHideTopicsHeaderFor(receiver)) return 0.0;
    return OriginalSubheaderDefaultHeight == NULL
        ? 0.0
        : ((double (*)(id, SEL))OriginalSubheaderDefaultHeight)(
            receiver, selector);
}

static void YTKACEPaidContentLayout(UIView *receiver, SEL selector) {
    if (OriginalPaidContentLayout != NULL) {
        ((void (*)(id, SEL))OriginalPaidContentLayout)(receiver, selector);
    }
    BOOL hide = YTKACEFeatureEnabled(@"YTKACE.Preference.Overlay.PaidPromotionHidden");
    NSNumber *baseline = objc_getAssociatedObject(
        receiver, YTKACEContentHiddenAssociation);
    if (hide) {
        if (baseline == nil) {
            objc_setAssociatedObject(receiver,
                                     YTKACEContentHiddenAssociation, @YES,
                                     OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        receiver.hidden = YES;
        receiver.userInteractionEnabled = NO;
    } else if (baseline != nil) {
        receiver.hidden = NO;
        receiver.userInteractionEnabled = YES;
        objc_setAssociatedObject(receiver,
                                 YTKACEContentHiddenAssociation,
                                 nil,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}

static void YTKACEPaidContentDidAppear(UIViewController *receiver,
                                       SEL selector,
                                       BOOL animated) {
    if (OriginalPaidContentDidAppear != NULL) {
        ((void (*)(id, SEL, BOOL))OriginalPaidContentDidAppear)(
            receiver, selector, animated);
    }
    if (!YTKACEFeatureEnabled(@"YTKACE.Preference.Overlay.PaidPromotionHidden")) return;
    receiver.view.hidden = YES;
    receiver.view.userInteractionEnabled = NO;
    for (NSString *name in @[@"hidePaidContent",
                             @"removePaidContentViewController"]) {
        SEL action = NSSelectorFromString(name);
        if ([receiver respondsToSelector:action]) {
            ((void (*)(id, SEL))objc_msgSend)(receiver, action);
        }
    }
}

static void YTKACEPaidContentPlaybackStarted(id receiver, SEL selector) {
    if (!YTKACEFeatureEnabled(@"YTKACE.Preference.Overlay.PaidPromotionHidden") &&
        OriginalPaidContentPlaybackStarted != NULL) {
        ((void (*)(id, SEL))OriginalPaidContentPlaybackStarted)(receiver, selector);
    }
}

static void YTKACESetPaidContentPlayerData(id receiver, SEL selector, id data) {
    if (!YTKACEFeatureEnabled(@"YTKACE.Preference.Overlay.PaidPromotionHidden") &&
        OriginalSetPaidContentPlayerData != NULL) {
        ((void (*)(id, SEL, id))OriginalSetPaidContentPlayerData)(
            receiver, selector, data);
    }
}

static void YTKACESetPaidContentRenderer(id receiver, SEL selector, id renderer) {
    if (OriginalSetPaidContentRenderer != NULL) {
        ((void (*)(id, SEL, id))OriginalSetPaidContentRenderer)(
            receiver, selector,
            YTKACEFeatureEnabled(@"YTKACE.Preference.Overlay.PaidPromotionHidden") ? nil : renderer);
    }
}

static BOOL YTKACEHasPaidContentOverlay(id receiver, SEL selector) {
    if (YTKACEFeatureEnabled(@"YTKACE.Preference.Overlay.PaidPromotionHidden")) return NO;
    return OriginalHasPaidContentOverlay != NULL &&
        ((BOOL (*)(id, SEL))OriginalHasPaidContentOverlay)(receiver, selector);
}

static id YTKACEPaidContentOverlay(id receiver, SEL selector) {
    if (YTKACEFeatureEnabled(@"YTKACE.Preference.Overlay.PaidPromotionHidden")) return nil;
    return OriginalPaidContentOverlay == NULL ? nil :
        ((id (*)(id, SEL))OriginalPaidContentOverlay)(receiver, selector);
}

static void YTKACEOverlayPaidContentPlayerData(id receiver, SEL selector, id data) {
    if (!YTKACEFeatureEnabled(@"YTKACE.Preference.Overlay.PaidPromotionHidden") &&
        OriginalOverlayPaidContentPlayerData != NULL) {
        ((void (*)(id, SEL, id))OriginalOverlayPaidContentPlayerData)(
            receiver, selector, data);
    }
}

static void YTKACEInlinePaidContentPlayerData(id receiver, SEL selector, id data) {
    if (!YTKACEFeatureEnabled(@"YTKACE.Preference.Overlay.PaidPromotionHidden") &&
        OriginalInlinePaidContentPlayerData != NULL) {
        ((void (*)(id, SEL, id))OriginalInlinePaidContentPlayerData)(
            receiver, selector, data);
    }
}

static void YTKACEDidInsertPlayerOverlay(id receiver, SEL selector,
                                         id provider, id overlay) {
    NSString *identifier = YTKACEContentValue(overlay, @"overlayIdentifier");
    if (YTKACEFeatureEnabled(@"YTKACE.Preference.Overlay.PaidPromotionHidden") &&
        [identifier isEqualToString:@"player_overlay_paid_content"]) {
        return;
    }
    if (YTKACEFeatureEnabled(@"YTKACE.Preference.Overlay.ProductsHidden") &&
        [identifier isEqualToString:@"player_overlay_product_in_video"]) {
        return;
    }
    if (OriginalDidInsertPlayerOverlay != NULL) {
        ((void (*)(id, SEL, id, id))OriginalDidInsertPlayerOverlay)(
            receiver, selector, provider, overlay);
    }
}

static UIViewController *YTKACESubheaderOwner(id view) {
    for (UIResponder *r = [view isKindOfClass:UIResponder.class] ? view : nil; r; r = r.nextResponder) {
        if ([r isKindOfClass:UIViewController.class]) return (UIViewController *)r;
    }
    return nil;
}

// Search supplies the chip cloud before attaching its parent controller.
// Match the controller's own browse ID at that point. Do not infer a chip
// row from a blank region or from the height of the navigation bar.
static BOOL YTKACESearchChipRow(id controller, id header) {
    if (![controller isKindOfClass:NSClassFromString(@"YTChipCloudCollectionViewController")]) return NO;
    NSString *key = YTKACEBrowseID(controller);
    if (key.length) return [key isEqualToString:@"SEARCH"];
    return YTKACESurfaceAncestor(controller, @"YTSearchResultsViewController") != nil ||
           YTKACESurfaceAncestor(header, @"YTSearchResultsViewController") != nil;
}

// With the Home tabs layout the tabs row is the page's subheader. Handing
// YouTube no subheader takes its normal path for pages without one, so the
// row and its space are gone without folding the header, which hangs launch.
static IMP OriginalActiveSubheaderView;

static id YTKACEActiveSubheaderView(id receiver, SEL selector) {
    id view = OriginalActiveSubheaderView == NULL ? nil
        : ((id (*)(id, SEL))OriginalActiveSubheaderView)(receiver, selector);
    if (view && YTKACEHideTopics()) {
        if ([NSStringFromClass([view class]) containsString:@"TabTitles"]) return nil;
        if (YTKACESearchChipRow(YTKACESubheaderOwner(view), receiver)) return nil;
    }
    return view;
}

// The page under it still counts the row's height in its header; leave it out.
static IMP OriginalTotalHeaderHeight;

static double YTKACETotalHeaderHeight(id receiver, SEL selector, double parent, double header,
                                      double subheader) {
    if (subheader > 0.0 && YTKACEHideTopics()) {
        id controller = YTKACEFastChildSel(receiver, NSSelectorFromString(@"subheaderViewController"));
        if (!controller) {
            id view = YTKACEFastChildSel(receiver, NSSelectorFromString(@"subheaderView"));
            UIViewController *owner = YTKACESubheaderOwner(view);
            if ([owner isKindOfClass:NSClassFromString(@"YTChipCloudCollectionViewController")])
                controller = owner;
        }
        if (controller != nil && [NSStringFromClass([controller class]) containsString:@"TabTitles"]) {
            subheader = 0.0;
        } else if (YTKACESearchChipRow(controller, receiver)) {
            static char loggedChipHeight;
            if (YTKACEDebugLogsEnabled() && !objc_getAssociatedObject(controller, &loggedChipHeight)) {
                objc_setAssociatedObject(controller, &loggedChipHeight, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                YTKACEDebugLog(@"topics", @"search chip height %.1f->0", subheader);
            }
            subheader = 0.0;
        }
    }
    return OriginalTotalHeaderHeight == NULL ? parent + header + subheader
        : ((double (*)(id, SEL, double, double, double))OriginalTotalHeaderHeight)(
              receiver, selector, parent, header, subheader);
}

static void YTKACEEnableSubheaderBar(__unsafe_unretained id receiver, SEL selector,
                                     __unsafe_unretained id view) {
    UIViewController *owner = YTKACESubheaderOwner(view);
    YTKACEDebugLog(@"topics", @"enable subheader view=%@ owner=%@ sub0=%@ tabsActive=%d",
                   NSStringFromClass([view class]), owner ? NSStringFromClass(owner.class) : @"-",
                   [view isKindOfClass:UIView.class] && [(UIView *)view subviews].count
                       ? NSStringFromClass([(UIView *)view subviews].firstObject.class) : @"-",
                   YTKACEHomeTabsLayoutActive());
    if (YTKACEIsTabTitlesView(view)) {
        objc_setAssociatedObject(receiver, &YTKACETabsHeaderKey, @YES,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    // The search chip controller can be delivered directly, without a
    // provider. Its row is independent of the Home tab titles setting.
    BOOL search = YTKACESearchChipRow(owner, receiver);
    if (search || view) {
        NSNumber *height = search && [view isKindOfClass:UIView.class] ? @([(UIView *)view bounds].size.height) : nil;
        objc_setAssociatedObject(receiver, &searchChipMarker, height, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    BOOL hide = YTKACEHideTopicsHeaderFor(receiver) || (YTKACEHideTopics() && search);
    if (hide) {
        if (search) [UIView performWithoutAnimation:^{ YTKACECollapseSubheader(receiver, YES); }];
        else YTKACECollapseSubheader(receiver, NO);
        return;
    }
    if (OriginalEnableSubheaderBar != NULL) {
        ((void (*)(id, SEL, id))OriginalEnableSubheaderBar)(receiver, selector, view);
    }
}

static IMP OriginalChipBarImplUpdate;

static void YTKACEChipBarForward(IMP original, id receiver, SEL selector, id collectionViewController,
                                 id host, id renderer, id browseIdentifier, id sectionList) {
    if (YTKACEHideTopicsHeader() || ([browseIdentifier isKindOfClass:NSString.class] &&
        [browseIdentifier isEqualToString:@"SEARCH"] && YTKACEHideTopics())) return;
    if (original != NULL) {
        ((void (*)(id, SEL, id, id, id, id, id))original)(
            receiver, selector, collectionViewController, host, renderer,
            browseIdentifier, sectionList);
    }
}

static void YTKACEChipBarUpdate(__unsafe_unretained id receiver, SEL selector,
                                __unsafe_unretained id collectionViewController,
                                __unsafe_unretained id host,
                                __unsafe_unretained id renderer,
                                __unsafe_unretained id browseIdentifier,
                                __unsafe_unretained id sectionList) {
    YTKACEChipBarForward(OriginalChipBarUpdate, receiver, selector, collectionViewController,
                         host, renderer, browseIdentifier, sectionList);
}

// Newer YouTube renamed the chip bar controller. Loading it reserves the chip
// row above the feed even when the chips are hidden.
static void YTKACEChipBarImplUpdate(__unsafe_unretained id receiver, SEL selector,
                                    __unsafe_unretained id collectionViewController,
                                    __unsafe_unretained id host,
                                    __unsafe_unretained id renderer,
                                    __unsafe_unretained id browseIdentifier,
                                    __unsafe_unretained id sectionList) {
    YTKACEChipBarForward(OriginalChipBarImplUpdate, receiver, selector, collectionViewController,
                         host, renderer, browseIdentifier, sectionList);
}

static void YTKACEChipCloudSetEntry(__unsafe_unretained id receiver, SEL selector,
                                    __unsafe_unretained id entry) {
    if (OriginalChipCloudSetEntry != NULL) {
        ((void (*)(id, SEL, id))OriginalChipCloudSetEntry)(receiver, selector, entry);
    }
    BOOL hide = YTKACEHideTopics();
    if (!hide) return;
    if ([receiver isKindOfClass:UIView.class]) {
        UIView *cell = (UIView *)receiver;
        cell.hidden = YES;
        cell.userInteractionEnabled = NO;
    }
}

static void YTKACEChipCloudLayout(__unsafe_unretained id receiver, SEL selector) {
    if (OriginalChipCloudLayout != NULL) {
        ((void (*)(id, SEL))OriginalChipCloudLayout)(receiver, selector);
    }
    BOOL hide = YTKACEHideTopics();
    if (!hide) return;
    if (![receiver isKindOfClass:UIView.class]) return;
    UIView *cell = (UIView *)receiver;
    cell.hidden = YES;
    cell.userInteractionEnabled = NO;
    CGRect frame = cell.frame;
    if (frame.size.height != 0.0) {
        frame.size.height = 0.0;
        cell.frame = frame;
    }
    for (UIView *subview in cell.subviews) {
        subview.hidden = YES;
    }
}

static IMP OriginalChipViewFrames;

static id YTKACEChipViewFrames(__unsafe_unretained id receiver, SEL selector, double width) {
    if (YTKACEHideTopics()) return nil;
    return OriginalChipViewFrames == NULL ? nil
        : ((id (*)(id, SEL, double))OriginalChipViewFrames)(receiver, selector, width);
}

// Newer Subscriptions headers draw the chips as an element row under the
// channel avatars. Mark that row when it's built, then hide it and leave its
// height out of the header.
static char YTKACESubsChipRowKey;
static IMP OriginalSubsLoadElement;
static IMP OriginalSubsHeaderSize;
static IMP OriginalSubsHeaderLayout;
static IMP OriginalSubsHeaderMoved;

// The list of channels on Subscriptions. On a narrow screen it's a row of
// avatars in the same header, above the chips; on a wide one YouTube hides
// that row and shows the list as a panel beside the feed instead.
static char YTKACESubsChannelRowKey;
static char YTKACESubsChannelPanelKey;
static IMP OriginalSubsHideView;
static IMP OriginalParentChildLayout;
static NSString *const YTKACESubsChannelsMarker = @"subscriptions_channel_bar";

static BOOL YTKACEHideSubsChannels(void) {
    return YTKACEFeatureEnabled(@"YTKACE.Preference.Feed.SubscriptionsChannelsHidden");
}

// The avatar row can only be told apart once its contents are there, which
// is after the header's height was measured; measure it again.
static void YTKACESubsRefreshHeaderHeight(UIResponder *from) {
    dispatch_async(dispatch_get_main_queue(), ^{
        for (UIResponder *r = from; r != nil; r = r.nextResponder) {
            SEL refresh = NSSelectorFromString(@"refreshHeaderHeight");
            if ([r respondsToSelector:refresh]) {
                ((void (*)(id, SEL))objc_msgSend)(r, refresh);
                break;
            }
        }
    });
}

// Views to lay out again when the setting is switched while they're showing.
static void YTKACESubsChannelsTrack(UIView *view) {
    static NSHashTable<UIView *> *views;
    static BOOL last;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        views = [NSHashTable weakObjectsHashTable];
        last = YTKACEHideSubsChannels();
        [NSNotificationCenter.defaultCenter addObserverForName:YTKACEPreferencesDidChangeNotification
                                                        object:nil
                                                         queue:NSOperationQueue.mainQueue
                                                    usingBlock:^(__unused NSNotification *note) {
            BOOL now = YTKACEHideSubsChannels();
            if (now == last) return;
            last = now;
            for (UIView *each in views.allObjects) {
                [each setNeedsLayout];
                if ([each respondsToSelector:NSSelectorFromString(@"hideView:")]) YTKACESubsRefreshHeaderHeight(each);
            }
        }];
    });
    [views addObject:view];
}

static BOOL YTKACEIsSubsChannelRow(UIView *row) {
    if (objc_getAssociatedObject(row, &YTKACESubsChannelRowKey) != nil) return YES;
    for (UIView *child in row.subviews) {
        if (![child.accessibilityIdentifier containsString:YTKACESubsChannelsMarker]) continue;
        objc_setAssociatedObject(row, &YTKACESubsChannelRowKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        YTKACEDebugLog(@"subs", @"channel row found by its contents");
        [row.superview setNeedsLayout];
        YTKACESubsRefreshHeaderHeight(row);
        return YES;
    }
    return NO;
}

// YouTube asks this for each row when it measures and lays out the header,
// and leaves out the rows it gets a yes for.
static BOOL YTKACESubsHideView(id receiver, SEL selector, UIView *view) {
    if ([receiver isKindOfClass:UIView.class]) YTKACESubsChannelsTrack(receiver);
    if (YTKACEHideSubsChannels() && [view isKindOfClass:UIView.class] && YTKACEIsSubsChannelRow(view)) return YES;
    return OriginalSubsHideView != NULL && ((BOOL (*)(id, SEL, id))OriginalSubsHideView)(receiver, selector, view);
}

static BOOL YTKACEViewHasSubsChannels(UIView *view, NSUInteger depth) {
    if ([view.accessibilityIdentifier containsString:YTKACESubsChannelsMarker]) return YES;
    if (depth >= 5) return NO;
    for (UIView *child in view.subviews) {
        if (YTKACEViewHasSubsChannels(child, depth + 1)) return YES;
    }
    return NO;
}

// The panel beside the feed. YouTube lays the two out by frame and hides the
// panel itself on a narrow screen, so the panel is faded out rather than
// hidden, and the feed is given the panel's room.
static void YTKACEParentChildLayout(UIView *receiver, SEL selector) {
    if (OriginalParentChildLayout != NULL) {
        ((void (*)(id, SEL))OriginalParentChildLayout)(receiver, selector);
    }
    SEL primarySel = NSSelectorFromString(@"primaryView");
    SEL secondarySel = NSSelectorFromString(@"secondaryView");
    if (![receiver respondsToSelector:primarySel] || ![receiver respondsToSelector:secondarySel]) return;
    UIView *panel = ((id (*)(id, SEL))objc_msgSend)(receiver, primarySel);
    UIView *feed = ((id (*)(id, SEL))objc_msgSend)(receiver, secondarySel);
    if (![panel isKindOfClass:UIView.class] || ![feed isKindOfClass:UIView.class]) return;
    YTKACESubsChannelsTrack(receiver);
    BOOL faded = objc_getAssociatedObject(panel, &YTKACESubsChannelPanelKey) != nil;
    if (!YTKACEHideSubsChannels()) {
        if (faded) {
            panel.alpha = 1.0;
            objc_setAssociatedObject(panel, &YTKACESubsChannelPanelKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        return;
    }
    if (!faded) {
        id browse = YTKACESurfaceAncestor(receiver.nextResponder, @"YTBrowseViewController");
        if (![YTKACEBrowseID(browse) isEqualToString:@"FEsubscriptions"] &&
            !YTKACEViewHasSubsChannels(panel, 0)) {
            return;
        }
        panel.alpha = 0.0;
        objc_setAssociatedObject(panel, &YTKACESubsChannelPanelKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        YTKACEDebugLog(@"subs", @"channel panel %@ faded out, feed %@ -> %@", NSStringFromCGRect(panel.frame),
                       NSStringFromCGRect(feed.frame), NSStringFromCGRect(receiver.bounds));
    }
    if (!panel.hidden && !CGRectEqualToRect(feed.frame, receiver.bounds)) feed.frame = receiver.bounds;
}

static NSArray *YTKACESubsElementViews(id header) {
    Ivar ivar = header != nil ? class_getInstanceVariable(object_getClass(header), "_elementViews") : NULL;
    id views = ivar != NULL ? object_getIvar(header, ivar) : nil;
    return [views isKindOfClass:NSArray.class] ? [views copy] : @[];
}

static void YTKACESubsLoadElement(id receiver, SEL selector, id renderer) {
    UIView *header = [receiver isKindOfClass:UIViewController.class] && [(UIViewController *)receiver isViewLoaded]
        ? [(UIViewController *)receiver view] : nil;
    NSArray *before = YTKACESubsElementViews(header);
    if (OriginalSubsLoadElement != NULL) {
        ((void (*)(id, SEL, id))OriginalSubsLoadElement)(receiver, selector, renderer);
    }
    NSData *bytes = YTKACESectionBytes(renderer);
    static const char marker[] = "subscriptions_chip_bar";
    if (bytes.length == 0 || memmem(bytes.bytes, bytes.length, marker, sizeof(marker) - 1) == NULL) return;
    for (id view in YTKACESubsElementViews(header)) {
        if (![before containsObject:view]) {
            objc_setAssociatedObject(view, &YTKACESubsChipRowKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    }
    [header setNeedsLayout];
}

static BOOL YTKACEIsSubsChipRow(UIView *view) {
    return YTKACEHideTopics() && objc_getAssociatedObject(view, &YTKACESubsChipRowKey) != nil;
}

static CGSize YTKACESubsHeaderSize(id receiver, SEL selector, CGSize size) {
    CGSize result = OriginalSubsHeaderSize == NULL ? CGSizeZero
        : ((CGSize (*)(id, SEL, CGSize))OriginalSubsHeaderSize)(receiver, selector, size);
    if (!YTKACEHideTopics()) return result;
    CGFloat chips = 0, row = 0;
    for (UIView *view in YTKACESubsElementViews(receiver)) {
        if (YTKACEIsSubsChipRow(view)) {
            CGFloat h = CGRectGetHeight(view.frame);
            chips += h > 0 ? h : [view sizeThatFits:size].height;
        } else if (!view.hidden) row += CGRectGetHeight(view.bounds);
    }
    result.height = subs_geometry::withoutChips(result.height, row, chips);
    return result;
}

static void YTKACESubsHeaderMoved(UIView *header, SEL selector) {
    ((void (*)(id, SEL))OriginalSubsHeaderMoved)(header, selector);
    if (header.window) {
        if (!subsHeaders) subsHeaders = [NSHashTable weakObjectsHashTable];
        [subsHeaders addObject:header];
        SubsScheduleCheck();
    } else {
        [subsHeaders removeObject:header];
    }
    YTKACEStyleSubscriptionsHeader(header);
}

static void YTKACESubsHeaderLayout(id receiver, SEL selector) {
    if (OriginalSubsHeaderLayout != NULL) {
        ((void (*)(id, SEL))OriginalSubsHeaderLayout)(receiver, selector);
    }
    YTKACEStyleSubscriptionsHeader(receiver);
    UIView *header = receiver;
    static char clipKey;
    BOOL found = NO;
    CGFloat chips = 0;
    NSArray *rows = YTKACEHideTopics() ? YTKACESubsElementViews(receiver) : nil;
    for (UIView *view in rows) {
        if (objc_getAssociatedObject(view, &YTKACESubsChipRowKey) == nil) {
            for (UIView *child in view.subviews) {
                if ([child.accessibilityIdentifier containsString:@"subscriptions_chip_bar"]) {
                    objc_setAssociatedObject(view, &YTKACESubsChipRowKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                    found = YES;
                }
            }
        }
        if (YTKACEIsSubsChipRow(view)) {
            chips += CGRectGetHeight(view.frame);
            view.hidden = YES;
        }
    }
    // Keep artwork inside the same viewport UIKit uses to hit-test the row.
    if (chips > 0) {
        if (!header.clipsToBounds) {
            objc_setAssociatedObject(header, &clipKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            header.clipsToBounds = YES;
        }
        for (UIView *view in rows) {
            if (view.hidden || view.superview != header) continue;
            CGRect frame = view.frame;
            CGFloat y = subs_geometry::channelTop(frame.origin.y - header.bounds.origin.y,
                header.bounds.size.height, frame.size.height, chips) + header.bounds.origin.y;
            if (fabs(y - frame.origin.y) > 0.5) {
                frame.origin.y = y;
                view.frame = frame;
            }
        }
    } else if (objc_getAssociatedObject(header, &clipKey)) {
        header.clipsToBounds = NO;
        objc_setAssociatedObject(header, &clipKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (!found) return;
    YTKACEDebugLog(@"subs-layout", @"upstream remeasure viewport=%.1f rows=%lu",
        CGRectGetHeight([(UIView *)receiver bounds]), (unsigned long)YTKACESubsElementViews(receiver).count);
    // The header's height was measured with the chips; measure it again.
    YTKACESubsRefreshHeaderHeight(receiver);
}

// Voice search: the mic next to search in the top bar and in the search bar.
static IMP OriginalSearchBarLayout;

static BOOL YTKACEVoiceSearchHidden(void) {
    return YTKACEFeatureEnabled(@"YTKACE.Preference.Search.VoiceButtonHidden") &&
           !YTKACEFeatureEnabled(SearchButtonKey);
}

static BOOL YTKACEIsVoiceButton(UIView *view) {
    if (![view isKindOfClass:UIControl.class]) return NO;
    UIControl *control = (UIControl *)view;
    for (id target in control.allTargets) {
        for (NSString *action in [control actionsForTarget:target forControlEvent:UIControlEventTouchUpInside]) {
            if ([action.lowercaseString containsString:@"voice"]) return YES;
        }
    }
    return NO;
}

// Called from the top bar's own layout hook (SettingsEntry.mm): a second hook on the
// same method is skipped by the installer, which had turned that one off.
void YTKACEHideTopBarVoiceButton(UIView *buttons) {
    if (!YTKACEVoiceSearchHidden() || ![buttons isKindOfClass:UIView.class]) return;
    for (UIView *button in buttons.subviews) {
        if (YTKACEIsVoiceButton(button)) button.hidden = YES;
    }
}

static IMP OriginalSearchViewLayout;

// The search screen's round mic sits right of the search bar; hide it and
// let the bar take its space.
static void YTKACESearchViewLayout(id receiver, SEL selector) {
    if (OriginalSearchViewLayout != NULL) ((void (*)(id, SEL))OriginalSearchViewLayout)(receiver, selector);
    if (!YTKACEVoiceSearchHidden() || ![receiver isKindOfClass:UIView.class]) return;
    for (UIView *row in ((UIView *)receiver).subviews) {
        UIView *mic = nil;
        for (UIView *child in row.subviews) {
            if (YTKACEIsVoiceButton(child)) mic = child;
            // Newer versions wrap the mic and its round background in a small container.
            for (UIView *inner in child.subviews) {
                if (YTKACEIsVoiceButton(inner)) mic = child;
            }
        }
        if (mic == nil) continue;
        mic.hidden = YES;
        for (UIView *child in row.subviews) {
            if (child == mic || child.hidden) continue;
            CGRect frame = child.frame;
            if (CGRectGetMaxX(frame) <= CGRectGetMinX(mic.frame) && CGRectGetWidth(frame) > 100.0) {
                frame.size.width = CGRectGetMaxX(mic.frame) - CGRectGetMinX(frame);
                child.frame = frame;
            }
        }
    }
}

static void YTKACESearchBarLayout(id receiver, SEL selector) {
    if (OriginalSearchBarLayout != NULL) ((void (*)(id, SEL))OriginalSearchBarLayout)(receiver, selector);
    if (!YTKACEVoiceSearchHidden()) return;
    SEL getter = NSSelectorFromString(@"voiceButton");
    id button = [receiver respondsToSelector:getter] ? ((id (*)(id, SEL))objc_msgSend)(receiver, getter) : nil;
    if ([button isKindOfClass:UIView.class]) ((UIView *)button).hidden = YES;
}

static void YTKACESubsSetChipFilterView(__unsafe_unretained id receiver, SEL selector,
                                        __unsafe_unretained id view) {
    BOOL hide = YTKACEHideTopics();
    if (hide) return;
    if (OriginalSubsSetChipFilterView != NULL) {
        ((void (*)(id, SEL, id))OriginalSubsSetChipFilterView)(receiver, selector, view);
    }
}

static void YTKACESubsChipFilter(__unsafe_unretained id receiver, SEL selector,
                                 __unsafe_unretained id model) {
    BOOL hide = YTKACEHideTopics();
    if (hide) return;
    if (OriginalSubsChipFilter != NULL) {
        ((void (*)(id, SEL, id))OriginalSubsChipFilter)(receiver, selector, model);
    }
}

static void YTKACEMaximumSubheaderHeight(__unsafe_unretained id receiver,
                                        SEL selector, double height) {
    BOOL hide = YTKACEHideTopicsHeaderFor(receiver);
    if (hide) height = 0.0;
    if (OriginalMaximumSubheaderHeight != NULL) {
        ((void (*)(id, SEL, double))OriginalMaximumSubheaderHeight)(
            receiver, selector, height);
    }
}

static void YTKACESetHeaderHeights(id receiver, SEL selector,
                                    double headerHeight,
                                    double subheaderHeight,
                                    double topOffset,
                                    BOOL animated) {
    if (YTKACEHideTopicsHeaderFor(receiver)) {
        subheaderHeight = 0.0;
    }
    if (OriginalSetHeaderHeights != NULL) {
        ((void (*)(id, SEL, double, double, double, BOOL))OriginalSetHeaderHeights)(
            receiver, selector, headerHeight, subheaderHeight, topOffset, animated);
    }
}

static BOOL YTKACEShouldHideSubheader(id receiver, SEL selector) {
    if (YTKACEHideTopicsHeaderFor(receiver)) return YES;
    return OriginalShouldHideSubheader != NULL &&
        ((BOOL (*)(id, SEL))OriginalShouldHideSubheader)(receiver, selector);
}

static void YTKACEAddSections(id receiver, SEL selector, NSArray *sections) {
    if (OriginalAddSections != NULL) {
        YTKACEEnsureStructuralActionHook();
        NSArray *filtered = YTKACEFilteredFeedSections(receiver, sections);
        ((void (*)(id, SEL, id))OriginalAddSections)(
            receiver, selector, filtered);
    }
}

static IMP OriginalSetupSectionList;

static BOOL YTKACEIsGuidelinesSection(id section) {
    NSData *pattern = [@"community_guidelines.eml" dataUsingEncoding:NSASCIIStringEncoding];
    NSData *bytes = YTKACESectionBytes(section) ?: YTKACEDescendantBytes(section);
    if (bytes.length == 0 ||
        [bytes rangeOfData:pattern options:0
                     range:NSMakeRange(0, bytes.length)].location == NSNotFound) {
        return NO;
    }
    id itemSection = YTKACEFastChildSel(section, YTKACESelItemSectionRenderer) ?: section;
    return YTKACEFastContents(itemSection).count <= 1;
}

// "Listen in the background with YouTube Premium" on Home: a shelf of featured
// videos with a free-trial button. Its info sheet ("About YouTube Featured") is
// what marks it, in every language. Premium links alone don't: some accounts
// carry them in every video row.
static BOOL YTKACEIsPremiumFeaturedSection(id section) {
    static NSData *pattern;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        pattern = [@"engagement_panel_yt_featured_info" dataUsingEncoding:NSASCIIStringEncoding];
    });
    NSData *bytes = YTKACESectionBytes(section) ?: YTKACEDescendantBytes(section);
    if (bytes.length == 0 ||
        [bytes rangeOfData:pattern options:0
                     range:NSMakeRange(0, bytes.length)].location == NSNotFound) {
        return NO;
    }
    id itemSection = YTKACEFastChildSel(section, YTKACESelItemSectionRenderer) ?: section;
    return YTKACEFastContents(itemSection).count <= 1;
}

static void YTKACEStripGuidelinesSections(id model) {
    const BOOL guidelines = YTKACEFeatureEnabled(@"YTKACE.Preference.Overlay.CommentGuidelinesHidden");
    const BOOL premium = YTKACEFeatureEnabled(@"YTKACE.Preference.Ads.PremiumPromosHidden");
    if (!guidelines && !premium) return;
    NSArray *sections = YTKACEFastContents(model);
    if (![sections isKindOfClass:NSMutableArray.class] || sections.count == 0) return;
    NSIndexSet *drop = [sections indexesOfObjectsPassingTest:
        ^BOOL(id section, __unused NSUInteger index, __unused BOOL *stop) {
        return (guidelines && YTKACEIsGuidelinesSection(section)) ||
            (premium && YTKACEIsPremiumFeaturedSection(section));
    }];
    if (drop.count == 0) return;
    [(NSMutableArray *)sections removeObjectsAtIndexes:drop];
}

static void YTKACESetupSectionList(id receiver, SEL selector, id model, BOOL loadingMore,
                                   BOOL refreshing, BOOL preserveHeader) {
    if (!loadingMore) {
        objc_setAssociatedObject(receiver, YTKACEFeedSurfaceAssociation, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    YTKACEStripGuidelinesSections(model);
    if (OriginalSetupSectionList != NULL) {
        ((void (*)(id, SEL, id, BOOL, BOOL, BOOL))OriginalSetupSectionList)(
            receiver, selector, model, loadingMore, refreshing, preserveHeader);
    }
}

// Suggested videos and comments under the player are sections of the watch
// next list. Depending on the layout YouTube serves, that list also holds the
// title and buttons, so drop just those sections instead of hiding the view.
static IMP OriginalWatchNextFilteredSections;

static BOOL YTKACEWatchNextSectionIs(id controller, NSString *check, id section) {
    SEL selector = NSSelectorFromString(check);
    return [controller respondsToSelector:selector] &&
        ((BOOL (*)(id, SEL, id))objc_msgSend)(controller, selector, section);
}

// With suggestions hidden, keep only the video's own sections (title and
// buttons, comments, guidelines); posts, shelves and more videos all go.
static BOOL YTKACEWatchNextKeepSection(id controller, id section, BOOL hideSuggested, BOOL hideComments) {
    if (YTKACEWatchNextSectionIs(controller, @"isCommentItemSectionRenderer:", section) ||
        YTKACEWatchNextSectionIs(controller, @"isCommentGhostCardItemSectionRenderer:", section)) {
        return !hideComments;
    }
    if (!hideSuggested) return YES;
    return YTKACEWatchNextSectionIs(controller, @"containsMetadataRenderer:", section) ||
        YTKACEWatchNextSectionIs(controller, @"isVideoMetadataGhostCardItemSectionRenderer:", section) ||
        YTKACEWatchNextSectionIs(controller, @"isCommunityGuidelinesItemSectionRenderer:", section) ||
        YTKACEWatchNextSectionIs(controller, @"containsClarificationRenderer:", section);
}

static id YTKACEWatchNextFilter(id controller, id sections) {
    const BOOL hideSuggested = YTKACEFeatureEnabled(@"YTKACE.Preference.Overlay.SuggestedVideosHidden");
    const BOOL hideComments = YTKACEFeatureEnabled(@"YTKACE.Preference.Overlay.CommentsHidden");
    if ((!hideSuggested && !hideComments) || ![sections isKindOfClass:NSArray.class]) return sections;
    NSMutableArray *kept = [NSMutableArray arrayWithCapacity:[sections count]];
    for (id section in (NSArray *)sections) {
        if (YTKACEWatchNextKeepSection(controller, section, hideSuggested, hideComments)) [kept addObject:section];
    }
    if (kept.count != [sections count]) {
        YTKACEDebugLog(@"watchnext", @"removed %lu of %lu sections", (unsigned long)([sections count] - kept.count),
                       (unsigned long)[sections count]);
    }
    return kept;
}

static id YTKACEWatchNextFilteredSections(id receiver, SEL selector, id sections) {
    id filtered = ((id (*)(id, SEL, id))OriginalWatchNextFilteredSections)(receiver, selector, sections);
    return YTKACEWatchNextFilter(receiver, filtered);
}

// More sections arrive here as the list scrolls.
static IMP OriginalWatchNextAddSections;

static void YTKACEWatchNextAddSections(id receiver, SEL selector, id sections) {
    ((void (*)(id, SEL, id))OriginalWatchNextAddSections)(receiver, selector, YTKACEWatchNextFilter(receiver, sections));
}

// Normal Home Layout: YouTube's Home header recomputes the feed's top inset in
// updateCollectionViewInsetsIfNeeded, and when the inset changes it scrolls the
// feed back to the top. While that runs, drop a snap to the top of a feed that
// is scrolled down.
static IMP OriginalComboInsets;
static NSInteger YTKACEComboInsetsDepth;

static void YTKACEComboInsets(UIViewController *receiver, SEL selector) {
    YTKACEComboInsetsDepth++;
    ((void (*)(id, SEL))OriginalComboInsets)(receiver, selector);
    YTKACEComboInsetsDepth--;
}

static IMP OriginalFeedJumpSetOffset;

static void YTKACEFeedJumpSetOffset(UIScrollView *receiver, SEL selector, CGPoint offset) {
    const CGFloat before = receiver.contentOffset.y;
    const BOOL toTop = fabs(offset.y + receiver.adjustedContentInset.top) < 1.5 ||
        fabs(offset.y + receiver.contentInset.top) < 1.5;
    if (YTKACEComboInsetsDepth > 0 && before > 0.0 && toTop &&
        YTKACEFeatureEnabled(@"YTKACE.Preference.Feed.HomeTabsHidden")) {
        YTKACEDebugLog(@"feedreload", @"kept feed at %.0f (skipped snap to %.0f)", before, offset.y);
        return;
    }
    ((void (*)(id, SEL, CGPoint))OriginalFeedJumpSetOffset)(receiver, selector, offset);
}

// Normal Home Layout puts a filter chip row under Home's header. The header
// view counts that row at YouTube's default 60pt while its controller counts
// the real height (48pt), so the two keep swapping the feed's top inset and
// the controller sends the feed back to the top each time.
static IMP OriginalComboViewContentInset;

static void YTKACEComboViewContentInset(UIView *receiver, SEL selector) {
    if (!YTKACEFeatureEnabled(@"YTKACE.Preference.Feed.HomeTabsHidden")) {
        ((void (*)(id, SEL))OriginalComboViewContentInset)(receiver, selector);
        return;
    }
    static Class containerClass;
    if (containerClass == Nil) containerClass = NSClassFromString(@"YTSubheaderContainerView");
    UIView *container = nil;
    for (UIView *child in receiver.subviews) {
        if (containerClass != Nil && [child isKindOfClass:containerClass]) container = child;
    }
    // The feed is further down, under the header's wrapper view.
    UICollectionView *list = nil;
    NSMutableArray<UIView *> *queue = [NSMutableArray arrayWithArray:receiver.subviews];
    for (NSUInteger visited = 0; queue.count != 0 && visited < 60; visited++) {
        UIView *next = queue.firstObject;
        [queue removeObjectAtIndex:0];
        if (next == container) continue;
        if ([next isKindOfClass:UICollectionView.class] && CGRectGetHeight(next.bounds) > 300.0) {
            list = (UICollectionView *)next;
            break;
        }
        [queue addObjectsFromArray:next.subviews];
    }
    const CGFloat before = list.contentInset.top;
    ((void (*)(id, SEL))OriginalComboViewContentInset)(receiver, selector);
    UIView *bar = container.subviews.firstObject;
    if (list == nil || bar == nil || container.hidden) return;
    if (![NSStringFromClass([bar.nextResponder class]) containsString:@"FeedFilterChipBar"]) return;
    // This adds room for a 60pt chip row, but the row is 48pt. Undo the extra
    // 12pt so it matches the header controller's inset and the two don't swap.
    UIEdgeInsets insets = list.contentInset;
    const CGFloat added = insets.top - before;
    if (added < 10.5 || added > 13.5) return;
    const CGPoint offset = list.contentOffset;
    const BOOL atTop = offset.y <= -insets.top + 1.0;
    insets.top = before;
    list.contentInset = insets;
    if (atTop) list.contentOffset = CGPointMake(offset.x, -before);
    YTKACEDebugLog(@"feedreload", @"chip row inset %.0f->%.0f offset %.0f->%.0f", before + added, before, offset.y,
                   list.contentOffset.y);
}

void YTKACEInstallContentVisibilityHooks(void) {
    YTKACEEnsureActionCellReuseHook();
    YTKACEInstallInstanceHook(@"YTHeaderContentComboView", @"updateCollectionViewContentInset",
                              (IMP)YTKACEComboViewContentInset, &OriginalComboViewContentInset);
    YTKACEInstallInstanceHook(@"YTHeaderContentComboViewController", @"updateCollectionViewInsetsIfNeeded",
                              (IMP)YTKACEComboInsets, &OriginalComboInsets);
    YTKACEInstallInstanceHook(@"UICollectionView", @"setContentOffset:",
                              (IMP)YTKACEFeedJumpSetOffset, &OriginalFeedJumpSetOffset);
    YTKACEInstallInstanceHook(@"YTWatchNextResultsViewController", @"filteredSectionsFromArray:",
                              (IMP)YTKACEWatchNextFilteredSections, &OriginalWatchNextFilteredSections);
    YTKACEInstallInstanceHook(@"YTWatchNextResultsViewController", @"addSectionsFromArray:",
                              (IMP)YTKACEWatchNextAddSections, &OriginalWatchNextAddSections);
    YTKACEInstallSearchControls();
    YTKACEInstallInstanceHook(@"YTInnerTubeCollectionViewController", @"scrollViewDidScroll:",
        (IMP)YTKACEFeedScrollViewDidScroll, &OriginalFeedScrollViewDidScroll);
    YTKACEInstallInstanceHook(
        @"YTAppCollectionViewController",
        @"setupSectionListWithModel:isLoadingMore:isRefreshingFromContinuation:"
         "shouldPreserveHeaderOnRefresh:",
        (IMP)YTKACESetupSectionList, &OriginalSetupSectionList);
    __unused NSArray<NSNumber *> *actionHooks = @[
        @(YTKACEInstallInstanceHook(@"YTISlimVideoScrollableActionBarRenderer",
                                    @"actionButtonsArray",
                                    (IMP)YTKACEScrollableActionButtonsArray,
                                    &OriginalScrollableActionButtonsArray)),
        @(YTKACEInstallInstanceHook(@"YTISlimVideoScrollableActionBarRenderer",
                                    @"actionBarButtonsArray",
                                    (IMP)YTKACEScrollableActionBarButtonsArray,
                                    &OriginalScrollableActionBarButtonsArray)),
        @(YTKACEInstallInstanceHook(@"YTISlimVideoScrollableActionBarRenderer",
                                    @"buttonsArray",
                                    (IMP)YTKACEScrollableButtonsArray,
                                    &OriginalScrollableButtonsArray)),
        @(YTKACEInstallInstanceHook(@"YTISlimVideoScrollableActionBarRenderer",
                                    @"actionsArray",
                                    (IMP)YTKACEScrollableActionsArray,
                                    &OriginalScrollableActionsArray)),
        @(YTKACEInstallInstanceHook(@"YTISlimVideoActionBarRenderer",
                                    @"actionButtonsArray",
                                    (IMP)YTKACEActionButtonsArray,
                                    &OriginalActionButtonsArray)),
        @(YTKACEInstallInstanceHook(@"YTISlimVideoActionBarRenderer",
                                    @"actionBarButtonsArray",
                                    (IMP)YTKACEActionBarButtonsArray,
                                    &OriginalActionBarButtonsArray)),
        @(YTKACEInstallInstanceHook(@"YTISlimVideoActionBarRenderer",
                                    @"buttonsArray",
                                    (IMP)YTKACEButtonsArray,
                                    &OriginalButtonsArray)),
        @(YTKACEInstallInstanceHook(@"YTISlimVideoActionBarRenderer",
                                    @"actionsArray",
                                    (IMP)YTKACEActionsArray,
                                    &OriginalActionsArray))
    ];
    YTKACEInstallInstanceHook(@"YTSlimVideoDetailsActionView",
                              @"didMoveToWindow",
                              (IMP)YTKACEActionViewDidMove,
                              &OriginalActionViewDidMove);
    YTKACEEnsureStructuralActionHook();
    YTKACEEnsureActionCellControllerHooks();
    YTKACEEnsureActionCollectionLayoutHook();
    YTKACERetryMissingActionHooks(0);
    YTKACEInstallInstanceHook(@"YTSlimVideoScrollableDetailsActionsView",
                              @"didMoveToWindow",
                              (IMP)YTKACEActionsViewDidMove,
                              &OriginalActionsViewDidMove);
    YTKACEInstallInstanceHook(@"YTSlimVideoScrollableActionBarCell",
                              @"didMoveToWindow",
                              (IMP)YTKACEActionCellDidMove,
                              &OriginalActionCellDidMove);
    YTKACEInstallInstanceHook(@"_ASDisplayView",
                              @"didMoveToWindow",
                              (IMP)YTKACEDisplayViewDidMove,
                              &OriginalDisplayViewDidMove);
    YTKACEInstallInstanceHook(@"_ASDisplayView",
                              @"setAccessibilityIdentifier:",
                              (IMP)YTKACEDisplayViewSetIdentifier,
                              &OriginalDisplayViewSetIdentifier);
    YTKACEInstallInstanceHook(@"YTInnerTubeCollectionViewController",
                              @"addSectionsFromArray:",
                              (IMP)YTKACEAddSections,
                              &OriginalAddSections);
    YTKACEInstallInstanceHook(@"YTInnerTubeCollectionViewController",
                              @"sectionControllersForSectionRenderers:reloadingSectionControllerByRenderer:",
                              (IMP)YTKACESectionControllers,
                              &OriginalSectionControllers);
    YTKACEInstallInstanceHook(@"YTVariableHeightHeaderViewController",
                              @"totalHeaderHeightWithParentHeight:headerHeight:subheaderHeight:",
                              (IMP)YTKACETotalHeaderHeight, &OriginalTotalHeaderHeight);
    YTKACEInstallInstanceHook(@"YTHeaderContentComboViewController", @"activeSubheaderViewFromProvider",
                              (IMP)YTKACEActiveSubheaderView, &OriginalActiveSubheaderView);
    YTKACEInstallInstanceHook(@"YTHeaderContentComboView",
                              @"enableSubheaderBarWithView:",
                              (IMP)YTKACEEnableSubheaderBar,
                              &OriginalEnableSubheaderBar);
    YTKACEInstallInstanceHook(@"YTFeedFilterChipBarController",
                              @"updateWithCollectionViewController:feedFilterChipBarHost:feedFilterChipBarRenderer:browseIdentifier:sectionList:",
                              (IMP)YTKACEChipBarUpdate,
                              &OriginalChipBarUpdate);
    YTKACEInstallInstanceHook(@"YTFeedFilterChipBarControllerImpl",
                              @"updateWithCollectionViewController:feedFilterChipBarHost:feedFilterChipBarRenderer:browseIdentifier:sectionList:",
                              (IMP)YTKACEChipBarImplUpdate,
                              &OriginalChipBarImplUpdate);
    YTKACEInstallInstanceHook(@"YTChipCloudCell",
                              @"setEntry:",
                              (IMP)YTKACEChipCloudSetEntry,
                              &OriginalChipCloudSetEntry);
    YTKACEInstallInstanceHook(@"YTMySubsFilterHeaderViewController",
                              @"loadChipFilterFromModel:",
                              (IMP)YTKACESubsChipFilter,
                              &OriginalSubsChipFilter);
    YTKACEInstallInstanceHook(@"YTChipCloudCell",
                              @"layoutSubviews",
                              (IMP)YTKACEChipCloudLayout,
                              &OriginalChipCloudLayout);
    YTKACEInstallInstanceHook(@"YTChipCloudCell",
                              @"framesForChipViewsWithWidth:",
                              (IMP)YTKACEChipViewFrames,
                              &OriginalChipViewFrames);
    YTKACEInstallInstanceHook(@"YTHeaderContentComboView",
                              @"setMaximumSubheaderHeight:",
                              (IMP)YTKACEMaximumSubheaderHeight,
                              &OriginalMaximumSubheaderHeight);
    YTKACEInstallInstanceHook(@"YTHeaderContentComboView",
                              @"maximumSubheaderHeight",
                              (IMP)YTKACEMaximumSubheaderHeightGetter,
                              &OriginalMaximumSubheaderHeightGetter);
    YTKACEInstallInstanceHook(@"YTHeaderContentComboView",
                              @"subheaderDefaultHeight",
                              (IMP)YTKACESubheaderDefaultHeight,
                              &OriginalSubheaderDefaultHeight);
    YTKACEInstallInstanceHook(@"YTHeaderContentComboView",
                              @"setHeaderHeight:subheaderHeight:topOffset:animated:",
                              (IMP)YTKACESetHeaderHeights,
                              &OriginalSetHeaderHeights);
    YTKACEInstallInstanceHook(@"YTHeaderContentComboView",
                              @"shouldHideSubHeader",
                              (IMP)YTKACEShouldHideSubheader,
                              &OriginalShouldHideSubheader);
    YTKACEInstallInstanceHook(@"YTSearchView", @"layoutSubviews",
                              (IMP)YTKACESearchViewLayout, &OriginalSearchViewLayout);
    YTKACEInstallInstanceHook(@"YTSearchBarView", @"layoutSubviews",
                              (IMP)YTKACESearchBarLayout, &OriginalSearchBarLayout);
    YTKACEInstallInstanceHook(@"YTMySubsFilterHeaderViewController", @"loadElementRenderer:",
                              (IMP)YTKACESubsLoadElement, &OriginalSubsLoadElement);
    YTKACEInstallInstanceHook(@"YTBrowseViewController", @"viewDidAppear:",
                              (IMP)SubsBrowseAppeared, &originalSubsBrowseAppeared);
    [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidBecomeActiveNotification
        object:nil queue:NSOperationQueue.mainQueue usingBlock:^(__unused NSNotification *note) {
            SubsScheduleCheck();
        }];
    YTKACEInstallInstanceHook(@"YTMySubsFilterHeaderView", @"sizeThatFits:",
                              (IMP)YTKACESubsHeaderSize, &OriginalSubsHeaderSize);
    YTKACEInstallInstanceHook(@"YTMySubsFilterHeaderView", @"didMoveToWindow",
                              (IMP)YTKACESubsHeaderMoved, &OriginalSubsHeaderMoved);
    YTKACEInstallInstanceHook(@"YTMySubsFilterHeaderView", @"layoutSubviews",
                              (IMP)YTKACESubsHeaderLayout, &OriginalSubsHeaderLayout);
    YTKACEInstallInstanceHook(@"YTMySubsFilterHeaderView", @"hideView:",
                              (IMP)YTKACESubsHideView, &OriginalSubsHideView);
    YTKACEInstallInstanceHook(@"YTParentChildView", @"layoutSubviews",
                              (IMP)YTKACEParentChildLayout, &OriginalParentChildLayout);
    YTKACEInstallInstanceHook(@"YTMySubsFilterHeaderView",
                              @"setChipFilterView:",
                              (IMP)YTKACESubsSetChipFilterView,
                              &OriginalSubsSetChipFilterView);
    YTKACEInstallInstanceHook(@"YTPaidContentOverlayView",
                              @"layoutSubviews",
                              (IMP)YTKACEPaidContentLayout,
                              &OriginalPaidContentLayout);
    YTKACEInstallInstanceHook(@"YTPaidContentViewController",
                              @"viewDidAppear:",
                              (IMP)YTKACEPaidContentDidAppear,
                              &OriginalPaidContentDidAppear);
    YTKACEInstallInstanceHook(@"YTPaidContentController",
                              @"playbackDidStart",
                              (IMP)YTKACEPaidContentPlaybackStarted,
                              &OriginalPaidContentPlaybackStarted);
    YTKACEInstallInstanceHook(@"YTPaidContentController",
                              @"setPaidContentWithPlayerData:",
                              (IMP)YTKACESetPaidContentPlayerData,
                              &OriginalSetPaidContentPlayerData);
    YTKACEInstallInstanceHook(@"YTPaidContentViewController",
                              @"setPaidContentRenderer:",
                              (IMP)YTKACESetPaidContentRenderer,
                              &OriginalSetPaidContentRenderer);
    YTKACEInstallInstanceHook(@"YTIPlayerResponse",
                              @"hasPaidContentOverlay",
                              (IMP)YTKACEHasPaidContentOverlay,
                              &OriginalHasPaidContentOverlay);
    YTKACEInstallInstanceHook(@"YTIPlayerResponse",
                              @"paidContentOverlay",
                              (IMP)YTKACEPaidContentOverlay,
                              &OriginalPaidContentOverlay);
    YTKACEInstallInstanceHook(@"YTMainAppVideoPlayerOverlayViewController",
                              @"setPaidContentWithPlayerData:",
                              (IMP)YTKACEOverlayPaidContentPlayerData,
                              &OriginalOverlayPaidContentPlayerData);
    YTKACEInstallInstanceHook(@"YTInlineMutedPlaybackPlayerOverlayViewController",
                              @"setPaidContentWithPlayerData:",
                              (IMP)YTKACEInlinePaidContentPlayerData,
                              &OriginalInlinePaidContentPlayerData);
    YTKACEInstallInstanceHook(@"YTMainAppVideoPlayerOverlayViewController",
                              @"playerOverlayProvider:didInsertPlayerOverlay:",
                              (IMP)YTKACEDidInsertPlayerOverlay,
                              &OriginalDidInsertPlayerOverlay);
}
