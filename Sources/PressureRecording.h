#import <Foundation/Foundation.h>
#import "TrackpadContacts.h"

typedef struct {
    NSTimeInterval seconds;
    TrackpadFrame frame;
} PressureRecordedFrame;

typedef struct {
    NSTimeInterval seconds;
    NSInteger from;
    NSInteger to;
} PressureRecordedStage;

@interface PressureRecording : NSObject
- (instancetype)initWithFrames:(NSData *)frames stages:(NSData *)stages duration:(NSTimeInterval)duration;
@property (nonatomic, readonly) NSUInteger frameCount;
- (void)exportToURL:(NSURL *)url completion:(void (^)(NSError *error))completion;
@end
