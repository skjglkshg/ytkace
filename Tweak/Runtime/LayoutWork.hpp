#pragma once

namespace layout_work {
// Retain the first native attempt on the next main-queue turn. A late
// controller must not turn that into a zero-delay dispatch loop.
inline double startupDelay(bool native, unsigned attempt) {
    if (!native) return .35;
    return attempt == 0 ? 0 : (attempt < 4 ? .05 : .35);
}

inline bool scanImages(bool first, double frameMS, bool reused, bool layoutChanged,
                       bool moving, double elapsed) {
    // Never skip frame timing, a stall, a new batch or a reused cell.
    return first || frameMS > 40 || reused || layoutChanged || moving || elapsed >= .10;
}

// Each reader returns only settings, never a view, controller or model.
// Main-thread snapshots are copied so a nested layout cannot mutate its caller.
template<auto read>
inline auto snapshot(unsigned long long version, bool mainThread) {
    if (!mainThread) return read();
    static auto stamp = version;
    static auto value = read();
    if (stamp != version) {
        value = read();
        stamp = version;
    }
    return value;
}
}

#ifdef __OBJC__
#import "Preferences.h"
#import <UIKit/UIKit.h>
namespace layout_work {
inline unsigned long long version() {
    // Defaults may also be imported directly or changed off the main thread.
    // Only mark snapshots stale here. No work is queued for a notification.
    static unsigned long long epoch = 0;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
        void (^invalidate)(NSNotification *) = ^(__unused NSNotification *note) {
            __atomic_add_fetch(&epoch, 1, __ATOMIC_RELAXED);
        };
        [center addObserverForName:NSUserDefaultsDidChangeNotification
                            object:NSUserDefaults.standardUserDefaults queue:nil usingBlock:invalidate];
        [center addObserverForName:YTKACEPreferencesDidChangeNotification
                            object:nil queue:nil usingBlock:invalidate];
        [center addObserverForName:UIApplicationWillEnterForegroundNotification
                            object:nil queue:nil usingBlock:invalidate];
    });
    return __atomic_load_n(&epoch, __ATOMIC_RELAXED);
}
template<auto read>
inline auto settings() {
    bool mainThread = NSThread.isMainThread;
    return snapshot<read>(mainThread ? version() : 0, mainThread);
}
}
#endif
