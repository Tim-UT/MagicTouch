#import <AppKit/AppKit.h>
#import "Actions.h"

CGFloat WheelCenterRadius(double distance);

@interface GestureWheel : NSObject
- (void)showBindings:(NSDictionary *)bindings alternate:(BOOL)alternate
              timing:(GestureCommitTiming)timing centerRadius:(CGFloat)radius at:(NSPoint)cursor;
- (void)updateBindings:(NSDictionary *)bindings alternate:(BOOL)alternate;
- (Gesture)updateCursor:(NSPoint)cursor;
- (void)hide;
@end
