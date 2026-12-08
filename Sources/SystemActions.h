#import <AppKit/AppKit.h>

NSArray<NSDictionary *> *SystemActionPresets(void);
BOOL SystemActionNeedsSettings(NSString *type);
NSURL *SystemActionWebURL(NSString *value);
// Returns YES if the action belongs to this executor.
BOOL RunSystemAction(NSDictionary *action, BOOL test, void (^completion)(NSString *error));
