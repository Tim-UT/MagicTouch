#import <AppKit/AppKit.h>
#import "PressureRecording.h"

@interface PressureMap : NSView
@property (copy) void (^recordAction)(void);
@property (nonatomic, strong) PressureRecording *recording;
- (void)updateRecordingActive:(BOOL)active available:(BOOL)available;
- (void)showFrame:(TrackpadFrame)frame unavailable:(NSString *)message;
- (void)animateStageFrom:(NSInteger)previous to:(NSInteger)stage frame:(TrackpadFrame)frame;
- (void)resetRipples;
@end
