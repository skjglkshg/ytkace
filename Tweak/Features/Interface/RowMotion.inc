#include "RowMotion.hpp"
// Only inspect cells for a known resize. Never remove animations on the
// collection itself (contentOffset), or cancel opacity and transforms.
static BOOL RowGeometryAnimation(CAAnimation *animation, BOOL position) {
    if ([animation isKindOfClass:CAAnimationGroup.class]) {
        NSArray *parts = ((CAAnimationGroup *)animation).animations;
        if (!parts.count) return NO;
        for (CAAnimation *part in parts)
            if (!RowGeometryAnimation(part, position)) return NO;
        return YES;
    }
    if (![animation isKindOfClass:CAPropertyAnimation.class]) return NO;
    NSString *path = ((CAPropertyAnimation *)animation).keyPath;
    if (position) return [path isEqualToString:@"position"] || [path isEqualToString:@"position.y"];
    return [path isEqualToString:@"bounds"] || [path isEqualToString:@"bounds.size"] ||
           [path isEqualToString:@"bounds.size.height"];
}

static unsigned SettleRowGeometry(CALayer *layer, CGFloat gap, BOOL canShrink, NSString *tag, BOOL compactHome = NO) {
    NSArray<NSString *> *keys = layer.animationKeys;
    if (!keys.count) return 0;
    CALayer *visible = layer.presentationLayer;
    if (!visible) return 0;
    CGFloat dh = visible.bounds.size.height - layer.bounds.size.height;
    CGFloat dy = visible.position.y - layer.position.y;
    BOOL shrink = canShrink && row_motion::matches(dh, gap, false, true);
    BOOL shift = row_motion::matches(dy, gap, true, shrink);
    if (!shift && shrink && compactHome)
        shift = row_motion::combinedHomeShift(dh, dy, gap);
    if ((!shift && !shrink) || fabs(visible.position.x-layer.position.x)>2 ||
        fabs(visible.bounds.size.width-layer.bounds.size.width)>2) return 0;
    unsigned removed = 0;
    for (NSString *key in keys) {
        CAAnimation *a = [layer animationForKey:key];
        if ((shrink && RowGeometryAnimation(a, NO)) || (shift && RowGeometryAnimation(a, YES))) {
            [layer removeAnimationForKey:key];
            ++removed;
        }
    }
    YTKACEDebugLog(tag, @"motion class=%@ dh=%.1f dy=%.1f removed=%u remaining=%@",
                   NSStringFromClass(layer.delegate.class), dh, dy, removed, layer.animationKeys);
    return removed;
}

static unsigned SettleResizedCell(UIView *row, CGFloat gap, NSString *tag, BOOL compactHome = NO) {
    if (!row.window || gap < 8) return 0;
    unsigned result = SettleRowGeometry(row.layer, gap, YES, tag, compactHome);
    if (![row isKindOfClass:UICollectionViewCell.class]) return result;
    // Direct siblings only. Reading visibleCells here can re-enter layout.
    for (UIView *other in row.superview.subviews) {
        if (other == row || ![other isKindOfClass:UICollectionViewCell.class] ||
            other.frame.origin.y < row.frame.origin.y || other.hidden) continue;
        result += SettleRowGeometry(other.layer, gap, NO, tag);
    }
    return result;
}
