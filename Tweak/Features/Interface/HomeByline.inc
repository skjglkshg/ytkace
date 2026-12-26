// Only the displayed attributed string belongs to us. Never edit the model,
// numberOfLines, badge attributes, channel links or the video title.
@interface YTKACEHomeByline : NSObject
@property(nonatomic, weak) id target;
@property(nonatomic, copy) NSAttributedString *original, *shortened;
@property(nonatomic) CGFloat cardWidth;
@property(nonatomic, weak) UICollectionView *feed;
@property(nonatomic) NSUInteger writes;
@end
@implementation YTKACEHomeByline
@end
static char homeBylineKey;
static NSHashTable<UICollectionViewCell *> *shortenedHomeCells;

static void SetHomeByline(id node, NSAttributedString *text) {
    [UIView performWithoutAnimation:^{
        ((void (*)(id, SEL, id))objc_msgSend)(node, @selector(setAttributedText:), text);
    }];
}

static BOOL RestoreHomeByline(UICollectionViewCell *cell) {
    YTKACEHomeByline *saved = objc_getAssociatedObject(cell, &homeBylineKey);
    if (!saved) return NO;
    objc_setAssociatedObject(cell, &homeBylineKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [shortenedHomeCells removeObject:cell];
    id node = saved.target;
    NSAttributedString *current = YTKACEElementsValue(node, @"attributedText");
    if (![current isKindOfClass:NSAttributedString.class] ||
        ![current isEqualToAttributedString:saved.shortened]) return NO;
    SetHomeByline(node, saved.original);
    return YES;
}

// Work backwards from the count/time pair. A space or digit inside a
// channel name cannot by itself separate it from the metadata. Keep
// separators, verified badges, view glyphs and their attachment runs.
static NSRange HomeBylineSuffix(NSString *string) {
    static NSRegularExpression *pattern;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSString *separator = @"[\\s\\u200B\\u200E\\u200F\\u2060\\u00B7\\u2022\\uFFFC\\uE000-\\uF8FF▷▶▸✓✔・\\uFE0E\\uFE0F]+";
        NSString *count = @"(?:[0-9][0-9.,]*\\s*[万億千KMB]?(?:\\s*(?:回視聴|回再生|views?))?|No views)";
        NSString *age = @"(?:[0-9]+\\s*(?:秒|分|時間|日|週間?|か月|ヶ月|カ月|月|年)\\s*前|[0-9]+\\s*(?:seconds?|minutes?|hours?|days?|weeks?|months?|years?)\\s+ago)";
        NSString *format = [NSString stringWithFormat:@"%@%@%@%@[\\s\\u200E\\u200F]*$", separator, count, separator, age];
        pattern = [NSRegularExpression regularExpressionWithPattern:format
            options:NSRegularExpressionCaseInsensitive error:NULL];
    });
    if (!pattern || string.length > 512 ||
        [string rangeOfCharacterFromSet:NSCharacterSet.newlineCharacterSet].location != NSNotFound)
        return NSMakeRange(NSNotFound, 0);
    return [pattern rangeOfFirstMatchInString:string options:0 range:NSMakeRange(0, string.length)];
}

static NSAttributedString *FitHomeByline(NSAttributedString *text, CGFloat width) {
    NSRange tail = HomeBylineSuffix(text.string);
    if (tail.location == NSNotFound || tail.location < 2 || NSMaxRange(tail) != text.length) return nil;
    // A variation selector at the end of a name belongs to its emoji,
    // even when the following view icon uses a variation selector too.
    NSRange cluster = [text.string rangeOfComposedCharacterSequenceAtIndex:tail.location];
    if (cluster.location < tail.location) {
        tail.location = NSMaxRange(cluster);
        tail.length = text.length - tail.location;
    }
    CGFloat limit = width - 2;
    // Texture attachments can report zero advance to NSString drawing.
    for (NSUInteger i = tail.location; i < text.length; ++i) {
        if ([text.string characterAtIndex:i] != 0xFFFC) continue;
        if ([text attributedSubstringFromRange:NSMakeRange(i, 1)].size.width < 1) limit -= 14;
    }
    if (!(limit > 0 && text.size.width > limit)) return nil;

    NSString *name = [text.string substringToIndex:tail.location];
    NSMutableArray<NSNumber *> *ends = [NSMutableArray array];
    for (NSUInteger i = 0; i < name.length;) {
        i = NSMaxRange([name rangeOfComposedCharacterSequenceAtIndex:i]);
        if (i < name.length && ![NSCharacterSet.whitespaceCharacterSet characterIsMember:[name characterAtIndex:i-1]])
            [ends addObject:@(i)];
    }
    NSAttributedString *suffix = [text attributedSubstringFromRange:tail];
    NSMutableAttributedString *candidate = [NSMutableAttributedString new];
    NSUInteger low = 0, high = ends.count;
    NSAttributedString *best = nil;
    while (low < high) {
        NSUInteger mid = low + (high-low)/2;
        NSUInteger end = ends[mid].unsignedIntegerValue;
        [candidate setAttributedString:[text attributedSubstringFromRange:NSMakeRange(0, end)]];
        [candidate replaceCharactersInRange:NSMakeRange(end, 0) withString:@"…"];
        [candidate appendAttributedString:suffix];
        if (candidate.size.width <= limit) {
            best = [candidate copy];
            low = mid+1;
        } else high = mid;
    }
    // Preserve the complete original if even one grapheme plus the
    // untouched suffix cannot fit at the user's font size.
    return best;
}

static BOOL ShortenHomeByline(UICollectionViewCell *cell, UICollectionView *feed, CALayer *layer, CGRect box, CGFloat bottom) {
    if (!home_thumbnail::bylineBox(cell.bounds.size.width, box.origin.x, box.origin.y-bottom,
                                   box.size.width, box.size.height)) return NO;
    id node = [layer.delegate isKindOfClass:UILabel.class] ? (id)layer.delegate : HomeThumbNode(layer);
    if (![node respondsToSelector:@selector(setAttributedText:)]) return NO;
    NSAttributedString *text = YTKACEElementsValue(node, @"attributedText");
    if (![text isKindOfClass:NSAttributedString.class] || !text.length) return NO;
    YTKACEHomeByline *saved = objc_getAssociatedObject(cell, &homeBylineKey);
    if (saved.target == node && [text.string isEqualToString:saved.shortened.string]) return NO;
    NSUInteger retries = saved.target == node && [text.string isEqualToString:saved.original.string] ? saved.writes : 0;
    if (retries >= 2) return NO; // a renderer reasserting the original must not trigger an endless relayout
    UIFont *font = [text attribute:NSFontAttributeName atIndex:0 effectiveRange:NULL];
    if ([font isKindOfClass:UIFont.class] && (font.pointSize >= 15 || box.size.height < 1.4 * font.lineHeight)) return NO;
    if (HomeThumbExcluded(node, layer, cell.contentView.layer)) return NO;
    NSAttributedString *fit = FitHomeByline(text, layer.bounds.size.width);
    if (!fit) return NO;
    if (saved) RestoreHomeByline(cell);
    saved = [YTKACEHomeByline new];
    saved.target = node;
    saved.feed = feed;
    saved.writes = retries + 1;
    saved.original = text;
    saved.shortened = fit;
    saved.cardWidth = cell.bounds.size.width;
    objc_setAssociatedObject(cell, &homeBylineKey, saved, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (!shortenedHomeCells) shortenedHomeCells = [NSHashTable weakObjectsHashTable];
    [shortenedHomeCells addObject:cell];
    SetHomeByline(node, fit);
    // The font and contrast hooks may normalize the attributed text.
    // Restore only while the node still contains our actual result.
    NSAttributedString *shown = YTKACEElementsValue(node, @"attributedText");
    if ([shown isKindOfClass:NSAttributedString.class] && [shown.string isEqualToString:fit.string])
        saved.shortened = shown;
    if (YTKACEDebugLogsEnabled())
        YTKACEDebugLog(@"home-byline", @"fit width=%.1f before=%.1f after=%.1f", layer.bounds.size.width,
                       text.size.width, fit.size.width);
    return YES;
}
