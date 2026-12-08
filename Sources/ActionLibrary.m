#import "Localization.h"
#import "ActionLibrary.h"
#import "Actions.h"
#import "MenuActions.h"
#import "SystemActions.h"

static NSArray<NSArray<NSString *> *> *Collections(void) {
    return @[@[@"all", L(@"All Collections")], @[@"tools", L(@"Action Tools")], @[@"finder", L(@"Finder Context Menu")],
        @[@"system", L(@"System & Mouse Actions")], @[@"mac", L(@"macOS Shortcuts")], @[@"finderKeys", L(@"Finder Shortcuts")], @[@"word", @"Microsoft Word"],
        @[@"excel", @"Microsoft Excel"], @[@"powerpoint", @"Microsoft PowerPoint"],
        @[@"chrome", @"Google Chrome"], @[@"safari", @"Safari"], @[@"live", L(@"Live App Menus")]];
}

static NSDictionary<NSString *, NSString *> *CollectionApps(void) {
    return @{@"finderKeys": @"com.apple.finder", @"word": @"com.microsoft.Word", @"excel": @"com.microsoft.Excel",
        @"powerpoint": @"com.microsoft.Powerpoint", @"chrome": @"com.google.Chrome", @"safari": @"com.apple.Safari"};
}

static NSArray<NSDictionary *> *LoadShortcutPresets(void) {
    NSURL *url = [NSBundle.mainBundle URLForResource:@"Shortcuts" withExtension:@"tsv"];
    if (!url) return @[];
    NSString *content = [NSString stringWithContentsOfURL:url encoding:NSUTF8StringEncoding error:nil];
    NSDictionary *apps = CollectionApps();
    NSMutableArray *actions = [NSMutableArray array];
    for (NSString *line in [content componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet]) {
        if ([line hasPrefix:@"#"]) continue;
        NSArray<NSString *> *columns = [line componentsSeparatedByString:@"\t"];
        if (columns.count != 4) continue;
        NSArray<NSString *> *combo = [columns[3] componentsSeparatedByString:@"+"];
        if (combo.count != 1 && combo.count != 2) continue;
        NSString *key = combo.lastObject;
        NSNumber *code = ShortcutKeyCode(key);
        if (!code) continue;
        NSString *mods = combo.count == 2 ? combo.firstObject : @"";
        NSEventModifierFlags flags = ([mods containsString:@"C"] ? NSEventModifierFlagCommand : 0) |
            ([mods containsString:@"S"] ? NSEventModifierFlagShift : 0) |
            ([mods containsString:@"O"] ? NSEventModifierFlagOption : 0) |
            ([mods containsString:@"T"] ? NSEventModifierFlagControl : 0);
        NSMutableDictionary *action = [@{@"type": @"keys", @"title": columns[1], @"collection": columns[0],
            @"chords": @[ShortcutChord(code.unsignedShortValue, flags, key)]} mutableCopy];
        action[@"targetBundle"] = apps[columns[0]];
        [actions addObject:action];
    }
    return actions;
}

static NSDictionary *Row(NSString *group, NSDictionary *action) {
    return @{@"group": group, @"action": action};
}

@interface ActionLibrary () <NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate>
@end

@implementation ActionLibrary {
    NSTableView *_groups;
    NSTableView *_items;
    NSSearchField *_search;
    NSPopUpButton *_runningApps;
    NSButton *_loadMenus;
    NSButton *_choose;
    NSTextField *_status;
    NSArray<NSDictionary *> *_fixedRows;
    NSArray<NSDictionary *> *_liveFinder;
    NSArray<NSDictionary *> *_liveApp;
    NSArray<NSDictionary *> *_filtered;
    NSString *_preferredApp;
    NSUInteger _generation;
    BOOL _working;
    void (^_completion)(NSDictionary *);
}

- (instancetype)initWithScene:(NSString *)scene {
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 766, 506)
        styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:NO];
    if (!(self = [super initWithWindow:window])) return nil;
    window.title = L(@"Choose an Action");
    if ([scene hasPrefix:@"app:"]) _preferredApp = [scene substringFromIndex:4];

    NSMutableArray *rows = [NSMutableArray array];
    for (NSArray *tool in @[@[@"record", L(@"Record a Keystroke Sequence")], @[@"command", L(@"Run Shell Command")],
         @[@"app", L(@"Open App")], @[@"copy", L(@"Copy Selection")], @[@"translate", L(@"Translate Selection with Google…")],
         @[@"maximize", L(@"Maximize Window")],
         @[@"tileLeft", L(@"Tile Window Left")], @[@"tileRight", L(@"Tile Window Right")],
         @[@"disabled", L(@"Disable This Action in the Scene")]]) {
        [rows addObject:Row(@"tools", @{@"type": tool[0], @"title": tool[1]})];
    }
    for (NSDictionary *action in SystemActionPresets()) [rows addObject:Row(@"system", action)];
    for (NSDictionary *action in FinderMenuPresets()) [rows addObject:Row(@"finder", action)];
    for (NSDictionary *preset in LoadShortcutPresets()) {
        NSMutableDictionary *action = [preset mutableCopy];
        [action removeObjectForKey:@"collection"];
        [rows addObject:Row(preset[@"collection"], action)];
        if ([preset[@"collection"] isEqualToString:@"mac"] &&
            [@[@"Copy", @"Cut", @"Paste", @"Undo", @"Redo", @"Minimize", @"Close Window or Tab",
                @"Switch Recent Apps", @"Lock Screen", @"Emoji and Symbols", @"Previous Input Source",
                @"Mission Control", @"Show Current App Windows", @"Move to Desktop on the Left",
                @"Move to Desktop on the Right", @"Screenshot and Recording Tools"] containsObject:preset[@"title"]])
            [rows addObject:Row(@"system", action)];
    }
    _fixedRows = rows;
    _liveFinder = [NSUserDefaults.standardUserDefaults arrayForKey:@"finderMenuCollection"] ?: @[];

    _search = [[NSSearchField alloc] initWithFrame:NSMakeRect(200, 453, 544, 29)];
    _search.placeholderString = L(@"Search actions, menus or shortcuts");
    _search.sendsSearchStringImmediately = YES;
    _search.delegate = self;
    [window.contentView addSubview:_search];

    _groups = [self tableWithFrame:NSMakeRect(20, 72, 160, 410) identifier:@"collection"];
    _groups.headerView = nil;
    _items = [self tableWithFrame:NSMakeRect(200, 91, 544, 343) identifier:@"name"];
    NSTableColumn *keys = [[NSTableColumn alloc] initWithIdentifier:@"shortcut"];
    keys.title = L(@"Shortcut");
    keys.editable = NO;
    keys.width = 130;
    keys.minWidth = 98;
    [_items addTableColumn:keys];
    [_items.tableColumns.firstObject setWidth:406];
    _items.doubleAction = @selector(choose);
    _items.target = self;

    _loadMenus = [self button:L(@"Read Finder Selection…") action:@selector(loadMenus) frame:NSMakeRect(194, 50, 178, 32)];
    _runningApps = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(198, 51, 255, 31) pullsDown:NO];
    _runningApps.target = self;
    _runningApps.action = @selector(appChanged);
    _runningApps.menu.minimumWidth = 255;
    [window.contentView addSubview:_runningApps];
    _status = [NSTextField labelWithString:@""];
    _status.frame = NSMakeRect(22, 22, 529, 22);
    _status.textColor = NSColor.secondaryLabelColor;
    _status.lineBreakMode = NSLineBreakByTruncatingTail;
    [window.contentView addSubview:_status];
    [self button:L(@"Cancel") action:@selector(cancel) frame:NSMakeRect(558, 17, 89, 32)].keyEquivalent = @"\e";
    _choose = [self button:L(@"Add Action") action:@selector(choose) frame:NSMakeRect(645, 17, 103, 32)];
    _choose.keyEquivalent = @"\r";

    [_groups reloadData];
    NSString *initial = [scene isEqualToString:@"finder"] ? @"finder" : @"all";
    for (NSString *group in CollectionApps()) {
        if (_preferredApp && [CollectionApps()[group] isEqualToString:_preferredApp]) initial = group;
    }
    NSUInteger index = [Collections() indexOfObjectPassingTest:^BOOL(NSArray *group, NSUInteger idx, BOOL *stop) {
        return [group[0] isEqualToString:initial];
    }];
    [_groups selectRowIndexes:[NSIndexSet indexSetWithIndex:index] byExtendingSelection:NO];
    [self refresh];
    window.initialFirstResponder = _search;
    return self;
}

- (NSTableView *)tableWithFrame:(NSRect)frame identifier:(NSString *)identifier {
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:frame];
    scroll.borderType = NSBezelBorder;
    scroll.hasVerticalScroller = YES;
    NSTableView *table = [[NSTableView alloc] initWithFrame:scroll.contentView.bounds];
    table.usesAlternatingRowBackgroundColors = YES;
    table.rowHeight = 24;
    table.allowsEmptySelection = [identifier isEqualToString:@"name"];
    NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:identifier];
    column.title = L(@"Action / Menu");
    column.editable = NO;
    column.width = frame.size.width - 4;
    [table addTableColumn:column];
    table.delegate = self;
    table.dataSource = self;
    scroll.documentView = table;
    [self.window.contentView addSubview:scroll];
    return table;
}

- (NSButton *)button:(NSString *)title action:(SEL)action frame:(NSRect)frame {
    NSButton *button = [NSButton buttonWithTitle:title target:self action:action];
    button.frame = frame;
    [self.window.contentView addSubview:button];
    return button;
}

- (void)beginForWindow:(NSWindow *)parent completion:(void (^)(NSDictionary *))completion {
    _completion = [completion copy];
    [parent beginSheet:self.window completionHandler:nil];
}

- (NSString *)group {
    NSInteger index = _groups.selectedRow;
    return index >= 0 ? Collections()[index][0] : @"all";
}

- (void)refresh {
    NSString *group = [self group];
    NSString *query = [_search.stringValue stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    NSMutableArray *rows = [_fixedRows mutableCopy];
    for (NSDictionary *action in _liveFinder) [rows addObject:Row(@"finder", action)];
    for (NSDictionary *action in _liveApp) [rows addObject:Row(@"live", action)];
    NSMutableArray *visible = [NSMutableArray array];
    for (NSDictionary *row in rows) {
        if (![group isEqualToString:@"all"] && ![row[@"group"] isEqualToString:group]) continue;
        NSDictionary *action = row[@"action"];
        NSString *keys = [[action[@"chords"] valueForKey:@"title"] componentsJoinedByString:@" → "] ?: @"";
        if (query.length && ![ActionTitle(action) localizedStandardContainsString:query] &&
            ![keys localizedStandardContainsString:query] && ![action[@"title"] localizedStandardContainsString:query] &&
            ![action[@"targetBundle"] localizedStandardContainsString:query]) continue;
        if (![visible containsObject:action]) [visible addObject:action];
    }
    _filtered = visible;
    [_items reloadData];
    [_items deselectAll:nil];
    _choose.enabled = NO;
    BOOL finder = [group isEqualToString:@"finder"];
    BOOL live = [group isEqualToString:@"live"];
    _runningApps.hidden = !live;
    _loadMenus.hidden = !finder && !live;
    _loadMenus.enabled = !_working;
    _loadMenus.title = live ? L(@"Read App Menu") : L(@"Read Finder Selection…");
    _loadMenus.frame = live ? NSMakeRect(459, 50, 138, 32) : NSMakeRect(194, 50, 178, 32);
    _status.stringValue = _working ? L(@"Reading menu…") :
        (visible.count ? [NSString stringWithFormat:L(@"%lu actions"), (unsigned long)visible.count] :
            (live && !query.length ? L(@"Choose a running app to read its menu shortcuts.") : L(@"No matching actions")));
}

- (NSInteger)numberOfRowsInTableView:(NSTableView *)table {
    return table == _groups ? Collections().count : _filtered.count;
}

- (id)tableView:(NSTableView *)table objectValueForTableColumn:(NSTableColumn *)column row:(NSInteger)row {
    if (table == _groups) return Collections()[row][1];
    NSDictionary *action = _filtered[row];
    if ([column.identifier isEqualToString:@"shortcut"])
        return [[action[@"chords"] valueForKey:@"title"] componentsJoinedByString:@" → "] ?: @"";
    return ActionTitle(action);
}

- (void)controlTextDidChange:(NSNotification *)notification { [self refresh]; }

- (void)tableViewSelectionDidChange:(NSNotification *)notification {
    if (notification.object == _groups) {
        if ([[self group] isEqualToString:@"live"]) [self refreshRunningApps];
        [self refresh];
    } else {
        _choose.enabled = _items.selectedRow >= 0 && !_working;
    }
}

- (void)refreshRunningApps {
    NSString *previous = [(NSRunningApplication *)_runningApps.selectedItem.representedObject bundleIdentifier] ?: _preferredApp;
    [_runningApps removeAllItems];
    NSArray *apps = [NSWorkspace.sharedWorkspace.runningApplications sortedArrayUsingComparator:^NSComparisonResult(
        NSRunningApplication *first, NSRunningApplication *second) {
        return [first.localizedName ?: @"" localizedStandardCompare:second.localizedName ?: @""];
    }];
    for (NSRunningApplication *app in apps) {
        if (!app.bundleIdentifier || app.activationPolicy != NSApplicationActivationPolicyRegular) continue;
        NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:app.localizedName ?: app.bundleIdentifier action:nil keyEquivalent:@""];
        item.representedObject = app;
        [_runningApps.menu addItem:item];
        if ([app.bundleIdentifier isEqualToString:previous]) [_runningApps selectItem:item];
    }
}

- (void)appChanged {
    _generation++;
    _working = NO;
    _liveApp = nil;
    [self refresh];
}

- (void)loadMenus {
    _working = YES;
    NSUInteger generation = ++_generation;
    [self refresh];
    if ([[self group] isEqualToString:@"finder"]) {
        NSRunningApplication *finder = [NSRunningApplication runningApplicationsWithBundleIdentifier:@"com.apple.finder"].firstObject;
        [finder activateWithOptions:NSApplicationActivateIgnoringOtherApps];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 230 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
            if (generation != self->_generation) return;
            ReadFinderMenu(^(NSArray *actions, NSString *error) {
                if (generation != self->_generation) return;
                if (!error) {
                    self->_liveFinder = actions;
                    [NSUserDefaults.standardUserDefaults setObject:actions forKey:@"finderMenuCollection"];
                }
                self->_working = NO;
                [NSApp activate];
                [self.window.sheetParent makeKeyAndOrderFront:nil];
                [self refresh];
                if (error) self->_status.stringValue = error;
            });
        });
    } else {
        NSRunningApplication *app = _runningApps.selectedItem.representedObject;
        ReadApplicationShortcuts(app.processIdentifier, ^(NSArray *actions, NSString *error) {
            if (generation != self->_generation) return;
            self->_liveApp = actions;
            self->_working = NO;
            [self refresh];
            if (error) self->_status.stringValue = error;
        });
    }
}

- (void)finish:(NSDictionary *)action {
    _generation++;
    [self.window.sheetParent endSheet:self.window];
    void (^completion)(NSDictionary *) = _completion;
    _completion = nil;
    if (completion) completion(action);
}

- (void)choose {
    NSInteger row = _items.selectedRow;
    if (!_working && row >= 0 && row < (NSInteger)_filtered.count) [self finish:_filtered[row]];
}

- (void)cancel { [self finish:nil]; }
@end
