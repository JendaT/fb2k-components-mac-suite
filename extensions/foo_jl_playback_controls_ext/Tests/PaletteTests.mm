//
//  PaletteTests.mm
//  foo_jl_playback_controls_ext
//
//  The palette and the inspector beside a panel that is edited, their window,
//  and holding the mouse on an empty spot to get there.
//
// TEST_DEPS: src/UI/PlaybackControlsCustomizePanel.mm src/UI/PlaybackControlsPalette.mm src/UI/PlaybackControlsPickers.mm src/UI/PlaybackControlsPanelView.mm src/UI/PlaybackControlsEditOverlay.mm src/UI/PlaybackControlsItemViews.mm src/UI/PlaybackControlsSlider.mm src/UI/PlaybackPlayButton.mm src/UI/TrackInfoView.mm src/UI/VolumeSliderView.mm ../../shared/mac/MacBridge.mm ../../shared/mac/MacImages.mm
// TEST_LIBS: -framework Cocoa -framework ImageIO -framework QuartzCore -DJL_OBJC_PREFIX=playback_controls_tests

#import <Cocoa/Cocoa.h>
#import <objc/runtime.h>
#import "../src/UI/PlaybackControlsCustomizePanel.h"
#import "../src/UI/PlaybackControlsEditOverlay.h"
#import "../src/UI/PlaybackControlsItemViews.h"
#import "../src/UI/PlaybackControlsPalette.h"
#include "Bridge.h"
#include "Dragging.h"
#include "TestHarness.h"
#include "playback_controls/Customize.h"
#include "playback_controls/tests/ControlsFakes.h"

using namespace jl::playback_controls;
using jl::playback_controls::fakes::ModelSetup;

// Nothing comes on screen.
static PlaybackControlsCustomizePanel *g_window = nil;
static int g_fronts = 0;
static NSPasteboardItem *g_dragged = nil;

static void replace(Class kind, SEL selector, id block) {
    Method method = class_getInstanceMethod(kind, selector);
    class_replaceMethod(kind, selector, imp_implementationWithBlock(block), method_getTypeEncoding(method));
}

@interface PlaybackControlsCustomizePanel (Tests) <NSWindowDelegate>
@end
@interface PlaybackControlsPanelView (Tests) <NSGestureRecognizerDelegate>
- (void)held:(NSGestureRecognizer *)recognizer;
@end

@interface BegunHold : NSPressGestureRecognizer
@end
@implementation BegunHold
- (NSGestureRecognizerState)state { return NSGestureRecognizerStateBegan; }
@end

static const jl::Uuid kOutput{{1}};

struct Panel {
    ModelSetup &s;
    PlaybackControlsPanelDisplay display;
    std::unique_ptr<PanelModel> model;
    PlaybackControlsPanelView *view;
    NSWindow *window;

    Panel(ModelSetup &setup, const jl::HostParameters &parameters = {}, NSSize size = NSMakeSize(500, 50)) : s(setup) {
        s.selectors.lists[kOutput] = {"Output", {"Default"}, 0};
        model = s.panel(parameters, display);
        s.player->stateNow = Player::State{.playing = true, .canSeek = true, .length = 100, .inPlaylist = true};
        s.player->texts = {{"%artist% - %title%", "Artist - Title"}, {"%title%", "Title"}};
        view = [[PlaybackControlsPanelView alloc] initWithModel:*model memory:s.memory];
        display.view = view;
        window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 800, 200) styleMask:NSWindowStyleMaskBorderless
                                               backing:NSBackingStoreBuffered defer:YES];
        window.releasedWhenClosed = NO;
        [window.contentView addSubview:view];
        view.frame = NSMakeRect(100, 50, size.width, size.height);
        model->refresh();
        layOut();
        s.take();
    }
    ~Panel() {
        [view clearModel];
        [view removeFromSuperview];
    }
    void customize() {
        g_window = nil;
        [PlaybackControlsCustomizePanel customize:view model:*model];
        layOut();
    }
    void layOut() { [window.contentView layoutSubtreeIfNeeded]; }
    PlaybackControlsEditOverlay *overlay() const {
        NSView *top = view.subviews.lastObject;
        return [top isKindOfClass:PlaybackControlsEditOverlay.class] ? (PlaybackControlsEditOverlay *)top : nil;
    }
    ArrangementEditor &editor() const { return const_cast<ArrangementEditor &>(overlay().editor); }
    // What the panel shows, by title
    std::string shown() const {
        std::string all;
        eachItem(model->arrangement(), [&](const Item &i) { all += titleOf(i) + ";"; });
        return all;
    }
    const Item &item(std::size_t index) const { return model->arrangement().rows.at(0).zones[0].at(index); }
};

static std::string mine(ModelSetup &s, std::vector<Item> items, const char *panel = "main") {
    Arrangement a;
    a.id = a.name = "mine";
    a.rows.push_back({.zones = {{std::move(items)}}});
    CHECK(static_cast<bool>(s.store.save(a)) && static_cast<bool>(s.store.choose({panel}, "mine")), "stored");
    return a.id;
}

template <class View> static View *find(NSView *root, Class kind, NSString *name) {
    for (NSView *view in root.subviews) {
        if ([view isKindOfClass:kind]) {
            NSString *title = [view isKindOfClass:NSButton.class] && ![view isKindOfClass:NSPopUpButton.class]
                ? ((NSButton *)view).title : view.accessibilityLabel;
            if ([title isEqual:name]) return (View *)view;
        }
        if (View *found = find<View>(view, kind, name)) return found;
    }
    return nil;
}
static NSButton *button(NSString *title) { return find<NSButton>(g_window.contentView, NSButton.class, title); }
// Of an item that doesn't show, not the palette's button of the same name
static NSButton *listed(NSView *root, NSString *title) {
    for (NSView *view in root.subviews) {
        if ([view isMemberOfClass:NSButton.class] && [((NSButton *)view).title isEqual:title]) return (NSButton *)view;
        if (NSButton *found = listed(view, title)) return found;
    }
    return nil;
}
static NSTextField *field(NSString *label) { return find<NSTextField>(g_window.contentView, NSTextField.class, label); }
static BOOL says(NSView *root, NSString *text) {
    for (NSView *view in root.subviews) {
        if ([view isKindOfClass:NSTextField.class] && [((NSTextField *)view).stringValue isEqual:text]) return YES;
        if (says(view, text)) return YES;
    }
    return NO;
}
static BOOL says(NSString *text) { return says(g_window.contentView, text); }

static void click(NSButton *button) {
    CHECK(button != nil, "the button");
    CHECK(button.enabled, button.title.UTF8String);
    [button performClick:nil];
}
static void pick(NSString *label, NSString *choice) {
    NSPopUpButton *popup = find<NSPopUpButton>(g_window.contentView, NSPopUpButton.class, label);
    CHECK([popup itemWithTitle:choice] != nil, label.UTF8String);
    [popup selectItemWithTitle:choice];
    [NSApp sendAction:popup.action to:popup.target from:popup];
}
// Typed, but not left yet
static void type(NSString *label, NSString *text) {
    NSTextField *into = field(label);
    CHECK(into != nil, label.UTF8String);
    CHECK([g_window makeFirstResponder:into], "it takes the keys");
    NSText *editor = into.currentEditor;
    [editor selectAll:nil];
    [(NSTextView *)editor insertText:text replacementRange:editor.selectedRange];
}
static void leave() { [g_window makeFirstResponder:nil]; }

static NSEvent *mouse(NSEventType type, NSPoint at, NSWindow *window) {
    return [NSEvent mouseEventWithType:type location:at modifierFlags:0 timestamp:0 windowNumber:window.windowNumber
                               context:nil eventNumber:0 clickCount:1 pressure:1];
}

#pragma mark -

static void checkInspector() {
    g_context = "inspector";
    ModelSetup s;
    mine(s, {Item(ItemType::Previous), Item(ItemType::Volume), Item(ItemType::Text), Item(ItemType::Time)});
    Panel panel(s), other(s);
    panel.customize();
    CHECK([g_window.title isEqual:@"Customize Controls"] && panel.overlay(), "the window and the panel");
    CHECK(says(@"Changes every panel that uses \"mine\"."), "whom it concerns");
    CHECK(says(@"All Controls") && !button(@"Remove"), "nothing is selected");
    pick(@"Spacing", @"Wide");
    CHECK_FLOAT_EQ(other.model->arrangement().spacing, 10, "all panels");
    click(button(@"Margins"));
    CHECK(panel.model->arrangement().margins, "a switch");

    panel.editor().select(1);
    CHECK(says(@"Previous") && !button(@"Margins"), "of the item now");
    pick(@"Size", @"Extra Large");
    panel.layOut();
    CHECK(panel.item(0).size == ItemSize::Extra, "in the arrangement");
    pick(@"When space is tight", @"Always show");
    CHECK(panel.item(0).keep == Keep::Always && other.item(0).keep == Keep::Always, "and in the other panel");

    panel.editor().select(2);
    type(@"Width", @"150");
    CHECK_FLOAT_EQ(panel.item(1).width, 100, "not while it is typed");
    leave();
    CHECK_FLOAT_EQ(panel.item(1).width, 150, "but then");
    type(@"Width", @"9000");
    leave();
    CHECK([field(@"Width").stringValue isEqual:@"400"], "the most there is");
    type(@"Width", @"9000");
    leave();
    CHECK([field(@"Width").stringValue isEqual:@"400"], "also if that changes nothing");
    type(@"Width", @"wide");
    leave();
    CHECK([field(@"Width").stringValue isEqual:@"400"] && panel.item(1).width == 400, "no number");
    NSStepper *stepper = find<NSStepper>(g_window.contentView, NSStepper.class, @"Width");
    stepper.doubleValue = 90;
    [NSApp sendAction:stepper.action to:stepper.target from:stepper];
    CHECK([field(@"Width").stringValue isEqual:@"90"] && panel.item(1).width == 90, "the arrows");

    // What is typed isn't lost by what comes next.
    type(@"Width", @"120");
    pick(@"When space is tight", @"Hide first");
    CHECK(panel.item(1).width == 120 && panel.item(1).keep == Keep::Low, "a choice after it");
    type(@"Width", @"130");
    [g_window windowDidResignKey:[NSNotification notificationWithName:NSWindowDidResignKeyNotification object:g_window]];
    CHECK_FLOAT_EQ(panel.item(1).width, 130, "a press in the panel");

    panel.editor().select(4);
    pick(@"Show", @"Custom");
    CHECK([field(@"Format").stringValue isEqual:@"%playback_time%[ / %length%]"], "a field more, with what it showed");

    click(button(@"Move Left"));
    CHECK(panel.shown() == "Previous;Volume;Time;Text;", panel.shown().c_str());
    click(button(@"Remove"));
    CHECK(panel.shown() == "Previous;Volume;Text;", "removed");
    CHECK(static_cast<bool>(panel.editor().group(ItemId{1}, 2)), "a group");
    click(button(@"Background"));
    CHECK(panel.item(0).background, "of a group");
    click(button(@"Ungroup"));
    CHECK(panel.shown() == "Volume;Previous;Text;", panel.shown().c_str());
}

static void checkTitleFormat() {
    g_context = "title format";
    ModelSetup s;
    Item text(ItemType::Text);
    text.top = "%artist% - %title%";
    mine(s, {text});
    Panel panel(s);
    panel.customize();
    panel.editor().select(1);
    CHECK(says(@"Artist - Title"), "its text now");
    type(@"First row", @"wrong");
    CHECK(says(@"This title format has an error."), "while it is typed");
    leave();
    CHECK(says(@"This title format has an error.") && panel.item(0).top == "%artist% - %title%", "the old one stays");
    type(@"First row", @"%title%");
    CHECK(says(@"Title") && !says(@"This title format has an error."), "a live result");
    leave();
    CHECK(panel.item(0).top == "%title%", "a right one");
    s.player->texts["%title%"] = "Next Title";
    panel.model->trackChanged();
    CHECK(says(@"Next Title"), "it follows the player");
    type(@"Second row", @"%artist%");
    leave();
    CHECK(panel.item(0).bottom == "%artist%", "two rows");
    type(@"Second row", @"");
    leave();
    CHECK(!panel.item(0).bottom, "and one again");
}

// VoiceOver selects and changes items in the panel while a field has the keys.
static void checkSelectedWhileTyping() {
    g_context = "selected while typing";
    ModelSetup s;
    Item a(ItemType::Text), b(ItemType::Text);
    a.top = "%artist%";
    b.top = "%album%";
    mine(s, {a, b, Item(ItemType::Previous)});
    Panel panel(s);
    panel.customize();
    const auto tops = [&] { return panel.item(0).top + "," + panel.item(1).top; };
    panel.editor().select(1);
    type(@"First row", @"%title%");
    panel.editor().select(2);
    CHECK(tops() == "%title%,%album%", tops().c_str());
    CHECK(panel.editor().selected() == ItemId{2} && [field(@"First row").stringValue isEqual:@"%album%"], "the fields are the other one's");
    leave();
    CHECK(tops() == "%title%,%album%", "which keeps its text");

    type(@"First row", @"%date%");
    panel.editor().select(3);
    CHECK(tops() == "%title%,%date%" && panel.editor().selected() == ItemId{3}, "also if that has other fields");
    panel.editor().select(1);
    type(@"First row", @"wrong");
    panel.editor().select(2);
    leave();
    CHECK(tops() == "%title%,%date%" && [field(@"First row").stringValue isEqual:@"%date%"], "a wrong format goes nowhere");

    // The next item gets the id of one that is removed.
    panel.editor().select(1);
    type(@"First row", @"%genre%");
    CHECK(static_cast<bool>(panel.editor().remove(1)) && panel.editor().selected() == ItemId{1}, "removed");
    leave();
    CHECK(panel.item(0).top == "%date%", panel.item(0).top.c_str());
}

static void checkPalette() {
    g_context = "palette";
    for (const PaletteSection &section : palette({{kOutput, "Output"}})) {
        for (const PaletteEntry &e : section.entries) {
            CHECK(e.symbol.empty() || [NSImage imageWithSystemSymbolName:jl::ns(e.symbol) accessibilityDescription:nil], e.symbol.c_str());
        }
    }
    ModelSetup s;
    mine(s, {Item(ItemType::Previous), Item(ItemType::Next)});
    Panel panel(s);
    panel.customize();
    panel.editor().select(1);
    click(button(@"Mute"));
    CHECK(panel.shown() == "Previous;Mute;Next;", "after the selected one");
    click(button(@"Output"));
    CHECK(panel.shown() == "Previous;Mute;Output;Next;" && panel.item(2).source == kOutput, "a list of foobar2000");

    // Pressed with the mouse, or dragged
    NSView *const entry = button(@"Stop");
    [g_window.contentView layoutSubtreeIfNeeded];
    const NSPoint at = [entry convertPoint:NSMakePoint(5, 5) toView:nil];
    const auto drag = [&](CGFloat by) {
        g_dragged = nil;
        [entry mouseDown:mouse(NSEventTypeLeftMouseDown, at, g_window)];
        [entry mouseDragged:mouse(NSEventTypeLeftMouseDragged, NSMakePoint(at.x + by, at.y), g_window)];
        [entry mouseUp:mouse(NSEventTypeLeftMouseUp, NSMakePoint(at.x + by, at.y), g_window)];
        Dragging *info = [[Dragging alloc] init];
        info.draggingPasteboard = [NSPasteboard pasteboardWithUniqueName];
        [info.draggingPasteboard clearContents];
        if (g_dragged) [info.draggingPasteboard writeObjects:@[ g_dragged ]];
        return info;
    };
    drag(1);
    CHECK(!g_dragged && panel.shown() == "Previous;Mute;Output;Stop;Next;", "a click may tremble");
    CHECK(panel.editor().undo(), "back");
    [entry mouseDown:mouse(NSEventTypeLeftMouseDown, at, g_window)];
    [entry mouseUp:mouse(NSEventTypeLeftMouseUp, NSMakePoint(at.x, at.y + 200), g_window)];
    CHECK(panel.shown() == "Previous;Mute;Output;Next;", "let go beside it");

    Dragging *info = drag(10);
    CHECK(g_dragged && panel.shown() == "Previous;Mute;Output;Next;", "a drag doesn't press");
    panel.layOut();
    const auto drop = [&](NSPoint place) {
        info.draggingLocation = [panel.view convertPoint:place toView:nil];
        const NSDragOperation operation = [panel.overlay() draggingUpdated:info];
        return operation == NSDragOperationCopy && [panel.overlay() performDragOperation:info];
    };
    const auto middle = [&](ItemId id) {
        for (const Placed &p : panel.view.places.items) if (p.id == id) return NSMakePoint(p.frame.centre().x, p.frame.centre().y);
        return NSZeroPoint;
    };
    CHECK(drop(NSMakePoint(1, 25)), "at the left end");
    CHECK(panel.shown() == "Stop;Previous;Mute;Output;Next;" && panel.model->arrangement().lead.size() == 1, "beside all rows");
    CHECK(panel.editor().undo(), "back");
    panel.layOut();
    CHECK(drop(middle(1)), "onto another");
    CHECK(panel.shown() == "Group;Previous;Stop;Mute;Output;Next;", panel.shown().c_str());
    CHECK(panel.editor().undo(), "in one step");
    panel.layOut();

    // Of another session
    [info.draggingPasteboard clearContents];
    NSPasteboardItem *foreign = [[NSPasteboardItem alloc] init];
    [foreign setString:@"another" forType:PlaybackControlsItemPasteboardType];
    [foreign setString:jl::ns(textOf(Item(ItemType::Stop))) forType:PlaybackControlsNewItemPasteboardType];
    [info.draggingPasteboard writeObjects:@[ foreign ]];
    CHECK(!drop(middle(1)) && ![panel.overlay() performDragOperation:info], "refused");

    click(button(@"New Row"));
    click(button(@"Cover"));
    CHECK(panel.model->arrangement().rows.at(1).zones[0].at(0).type == ItemType::Art, "the next one goes into the new row");
    click(button(@"New Row"));
    CHECK(!button(@"New Row").enabled, "there are three at most");
    click(button(@"Remove Empty Row"));
    CHECK(panel.model->arrangement().rows.size() == 2 && !button(@"Remove Empty Row"), "gone");

    // A space alone shows nowhere in the panel.
    click(button(@"New Row"));
    click(button(@"Space"));
    const auto space = panel.editor().selected();
    panel.editor().select(std::nullopt);
    panel.layOut();
    CHECK(space && says(@"Hidden spaces") && button(@"Remove Empty Row"), "it is listed, and its row can go");
    click(listed(g_window.contentView, @"Space"));
    CHECK(panel.editor().selected() == space, "it can be selected again");
    panel.editor().select(std::nullopt);
    click(button(@"Remove Empty Row"));
    panel.layOut();
    CHECK(panel.model->arrangement().rows.size() == 2 && !says(@"Hidden spaces"), "gone with it");
}

static void checkUndo() {
    g_context = "undo";
    ModelSetup s;
    Panel panel(s);
    panel.customize();
    const std::string start = panel.shown();
    CHECK(says(@"The first change makes a copy."), "a built-in one");
    CHECK(!button(@"Undo").enabled && !button(@"Revert").enabled, "nothing yet");
    click(button(@"Random Track"));
    CHECK(says(@"Changes every panel that uses \"Classic 2\"."), "the copy");
    click(button(@"Mute"));
    NSEvent *z = [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:NSEventModifierFlagCommand timestamp:0
                              windowNumber:g_window.windowNumber context:nil characters:@"z" charactersIgnoringModifiers:@"z" isARepeat:NO keyCode:6];
    CHECK([g_window.contentView performKeyEquivalent:z] && panel.shown() == start + "Random Track;", "Cmd-Z in the window");
    click(button(@"Undo"));
    CHECK(panel.shown() == start && !button(@"Undo").enabled, "and the button");
    click(button(@"Mute"));
    click(button(@"Stop"));
    click(button(@"Revert"));
    CHECK(panel.shown() == start && button(@"Undo").enabled && !button(@"Revert").enabled, "all at once");

    for (int i = 0; i < 70; i++) [button(@"Space") performClick:nil];
    CHECK(says(@"Not changed: more than 64 items"), "why it doesn't work");
    click(button(@"Undo"));
    click(button(@"Space"));
    CHECK(!says(@"Not changed: more than 64 items"), "until something does");
}

static void checkNoRoom() {
    g_context = "no room";
    ModelSetup s;
    const auto read = readArrangement(R"({"format":"jl.playback-controls.arrangement","version":1,"id":"mine","name":"mine","rows":[{"left":[
        {"type":"play-pause"},{"type":"stop"},{"type":"random"},{"type":"rating"}]}]})");
    CHECK(static_cast<bool>(s.store.save(read.value())) && static_cast<bool>(s.store.choose({"main"}, "mine")), "stored");
    Panel panel(s, {}, NSMakeSize(66, 40));
    panel.customize();
    CHECK(says(@"No room at this size") && says(@"Not available"), "both lists");
    click(button(@"rating"));
    CHECK(panel.editor().selected() == ItemId{4}, "it can be selected");
    click(button(@"Remove"));
    CHECK(panel.shown() == "Play/Pause;Stop;Random Track;", "and removed");
    panel.layOut();
    CHECK(!says(@"Not available") && says(@"No room at this size"), "the lists follow");
    panel.view.frame = NSMakeRect(0, 0, 400, 40);
    panel.layOut();
    CHECK(!says(@"No room at this size"), "with room there is none");
}

static void checkEmptyTime() {
    g_context = "a time without text";
    ModelSetup s;
    mine(s, {Item(ItemType::Time), Item(ItemType::Next)});
    Panel panel(s);
    const auto width = [&] { return panel.view.places.items.empty() ? 0 : panel.view.places.items.front().frame.w; };
    CHECK(width() < 10, "takes no room");
    panel.customize();
    CHECK(width() >= 30, "but one can pick it while the panel is edited");
}

static void checkWindow() {
    g_context = "window";
    ModelSetup s;
    Panel one(s), two(s, fakes::kBar, NSMakeSize(320, 60));
    g_fronts = 0;
    one.customize();
    PlaybackControlsCustomizePanel *first = g_window;
    CHECK(g_fronts == 1 && first.floatingPanel && first.becomesKeyOnlyIfNeeded, "it leaves the keys to the panel");
    CHECK(one.window.firstResponder == one.overlay(), "which has them");
    const auto session = one.editor().session();
    one.customize();
    CHECK(g_window == first && one.editor().session() == session, "it only comes to the front");
    two.customize();
    CHECK(g_window != first && !one.overlay() && two.overlay(), "one at a time");
    CHECK(!one.view.onShown && !one.view.onEditingEnded, "the first is done");
    click(button(@"Done"));
    CHECK(!two.overlay() && !two.view.onShown, "Done");
    click(button(@"Mute"));
    CHECK(two.model->arrangement().id == kPlayerBarId, "a window left over does nothing");

    const auto ends = [&](const char *how, void (^end)(void)) {
        one.customize();
        one.editor().select(ItemId{5});  // the volume
        type(@"Width", @"200");
        end();
        CHECK(!one.overlay() && !one.view.onShown, how);
    };
    ends("the close button", ^{ [g_window performClose:nil]; });
    CHECK_FLOAT_EQ(one.model->arrangement().rows[0].zones[0][4].width, 200, "what was typed counts");
    ends("Escape", ^{ [g_window cancelOperation:nil]; });
    const std::string id = one.model->arrangement().id;
    CHECK(id != kClassicId, "a copy");
    ModelSetup *setup = &s;
    ends("another arrangement", ^{ CHECK(static_cast<bool>(setup->store.choose({"main"}, kClassicId)), "chosen"); });
    CHECK(one.model->arrangement().id == kClassicId, "which stays, whatever was being typed");
    __weak PlaybackControlsPanelView *view = one.view;
    ends("the panel goes", ^{ [view clearModel]; });
    CHECK(s.store.list().size() == builtIns().size() + 1, "no copy more");

    const NSRect screen = NSMakeRect(0, 0, 1000, 800);
    const NSSize size = NSMakeSize(400, 300);
    const auto place = [&](NSRect panel) { return PlaybackControlsPlaceBeside(panel, size, screen); };
    CHECK(NSEqualRects(place(NSMakeRect(300, 500, 400, 50)), NSMakeRect(300, 188, 400, 300)), "below");
    CHECK(NSEqualRects(place(NSMakeRect(700, 0, 300, 50)), NSMakeRect(600, 62, 400, 300)), "above, on the screen");
    CHECK(NSEqualRects(place(NSMakeRect(0, 0, 200, 800)), NSMakeRect(212, 250, 400, 300)), "right");
    CHECK(NSEqualRects(place(NSMakeRect(700, 0, 300, 800)), NSMakeRect(288, 250, 400, 300)), "left");
    CHECK(NSEqualRects(place(screen), NSMakeRect(300, 250, 400, 300)), "in the middle");
}

static void checkHold() {
    g_context = "hold";
    ModelSetup s;
    Panel panel(s), bar(s, fakes::kBar, NSMakeSize(320, 60));
    const auto starts = [](Panel &p, NSPoint at) {
        NSGestureRecognizer *hold = p.view.gestureRecognizers.firstObject;
        CHECK([hold isKindOfClass:NSPressGestureRecognizer.class] && !hold.delaysPrimaryMouseButtonEvents && hold.delegate == p.view, "clicks aren't delayed");
        CHECK_FLOAT_EQ(((NSPressGestureRecognizer *)hold).minimumPressDuration, 0.5, "half a second");
        return [p.view gestureRecognizer:hold shouldAttemptToRecognizeWithEvent:mouse(NSEventTypeLeftMouseDown, [p.view convertPoint:at toView:nil], p.window)];
    };
    const NSPoint empty = NSMakePoint(3, 3);
    CHECK(starts(panel, empty), "an empty spot");
    for (const Placed &placed : panel.view.places.items) {
        CHECK(!starts(panel, NSMakePoint(placed.frame.centre().x, placed.frame.centre().y)), "not on a control");
    }
    CHECK(!starts(bar, NSMakePoint(228, 14)) && [bar.view hitTest:[bar.view convertPoint:NSMakePoint(228, 14) toView:bar.view.superview]] == bar.view,
          "not in JL Shell's bar");
    s.settings->setBool(kHoldToCustomize, false);
    CHECK(!starts(panel, empty), "switched off");
    s.settings->setBool(kHoldToCustomize, true);
    __block int command = 0;
    panel.view.onMenuCommand = ^(int c) { command = c; };
    [panel.view held:[[BegunHold alloc] init]];
    CHECK_EQ(command, MenuCustomize, "then as from the menu");
    panel.customize();
    CHECK(!starts(panel, empty), "not while it is edited");
}

int main() {
    @autoreleasepool {
        [NSApplication sharedApplication];
        replace(PlaybackControlsCustomizePanel.class, @selector(orderFront:), ^(PlaybackControlsCustomizePanel *panel, id sender) {
            g_window = panel;
            g_fronts++;
        });
        replace(NSClassFromString(@"PlaybackControlsPaletteEntry"), @selector(beginDraggingSessionWithItems:event:source:),
                ^NSDraggingSession *(NSView *view, NSArray<NSDraggingItem *> *items, NSEvent *event, id source) {
            g_dragged = (NSPasteboardItem *)items.firstObject.item;
            return nil;
        });
        checkInspector();
        checkTitleFormat();
        checkSelectedWhileTyping();
        checkPalette();
        checkUndo();
        checkNoRoom();
        checkEmptyTime();
        checkWindow();
        checkHold();
    }
    TEST_MAIN_END();
}
