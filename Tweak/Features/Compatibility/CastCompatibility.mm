#import "../../YTKACE.h"
#import "../../Runtime/Preferences.h"
#import <QuartzCore/QuartzCore.h>
#import "../Downloads/DownloadLog.h"

#import <UIKit/UIKit.h>
#import <objc/message.h>

// Local network authorization and any permission UI belong to YouTube and iOS.
// Never override permission results or complete a request on the user's behalf.
// Only an accepted Cast button action opens the discovery window. The
// networking code reads a token, never UIKit state, from worker threads.
#include <atomic>
#include "../Streaming/CastWindow.hpp"
static std::atomic<unsigned> castWindow{0};
static unsigned castSequence;
static __weak UIWindow *castSourceWindow;
static __weak UIViewController *castPresenter;
static __weak id castManagerStarted;
static BOOL castPickerSeen;
static CFTimeInterval castOpenedAt;

unsigned YTKACEManualCastWindow(void) {
    return castWindow.load(std::memory_order_relaxed);
}

static id CastObject(id owner, NSString *name) {
    SEL sel = NSSelectorFromString(name);
    return [owner respondsToSelector:sel] ? ((id (*)(id, SEL))objc_msgSend)(owner, sel) : nil;
}

static id CastContext(void) {
    return CastObject(NSClassFromString(@"GCKCastContext"), @"sharedInstance");
}

static UIViewController *CastFrontController(UIWindow *window) {
    UIViewController *vc = window.rootViewController;
    while (vc.presentedViewController && !vc.presentedViewController.isBeingDismissed)
        vc = vc.presentedViewController;
    return vc;
}

static void CloseManualCast(void) {
    if (!castWindow.exchange(0)) return;
    id manager = castManagerStarted;
    castManagerStarted = nil;
    castSourceWindow = nil;
    castPresenter = nil;
    // Never end a session or stop a discovery session owned by YouTube.
    @try {
        if (manager) {
            id sessions = CastObject(CastContext(), @"sessionManager");
            SEL stop = NSSelectorFromString(@"stopDiscovery");
            if (sessions && [sessions respondsToSelector:NSSelectorFromString(@"currentSession")] &&
                !CastObject(sessions, @"currentSession") && [manager respondsToSelector:stop])
                ((void (*)(id, SEL))objc_msgSend)(manager, stop);
        }
    } @catch (__unused NSException *e) {}
    YTKACEDebugLog(@"cast", @"manual discovery closed");
}

static void CheckCastPicker(unsigned token) {
    if (token != YTKACEManualCastWindow()) return;
    UIWindow *window = castSourceWindow;
    UIViewController *front = CastFrontController(window);
    BOOL visible = front && front != castPresenter && front.presentingViewController != nil;
    // GCK can show its picker in a separate scene-local window.
    for (UIWindow *w in window.windowScene.windows) {
        if (w.hidden || w.alpha < .01) continue;
        NSString *name = NSStringFromClass(CastFrontController(w).class);
        if ([name containsString:@"GCKUI"] || [name containsString:@"MDXRoute"] ||
            [name containsString:@"MediaHub"]) visible = YES;
    }
    if (visible) castPickerSeen = YES;
    if (!cast_window::keep(window && !window.hidden, castPickerSeen, visible,
                           CACurrentMediaTime() - castOpenedAt)) {
        CloseManualCast();
        return;
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 350 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        CheckCastPicker(token);
    });
}

static void StartManualDiscovery(void) {
    unsigned token = YTKACEManualCastWindow();
    if (!token) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (token != YTKACEManualCastWindow() || castManagerStarted) return;
        @try {
            id manager = CastObject(CastContext(), @"discoveryManager");
            SEL active = NSSelectorFromString(@"isDiscoveryActive");
            SEL start = NSSelectorFromString(@"startDiscovery");
            if (![manager respondsToSelector:start]) return;
            BOOL known = [manager respondsToSelector:active];
            if (!known || ((BOOL (*)(id, SEL))objc_msgSend)(manager, active)) return;
            ((void (*)(id, SEL))objc_msgSend)(manager, start);
            castManagerStarted = manager;
        } @catch (__unused NSException *e) {
            YTKACEDebugLog(@"cast", @"native discovery unavailable");
        }
    });
}

void YTKACEBeginManualCast(UIView *source) {
    if (!source.window || !NSThread.isMainThread || !YTKACEMasterEnabled()) return;
    if (YTKACEManualCastWindow()) return;
    castSourceWindow = source.window;
    castPresenter = CastFrontController(source.window);
    castPickerSeen = NO;
    castOpenedAt = CACurrentMediaTime();
    unsigned token = ++castSequence;
    castWindow.store(token);
    YTKACEDebugLog(@"cast", @"manual discovery opened");
    StartManualDiscovery();
    CheckCastPicker(token);
}

void YTKACEInstallCastCompatibilityHooks(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        [NSNotificationCenter.defaultCenter
            addObserverForName:UIApplicationDidEnterBackgroundNotification
                    object:nil
                         queue:NSOperationQueue.mainQueue
                    usingBlock:^(__unused NSNotification *notification) {
                        CloseManualCast();
                    }];
    });
}
