//
//  PlaybackControlsCustomizePanel.mm
//  foo_jl_playback_controls_ext
//
//  The window for customizing a panel
//

#import "PlaybackControlsCustomizePanel.h"
#import "PlaybackControlsPalette.h"
#include "playback_controls/Customize.h"
#include <algorithm>

using namespace jl::playback_controls;

static const CGFloat kAway = 12;  // from the panel

NSRect PlaybackControlsPlaceBeside(NSRect panel, NSSize window, NSRect screen) {
    const auto within = [](CGFloat at, CGFloat size, CGFloat low, CGFloat high) { return std::max(low, std::min(at, high - size)); };
    const CGFloat x = within(NSMidX(panel) - window.width / 2, window.width, NSMinX(screen), NSMaxX(screen));
    const CGFloat y = within(NSMidY(panel) - window.height / 2, window.height, NSMinY(screen), NSMaxY(screen));
    const NSPoint places[] = {{x, NSMinY(panel) - kAway - window.height}, {x, NSMaxY(panel) + kAway},
                              {NSMaxX(panel) + kAway, y}, {NSMinX(panel) - kAway - window.width, y}};
    for (const NSPoint &place : places) {
        const NSRect frame = {place, window};
        if (NSContainsRect(screen, frame)) return frame;
    }
    return NSMakeRect(within(NSMidX(screen) - window.width / 2, window.width, NSMinX(screen), NSMaxX(screen)),
                      within(NSMidY(screen) - window.height / 2, window.height, NSMinY(screen), NSMaxY(screen)), window.width, window.height);
}

@interface PlaybackControlsCustomizePanel () <NSWindowDelegate>
@end

@implementation PlaybackControlsCustomizePanel {
    __weak PlaybackControlsPanelView *_view;
    PlaybackControlsPaletteView *_palette;
}

static PlaybackControlsCustomizePanel *g_open = nil;

+ (void)customize:(PlaybackControlsPanelView *)view model:(PanelModel &)model {
    if (g_open && g_open->_view == view) {
        [g_open orderFront:nil];
        return;
    }
    [g_open finish];
    [PlaybackControlsPanelView.edited endEditing];  // the page then saves what is typed there, before the editor reads it
    auto editor = std::make_shared<ArrangementEditor>(model.store(), model.arrangement().id, model.key());
    [view beginEditing:editor];
    g_open = [[self alloc] initWithView:view editor:editor model:model];
    [g_open orderFront:nil];
}

- (instancetype)initWithView:(PlaybackControlsPanelView *)view editor:(std::shared_ptr<ArrangementEditor>)editor model:(PanelModel &)model {
    self = [super initWithContentRect:NSMakeRect(0, 0, 100, 100)
                            styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskUtilityWindow
                              backing:NSBackingStoreBuffered defer:YES];
    if (self) {
        _view = view;
        __weak PlaybackControlsCustomizePanel *weakSelf = self;
        _palette = [[PlaybackControlsPaletteView alloc] initWithEditor:std::move(editor) model:model onDone:^{ [weakSelf finish]; }];
        self.title = @(kCustomize);
        self.releasedWhenClosed = NO;
        self.floatingPanel = YES;
        self.becomesKeyOnlyIfNeeded = YES;  // the panel keeps the keys until one types here
        self.collectionBehavior = NSWindowCollectionBehaviorParticipatesInCycle | NSWindowCollectionBehaviorFullScreenAuxiliary;
        self.delegate = self;
        self.contentView = _palette;
        [self setContentSize:_palette.fittingSize];
        [self placeBeside:view];

        __weak PlaybackControlsPanelView *weakView = view;
        view.onShown = ^{ if (PlaybackControlsPanelView *shown = weakView) [weakSelf showPlaces:shown.places]; };
        view.onEditingEnded = ^{ [weakSelf editingEnded]; };
        [view layoutSubtreeIfNeeded];
        [_palette showPlaces:view.places];
    }
    return self;
}

- (void)showPlaces:(const Solved &)places {
    [_palette showPlaces:places];
}

- (void)placeBeside:(PlaybackControlsPanelView *)view {
    NSWindow *window = view.window;
    NSScreen *screen = window.screen ?: NSScreen.mainScreen;
    if (!window || !screen) return;
    const NSRect panel = [window convertRectToScreen:[view convertRect:view.bounds toView:nil]];
    [self setFrame:PlaybackControlsPlaceBeside(panel, self.frame.size, screen.visibleFrame) display:NO];
}

- (void)finish {
    [_palette commitTyping];
    [_view endEditing];
}

// However it came about. The model may be gone soon.
- (void)editingEnded {
    PlaybackControlsCustomizePanel *panel = self;  // g_open may hold the last reference
    [_palette clearModel];
    _view.onShown = nil;
    _view.onEditingEnded = nil;
    if (g_open == panel) g_open = nil;
    [panel orderOut:nil];
}

- (BOOL)windowShouldClose:(NSWindow *)sender {
    [self finish];
    return NO;
}

- (void)cancelOperation:(id)sender {
    [self finish];
}

// Then a press in the panel finds the text taken over
- (void)windowDidResignKey:(NSNotification *)notification {
    [self makeFirstResponder:nil];
}

@end
