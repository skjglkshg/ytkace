#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#include <atomic>
#include "CommentGIFGeometry.hpp"
#import "../Downloads/DownloadLog.h"
#include "RowMotion.inc"
#import <objc/message.h>
#import <objc/runtime.h>
#import "../../YTKACE.h"
#import "../../Runtime/Hooking.h"
#import "../../Runtime/Preferences.h"

NSString * const YTKACECommentGIFsHiddenKey = @"YTKACE.Preference.Overlay.CommentGIFsHidden";

// ASDimension and ASEdgeInsets from Texture.
typedef struct { NSInteger unit; CGFloat value; } YTKACEDimension;
typedef struct { YTKACEDimension top, left, bottom, right; } YTKACEDimensionInsets;
static const NSInteger YTKACEDimensionPoints = 1;

#import "../Downloads/DownloadLog.h"

static IMP YTKACEOrigImageSetElement, OriginalGIFEnter;
static char gifStateKey, gifCollapsedKey, gifHintKey;
static IMP originalGIFIdentifier;
static std::atomic<unsigned> activeGIFs{0};
static NSHashTable *gifImages;

@interface YTKACEGIFLayout : NSObject
@property(nonatomic, strong) NSMapTable<id, NSMutableDictionary *> *saved;
@property(nonatomic) BOOL wasHidden;
@property(nonatomic) BOOL queued;
@property(atomic) BOOL measuredEarly;
@property(nonatomic) NSUInteger passes;
@property(nonatomic) CGFloat gap;
@end
@implementation YTKACEGIFLayout
- (instancetype)init {
    self = [super init];
    if (self) activeGIFs.fetch_add(1, std::memory_order_relaxed);
    return self;
}
- (void)dealloc {
    activeGIFs.fetch_sub(1, std::memory_order_relaxed);
}
@end

@interface YTKACEGIFMarker : NSObject
@property(atomic, weak) YTKACEGIFLayout *owner;
@end
@implementation YTKACEGIFMarker
@end

static id GIFRead(id node, NSString *name) {
    SEL sel = NSSelectorFromString(name);
    if (![node respondsToSelector:sel]) return nil;
    return ((id (*)(id, SEL))objc_msgSend)(node, sel);
}

// An immutable binding marker is published before the original element
// setter can trigger Texture measurement. No UIKit access in that path.
@interface YTKACEGIFHint : NSObject
@property(atomic) BOOL measured;
@end
@implementation YTKACEGIFHint
@end

static BOOL GIFIdentifier(id value) {
    return [value isKindOfClass:NSString.class] &&
        comment_gif::attachmentID([(NSString *)value UTF8String] ?: "");
}
static id GIFObjectField(id obj, NSString *key) {
    if (!obj) return nil;
    if ([obj isKindOfClass:NSDictionary.class]) return [(NSDictionary *)obj objectForKey:key];
    SEL sel = NSSelectorFromString(key);
    Method m = class_getInstanceMethod(object_getClass(obj), sel);
    if (!m || method_getNumberOfArguments(m) != 2 || method_getTypeEncoding(m)[0] != '@') return nil;
    return GIFRead(obj, key);
}
static BOOL GIFModelAttachment(id element) {
    if (GIFIdentifier(GIFObjectField(element, @"accessibilityIdentifier"))) return YES;
    for (NSString *key in @[@"accessibility", @"accessibilityData", @"properties"]) {
        id info = GIFObjectField(element, key);
        if (GIFIdentifier(GIFObjectField(info, @"identifier")) ||
            GIFIdentifier(GIFObjectField(info, @"accessibilityIdentifier"))) return YES;
    }
    return NO;
}
static void HintGIF(id image, NSString *source) {
    if (objc_getAssociatedObject(image, &gifHintKey)) return;
    objc_setAssociatedObject(image, &gifHintKey, [YTKACEGIFHint new], OBJC_ASSOCIATION_RETAIN);
    YTKACEDebugLog(@"comment-gif", @"identified source=%@ main=%d", source, NSThread.isMainThread);
}
static BOOL IsCommentImage(id node) {
    return GIFIdentifier(GIFRead(node, @"accessibilityIdentifier")) ||
        objc_getAssociatedObject(node, &gifHintKey) != nil;
}
static void PrepareGIF(id image);
static void SetGIFIdentifier(id node, SEL cmd, id value) {
    if (GIFIdentifier(value) && YTKACEFeatureEnabled(YTKACECommentGIFsHiddenKey)) {
        HintGIF(node, @"identifier");
    } else if (!GIFIdentifier(value)) {
        objc_setAssociatedObject(node, &gifHintKey, nil, OBJC_ASSOCIATION_RETAIN);
    }
    ((void (*)(id, SEL, id))originalGIFIdentifier)(node, cmd, value);
    if (GIFIdentifier(value)) {
        __weak id weakNode = node;
        YTKACEGIFHint *hint = objc_getAssociatedObject(node, &gifHintKey);
        if (hint) dispatch_async(dispatch_get_main_queue(), ^{
            id current = weakNode;
            if (current && objc_getAssociatedObject(current, &gifHintKey) == hint &&
                YTKACEFeatureEnabled(YTKACECommentGIFsHiddenKey) && GIFRead(current, @"supernode"))
                PrepareGIF(current);
        });
    }
}

// Texture may impose an exact height even after the style changed.
// The measure hook can run off the main thread. Never inspect UIKit there.
extern "C" BOOL YTKACEIsCollapsedGIFNode(id node, CGFloat minimum, CGFloat maximum) {
    BOOL slot = comment_gif::initialSlot(minimum, maximum);
    // Texture can pass an unconstrained maximum even for a 128pt slot.
    // Only accept this case on the explicitly identified attachment.
    static Class imageNode = NSClassFromString(@"ELMImageNode");
    if (!slot && minimum <= 130 && maximum >= 126 && [node isKindOfClass:imageNode]) {
        YTKACEGIFHint *imageHint = objc_getAssociatedObject(node, &gifHintKey);
        if (imageHint && YTKACEFeatureEnabled(YTKACECommentGIFsHiddenKey)) {
            imageHint.measured = YES;
            return YES;
        }
    }
    if (!slot && !activeGIFs.load(std::memory_order_relaxed)) return NO;
    YTKACEGIFMarker *marker = objc_getAssociatedObject(node, &gifCollapsedKey);
    YTKACEGIFLayout *marked = marker.owner;
    if (marked) {
        if (comment_gif::initialSlot(minimum, maximum)) marked.measuredEarly = YES;
        return YES;
    }
    if (!slot || !YTKACEFeatureEnabled(YTKACECommentGIFsHiddenKey)) return NO;
    YTKACEGIFHint *hint = objc_getAssociatedObject(node, &gifHintKey);
    if (hint) { hint.measured = YES; return YES; }
    // Texture can measure both wrappers before didEnterHierarchy. Read
    // only the node tree, never load a view or change style in a measure.
    Class cell = NSClassFromString(@"ASCellNode");
    for (int depth = 0; depth < 5; ++depth) {
        if ([node isKindOfClass:cell]) break;
        NSArray *children = GIFRead(node, @"subnodes");
        if (![children isKindOfClass:NSArray.class] || children.count != 1) break;
        node = children.firstObject;
        hint = objc_getAssociatedObject(node, &gifHintKey);
        if (hint) { hint.measured = YES; return YES; }
        marker = objc_getAssociatedObject(node, &gifCollapsedKey);
        YTKACEGIFLayout *owner = marker.owner;
        if (owner) {
            owner.measuredEarly = YES;
            return YES;
        }
    }
    return NO;
}

static void CollapseGIFNode(id node, YTKACEGIFLayout *state, BOOL image) {
    id style = GIFRead(node, @"style");
    if (!style) return;
    NSMutableDictionary *old = [state.saved objectForKey:node];
    if (!old) {
        old = [NSMutableDictionary dictionary];
        [state.saved setObject:old forKey:node];
        YTKACEGIFMarker *marker = [YTKACEGIFMarker new];
        marker.owner = state;
        objc_setAssociatedObject(node, &gifCollapsedKey, marker, OBJC_ASSOCIATION_RETAIN);
    }
    YTKACEDimension zero = {YTKACEDimensionPoints, 0};
    YTKACEDimensionInsets none = {zero, zero, zero, zero};
    for (NSString *key in @[@"minHeight", @"maxHeight", @"height", @"margin", @"padding", @"width"]) {
        if (!image && [key isEqualToString:@"width"]) continue;
        if (![style respondsToSelector:NSSelectorFromString(key)]) continue;
        @try {
            NSValue *value = [style valueForKey:key];
            if (![value isKindOfClass:NSValue.class] || value.objCType[0] != '{') continue;
            BOOL inset = [key isEqualToString:@"margin"] || [key isEqualToString:@"padding"];
            NSUInteger bytes = 0;
            NSGetSizeAndAlignment(value.objCType, &bytes, NULL);
            if (bytes != (inset ? sizeof(none) : sizeof(zero))) continue;
            NSValue *target = [NSValue valueWithBytes:inset ? (const void *)&none : (const void *)&zero
                                           objCType:value.objCType];
            if ([value isEqual:target]) continue;
            if (!old[key]) old[key] = value;
            [style setValue:target forKey:key];
        } @catch (__unused NSException *ignored) {}
    }
}

static void RestoreGIF(id image) {
    YTKACEGIFLayout *state = objc_getAssociatedObject(image, &gifStateKey);
    if (objc_getAssociatedObject(image, &gifHintKey))
        objc_setAssociatedObject(image, &gifHintKey, nil, OBJC_ASSOCIATION_RETAIN);
    if (!state) return;
    objc_setAssociatedObject(image, &gifStateKey, nil, OBJC_ASSOCIATION_RETAIN);
    for (id node in state.saved) {
        YTKACEGIFMarker *marker = objc_getAssociatedObject(node, &gifCollapsedKey);
        if (marker.owner != state) continue;
        objc_setAssociatedObject(node, &gifCollapsedKey, nil, OBJC_ASSOCIATION_RETAIN);
        id style = GIFRead(node, @"style");
        NSDictionary *old = [state.saved objectForKey:node];
        for (NSString *key in old) {
            @try { [style setValue:old[key] forKey:key]; }
            @catch (__unused NSException *ignored) {}
        }
    }
    if ([image respondsToSelector:@selector(setHidden:)]) [image setHidden:state.wasHidden];
}

static CGFloat GIFHeight(id node) {
    if (![node respondsToSelector:@selector(bounds)]) return 0;
    return CGRectGetHeight(((CGRect (*)(id, SEL))objc_msgSend)(node, @selector(bounds)));
}

// Only follow wrappers dedicated to this attachment. Never remove a row
// containing the text, translation, reaction buttons or the reply connector.
static id MarkGIFWrappers(id image, YTKACEGIFLayout *state, CGFloat &wrapper, NSUInteger &count) {
    Class cellClass = NSClassFromString(@"ASCellNode");
    id child = image;
    if (state) {
        CollapseGIFNode(image, state, YES);
        for (int i = 0; i < 5; ++i) {
            id parent = GIFRead(child, @"supernode");
            if (!parent) break;
            NSArray *children = GIFRead(parent, @"subnodes");
            if (![children isKindOfClass:NSArray.class] ||
                !comment_gif::attachmentOnly([parent isKindOfClass:cellClass], children.count,
                                              children.firstObject == child, GIFHeight(parent))) break;
            wrapper = MAX(wrapper, GIFHeight(parent));
            CollapseGIFNode(parent, state, NO);
            child = parent;
            ++count;
        }
    }
    return child;
}

// Remove only the vertical translation/height animation that matches
// this attachment. Preserve scrolling, fades and the sheet transition.
static unsigned GIFSettleLayer(CALayer *layer, CGFloat gap) {
    unsigned count = 0;
    for (NSString *key in layer.animationKeys) {
        CAAnimation *animation = [layer animationForKey:key];
        if (![animation isKindOfClass:CABasicAnimation.class]) continue;
        CABasicAnimation *basic = (CABasicAnimation *)animation;
        NSValue *from = basic.fromValue;
        if (![from isKindOfClass:NSValue.class]) continue;
        CGFloat delta = 0;
        if ([basic.keyPath isEqualToString:@"position"] && !strcmp(from.objCType, @encode(CGPoint)))
            delta = from.CGPointValue.y - (basic.additive ? 0 : layer.position.y);
        else if ([basic.keyPath isEqualToString:@"bounds"] && !strcmp(from.objCType, @encode(CGRect)))
            delta = from.CGRectValue.size.height - (basic.additive ? 0 : layer.bounds.size.height);
        else if ([basic.keyPath isEqualToString:@"bounds.size"] && !strcmp(from.objCType, @encode(CGSize)))
            delta = from.CGSizeValue.height - (basic.additive ? 0 : layer.bounds.size.height);
        else if ([basic.keyPath isEqualToString:@"position.y"] && [from isKindOfClass:NSNumber.class])
            delta = [(NSNumber *)from doubleValue] - (basic.additive ? 0 : layer.position.y);
        if (gap > 0 && count == 0 && YTKACEDebugLogsEnabled() && (RowGeometryAnimation(basic, YES) || RowGeometryAnimation(basic, NO)))
            YTKACEDebugLog(@"gif-motion", @"property=%@ additive=%d delta=%.1f gap=%.1f", basic.keyPath, basic.additive, delta, gap);
        if (comment_gif::closeGap(delta, gap)) { [layer removeAnimationForKey:key]; ++count; }
    }
    return count;
}

static void GIFSettleRow(UIView *view, CGFloat gap, NSString *stage) {
    if (!view.window || (gap <= 0 && !YTKACEDebugLogsEnabled())) return;
    UIView *row = view;
    while (row.superview && ![row isKindOfClass:UICollectionViewCell.class] &&
           ![row.superview isKindOfClass:UIScrollView.class]) row = row.superview;
    if (![row isKindOfClass:UICollectionViewCell.class]) row = view;
    CALayer *presentation = row.layer.presentationLayer;
    CGFloat rendered = presentation ? presentation.bounds.size.height : -1;
    NSMutableArray<CALayer *> *layers = [NSMutableArray arrayWithObject:row.layer];
    unsigned removed = SettleResizedCell(row, gap, @"comment-gif");
    for (NSUInteger i = 0; i < layers.count; ++i) {
        CALayer *layer = layers[i];
        if (i && gap > 0) removed += SettleRowGeometry(layer, gap, YES, @"comment-gif");
        removed += GIFSettleLayer(layer, gap);
        for (CALayer *child in layer.sublayers) {
            if (layers.count >= 64) break;
            [layers addObject:child];
        }
    }
    YTKACEDebugLog(@"comment-gif", @"%@ gap=%.1f actual=%.1f rendered=%.1f y=%.1f renderedY=%.1f removed=%u",
        stage, gap, row.bounds.size.height, rendered, row.frame.origin.y,
        presentation ? presentation.frame.origin.y : -1., removed);
}

static void MeasureGIFRow(id image, YTKACEGIFLayout *state) {
    Class cellClass = NSClassFromString(@"ASCellNode");
    CGFloat wrapper = 0;
    NSUInteger count = 0;
    id child = MarkGIFWrappers(image, state, wrapper, count);
    id cell = nil;
    SEL invalidate = NSSelectorFromString(@"invalidateCalculatedLayout");
    id node = image;
    for (int i = 0; node && i < 32; ++i, node = GIFRead(node, @"supernode")) {
        if ([node respondsToSelector:invalidate]) ((void (*)(id, SEL))objc_msgSend)(node, invalidate);
        if ([node respondsToSelector:@selector(setNeedsLayout)]) [node setNeedsLayout];
        if ([node isKindOfClass:cellClass]) { cell = node; break; }
    }
    SEL loaded = NSSelectorFromString(@"isNodeLoaded");
    if (![cell respondsToSelector:loaded] || !((BOOL (*)(id, SEL))objc_msgSend)(cell, loaded)) {
        YTKACEDebugLog(@"comment-gif", @"pending cell=%d wrappers=%lu", cell != nil, (unsigned long)count);
        return;
    }
    UIView *v = GIFRead(cell, @"view");
    if (![v isKindOfClass:UIView.class]) return;
    CGFloat before = GIFHeight(cell);
    if (state) {
        state.passes += 1;
        YTKACEDebugLog(@"comment-gif", @"pass=%lu early=%d wrappers=%lu initialBox=%.1f row=%.1f",
            (unsigned long)state.passes, state.measuredEarly, (unsigned long)count, wrapper, before);
        if (count && wrapper == 0 && GIFHeight(image) == 0 && state.passes > 1) {
            if (state.gap > 0) GIFSettleRow(v, state.gap, @"rebind");
            return;
        }
    }
    SEL resize = NSSelectorFromString(@"nodeDidInvalidateSize:");
    for (UIView *p = v.superview; p; p = p.superview) {
        if (![p isKindOfClass:UICollectionView.class]) continue;
        if ([p respondsToSelector:resize]) ((void (*)(id, SEL, id))objc_msgSend)(p, resize, cell);
        else [[(UICollectionView *)p collectionViewLayout] invalidateLayout];
        break;
    }
    if (!state) return;
    __weak id weakImage = image, weakCell = cell, weakWrapper = child;
    if (state.passes == 1) {
        __weak UIView *weakView = v;
        CGFloat gap = MAX(state.gap, wrapper);
        if (gap > 0 || YTKACEDebugLogsEnabled()) {
            GIFSettleRow(v, gap, @"layout");
            dispatch_async(dispatch_get_main_queue(), ^{
                id current = weakImage;
                if (current && weakView && objc_getAssociatedObject(current, &gifStateKey) == state &&
                    [GIFRead(weakCell, @"view") isEqual:weakView])
                    GIFSettleRow(weakView, gap, @"display");
            });
        }
    }
    if (!YTKACEDebugLogsEnabled()) return;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 300 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        id current = weakImage;
        if (!current || !weakCell || objc_getAssociatedObject(current, &gifStateKey) != state) return;
        YTKACEDebugLog(@"comment-gif", @"wrappers=%lu box=%.1f->%.1f image=%.1f row=%.1f->%.1f",
            (unsigned long)count, wrapper, GIFHeight(weakWrapper), GIFHeight(current), before, GIFHeight(weakCell));
    });
}

static void PrepareGIF(id image) {
    YTKACEGIFLayout *state = objc_getAssociatedObject(image, &gifStateKey);
    if (!state) {
        state = [YTKACEGIFLayout new];
        state.saved = [NSMapTable weakToStrongObjectsMapTable];
        state.wasHidden = [image respondsToSelector:@selector(isHidden)] && [image isHidden];
        objc_setAssociatedObject(image, &gifStateKey, state, OBJC_ASSOCIATION_RETAIN);
        if ([image respondsToSelector:@selector(setHidden:)]) [image setHidden:YES];
        CollapseGIFNode(image, state, YES);
    }
    // Tag known single-child parents immediately, before the first frame.
    // Notify the collection later, outside of its own layout callback.
    if (NSThread.isMainThread && !state.passes && GIFRead(image, @"supernode")) {
        CGFloat height = 0;
        NSUInteger count = 0;
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        MarkGIFWrappers(image, state, height, count);
        [CATransaction commit];
        state.gap = MAX(state.gap, height);
        YTKACEDebugLog(@"comment-gif", @"prepare wrappers=%lu box=%.1f queued=%d",
            (unsigned long)count, height, state.queued);
    }
    if (state.queued) return;
    state.queued = YES;
    __weak id weakImage = image;
    dispatch_async(dispatch_get_main_queue(), ^{
        id current = weakImage;
        state.queued = NO;
        if (!current || objc_getAssociatedObject(current, &gifStateKey) != state) return;
        if (!IsCommentImage(current) || !YTKACEFeatureEnabled(YTKACECommentGIFsHiddenKey)) {
            RestoreGIF(current);
            MeasureGIFRow(current, nil);
            return;
        }
        YTKACEGIFHint *hint = objc_getAssociatedObject(current, &gifHintKey);
        if (hint.measured) state.measuredEarly = YES;
        [gifImages addObject:current];
        [UIView performWithoutAnimation:^{
            MeasureGIFRow(current, state);
        }];
    });
}

static void YTKACEImageSetElement(id self, SEL _cmd, id element) {
    BOOL enabled = YTKACEFeatureEnabled(YTKACECommentGIFsHiddenKey);
    BOOL attachment = enabled && GIFModelAttachment(element);
    // Rebinding a known attachment used to restore its 128pt height
    // briefly, dropping the original gap while the row was animating.
    if (!attachment || !IsCommentImage(self)) RestoreGIF(self);
    if (attachment) HintGIF(self, @"model");
    ((void (*)(id, SEL, id))YTKACEOrigImageSetElement)(self, _cmd, element);
    if (!enabled || !IsCommentImage(self)) {
        if (attachment) RestoreGIF(self);
        return;
    }
    HintGIF(self, @"element");
    if (NSThread.isMainThread) PrepareGIF(self);
    else {
        __weak id image = self;
        YTKACEGIFHint *hint = objc_getAssociatedObject(self, &gifHintKey);
        dispatch_async(dispatch_get_main_queue(), ^{
            id current = image;
            if (current && objc_getAssociatedObject(current, &gifHintKey) == hint &&
                YTKACEFeatureEnabled(YTKACECommentGIFsHiddenKey)) PrepareGIF(current);
        });
    }
}

// Some Elements templates publish the attachment identifier only when
// controller properties arrive. This precedes insertion into the window.
extern "C" void YTKACEPrepareCommentImage(id image) {
    if (NSThread.isMainThread && YTKACEFeatureEnabled(YTKACECommentGIFsHiddenKey) &&
        IsCommentImage(image)) PrepareGIF(image);
}

static void GIFEnter(id image, SEL cmd) {
    BOOL known = IsCommentImage(image);
    if (known && YTKACEFeatureEnabled(YTKACECommentGIFsHiddenKey) && NSThread.isMainThread) {
        [UIView performWithoutAnimation:^{
            PrepareGIF(image);
            ((void (*)(id, SEL))OriginalGIFEnter)(image, cmd);
        }];
    } else ((void (*)(id, SEL))OriginalGIFEnter)(image, cmd);
    if (!IsCommentImage(image)) return;
    [gifImages addObject:image];
    if (!known && YTKACEFeatureEnabled(YTKACECommentGIFsHiddenKey)) PrepareGIF(image);
}

void YTKACEInstallCommentGIFHooks(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        Class node = NSClassFromString(@"ELMImageNode");
        Method method = node == Nil ? NULL : class_getInstanceMethod(node, @selector(setElement:));
        // Only the shape this was written for: -(void)setElement:(id).
        if (method == NULL || strcmp(method_getTypeEncoding(method), "v24@0:8@16") != 0) return;
        gifImages = [NSHashTable weakObjectsHashTable];
        Method setter = class_getInstanceMethod(node, NSSelectorFromString(@"setAccessibilityIdentifier:"));
        if (setter && !strcmp(method_getTypeEncoding(setter), "v24@0:8@16"))
            YTKACEInstallInstanceHook(@"ELMImageNode", @"setAccessibilityIdentifier:",
                                      (IMP)SetGIFIdentifier, &originalGIFIdentifier);
        YTKACEInstallInstanceHook(@"ELMImageNode", @"didEnterHierarchy", (IMP)GIFEnter, &OriginalGIFEnter);
        [NSNotificationCenter.defaultCenter addObserverForName:YTKACEPreferencesDidChangeNotification
            object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note) {
                NSString *key = note.userInfo[@"key"];
                if (![key isEqualToString:YTKACECommentGIFsHiddenKey] && ![key isEqualToString:YTKACEMasterEnabledKey]) return;
                for (id image in gifImages.allObjects) {
                    if (!IsCommentImage(image)) continue;
                    if (YTKACEFeatureEnabled(YTKACECommentGIFsHiddenKey)) PrepareGIF(image);
                    else { RestoreGIF(image); MeasureGIFRow(image, nil); }
                }
            }];
        YTKACEInstallInstanceHook(@"ELMImageNode", @"setElement:", (IMP)YTKACEImageSetElement,
                                  &YTKACEOrigImageSetElement);
    });
}
