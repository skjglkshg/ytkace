// Included in PlaybackFixHooks.mm. Only the main queue touches the session
// and player. Network / ad callbacks never read the view controller.
#import "LivePlayback.h"
#import "LiveProgress.hpp"
#import <AVFoundation/AVFoundation.h>
#import <QuartzCore/QuartzCore.h>
#include <atomic>

static std::atomic<unsigned> liveTraceID{0};
static std::atomic<int> liveLastAd{-1};
static std::atomic<unsigned> liveBreakReads{0}, liveNativeBreaks{0};
static std::atomic<unsigned> liveBreakBlocks{0};
static std::atomic<unsigned> liveFiltered[LiveFieldCount]{};
static unsigned liveNextID;
static __weak id liveController;
static __weak id livePlayer;
static char liveActivationKey;

static id LiveObject(id obj, NSString *name) {
    SEL sel = NSSelectorFromString(name);
    @try {
        if (![obj respondsToSelector:sel]) return nil;
        NSMethodSignature *sig = [obj methodSignatureForSelector:sel];
        if (sig.numberOfArguments != 2 || sig.methodReturnType[0] != '@') return nil;
        return ((id (*)(id, SEL))objc_msgSend)(obj, sel);
    } @catch (__unused NSException *ex) { return nil; }
}

// Optional selectors differ between the native and HLS players. Do not
// interpret object pointers, structs (e.g. CMTime), or absent data as zero.
static double LiveNumber(id obj, NSString *name, double fallback = -1) {
    SEL sel = NSSelectorFromString(name);
    @try {
        if (![obj respondsToSelector:sel]) return fallback;
        NSMethodSignature *sig = [obj methodSignatureForSelector:sel];
        if (sig.numberOfArguments != 2) return fallback;
        switch (sig.methodReturnType[0]) {
            case 'B': return ((bool (*)(id, SEL))objc_msgSend)(obj, sel);
            case 'c': return ((signed char (*)(id, SEL))objc_msgSend)(obj, sel);
            case 'i': return ((int (*)(id, SEL))objc_msgSend)(obj, sel);
            case 'I': return ((unsigned (*)(id, SEL))objc_msgSend)(obj, sel);
            case 'q': return ((long long (*)(id, SEL))objc_msgSend)(obj, sel);
            case 'Q': return ((unsigned long long (*)(id, SEL))objc_msgSend)(obj, sel);
            case 'f': return ((float (*)(id, SEL))objc_msgSend)(obj, sel);
            case 'd': return ((double (*)(id, SEL))objc_msgSend)(obj, sel);
            default: return fallback;
        }
    } @catch (__unused NSException *ex) { return fallback; }
}

static BOOL LiveData(id response) {
    id data = LiveObject(response, @"playerData") ?: response;
    return LiveNumber(LiveObject(data, @"streamingData"), @"isLivePlayback") == 1 ||
           LiveNumber(LiveObject(data, @"videoDetails"), @"isLive") == 1;
}

BOOL YTKACELiveResponse(id response) {
    return LiveData(response);
}

static BOOL LiveConfirmed(id player) {
    if (!player) return NO;
    id video = LiveObject(player, @"activeVideo");
    return LiveNumber(video, @"isPeggedToLive") == 1 || LiveNumber(video, @"isLive") == 1 ||
        LiveData(LiveObject(player, @"contentPlayerResponse")) ||
        LiveData(LiveObject(player, @"playerResponse")) || LiveData(LiveObject(video, @"videoData"));
}

BOOL YTKACELiveController(id controller) {
    if (!controller) return NO;
    if (controller == liveController && livePlayer != nil) return YES;
    // Creation can precede didActivateVideo. Only use this controller's own data.
    return NSThread.isMainThread && LiveConfirmed(controller);
}

BOOL YTKACEActiveLivePlayer(id player) {
    return player && player == livePlayer;
}

BOOL YTKACEActiveLiveController(id controller) {
    return controller && controller == liveController && livePlayer != nil;
}

void YTKACELiveFilteredField(YTKACELiveAdField field) {
    if (liveTraceID.load()) liveFiltered[field].fetch_add(1);
}

static BOOL LiveUseNativeRecovery(id player) {
    return player && (player == livePlayer || (NSThread.isMainThread && LiveConfirmed(player)));
}

static AVPlayer *LiveAVPlayer(id media) {
    if ([media isKindOfClass:AVPlayer.class]) return media;
    id av = LiveObject(media, @"avPlayer") ?: LiveObject(media, @"player");
    return [av isKindOfClass:AVPlayer.class] ? av : nil;
}

static double LiveRangeAhead(NSArray<NSValue *> *ranges, double now) {
    if (!std::isfinite(now)) return -1;
    for (NSValue *value in ranges) {
        CMTimeRange range = value.CMTimeRangeValue;
        double end = CMTimeGetSeconds(CMTimeRangeGetEnd(range));
        if (CMTimeGetSeconds(range.start) <= now && end >= now) return end - now;
    }
    return -1;
}

@interface YTKACELiveTrace : NSObject {
@public
    ytkace::LiveProgress progress;
    unsigned generation;
    double started, until, lastActive, captureStart;
    BOOL sought, didTimeOut, stallNotice;
    NSMapTable<NSURLSessionTask *, NSNumber *> *mediaBytes;
    double lastMediaByte;
    unsigned droppedTasks;
    double nextSummary;
    unsigned readCount, passedCount, blockedCount, filteredCount;
    __weak id player;
    __weak id video;
    __weak AVPlayerItem *observedItem;
    NSMutableArray<NSString *> *history;
    NSMutableArray<NSNumber *> *times;
    NSMapTable<NSURLSessionTask *, NSNumber *> *requests;
    NSTimer *timer;
}
- (void)tick;
- (void)record:(NSString *)line;
- (void)finish;
@end

static YTKACELiveTrace *trace;
static void LiveEvent(id owner, NSString *line) {
    if (!liveTraceID.load() || !NSThread.isMainThread || !trace || owner != trace->player) return;
    if ([line hasPrefix:@"native recovery "])
        YTKACEDebugLog(@"live", @"%u %@", trace->generation, line);
    [trace record:line];
}

@implementation YTKACELiveTrace
- (void)record:(NSString *)line {
    if (!YTKACEDebugLogsEnabled()) return;
    double now = CACurrentMediaTime();
    NSString *entry = [NSString stringWithFormat:@"+%.2f %@", now - started, line];
    if ((progress.waiting && !didTimeOut) || until > 0) {
        YTKACEDebugLog(@"live", @"%u %@", generation, entry);
        return;
    }
    while (history.count && (now - times.firstObject.doubleValue > 32 || history.count >= 192)) {
        [history removeObjectAtIndex:0];
        [times removeObjectAtIndex:0];
    }
    [history addObject:entry];
    [times addObject:@(now)];
}
// DownloadLog limits each message to 4096 characters. Never drop the
// newest samples (the ones immediately before playback stopped).
- (void)flushHistory:(NSString *)reason {
    if (!history.count) return;
    NSMutableString *chunk = [NSMutableString string];
    unsigned part = 1;
    for (NSString *entry in history) {
        if (chunk.length && chunk.length + entry.length + 1 > 3800) {
            YTKACEDebugLog(@"live", @"%u %@ part=%u%@", generation, reason, part++, [chunk copy]);
            [chunk setString:@""];
        }
        [chunk appendFormat:@"\n%@", entry];
    }
    YTKACEDebugLog(@"live", @"%u %@ part=%u%@", generation, reason, part, [chunk copy]);
    [history removeAllObjects];
    [times removeAllObjects];
}
- (void)finish {
    [timer invalidate];
    [NSNotificationCenter.defaultCenter removeObserver:self];
    if (progress.waiting || until > 0) YTKACEDebugLog(@"live", @"%u capture ended early", generation);
    if (trace == self) {
        liveTraceID.store(0);
        trace = nil;
    }
}
- (void)notice:(NSNotification *)note {
    if (!NSThread.isMainThread) {
        __weak YTKACELiveTrace *weak = self;
        dispatch_async(dispatch_get_main_queue(), ^{ [weak notice:note]; });
        return;
    }
    if (trace != self) return;
    if ([note.object isKindOfClass:AVPlayerItem.class]) {
        if (note.object != observedItem) return;
        if ([note.name isEqualToString:AVPlayerItemPlaybackStalledNotification]) stallNotice = YES;
        if ([note.name isEqualToString:AVPlayerItemNewErrorLogEntryNotification]) {
            AVPlayerItemErrorLogEvent *e = observedItem.errorLog.events.lastObject;
            [self record:[NSString stringWithFormat:@"AV error=%ld", (long)e.errorStatusCode]];
        }
    }
    [self record:note.name];
}
- (void)tick {
    id pvc = player;
    double now = CACurrentMediaTime();
    if (!pvc || !YTKACEDebugLogsEnabled() || !YTKACEMasterEnabled() || trace != self) {
        [self finish];
        return;
    }
    id active = LiveObject(pvc, @"activeVideo");
    if (active && video != active) {
        if (!LiveConfirmed(pvc)) { [self finish]; return; }
        video = active;
        [self record:@"active video replaced"];
    }
    if (active || [(UIViewController *)pvc viewIfLoaded].window) lastActive = now;
    unsigned reads = liveBreakReads.exchange(0), blocks = liveBreakBlocks.exchange(0);
    unsigned nativeReads = liveNativeBreaks.exchange(0);
    if (reads || blocks || nativeReads) [self record:[NSString stringWithFormat:
        @"ad break params (app) reads=%u suppressed=%u livePassed=%u", reads, blocks, nativeReads]];
    unsigned counts[LiveFieldCount] = {};
    unsigned totalFiltered = 0;
    for (int i = 0; i < LiveFieldCount; ++i) {
        counts[i] = liveFiltered[i].exchange(0);
        totalFiltered += counts[i];
    }
    // Response getter calls across the app, not proof of an ad in this stream.
    if (totalFiltered) [self record:[NSString stringWithFormat:
        @"filtered reads (app) ads=%u slots=%u placements=%u next=%u params=%u",
        counts[LiveAds], counts[LiveSlots], counts[LivePlacements], counts[LiveNext], counts[LiveParams]]];
    readCount += reads;
    passedCount += nativeReads;
    blockedCount += blocks;
    filteredCount += totalFiltered;
    if (now - lastActive > 15) { [self finish]; return; }

    id media = LiveObject(active, @"mediaPlayer");
    id local = liveController;
    id engine = LiveObject(local, @"mediaPlayer") ?: LiveObject(pvc, @"mediaPlayer");
    AVPlayer *av = LiveAVPlayer(media) ?: LiveAVPlayer(engine) ?: LiveAVPlayer(local);
    AVPlayerItem *item = av.currentItem;
    observedItem = item;
    double position = OriginalCurrentVideoMediaTime ?
        ((double (*)(id, SEL))OriginalCurrentVideoMediaTime)(pvc, NSSelectorFromString(@"currentVideoMediaTime")) : -1;
    double ahead = LiveNumber(media, @"bufferedDuration");
    double delay = LiveNumber(active, @"liveLatency");
    double paused = LiveNumber(active, @"isPaused", LiveNumber(pvc, @"isPaused"));
    double buffering = LiveNumber(media, @"isBuffering", LiveNumber(pvc, @"isBuffering"));
    if (paused < 0) paused = LiveNumber(media, @"isPaused");
    if (ahead < 0) {
        double end = LiveNumber(active, @"bufferedTime", LiveNumber(media, @"bufferedTime"));
        if (position >= 0 && end >= position) ahead = end - position;
    }
    // Native streams may have no AVPlayerItem. Probe only typed scalar
    // getters; never infer buffer health from distance to the live edge.
    double rate = LiveNumber(active, @"playbackRate");
    for (id source in @[engine ?: NSNull.null, local ?: NSNull.null, active ?: NSNull.null, pvc]) {
        if (source == NSNull.null) continue;
        if (ahead < 0) ahead = LiveNumber(source, @"bufferedDuration");
        if (ahead < 0) ahead = LiveNumber(source, @"bufferHealth");
        if (ahead < 0) {
            double end = LiveNumber(source, @"bufferedTime");
            if (position >= 0 && end >= position) ahead = end - position;
        }
        if (paused < 0) paused = LiveNumber(source, @"isPaused");
        if (buffering < 0) buffering = LiveNumber(source, @"isBuffering");
        if (rate < 0) rate = LiveNumber(source, @"playbackRate");
    }
    // Some native players expose only per-track buffer durations.
    double audioAhead = -1, videoAhead = -1, nativeBps = -1;
    if (!item) {
        for (id source in @[media ?: NSNull.null, engine ?: NSNull.null, active ?: NSNull.null, local ?: NSNull.null, pvc]) {
            if (source == NSNull.null) continue;
            if (audioAhead < 0) audioAhead = LiveNumber(source, @"audioBufferedDuration");
            if (videoAhead < 0) videoAhead = LiveNumber(source, @"videoBufferedDuration");
            if (nativeBps < 0) nativeBps = LiveNumber(source, @"estimatedBandwidthBps");
            if (ahead < 0) ahead = LiveNumber(source, @"bufferedDurationSeconds");
            if (ahead < 0) {
                double end = LiveNumber(source, @"bufferedTimeEnd");
                if (position >= 0 && end >= position) ahead = end - position;
            }
            if (buffering < 0) buffering = LiveNumber(source, @"isWaitingForData");
        }
        if (ahead < 0 && audioAhead >= 0 && videoAhead >= 0) ahead = MIN(audioAhead, videoAhead);
    }
    double state = LiveNumber(pvc, @"playerState");
    id format = LiveObject(active, @"selectedVideoFormat");
    double height = LiveNumber(format, @"height");
    if (height < 0) {
        id label = LiveObject(format, @"qualityLabel");
        if ([label isKindOfClass:NSString.class]) height = [label integerValue];
    }
    double bitrate = LiveNumber(format, @"bitrate");
    double throughput = nativeBps, transfer = -1, stalls = -1;
    if (item) {
        double t = CMTimeGetSeconds(item.currentTime);
        if (position < 0 || !std::isfinite(position)) position = t;
        double loaded = item.playbackBufferEmpty ? 0 : LiveRangeAhead(item.loadedTimeRanges, t);
        if (loaded >= 0) ahead = loaded;
        delay = LiveRangeAhead(item.seekableTimeRanges, t);
        buffering = av.timeControlStatus == AVPlayerTimeControlStatusWaitingToPlayAtSpecifiedRate;
        paused = av.timeControlStatus == AVPlayerTimeControlStatusPaused;
        rate = av.rate;
        AVPlayerItemAccessLogEvent *event = item.accessLog.events.lastObject;
        if (event) {
            throughput = event.observedBitrate;
            transfer = event.transferDuration;
            stalls = event.numberOfStalls;
            if (bitrate < 0) bitrate = event.indicatedBitrate;
        }
    }
    if (delay < 0 && position >= 0) {
        double total = LiveNumber(pvc, @"currentVideoTotalMediaTime");
        if (total > 0 && total >= position) delay = total - position;
    }
    unsigned done = 0, mediaDone = 0;
    long long mediaDelta = 0;
    long long responseBytes = 0;
    double oldest = 0;
    double longest = -1;
    for (NSURLSessionTask *task in requests.keyEnumerator.allObjects) {
        double age = now - [requests objectForKey:task].doubleValue;
        BOOL completed = task.state == NSURLSessionTaskStateCompleted;
        NSNumber *prior = [mediaBytes objectForKey:task];
        if (prior) {
            long long received = task.countOfBytesReceived;
            if (received > prior.longLongValue) {
                mediaDelta += received - prior.longLongValue;
                lastMediaByte = now;
                [mediaBytes setObject:@(received) forKey:task];
            }
            if (completed) ++mediaDone;
            if (completed || age > 60) [mediaBytes removeObjectForKey:task];
        }
        if (completed) {
            NSInteger status = [task.response isKindOfClass:NSHTTPURLResponse.class] ?
                ((NSHTTPURLResponse *)task.response).statusCode : 0;
            if (task.error || status >= 400) {
                [self record:[NSString stringWithFormat:@"network http=%ld error=%ld timeout=%d elapsed<=%.2f",
                    (long)status, (long)task.error.code, task.error.code == NSURLErrorTimedOut, age]];
            }
            if (task.countOfBytesReceived > 0) responseBytes += task.countOfBytesReceived;
            longest = MAX(longest, age);
            done++;
            [requests removeObjectForKey:task];
        } else if (age <= 60) {
            oldest = MAX(oldest, age);
        } else {
            [self record:@"network outstanding>60s"];
            [requests removeObjectForKey:task];
        }
    }
    // No observed requests means this transport might not use NSURLSession.
    // Never log a URL, query parameters, tokens, headers or video identifiers.
    [self record:[NSString stringWithFormat:
        @"data (app) mediaDone=%u inFlight=%lu newBytes=%lld lastByteAge=%.2f untracked=%u audioAhead=%.2f videoAhead=%.2f nativeAd=%d",
        mediaDone, (unsigned long)mediaBytes.count, mediaDelta, lastMediaByte ? now-lastMediaByte : -1.0,
        droppedTasks, audioAhead, videoAhead, liveLastAd.load()]];
    droppedTasks = 0;
    // On this player state 4 also occurs when dismissing the mini player.
    // Do not report it as a stall without independent buffering evidence.
    if (!nextSummary || now >= nextSummary) {
        nextSummary = now + 30;
        YTKACEDebugLog(@"live", @"%u +%.1fs nativeRecovery=%d fix=%ld ads=%d appReads=%u appLivePassed=%u appBlocked=%u appFiltered=%u buffering=%.0f ahead=%.2f stalls=%.0f",
            generation, now-started, LiveUseNativeRecovery(pvc), (long)YTKACEPlaybackFixMode(),
            YTKACEFeatureEnabled(YTKACENoAdsKey), readCount, passedCount, blockedCount,
            filteredCount, buffering, ahead, stalls);
    }
    bool waitingForData = buffering == 1 || stallNotice;
    bool stopped = paused == 1 || (paused < 0 && state == 4 && ![(UIViewController *)pvc viewIfLoaded].window);
    auto change = progress.sample(now, position, stopped && !waitingForData, waitingForData, sought);
    sought = stallNotice = NO;
    using Progress = ytkace::LiveProgress;
    if (change == Progress::stalled) {
        captureStart = now;
        didTimeOut = NO;
        YTKACEDebugLog(@"live", @"%u possible stall +%.2f lastMove=%.2f fix=%ld ads=%d sponsor=%d bg=%d heartbeatBlock=%d",
            generation, now - started, progress.lastMove - started, (long)YTKACEPlaybackFixMode(),
            YTKACEFeatureEnabled(YTKACENoAdsKey), YTKACEFeatureEnabled(YTKACESponsorBlockKey),
            YTKACEFeatureEnabled(YTKACEBackgroundPlaybackKey), YTKACEFeatureEnabled(@"YTKACE.Preference.Playback.BlockHeartbeat"));
        [self flushHistory:@"pre-roll"];
        until = 0;
    } else if (change == Progress::resumed || change == Progress::interrupted) {
        if (didTimeOut) [self flushHistory:@"end of long wait"];
        didTimeOut = NO;
        until = now + 15;
        [self record:change == Progress::resumed ?
            [NSString stringWithFormat:@"resumed gap=%.2fs", progress.duration] : @"interrupted (pause/seek/clock gap)"];
    }
    [self record:[NSString stringWithFormat:
        @"pos=%.2f state=%.0f rate=%.2f paused=%.0f buffering=%.0f ahead=%.2f edgeEstimate=%.2f pegged=%.0f height=%.0f bps=%.0f observed=%.0f transfer=%.2f stalls=%.0f net=%u pending=%lu maxElapsed<=%.2f bytes=%lld oldest=%.2f av=%d app=%ld thermal=%ld lowPower=%d",
        position, state, rate, paused, buffering, ahead, delay,
        LiveNumber(active, @"isPeggedToLive"), height, bitrate, throughput, transfer, stalls,
        done, (unsigned long)requests.count, longest, responseBytes, oldest, item != nil, (long)UIApplication.sharedApplication.applicationState,
        (long)NSProcessInfo.processInfo.thermalState, NSProcessInfo.processInfo.lowPowerModeEnabled]];
    // A paused player with no exposed pause flag must not write forever.
    if (progress.waiting && !didTimeOut && now - captureStart >= 60) {
        [self record:@"long wait: returning to ring buffer"];
        didTimeOut = YES;
    }
    if (until > 0 && now >= until) {
        [self record:@"post-roll complete"];
        until = 0;
    }
}
@end

static void LiveStart(id player, id controller) {
    livePlayer = player;
    liveController = controller;
    if (!YTKACEDebugLogsEnabled() || !YTKACEMasterEnabled()) return;
    YTKACELiveTrace *session = [YTKACELiveTrace new];
    session->player = player;
    session->video = LiveObject(player, @"activeVideo");
    session->generation = ++liveNextID;
    session->started = session->lastActive = CACurrentMediaTime();
    session->history = [NSMutableArray array];
    session->times = [NSMutableArray array];
    session->requests = [NSMapTable strongToStrongObjectsMapTable];
    session->mediaBytes = [NSMapTable strongToStrongObjectsMapTable];
    trace = session;
    liveLastAd.store(-1);
    for (auto &counter : liveFiltered) counter.store(0);
    liveNativeBreaks.store(0);
    liveBreakReads.store(0);
    liveBreakBlocks.store(0);
    liveTraceID.store(session->generation);
    for (NSString *name in @[UIApplicationDidReceiveMemoryWarningNotification,
             UIApplicationDidEnterBackgroundNotification, UIApplicationWillEnterForegroundNotification,
             UIApplicationWillResignActiveNotification, UIApplicationDidBecomeActiveNotification,
             NSProcessInfoThermalStateDidChangeNotification, AVPlayerItemPlaybackStalledNotification,
             AVPlayerItemNewErrorLogEntryNotification, AVPlayerItemTimeJumpedNotification,
             AVAudioSessionInterruptionNotification, AVAudioSessionRouteChangeNotification]) {
        [NSNotificationCenter.defaultCenter addObserver:session selector:@selector(notice:) name:name object:nil];
    }
    __weak YTKACELiveTrace *weak = session;
    session->timer = [NSTimer timerWithTimeInterval:1 repeats:YES block:^(__unused NSTimer *t) {
        [weak tick];
    }];
    session->timer.tolerance = 0.1;
    [NSRunLoop.mainRunLoop addTimer:session->timer forMode:NSRunLoopCommonModes];
    YTKACEDebugLog(@"live", @"%u monitoring (seconds, -1=unknown)", session->generation);
    [session tick];
}

void YTKACELiveActivated(id player, id controller, id video, id data) {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ YTKACELiveActivated(player, controller, video, data); });
        return;
    }
    NSObject *token = [NSObject new];
    objc_setAssociatedObject(player, &liveActivationKey, token, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (livePlayer == player && liveController == controller && trace && trace->video &&
        trace->video == LiveObject(player, @"activeVideo") &&
        LiveConfirmed(player) && YTKACEMasterEnabled() && YTKACEDebugLogsEnabled()) {
        [trace record:@"same live reactivated"];
        return;
    }
    if (livePlayer == player || (controller && liveController == controller) || !livePlayer) {
        [trace finish];
        livePlayer = nil;
        liveController = nil;
    }
    if (!YTKACEMasterEnabled() || YTKACEPlayerIsShorts(player)) return;
    if (LiveData(data) || LiveNumber(video, @"isLive") == 1 || LiveConfirmed(player)) {
        [trace finish];
        LiveStart(player, controller);
        return;
    }
    // Some responses arrive after the activation callback.
    __weak id weakPlayer = player, weakController = controller;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        id current = weakPlayer;
        if (!current || objc_getAssociatedObject(current, &liveActivationKey) != token ||
            !YTKACEMasterEnabled() || !LiveConfirmed(current)) return;
        [trace finish];
        LiveStart(current, weakController);
    });
}

void YTKACELiveSponsorSeek(id player) {
    LiveEvent(player, @"SponsorBlock seek");
}

void YTKACELiveTask(NSURLSessionTask *task, NSURL *url, BOOL adBlocked, BOOL heartbeatBlocked) {
    unsigned token = liveTraceID.load();
    if (!token || !url) return;
    NSString *host = url.host.lowercaseString;
    BOOL media = [host hasSuffix:@".googlevideo.com"] || [host isEqualToString:@"googlevideo.com"];
    if (!media && !adBlocked && !heartbeatBlocked && ![url.path hasSuffix:@"/player/heartbeat"]) return;
    BOOL segment = media && [url.path containsString:@"videoplayback"];
    double start = CACurrentMediaTime();
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!trace || trace->generation != token) return;
        if (adBlocked || heartbeatBlocked) {
            [trace record:adBlocked ? @"ad request blocked" : @"heartbeat blocked"];
        } else if (task && ![trace->requests objectForKey:task]) {
            if (trace->requests.count >= 16) { ++trace->droppedTasks; return; }
            if (segment) [trace->mediaBytes setObject:@0 forKey:task];
            // Bounded observation, no change to delegates or transfer behavior.
            // Only aggregate times, status and error codes ever enter the log.
            [trace->requests setObject:@(start) forKey:task];
        }
    });
}

void YTKACELiveAdEvent(BOOL coordinator, BOOL suppressed, BOOL live) {
    unsigned token = liveTraceID.load();
    if (!token) return;
    if (!coordinator) {
        liveBreakReads.fetch_add(1);
        if (live) liveNativeBreaks.fetch_add(1);
        if (suppressed) liveBreakBlocks.fetch_add(1);
        return;
    }
    dispatch_async(dispatch_get_main_queue(), ^{
        if (trace && trace->generation == token)
            [trace record:[NSString stringWithFormat:@"ad coordinator suppressed=%d live=%d", suppressed, live]];
    });
}


void YTKACELiveAdState(id controller, BOOL playing) {
    unsigned token = liveTraceID.load();
    if (!token || controller != liveController || liveLastAd.exchange(playing) == playing) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (trace && trace->generation == token)
            [trace record:playing ? @"native ad playing" : @"native ad inactive"];
    });
}
