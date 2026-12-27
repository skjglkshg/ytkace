// Main-thread detection. Off-main size queries use only the immutable
// dimensions published on the exact ASCellNode, never a reused index.
static NSString *const SearchExtrasKey = @"YTKACE.Preference.Feed.SearchExtrasHidden";
static NSString *const CommentCommunityKey = @"YTKACE.Preference.Comments.CommunityHidden";
static char extraTicket, extraDirty, extraBinding;
static NSHashTable *extraNodes, *extraLists;
struct ExtraOptions { BOOL search, community; };
static ExtraOptions ReadExtraOptions() {
    return {YTKACEFeatureEnabled(SearchExtrasKey), YTKACEFeatureEnabled(CommentCommunityKey)};
}

static void RefreshExtras(UICollectionView *list) {
    if (!list || objc_getAssociatedObject(list, &extraDirty)) return;
    objc_setAssociatedObject(list, &extraDirty, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    __weak UICollectionView *weak = list;
    dispatch_async(dispatch_get_main_queue(), ^{
        UICollectionView *feed = weak;
        if (!feed) return;
        objc_setAssociatedObject(feed, &extraDirty, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [UIView performWithoutAnimation:^{ [feed.collectionViewLayout invalidateLayout]; }];
    });
}

static void DetachExtra(YTKACEExtraExtent *entry) {
    id slot = entry.slot;
    if (slot && objc_getAssociatedObject(slot, &extraSlotKey)) {
        objc_setAssociatedObject(slot, &extraSlotKey, nil, OBJC_ASSOCIATION_RETAIN);
        id style = YTKACEElementsValue(slot, @"style");
        for (NSUInteger i=0; i<entry.savedStyle.count; ++i) {
            @try { [style setValue:entry.savedStyle[i] forKey:HomeThumbKeys()[i]]; }
            @catch (__unused NSException *ignored) {}
        }
        entry.slot = nil;
        entry.savedStyle = nil;
        __weak id weakSlot = slot;
        __weak UICollectionView *list = entry.feed;
        dispatch_async(dispatch_get_main_queue(), ^{
            id current = weakSlot;
            if (current && list && !objc_getAssociatedObject(current, &extraSlotKey))
                HomeThumbRemeasure(current, list);
        });
    }
    UIView *view = entry.view;
    if (view && objc_getAssociatedObject(view, &extraViewKey) == entry) {
        objc_setAssociatedObject(view, &extraViewKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        view.hidden = NO;
    }
    entry.view = nil;
}

static void ReleaseExtra(YTKACEExtraExtent *entry) {
    id node = entry.node;
    if (node && objc_getAssociatedObject(node, &extraKey) == entry) {
        objc_setAssociatedObject(node, &extraKey, nil, OBJC_ASSOCIATION_RETAIN);
        [extraNodes removeObject:node];
        NSMapTable *map = objc_getAssociatedObject(entry.feed, &homeExtentMap);
        if ([map objectForKey:entry.path] == node) [map removeObjectForKey:entry.path];
    }
    DetachExtra(entry);
    RefreshExtras(entry.feed);
}

static BOOL IsCommentList(UICollectionView *list) {
    for (UIResponder *r=list.nextResponder; r; r=r.nextResponder) {
        NSString *name = NSStringFromClass(r.class);
        if ([name containsString:@"EngagementPanel"] || [name containsString:@"Comments"] ||
            [name containsString:@"CommentSection"]) return YES;
        if ([r isKindOfClass:UICollectionViewCell.class] ||
            [r isKindOfClass:NSClassFromString(@"YTSearchResultsViewController")]) return NO;
    }
    return NO;
}

static BOOL ExtraText(id text, BOOL community, CGFloat height) {
    if ([text isKindOfClass:NSAttributedString.class]) text = [text string];
    if (![text isKindOfClass:NSString.class] || ![text length]) return NO;
    NSString *value = [[(NSString *)text lowercaseString] stringByTrimmingCharactersInSet:
                       NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (community) return [value containsString:@"コミュニティにアクセス"] ||
        [value containsString:@"visit community"] || [value containsString:@"go to community"] ||
        [value containsString:@"visit the community"];
    return feed_extras::detail(value.UTF8String ?: "", height);
}

// Texture can render text directly into layers. Restrict the label walk to
// the small candidate, never to a title or an adjacent comment.
static BOOL ExtraEvidence(CALayer *root, BOOL community, CGFloat height, UICollectionView *feed) {
    NSMutableArray<CALayer *> *parts = [NSMutableArray arrayWithObject:root];
    BOOL item = NO, action = NO, interactive = NO;
    for (NSUInteger i=0; i<parts.count; ++i) {
        CALayer *layer = parts[i];
        UIView *view = [layer.delegate isKindOfClass:UIView.class] ? (UIView *)layer.delegate : nil;
        id node = HomeThumbNode(layer);
        if (view.gestureRecognizers.count || [view isKindOfClass:UIControl.class] ||
            [view isKindOfClass:NSClassFromString(@"YTTouchFeedbackView")]) interactive = YES;
        if (community && !item && ([view.accessibilityIdentifier isEqual:@"id.elements.list_item"] ||
            [HomeImageField(node, @"debugName") isEqual:@"id.elements.list_item"] ||
            [HomeImageField(node, @"accessibilityIdentifier") isEqual:@"id.elements.list_item"] ||
            ([node isKindOfClass:NSClassFromString(@"ELMContainerNode")] &&
             [[node description] containsString:@"; id.elements.list_item>"]))) item = YES;
        if (!action) {
            action = ExtraText(view.accessibilityLabel, community, height) ||
                ExtraText(HomeImageField(node, @"accessibilityLabel"), community, height) ||
                ExtraText(HomeImageField(node, @"attributedText"), community, height) ||
                ExtraText(HomeImageField(node, @"text"), community, height) ||
                ExtraText(HomeImageField(view, @"text"), community, height) ||
                ([layer isKindOfClass:CATextLayer.class] && ExtraText(((CATextLayer *)layer).string, community, height));
        }
        if (interactive && action && (!community || item)) {
            if (!community) return YES;
            return feed_extras::community(IsCommentList(feed),item,action,interactive,root.bounds.size.width,height);
        }
        for (CALayer *child in layer.sublayers) {
            if (parts.count >= 40) break;
            [parts addObject:child];
        }
    }
    if (item || !community) YTKACEDebugLog(@"feed-extra", @"skip community=%d action=%d touch=%d", community,action,interactive);
    return NO;
}

static UIView *FindExtra(UICollectionViewCell *cell, UICollectionView *feed, BOOL community, CGFloat row) {
    CGFloat width = cell.bounds.size.width;
    NSMutableArray<UIView *> *views = [NSMutableArray arrayWithObject:cell.contentView];
    for (NSUInteger i=0; i<views.count; ++i) {
        UIView *v = views[i];
        for (UIView *child in v.subviews) {
            if (child.hidden || child.alpha < .01 || fabs(child.bounds.size.width-width)>1) continue;
            CGRect r = [child convertRect:child.bounds toView:cell];
            if (community) {
                if (fabs(r.origin.y)<1 && fabs(r.origin.x)<1 && fabs(r.size.height-row)<1 &&
                    ExtraEvidence(child.layer, YES, row, feed)) return child;
                continue;
            }
            if (r.size.height > 60 && views.count < 16) { [views addObject:child]; continue; }
            UIView *inside = child.subviews.firstObject;
            CGRect f = inside.frame;
            if (child.subviews.count != 1 || !feed_extras::searchSlot(width,row,r.origin.x,r.origin.y,
                r.size.width,r.size.height,f.origin.x,f.origin.y,f.size.width,f.size.height)) continue;
            if (ExtraEvidence(child.layer, NO, f.size.height, feed)) return child;
        }
    }
    return nil;
}

static void InspectExtra(UICollectionViewCell *cell, UICollectionView *feed, NSIndexPath *path, id node) {
    if (!cell.window || !node || !path || ![path isEqual:[feed indexPathForCell:cell]] ||
        node != ThumbnailCellNode(cell) || fabs(cell.bounds.size.width-feed.bounds.size.width)>1) return;
    YTKACEExtraExtent *old = objc_getAssociatedObject(node, &extraKey);
    CGSize size = cell.bounds.size;
    auto flags = ReadExtraOptions();
    BOOL community = size.height < 100;
    BOOL enabled = community ? flags.community && IsCommentList(feed) :
                              flags.search && IsSearchResultsFeed(feed);
    if (old) {
        BOOL same = enabled && old.feed == feed && [old.path isEqual:path] &&
            fabs(old.natural.width-size.width)<1 &&
            (fabs(old.natural.height-size.height)<.6 || fabs(old.natural.height-old.cut-size.height)<.6);
        if (same && [old.view isDescendantOfView:cell]) {
            old.view.hidden = YES;
            objc_setAssociatedObject(cell, &extraBinding, old, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            return;
        }
        if (same) size = old.natural;
        ReleaseExtra(old);
        if (!same) return;
    }
    if (!enabled) return;
    YTKACEHomeThumbState *state = objc_getAssociatedObject(cell, &homeThumbState);
    if (!community && layout_work::settings<ReadCardSettings>().search &&
        size.height > size.width * 1.15) return; // portrait layout still pending
    if (state.verifying) return; // verification schedules a fresh inspection
    UIView *target = FindExtra(cell, feed, community, size.height);
    if (!target || (community && !originalCardSize && !objc_getAssociatedObject(feed, &homeListDelegateSeen)) || objc_getAssociatedObject(node, &homePaddingOwner)) return;
    YTKACEExtraExtent *entry = [YTKACEExtraExtent new];
    entry.natural = size;
    entry.listOnly = objc_getAssociatedObject(feed, &homeListDelegateSeen) != nil;
    entry.cut = community ? size.height : target.bounds.size.height;
    entry.node = node;
    entry.feed = feed;
    entry.path = path;
    entry.view = target;
    if (!extraNodes) extraNodes = [NSHashTable weakObjectsHashTable];
    [extraNodes addObject:node];
    // Let Texture calculate the row from the original title and byline.
    // Only the measured dropdown receives a zero-height constraint.
    if (!community) {
        id slot = HomeThumbNode(target.layer);
        if (!slot || slot == node || ![slot isKindOfClass:NSClassFromString(@"ELMContainerNode")] ||
            objc_getAssociatedObject(slot, &extraSlotKey)) { [extraNodes removeObject:node]; return; }
        NSMapTable *saved = [NSMapTable weakToStrongObjectsMapTable];
        if (!SetMeasuredHeight(slot, saved, 0) && !originalHomeMeasure) {
            [extraNodes removeObject:node];
            return;
        }
        entry.slot = slot;
        entry.savedStyle = [saved objectForKey:slot];
        objc_setAssociatedObject(slot, &extraSlotKey, @YES, OBJC_ASSOCIATION_RETAIN);
    }
    if (community) {
        NSMapTable *map = objc_getAssociatedObject(feed, &homeExtentMap);
        if (!map) {
            map = [NSMapTable strongToWeakObjectsMapTable];
            objc_setAssociatedObject(feed, &homeExtentMap, map, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        [map setObject:node forKey:path];
    }
    objc_setAssociatedObject(node, &extraKey, entry, OBJC_ASSOCIATION_RETAIN);
    objc_setAssociatedObject(target, &extraViewKey, entry, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(cell, &extraBinding, entry, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    target.hidden = YES;
    YTKACEDebugLog(@"feed-extra", @"%@ row=%ld/%ld natural=%.1f cut=%.1f",
        community ? @"community" : @"search", (long)path.section,(long)path.item,size.height,entry.cut);
    if (entry.slot) {
        YTKACEDebugLog(@"feed-extra", @"slot-only row=%ld target=%.1f", (long)path.item, size.height-entry.cut);
        HomeThumbRemeasure(entry.slot, feed);
    }
    RefreshExtras(feed);
}

static void ScheduleExtra(UICollectionViewCell *cell, BOOL reuse) {
    // Keep the size with its Texture node, but never pass hidden views
    // on to a different video when the physical cell is recycled.
    YTKACEExtraExtent *bound = objc_getAssociatedObject(cell, &extraBinding);
    if (bound && (reuse || !bound.view || bound.node != ThumbnailCellNode(cell))) {
        if (bound.slot) ReleaseExtra(bound);
        else if ([bound.view isDescendantOfView:cell]) DetachExtra(bound);
        objc_setAssociatedObject(cell, &extraBinding, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (reuse) {
        objc_setAssociatedObject(cell, &extraTicket, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return;
    }
    auto flags = layout_work::settings<ReadExtraOptions>();
    CGSize size = cell.bounds.size;
    if (!cell.window || size.width<240 ||
        (fabs(size.height-52)>1 && size.height<=size.width*.5+60)) return;
    UIView *parent = cell.superview;
    while (parent && ![parent isKindOfClass:UICollectionView.class]) parent = parent.superview;
    UICollectionView *feed = (UICollectionView *)parent;
    if (!feed || fabs(feed.bounds.size.width-size.width)>1) return;

    if (!extraLists) extraLists = [NSHashTable weakObjectsHashTable];
    if (![extraLists containsObject:feed]) [extraLists addObject:feed];
    if (size.height < 100 ? !flags.community : (!flags.search || !IsSearchResultsFeed(feed))) return;
    if (objc_getAssociatedObject(cell, &extraTicket)) return;
    NSObject *ticket = [NSObject new];
    objc_setAssociatedObject(cell, &extraTicket, ticket, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    __weak UICollectionViewCell *weak = cell;
    __weak UICollectionView *list = feed;
    dispatch_async(dispatch_get_main_queue(), ^{
        UICollectionViewCell *current = weak;
        UICollectionView *collection = list;
        if (!current || !collection || objc_getAssociatedObject(current, &extraTicket)!=ticket) return;
        objc_setAssociatedObject(current, &extraTicket, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        InspectExtra(current,collection,[collection indexPathForCell:current],ThumbnailCellNode(current));
    });
}

static void UpdateExtras(NSString *key) {
    if (![key isEqual:SearchExtrasKey] && ![key isEqual:CommentCommunityKey] &&
        ![key isEqual:YTKACEMasterEnabledKey]) return;
    auto flags = ReadExtraOptions();
    for (id node in extraNodes.allObjects) {
        YTKACEExtraExtent *entry = objc_getAssociatedObject(node, &extraKey);
        if (entry && !(entry.cut==entry.natural.height ? flags.community : flags.search)) ReleaseExtra(entry);
    }
    for (UICollectionView *feed in extraLists.allObjects)
        for (UICollectionViewCell *cell in feed.visibleCells) [cell setNeedsLayout];
}
