// Owned by a results controller. The microphone keeps its native constraints
// and actions, so leaving search or disabling the preference is reversible.
static NSString *const SearchButtonKey = @"YTKACE.Preference.Shorts.SearchButton";
static NSString *const SearchKeptKey = @"YTKACE.Preference.Shorts.SearchKept";
static char searchControlsKey;
static IMP originalSearchWillAppear, originalSearchIsAppearing;
static IMP originalSearchLayout, originalSearchAppear, originalSearchDisappear;

static UIImage *YTKACESearchShortsImage(BOOL keep) {
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(24, 24)];
    return [[renderer imageWithActions:^(UIGraphicsImageRendererContext *context) {
        UIBezierPath *shape = [UIBezierPath bezierPath];
        [shape moveToPoint:CGPointMake(6, 5.5)];
        [shape addLineToPoint:CGPointMake(14, 1.6)];
        [shape addCurveToPoint:CGPointMake(18, 9.5) controlPoint1:CGPointMake(19.5, -1)
                 controlPoint2:CGPointMake(23, 7)];
        [shape addLineToPoint:CGPointMake(16, 10.5)];
        [shape addCurveToPoint:CGPointMake(18, 18.5) controlPoint1:CGPointMake(21, 10.8)
                 controlPoint2:CGPointMake(22, 16.5)];
        [shape addLineToPoint:CGPointMake(10, 22.4)];
        [shape addCurveToPoint:CGPointMake(6, 14.5) controlPoint1:CGPointMake(4.5, 25)
                 controlPoint2:CGPointMake(1, 17)];
        [shape addLineToPoint:CGPointMake(8, 13.5)];
        [shape addCurveToPoint:CGPointMake(6, 5.5) controlPoint1:CGPointMake(3, 13.2)
                 controlPoint2:CGPointMake(2, 7.5)];
        [shape closePath];
        [(keep ? UIColor.systemRedColor : UIColor.labelColor) setFill];
        [shape fill];
        UIBezierPath *play = [UIBezierPath bezierPath];
        [play moveToPoint:CGPointMake(10, 8.5)];
        [play addLineToPoint:CGPointMake(16, 12)];
        [play addLineToPoint:CGPointMake(10, 15.5)];
        [play closePath];
        // Cut the triangle out of the alpha mask. A solid white triangle
        // disappears if the host renders the image as a monochrome template.
        CGContextRef ctx = context.CGContext;
        CGContextSetBlendMode(ctx, kCGBlendModeClear);
        [play fill];
        if (!keep) {
            UIBezierPath *slash = [UIBezierPath bezierPath];
            [slash moveToPoint:CGPointMake(2, 2)];
            [slash addLineToPoint:CGPointMake(22, 22)];
            slash.lineWidth = 4;
            [slash stroke];
            CGContextSetBlendMode(ctx, kCGBlendModeNormal);
            [UIColor.labelColor setStroke];
            slash.lineWidth = 2;
            [slash stroke];
        }
    }] imageWithRenderingMode:UIImageRenderingModeAlwaysOriginal];
}

static BOOL YTKACESearchMic(UIView *view) {
    if (![view isKindOfClass:UIControl.class]) return NO;
    NSString *identifier = view.accessibilityIdentifier.lowercaseString;
    NSString *label = view.accessibilityLabel.lowercaseString;
    NSString *type = NSStringFromClass(view.class).lowercaseString;
    return [identifier containsString:@"voice"] || [identifier containsString:@"microphone"] ||
           [identifier containsString:@".mic."] || [type containsString:@"voicesearch"] ||
           [label containsString:@"音声検索"] || [label containsString:@"音声で検索"] ||
           [label containsString:@"voice search"] || [label containsString:@"search by voice"];
}

@interface YTKACESearchControls : NSObject
@property(nonatomic, weak) UIViewController *owner;
@property(nonatomic, weak) UITextField *field;
@property(nonatomic, weak) UILabel *queryLabel;
@property(nonatomic, weak) UIView *mic;
@property(nonatomic, weak) UICollectionView *feed;
@property(nonatomic, strong) UIButton *button;
@property(nonatomic) CGFloat savedAlpha;
@property(nonatomic) BOOL visible;
- (void)update;
- (void)restore;
- (NSString *)query;
@end

@implementation YTKACESearchControls
- (void)restore {
    if (self.button && self.mic.alpha == 0) self.mic.alpha = self.savedAlpha;
    [self.button removeFromSuperview];
    self.button = nil;
    self.mic = nil;
}
- (void)scan:(UIView *)view limit:(CGFloat)limit budget:(int *)budget {
    if (--*budget < 0 || view.hidden || view.alpha < 0.01 || view == self.button ||
        [view isKindOfClass:UICollectionViewCell.class]) return;
    CGRect rect = [view convertRect:view.bounds toView:view.window];
    if (CGRectGetMinY(rect) > limit || CGRectGetMaxY(rect) < 0) return;
    if ([view isKindOfClass:UITextField.class] && !((UITextField *)view).secureTextEntry &&
        CGRectGetWidth(rect) >= 60) self.field = (UITextField *)view;
    if ([view isKindOfClass:UILabel.class] && !self.queryLabel) {
        for (UIView *host = view.superview; host && host != view.window; host = host.superview) {
            NSString *name = NSStringFromClass(host.class).lowercaseString;
            if ([name containsString:@"searchbar"] || [name containsString:@"searchfield"] ||
                [name containsString:@"searchbox"] || [name containsString:@"searchtext"]) {
                self.queryLabel = (UILabel *)view;
                break;
            }
        }
    }
    if (!self.mic && CGRectGetWidth(rect) <= 90 && YTKACESearchMic(view) &&
        YTKACEFeatureEnabled(SearchButtonKey)) self.mic = view;
    for (UIView *child in view.subviews.reverseObjectEnumerator) {
        if (*budget <= 0 || (self.field && self.mic)) return;
        [self scan:child limit:limit budget:budget];
    }
}
- (NSString *)query {
    if (self.field.window && [self.field isFirstResponder]) return nil;
    if (self.field.window && !self.field.hidden && self.field.text.length) return self.field.text;
    if (self.queryLabel.window && !self.queryLabel.hidden && self.queryLabel.text.length)
        return self.queryLabel.text;
    for (NSString *key in @[@"searchQuery", @"query", @"searchText"]) {
        SEL sel = NSSelectorFromString(key);
        NSMethodSignature *signature = [self.owner methodSignatureForSelector:sel];
        if (!signature || signature.methodReturnType[0] != '@') continue;
        id value = YTKACEFastChildSel(self.owner, sel);
        if ([value isKindOfClass:NSString.class] && [value length]) return value;
    }
    return nil;
}
- (void)paint {
    BOOL keep = YTKACEFeatureEnabled(SearchKeptKey);
    self.button.accessibilityLabel = YTKACELocalized(@"Keep Shorts in Search");
    self.button.accessibilityValue = YTKACELocalized(keep ? @"Keep Shorts in Search enabled" : @"Keep Shorts in Search disabled");
    [self.button setImage:YTKACESearchShortsImage(keep) forState:UIControlStateNormal];
}
- (void)toggle {
    if (!self.visible || !self.owner.viewIfLoaded.window || !YTKACEFeatureEnabled(SearchButtonKey)) return;
    YTKACESetPreference(SearchKeptKey, !YTKACEFeatureEnabled(SearchKeptKey));
    YTKACEFeedRefreshFlags();
    // Request native results again. A plain reloadData cannot bring back
    // filtered entries, and the search text must never be written to logs.
    UIRefreshControl *refresh = self.feed.refreshControl;
    if (refresh && !refresh.refreshing && (refresh.allControlEvents & UIControlEventValueChanged)) {
        [refresh sendActionsForControlEvents:UIControlEventValueChanged];
        return;
    }
    for (NSString *selectorName in @[@"refreshSearchResults", @"reloadSearchResults", @"refresh"]) {
        SEL sel = NSSelectorFromString(selectorName);
        NSMethodSignature *signature = [self.owner methodSignatureForSelector:sel];
        if (signature.numberOfArguments == 2 && signature.methodReturnType[0] == 'v' &&
            [self.owner respondsToSelector:sel]) {
            ((void (*)(id, SEL))objc_msgSend)(self.owner, sel);
            return;
        }
    }
    UITextField *field = self.field;
    if (field.window && field.text.length && [field.delegate respondsToSelector:@selector(textFieldShouldReturn:)]) {
        [field.delegate textFieldShouldReturn:field];
    } else if (field.window && field.text.length) {
        [field sendActionsForControlEvents:UIControlEventEditingDidEndOnExit];
    }
}
- (void)update {
    UIWindow *window = self.owner.viewIfLoaded.window;
    if (!self.visible || !window) return;
    BOOL enabled = YTKACEFeatureEnabled(SearchButtonKey);
    if (self.button && (!enabled || self.mic.window != window || self.button.superview != self.mic.superview))
        [self restore];
    if (!self.mic.window) self.mic = nil;
    if (!self.field.window) self.field = nil;
    if (!self.queryLabel.window) self.queryLabel = nil;
    if ((!self.field.window && !self.queryLabel.window) || (enabled && !self.mic)) {
        CGFloat limit = window.safeAreaInsets.top + 88;
        // During the push both controllers can be in the window. Prefer
        // the incoming header, even before the transition has finished.
        int budget = 160;
        [self scan:self.owner.viewIfLoaded limit:limit budget:&budget];
        UINavigationBar *bar = self.owner.navigationController.navigationBar;
        if (enabled && !self.mic && bar.window == window) {
            budget = 90;
            [self scan:bar limit:limit budget:&budget];
        }
        if ((enabled && !self.mic) || (!self.field && !self.queryLabel)) {
            budget = 220;
            [self scan:window limit:limit budget:&budget];
        }
    }
    UIView *mic = self.mic;
    if (!enabled || !mic.superview || mic.window != window) return;
    if (!self.button) {
        self.savedAlpha = mic.alpha;
        UIButton *button = [UIButton buttonWithType:UIButtonTypeCustom];
        self.button = button;
        button.accessibilityIdentifier = @"YTKACE.Search.Shorts";
        [button addTarget:self action:@selector(toggle) forControlEvents:UIControlEventTouchUpInside];
        button.translatesAutoresizingMaskIntoConstraints = NO;
        button.frame = mic.frame;
        [self paint];
        [mic.superview addSubview:button];
        [NSLayoutConstraint activateConstraints:@[
            [button.centerXAnchor constraintEqualToAnchor:mic.centerXAnchor],
            [button.centerYAnchor constraintEqualToAnchor:mic.centerYAnchor],
            [button.widthAnchor constraintEqualToAnchor:mic.widthAnchor],
            [button.heightAnchor constraintEqualToAnchor:mic.heightAnchor]
        ]];
    }
    self.button.hidden = mic.hidden;
    if (mic.alpha != 0) [UIView performWithoutAnimation:^{ mic.alpha = 0; }];
}
- (void)changed:(NSNotification *)note {
    NSString *key = note.userInfo[@"key"];
    if ([key isEqualToString:@"YTKACE.Preference.Navigation.TopicsHidden"] || [key isEqualToString:YTKACEMasterEnabledKey]) {
        UpdateSearchChipSpace(self.feed);
        [self.feed setNeedsLayout];
    }
    if ([key isEqualToString:SearchButtonKey] || [key isEqualToString:SearchKeptKey] ||
        [key isEqualToString:YTKACEMasterEnabledKey]) {
        [self update];
        if (self.button) [self paint];
    }
}
@end

static YTKACESearchControls *YTKACESearchState(UIViewController *owner) {
    if (!owner) return nil;
    YTKACESearchControls *state = objc_getAssociatedObject(owner, &searchControlsKey);
    if (!state) {
        state = [YTKACESearchControls new];
        state.owner = owner;
        objc_setAssociatedObject(owner, &searchControlsKey, state, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [NSNotificationCenter.defaultCenter addObserver:state selector:@selector(changed:)
            name:YTKACEPreferencesDidChangeNotification object:nil];
    }
    return state;
}
static void YTKACESearchWillAppear(UIViewController *owner, SEL selector, BOOL animated) {
    YTKACESearchControls *state = YTKACESearchState(owner);
    state.visible = YES;
    ((void (*)(id, SEL, BOOL))originalSearchWillAppear)(owner, selector, animated);
    [state update];
}
static void YTKACESearchIsAppearing(UIViewController *owner, SEL selector, BOOL animated) {
    ((void (*)(id, SEL, BOOL))originalSearchIsAppearing)(owner, selector, animated);
    // UIKit has attached the view to its window, before the first frame.
    [YTKACESearchState(owner) update];
}
static void YTKACESearchLayout(UIViewController *owner, SEL selector) {
    ((void (*)(id, SEL))originalSearchLayout)(owner, selector);
    YTKACESearchControls *state = YTKACESearchState(owner);
    [state update];
    UpdateSearchChipSpace(state.feed);
}
static void YTKACESearchAppear(UIViewController *owner, SEL selector, BOOL animated) {
    ((void (*)(id, SEL, BOOL))originalSearchAppear)(owner, selector, animated);
    YTKACESearchControls *state = YTKACESearchState(owner);
    state.visible = YES;
    [state update];
    [state.feed setNeedsLayout];
    __weak YTKACESearchControls *weakState = state;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 250 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        [weakState update];
        if (weakState.visible) UpdateSearchChipSpace(weakState.feed);
    });
}
static void YTKACESearchDisappear(UIViewController *owner, SEL selector, BOOL animated) {
    ((void (*)(id, SEL, BOOL))originalSearchDisappear)(owner, selector, animated);
    YTKACESearchControls *state = YTKACESearchState(owner);
    state.visible = NO;
    [state restore];
    state.field = nil;
    state.queryLabel = nil;
}
static void YTKACEInstallSearchControls(void) {
    NSString *name = @"YTSearchResultsViewController";
    YTKACEInstallInstanceHook(name, @"viewWillAppear:", (IMP)YTKACESearchWillAppear, &originalSearchWillAppear);
    YTKACEInstallInstanceHook(name, @"viewIsAppearing:", (IMP)YTKACESearchIsAppearing, &originalSearchIsAppearing);
    YTKACEInstallInstanceHook(name, @"viewDidLayoutSubviews", (IMP)YTKACESearchLayout, &originalSearchLayout);
    YTKACEInstallInstanceHook(name, @"viewDidAppear:", (IMP)YTKACESearchAppear, &originalSearchAppear);
    YTKACEInstallInstanceHook(name, @"viewDidDisappear:", (IMP)YTKACESearchDisappear, &originalSearchDisappear);
}
