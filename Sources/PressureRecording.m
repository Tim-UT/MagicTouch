#import "PressureRecording.h"
#import "Localization.h"
#include <math.h>

static NSError *recordingError(NSString *message) {
    return [NSError errorWithDomain:@"MagicTouch.PressureRecording" code:1
                           userInfo:@{NSLocalizedDescriptionKey: L(message)}];
}

static id finiteNumber(double value) {
    return isfinite(value) ? @(value) : NSNull.null;
}

static BOOL writeJSONLine(NSFileHandle *file, id object, NSError **error) {
    NSMutableData *serialized = [[NSJSONSerialization dataWithJSONObject:object options:0 error:error] mutableCopy];
    if (!serialized) return NO;
    [serialized appendBytes:"\n" length:1];
    return [file writeData:serialized error:error];
}

@implementation PressureRecording {
    NSData *_frames;
    NSData *_stages;
    NSTimeInterval _duration;
}

- (instancetype)initWithFrames:(NSData *)frames stages:(NSData *)stages duration:(NSTimeInterval)duration {
    if ((self = [super init])) {
        _frames = [frames copy];
        _stages = [stages copy];
        _duration = duration;
    }
    return self;
}

- (NSUInteger)frameCount { return _frames.length / sizeof(PressureRecordedFrame); }

- (BOOL)writeRawToURL:(NSURL *)url error:(NSError **)error {
    if (![NSData.data writeToURL:url options:NSDataWritingWithoutOverwriting error:error]) return NO;
    NSFileHandle *file = [NSFileHandle fileHandleForWritingToURL:url error:error];
    if (!file) return NO;
    BOOL ok = writeJSONLine(file, @{@"type": @"metadata", @"version": @1, @"duration": @(_duration),
                                    @"position": @"normalized", @"force": @"raw"}, error);
    const PressureRecordedFrame *frames = _frames.bytes;
    for (NSUInteger i = 0; ok && i < self.frameCount; i++) {
        @autoreleasepool {
            TrackpadFrame frame = frames[i].frame;
            NSMutableArray *contacts = [NSMutableArray array];
            for (int j = 0; j < frame.fingers && j < TrackpadMaxContacts; j++) {
                TrackpadContact touch = frame.contacts[j];
                [contacts addObject:@{@"id": @(touch.identifier), @"x": finiteNumber(touch.x),
                                      @"y": finiteNumber(touch.y), @"pressure": finiteNumber(touch.force)}];
            }
            ok = writeJSONLine(file, @{@"type": @"frame", @"seconds": @(frames[i].seconds), @"deviceTime": finiteNumber(frame.time),
                                       @"fingers": @(frame.fingers), @"contacts": contacts}, error);
        }
    }
    const PressureRecordedStage *stages = _stages.bytes;
    const NSUInteger stageCount = _stages.length / sizeof(*stages);
    for (NSUInteger i = 0; ok && i < stageCount; i++) {
        @autoreleasepool {
            ok = writeJSONLine(file, @{@"type": @"stage", @"seconds": @(stages[i].seconds),
                                       @"from": @(stages[i].from), @"to": @(stages[i].to)}, error);
        }
    }
    BOOL closed = [file closeAndReturnError:ok ? error : NULL];
    return ok && closed;
}

- (void)exportToURL:(NSURL *)url completion:(void (^)(NSError *error))completion {
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSError *error = nil;
        if (self.frameCount == 0) {
            error = recordingError(@"The pressure recording is empty.");
        } else {
            NSFileManager *files = NSFileManager.defaultManager;
            NSString *name = [@".pressure-" stringByAppendingString:NSUUID.UUID.UUIDString];
            NSURL *temporary = [url.URLByDeletingLastPathComponent URLByAppendingPathComponent:name isDirectory:NO];
            BOOL success = [self writeRawToURL:temporary error:&error];
            if (success) {
                BOOL directory = NO;
                if ([files fileExistsAtPath:url.path isDirectory:&directory] && !directory) {
                    success = [files replaceItemAtURL:url withItemAtURL:temporary backupItemName:nil options:0
                                     resultingItemURL:NULL error:&error];
                } else if (directory) {
                    success = NO;
                    error = recordingError(@"Choose a file name for the pressure recording.");
                } else {
                    success = [files moveItemAtURL:temporary toURL:url error:&error];
                }
            }
            if (!success) {
                [files removeItemAtURL:temporary error:NULL];
                if (!error) error = recordingError(@"Could not write the raw pressure recording.");
            }
        }
        NSError *result = error;
        dispatch_async(dispatch_get_main_queue(), ^{ completion(result); });
    });
}
@end
