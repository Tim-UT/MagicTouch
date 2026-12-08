#import "SystemActions.h"
#import "Localization.h"
#import "ControlPanel.h"
#import "Scenes.h"
#import "ActionLibrary.h"
#import "GestureWheel.h"

static NSEventModifierFlags modifierForKey(unsigned short key) {
    switch (key) {
        case 54: case 55: return NSEventModifierFlagCommand;
        case 56: case 60: return NSEventModifierFlagShift;
        case 58: case 61: return NSEventModifierFlagOption;
        case 59: case 62: return NSEventModifierFlagControl;
        default: return 0;
    }
}

@implementation ControlPanel {
    NSButton *_enabled;
    NSButton *_nativeMenu;
    NSPopUpButton *_scenePicker;
    NSSegmentedControl *_wheelPicker;
    NSButton *_removeScene;
    ActionLibrary *_library;
    NSButton *_gestureButtons[5];
    NSTextField *_heading;
    NSTextField *_summary;
    NSButton *_edit;
    NSPopUpButton *_commitPicker;
    NSPopUpButton *_languagePicker;
    NSTextField *_behavior;
    NSSlider *_distance;
    NSTextField *_distanceLabel;
    NSTextField *_accessStatus;
    NSTextField *_gestureStatus;
    Gesture _selected;
    NSMutableDictionary *_bindings;
}

- (instancetype)init {
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,690,532)
        styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable backing:NSBackingStoreBuffered defer:NO];
    if (!(self = [super initWithWindow:window])) return nil;
    window.title = L(@"MagicTouch Control Panel");
    window.releasedWhenClosed = NO;
    NSView *view = window.contentView;
    _selected = GesturePress;
    NSTextField *title = [self label:L(@"Trackpad Gestures") frame:NSMakeRect(22,482,370,30)];
    title.font = [NSFont systemFontOfSize:24 weight:NSFontWeightSemibold];
    _enabled = [NSButton checkboxWithTitle:L(@"Enable gestures") target:self action:@selector(toggle)];
    _enabled.frame = NSMakeRect(512,484,150,30);
    [view addSubview:_enabled];
    _nativeMenu = [NSButton checkboxWithTitle:L(@"3D Touch Mode") target:self action:@selector(toggleNativeMenu)];
    _nativeMenu.frame = NSMakeRect(349,484,154,30);
    [view addSubview:_nativeMenu];

    _scenePicker = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(19,437,191,30) pullsDown:NO];
    _scenePicker.target = self;
    _scenePicker.action = @selector(selectScene);
    [view addSubview:_scenePicker];
    [self button:L(@"Add App Scene…") action:@selector(addApplicationScene) frame:NSMakeRect(214,436,140,32)];
    _removeScene = [self button:L(@"Remove Scene") action:@selector(removeApplicationScene) frame:NSMakeRect(352,436,96,32)];
    _wheelPicker = [NSSegmentedControl segmentedControlWithLabels:@[L(@"Standard"), @"⌥ Option"]
        trackingMode:NSSegmentSwitchTrackingSelectOne target:self action:@selector(selectScene)];
    _wheelPicker.selectedSegment = 0;
    _wheelPicker.frame = NSMakeRect(480,439,184,27);
    [view addSubview:_wheelPicker];

    for (Gesture gesture = GesturePress; gesture <= GestureDown; gesture++) {
        NSButton *button = [self button:GestureName(gesture) action:@selector(selectGesture:) frame:NSMakeRect(20, 389 - 41*(gesture - 1), 188,35)];
        button.buttonType = NSButtonTypePushOnPushOff;
        button.alignment = NSTextAlignmentLeft;
        button.tag = gesture;
        _gestureButtons[gesture - 1] = button;
    }

    _heading = [self label:@"" frame:NSMakeRect(229,399,409,26)];
    _heading.font = [NSFont systemFontOfSize:18 weight:NSFontWeightMedium];
    [self button:L(@"Choose from Library…") action:@selector(openLibrary) frame:NSMakeRect(223,355,195,34)];
    _summary = [NSTextField wrappingLabelWithString:@""];
    _summary.frame = NSMakeRect(229,284,427,63);
    _summary.selectable = YES;
    [view addSubview:_summary];
    _edit = [self button:L(@"Edit…") action:@selector(editAction) frame:NSMakeRect(224,245,120,32)];
    [self button:L(@"Clear Binding") action:@selector(clearAction) frame:NSMakeRect(350,245,110,32)];

    NSBox *line = [NSBox new];
    line.boxType = NSBoxSeparator;
    line.frame = NSMakeRect(22,221,644,1);
    [view addSubview:line];
    NSTextField *commitLabel = [self label:L(@"Confirm at") frame:NSMakeRect(24,177,75,22)];
    _commitPicker = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(104,173,241,30) pullsDown:NO];
    [_commitPicker addItemsWithTitles:@[L(@"B · Light Click"), L(@"A · Light Touch"), L(@"Finger Lift")]];
    _commitPicker.target = self;
    _commitPicker.action = @selector(saveCommitTiming);
    _commitPicker.accessibilityLabel = commitLabel.stringValue;
    [view addSubview:_commitPicker];
    _distanceLabel = [self label:@"" frame:NSMakeRect(414,178,106,20)];
    _distance = [NSSlider sliderWithValue:8 minValue:3 maxValue:30 target:self action:@selector(saveDistance)];
    _distance.continuous = NO;
    _distance.accessibilityLabel = L(@"Wheel center size");
    _distance.frame = NSMakeRect(527,177,133,22);
    [view addSubview:_distance];
    _behavior = [self label:@"" frame:NSMakeRect(24,141,630,23)];
    _behavior.textColor = NSColor.secondaryLabelColor;
    _accessStatus = [self label:@"" frame:NSMakeRect(24,99,428,23)];
    _accessStatus.lineBreakMode = NSLineBreakByTruncatingTail;
    NSTextField *languageLabel = [self label:L(@"Language") frame:NSMakeRect(459,99,64,22)];
    _languagePicker = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(525,96,138,30) pullsDown:NO];
    [_languagePicker addItemsWithTitles:@[L(@"System Default"), @"English", @"简体中文"]];
    _languagePicker.accessibilityLabel = languageLabel.stringValue;
    _languagePicker.target = self;
    _languagePicker.action = @selector(saveLanguage);
    [view addSubview:_languagePicker];

    [self button:L(@"Stage Test…") action:@selector(stage) frame:NSMakeRect(18,48,121,33)];
    [self button:L(@"Haptic Test…") action:@selector(calibration) frame:NSMakeRect(140,48,124,33)];
    [self button:L(@"Pressure Map…") action:@selector(pressureMap) frame:NSMakeRect(265,48,130,33)];
    [self button:L(@"Add Examples") action:@selector(fillExamples) frame:NSMakeRect(396,48,133,33)];
    [self button:L(@"Accessibility…") action:@selector(permission) frame:NSMakeRect(530,48,140,33)];
    _gestureStatus = [self label:@"" frame:NSMakeRect(24,18,512,22)];
    _gestureStatus.textColor = NSColor.secondaryLabelColor;
    _gestureStatus.lineBreakMode = NSLineBreakByTruncatingTail;
    [self button:L(@"Recheck Access") action:@selector(recheck) frame:NSMakeRect(534,12,136,32)];
    [self reload];
    [window center];
    return self;
}

- (NSTextField *)label:(NSString *)text frame:(NSRect)frame {
    NSTextField *label = [NSTextField labelWithString:text];
    label.frame = frame;
    [self.window.contentView addSubview:label];
    return label;
}

- (NSButton *)button:(NSString *)title action:(SEL)action frame:(NSRect)frame {
    NSButton *button = [NSButton buttonWithTitle:title target:self action:action];
    button.frame = frame;
    [self.window.contentView addSubview:button];
    return button;
}

- (void)reload {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    NSString *language = [defaults stringForKey:InterfaceLanguageKey];
    [_languagePicker selectItemAtIndex:[language isEqualToString:@"en"] ? 1 :
        ([language isEqualToString:@"zh-Hans"] ? 2 : 0)];
    NSDictionary *scenes = LoadScenes(defaults);
    PopulateScenePicker(_scenePicker, LoadApplicationScenes(defaults));
    NSString *scene = [self sceneKey];
    BOOL alternate = _wheelPicker.selectedSegment == 1;
    _removeScene.enabled = [scene hasPrefix:@"app:"];
    _bindings = [scenes[WheelSceneKey(scene, alternate)] mutableCopy] ?: [NSMutableDictionary dictionary];
    _enabled.state = [defaults boolForKey:@"enabled"] ? NSControlStateValueOn : NSControlStateValueOff;
    BOOL nativeMenu = [defaults boolForKey:@"nativeContextMenuMode"];
    _nativeMenu.state = nativeMenu ? NSControlStateValueOn : NSControlStateValueOff;
    _distance.enabled = !nativeMenu;
    _behavior.stringValue = nativeMenu ?
        L(@"Press to C for the native menu. Move to an item, then release to choose it.") :
        L(@"Press to C for the wheel. Hold ⌥ to switch, release to confirm, or press Esc to cancel.");
    [_commitPicker selectItemAtIndex:gesture_commit_timing([defaults integerForKey:@"gestureCommitTiming"])];
    _distance.doubleValue = [defaults doubleForKey:@"dragDistance"] * 100;
    _distanceLabel.stringValue = [NSString stringWithFormat:L(@"Center %.0f pt"), WheelCenterRadius(_distance.doubleValue / 100)];
    for (Gesture gesture = GesturePress; gesture <= GestureDown; gesture++) {
        NSButton *button = _gestureButtons[gesture - 1];
        NSDictionary *action = _bindings[GestureKey(gesture)];
        button.state = gesture == _selected ? NSControlStateValueOn : NSControlStateValueOff;
        button.title = [NSString stringWithFormat:@"%@%@", GestureName(gesture), action ? L(@" · Bound") : @""];
    }
    NSDictionary *action = _bindings[GestureKey(_selected)];
    NSString *type = action[@"type"];
    _heading.stringValue = GestureName(_selected);
    NSDictionary *inherited = BindingsForScene(scenes, scene, alternate)[GestureKey(_selected)];
    NSString *summary = action[@"command"] ?: action[@"path"] ?: (action ? ActionTitle(action) :
        (inherited ? [NSString stringWithFormat:L(@"Default · %@"), ActionTitle(inherited)] : L(@"Unassigned")));
    NSArray *chords = action[@"chords"] ?: inherited[@"chords"];
    if (chords.count && [((action ?: inherited)[@"title"]) length]) {
        NSString *keys = [[chords valueForKey:@"title"] componentsJoinedByString:@" → "];
        summary = [NSString stringWithFormat:@"%@   %@", summary, keys];
    }
    NSString *argument = action[@"resource"] ?: action[@"url"] ?: action[@"shortcutName"];
    if ([type isEqualToString:@"pointerSpeed"] && action[@"speed"])
        argument = [NSString localizedStringWithFormat:@"%.2f", [action[@"speed"] doubleValue]];
    if (argument.length) summary = [NSString stringWithFormat:@"%@  ·  %@", summary, argument];
    _summary.stringValue = summary;
    _edit.enabled = [@[@"keys", @"command", @"app", @"translate"] containsObject:type] || SystemActionNeedsSettings(type);
}

- (NSString *)sceneKey { return _scenePicker.selectedItem.representedObject ?: SceneKey(SceneDefault); }
- (void)selectScene { [self reload]; }
- (void)selectGesture:(NSButton *)sender { _selected = sender.tag; [self reload]; }
- (void)toggle {
    [NSUserDefaults.standardUserDefaults setBool:_enabled.state == NSControlStateValueOn forKey:@"enabled"];
    if (self.settingsChanged) self.settingsChanged();
}
- (void)toggleNativeMenu {
    [NSUserDefaults.standardUserDefaults setBool:_nativeMenu.state == NSControlStateValueOn forKey:@"nativeContextMenuMode"];
    if (self.settingsChanged) self.settingsChanged();
}
- (void)saveDistance {
    [NSUserDefaults.standardUserDefaults setDouble:round(_distance.doubleValue) / 100 forKey:@"dragDistance"];
    if (self.settingsChanged) self.settingsChanged();
    [self reload];
}

- (void)saveCommitTiming {
    [NSUserDefaults.standardUserDefaults setInteger:_commitPicker.indexOfSelectedItem forKey:@"gestureCommitTiming"];
    if (self.settingsChanged) self.settingsChanged();
}

- (void)saveLanguage {
    NSInteger index = _languagePicker.indexOfSelectedItem;
    if (index < 0) return;
    [NSUserDefaults.standardUserDefaults setObject:@[@"system", @"en", @"zh-Hans"][index]
                                           forKey:InterfaceLanguageKey];
    if (self.languageChanged) self.languageChanged();
}

- (void)setAction:(NSDictionary *)action {
    NSString *key = GestureKey(_selected);
    if (action) _bindings[key] = action;
    else [_bindings removeObjectForKey:key];
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    NSMutableDictionary *scenes = [LoadScenes(defaults) mutableCopy];
    scenes[WheelSceneKey([self sceneKey], _wheelPicker.selectedSegment == 1)] = [_bindings copy];
    [defaults setObject:scenes forKey:@"sceneBindings"];
    if (self.settingsChanged) self.settingsChanged();
    [self reload];
}

- (void)clearAction { [self setAction:nil]; }
- (void)openLibrary {
    if (_library) return;
    _library = [[ActionLibrary alloc] initWithScene:[self sceneKey]];
    __weak ControlPanel *weakSelf = self;
    [_library beginForWindow:self.window completion:^(NSDictionary *action) {
        ControlPanel *panel = weakSelf;
        if (!panel) return;
        panel->_library = nil;
        if (!action) return;
        NSString *type = action[@"type"];
        if ([@[@"record", @"command", @"app", @"translate"] containsObject:type] || SystemActionNeedsSettings(type)) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if ([type isEqualToString:@"record"]) [panel recordKeys];
                else if ([type isEqualToString:@"command"]) [panel editCommand];
                else if ([type isEqualToString:@"translate"]) [panel editTranslation];
                else if ([type isEqualToString:@"app"]) [panel chooseApplication];
                else [panel editSystemAction:action];
            });
        } else {
            [panel setAction:action];
        }
    }];
}

- (void)editAction {
    NSDictionary *action = _bindings[GestureKey(_selected)];
    NSString *type = action[@"type"];
    if ([type isEqualToString:@"keys"]) [self recordKeys];
    else if ([type isEqualToString:@"command"]) [self editCommand];
    else if ([type isEqualToString:@"app"]) [self chooseApplication];
    else if ([type isEqualToString:@"translate"]) [self editTranslation];
    else if (SystemActionNeedsSettings(type)) [self editSystemAction:action];
}

- (void)editSystemAction:(NSDictionary *)action {
    NSString *type = action[@"type"];
    NSMutableDictionary *configured = [action mutableCopy];
    if ([@[@"openFile", @"openFolder"] containsObject:type]) {
        NSOpenPanel *picker = [NSOpenPanel openPanel];
        picker.title = ActionTitle(action);
        picker.canChooseDirectories = [type isEqualToString:@"openFolder"];
        picker.canChooseFiles = !picker.canChooseDirectories;
        if ([action[@"resource"] length])
            picker.directoryURL = [[NSURL fileURLWithPath:action[@"resource"]] URLByDeletingLastPathComponent];
        if ([picker runModal] != NSModalResponseOK) return;
        configured[@"resource"] = picker.URL.path;
        [self setAction:configured];
        return;
    }

    NSAlert *alert = [NSAlert new];
    alert.messageText = ActionTitle(action);
    [alert addButtonWithTitle:L(@"Save")];
    [alert addButtonWithTitle:L(@"Cancel")];
    if ([type isEqualToString:@"advancedClick"]) {
        NSView *options = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 330, 72)];
        NSPopUpButton *button = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(0, 38, 190, 29) pullsDown:NO];
        button.accessibilityLabel = L(@"Mouse Button");
        [button addItemsWithTitles:@[L(@"Left Click"), L(@"Right Click"), L(@"Middle Click")]];
        [button selectItemAtIndex:[action[@"button"] integerValue]];
        [options addSubview:button];
        NSArray *labels = @[@"⌘", @"⌥", @"⌃", @"⇧"];
        const NSEventModifierFlags modifiers[] = {NSEventModifierFlagCommand, NSEventModifierFlagOption,
            NSEventModifierFlagControl, NSEventModifierFlagShift};
        NSMutableArray<NSButton *> *boxes = [NSMutableArray array];
        for (NSUInteger i = 0; i < labels.count; i++) {
            NSButton *box = [NSButton checkboxWithTitle:labels[i] target:nil action:nil];
            box.frame = NSMakeRect(8 + 73 * i, 6, 68, 23);
            box.state = ([action[@"flags"] unsignedLongLongValue] & modifiers[i]) ? NSControlStateValueOn : NSControlStateValueOff;
            [options addSubview:box];
            [boxes addObject:box];
        }
        alert.accessoryView = options;
        if ([alert runModal] != NSAlertFirstButtonReturn) return;
        NSEventModifierFlags flags = 0;
        for (NSUInteger i = 0; i < boxes.count; i++)
            if (boxes[i].state == NSControlStateValueOn) flags |= modifiers[i];
        configured[@"button"] = @(button.indexOfSelectedItem);
        configured[@"flags"] = @(flags);
    } else if ([type isEqualToString:@"pointerSpeed"]) {
        alert.informativeText = L(@"Sets the system mouse tracking speed (0–3).");
        NSSlider *speed = [NSSlider sliderWithValue:[(action[@"speed"] ?: @1) doubleValue] minValue:0 maxValue:3 target:nil action:nil];
        speed.frame = NSMakeRect(0, 0, 300, 29);
        speed.accessibilityLabel = L(@"Mouse Pointer Speed");
        alert.accessoryView = speed;
        if ([alert runModal] != NSAlertFirstButtonReturn) return;
        configured[@"speed"] = @(speed.doubleValue);
    } else {
        BOOL website = [type isEqualToString:@"openURL"];
        NSString *key = website ? @"url" : @"shortcutName";
        if (website) alert.informativeText = L(@"Enter a full HTTPS or HTTP address.");
        else if ([action[@"title"] isEqual:@"Do Not Disturb via Shortcut…"])
            alert.informativeText = L(@"In Shortcuts, create a shortcut with a Set Focus action for Do Not Disturb. Enter its name here.");
        else alert.informativeText = L(@"Enter the name of an existing shortcut from the Shortcuts app.");
        NSTextField *input = [[NSTextField alloc] initWithFrame:NSMakeRect(0, 0, 340, 26)];
        input.stringValue = action[key] ?: @"";
        input.placeholderString = website ? @"https://example.com" : L(@"Shortcut Name");
        alert.accessoryView = input;
        alert.window.initialFirstResponder = input;
        if ([alert runModal] != NSAlertFirstButtonReturn) return;
        NSString *value = [input.stringValue stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (!value.length || (website && !SystemActionWebURL(value))) {
            _accessStatus.stringValue = website ? L(@"Enter a full HTTPS or HTTP address.") : L(@"Enter the name of a shortcut");
            return;
        }
        configured[key] = value;
    }
    [self setAction:configured];
}

- (void)editTranslation {
    NSAlert *alert = [NSAlert new];
    alert.messageText = L(@"Google Translate");
    alert.informativeText = L(@"This gesture sends your selected text to Google Translate and opens the result in your browser. The source language is detected automatically.");
    NSPopUpButton *languages = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(0, 0, 270, 29) pullsDown:NO];
    languages.accessibilityLabel = L(@"Target Language");
    NSDictionary *current = _bindings[GestureKey(_selected)];
    NSString *selected = current[@"language"] ?: @"zh-CN";
    for (NSArray *language in TranslationLanguages()) {
        NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:language.lastObject action:nil keyEquivalent:@""];
        item.representedObject = language.firstObject;
        [languages.menu addItem:item];
        if ([selected isEqual:language.firstObject]) [languages selectItem:item];
    }
    alert.accessoryView = languages;
    [alert addButtonWithTitle:L(@"Save")];
    [alert addButtonWithTitle:L(@"Cancel")];
    if ([alert runModal] == NSAlertFirstButtonReturn && languages.selectedItem.representedObject)
        [self setAction:@{@"type": @"translate", @"language": languages.selectedItem.representedObject}];
}
- (NSURL *)pickApplication {
    NSOpenPanel *picker = [NSOpenPanel openPanel];
    picker.directoryURL = [NSURL fileURLWithPath:@"/Applications" isDirectory:YES];
    picker.treatsFilePackagesAsDirectories = NO;
    picker.prompt = L(@"Choose App");
    if ([picker runModal] != NSModalResponseOK) return nil;
    if ([picker.URL.pathExtension.lowercaseString isEqualToString:@"app"]) return picker.URL;
    _accessStatus.stringValue = L(@"Select a macOS .app bundle");
    return nil;
}

- (void)addApplicationScene {
    NSURL *url = [self pickApplication];
    if (!url) return;
    NSString *identifier = [NSBundle bundleWithURL:url].bundleIdentifier;
    if (!identifier.length || [identifier isEqualToString:NSBundle.mainBundle.bundleIdentifier]) {
        _accessStatus.stringValue = L(@"Select another app with a bundle identifier");
        return;
    }
    NSString *name;
    [url getResourceValue:&name forKey:NSURLLocalizedNameKey error:nil];
    name = [(name ?: url.lastPathComponent) stringByDeletingPathExtension];
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    NSMutableDictionary *applications = [LoadApplicationScenes(defaults) mutableCopy];
    applications[identifier] = name;
    [defaults setObject:applications forKey:@"applicationScenes"];
    PopulateScenePicker(_scenePicker, applications);
    [_scenePicker selectItemAtIndex:[_scenePicker indexOfItemWithRepresentedObject:ApplicationSceneKey(identifier)]];
    if (self.settingsChanged) self.settingsChanged();
    [self reload];
}

- (void)removeApplicationScene {
    NSString *scene = [self sceneKey];
    if (![scene hasPrefix:@"app:"]) return;
    NSAlert *confirmation = [NSAlert new];
    confirmation.messageText = [NSString stringWithFormat:L(@"Remove the %@ scene?"), _scenePicker.selectedItem.title];
    confirmation.informativeText = L(@"This removes the app’s standard and Option wheel bindings.");
    [confirmation addButtonWithTitle:L(@"Cancel")];
    [confirmation addButtonWithTitle:L(@"Remove")];
    if ([confirmation runModal] != NSAlertSecondButtonReturn) return;
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    NSMutableDictionary *applications = [LoadApplicationScenes(defaults) mutableCopy];
    NSMutableDictionary *scenes = [LoadScenes(defaults) mutableCopy];
    [applications removeObjectForKey:[scene substringFromIndex:4]];
    [scenes removeObjectForKey:scene];
    [scenes removeObjectForKey:WheelSceneKey(scene, YES)];
    [defaults setObject:applications forKey:@"applicationScenes"];
    [defaults setObject:scenes forKey:@"sceneBindings"];
    if (self.settingsChanged) self.settingsChanged();
    [self reload];
}

- (void)showAccessStatus:(NSString *)status ready:(BOOL)ready gestureStatus:(NSString *)gestureStatus {
    _accessStatus.stringValue = status;
    _accessStatus.toolTip = status;
    _accessStatus.textColor = ready ? NSColor.labelColor : NSColor.systemOrangeColor;
    _gestureStatus.stringValue = gestureStatus;
    _gestureStatus.toolTip = gestureStatus;
}

- (void)recheck { if (self.recheckAccess) self.recheckAccess(); }
- (void)stage { if (self.openStageTest) self.openStageTest(); }
- (void)calibration { if (self.openCalibration) self.openCalibration(); }
- (void)pressureMap { if (self.openPressureMap) self.openPressureMap(); }
- (void)permission { if (self.requestAccess) self.requestAccess(); }

- (void)fillExamples {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    NSMutableDictionary *scenes = [LoadScenes(defaults) mutableCopy];
    NSDictionary *examples = @{@"text": @{@"press": @{@"type": @"copy"}},
        @"window": @{@"press": @{@"type": @"maximize"}},
        @"finder": @{@"press": @{@"type": @"preview"}, @"right": @{@"type": @"airdrop"}}};
    for (NSString *scene in examples) {
        NSMutableDictionary *bindings = [examples[scene] mutableCopy];
        [bindings addEntriesFromDictionary:scenes[scene] ?: @{}];
        scenes[scene] = [bindings copy];
    }
    [defaults setObject:scenes forKey:@"sceneBindings"];
    if (self.settingsChanged) self.settingsChanged();
    [self reload];
}

- (void)recordKeys {
    NSAlert *alert = [NSAlert new];
    alert.messageText = L(@"Record a Keystroke Sequence");
    alert.informativeText = L(@"Press modifiers one at a time. Each regular key completes a chord. Add more chords or click Save.");
    [alert addButtonWithTitle:L(@"Save")];
    [alert addButtonWithTitle:L(@"Cancel")];
    [alert addButtonWithTitle:L(@"Record Again")];
    alert.buttons.firstObject.keyEquivalent = @"";
    alert.buttons[1].keyEquivalent = @"";
    alert.buttons.firstObject.enabled = NO;
    NSTextField *preview = [NSTextField wrappingLabelWithString:L(@"Waiting for keystrokes")];
    preview.frame = NSMakeRect(0, 0, 410, 68);
    alert.accessoryView = preview;

    NSMutableArray *chords = [NSMutableArray array];
    __block NSEventModifierFlags pending = 0;
    __block NSEventModifierFlags held = 0;
    id monitor = [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskKeyDown | NSEventMaskFlagsChanged
        handler:^NSEvent *(NSEvent *event) {
            if (event.window != alert.window) return event;
            NSEventModifierFlags current = event.modifierFlags & ShortcutModifiers;
            if (event.type == NSEventTypeFlagsChanged) {
                NSEventModifierFlags key = modifierForKey(event.keyCode);
                if (key && (current & key) && !(held & key)) pending ^= key;
                held = current;
            } else if (!event.isARepeat && chords.count < 16) {
                NSEventModifierFlags flags = pending | current;
                [chords addObject:@{@"code": @(event.keyCode), @"flags": @(flags),
                    @"title": ShortcutChordTitle(event.keyCode, flags, event.charactersIgnoringModifiers)}];
                pending = 0;
            }
            NSString *sequence = [[chords valueForKey:@"title"] componentsJoinedByString:@" → "];
            NSString *modifiers = ShortcutChordTitle(UINT16_MAX, pending, nil);
            preview.stringValue = [NSString stringWithFormat:@"%@%@%@", sequence,
                sequence.length && modifiers.length ? @" → " : @"", modifiers];
            alert.buttons.firstObject.enabled = chords.count > 0 && pending == 0;
            return nil;
        }];

    NSModalResponse answer;
    while ((answer = [alert runModal]) == NSAlertThirdButtonReturn) {
        [chords removeAllObjects];
        pending = held = 0;
        preview.stringValue = L(@"Waiting for keystrokes");
        alert.buttons.firstObject.enabled = NO;
    }
    if (monitor) [NSEvent removeMonitor:monitor];
    if (answer == NSAlertFirstButtonReturn && chords.count && !pending)
        [self setAction:@{@"type": @"keys", @"chords": [chords copy]}];
}

- (void)editCommand {
    NSAlert *alert = [NSAlert new];
    alert.messageText = L(@"Run Shell Command");
    alert.informativeText = L(@"This gesture runs the command with /bin/zsh in your home directory. Multiple lines are supported.");
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0,0,440,133)];
    scroll.borderType = NSBezelBorder;
    scroll.hasVerticalScroller = YES;
    NSTextView *script = [[NSTextView alloc] initWithFrame:scroll.contentView.bounds];
    script.font = [NSFont monospacedSystemFontOfSize:13 weight:NSFontWeightRegular];
    script.automaticQuoteSubstitutionEnabled = NO;
    script.automaticDashSubstitutionEnabled = NO;
    script.string = _bindings[GestureKey(_selected)][@"command"] ?: @"";
    scroll.documentView = script;
    alert.accessoryView = scroll;
    [alert addButtonWithTitle:L(@"Save")];
    alert.buttons.firstObject.keyEquivalent = @"";
    [alert addButtonWithTitle:L(@"Cancel")];
    [alert.window setInitialFirstResponder:script];
    if ([alert runModal] == NSAlertFirstButtonReturn &&
        [script.string stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].length) {
        [self setAction:@{@"type": @"command", @"command": [script.string copy]}];
    }
}

- (void)chooseApplication {
    NSURL *url = [self pickApplication];
    if (url) [self setAction:@{@"type": @"app", @"path": url.path}];
}
@end
