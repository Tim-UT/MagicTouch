#import "Localization.h"
#import "GestureWheel.h"
#import "MagicTouchGlass-Swift.h"

static const CGFloat wheelSize = 320;
static const CGFloat outerRadius = 154;
CGFloat WheelCenterRadius(double distance) {
    if (!(distance >= 0.03 && distance <= 0.30)) distance = 0.08;
    return 70.4 + (sqrt(distance / 0.08) - 1) * 32;
}

@interface WheelView : NSView
@property (copy) NSDictionary *bindings;
@property Gesture selection;
@property CGFloat centerRadius;
@end

@implementation WheelView
- (void)drawRect:(NSRect)dirtyRect {
    const NSPoint center = NSMakePoint(NSMidX(self.bounds), NSMidY(self.bounds));
    const Gesture highlighted = self.selection;
    const CGFloat innerRadius = self.centerRadius;
    for (Gesture direction = GestureLeft; direction <= GestureDown; direction++) {
        const CGFloat radius = (innerRadius + outerRadius) / 2;
        NSPoint label = center;
        NSString *arrow;
        switch (direction) {
            case GestureLeft:  label.x -= radius; arrow = @"←"; break;
            case GestureRight: label.x += radius; arrow = @"→"; break;
            case GestureUp:    label.y += radius; arrow = @"↑"; break;
            default:           label.y -= radius; arrow = @"↓"; break;
        }
        NSDictionary *action = self.bindings[GestureKey(direction)];
        BOOL enabled = action && ![action[@"type"] isEqualToString:@"disabled"];
        CGFloat opacity = enabled ? (highlighted == direction ? 1 : 0.94) : 0.65;
        NSColor *color = [NSColor.whiteColor colorWithAlphaComponent:opacity];
        [self drawText:arrow center:NSMakePoint(label.x, label.y + 10) size:20 color:color width:60];
        [self drawText:enabled ? ActionTitle(action) : L(@"Unassigned")
            center:NSMakePoint(label.x, label.y - 11) size:10 color:color width:74];
    }
}

- (void)drawText:(NSString *)text center:(NSPoint)center size:(CGFloat)size color:(NSColor *)color width:(CGFloat)width {
    NSMutableParagraphStyle *style = [NSMutableParagraphStyle new];
    style.alignment = NSTextAlignmentCenter;
    style.lineBreakMode = NSLineBreakByTruncatingTail;
    const NSRect bounds = NSMakeRect(center.x - width/2, center.y - 11, width, 22);
    [text drawWithRect:bounds
        options:NSStringDrawingUsesLineFragmentOrigin | NSStringDrawingTruncatesLastVisibleLine
        attributes:@{NSFontAttributeName: [NSFont systemFontOfSize:size weight:NSFontWeightSemibold],
                     NSForegroundColorAttributeName: color,
                     NSBackgroundColorAttributeName: [NSColor.blackColor colorWithAlphaComponent:0.72],
                     NSParagraphStyleAttributeName: style} context:nil];
}
@end

@interface GestureWheelPanel : NSPanel
@end

@implementation GestureWheelPanel
- (BOOL)canBecomeKeyWindow { return YES; }
@end

@implementation GestureWheel {
    NSPanel *_window;
    WheelView *_view;
    MagicTouchGlassAnnulusView *_glass;
    NSPoint _openingCursor;
    BOOL _changingKeyWindow;
}

- (void)showBindings:(NSDictionary *)bindings alternate:(BOOL)alternate
              timing:(GestureCommitTiming)timing centerRadius:(CGFloat)radius at:(NSPoint)cursor
          preferActiveAppearance:(BOOL)preferActiveAppearance {
    if (!_window) {
        _window = [[GestureWheelPanel alloc] initWithContentRect:NSMakeRect(0,0,wheelSize,wheelSize)
            styleMask:NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel
            backing:NSBackingStoreBuffered defer:NO];
        _window.backgroundColor = NSColor.clearColor;
        _window.opaque = NO;
        _window.hasShadow = NO;
        _window.ignoresMouseEvents = YES;
        _window.hidesOnDeactivate = NO;
        _window.level = NSStatusWindowLevel;
        _window.collectionBehavior = NSWindowCollectionBehaviorCanJoinAllSpaces | NSWindowCollectionBehaviorFullScreenAuxiliary;
        NSView *content = [[NSView alloc] initWithFrame:NSMakeRect(0,0,wheelSize,wheelSize)];
        const CGFloat inset = wheelSize / 2 - outerRadius;
        NSRect glassFrame = NSMakeRect(inset, inset, 2 * outerRadius, 2 * outerRadius);
        _glass = [[MagicTouchGlassAnnulusView alloc] initWithFrame:glassFrame];
        [content addSubview:_glass];
        _view = [[WheelView alloc] initWithFrame:content.bounds];
        [content addSubview:_view];
        _window.contentView = content;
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
    _glass.innerRadius = radius;
    [self updateBindings:bindings alternate:alternate];
    _changingKeyWindow = preferActiveAppearance;
    [_window orderFrontRegardless];
    // Make only the nonactivating panel key. The current app stays frontmost.
    if (preferActiveAppearance) [_window makeKeyWindow];
    _changingKeyWindow = NO;
    [_window displayIfNeeded];
}

- (void)updateBindings:(NSDictionary *)bindings alternate:(BOOL)alternate {
    _view.bindings = bindings;
    [_view setNeedsDisplay:YES];
}

- (Gesture)updateCursor:(NSPoint)cursor {
    if (!_window.isVisible) return GestureNone;
    NSRect frame = _window.frame;
    const CGFloat x = cursor.x - NSMidX(frame);
    const CGFloat y = cursor.y - NSMidY(frame);
    // At the screen edge the wheel is inset. A stationary force click still selects its center.
    const BOOL stationary = hypot(cursor.x - _openingCursor.x, cursor.y - _openingCursor.y) <= 2;
    const CGFloat distance = hypot(x, y);
    Gesture selection = GestureNone;
    if (stationary || distance < _view.centerRadius) selection = GesturePress;
    else if (distance <= outerRadius) selection = gesture_direction(x, y);
    if (_view.selection != selection) {
        _view.selection = selection;
        [_view setNeedsDisplay:YES];
    }
    return selection;
}

- (BOOL)ownsKeyboardFocus {
    return _changingKeyWindow || _window.isKeyWindow;
}

- (void)hide {
    BOOL wasKey = _window.isKeyWindow;
    _changingKeyWindow = wasKey;
    [_window orderOut:nil];
    _changingKeyWindow = NO;
}
@end
