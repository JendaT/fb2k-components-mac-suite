//
//  PickerTests.mm
//  foo_jl_playback_controls_ext
//
//  The list of menu commands and the symbols, opened from the palette, and
//  what arrives in the panel.
//
// TEST_DEPS: src/UI/PlaybackControlsPalette.mm src/UI/PlaybackControlsPickers.mm src/UI/PlaybackControlsPanelView.mm src/UI/PlaybackControlsEditOverlay.mm src/UI/PlaybackControlsItemViews.mm src/UI/PlaybackControlsSlider.mm src/UI/PlaybackPlayButton.mm src/UI/TrackInfoView.mm src/UI/VolumeSliderView.mm ../../shared/mac/MacBridge.mm ../../shared/mac/MacImages.mm
// TEST_LIBS: -framework Cocoa -framework ImageIO -framework QuartzCore -DJL_OBJC_PREFIX=playback_controls_tests

#import <Cocoa/Cocoa.h>
#import <objc/runtime.h>
#import "../src/UI/PlaybackControlsItemViews.h"
#import "../src/UI/PlaybackControlsPalette.h"
#import "../src/UI/PlaybackControlsPanelView.h"
#import "../src/UI/PlaybackControlsPickers.h"
#include "Bridge.h"
#include "TestHarness.h"
#include "playback_controls/tests/ControlsFakes.h"

using namespace jl::playback_controls;
using jl::playback_controls::fakes::ModelSetup;

// Nothing comes on screen: a popover's content goes into this window.
static NSWindow *g_host = nil;
static NSPopover *g_popover = nil;

static void replace(Class kind, SEL selector, id block) {
    Method method = class_getInstanceMethod(kind, selector);
    class_replaceMethod(kind, selector, imp_implementationWithBlock(block), method_getTypeEncoding(method));
}

static NSWindow *offScreen() {
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 800, 600) styleMask:NSWindowStyleMaskBorderless
                                                     backing:NSBackingStoreBuffered defer:YES];
    window.releasedWhenClosed = NO;
    return window;
}

static const jl::Uuid kOutput{{1}};
static const CommandRef kPause{.command = jl::Uuid{{2}}}, kRating{.context = true, .command = jl::Uuid{{3}}, .sub = jl::Uuid{{65}}};

struct Setup {
    ModelSetup s;
    PlaybackControlsPanelDisplay display;
    std::unique_ptr<PanelModel> model;
    PlaybackControlsPanelView *view;
    NSWindow *window = offScreen();
    std::shared_ptr<ArrangementEditor> editor;
    PlaybackControlsPaletteView *palette;

    explicit Setup(std::vector<Item> items) {
        Arrangement a;
        a.id = a.name = "mine";
        a.rows.push_back({.zones = {{std::move(items)}}});
        CHECK(static_cast<bool>(s.store.save(a)) && static_cast<bool>(s.store.choose({"main"}, "mine")), "stored");
        s.selectors.lists[kOutput] = {"Output", {"Default"}, 0};
        s.menus.entries = {{{.command = jl::Uuid{{9}}}, "View/Console", "Console", "Shows messages."},
                           {kPause, "Playback/Play/Pause", "Play/Pause", ""},
                           {kRating, "Playback Statistics/Rating/5", "5", "Rates the track."}};
        s.menus.states = {{kPause, {.available = true, .enabled = true}}, {kRating, {.available = true, .enabled = true}}};
        s.menus.playing = 1;
        model = s.panel({}, display);
        view = [[PlaybackControlsPanelView alloc] initWithModel:*model memory:s.memory];
        display.view = view;
        view.frame = NSMakeRect(0, 300, 500, 50);
        [window.contentView addSubview:view];
        model->shown();
        editor = std::make_shared<ArrangementEditor>(s.store, "mine", std::nullopt);
        palette = [[PlaybackControlsPaletteView alloc] initWithEditor:editor model:*model onDone:nil];
        [window.contentView addSubview:palette];
        layOut();
        g_popover = nil;
    }
    ~Setup() {
        [palette clearModel];
        [view clearModel];
        model->hidden();
    }
    void layOut() { [window.contentView layoutSubtreeIfNeeded]; }
    const std::vector<Item> &items() const { return model->arrangement().rows.at(0).zones[0]; }
};

template <class View> static View *find(NSView *root, Class kind, BOOL (^fits)(View *)) {
    for (NSView *view in root.subviews) {
        if ([view isKindOfClass:kind] && fits((View *)view)) return (View *)view;
        if (View *found = find<View>(view, kind, fits)) return found;
    }
    return nil;
}
static NSButton *button(NSView *root, NSString *title) {
    return find<NSButton>(root, NSButton.class, ^BOOL(NSButton *b) { return [b.title isEqual:title]; });
}
static NSButton *labelled(NSView *root, NSString *label) {
    return find<NSButton>(root, NSButton.class, ^BOOL(NSButton *b) { return [b.accessibilityLabel isEqual:label]; });
}
static BOOL says(NSView *root, NSString *text) {
    return find<NSTextField>(root, NSTextField.class, ^BOOL(NSTextField *t) { return !t.hidden && [t.stringValue isEqual:text]; }) != nil;
}
static void click(NSButton *button) {
    CHECK(button != nil && button.enabled, "a button to press");
    [button performClick:nil];
}
static NSView *picker() { return g_popover.contentViewController.view; }
// Into the field that has the keys
static NSTextView *type(NSString *text) {
    NSTextView *editor = (NSTextView *)g_host.firstResponder;
    CHECK([editor isKindOfClass:NSTextView.class], "a field has the keys");
    [editor selectAll:nil];
    [editor insertText:text replacementRange:editor.selectedRange];
    return editor;
}

// At the size the popover gets: 12 pt around what is in it
static void checkMargins() {
    NSView *view = picker(), *stack = view.subviews.firstObject;
    view.frame = {NSZeroPoint, g_popover.contentSize};
    [view layoutSubtreeIfNeeded];
    NSRect inside = NSZeroRect;
    for (NSView *part in stack.subviews) inside = NSUnionRect(inside, [part convertRect:[part alignmentRectForFrame:part.bounds] toView:view]);
    const NSEdgeInsets around = {NSHeight(view.bounds) - NSMaxY(inside), NSMinX(inside), NSMinY(inside), NSWidth(view.bounds) - NSMaxX(inside)};
    CHECK(std::abs(around.left - 12) <= 1 && std::abs(around.right - 12) <= 1, "margins at the sides");
    CHECK(std::abs(around.top - 12) <= 1.5 && std::abs(around.bottom - 12) <= 1.5, "above and below");
}

#pragma mark -

static void checkCommands() {
    g_context = "commands";
    Setup t({Item(ItemType::Previous), Item(ItemType::Next)});
    t.editor->select(1);
    click(button(t.palette, @"Menu Command..."));
    CHECK([picker() isKindOfClass:PlaybackControlsCommandPicker.class], "it opens");
    CHECK(t.items().size() == 2, "and adds nothing yet");
    checkMargins();
    [g_host.contentView layoutSubtreeIfNeeded];
    NSTableView *table = find<NSTableView>(picker(), NSTableView.class, ^BOOL(NSTableView *) { return YES; });
    CHECK_EQ(table.numberOfRows, 3, "all of them");
    CHECK(table.tableColumns.firstObject.width > 350, "as wide as the list");
    NSView *row = [table viewAtColumn:0 row:0 makeIfNecessary:YES];
    CHECK(says(row, @"View/Console") && says(row, @"Main menu: Shows messages."), "path and description");
    CHECK(says([table viewAtColumn:0 row:2 makeIfNecessary:YES], @"Context menu: Rates the track."), "of the other menu");

    NSTextView *editor = type(@"nothing like it");
    CHECK(table.numberOfRows == 0 && says(picker(), @"No menu command found") && !button(picker(), @"Add").enabled, "none");
    [editor doCommandBySelector:@selector(insertNewline:)];
    CHECK(g_popover && t.items().size() == 2, "Return does nothing then");
    type(@"playback");
    CHECK(table.numberOfRows == 2 && table.selectedRow == 0 && !says(picker(), @"No menu command found"), "both have it in the path");
    [editor doCommandBySelector:@selector(moveDown:)];
    [editor doCommandBySelector:@selector(moveDown:)];
    CHECK_EQ(table.selectedRow, 1, "the arrows, up to the last one");
    [editor doCommandBySelector:@selector(insertNewline:)];
    CHECK(!g_popover, "it closes");
    CHECK(t.items().size() == 3 && t.items().at(1).type == ItemType::Command, "after the selected one");
    CHECK(refOf(t.items().at(1)) == kRating, "with its ids");
    CHECK(t.editor->selected() == t.items().at(1).id, "and is selected, for its symbol");
    t.layOut();
    NSButton *made = labelled(t.view, @"5");
    CHECK(made.enabled && made.image, "a button in the panel");

    click(button(t.palette, @"Menu Command..."));
    type(@"pause");
    click(button(picker(), @"Add"));
    CHECK(refOf(t.items().at(2)) == kPause && !t.items().at(2).sub, "from the main menu");
    CHECK(labelled(t.view, @"Play/Pause") != nil, "its name has a slash");

    click(button(t.palette, @"Menu Command..."));
    [t.palette clearModel];
    CHECK(!g_popover, "it goes with the editing");
}

static void checkSymbols() {
    g_context = "symbols";
    for (const char *symbol : symbols()) CHECK(PlaybackControlsSymbol(symbol) != nil, symbol);
    Item selector(ItemType::Selector);
    selector.source = kOutput;
    selector.face = Face::Both;
    Setup t({selector, Item(ItemType::Next)});
    t.editor->select(1);
    NSButton *symbol = labelled(t.palette, @"Symbol");
    CHECK([symbol.title isEqual:@"Default"] && symbol.image, "the usual one");
    click(symbol);
    CHECK([picker() isKindOfClass:PlaybackControlsSymbolPicker.class], "it opens");
    checkMargins();
    click(labelled(picker(), @"hifispeaker"));
    CHECK(!g_popover && t.items().at(0).symbol == "hifispeaker", "from the grid");
    CHECK([symbol.title isEqual:@"hifispeaker"] && symbol.image, "the inspector shows it");

    click(symbol);
    CHECK(labelled(picker(), @"hifispeaker").bordered && !labelled(picker(), @"star").bordered, "the one that it has");
    NSTextView *editor = type(@"no.such.symbol");
    CHECK(says(picker(), @"There is no symbol with this name.") && !button(picker(), @"Use").enabled, "an unknown name");
    [editor doCommandBySelector:@selector(insertNewline:)];
    CHECK(g_popover && t.items().at(0).symbol == "hifispeaker", "isn't taken");
    type(@" star.circle ");
    CHECK(!says(picker(), @"There is no symbol with this name."), "a right one");
    [editor doCommandBySelector:@selector(insertNewline:)];
    CHECK(!g_popover && t.items().at(0).symbol == "star.circle", "is");
    click(symbol);
    click(button(picker(), @"Default"));
    CHECK(!g_popover && t.items().at(0).symbol.empty() && [symbol.title isEqual:@"Default"], "back to the usual one");

    click(symbol);
    t.editor->select(2);
    CHECK(!g_popover, "it is for the item that was selected");
}

// From a newer macOS, for example
static void checkUnknownSymbol() {
    g_context = "unknown symbol";
    Item command(ItemType::Command), known(ItemType::Command);
    command.command = kPause.command;
    command.label = "A longer label";
    command.symbol = "no.such.symbol";
    known.command = kRating.command;
    known.symbol = "star";
    Setup t({command, known});
    NSButton *shown = labelled(t.view, @"A longer label");
    CHECK([shown.title isEqual:@"A longer label"] && !shown.image && shown.imagePosition == NSNoImage, "the label instead");
    CHECK(NSWidth(shown.frame) > shown.attributedTitle.size.width, "with room for it");
    CHECK_FLOAT_EQ(t.view.places.items.at(1).frame.w, 28, "one with a symbol stays a square");
    t.editor->select(1);
    CHECK(says(t.palette, @"There is no symbol with this name."), "the inspector says why");
}

int main() {
    @autoreleasepool {
        [NSApplication sharedApplication];
        g_host = offScreen();
        replace(NSPopover.class, @selector(showRelativeToRect:ofView:preferredEdge:), ^(NSPopover *popover, NSRect rect, NSView *view, NSRectEdge edge) {
            g_popover = popover;
            g_host.contentView = popover.contentViewController.view;
        });
        replace(NSPopover.class, @selector(close), ^(NSPopover *popover) { if (popover == g_popover) g_popover = nil; });
        checkCommands();
        checkSymbols();
        checkUnknownSymbol();
    }
    TEST_MAIN_END();
}
