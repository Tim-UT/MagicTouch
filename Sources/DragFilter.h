#import <AppKit/AppKit.h>
#import <ApplicationServices/ApplicationServices.h>

typedef enum { DragClaimed, DragFilterUnavailable, DragAlreadyStarted } DragClaim;

@interface DragFilter : NSObject
@property (nonatomic, readonly) BOOL available;
@property (nonatomic, readonly) BOOL observingPressure;
@property (nonatomic, copy) void (^pressureChanged)(NSEvent *event);
@property (nonatomic, copy) void (^pointerMoved)(CGPoint location);
@property (nonatomic, copy) void (^buttonReleased)(void);
@property (nonatomic, copy) void (^interrupted)(void);
@property (nonatomic, copy) BOOL (^cancelWheel)(void);
@property (nonatomic, copy) BOOL (^shouldDeferClick)(void);
- (void)start;
- (void)startObservingPressure;
- (void)stop;
- (DragClaim)claimUntilLift:(BOOL)holdAcrossClicks;
- (DragClaim)beginContextMenu;
- (void)finishContextMenu:(BOOL)commit;
- (void)endContactCapture;
@end
