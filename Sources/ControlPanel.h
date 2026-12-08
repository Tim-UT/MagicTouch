#import <AppKit/AppKit.h>
#import "Actions.h"

@interface ControlPanel : NSWindowController
@property (copy) void (^settingsChanged)(void);
@property (copy) void (^languageChanged)(void);
@property (copy) void (^openStageTest)(void);
@property (copy) void (^openCalibration)(void);
@property (copy) void (^openPressureMap)(void);
@property (copy) void (^requestAccess)(void);
@property (copy) void (^recheckAccess)(void);
- (void)showAccessStatus:(NSString *)status ready:(BOOL)ready gestureStatus:(NSString *)gestureStatus;
- (void)reload;
@end
