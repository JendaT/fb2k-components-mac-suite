//
//  SimPlaylistWelcomeSheet.mm
//  foo_simplaylist_mac
//
//  See SimPlaylistWelcomeSheet.h.
//

#import "SimPlaylistWelcomeSheet.h"

#include "simplaylist/DisplayStyleOptions.h"
#include "../Core/CoreNames.h"

#include <algorithm>
#include <cmath>

using namespace simplaylist;

namespace {

constexpr CGFloat kSheetWidth = 480;
constexpr CGFloat kMargin = 20;
constexpr CGFloat kLabelWidth = 76;   // "Style:", "Row size:", "Tile size:", right-aligned
constexpr CGFloat kPopupWidth = 220;
constexpr CGFloat kButtonMinWidth = 84;

// A label's height at width, wrapped as it draws.
CGFloat fittedHeight(NSTextField *field, CGFloat width) {
    return std::ceil([field.cell cellSizeForBounds:NSMakeRect(0, 0, width, CGFLOAT_MAX)].height);
}

NSTextField *wrappingLabel(const char *text, NSFont *font, NSColor *color) {
    NSTextField *field = [NSTextField wrappingLabelWithString:@(text)];
    field.font = font;
    field.textColor = color;
    field.selectable = NO;
    return field;
}

// Command-period: the period with Command and nothing else.
bool isCommandPeriod(NSEvent *event) {
    if (event.type != NSEventTypeKeyDown) return false;
    const NSEventModifierFlags flags = event.modifierFlags & NSEventModifierFlagDeviceIndependentFlagsMask &
                                       ~(NSEventModifierFlagCapsLock | NSEventModifierFlagNumericPad |
                                         NSEventModifierFlagFunction);
    return flags == NSEventModifierFlagCommand && [event.charactersIgnoringModifiers isEqualToString:@"."];
}

// The Style pop-up's item for a style, -1 for one it doesn't offer.
NSInteger styleItem(long style) {
    for (std::size_t item = 0; item < kDisplayStylePrefsStyleCount; item++) {
        if (kDisplayStylePrefsStyles[item] == style) return (NSInteger)item;
    }
    return -1;
}

// Counts a key event in progress for as long as it lives, whatever unwinds.
struct KeyDepth {
    explicit KeyDepth(NSInteger &depth) : m_depth(depth) { m_depth++; }
    ~KeyDepth() { m_depth--; }
    KeyDepth(const KeyDepth &) = delete;
    KeyDepth &operator=(const KeyDepth &) = delete;
    NSInteger &m_depth;
};

}  // namespace

// Top-down layout, as Preferences' boxes are built.
@interface SimPlaylistWelcomeContentView : NSView
@end

@implementation SimPlaylistWelcomeContentView
- (BOOL)isFlipped {
    return YES;
}
@end

@interface SimPlaylistWelcomeSheet ()
- (void)skipFromKey;
@end

// The sheet's window. It counts the key events it is handling, so a button's action can tell a key from a click, and
// takes Command-period and cancelOperation: as Skip.
@interface SimPlaylistWelcomeWindow : NSWindow
@property (nonatomic, weak) SimPlaylistWelcomeSheet *welcomeSheet;
@property (nonatomic, readonly) BOOL handlingKey;
#if SIMPLAYLIST_PROBE
- (void)probeAsKey:(void (^)(void))block;
#endif
@end

@implementation SimPlaylistWelcomeWindow {
    NSInteger _keyDepth;
}

- (BOOL)handlingKey {
    return _keyDepth > 0;
}

- (void)sendEvent:(NSEvent *)event {
    if (event.type != NSEventTypeKeyDown) {
        [super sendEvent:event];
        return;
    }
    KeyDepth depth(_keyDepth);
    [super sendEvent:event];
}

- (BOOL)performKeyEquivalent:(NSEvent *)event {
    KeyDepth depth(_keyDepth);
    if (isCommandPeriod(event)) {
        [self.welcomeSheet skipFromKey];
        return YES;
    }
    return [super performKeyEquivalent:event];
}

- (void)cancelOperation:(id)sender {
    [self.welcomeSheet skipFromKey];
}

#if SIMPLAYLIST_PROBE
// What the block does counts as a key's, as a button's action inside -sendEvent: does.
- (void)probeAsKey:(void (^)(void))block {
    KeyDepth depth(_keyDepth);
    block();
}
#endif

@end

@implementation SimPlaylistWelcomeSheet {
    WelcomeValues _values;
    SimPlaylistWelcomeCompletion _completion;
    __weak NSWindow *_parent;
    BOOL _begun;
    BOOL _ended;
    BOOL _delivered;
    WelcomeOutcome _outcome;
    WelcomeValues _endValues;
    SimPlaylistWelcomeVia _via;
}

- (instancetype)initWithValues:(WelcomeValues)values {
    SimPlaylistWelcomeWindow *window =
        [[SimPlaylistWelcomeWindow alloc] initWithContentRect:NSMakeRect(0, 0, kSheetWidth, 400)
                                                    styleMask:NSWindowStyleMaskTitled
                                                      backing:NSBackingStoreBuffered
                                                        defer:YES];
    self = [super initWithWindow:window];
    if (self) {
        // As the controls can hold them.
        _values = welcomePreselection({values.style, values.rowSize, values.tileSize});
        window.welcomeSheet = self;
        window.releasedWhenClosed = NO;
        // AppKit refuses -[NSApplication terminate:] while a window that prevents it is modal, a sheet included, and asks
        // nobody: Quit, a logout or the host's restart would do nothing with the sheet up. Without that, the quit goes on,
        // and stopWelcome() at the host's quit ends the sheet as Closed (p8-design 4.1), so it shows next launch.
        window.preventsApplicationTerminationWhenModal = NO;
        window.title = @(kWelcomeTitle);
        [self buildControlsIn:window];
        [self showValues];
    }
    return self;
}

#pragma mark - Layout

- (void)buildControlsIn:(NSWindow *)window {
    SimPlaylistWelcomeContentView *content =
        [[SimPlaylistWelcomeContentView alloc] initWithFrame:NSMakeRect(0, 0, kSheetWidth, 400)];
    NSFont *body = [NSFont systemFontOfSize:[NSFont systemFontSize]];
    NSFont *bold = [NSFont boldSystemFontOfSize:[NSFont systemFontSize]];
    NSFont *small = [NSFont systemFontOfSize:[NSFont smallSystemFontSize]];
    NSColor *secondary = [NSColor secondaryLabelColor];
    CGFloat y = kMargin;

    // A wrapping label at x, the content's width from there, placed at y and moved past.
    auto placeLabel = [&](NSTextField *field, CGFloat x, CGFloat gapAfter) {
        const CGFloat width = kSheetWidth - kMargin - x;
        field.preferredMaxLayoutWidth = width;
        const CGFloat height = fittedHeight(field, width);
        field.frame = NSMakeRect(x, y, width, height);
        [content addSubview:field];
        y += height + gapAfter;
    };

    _titleLabel = wrappingLabel(kWelcomeTitle, [NSFont boldSystemFontOfSize:15], [NSColor labelColor]);
    placeLabel(_titleLabel, kMargin, 6);
    _introLabel = wrappingLabel(kWelcomeIntro, body, [NSColor labelColor]);
    placeLabel(_introLabel, kMargin, 16);

    _lookHeading = wrappingLabel(kWelcomeLookHeading, bold, [NSColor labelColor]);
    placeLabel(_lookHeading, kMargin, 8);

    // A label and its pop-up on one row, the label right-aligned and centred on the pop-up.
    auto placeRow = [&](NSTextField *__strong *labelOut, SEL action) {
        NSPopUpButton *popup = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(0, 0, kPopupWidth, 26) pullsDown:NO];
        popup.target = self;
        popup.action = action;
        [popup sizeToFit];
        const CGFloat popupHeight = popup.frame.size.height;
        popup.frame = NSMakeRect(kMargin + kLabelWidth + 8, y, kPopupWidth, popupHeight);
        NSTextField *label = [NSTextField labelWithString:@" "];
        label.font = body;
        label.alignment = NSTextAlignmentRight;
        const CGFloat labelHeight = std::ceil(label.intrinsicContentSize.height);
        label.frame = NSMakeRect(kMargin, y + std::floor((popupHeight - labelHeight) / 2), kLabelWidth, labelHeight);
        [content addSubview:label];
        [content addSubview:popup];
        y += popupHeight + 8;
        *labelOut = label;
        return popup;
    };
    NSTextField *styleLabel = nil;
    NSTextField *sizeLabel = nil;
    _stylePopup = placeRow(&styleLabel, @selector(styleChanged:));
    _sizePopup = placeRow(&sizeLabel, @selector(sizeChanged:));
    _styleLabel = styleLabel;
    _sizeLabel = sizeLabel;
    _styleLabel.stringValue = @(kWelcomeStyleLabel);
    for (std::size_t item = 0; item < kDisplayStylePrefsStyleCount; item++) {
        // Through the menu: a pop-up's addItemWithTitle: drops a title it already has.
        [_stylePopup.menu addItemWithTitle:@(prefsItemTitle(DisplayStylePrefsControl::Style, (long)item))
                                    action:nil
                             keyEquivalent:@""];
    }
    y += 8;

    _footerLabel = wrappingLabel(kWelcomeFooter, small, secondary);
    placeLabel(_footerLabel, kMargin, 20);

    // Done on the right, the default button; Skip beside it, with Escape (and so Command-period) as its key.
    _doneButton = [NSButton buttonWithTitle:@(kWelcomeDoneTitle) target:self action:@selector(done:)];
    _doneButton.keyEquivalent = @"\r";
    _skipButton = [NSButton buttonWithTitle:@(kWelcomeSkipTitle) target:self action:@selector(skip:)];
    _skipButton.keyEquivalent = @"\e";
    [_doneButton sizeToFit];
    [_skipButton sizeToFit];
    const CGFloat doneWidth = std::max<CGFloat>(_doneButton.frame.size.width, kButtonMinWidth);
    const CGFloat skipWidth = std::max<CGFloat>(_skipButton.frame.size.width, kButtonMinWidth);
    const CGFloat buttonHeight = std::max(_doneButton.frame.size.height, _skipButton.frame.size.height);
    _doneButton.frame = NSMakeRect(kSheetWidth - kMargin - doneWidth, y, doneWidth, buttonHeight);
    _skipButton.frame = NSMakeRect(NSMinX(_doneButton.frame) - 12 - skipWidth, y, skipWidth, buttonHeight);
    [content addSubview:_skipButton];
    [content addSubview:_doneButton];
    y += buttonHeight + kMargin;

    content.frame = NSMakeRect(0, 0, kSheetWidth, y);
    window.contentView = content;
    [window setContentSize:NSMakeSize(kSheetWidth, y)];
    window.defaultButtonCell = _doneButton.cell;
}

#pragma mark - Values

// The size pop-up for the style the values hold: its label, its three titles, the value it shows.
- (void)showSizeControl {
    const WelcomeSizeControl control = welcomeSizeControl(_values.style);
    _sizeLabel.stringValue = @(control.label);
    [_sizePopup removeAllItems];
    for (const char *title : control.titles) {
        [_sizePopup.menu addItemWithTitle:@(title) action:nil keyEquivalent:@""];
    }
    [_sizePopup selectItemAtIndex:(NSInteger)welcomeSizeValue(_values)];
}

- (void)showValues {
    [_stylePopup selectItemAtIndex:std::max<NSInteger>(styleItem(_values.style), 0)];
    [self showSizeControl];
}

- (WelcomeValues)values {
    return _values;
}

- (BOOL)ended {
    return _ended;
}

- (void)styleChanged:(id)sender {
    const NSInteger item = _stylePopup.indexOfSelectedItem;
    if (item < 0 || item >= (NSInteger)kDisplayStylePrefsStyleCount) return;
    _values.style = kDisplayStylePrefsStyles[item];
    [self showSizeControl];
    [self valuesChanged];
}

- (void)sizeChanged:(id)sender {
    const NSInteger item = _sizePopup.indexOfSelectedItem;
    if (item < 0 || item > 2) return;
    if (welcomeSizeControl(_values.style).key == WelcomeKey::GridTileSize) {
        _values.tileSize = item;
    } else {
        _values.rowSize = item;
    }
    [self valuesChanged];
}

// The change handler with what the controls hold now, until the end (D310).
- (void)valuesChanged {
    SimPlaylistWelcomeChange handler = _changeHandler;
    if (_ended || !handler) return;
    handler(_values);
}

#pragma mark - The end

- (void)beginOnWindow:(NSWindow *)parent completion:(SimPlaylistWelcomeCompletion)completion {
    if (_begun || _ended) return;
    _begun = YES;
    _completion = [completion copy];
    _parent = parent;
    self.window.initialFirstResponder = _stylePopup;
    if (!parent) return;
    __weak SimPlaylistWelcomeSheet *weakSelf = self;
    [parent beginSheet:self.window
        completionHandler:^(NSModalResponse code) {
            SimPlaylistWelcomeSheet *strongSelf = weakSelf;
            if (!strongSelf) return;
            // Ended by AppKit, not by an answer: its window went with the sheet still on it.
            if (!strongSelf->_ended) {
                [strongSelf finish:WelcomeOutcome::Closed via:SimPlaylistWelcomeViaWindow endSheet:NO];
            } else {
                [strongSelf deliver];
            }
        }];
}

- (SimPlaylistWelcomeVia)viaOfAction {
    return ((SimPlaylistWelcomeWindow *)self.window).handlingKey ? SimPlaylistWelcomeViaKey : SimPlaylistWelcomeViaButton;
}

- (IBAction)done:(id)sender {
    [self finish:WelcomeOutcome::Done via:[self viaOfAction] endSheet:YES];
}

- (IBAction)skip:(id)sender {
    [self finish:WelcomeOutcome::Skip via:[self viaOfAction] endSheet:YES];
}

- (void)skipFromKey {
    [self finish:WelcomeOutcome::Skip via:SimPlaylistWelcomeViaKey endSheet:YES];
}

- (void)endClosedVia:(SimPlaylistWelcomeVia)via {
    [self finish:WelcomeOutcome::Closed via:via endSheet:YES];
}

// Once: the outcome and the values as they are, the sheet off its window, then the completion.
- (void)finish:(WelcomeOutcome)outcome via:(SimPlaylistWelcomeVia)via endSheet:(BOOL)endSheet {
    if (_ended) return;
    _ended = YES;
    _changeHandler = nil;
    _outcome = outcome;
    _via = via;
    _endValues = _values;
    NSWindow *parent = _parent;
    if (endSheet && parent && self.window.sheetParent == parent) {
        [parent endSheet:self.window
              returnCode:outcome == WelcomeOutcome::Done ? NSModalResponseOK : NSModalResponseCancel];
    }
    [self deliver];
}

// The completion, once, whether endSheet: called the sheet's handler at once or later.
- (void)deliver {
    if (!_ended || _delivered) return;
    _delivered = YES;
    SimPlaylistWelcomeCompletion completion = _completion;
    _completion = nil;
    if (completion) completion(_outcome, _endValues, _via);
}

@end

#if SIMPLAYLIST_PROBE

namespace {

NSEvent *probeKeyDown(NSWindow *window, NSString *characters, unsigned short keyCode) {
    return [NSEvent keyEventWithType:NSEventTypeKeyDown
                            location:NSZeroPoint
                       modifierFlags:0
                           timestamp:[NSProcessInfo processInfo].systemUptime
                        windowNumber:window.windowNumber
                             context:nil
                          characters:characters
         charactersIgnoringModifiers:characters
                           isARepeat:NO
                             keyCode:keyCode];
}

// For the welcome_return note: which button a window's default button cell is.
NSString *probeDefaultWord(NSButtonCell *cell, NSButton *done) {
    return !cell ? @"none" : cell == done.cell ? @"done" : @"other";
}

// For the welcome_return note: a button's key equivalent, as Return or not.
NSString *probeKeyWord(NSButton *button) {
    return [button.keyEquivalent isEqualToString:@"\r"] ? @"return" : button.keyEquivalent.length ? @"other" : @"none";
}

// AppKit parks a default button's Return while its window isn't key (D303): ordering the window in
// (-[NSWindow _doWindowWillBeVisibleAsSheet:]) and -resignKeyWindow clear the default button cell's key equivalent, the
// cell still the default button, and -becomeKeyWindow gives it back with
// -_enableEnablingKeyEquivalentForDefaultButtonCell. A user's sheet is key, so its Done has Return; the sandbox's host
// runs in the background, where the sheet never becomes key. On a window that isn't key, this takes -becomeKeyWindow's
// step, so Done reads as a key window holds it. The step gives back the default button cell's Return only: a window
// with no default button (AppKit drops it when Done's key equivalent is cleared or another before the window is ordered
// in, or when it is taken away) stays as it is, as it would once key. YES when Done's key equivalent went from none to
// Return. A private AppKit method, looked up by name, in probe builds only; without it nothing is done.
BOOL probeUnparkDefaultButton(NSWindow *window, NSButton *done) {
    SEL step = NSSelectorFromString(@"_enableEnablingKeyEquivalentForDefaultButtonCell");
    if (window.keyWindow || ![window respondsToSelector:step]) return NO;
    NSString *before = probeKeyWord(done);
    ((void (*)(id, SEL))[window methodForSelector:step])(window, step);
    return [before isEqualToString:@"none"] && [probeKeyWord(done) isEqualToString:@"return"];
}

}  // namespace

@implementation SimPlaylistWelcomeSheet (OpenPathProbe)

- (BOOL)probeChooseStyle:(long)style size:(long)size {
    const NSInteger item = styleItem(style);
    if (item < 0 || size < 0 || size > 2) return NO;
    [self.stylePopup selectItemAtIndex:item];
    [self.stylePopup sendAction:self.stylePopup.action to:self.stylePopup.target];
    [self.sizePopup selectItemAtIndex:(NSInteger)size];
    [self.sizePopup sendAction:self.sizePopup.action to:self.sizePopup.target];
    return YES;
}

// Return as the window takes it. AppKit makes no window key in an app in the background, where the sandbox's process
// runs, and parks the default button's Return while its window isn't key: so first, on a window that isn't key, the
// window becoming key's step for it (probeUnparkDefaultButton, D303), so Done reads as a key window holds it. Then
// the key event. When that did nothing, Done takes Return as AppKit's Return does in a key window, a click on the button
// itself (the path a click on Done takes), counted as a key. Only while Done is what Return presses (D292): its key
// equivalent is Return and it is the window's default button, both read before the event, so nothing the event does to
// the window decides it; and only while it is enabled. What it found, for the probe's welcome_return note: key_window=1
// when the window was key, unparked=1 when the step gave Done its Return back, event=1 when the event ended the sheet,
// the default button and Done's key before and after, pressed=1 when it clicked Done, ended=1 when the sheet has ended.
- (NSString *)probePressReturn {
    SimPlaylistWelcomeWindow *window = (SimPlaylistWelcomeWindow *)self.window;
    NSButton *done = self.doneButton;
    const BOOL endedBefore = self.ended;
    const BOOL keyWindow = window.keyWindow;
    const BOOL unparked = probeUnparkDefaultButton(window, done);
    NSButtonCell *defaultBefore = window.defaultButtonCell;
    NSString *keyBefore = probeKeyWord(done);
    const BOOL returnPressesDone = [keyBefore isEqualToString:@"return"] && defaultBefore == done.cell;
    [window sendEvent:probeKeyDown(window, @"\r", 36)];
    const BOOL byEvent = !endedBefore && self.ended;
    const BOOL press = !self.ended && returnPressesDone && done.enabled;
    if (press) {
        [window probeAsKey:^{
            [done performClick:nil];
        }];
    }
    return [NSString stringWithFormat:@"key_window=%d unparked=%d event=%d default_before=%@ default_after=%@ "
                                       "key_before=%@ key_after=%@ enabled=%d pressed=%d ended=%d",
                                      keyWindow ? 1 : 0, unparked ? 1 : 0, byEvent ? 1 : 0,
                                      probeDefaultWord(defaultBefore, done),
                                      probeDefaultWord(window.defaultButtonCell, done), keyBefore, probeKeyWord(done),
                                      done.enabled ? 1 : 0, press ? 1 : 0, self.ended ? 1 : 0];
}

- (void)probePressEscape {
    [self.window sendEvent:probeKeyDown(self.window, @"\e", 53)];
}

// On the window's background colour, in the content's appearance, as the sheet shows: the content view draws none itself.
- (BOOL)probeRenderPNG:(NSString *)path {
    NSView *content = self.window.contentView;
    if (!content || NSIsEmptyRect(content.bounds)) return NO;
    const NSRect bounds = content.bounds;
    NSBitmapImageRep *rep = [content bitmapImageRepForCachingDisplayInRect:bounds];
    NSGraphicsContext *context = rep ? [NSGraphicsContext graphicsContextWithBitmapImageRep:rep] : nil;
    if (!context) return NO;
    [content.effectiveAppearance performAsCurrentDrawingAppearance:^{
        [NSGraphicsContext saveGraphicsState];
        NSGraphicsContext.currentContext = context;
        [[NSColor windowBackgroundColor] setFill];
        NSRectFill(bounds);
        [NSGraphicsContext restoreGraphicsState];
    }];
    [content displayRectIgnoringOpacity:bounds inContext:context];
    NSData *png = [rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
    return png.length > 0 && [png writeToFile:path atomically:YES];
}

@end

#endif  // SIMPLAYLIST_PROBE
