#import "Actions.h"

typedef enum { SceneDefault, SceneText, SceneWindow, SceneFinder } GestureScene;
typedef enum { WindowFill, WindowLeftHalf, WindowRightHalf } WindowPlacement;

NSString *SceneName(GestureScene scene);
NSString *SceneKey(GestureScene scene);
NSDictionary *LoadScenes(NSUserDefaults *defaults);
NSDictionary<NSString *, NSString *> *LoadApplicationScenes(NSUserDefaults *defaults);
NSString *ApplicationSceneKey(NSString *bundleID);
NSString *WheelSceneKey(NSString *scene, BOOL alternate);
NSDictionary *BindingsForScene(NSDictionary *scenes, NSString *scene, BOOL alternate);
void PopulateScenePicker(NSPopUpButton *picker, NSDictionary<NSString *, NSString *> *applications);

@interface GestureContext : NSObject
@property GestureScene scene;
@property (copy) NSString *applicationID;
@property pid_t pid;
@property (copy) NSArray<NSURL *> *finderFiles;
@property (copy) NSString *selectionError;
+ (instancetype)captureText:(BOOL)checkText rememberSelection:(BOOL)rememberSelection;
- (NSString *)selectedTextForTranslation;
- (void)captureFinderSelection;
- (NSString *)placeWindow:(WindowPlacement)placement;
@end
