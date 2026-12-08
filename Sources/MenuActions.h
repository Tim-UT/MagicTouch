#import <AppKit/AppKit.h>

NSArray<NSDictionary *> *FinderMenuPresets(void);
void ReadFinderMenu(void (^completion)(NSArray<NSDictionary *> *actions, NSString *error));
void ReadApplicationShortcuts(pid_t pid, void (^completion)(NSArray<NSDictionary *> *actions, NSString *error));
void RunFinderMenu(NSDictionary *action, pid_t pid, void (^completion)(NSString *error));
void RunDictation(pid_t pid, void (^completion)(NSString *error));
