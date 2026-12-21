#pragma once
#import <Foundation/Foundation.h>

// Implemented in PlaybackFixHooks.mm, alongside the original media clock.
void YTKACELiveActivated(id player, id controller, id video, id data);
BOOL YTKACELiveController(id controller);
void YTKACELiveSponsorSeek(id player);
void YTKACELiveTask(NSURLSessionTask *task, NSURL *url, BOOL adBlocked, BOOL heartbeatBlocked);
BOOL YTKACELiveResponse(id response);
void YTKACELiveAdEvent(BOOL coordinator, BOOL suppressed, BOOL live);
void YTKACELiveAdState(id controller, BOOL playing);

BOOL YTKACEActiveLivePlayer(id player);
BOOL YTKACEActiveLiveController(id controller);
enum YTKACELiveAdField { LiveAds, LiveSlots, LivePlacements, LiveNext, LiveParams, LiveFieldCount };
void YTKACELiveFilteredField(YTKACELiveAdField field);
