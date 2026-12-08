#import <AppKit/AppKit.h>

@interface ActionLibrary : NSWindowController
- (instancetype)initWithScene:(NSString *)scene;
- (void)beginForWindow:(NSWindow *)parent completion:(void (^)(NSDictionary *action))completion;
@end
