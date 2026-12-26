//
//  EditOverlayTests.mm
//  foo_jl_playback_controls_ext
//
//  A panel while its arrangement is edited: what a press, a drag and a key do,
//  that no control works meanwhile, and what VoiceOver gets.
//
// TEST_DEPS: src/UI/PlaybackControlsPanelView.mm src/UI/PlaybackControlsEditOverlay.mm src/UI/PlaybackControlsItemViews.mm src/UI/PlaybackControlsSlider.mm src/UI/PlaybackPlayButton.mm src/UI/TrackInfoView.mm src/UI/VolumeSliderView.mm ../../shared/mac/MacBridge.mm ../../shared/mac/MacImages.mm
// TEST_LIBS: -framework Cocoa -framework ImageIO -framework QuartzCore -DJL_OBJC_PREFIX=playback_controls_tests

#import <Cocoa/Cocoa.h>
#import <objc/runtime.h>
#import "../src/UI/PlaybackControlsEditOverlay.h"
#import "../src/UI/PlaybackControlsItemViews.h"
#import "../src/UI/PlaybackControlsPanelView.h"
#import "../src/UI/TrackInfoView.h"
#include "Bridge.h"
#include "Dragging.h"
#include "TestHarness.h"
#include "playback_controls/tests/ControlsFakes.h"

using namespace jl::playback_controls;
using jl::playback_controls::fakes::ModelSetup;

static NSDraggingItem *g_draggingItem = nil;
static BOOL g_buttonIsDown = NO;

// A real drag needs the real mouse.
@interface PlaybackControlsEditOverlay (Tests)
- (void)draggingSession:(NSDraggingSession *)session endedAtPoint:(NSPoint)point operation:(NSDragOperation)operation;
@end
@interface TestOverlay : PlaybackControlsEditOverlay
@end
@implementation TestOverlay
- (NSDraggingSession *)beginDraggingSessionWithItems:(NSArray<NSDraggingItem *> *)items event:(NSEvent *)event source:(id<NSDraggingSource>)source {
    CHECK_EQ(items.count, 1, "one item");
    g_draggingItem = items.firstObject;
    return nil;
}
- (BOOL)buttonIsDown {
    return g_buttonIsDown;
}
@end

// What the host around the panel gets
@interface HostView : NSView
@property (nonatomic) int events;
@end
@implementation HostView
- (void)mouseDown:(NSEvent *)event { self.events++; }
- (void)mouseUp:(NSEvent *)event { self.events++; }
- (void)rightMouseDown:(NSEvent *)event { self.events++; }
- (void)otherMouseDown:(NSEvent *)event { self.events++; }
- (void)keyDown:(NSEvent *)event { self.events++; }
@end

// A panel that is edited, in a window that is never on screen
struct Panel {
    ModelSetup &s;
    PlaybackControlsPanelDisplay display;
    std::unique_ptr<PanelModel> model;
    PlaybackControlsPanelView *view;
    NSWindow *window;
    HostView *host;
    std::shared_ptr<ArrangementEditor> editor;
    int ends = 0;

    Panel(ModelSetup &setup, const jl::HostParameters &parameters, NSSize size) : s(setup) {
        model = s.panel(parameters, display);
        s.player->stateNow = Player::State{.playing = true, .canSeek = true, .length = 100, .inPlaylist = true};
        s.player->texts = {{"%artist% - %title%", "Artist - Title"}, {"%playback_time% / %length%", "0:01 / 1:40"}};
        view = [[PlaybackControlsPanelView alloc] initWithModel:*model memory:s.memory];
        display.view = view;
        window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 800, 200) styleMask:NSWindowStyleMaskBorderless
                                               backing:NSBackingStoreBuffered defer:YES];
        window.releasedWhenClosed = NO;
        host = [[HostView alloc] initWithFrame:NSMakeRect(0, 0, 800, 200)];
        [window.contentView addSubview:host];
        [host addSubview:view];
        view.frame = NSMakeRect(100, 50, size.width, size.height);
        model->refresh();
        int *ended = &ends;
        view.onEditingEnded = ^{ (*ended)++; };
        begin();
    }
    ~Panel() {
        [view clearModel];
        [host removeFromSuperview];
    }
    void begin() {
        editor = std::make_shared<ArrangementEditor>(s.store, model->arrangement().id, model->key());
        [view beginEditing:editor];
        if (overlay()) object_setClass(overlay(), TestOverlay.class);
        layOut();
        s.take();
    }
    void layOut() { [window.contentView layoutSubtreeIfNeeded]; }
    TestOverlay *overlay() const {
        NSView *top = view.subviews.lastObject;
        return [top isKindOfClass:PlaybackControlsEditOverlay.class] ? (TestOverlay *)top : nil;
    }
    template <class View> View *first(Class kind) const {
        for (NSView *v in view.subviews) if ([v isKindOfClass:kind] && !v.hidden) return (View *)v;
        return nil;
    }
    // Of the n-th item of a type, in the panel's coordinates
    NSRect frame(ItemType type, int n = 0) const {
        ItemId id = 0;
        eachItem(editor->now(), [&](const Item &i) { if (i.type == type && n-- == 0) id = i.id; });
        const Solved solved = solve(model->arrangement(), [&](const Item &i) { return measureOf(i, timeSize()); }, jl::size(view.bounds.size), 1);
        for (const Placed &p : solved.items) if (p.id == id) return jl::cg(p.frame);
        CHECK(false, "the item shows");
        return NSZeroRect;
    }
    jl::Size timeSize() const {
        NSView *time = first<NSView>(PlaybackControlsTimeLabel.class);
        return time ? jl::size(time.intrinsicContentSize) : jl::Size{};
    }
    NSPoint inWindow(NSPoint p) const { return [view convertPoint:p toView:nil]; }
    NSEvent *mouse(NSEventType type, NSPoint at) const {
        return [NSEvent mouseEventWithType:type location:inWindow(at) modifierFlags:0 timestamp:0 windowNumber:window.windowNumber
                                   context:nil eventNumber:0 clickCount:1 pressure:1];
    }
    // As the window does it: the view under the mouse gets the press and what follows.
    NSView *press(NSPoint at) const {
        NSView *hit = [window.contentView hitTest:inWindow(at)];
        [hit mouseDown:mouse(NSEventTypeLeftMouseDown, at)];
        return hit;
    }
    void click(NSPoint at) const { [press(at) mouseUp:mouse(NSEventTypeLeftMouseUp, at)]; }
    Dragging *drag(NSPoint from) const {
        g_draggingItem = nil;
        NSView *hit = press(from);
        [hit mouseDragged:mouse(NSEventTypeLeftMouseDragged, NSMakePoint(from.x + 1, from.y))];
        CHECK(g_draggingItem == nil, "a click may tremble");
        [hit mouseDragged:mouse(NSEventTypeLeftMouseDragged, NSMakePoint(from.x + 5, from.y))];
        Dragging *info = [[Dragging alloc] init];
        info.draggingPasteboard = [NSPasteboard pasteboardWithUniqueName];
        [info.draggingPasteboard clearContents];
        if (g_draggingItem) [info.draggingPasteboard writeObjects:@[ g_draggingItem.item ]];
        return info;
    }
    NSDragOperation over(Dragging *info, NSPoint at) const {
        info.draggingLocation = inWindow(at);
        return [overlay() draggingUpdated:info];
    }
    void drop(Dragging *info, NSPoint at) const {
        const NSDragOperation operation = over(info, at);
        const BOOL done = operation != NSDragOperationNone && [overlay() performDragOperation:info];
        end(at, done ? operation : NSDragOperationNone);
    }
    void end(NSPoint at, NSDragOperation operation) const {
        [overlay() draggingSession:(NSDraggingSession *_Nonnull)nil endedAtPoint:[window convertPointToScreen:inWindow(at)] operation:operation];
    }
    void key(unichar c, NSEventModifierFlags flags = 0, BOOL repeat = NO) const {
        NSString *text = [NSString stringWithCharacters:&c length:1];
        NSEvent *event = [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:flags timestamp:0
                                      windowNumber:window.windowNumber context:nil characters:text charactersIgnoringModifiers:text
                                         isARepeat:repeat keyCode:0];
        if ((flags & NSEventModifierFlagCommand) && [window.contentView performKeyEquivalent:event]) return;
        if (flags & NSEventModifierFlagCommand) return;
        [window.firstResponder keyDown:event];
    }
    std::string shown() const {
        std::string all;
        const auto &a = model->arrangement();
        CHECK(sameContent(a, editor->now()), "the panel shows what is edited");
        const auto list = [&](const std::vector<Item> &items) {
            for (const Item &i : items) {
                all += " " + titleOf(i);
                if (i.type != ItemType::Group) continue;
                all += "(";
                for (const Item &child : i.children) all += " " + titleOf(child);
                all += " )";
            }
        };
        list(a.lead);
        for (const Row &row : a.rows) {
            all += " |";
            for (const auto &zone : row.zones) { all += " ["; list(zone); all += " ]"; }
        }
        all += " |";
        list(a.trail);
        return all;
    }
    std::string selected() const {
        std::string title;
        eachItem(editor->now(), [&](const Item &i) { if (i.id == editor->selected()) title = titleOf(i); });
        return title;
    }
};

static NSPoint middle(NSRect r) {
    return NSMakePoint(NSMidX(r), NSMidY(r));
}

static std::string arrangement(ModelSetup &s, const char *panel, std::vector<Item> items, std::vector<Item> lead = {}) {
    Arrangement a;
    a.id = a.name = "mine";
    a.lead = std::move(lead);
    a.rows.push_back({.zones = {{std::move(items)}}});
    CHECK(static_cast<bool>(s.store.save(a)) && static_cast<bool>(s.store.choose({panel}, "mine")), "stored");
    return a.id;
}

#pragma mark -

// How many controls there are, none of which takes keys
static int refusing(NSView *view) {
    int controls = 0;
    for (NSView *part in view.subviews) {
        if ([part isKindOfClass:NSControl.class]) {
            controls++;
            CHECK(((NSControl *)part).refusesFirstResponder, part.className.UTF8String);
        }
        if ([part isKindOfClass:TrackInfoView.class]) CHECK(((TrackInfoView *)part).refusesFirstResponder, "the text");
        controls += refusing(part);
    }
    return controls;
}

static void checkNothingFires() {
    g_context = "nothing fires";
    ModelSetup s;
    Panel panel(s, fakes::kBar, NSMakeSize(320, 60));
    CHECK(panel.window.firstResponder == panel.overlay(), "the keys are its");
    const std::pair<ItemType, const char *> items[] = {{ItemType::Next, "Next"}, {ItemType::Volume, "Volume"}, {ItemType::Text, "Text"},
                                                       {ItemType::PlayPause, "Play/Pause"}, {ItemType::Stop, "Stop"}, {ItemType::Time, "Time"}};
    for (const auto &[type, title] : items) {
        const NSPoint at = middle(panel.frame(type));
        CHECK([panel.window.contentView hitTest:panel.inWindow(at)] == panel.overlay(), title);
        panel.click(at);
        CHECK(panel.selected() == title, title);
        [[panel.window.contentView hitTest:panel.inWindow(at)] rightMouseDown:panel.mouse(NSEventTypeRightMouseDown, at)];
        [[panel.window.contentView hitTest:panel.inWindow(at)] otherMouseDown:panel.mouse(NSEventTypeOtherMouseDown, at)];
    }
    for (unichar c : {u' ', u'x', u'5'}) panel.key(c);
    CHECK(s.take().empty(), "the player hears nothing");
    CHECK_EQ(panel.host.events, 0, "and neither does the host");
    CHECK(![panel.overlay() mouseDownCanMoveWindow] && [panel.overlay() acceptsFirstMouse:nil], "a press is for the items");

    const int controls = refusing(panel.view);
    CHECK(controls > 6, "no key reaches one");

    panel.click(NSMakePoint(228, 14));
    CHECK(!panel.editor->selected(), "beside the items nothing is picked");

    [panel.view endEditing];
    panel.layOut();
    CHECK(panel.overlay() == nil && panel.ends == 1, "the end");
    NSButton *next = (NSButton *)[panel.window.contentView hitTest:panel.inWindow(middle(panel.frame(ItemType::Next)))];
    CHECK([next.accessibilityLabel isEqual:@"Next"] && !next.refusesFirstResponder, "the button is back");
    [NSApp sendAction:next.action to:next.target from:next];
    CHECK(s.take() == "run Next;", "and works");
}

static void checkDrag() {
    g_context = "drag";
    ModelSetup s;
    arrangement(s, "main", {Item(ItemType::Previous), Item(ItemType::Stop), Item(ItemType::Next), Item(ItemType::Mute)});
    Panel panel(s, {}, NSMakeSize(300, 60));
    // Previous 0 to 28, Stop 34 to 62, Next 68 to 96, Mute 102 to 130
    CHECK(panel.shown() == " | [ Previous Stop Next Mute ] [ ] [ ] |", panel.shown().c_str());
    Dragging *info = panel.drag(NSMakePoint(14, 30));
    CHECK(panel.selected() == "Previous", "the picked item");
    CHECK(g_draggingItem != nil && NSEqualRects(g_draggingItem.draggingFrame, NSMakeRect(0, 16, 28, 28)), "comes along from its place");
    NSString *held = [info.draggingPasteboard stringForType:PlaybackControlsItemPasteboardType];
    CHECK(jl::str(held) == panel.editor->session().text(false), "with the session");
    panel.drop(info, NSMakePoint(65, 30));
    CHECK(panel.shown() == " | [ Stop Previous Next Mute ] [ ] [ ] |", panel.shown().c_str());
    CHECK(panel.selected() == "Previous", "still selected");

    info = panel.drag(NSMakePoint(14, 30));
    panel.drop(info, NSMakePoint(3, 30));
    CHECK(panel.shown() == " Stop | [ Previous Next Mute ] [ ] [ ] |", "beside all rows");
    info = panel.drag(NSMakePoint(14, 30));
    panel.drop(info, NSMakePoint(150, 30));
    CHECK(panel.shown() == " | [ Previous Next Mute ] [ Stop ] [ ] |", panel.shown().c_str());

    // Onto another one: a group. A group goes beside a group.
    info = panel.drag(middle(panel.frame(ItemType::Stop)));
    panel.drop(info, middle(panel.frame(ItemType::Next)));
    CHECK(panel.shown() == " | [ Previous Group( Next Stop ) Mute ] [ ] [ ] |", panel.shown().c_str());
    CHECK(panel.selected() == "Group", "which is selected");
    info = panel.drag(NSMakePoint(NSMaxX(panel.frame(ItemType::Next)) + 3, 30));  // between its items
    CHECK(panel.selected() == "Group", "picked by its gap");
    panel.drop(info, middle(panel.frame(ItemType::Mute)));
    CHECK(panel.shown() == " | [ Previous Group( Next Stop ) Mute ] [ ] [ ] |", "a group isn't grouped");
    info = panel.drag(NSMakePoint(NSMaxX(panel.frame(ItemType::Next)) + 3, 30));
    panel.drop(info, NSMakePoint(NSMaxX(panel.frame(ItemType::Mute)) - 1, 30));
    CHECK(panel.shown() == " | [ Previous Mute Group( Next Stop ) ] [ ] [ ] |", "it moves as a whole");

    // To where it is
    const std::string before = panel.shown();
    info = panel.drag(middle(panel.frame(ItemType::Mute)));
    panel.drop(info, middle(panel.frame(ItemType::Mute)));
    CHECK(panel.shown() == before, "nothing changes");

    // Out of the panel
    const auto letGo = [&](NSPoint at, BOOL buttonDown) {
        panel.drag(middle(panel.frame(ItemType::Mute)));
        g_buttonIsDown = buttonDown;
        panel.end(at, NSDragOperationNone);
        g_buttonIsDown = NO;
    };
    letGo(NSMakePoint(100, 75), NO);
    CHECK(panel.shown() == before, "a little outside");
    letGo(NSMakePoint(100, 120), YES);
    CHECK(panel.shown() == before, "Escape");
    letGo(NSMakePoint(100, 120), NO);
    CHECK(panel.shown() == " | [ Previous Group( Next Stop ) ] [ ] [ ] |", "it is removed");
    CHECK(s.take().empty(), "the player heard nothing");
}

// A divider is 1 pt wide.
static void checkNarrowItems() {
    g_context = "narrow items";
    ModelSetup s;
    Item space(ItemType::Space), group(ItemType::Group);
    space.width = 2;
    group.children = {Item(ItemType::Mute), Item(ItemType::Divider), Item(ItemType::Random)};
    arrangement(s, "main", {Item(ItemType::Previous), Item(ItemType::Divider), Item(ItemType::Stop), space, Item(ItemType::Next), group});
    Panel panel(s, {}, NSMakeSize(400, 60));
    const std::string all = panel.shown();
    const auto picks = [&](NSPoint at) {
        panel.click(at);
        return panel.selected();
    };
    const auto beside = [&](NSRect frame, double x) { return NSMakePoint(NSMidX(frame) + x, NSMidY(frame)); };
    const NSRect divider = panel.frame(ItemType::Divider), gap = panel.frame(ItemType::Space);
    CHECK(NSWidth(divider) == 1 && NSWidth(gap) == 2, "as narrow as ever");
    for (const double x : {-3.0, 0.0, 3.0}) {
        CHECK(picks(beside(divider, x)) == "Divider", "beside a divider");
        CHECK(picks(beside(gap, x)) == "Space", "beside a small space, over its neighbours");
        CHECK(picks(beside(panel.frame(ItemType::Divider, 1), x)) == "Divider", "in a group");
    }
    CHECK(picks(beside(gap, -6)) == "Stop" && picks(beside(gap, 6)) == "Next", "the neighbours have the rest");
    CHECK(picks(beside(divider, 5)).empty(), "and there is a gap");

    Dragging *info = panel.drag(beside(divider, -3));
    CHECK(g_draggingItem && NSWidth(g_draggingItem.draggingFrame) == 9, "one can see what comes along");
    panel.drop(info, NSMakePoint(NSMaxX(panel.frame(ItemType::Stop)) - 6, 30));
    CHECK(panel.shown() == " | [ Previous Stop Divider Space Next Group( Mute Divider Random Track ) ] [ ] [ ] |", panel.shown().c_str());
    CHECK(panel.editor->undo() && panel.shown() == all, "back");
    panel.layOut();
    panel.drag(beside(divider, 3));
    panel.end(NSMakePoint(100, 120), NSDragOperationNone);
    CHECK(panel.shown() == " | [ Previous Stop Space Next Group( Mute Divider Random Track ) ] [ ] [ ] |", "dragged out");
}

static void checkDropLine() {
    g_context = "drop line";
    ModelSetup s;
    Panel panel(s, fakes::kBar, NSMakeSize(400, 60));
    const ItemType row[] = {ItemType::Previous, ItemType::Stop, ItemType::PlayPause, ItemType::Next};
    for (size_t i = 0; i < std::size(row); i++) {
        const NSRect frame = panel.frame(row[i]);
        for (const bool after : {false, true}) {
            const NSPoint at = NSMakePoint(after ? NSMaxX(frame) - 2 : NSMinX(frame) + (i == 0 ? 6 : 2), NSMidY(frame));
            panel.click(at);
            const ItemId picked = panel.editor->selected().value_or(0);
            const Solved solved = solve(panel.model->arrangement(), [&](const Item &item) { return measureOf(item, panel.timeSize()); }, {400, 60}, 1);
            const auto place = dropAt(panel.editor->now(), solved, jl::point(at));
            CHECK(place && place->row == 1 && place->zone == Zone::Left, "in the same row");
            if (!place) continue;
            const auto &items = panel.editor->now().rows[1].zones[0];
            CHECK_EQ(items[place->index - (after ? 1 : 0)].id, picked, "the line is beside the item that a press picks");
            const double before = i == 0 ? NSMinX(frame) + kDropLineWidth : NSMinX(frame) + 0.51;  // at the panel's edge it lies on the item
            CHECK(after ? place->line.right() >= NSMaxX(frame) : place->line.right() <= before, "on that side");
        }
    }
}

// In front of a row's first item and behind its last, at the middle of their height
static void checkDropAtEnds() {
    g_context = "drop at the ends";
    for (const bool margins : {false, true}) {
        for (const ItemSize size : {ItemSize::Small, ItemSize::Medium, ItemSize::Large}) {
            ModelSetup s;
            Arrangement a;
            a.id = a.name = "mine";
            a.margins = margins;
            const auto item = [&](ItemType type) { Item i(type); i.size = size; return i; };
            a.rows.push_back({.zones = {{{item(ItemType::Previous), item(ItemType::Stop)}, {}, {item(ItemType::Next), item(ItemType::Mute)}}}});
            CHECK(static_cast<bool>(s.store.save(a)) && static_cast<bool>(s.store.choose({"main"}, "mine")), "stored");
            // As high as the items: there is no way in from above.
            Panel panel(s, {}, NSMakeSize(300, points(size)));
            const double middleY = points(size) / 2, edge = margins ? 8 : 4;
            for (const double in : {edge + 1, edge + 5}) {
                panel.drop(panel.drag(middle(panel.frame(ItemType::Stop))), NSMakePoint(in, middleY));
                CHECK(panel.shown() == " | [ Stop Previous ] [ ] [ Next Mute ] |", panel.shown().c_str());
                CHECK(panel.editor->undo(), "back");
                panel.layOut();
                panel.drop(panel.drag(middle(panel.frame(ItemType::Next))), NSMakePoint(300 - in, middleY));
                CHECK(panel.shown() == " | [ Previous Stop ] [ ] [ Mute Next ] |", panel.shown().c_str());
                CHECK(panel.editor->undo(), "back");
                panel.layOut();
            }
            panel.drop(panel.drag(middle(panel.frame(ItemType::Stop))), middle(panel.frame(ItemType::Previous)));
            CHECK(panel.shown() == " | [ Group( Previous Stop ) ] [ ] [ Next Mute ] |", "a group all the same");
            CHECK(panel.editor->undo(), "back");
            panel.layOut();
            panel.drop(panel.drag(middle(panel.frame(ItemType::Stop))), NSMakePoint(1, middleY));
            CHECK(panel.shown() == " Stop | [ Previous ] [ ] [ Next Mute ] |", "and beside all rows");
        }
    }
}

static void checkForeignDrag() {
    g_context = "foreign drag";
    ModelSetup s;
    Panel one(s, {}, NSMakeSize(500, 60));
    Dragging *info = one.drag(middle(one.frame(ItemType::Next)));
    CHECK_EQ(one.over(info, NSMakePoint(20, 20)), NSDragOperationMove, "its own panel takes it");
    Panel two(s, fakes::kBar, NSMakeSize(320, 60));
    CHECK(!one.overlay() && one.ends == 1 && two.overlay(), "one panel is edited at a time");
    const std::string before = two.shown();
    CHECK_EQ(two.over(info, NSMakePoint(50, 20)), NSDragOperationNone, "another panel refuses it");
    Dragging *own = two.drag(middle(two.frame(ItemType::Next)));
    CHECK_EQ(two.over(info, NSMakePoint(50, 20)), NSDragOperationNone, "also with a drag of its own under way, by the session");
    CHECK(![two.overlay() performDragOperation:info], "at the drop too");
    CHECK(two.shown() == before, "nothing changed");
    CHECK_EQ(two.over(own, NSMakePoint(50, 20)), NSDragOperationMove, "its own drag");
    two.editor->select(std::nullopt);
    CHECK_EQ(two.over(own, NSMakePoint(50, 20)), NSDragOperationNone, "not once the arrangement may be another");
}

static void checkKeys() {
    g_context = "keys";
    ModelSetup s;
    arrangement(s, "main", {Item(ItemType::Previous), Item(ItemType::Stop), Item(ItemType::Next)});
    Panel panel(s, {}, NSMakeSize(300, 60));
    const std::string start = panel.shown();
    panel.key(NSRightArrowFunctionKey);
    CHECK(panel.selected() == "Previous", "the first");
    panel.key(NSRightArrowFunctionKey);
    panel.key(NSDownArrowFunctionKey);
    CHECK(panel.selected() == "Next", "on");
    panel.key(NSRightArrowFunctionKey);
    CHECK(panel.selected() == "Next", "the last");
    panel.key(NSLeftArrowFunctionKey);
    panel.key(NSUpArrowFunctionKey);
    CHECK(panel.selected() == "Previous", "back");
    panel.key(NSRightArrowFunctionKey, NSEventModifierFlagShift);
    CHECK(panel.selected() == "Previous" && panel.shown() == start, "Shift has no meaning");

    panel.key(NSRightArrowFunctionKey, NSEventModifierFlagOption);
    CHECK(panel.shown() == " | [ Stop Previous Next ] [ ] [ ] |", "Option moves");
    CHECK(panel.selected() == "Previous", "the selected one");
    panel.key(NSLeftArrowFunctionKey, NSEventModifierFlagOption);
    panel.key(NSLeftArrowFunctionKey, NSEventModifierFlagOption);
    CHECK(panel.shown() == " Previous | [ Stop Next ] [ ] [ ] |", "into the block");
    panel.key(NSDeleteCharacter);
    CHECK(panel.shown() == " | [ Stop Next ] [ ] [ ] |", "Delete");
    panel.key(NSRightArrowFunctionKey);
    panel.key(NSDeleteFunctionKey, 0, YES);
    CHECK(panel.shown() == " | [ Stop Next ] [ ] [ ] |", "a held key doesn't clear all");

    panel.key('z', NSEventModifierFlagCommand);
    CHECK(panel.shown() == " Previous | [ Stop Next ] [ ] [ ] |", "undone");
    panel.key('Z', NSEventModifierFlagCommand | NSEventModifierFlagShift);
    CHECK(panel.shown() == " | [ Stop Next ] [ ] [ ] |", "and redone");
    for (int i = 0; i < 5; i++) panel.key('z', NSEventModifierFlagCommand);
    CHECK(panel.shown() == start, "all undone");
    [panel.window makeFirstResponder:nil];
    panel.key('Z', NSEventModifierFlagCommand | NSEventModifierFlagShift);
    CHECK(panel.shown() == start, "elsewhere Cmd-Z isn't the panel's");

    for (unichar c : {(unichar)NSCarriageReturnCharacter, (unichar)0x1B}) {
        const int before = panel.ends;
        [panel.window makeFirstResponder:panel.overlay()];
        panel.key(c, 0, YES);
        CHECK(panel.overlay() != nil, "a held key doesn't end it");
        panel.key(c);
        CHECK(panel.overlay() == nil && panel.ends == before + 1, "Return and Escape do");
        panel.begin();
    }
    CHECK_EQ(panel.host.events, 0, "the host got no key");
    CHECK(s.take().empty(), "nor the player");
}

static NSArray *childrenOf(Panel &panel) {
    NSArray *children = panel.view.accessibilityChildren;
    CHECK(children.count == 1 && children.firstObject == panel.overlay(), "the controls are gone for VoiceOver");
    return [children.firstObject accessibilityChildren];
}

static void checkVoiceOver() {
    g_context = "VoiceOver";
    ModelSetup s;
    Item space(ItemType::Space);
    arrangement(s, "main", {Item(ItemType::Previous), space, Item(ItemType::Next)});
    Panel panel(s, {}, NSMakeSize(300, 60));
    NSArray<NSAccessibilityElement *> *items = childrenOf(panel);
    const auto labels = [&] { return [[childrenOf(panel) valueForKey:@"accessibilityLabel"] componentsJoinedByString:@","]; };
    CHECK([labels() isEqual:@"Previous,Space,Next"], "each item, a space too");
    CHECK(NSEqualRects(items[2].accessibilityFrameInParentSpace, panel.frame(ItemType::Next)), "where it is");
    const auto act = [&](NSUInteger item, NSString *name) {
        for (NSAccessibilityCustomAction *action in [childrenOf(panel)[item] accessibilityCustomActions]) {
            if ([action.name isEqual:name]) return (BOOL)action.handler();
        }
        return NO;
    };
    CHECK([items[2] accessibilityPerformPress] && panel.selected() == "Next", "a press selects");
    CHECK(items[2].accessibilitySelected && !items[0].accessibilitySelected, "and says so");
    CHECK([panel.overlay() accessibilityFocusedUIElement] == items[2], "the focus is there");
    CHECK(act(2, @"Move Left") && [labels() isEqual:@"Previous,Next,Space"], "Move Left");
    CHECK([panel.overlay() accessibilityFocusedUIElement] == childrenOf(panel)[1], "the focus goes along");
    CHECK(act(0, @"Move Right") && [labels() isEqual:@"Next,Previous,Space"], "Move Right");
    NSAccessibilityElement *last = childrenOf(panel)[2];
    CHECK(act(1, @"Remove") && [labels() isEqual:@"Next,Space"], "Remove");
    const std::string before = panel.shown();
    CHECK(!last.accessibilityCustomActions[2].handler() && panel.shown() == before, "one that is gone does nothing");
    const NSPoint on = [panel.window convertPointToScreen:panel.inWindow(middle(panel.frame(ItemType::Next)))];
    CHECK([panel.view accessibilityHitTest:on] == childrenOf(panel)[0], "under the pointer");
    PlaybackControlsEditOverlay *overlay = panel.overlay();
    [panel.view endEditing];
    CHECK(![panel.view.accessibilityChildren containsObject:overlay], "the controls are back");
}

static void checkSession() {
    g_context = "session";
    ModelSetup s;
    Panel other(s, {}, NSMakeSize(500, 60)), panel(s, {}, NSMakeSize(500, 60));
    CHECK(panel.editor->id() == kClassicId, "a built-in one");
    panel.click(middle(panel.frame(ItemType::Next)));
    panel.key(NSDeleteCharacter);
    CHECK(panel.overlay() && panel.editor->id() != kClassicId && panel.model->arrangement().id == panel.editor->id(), "goes on with the copy");
    CHECK(other.model->arrangement().id == panel.editor->id(), "which all with this key show");
    CHECK(panel.window.firstResponder == panel.overlay(), "and keeps the keys");
    panel.view.frame = NSMakeRect(0, 0, 200, 40);
    panel.layOut();
    CHECK(NSEqualRects(panel.overlay().frame, panel.view.bounds), "it covers the panel");

    CHECK_EQ(panel.ends, 0, "no end so far");
    CHECK(static_cast<bool>(s.store.rename(panel.editor->id(), "Another name")) && panel.overlay(), "a new name doesn't end it");
    CHECK(static_cast<bool>(s.store.choose({"main"}, kCompactId)), "chosen");
    CHECK(!panel.overlay() && panel.ends == 1, "another arrangement does");
    panel.layOut();
    CHECK(sameContent(panel.model->arrangement(), *builtIn(kCompactId)) && panel.first<NSView>(PlaybackControlsVolumeItem.class), "which shows");
    panel.begin();
    [panel.view clearModel];
    CHECK(!panel.overlay() && panel.ends == 2, "and so does the panel's end");
    [panel.view beginEditing:panel.editor];
    CHECK(!panel.overlay(), "nothing starts then");
}

// Something is drawn for the selection, the zones and the drop.
static void checkDrawing() {
    g_context = "drawing";
    ModelSetup s;
    arrangement(s, "main", {Item(ItemType::Previous), Item(ItemType::Space)});
    Panel panel(s, {}, NSMakeSize(300, 60));
    const auto picture = [&] {
        PlaybackControlsEditOverlay *overlay = panel.overlay();
        NSBitmapImageRep *rep = [overlay bitmapImageRepForCachingDisplayInRect:overlay.bounds];
        [overlay cacheDisplayInRect:overlay.bounds toBitmapImageRep:rep];
        return rep.TIFFRepresentation;
    };
    NSData *const plain = picture();
    panel.click(NSMakePoint(14, 30));
    NSData *const selected = picture();
    CHECK(![plain isEqual:selected], "the selection");
    Dragging *info = panel.drag(NSMakePoint(14, 30));
    NSData *const dragged = picture();
    CHECK(![selected isEqual:dragged], "the places at the ends");
    panel.over(info, NSMakePoint(60, 30));
    NSData *const line = picture();
    CHECK(![dragged isEqual:line], "the line");
    panel.over(info, NSMakePoint(297, 30));
    CHECK(![line isEqual:picture()], "beside all rows");
    [panel.overlay() draggingExited:info];
    CHECK([dragged isEqual:picture()], "no line outside");
}

int main() {
    @autoreleasepool {
        [NSApplication sharedApplication];
        checkNothingFires();
        checkDrag();
        checkNarrowItems();
        checkDropLine();
        checkDropAtEnds();
        checkForeignDrag();
        checkKeys();
        checkVoiceOver();
        checkSession();
        checkDrawing();
    }
    TEST_MAIN_END();
}
