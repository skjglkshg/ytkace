// Read-only samples for the native metadata row. No text, account or video IDs.
static char watchSampleKey;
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
    return screen.height > screen.width && size.height >= 48 && size.height <= 180 &&
           size.width >= screen.width * .7 && view.contentSize.width > size.width + 1;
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

static void SampleWatchRow(UIView *marker, NSString *phase) {
    if (!marker.window || !YTKACEDebugLogsEnabled() ||
        !WatchPageID(marker.accessibilityIdentifier) || !WatchPageSurface(marker)) return;
    UIScrollView *scroll = WatchPageScroll(marker);
    CGFloat width = scroll.bounds.size.width;
    CGFloat card = 0, height = 0;
    NSInteger dots = -1; // Unknown for custom-drawn indicators.
    NSMutableArray<UIView *> *views = [NSMutableArray arrayWithObject:scroll ?: marker];
    for (NSUInteger i = 0; i < views.count; ++i) {
        UIView *v = views[i];
        if (v.hidden || v.alpha < .01) continue;
        if ([v isKindOfClass:UIPageControl.class]) dots = ((UIPageControl *)v).numberOfPages;
        CGSize size = v.bounds.size;
        if (i && (!card || card >= width - 1) && size.width >= width * .65 && size.width <= width &&
            size.height >= 48 && size.height <= 144) {
            card = size.width;
            height = size.height;
        }
        for (UIView *child in v.subviews) {
            if (views.count >= 64) break;
            [views addObject:child];
        }
    }
    YTKACEDebugLog(@"watch-pages", @"native %@ marker=%@ hidden=%d box=%.1fx%.1f scroll=%@ viewport=%.1f content=%.1f card=%.1fx%.1f x=%.1f paging=%d pageControl=%ld hideComments=%d hidePreview=%d",
        phase, marker.accessibilityIdentifier, marker.hidden, marker.bounds.size.width, marker.bounds.size.height,
        scroll ? NSStringFromClass(scroll.class) : @"unresolved", width, scroll.contentSize.width,
        card, height, scroll.contentOffset.x, scroll.pagingEnabled, (long)dots,
        YTKACEFeatureEnabled(@"YTKACE.Preference.Overlay.CommentsHidden"),
        YTKACEFeatureEnabled(@"YTKACE.Preference.Overlay.CommentPreviewsHidden"));
}

static void TraceWatchRow(UIView *marker) {
    if (!marker.window || !YTKACEDebugLogsEnabled() || !WatchPageID(marker.accessibilityIdentifier) ||
        objc_getAssociatedObject(marker, &watchSampleKey)) return;
    NSObject *ticket = [NSObject new];
    objc_setAssociatedObject(marker, &watchSampleKey, ticket, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    __weak UIView *weak = marker;
    dispatch_async(dispatch_get_main_queue(), ^{
        UIView *view = weak;
        if (!view || objc_getAssociatedObject(view, &watchSampleKey) != ticket) return;
        SampleWatchRow(view, @"initial");
    });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 350 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        UIView *view = weak;
        if (!view || objc_getAssociatedObject(view, &watchSampleKey) != ticket) return;
        SampleWatchRow(view, @"settled");
        objc_setAssociatedObject(view, &watchSampleKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    });
}
