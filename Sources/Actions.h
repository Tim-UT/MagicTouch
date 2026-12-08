#import <AppKit/AppKit.h>
#import <ApplicationServices/ApplicationServices.h>
#import "Gestures.h"

extern const NSEventModifierFlags ShortcutModifiers;
extern const int64_t ShortcutTestTag;

NSString *GestureName(Gesture gesture);
NSString *GestureKey(Gesture gesture);
NSString *ShortcutChordTitle(CGKeyCode code, NSEventModifierFlags flags, NSString *characters);
NSNumber *ShortcutKeyCode(NSString *key);
NSDictionary *ShortcutChord(CGKeyCode code, NSEventModifierFlags flags, NSString *characters);
NSArray<NSArray<NSString *> *> *TranslationLanguages(void);
NSURL *GoogleTranslateURL(NSString *text, NSString *language);
NSString *ActionTitle(NSDictionary *action);
NSDictionary *LoadBindings(NSUserDefaults *defaults);
BOOL BindingsHaveDrags(NSDictionary *bindings);

@class GestureContext;

@interface ActionRunner : NSObject
- (void)perform:(NSDictionary *)action context:(GestureContext *)context test:(BOOL)test completion:(void (^)(NSString *error))completion;
- (void)cancelShortcuts;
@end
