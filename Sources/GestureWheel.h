#import <AppKit/AppKit.h>
#import "Actions.h"

CGFloat WheelCenterRadius(double distance);

@interface GestureWheel : NSObject
@property (nonatomic, readonly) BOOL ownsKeyboardFocus;
- (void)showBindings:(NSDictionary *)bindings alternate:(BOOL)alternate
              timing:(GestureCommitTiming)timing centerRadius:(CGFloat)radius at:(NSPoint)cursor
          preferActiveAppearance:(BOOL)preferActiveAppearance;
- (void)updateBindings:(NSDictionary *)bindings alternate:(BOOL)alternate;
- (Gesture)updateCursor:(NSPoint)cursor;
- (void)hide;
@end
