#include "WatchPager.hpp"

// Only the horizontal row identified by the watch metadata template.
// Keep the native scroll view, gesture recognizers, buttons and delegate.
static char watchPagesKey, watchTicketKey, watchObserverKey;
static void ScheduleWatchPages(UIView *marker, unsigned attempt = 0);
static BOOL WatchPageID(NSString *identifier) {
    if (![identifier hasSuffix:@"carousel"] && ![identifier hasSuffix:@"teaser"]) return NO;
    NSString *key = [identifier stringByReplacingOccurrencesOfString:@"." withString:@"_"];
    return [key isEqualToString:@"id_elements_video_metadata_carousel"] ||
           [key isEqualToString:@"id_ui_comments_composite_entry_point_teaser"] ||
           [key isEqualToString:@"id_ui_comments_entry_point_teaser"];
}

static BOOL WatchPageSurface(UIView *view) {
    // The scroll node can be nested more deeply than a section controller.
    Class results = NSClassFromString(@"YTWatchNextResultsViewController");
    Class watch = NSClassFromString(@"YTWatchViewController");
    UIResponder *r = view;
    for (unsigned i = 0; r && i < 48; ++i, r = r.nextResponder) {
        if ([r isKindOfClass:results] || [r isKindOfClass:watch]) return YES;
    }
    return NO;
}

static BOOL WatchPageViewport(UIScrollView *view) {
    CGSize size = view.bounds.size;
    CGSize screen = view.window.bounds.size;
    return screen.height > screen.width && size.height >= 64 && size.height <= 144 &&
           fabs(size.width - screen.width) <= 25 && view.contentSize.width > size.width + 100;
}

static UIScrollView *WatchPageScroll(UIView *marker) {
    for (UIView *v = marker; v; v = v.superview) {
        if (![v isKindOfClass:UIScrollView.class]) continue;
        if (WatchPageViewport((UIScrollView *)v)) return (UIScrollView *)v;
        if (v.bounds.size.height > 160) break;
    }
    NSMutableArray<UIView *> *queue = [NSMutableArray arrayWithObject:marker];
    for (NSUInteger i = 0; i < queue.count; ++i) {
        UIView *v = queue[i];
        if ([v isKindOfClass:UIScrollView.class] && WatchPageViewport((UIScrollView *)v))
            return (UIScrollView *)v;
        for (UIView *child in v.subviews) {
            if (queue.count >= 32) break;
            [queue addObject:child];
        }
    }
    return nil;
}

// Plain scroll nodes can wrap all cards in a single content view.
// Reject mixed widths, non-siblings and existing full-width pages.
static NSArray<UIView *> *WatchCardSiblings(UIScrollView *scroll) {
    UIView *container = scroll;
    for (unsigned depth = 0; depth < 4; ++depth) {
        NSMutableArray<UIView *> *cells = [NSMutableArray array];
        UIView *wrapper = nil;
        for (UIView *v in container.subviews) {
            if (v.hidden || v.bounds.size.height < 64 || v.bounds.size.height > 144) continue;
            if (v.bounds.size.width > scroll.bounds.size.width * 1.4) wrapper = v;
            else if (v.bounds.size.width > scroll.bounds.size.width * .70) [cells addObject:v];
        }
        if (cells.count >= 2 && cells.count <= 5) {
            return [cells sortedArrayUsingComparator:^NSComparisonResult(UIView *a, UIView *b) {
                return [@(a.frame.origin.x) compare:@(b.frame.origin.x)];
            }];
        }
        if (!wrapper || cells.count) break;
        container = wrapper;
    }
    return nil;
}

static NSInteger WatchItemCount(UICollectionView *list) {
    NSInteger sections = list.numberOfSections;
    if (sections == 1) return [list numberOfItemsInSection:0];
    if (sections < 2 || sections > 5) return 0;
    for (NSInteger i = 0; i < sections; ++i)
        if ([list numberOfItemsInSection:i] != 1) return 0;
    return sections;
}

static BOOL WatchPagesEnabled() {
    return YTKACEMasterEnabled() && !YTKACEFeatureEnabled(@"YTKACE.Preference.Overlay.CommentsHidden");
}

@class YTKACEWatchPager;
static NSHashTable<YTKACEWatchPager *> *activeWatchPagers;
@interface YTKACEWatchPager : NSObject
@property(nonatomic, weak) UIScrollView *scroll;
@property(nonatomic, weak) UIView *marker;
@property(nonatomic, weak) UIView *wrapper;
@property(nonatomic) CGFloat viewport, width, originalWidth, originalContent, wrapperWidth, left, right, top;
@property(nonatomic) NSInteger count, current;
@property(nonatomic) BOOL paging, writing, observing;
@property(nonatomic, strong) UIView *dots;
@property(nonatomic, strong) NSMapTable<UIView *, NSValue *> *originals;
- (void)layout;
- (void)stop;
@end

@implementation YTKACEWatchPager
- (void)showPage {
    UIScrollView *s = self.scroll;
    if (!s || self.writing || !self.dots) return;
    NSInteger index = watch_pager::page(s.contentOffset.x, self.viewport, (int)self.count);
    CGFloat group = self.count * 10 + 2;
    CGRect frame = CGRectMake(s.contentOffset.x + (self.viewport + self.width) / 2 - 12 - group,
                              self.top + 14, group, 6);
    if (!CGRectEqualToRect(self.dots.frame, frame)) self.dots.frame = frame;
    if (self.current == index) return;
    self.current = index;
    CGFloat x = 0;
    for (NSInteger i = 0; i < self.count; ++i) {
        UIView *dot = self.dots.subviews[i];
        CGFloat w = i == index ? 12 : 6;
        dot.frame = CGRectMake(x, 0, w, 6);
        dot.alpha = i == index ? 1 : .22;
        x += w + 4;
    }
}

- (void)stop {
    UIScrollView *s = self.scroll;
    if (!s || self.writing) return;
    self.writing = YES;
    if (self.observing) {
        [s removeObserver:self forKeyPath:@"contentOffset" context:&watchObserverKey];
        [s removeObserver:self forKeyPath:@"contentSize" context:&watchObserverKey];
        self.observing = NO;
    }
    [activeWatchPagers removeObject:self];
    [self.dots removeFromSuperview];
    for (UIView *card in self.originals.keyEnumerator.allObjects) {
        if (![card isDescendantOfView:s] || fabs(card.frame.size.width - self.width) > 1) continue;
        if ([s isKindOfClass:UICollectionView.class] && [card isKindOfClass:UICollectionViewCell.class]) {
            UICollectionView *list = (UICollectionView *)s;
            NSIndexPath *path = [list indexPathForCell:(UICollectionViewCell *)card];
            UICollectionViewLayoutAttributes *attrs = path ? [list.collectionViewLayout layoutAttributesForItemAtIndexPath:path] : nil;
            if (attrs) card.frame = attrs.frame;
        } else card.frame = [self.originals objectForKey:card].CGRectValue;
    }
    if (self.wrapper && fabs(self.wrapper.frame.size.width - self.count*self.viewport) <= 1) {
        CGRect frame = self.wrapper.frame;
        frame.size.width = self.wrapperWidth;
        self.wrapper.frame = frame;
    }
    UIEdgeInsets inset = s.contentInset;
    if (fabs(inset.left) <= .5 && fabs(inset.right - (self.count*self.viewport-self.originalContent)) <= 1) {
        inset.left = self.left;
        inset.right = self.right;
        s.contentInset = inset;
    }
    s.pagingEnabled = self.paging;
    self.scroll = nil;
    if (objc_getAssociatedObject(s, &watchPagesKey) == self)
        objc_setAssociatedObject(s, &watchPagesKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

- (void)observeValueForKeyPath:(NSString *)key ofObject:(id)object
                        change:(NSDictionary *)change context:(void *)context {
    if (context != &watchObserverKey) {
        [super observeValueForKeyPath:key ofObject:object change:change context:context];
        return;
    }
    if (self.writing) return;
    if ([key isEqualToString:@"contentOffset"]) {
        [self showPage];
        // Non-Texture collections have no ASCollectionView layout callback.
        if ([object isKindOfClass:UICollectionView.class] &&
            ![object isKindOfClass:NSClassFromString(@"ASCollectionView")]) [self layout];
    }
    else if (fabs(self.scroll.contentSize.width-self.originalContent) > 1) {
        __weak YTKACEWatchPager *weak = self;
        dispatch_async(dispatch_get_main_queue(), ^{ [weak layout]; });
    }
}

- (void)place:(UIView *)card index:(NSInteger)i original:(CGRect)frame {
    if (i < 0 || i >= self.count || fabs(frame.size.width - self.originalWidth) > 8) return;
    if (![self.originals objectForKey:card])
        [self.originals setObject:[NSValue valueWithCGRect:frame] forKey:card];
    frame.origin.x = watch_pager::origin((int)i, self.viewport, self.width);
    if (self.wrapper) frame.origin.x -= self.wrapper.frame.origin.x;
    frame.size.width = self.width;
    if (!CGRectEqualToRect(card.frame, frame)) {
        card.frame = frame;
        [card setNeedsLayout];
    }
}

- (void)layout {
    UIScrollView *s = self.scroll;
    if (!s || self.writing) return;
    UICollectionView *list = [s isKindOfClass:UICollectionView.class] ? (UICollectionView *)s : nil;
    if (list.hasUncommittedUpdates) return;
    if (!s.window || !self.marker.window || self.marker.hidden || !WatchPageViewport(s) ||
        (self.marker != s && (![s isDescendantOfView:self.marker] || !WatchPageID(self.marker.accessibilityIdentifier))) ||
        fabs(s.bounds.size.width-self.viewport) > 1 || fabs(s.contentSize.width-self.originalContent) > 1 ||
        (list && WatchItemCount(list) != self.count)) {
        UIView *anchor = self.marker;
        BOOL changed = fabs(s.contentSize.width-self.originalContent) > 1;
        [self stop];
        if (changed && anchor.window && WatchPageID(anchor.accessibilityIdentifier))
            ScheduleWatchPages(anchor, 1);
        return;
    }
    self.writing = YES;
    if (list) {
        // Always read immutable layout attributes, never compound a shift
        // from a prior pass or a recycled cell's previous index.
        for (UIView *v in list.subviews) {
            if (![v isKindOfClass:UICollectionViewCell.class]) continue;
            NSIndexPath *path = [list indexPathForCell:(UICollectionViewCell *)v];
            if (!path) continue;
            UICollectionViewLayoutAttributes *a = [list.collectionViewLayout layoutAttributesForItemAtIndexPath:path];
            if (a) [self place:v index:(list.numberOfSections == 1 ? path.item : path.section) original:a.frame];
        }
    } else {
        NSArray<UIView *> *cards = WatchCardSiblings(s);
        if ((NSInteger)cards.count != self.count) { self.writing = NO; [self stop]; return; }
        for (NSInteger i = 0; i < self.count; ++i) {
            NSValue *saved = [self.originals objectForKey:cards[i]];
            [self place:cards[i] index:i original:saved ? saved.CGRectValue : cards[i].frame];
        }
    }
    self.writing = NO;
    [self showPage];
}
@end

static BOOL AttachWatchPages(UIView *marker) {
    if (!marker.window || marker.hidden || !WatchPageID(marker.accessibilityIdentifier) ||
        !WatchPagesEnabled()) return YES;
    UIScrollView *s = WatchPageScroll(marker);
    if (!s || s.dragging || s.decelerating || s.tracking) return NO;
    YTKACEWatchPager *active = objc_getAssociatedObject(s, &watchPagesKey);
    if (active) {
        [active layout];
        if (active.scroll) return YES;
    }
    if (!WatchPageSurface(s)) return NO;
    UICollectionView *list = [s isKindOfClass:UICollectionView.class] ? (UICollectionView *)s : nil;
    NSInteger count = 0;
    CGRect first = CGRectZero;
    UIView *wrapper = nil;
    if (list) {
        if (list.hasUncommittedUpdates) return NO;
        count = WatchItemCount(list);
        if (count < 2 || count > 5) return NO;
        for (NSInteger i = 0; i < count; ++i) {
            NSIndexPath *path = list.numberOfSections == 1 ? [NSIndexPath indexPathForItem:i inSection:0]
                                                          : [NSIndexPath indexPathForItem:0 inSection:i];
            UICollectionViewLayoutAttributes *a = [list.collectionViewLayout layoutAttributesForItemAtIndexPath:path];
            if (!a) return NO;
            if (!i) first = a.frame;
            else if (fabs(a.frame.size.width-first.size.width) > 8 ||
                     fabs(a.frame.origin.y-first.origin.y) > 2 ||
                     a.frame.origin.x < first.origin.x + i*(first.size.width-2)) return YES;
        }
    } else {
        NSArray<UIView *> *cards = WatchCardSiblings(s);
        count = cards.count;
        if (count < 2) return NO;
        first = cards.firstObject.frame;
        if (cards.firstObject.superview != s) wrapper = cards.firstObject.superview;
        CGFloat previousEnd = -CGFLOAT_MAX;
        for (UIView *card in cards) {
            if (card.frame.origin.x < previousEnd - 2 || fabs(card.frame.size.width-first.size.width) > 8 ||
                fabs(card.frame.origin.y-first.origin.y) > 2 || !CGAffineTransformIsIdentity(card.transform)) return YES;
            previousEnd = CGRectGetMaxX(card.frame);
        }
    }
    CGFloat viewport = s.bounds.size.width, content = s.contentSize.width;
    CGFloat target = watch_pager::target(s.window.bounds.size.width, viewport, first.size.width, first.size.height);
    if (YTKACEDebugLogsEnabled())
        YTKACEDebugLog(@"watch-pages", @"%@ pages=%ld viewport=%.1f card=%.1fx%.1f target=%.1f",
            NSStringFromClass(s.class), (long)count, viewport, first.size.width, first.size.height, target);
    if (!target || !watch_pager::strip(viewport, content, first.size.width, (int)count)) return YES;
    YTKACEWatchPager *pager = [YTKACEWatchPager new];
    pager.scroll = s;
    // An entry teaser may be recycled as soon as the second card appears.
    pager.marker = [marker isDescendantOfView:s] ? s : marker;
    pager.viewport = viewport;
    pager.originalWidth = first.size.width;
    pager.originalContent = content;
    pager.width = target;
    pager.count = count;
    pager.current = -1;
    pager.top = first.origin.y + (wrapper ? wrapper.frame.origin.y : 0);
    pager.left = s.contentInset.left;
    pager.right = s.contentInset.right;
    pager.paging = s.pagingEnabled;
    pager.originals = [NSMapTable weakToStrongObjectsMapTable];
    pager.dots = [UIView new];
    pager.dots.layer.zPosition = 1;
    pager.dots.userInteractionEnabled = NO;
    pager.dots.accessibilityElementsHidden = YES;
    for (NSInteger i = 0; i < count; ++i) {
        UIView *dot = [UIView new];
        dot.backgroundColor = UIColor.labelColor;
        dot.layer.cornerRadius = 3;
        [pager.dots addSubview:dot];
    }
    pager.writing = YES;
    if (!activeWatchPagers) {
        activeWatchPagers = [NSHashTable weakObjectsHashTable];
        [NSNotificationCenter.defaultCenter addObserverForName:YTKACEPreferencesDidChangeNotification
            object:nil queue:NSOperationQueue.mainQueue usingBlock:^(__unused NSNotification *note) {
                if (!WatchPagesEnabled())
                    for (YTKACEWatchPager *active in activeWatchPagers.allObjects) [active stop];
            }];
    }
    [activeWatchPagers addObject:pager];
    objc_setAssociatedObject(s, &watchPagesKey, pager, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (wrapper) {
        pager.wrapper = wrapper;
        pager.wrapperWidth = wrapper.frame.size.width;
        CGRect frame = wrapper.frame;
        frame.size.width = viewport * count;
        wrapper.frame = frame;
    }
    int initial = watch_pager::page(s.contentOffset.x + pager.left, content / count, (int)count);
    UIEdgeInsets inset = s.contentInset;
    inset.left = 0;
    inset.right = count * viewport - content;
    s.contentInset = inset;
    s.pagingEnabled = YES;
    s.contentOffset = CGPointMake(initial * viewport, s.contentOffset.y);
    [s addSubview:pager.dots];
    [s addObserver:pager forKeyPath:@"contentOffset" options:0 context:&watchObserverKey];
    [s addObserver:pager forKeyPath:@"contentSize" options:0 context:&watchObserverKey];
    pager.observing = YES;
    pager.writing = NO;
    [pager layout];
    return YES;
}

// Bounded attachment retries handle a late Elements template. No polling,
// scroll delegate replacement or searches on unrelated collection views.
static void ScheduleWatchPages(UIView *marker, unsigned attempt) {
    if (!marker.window || objc_getAssociatedObject(marker, &watchTicketKey)) return;
    objc_setAssociatedObject(marker, &watchTicketKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    __weak UIView *weak = marker;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (attempt ? 120 : 0) * NSEC_PER_MSEC),
                   dispatch_get_main_queue(), ^{
        UIView *view = weak;
        if (!view) return;
        objc_setAssociatedObject(view, &watchTicketKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (!AttachWatchPages(view)) {
            if (attempt < 2) ScheduleWatchPages(view, attempt + 1);
            else if (YTKACEDebugLogsEnabled())
                YTKACEDebugLog(@"watch-pages", @"unresolved marker=%@ size=%.1fx%.1f scroll=%@",
                    view.accessibilityIdentifier, view.bounds.size.width, view.bounds.size.height,
                    NSStringFromClass(WatchPageScroll(view).class));
        }
    });
}

static void WatchPageLayout(UIScrollView *scroll) {
    YTKACEWatchPager *pager = activeWatchPagers ? objc_getAssociatedObject(scroll, &watchPagesKey) : nil;
    if (pager) [pager layout];
    else if (!scroll.tracking && !scroll.dragging && !scroll.decelerating &&
             WatchPageID(scroll.accessibilityIdentifier) && WatchPageViewport(scroll))
        ScheduleWatchPages(scroll);
}
