#import "Localization.h"
#import "Actions.h"
#import "Scenes.h"
#import "MenuActions.h"
#import "SystemActions.h"
#import <Carbon/Carbon.h>

const NSEventModifierFlags ShortcutModifiers = NSEventModifierFlagCommand | NSEventModifierFlagControl |
    NSEventModifierFlagOption | NSEventModifierFlagShift;
const int64_t ShortcutTestTag = INT64_C(0x46534354455354);

NSString *GestureName(Gesture gesture) {
    return @[@"",L(@"Force Click"),L(@"Force Click + Left"),L(@"Force Click + Right"),L(@"Force Click + Up"),L(@"Force Click + Down")][gesture];
}
NSString *GestureKey(Gesture gesture) {
    return @[@"",@"press",@"left",@"right",@"up",@"down"][gesture];
}

NSString *ShortcutChordTitle(CGKeyCode code, NSEventModifierFlags flags, NSString *characters) {
    NSMutableString *result = [NSMutableString string];
    if (flags & NSEventModifierFlagControl) [result appendString:@"⌃"];
    if (flags & NSEventModifierFlagOption) [result appendString:@"⌥"];
    if (flags & NSEventModifierFlagShift) [result appendString:@"⇧"];
    if (flags & NSEventModifierFlagCommand) [result appendString:@"⌘"];
    if (code == UINT16_MAX) return result;
    NSDictionary *special = @{@36:@"Return", @48:@"Tab", @49:@"Space", @51:@"Delete", @53:@"Esc",
        @76:@"Enter", @115:@"Home", @116:@"Page Up", @117:@"Forward Delete", @119:@"End", @121:@"Page Down",
        @123:@"←", @124:@"→", @125:@"↓", @126:@"↑", @122:@"F1", @120:@"F2", @99:@"F3",
        @118:@"F4", @96:@"F5", @97:@"F6", @98:@"F7", @100:@"F8", @101:@"F9", @109:@"F10",
        @103:@"F11", @111:@"F12"};
    NSString *name = special[@(code)];
    if (!name && characters.length == 1) {
        unichar value = [characters characterAtIndex:0];
        if (value >= NSF1FunctionKey && value <= NSF35FunctionKey) {
            name = [NSString stringWithFormat:@"F%u", value - NSF1FunctionKey + 1];
        } else if (value >= 32 && ![NSCharacterSet.controlCharacterSet characterIsMember:value]) {
            name = characters.uppercaseString;
        }
    }
    [result appendString:name ?: [NSString stringWithFormat:L(@"Key %hu"), code]];
    return result;
}

NSNumber *ShortcutKeyCode(NSString *key) {
    static NSDictionary *special;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        special = @{@"Return": @36, @"Tab": @48, @"Space": @49, @"Delete": @51,
            @"Esc": @53, @"Enter": @76, @"Home": @115, @"Page Up": @116, @"Forward Delete": @117,
            @"End": @119, @"Page Down": @121, @"←": @123, @"→": @124, @"↓": @125, @"↑": @126,
            @"F1": @122, @"F2": @120, @"F3": @99, @"F4": @118, @"F5": @96, @"F6": @97,
            @"F7": @98, @"F8": @100, @"F9": @101, @"F10": @109, @"F11": @103, @"F12": @111};
    });
    if (special[key]) return special[key];
    if (key.length != 1) return nil;
    unichar value = [key characterAtIndex:0];
    if (value >= NSF1FunctionKey && value <= NSF12FunctionKey)
        return special[[NSString stringWithFormat:@"F%u", value - NSF1FunctionKey + 1]];
    TISInputSourceRef input = TISCopyCurrentASCIICapableKeyboardLayoutInputSource();
    if (!input) return nil;
    CFDataRef data = TISGetInputSourceProperty(input, kTISPropertyUnicodeKeyLayoutData);
    const UCKeyboardLayout *layout = data ? (const UCKeyboardLayout *)CFDataGetBytePtr(data) : NULL;
    NSNumber *match = nil;
    if (layout) {
        NSString *target = key.lowercaseString;
        const UInt32 keyboardType = LMGetKbdType();
        for (UInt16 code = 0; code < 128; code++) {
            UInt32 deadKey = 0;
            UniChar buffer[4];
            UniCharCount length = 0;
            OSStatus status = UCKeyTranslate(layout, code, kUCKeyActionDisplay, 0, keyboardType,
                kUCKeyTranslateNoDeadKeysMask, &deadKey, 4, &length, buffer);
            if (status == noErr && length == 1 &&
                [target isEqualToString:[NSString stringWithCharacters:buffer length:length].lowercaseString]) {
                match = @(code);
                break;
            }
        }
    }
    CFRelease(input);
    return match;
}

NSDictionary *ShortcutChord(CGKeyCode code, NSEventModifierFlags flags, NSString *characters) {
    return @{@"code": @(code), @"flags": @(flags), @"title": ShortcutChordTitle(code, flags, characters)};
}

NSArray<NSArray<NSString *> *> *TranslationLanguages(void) {
    return @[@[@"zh-CN", L(@"Chinese (Simplified)")], @[@"zh-TW", L(@"Chinese (Traditional)")], @[@"en", L(@"English")],
        @[@"ja", L(@"Japanese")], @[@"ko", L(@"Korean")], @[@"fr", L(@"French")], @[@"de", L(@"German")],
        @[@"es", L(@"Spanish")], @[@"it", L(@"Italian")], @[@"pt", L(@"Portuguese")],
        @[@"ru", L(@"Russian")], @[@"ar", L(@"Arabic")], @[@"hi", L(@"Hindi")],
        @[@"vi", L(@"Vietnamese")], @[@"th", L(@"Thai")], @[@"id", L(@"Indonesian")]];
}

NSURL *GoogleTranslateURL(NSString *text, NSString *language) {
    if (!text.length || text.length > 5000) return nil;
    BOOL supported = NO;
    for (NSArray *entry in TranslationLanguages()) {
        if ([entry.firstObject isEqualToString:language]) {
            supported = YES;
            break;
        }
    }
    if (!supported) return nil;
    NSURLComponents *address = [NSURLComponents new];
    address.scheme = @"https";
    address.host = @"translate.google.com";
    address.path = @"/";
    address.queryItems = @[[NSURLQueryItem queryItemWithName:@"sl" value:@"auto"],
        [NSURLQueryItem queryItemWithName:@"tl" value:language],
        [NSURLQueryItem queryItemWithName:@"text" value:text],
        [NSURLQueryItem queryItemWithName:@"op" value:@"translate"]];
    address.percentEncodedQuery = [address.percentEncodedQuery stringByReplacingOccurrencesOfString:@"+" withString:@"%2B"];
    return address.URL;
}

NSString *ActionTitle(NSDictionary *action) {
    NSString *type = action[@"type"];
    if ([action[@"title"] length]) return LocalizedStoredTitle(action[@"title"]);
    if ([type isEqualToString:@"keys"]) {
        NSArray *chords = action[@"chords"];
        return chords.count ? [[chords valueForKey:@"title"] componentsJoinedByString:@" → "] : L(@"Unassigned");
    }
    if ([type isEqualToString:@"command"]) {
        return [action[@"command"] length] ? L(@"Run Shell Command") : L(@"Unassigned");
    }
    if ([type isEqualToString:@"app"]) {
        return [[action[@"path"] lastPathComponent] stringByDeletingPathExtension] ?: L(@"Unassigned");
    }
    if ([type isEqualToString:@"preview"]) return L(@"Finder Quick Look");
    if ([type isEqualToString:@"airdrop"]) return L(@"AirDrop Finder Selection");
    if ([type isEqualToString:@"maximize"]) return L(@"Maximize Window");
    if ([type isEqualToString:@"tileLeft"]) return L(@"Tile Window Left");
    if ([type isEqualToString:@"tileRight"]) return L(@"Tile Window Right");
    if ([type isEqualToString:@"copy"]) return L(@"Copy Selection");
    if ([type isEqualToString:@"translate"]) {
        for (NSArray *language in TranslationLanguages()) {
            if ([language.firstObject isEqual:action[@"language"]])
                return [NSString stringWithFormat:L(@"Translate to %@"), language.lastObject];
        }
        return L(@"Google Translate");
    }
    if ([type isEqualToString:@"disabled"]) return L(@"Disable in This Scene");
    return L(@"Unassigned");
}

NSDictionary *LoadBindings(NSUserDefaults *defaults) {
    NSDictionary *stored = [defaults dictionaryForKey:@"bindings"];
    if (stored) return stored;
    NSString *name = [defaults stringForKey:@"shortcutName"];
    if (!name.length) return @{};
    return @{@"press": @{@"type": @"keys", @"chords": @[@{
        @"code": @([defaults integerForKey:@"keyCode"]),
        @"flags": @([defaults integerForKey:@"modifiers"]), @"title": name}]}};
}

BOOL BindingsHaveDrags(NSDictionary *bindings) {
    for (Gesture gesture = GestureLeft; gesture <= GestureDown; ++gesture) {
        NSDictionary *action = bindings[GestureKey(gesture)];
        if (action && ![action[@"type"] isEqualToString:@"disabled"]) return YES;
    }
    return NO;
}

static NSString *postChord(NSDictionary *chord, BOOL test) {
    if (!CGPreflightPostEventAccess()) return L(@"macOS has not allowed shortcut delivery");
    CGEventSourceRef source = CGEventSourceCreate(kCGEventSourceStatePrivate);
    if (!source) return L(@"Could not create a keyboard event source");
    CGKeyCode code = [chord[@"code"] unsignedShortValue];
    CGEventFlags flags = [chord[@"flags"] unsignedLongLongValue] & ShortcutModifiers;
    CGEventRef down = CGEventCreateKeyboardEvent(source, code, true);
    CGEventRef up = CGEventCreateKeyboardEvent(source, code, false);
    if (down && up) {
        CGEventSetFlags(down, flags);
        CGEventSetFlags(up, flags);
        if (test) {
            CGEventSetIntegerValueField(down, kCGEventSourceUserData, ShortcutTestTag);
            CGEventSetIntegerValueField(up, kCGEventSourceUserData, ShortcutTestTag);
        }
        if (test) {
            CGEventPostToPid(NSProcessInfo.processInfo.processIdentifier, down);
            CGEventPostToPid(NSProcessInfo.processInfo.processIdentifier, up);
        } else {
            CGEventPost(kCGHIDEventTap, down);
            CGEventPost(kCGHIDEventTap, up);
        }
    }
    BOOL created = down && up;
    if (down) CFRelease(down);
    if (up) CFRelease(up);
    CFRelease(source);
    return created ? nil : L(@"Could not create keyboard events");
}

@interface ActionRunner () <NSSharingServiceDelegate>
@end

@implementation ActionRunner {
    NSMutableArray<NSDictionary *> *_sequenceQueue;
    NSUInteger _generation;
    NSSharingService *_share;
}

- (instancetype)init {
    if ((self = [super init])) _sequenceQueue = [NSMutableArray array];
    return self;
}

- (void)cancelShortcuts {
    _generation++;
    [_sequenceQueue removeAllObjects];
}

- (void)sendNextChord:(NSUInteger)index generation:(NSUInteger)generation {
    if (generation != _generation || !_sequenceQueue.count) return;
    NSDictionary *next = _sequenceQueue.firstObject;
    NSArray *chords = next[@"chords"];
    void (^completion)(NSString *) = next[@"completion"];
    BOOL test = [next[@"test"] boolValue];
    NSString *target = next[@"targetBundle"];
    NSString *error = !test && target.length && ![target isEqualToString:NSWorkspace.sharedWorkspace.frontmostApplication.bundleIdentifier]
        ? L(@"The target app is no longer in front") : postChord(chords[index], test);
    BOOL finished = error || index + 1 == chords.count;
    if (finished) {
        [_sequenceQueue removeObjectAtIndex:0];
        completion(error);
    }
    if (_sequenceQueue.count) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 120 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
            [self sendNextChord:finished ? 0 : index + 1 generation:generation];
        });
    }
}

- (void)perform:(NSDictionary *)action context:(GestureContext *)context test:(BOOL)test completion:(void (^)(NSString *))completion {
    NSString *type = action[@"type"];
    NSString *target = action[@"targetBundle"];
    if (!test && target.length && ![target isEqualToString:NSWorkspace.sharedWorkspace.frontmostApplication.bundleIdentifier]) {
        completion(L(@"Bring the target app to the front to use this shortcut"));
        return;
    }
    if ([type isEqualToString:@"preview"] || [type isEqualToString:@"copy"]) {
        BOOL preview = [type isEqualToString:@"preview"];
        if (preview && !test && ![NSWorkspace.sharedWorkspace.frontmostApplication.bundleIdentifier isEqualToString:@"com.apple.finder"]) {
            completion(L(@"Quick Look requires Finder in front"));
            return;
        }
        NSNumber *code = preview ? @49 : @8;
        NSNumber *flags = preview ? @0 : @(NSEventModifierFlagCommand);
        [self perform:@{@"type": @"keys", @"chords": @[@{@"code":code, @"flags":flags}]}
            context:context test:test completion:completion];
    } else if ([@[@"maximize", @"tileLeft", @"tileRight"] containsObject:type]) {
        WindowPlacement placement = [type isEqualToString:@"tileLeft"] ? WindowLeftHalf :
            ([type isEqualToString:@"tileRight"] ? WindowRightHalf : WindowFill);
        completion(test ? nil : [context placeWindow:placement]);
    } else if ([type isEqualToString:@"finderMenu"]) {
        if (test) completion(nil);
        else RunFinderMenu(action, context.pid, completion);
    } else if ([type isEqualToString:@"translate"]) {
        if (test) { completion(nil); return; }
        NSString *text = [[context selectedTextForTranslation]
            stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (!text.length) { completion(L(@"Select text that the app exposes to Accessibility")); return; }
        if (text.length > 5000) { completion(L(@"Select no more than 5,000 characters")); return; }
        NSURL *url = GoogleTranslateURL(text, action[@"language"]);
        if (!url) { completion(L(@"Edit the translation action and select a target language")); return; }
        completion([NSWorkspace.sharedWorkspace openURL:url] ? nil : L(@"Could not open Google Translate"));
    } else if ([type isEqualToString:@"airdrop"]) {
        if (test) { completion(nil); return; }
        if (!context.finderFiles.count) {
            completion(context.selectionError ?: L(@"Select a file in Finder before starting the gesture"));
            return;
        }
        if (_share) { completion(L(@"The AirDrop sheet is already open")); return; }
        NSSharingService *service = [NSSharingService sharingServiceNamed:NSSharingServiceNameSendViaAirDrop];
        if (![service canPerformWithItems:context.finderFiles]) { completion(L(@"AirDrop is currently unavailable")); return; }
        _share = service;
        _share.delegate = self;
        [_share performWithItems:context.finderFiles];
        completion(nil);
    } else if ([type isEqualToString:@"keys"]) {
        NSArray *chords = action[@"chords"];
        if (!chords.count) { completion(L(@"The keystroke sequence is empty")); return; }
        if (_sequenceQueue.count >= 12) { completion(L(@"The shortcut queue is busy")); return; }
        [_sequenceQueue addObject:@{@"chords": chords, @"test": @(test), @"completion": [completion copy],
            @"targetBundle": target ?: @""}];
        if (_sequenceQueue.count == 1) [self sendNextChord:0 generation:_generation];
    } else if ([type isEqualToString:@"command"]) {
        if (test) { completion(nil); return; }
        NSTask *task = [NSTask new];
        task.executableURL = [NSURL fileURLWithPath:@"/bin/zsh"];
        task.arguments = @[@"-c", action[@"command"]];
        task.currentDirectoryURL = [NSURL fileURLWithPath:NSHomeDirectory() isDirectory:YES];
        task.standardInput = NSFileHandle.fileHandleWithNullDevice;
        task.standardOutput = NSFileHandle.fileHandleWithNullDevice;
        task.standardError = NSFileHandle.fileHandleWithNullDevice;
        task.terminationHandler = ^(NSTask *finished) {
            NSString *error = finished.terminationStatus == 0 ? nil :
                [NSString stringWithFormat:L(@"Shell command exited with code %d"), finished.terminationStatus];
            dispatch_async(dispatch_get_main_queue(), ^{ completion(error); });
        };
        NSError *error;
        if (![task launchAndReturnError:&error]) completion(error.localizedDescription);
    } else if ([type isEqualToString:@"app"]) {
        if (test) { completion(nil); return; }
        NSURL *url = [NSURL fileURLWithPath:action[@"path"]];
        [NSWorkspace.sharedWorkspace openApplicationAtURL:url configuration:[NSWorkspaceOpenConfiguration configuration]
            completionHandler:^(NSRunningApplication *application, NSError *error) {
                dispatch_async(dispatch_get_main_queue(), ^{ completion(error.localizedDescription); });
            }];
    } else if (!RunSystemAction(action, test, completion)) {
        completion(L(@"This gesture is unassigned"));
    }
}
- (void)sharingService:(NSSharingService *)service didShareItems:(NSArray *)items { _share = nil; }
- (void)sharingService:(NSSharingService *)service didFailToShareItems:(NSArray *)items error:(NSError *)error { _share = nil; }
@end
