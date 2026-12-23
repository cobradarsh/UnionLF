/*  WABroadcastHandler.m — Wingman's screen broadcast (a Broadcast Upload Extension).

    Nothing is uploaded and nothing is recorded. iOS hands this extension each frame of the screen while the
    broadcast you started is running; the newest one is kept in memory and the one before it is let go. Only
    when the Wingman keyboard asks (its camera button) is that single frame written into the App Group, as a
    JPEG the keyboard reads and deletes. If the keyboard closed meanwhile and nobody reads it, it is deleted here
    five seconds later. Stopping the broadcast removes whatever is left.

    An extension like this may use about 50 MB, so no frame is copied: the newest pixel buffer is held as it is. */

#import <ReplayKit/ReplayKit.h>
#import <os/lock.h>
#import "WACapture.h"

@interface WABroadcastHandler : RPBroadcastSampleHandler
@end

@implementation WABroadcastHandler {
    os_unfair_lock _lock;
    CVPixelBufferRef _latest;
    uint32_t _orientation;
    BOOL _wanted;                       // asked before the first frame came: the next one is written
    NSInteger _written;                 // frames written so far (only touched on _work)
    dispatch_queue_t _work;
    dispatch_source_t _beat;
}

static void WAAsked(CFNotificationCenterRef center, void *observer, CFNotificationName name,
                    const void *object, CFDictionaryRef userInfo) {
    WABroadcastHandler *me = (__bridge WABroadcastHandler *)observer;
    [me _write];
}

- (void)broadcastStartedWithSetupInfo:(NSDictionary<NSString *, NSObject *> *)setupInfo {
    _lock = OS_UNFAIR_LOCK_INIT;
    _work = dispatch_queue_create("wa.capture", DISPATCH_QUEUE_SERIAL);
    if (!WACaptureDir()) {
        [self finishBroadcastWithError:[NSError errorWithDomain:@"Wingman" code:1 userInfo:@{
            NSLocalizedDescriptionKey: @"This copy of Wingman was signed without shared storage, so the screen "
                                        "cannot reach the keyboard. Take a screenshot instead." }]];
        return;
    }
    NSURL *left = WACaptureFile();      // from a broadcast that iOS ended before it could tidy up
    if (left) [[NSFileManager defaultManager] removeItemAtURL:left error:NULL];
    CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), (__bridge const void *)self, WAAsked,
                                    CFSTR(WA_CAPTURE_REQUEST), NULL, CFNotificationSuspensionBehaviorDeliverImmediately);
    WACaptureBeat(YES);
    _beat = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, _work);
    dispatch_source_set_timer(_beat, dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC), 3 * NSEC_PER_SEC, NSEC_PER_SEC);
    dispatch_source_set_event_handler(_beat, ^{ WACaptureBeat(YES); });
    dispatch_resume(_beat);
}

- (void)_stop {
    CFNotificationCenterRemoveEveryObserver(CFNotificationCenterGetDarwinNotifyCenter(), (__bridge const void *)self);
    if (_beat) { dispatch_source_cancel(_beat); _beat = nil; }
    os_unfair_lock_lock(&_lock);
    if (_latest) { CVPixelBufferRelease(_latest); _latest = NULL; }
    os_unfair_lock_unlock(&_lock);
    WACaptureBeat(NO);
}

- (void)broadcastFinished { [self _stop]; }
- (void)dealloc { [self _stop]; }

- (void)processSampleBuffer:(CMSampleBufferRef)sampleBuffer withType:(RPSampleBufferType)type {
    if (type != RPSampleBufferTypeVideo || !CMSampleBufferIsValid(sampleBuffer)) return;
    CVPixelBufferRef px = CMSampleBufferGetImageBuffer(sampleBuffer);
    if (!px) return;
    id o = (__bridge id)CMGetAttachment(sampleBuffer, (__bridge CFStringRef)RPVideoSampleOrientationKey, NULL);
    CVPixelBufferRetain(px);
    os_unfair_lock_lock(&_lock);
    CVPixelBufferRef old = _latest;
    _latest = px;
    _orientation = [o respondsToSelector:@selector(unsignedIntValue)] ? [o unsignedIntValue] : 0;
    BOOL wanted = _wanted;
    _wanted = NO;
    os_unfair_lock_unlock(&_lock);
    if (old) CVPixelBufferRelease(old);
    if (wanted) [self _write];
}

- (void)_write {
    dispatch_queue_t q = _work;
    if (!q) return;
    dispatch_async(q, ^{
        os_unfair_lock_lock(&self->_lock);
        CVPixelBufferRef px = self->_latest;
        uint32_t o = self->_orientation;
        if (px) CVPixelBufferRetain(px); else self->_wanted = YES;
        os_unfair_lock_unlock(&self->_lock);
        if (!px) return;
        @autoreleasepool {
            NSData *jpg = WACaptureJPEG(px, o);
            NSURL *f = WACaptureFile();
            if (jpg.length && f && [jpg writeToURL:f atomically:YES]) {
                NSInteger mine = ++self->_written;
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC), q, ^{    // the keyboard waits two seconds
                    if (mine == self->_written) [[NSFileManager defaultManager] removeItemAtURL:f error:NULL];
                });
            }
        }
        CVPixelBufferRelease(px);
    });
}

@end
