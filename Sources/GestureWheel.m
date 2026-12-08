#import "Localization.h"
#import "GestureWheel.h"

static const CGFloat wheelSize = 304;
static const CGFloat outerRadius = 139;
CGFloat WheelCenterRadius(double distance) {
    if (!(distance >= 0.03 && distance <= 0.30)) distance = 0.08;
    return round(46 * sqrt(distance / 0.08));
}

@interface WheelView : NSView
@property (copy) NSDictionary *bindings;
@property Gesture selection;
@property CGFloat centerRadius;
@property BOOL alternate;
@property GestureCommitTiming timing;
@end

@implementation WheelView
- (void)drawRect:(NSRect)dirtyRect {
    const NSPoint center = NSMakePoint(NSMidX(self.bounds), NSMidY(self.bounds));
    const Gesture highlighted = self.selection;
    const CGFloat innerRadius = self.centerRadius;
    for (Gesture direction = GestureLeft; direction <= GestureDown; direction++) {
        CGFloat angle = 0;
        NSString *arrow;
        switch (direction) {
            case GestureLeft: angle = 180; arrow = @"←"; break;
            case GestureRight: angle = 0; arrow = @"→"; break;
            case GestureUp: angle = 90; arrow = @"↑"; break;
            default: angle = 270; arrow = @"↓"; break;
        }
        const CGFloat a = angle * M_PI / 180;
        NSDictionary *action = self.bindings[GestureKey(direction)];
        BOOL enabled = action && ![action[@"type"] isEqualToString:@"disabled"];
        NSBezierPath *sector = [NSBezierPath bezierPath];
        [sector appendBezierPathWithArcWithCenter:center radius:outerRadius startAngle:angle - 43 endAngle:angle + 43 clockwise:NO];
        [sector lineToPoint:NSMakePoint(center.x + innerRadius * cos(a + 43 * M_PI / 180),
                                          center.y + innerRadius * sin(a + 43 * M_PI / 180))];
        [sector appendBezierPathWithArcWithCenter:center radius:innerRadius startAngle:angle + 43 endAngle:angle - 43 clockwise:YES];
        [sector closePath];
        [(highlighted == direction && enabled ? NSColor.controlAccentColor :
            [NSColor.windowBackgroundColor colorWithAlphaComponent:0.96]) setFill];
        [sector fill];
        [[NSColor.separatorColor colorWithAlphaComponent:0.8] setStroke];
        [sector stroke];

        const CGFloat labelRadius = (innerRadius + outerRadius) / 2;
        const NSPoint label = NSMakePoint(center.x + labelRadius * cos(a), center.y + labelRadius * sin(a));
        NSColor *color = !enabled ? NSColor.tertiaryLabelColor : (highlighted == direction ? NSColor.whiteColor : NSColor.labelColor);
        [self drawText:arrow center:NSMakePoint(label.x, label.y + 12) size:23 color:color width:85];
        [self drawText:enabled ? ActionTitle(action) : L(@"Unassigned")
            center:NSMakePoint(label.x, label.y - 13) size:12 color:color width:85];
    }

    const CGFloat r = innerRadius - 3;
    NSBezierPath *hub = [NSBezierPath bezierPathWithOvalInRect:NSMakeRect(center.x-r, center.y-r, r*2, r*2)];
    [[NSColor.windowBackgroundColor colorWithAlphaComponent:0.96] setFill];
    [hub fill];
    [(highlighted == GesturePress ? NSColor.controlAccentColor : NSColor.separatorColor) setStroke];
    [hub stroke];
    NSString *commit = @[L(@"Back to B"), L(@"Back to A"), L(@"Lift")][self.timing];
    if (self.alternate) commit = [@"⌥ " stringByAppendingString:commit];
    [self drawText:commit center:NSMakePoint(center.x, center.y + 9)
        size:13 color:NSColor.labelColor width:74];
    [self drawText:ActionTitle(self.bindings[GestureKey(GesturePress)]) center:NSMakePoint(center.x, center.y - 12)
        size:11 color:NSColor.secondaryLabelColor width:74];

}

- (void)drawText:(NSString *)text center:(NSPoint)center size:(CGFloat)size color:(NSColor *)color width:(CGFloat)width {
    NSMutableParagraphStyle *style = [NSMutableParagraphStyle new];
    style.alignment = NSTextAlignmentCenter;
    style.lineBreakMode = NSLineBreakByTruncatingTail;
    [text drawWithRect:NSMakeRect(center.x - width/2, center.y - 11, width, 22)
        options:NSStringDrawingUsesLineFragmentOrigin | NSStringDrawingTruncatesLastVisibleLine
        attributes:@{NSFontAttributeName: [NSFont systemFontOfSize:size weight:NSFontWeightMedium],
                     NSForegroundColorAttributeName: color, NSParagraphStyleAttributeName: style} context:nil];
}
@end

@implementation GestureWheel {
    NSPanel *_window;
    WheelView *_view;
    NSPoint _openingCursor;
}

- (void)showBindings:(NSDictionary *)bindings alternate:(BOOL)alternate
              timing:(GestureCommitTiming)timing centerRadius:(CGFloat)radius at:(NSPoint)cursor {
    if (!_window) {
        _window = [[NSPanel alloc] initWithContentRect:NSMakeRect(0,0,wheelSize,wheelSize)
            styleMask:NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel
            backing:NSBackingStoreBuffered defer:NO];
        _window.backgroundColor = NSColor.clearColor;
        _window.opaque = NO;
        _window.hasShadow = NO;
        _window.ignoresMouseEvents = YES;
        _window.hidesOnDeactivate = NO;
        _window.level = NSStatusWindowLevel;
        _window.collectionBehavior = NSWindowCollectionBehaviorCanJoinAllSpaces | NSWindowCollectionBehaviorFullScreenAuxiliary;
        _view = [[WheelView alloc] initWithFrame:NSMakeRect(0,0,wheelSize,wheelSize)];
        _window.contentView = _view;
    }
    NSScreen *screen = NSScreen.mainScreen;
    for (NSScreen *candidate in NSScreen.screens) {
        if (NSPointInRect(cursor, candidate.frame)) { screen = candidate; break; }
    }
    NSRect limits = screen.visibleFrame;
    const CGFloat x = fmax(NSMinX(limits), fmin(NSMaxX(limits)-wheelSize, cursor.x-wheelSize/2));
    const CGFloat y = fmax(NSMinY(limits), fmin(NSMaxY(limits)-wheelSize, cursor.y-wheelSize/2));
    [_window setFrameOrigin:NSMakePoint(x,y)];
    _openingCursor = cursor;
    _view.selection = GesturePress;
    _view.centerRadius = radius;
    _view.timing = timing;
    [self updateBindings:bindings alternate:alternate];
    [_window orderFrontRegardless];
    [_window displayIfNeeded];
}

- (void)updateBindings:(NSDictionary *)bindings alternate:(BOOL)alternate {
    _view.bindings = bindings;
    _view.alternate = alternate;
    [_view setNeedsDisplay:YES];
}

- (Gesture)updateCursor:(NSPoint)cursor {
    if (!_window.isVisible) return GestureNone;
    NSRect frame = _window.frame;
    const CGFloat x = cursor.x - NSMidX(frame);
    const CGFloat y = cursor.y - NSMidY(frame);
    // At the screen edge the wheel is inset. A stationary force click still selects its center.
    const BOOL stationary = hypot(cursor.x - _openingCursor.x, cursor.y - _openingCursor.y) <= 2;
    Gesture selection = stationary || hypot(x, y) < _view.centerRadius ? GesturePress : gesture_direction(x, y);
    if (_view.selection != selection) {
        _view.selection = selection;
        [_view setNeedsDisplay:YES];
    }
    return selection;
}

- (void)hide { [_window orderOut:nil]; }
@end
