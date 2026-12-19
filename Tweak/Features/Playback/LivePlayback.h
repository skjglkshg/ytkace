#pragma once
#import <Foundation/Foundation.h>

// Implemented in PlaybackFixHooks.mm, alongside the original media clock.
void YTKACELiveActivated(id player, id controller, id video, id data);
BOOL YTKACELiveController(id controller);
void YTKACELiveSponsorSeek(id player);
void YTKACELiveTask(NSURLSessionTask *task, NSURL *url, BOOL adBlocked, BOOL heartbeatBlocked);
void YTKACELiveAdEvent(BOOL coordinator, BOOL suppressed);
BOOL YTKACELiveTracingController(id controller);
void YTKACELiveAdState(id controller, BOOL playing);
