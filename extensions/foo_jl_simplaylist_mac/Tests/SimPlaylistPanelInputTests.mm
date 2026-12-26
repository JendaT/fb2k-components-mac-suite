//
//  SimPlaylistPanelInputTests.mm
//  foo_simplaylist_mac
//
//  What the panel's window tells its controller of AppKit's events: keys, presses, the wheel, drags, the focus, the cursor
//  and the tag field, over PanelWindow with a controller that writes down each call and answers as a case wants. What the
//  controller makes of them is core's (ListInputTests, GridViewModelTests, LinkSessionTests, PanelControllerTests). The
//  windows are never ordered in.
//
//  The status pill as well: what it draws, that nothing is left outside it on the screen, its corners, which are the
//  list's, and what a screen reader has.
//
// TEST_LIBS: panel
// TEST_FRAMEWORKS: Metal
//

#import "PanelFixture.h"
#import "ViewFixtures.h"
#import "../src/UI/SimPlaylistPanelList.h"
#import "../src/UI/SimPlaylistPanelWindow.h"
#import "../src/UI/SimPlaylistStatusPill.h"
#import "../src/UI/SimPlaylistTagField.h"
#import "../src/UI/SimPlaylistDragItem.h"
#import "../src/UI/SimPlaylistDropPayload.h"
#import "../../../shared/UIStyles.h"
#include "../../../shared/jl_pasteboard.h"
#include "../../../shared/mac/Services.h"
#include "simplaylist/HeaderBarModel.h"
#include "simplaylist/RoleBandPlan.h"
#include "simplaylist/RowPaintPlan.h"
#include "simplaylist/StatusViews.h"

#import <Metal/Metal.h>

using namespace panel_fixture;
using namespace jl::simplaylist;
using fixtures::Bitmap;
using fixtures::drawSlice;
using fixtures::resolved;
using fixtures::RGBA;
using fixtures::sameRGB;
using status::Icon;
using status::State;
using simplaylist::PanelWindow;

namespace {

constexpr NSEventModifierFlags kShift = NSEventModifierFlagShift, kCmd = NSEventModifierFlagCommand, kOption = NSEventModifierFlagOption,
                               kControl = NSEventModifierFlagControl, kCaps = NSEventModifierFlagCapsLock,
                               kFunction = NSEventModifierFlagFunction, kPad = NSEventModifierFlagNumericPad;

std::string modifiersOf(unsigned held) {
    return std::string(held & jl::ModShift ? " shift" : "") + (held & jl::ModPrimary ? " cmd" : "") + (held & jl::ModAlt ? " option" : "") +
           (held & jl::ModMacControl ? " control" : "");
}
std::string keyOf(const jl::KeyInput &k) {
    static const char *const names[] = {"none", "up", "down", "left", "right", "pageUp", "pageDown", "home", "end", "return", "escape",
                                        "tab", "space", "delete", "backspace", "f2"};
    return (k.key == jl::Key::Character ? "'" + k.text + "'" : names[(int)k.key]) + modifiersOf(k.modifiers) + (k.repeat ? " held" : "");
}
std::string partOf(PanelPart part) {
    static const char *const names[] = {"list", "header", "band", "find", "pill"};
    return names[(int)part];
}
std::string number(double value) { char out[32]; std::snprintf(out, sizeof out, "%g", value); return out; }
std::string at(jl::Point p) { return " " + number(p.x) + "," + number(p.y); }

struct Heard final : PanelInput {
    std::string log;
    bool takesShortcut = true, takesKey = true, takesWheel = false, takesCursor = true, takesDrop = true, opensList = true;
    DropEffect effect = DropEffect::Copy;
    std::string tip;
    PanelLook looks;
    status::Line line;
    bool stale = false;

    void say(const std::string &what) { log += (log.empty() ? "" : "; ") + what; }
    std::string take() { return std::exchange(log, {}); }
    static std::string pointer(const PanelPointer &p) {
        return at(p.at) + " x" + std::to_string(p.clicks) + modifiersOf(p.modifiers) + (p.focuses ? " focusing" : "");
    }

    void opened() override {}
    void firstDrawn() override { say("drawn"); }
    void resized() override {}
    void sceneChanged() override { say("scene"); }
    void focusChanged(bool focused) override { say(focused ? "focus" : "no focus"); }
    void themeChanged() override {}
    void quitting() override {}
    void closed() override {}
    jl::HostParameters configuration() const override { return {}; }
    void configure(const jl::HostParameters &) override {}
    PanelLook look() const override { return looks; }
    RowPaintPlan listPlan(const jl::Rect &, const jl::Rect &) override { return {}; }
    std::string_view rowText(int64_t, int) const override { return {}; }
    std::string_view rowGlyph(int64_t) const override { return {}; }
    std::vector<HeadingRun> heading(int64_t, int64_t, bool) const override { return {}; }
    art::ArtPicturePtr cover(int64_t) const override { return nullptr; }
    bool coverComes(int64_t) const override { return false; }
    HeaderPlan headerPlan(jl::Size, const jl::Rect &) const override { return {}; }
    BandButton band;
    BandBack back;
    BandButton bandButton() const override { return band; }
    BandBack bandBack() const override { return back; }
    RoleBandPlan bandPlan(jl::Size, std::optional<jl::Rect>) const override { return {}; }
    status::PillPlan pillPlan(jl::Size size) const override { return status::pillPlan(size, line, stale, *jl::makeTextMeasurer()); }
    FindBarState findBar() const override { return {}; }
    ToolTip listToolTip(jl::Point p) const override { return {tip.empty() ? "" : tip + at(p), {}}; }
    std::string spoken(PanelPart part) const override { return part == PanelPart::StatusPill ? status::pillSpoken(line) : ""; }
    double lineHeight() const override { return 22; }
    void scrolled(jl::Point offset) override { say("scrolled" + at(offset)); }
    void scrollHeldChanged(bool) override {}
    void pressed(PanelPart part, const PanelPointer &p) override { say("press " + partOf(part) + pointer(p)); }
    void dragged(PanelPart part, const PanelPointer &p) override { say("drag " + partOf(part) + pointer(p)); }
    void released(PanelPart part, const PanelPointer &p) override { say("release " + partOf(part) + pointer(p)); }
    void pressCancelled(PanelPart) override {}
    void hovered(PanelPart part, std::optional<jl::Point> p) override { say("hover " + partOf(part) + (p ? at(*p) : " none")); }
    bool cursorWanted(PanelPart part, jl::Point p) override { say("cursor " + partOf(part) + at(p)); return takesCursor; }
    bool wheel(const jl::WheelInput &w, WheelPhase) override {
        say("wheel " + number(w.dy) + (w.precise ? " points" : " lines") + modifiersOf(w.modifiers));
        return takesWheel;
    }
    bool shortcut(const jl::KeyInput &k) override { say("shortcut " + keyOf(k)); return takesShortcut; }
    bool wantsKey(const jl::KeyInput &) const override { return true; }
    bool key(const jl::KeyInput &k) override { say("key " + keyOf(k)); return takesKey; }
    void sawInput(InputSeen, unsigned) override {}
    void menuWanted(PanelPart part, std::optional<jl::Point> p) override { say("menu " + partOf(part) + (p ? at(*p) : "")); }
    void bandPressed() override { say("band"); }
    void bandBackPressed() override { say("back"); }
    bool pillPressed() override { say("pill"); return opensList; }
    bool can(PanelCommand) const override { return false; }
    void run(PanelCommand) override {}
    std::optional<size_t> playlist() const override { return {}; }
    metadb_handle_list selectedTracks() const override { return {}; }
    GUID selectionType() const override { return {}; }
    DropEffect dragOver(PanelDrop &drop, jl::Point p, bool copy) override {
        say("over" + at(p) + (copy ? " copy" : "") + (drop.ours() ? " ours" : "") + (drop.hasEntities() ? " entities" : "") +
            (drop.hasTracks() ? " tracks" : "") + (drop.hasFiles() ? " files" : ""));
        return effect;
    }
    void dragLeft() override { say("left"); }
    bool dropped(PanelDrop &, jl::Point p, bool copy) override { say("dropped" + at(p) + (copy ? " copy" : "")); return takesDrop; }
    void dragEnded(DropEffect) override {}
    void tagFieldEnded(TagFieldEnd how) override {
        say(how == TagFieldEnd::Return ? "field return" : how == TagFieldEnd::Escape ? "field escape" : "field left");
    }
    void findEdited(std::string_view) override {}
    void findStepped(bool) override {}
    void findClosed(bool) override {}
    void statusListClosed(std::optional<double>) override {}
};

}  // namespace

// Above the list in the chain: what the list passes on.
@interface NextResponder : NSResponder
@property (nonatomic) int keys, wheels, cursors;
@end
@implementation NextResponder
- (void)keyDown:(NSEvent *)event { _keys++; }
- (void)scrollWheel:(NSEvent *)event { _wheels++; }
- (void)cursorUpdate:(NSEvent *)event { _cursors++; }
@end

// A subview: counts the key equivalents that go on.
@interface KeyEquivalentRecorder : NSView
@property (nonatomic) int offered;
@end
@implementation KeyEquivalentRecorder
- (BOOL)performKeyEquivalent:(NSEvent *)event { _offered++; return NO; }
@end

namespace {

// 400 by 300, the list below a header of 28 and as long as 1000.
struct In {
    std::shared_ptr<Heard> heard = std::make_shared<Heard>();
    std::shared_ptr<PanelWindow> panel = std::make_shared<PanelWindow>(simplaylist::PanelAround{});
    NSWindow *window = nil;
    NextResponder *next = [[NextResponder alloc] init];
    static inline NSInteger presses = 0;

    explicit In(bool inWindow = true) {
        NSView *root = panel->open(heard);
        panel->place({.list = {0, 28, 400, 272}, .header = {0, 0, 400, 28}});
        panel->setDocument({400, 1000}, {0, 0});
        if (inWindow) {
            window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 400, 300) styleMask:NSWindowStyleMaskBorderless
                                                   backing:NSBackingStoreBuffered defer:YES];
            window.releasedWhenClosed = NO;
            window.contentView = root;
        }
        list().nextResponder = next;
        heard->take();
    }
    ~In() {
        panel->close();
        window.contentView = [[NSView alloc] init];
    }
    In(const In &) = delete;
    SimPlaylistPanelList *list() const { return panel->list(); }
    SimPlaylistPanelPart *pill() const { return panel->part(PanelPart::StatusPill); }
    void focus() const {
        [window makeFirstResponder:list()];
        heard->take();
    }
    void scrollTo(CGFloat y) const {
        [panel->scroll().contentView scrollToPoint:NSMakePoint(0, y)];
        [panel->scroll() reflectScrolledClipView:panel->scroll().contentView];
        heard->take();
    }
    // A place from the corner of what is seen, as the window has it.
    NSPoint seen(CGFloat x, CGFloat y) const { return NSMakePoint(x, 300 - 28 - y); }
    NSEvent *mouse(NSEventType type, NSPoint where, NSEventModifierFlags flags = 0, NSInteger clicks = 1, NSInteger press = 0) const {
        return [NSEvent mouseEventWithType:type location:where modifierFlags:flags timestamp:7.5 windowNumber:window.windowNumber context:nil
                               eventNumber:press ?: ++presses clickCount:clicks pressure:1];
    }
};

NSString *functionKey(unichar character) { return [NSString stringWithCharacters:&character length:1]; }
NSEvent *key(NSString *plain, NSEventModifierFlags flags = 0, BOOL repeat = NO, NSString *typed = nil) {
    return [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:flags timestamp:0 windowNumber:0 context:nil
                          characters:typed ?: plain charactersIgnoringModifiers:plain isARepeat:repeat keyCode:0];
}

// What the event names a key by: what it types without modifiers.
void testKeys() {
    struct Case {
        const char *name;
        NSEvent *event;
        const char *heard;                         // "": passed on unasked
    };
    NSString *const enter = functionKey(NSEnterCharacter);
    const Case cases[] = {
        {"Up", key(functionKey(NSUpArrowFunctionKey), kFunction | kPad), "key up"},
        {"Up, held", key(functionKey(NSUpArrowFunctionKey), kFunction | kPad, YES), "key up held"},
        {"Down", key(functionKey(NSDownArrowFunctionKey)), "key down"},
        {"Shift+Down", key(functionKey(NSDownArrowFunctionKey), kShift), "key down shift"},
        {"Down with the other three", key(functionKey(NSDownArrowFunctionKey), kCmd | kOption | kControl), "key down cmd option control"},
        {"Page Up", key(functionKey(NSPageUpFunctionKey), kFunction), "key pageUp"},
        {"Page Down", key(functionKey(NSPageDownFunctionKey), kFunction), "key pageDown"},
        {"Home", key(functionKey(NSHomeFunctionKey)), "key home"},
        {"Shift+End", key(functionKey(NSEndFunctionKey), kShift), "key end shift"},
        {"Left", key(functionKey(NSLeftArrowFunctionKey)), "key left"},
        {"Right with Caps Lock", key(functionKey(NSRightArrowFunctionKey), kCaps), "key right"},
        {"Space", key(@" "), "key space"},
        {"Space with modifiers", key(@" ", kShift | kCmd | kOption | kControl), "key space shift cmd option control"},
        {"Space, held", key(@" ", 0, YES), "key space held"},
        {"Return", key(@"\r"), "key return"},
        {"Return, held", key(@"\r", 0, YES), "key return held"},
        {"Cmd+Return", key(@"\r", kCmd), "key return cmd"},
        {"Option+Return", key(@"\r", kOption), "key return option"},
        {"Option+Shift+Return", key(@"\r", kOption | kShift), "key return shift option"},
        {"Enter", key(enter, kPad), "key return"},
        {"Option+Enter with Caps Lock", key(enter, kOption | kCaps), "key return option"},
        {"a line feed", key(@"\n"), ""},
        {"Tab", key(@"\t"), "key tab"},
        {"Escape", key(@"\x1b"), "key escape"},
        {"F2", key(functionKey(NSF2FunctionKey)), "key f2"},
        {"no character", key(@""), ""},
        {"Backspace, held", key(functionKey(NSDeleteCharacter), 0, YES), "key backspace held"},
        {"the other Backspace", key(functionKey(NSBackspaceCharacter), kOption), "key backspace option"},
        {"forward Delete", key(functionKey(NSDeleteFunctionKey), kFunction), "key delete"},
        {"a", key(@"a"), "key 'a'"},
        {"Cmd+Shift+A", key(@"A", kCmd | kShift), "key 'A' shift cmd"},
        {"Cmd+A, held", key(@"a", kCmd, YES), "key 'a' cmd held"},
        {"q", key(@"q"), "key 'q'"},
        {"Q", key(@"Q", kShift), "key 'Q' shift"},
        {"Option+Q", key(@"q", kOption, NO, @"\u0153"), "key 'q' option"},
        {"Control+Q", key(@"q", kControl, NO, @"\x11"), "key 'q' control"},
        // Another script's layout types a Latin letter with Command.
        {"Cyrillic ef with Command", key(@"\u0444", kCmd, NO, @"a"), "key '\u0444' cmd"},
        {"a ring with Option", key(@"\u00e5", kOption, NO, @"q"), "key '\u00e5' option"},
        {"Cyrillic short i", key(@"\u0439"), "key '\u0439'"},
    };
    const In in;
    for (const Case &c : cases) {
        g_context = c.name;
        for (const bool taken : {true, false}) {
            in.heard->takesKey = taken;
            in.next.keys = 0;
            [in.list() keyDown:c.event];
            CHECK_STR(in.heard->take(), c.heard, "heard");
            CHECK_EQ(in.next.keys, taken && *c.heard ? 0 : 1, "what isn't taken goes on");
        }
    }
}

// Of the window's first responder. With Caps Lock on, Command with a letter isn't the view's.
void testShortcuts() {
    NSString *const backspace = functionKey(NSDeleteCharacter), *const forward = functionKey(NSDeleteFunctionKey);
    struct Case {
        const char *name;
        NSEvent *event;
        const char *heard;                         // "": not asked
    };
    const Case cases[] = {
        {"Cmd+Z", key(@"z", kCmd), "shortcut 'z' cmd"},
        {"Cmd+Shift+Z", key(@"Z", kCmd | kShift), "shortcut 'Z' shift cmd"},
        {"Cmd+Z, held", key(@"z", kCmd, YES), "shortcut 'z' cmd held"},
        {"Cmd+Option+Z", key(@"z", kCmd | kOption, NO, @"\u03a9"), "shortcut 'z' cmd option"},
        {"Cmd+Control+Z", key(@"z", kCmd | kControl), "shortcut 'z' cmd control"},
        {"Cmd+Z with Caps Lock", key(@"Z", kCmd | kCaps), ""},
        {"Cmd+Shift+F with Caps Lock", key(@"F", kCmd | kShift | kCaps), ""},
        {"z", key(@"z"), "shortcut 'z'"},
        {"Cmd+Backspace", key(backspace, kCmd), "shortcut backspace cmd"},
        {"Cmd+Option+Backspace with Caps Lock", key(backspace, kCmd | kOption | kCaps), "shortcut backspace cmd option"},
        {"Cmd+Delete", key(forward, kCmd | kFunction), "shortcut delete cmd"},
        {"no character", key(@"", kCmd), ""},
        {"Cmd+Cyrillic ya", key(@"\u044f", kCmd, NO, @"z"), "shortcut '\u044f' cmd"},
        {"Cmd+Cyrillic pe", key(@"\u043f", kCmd, NO, @"g"), "shortcut '\u043f' cmd"},
    };
    const In in;
    KeyEquivalentRecorder *inside = [[KeyEquivalentRecorder alloc] init];
    [in.list() addSubview:inside];
    for (const Case &c : cases) {
        g_context = c.name + std::string(", the focus elsewhere");
        CHECK(![in.list() performKeyEquivalent:c.event] && inside.offered == 1, "goes on");
        CHECK_STR(in.heard->take(), "", "unasked");
        inside.offered = 0;
    }
    in.focus();
    for (const Case &c : cases) {
        g_context = c.name;
        for (const bool taken : {true, false}) {
            in.heard->takesShortcut = taken;
            CHECK_EQ([in.list() performKeyEquivalent:c.event], taken && *c.heard, "taken or not");
            CHECK_STR(in.heard->take(), c.heard, "asked");
            CHECK_EQ(inside.offered, taken && *c.heard ? 0 : 1, "what isn't taken goes on");
            inside.offered = 0;
        }
    }
    [inside removeFromSuperview];
}

// Command alone with [, by the character or, where that key types no ASCII one, by its place (S52).
void testBackKey() {
    const unsigned short kBracket = 33;
    const auto press = [](NSString *characters, NSEventModifierFlags flags, unsigned short code, bool repeat = false) {
        return [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:flags timestamp:0 windowNumber:0 context:nil
                              characters:characters charactersIgnoringModifiers:characters isARepeat:repeat keyCode:code];
    };
    struct Case {
        const char *name;
        NSEvent *event;
        const char *heard;
    };
    const Case cases[] = {
        {"Cmd+[", press(@"[", kCmd, kBracket), "shortcut '[' cmd"},
        {"Cmd+[, held", press(@"[", kCmd, kBracket, true), "shortcut '[' cmd held"},
        {"by the character, wherever its key is", press(@"[", kCmd, 30), "shortcut '[' cmd"},
        {"by the place, where it types a letter", press(@"\u00FA", kCmd, kBracket), "shortcut '[' cmd"},
        {"or nothing, a dead key", press(@"", kCmd, kBracket), "shortcut '[' cmd"},
        {"another ASCII character at that place", press(@"/", kCmd, kBracket), "shortcut '/' cmd"},
        {"a letter elsewhere", press(@"\u00FA", kCmd, 30), "shortcut '\u00FA' cmd"},
        {"with Shift", press(@"[", kCmd | kShift, kBracket), "shortcut '[' shift cmd"},
        {"with Caps Lock", press(@"[", kCmd | kCaps, kBracket), ""},
        {"with no Command", press(@"[", 0, kBracket), "shortcut '['"},
        {"the place with no Command", press(@"\u00FA", 0, kBracket), "shortcut '\u00FA'"},
    };
    const In in;
    CHECK(![in.list() performKeyEquivalent:cases[0].event], "the focus elsewhere: not the view's");
    CHECK_STR(in.heard->take(), "", "unasked");
    in.focus();
    for (const Case &c : cases) {
        g_context = c.name;
        for (const bool taken : {true, false}) {
            in.heard->takesShortcut = taken;
            CHECK_EQ([in.list() performKeyEquivalent:c.event], taken && *c.heard, "taken or not");
            CHECK_STR(in.heard->take(), c.heard, "asked once");
        }
    }
}

void testFocus() {
    g_context = "the focus";
    const In in;
    CHECK(in.list().acceptsFirstResponder, "the list takes it");
    [in.window makeFirstResponder:in.list()];
    CHECK_STR(in.heard->take(), "focus", "told once");
    [in.window makeFirstResponder:nil];
    CHECK_STR(in.heard->take(), "no focus", "and of its end");

    g_context = "the press that brings it";
    NSEvent *press = in.mouse(NSEventTypeLeftMouseDown, in.seen(200, 50));
    [NSApp postEvent:press atStart:YES];
    press = [NSApp nextEventMatchingMask:NSEventMaskAny untilDate:NSDate.distantPast inMode:NSDefaultRunLoopMode dequeue:YES];
    CHECK(NSApp.currentEvent == press, "the event being handled");
    [in.window makeFirstResponder:in.list()];
    [in.list() mouseDown:press];
    CHECK_STR(in.heard->take(), "focus; press list 200,50 x1 focusing", "says so");
    [in.list() mouseDown:in.mouse(NSEventTypeLeftMouseDown, in.seen(200, 50))];
    CHECK_STR(in.heard->take(), "press list 200,50 x1", "the next doesn't");
}

// Everything the pointer does is from the corner of what is seen.
void testMouse() {
    g_context = "the mouse";
    const In in;
    for (const CGFloat scrolled : {0., 120.}) {
        in.scrollTo(scrolled);
        [in.list() mouseDown:in.mouse(NSEventTypeLeftMouseDown, in.seen(200, 50), kShift | kCmd, 2)];
        CHECK_STR(in.heard->take(), "press list 200,50 x2 shift cmd", "a press");
        [in.list() mouseDragged:in.mouse(NSEventTypeLeftMouseDragged, in.seen(203, 54))];
        [in.list() mouseUp:in.mouse(NSEventTypeLeftMouseUp, in.seen(204, 54), kOption)];
        CHECK_STR(in.heard->take(), "drag list 203,54 x1; release list 204,54 x1 option", "its way and its end");
        [in.list() rightMouseDown:in.mouse(NSEventTypeRightMouseDown, in.seen(20, 90))];
        CHECK_STR(in.heard->take(), "menu list 20,90", "the other button");
        [in.list() mouseDown:in.mouse(NSEventTypeLeftMouseDown, in.seen(20, 90), kControl | kCmd)];
        CHECK_STR(in.heard->take(), "menu list 20,90", "or Control");
        [in.list() mouseMoved:in.mouse(NSEventTypeMouseMoved, in.seen(30, 10), 0, 0)];
        [in.list() mouseExited:in.mouse(NSEventTypeMouseMoved, in.seen(30, 10), 0, 0)];
        CHECK_STR(in.heard->take(), "hover list 30,10; hover list none", "over it and away");
        for (const bool taken : {true, false}) {
            in.heard->takesCursor = taken;
            in.next.cursors = 0;
            [in.list() cursorUpdate:in.mouse(NSEventTypeMouseMoved, in.seen(30, 10), 0, 0)];
            CHECK_STR(in.heard->take(), "cursor list 30,10", "the cursor");
            CHECK_EQ(in.next.cursors, taken ? 0 : 1, "AppKit's where there is none");
        }
        in.heard->tip = "Tip";
        NSString *tip = [(id<NSViewToolTipOwner>)in.list() view:in.list() stringForToolTip:0 point:NSMakePoint(40, scrolled + 60) userData:nil];
        CHECK([tip isEqualToString:@"Tip 40,60"], "the tool tip");
        in.heard->tip = "";
        CHECK(![(id<NSViewToolTipOwner>)in.list() view:in.list() stringForToolTip:0 point:NSMakePoint(40, 60) userData:nil], "none");
    }
}

void testHeaderMouse() {
    g_context = "the header's mouse";
    const In in;
    SimPlaylistPanelPart *const header = in.panel->part(PanelPart::Header);
    const NSPoint where = NSMakePoint(150, 290);
    [header mouseDown:in.mouse(NSEventTypeLeftMouseDown, where)];
    [header mouseDragged:in.mouse(NSEventTypeLeftMouseDragged, NSMakePoint(160, 290))];
    [header mouseUp:in.mouse(NSEventTypeLeftMouseUp, NSMakePoint(160, 290), 0, 2)];
    CHECK_STR(in.heard->take(), "press header 150,10 x1; drag header 160,10 x1; release header 160,10 x2", "from its own corner");
    [header mouseDown:in.mouse(NSEventTypeLeftMouseDown, where, kControl)];
    [header rightMouseDown:in.mouse(NSEventTypeRightMouseDown, where)];
    CHECK_STR(in.heard->take(), "menu header 150,10; menu header 150,10", "its menu");
    [header mouseMoved:in.mouse(NSEventTypeMouseMoved, where, 0, 0)];
    [header cursorUpdate:in.mouse(NSEventTypeMouseMoved, where, 0, 0)];
    [header mouseExited:in.mouse(NSEventTypeMouseMoved, where, 0, 0)];
    CHECK_STR(in.heard->take(), "hover header 150,10; cursor header 150,10; hover header none", "the pointer over it");
}

void testBandMouse() {
    g_context = "the band's mouse";
    const In in;
    in.panel->place({.list = {0, 56, 400, 244}, .header = {0, 28, 400, 28}, .band = {0, 0, 400, 28}});
    SimPlaylistPanelPart *const band = in.panel->part(PanelPart::Band);
    const NSPoint where = NSMakePoint(150, 290);
    in.heard->take();
    [band mouseDown:in.mouse(NSEventTypeLeftMouseDown, where, kControl)];
    CHECK_STR(in.heard->take(), "menu band 150,10", "Control opens its menu");
    [band rightMouseDown:in.mouse(NSEventTypeRightMouseDown, where)];
    CHECK_STR(in.heard->take(), "menu band 150,10", "as the other button does");
    [band mouseDown:in.mouse(NSEventTypeLeftMouseDown, where)];
    CHECK_STR(in.heard->take(), "", "a click is the layout's");
}

// The Browser's Back button (S52), left of the text; the other button as without it.
void testBandBack() {
    for (fb2k_ui::SizeVariant size : {fb2k_ui::SizeVariant::Compact, fb2k_ui::SizeVariant::Normal, fb2k_ui::SizeVariant::Large}) {
        g_context = "the band's Back";
        const CGFloat height = fb2k_ui::headerHeight(size);
        const In in;
        in.panel->place({.list = {0, height, 400, 300 - height}, .header = {0, height, 400, 0}, .band = {0, 0, 400, height}});
        SimPlaylistPanelPart *const band = in.panel->part(PanelPart::Band);
        NSButton *const back = band.backButton;
        CHECK(back.hidden, "none to start with");
        in.heard->band.title = "Save as Playlist";
        [band renew];
        const NSRect right = band.button.frame;
        CHECK(back.hidden, "none where the controller has none");
        in.heard->take();

        in.heard->back = {.shown = true, .enabled = false};
        [band renew];
        CHECK(!back.hidden && !back.enabled, "shown, grey");
        [back performClick:nil];
        CHECK_STR(in.heard->take(), "", "a grey one does nothing");
        const NSRect frame = back.frame;
        CHECK_DOUBLE_EQ(NSMinX(frame), 8, "at the left end, 8 points in");
        CHECK(NSMinY(frame) >= 0 && NSMaxY(frame) <= height, "inside the band's height");
        CHECK_DOUBLE_EQ(NSMinY(frame), floor((height - NSHeight(frame)) / 2), "centred");
        CHECK(NSEqualRects(band.button.frame, right), "the other button where it was");

        in.heard->back.enabled = true;
        [band renew];
        CHECK(back.enabled, "enabled");
        [back performClick:nil];
        CHECK_STR(in.heard->take(), "back", "a click is told once");

        [band setFrameSize:NSMakeSize(NSWidth(right) + 30, height)];
        CHECK(back.hidden, "no room for both: it gives way");
        CHECK_DOUBLE_EQ(NSMaxX(band.button.frame), NSWidth(right) + 30 - 8, "the other one stays");
        [band setFrameSize:NSMakeSize(400, height)];
        CHECK(!back.hidden, "and is back with the room");

        in.heard->back = {};
        [band renew];
        CHECK(back.hidden, "hidden");
        CHECK([back.accessibilityLabel isEqualToString:@"Back"], "its label");
        CHECK([back.toolTip isEqualToString:@"Back (\u2318[)"], "its tooltip, with the shortcut");
        CHECK(back.refusesFirstResponder, "a click leaves the focus");
    }
    const In in;
    CHECK(in.panel->part(PanelPart::Header).backButton == nil, "the band's alone");
}

NSEvent *wheel(int amount, bool precise, CGEventFlags flags) {
    CGEventRef cg = CGEventCreateScrollWheelEvent(nullptr, precise ? kCGScrollEventUnitPixel : kCGScrollEventUnitLine, 1, amount);
    CGEventSetFlags(cg, flags);
    NSEvent *event = [NSEvent eventWithCGEvent:cg];
    CFRelease(cg);
    return event;
}

void testWheel() {
    g_context = "the wheel";
    const In in;
    in.heard->takesWheel = true;
    [in.list() scrollWheel:wheel(20, true, kCGEventFlagMaskControl)];
    [in.list() scrollWheel:wheel(-2, false, kCGEventFlagMaskControl | kCGEventFlagMaskCommand)];
    CHECK_STR(in.heard->take(), "wheel -20 points control; wheel 2 lines cmd control", "above 0 towards the end");
    CHECK_EQ(in.next.wheels, 0, "taken: nothing scrolls");
    in.heard->takesWheel = false;
    [in.list() scrollWheel:wheel(20, true, 0)];
    CHECK_EQ(in.next.wheels, 1, "else it does");
    in.heard->take();
    [in.pill() scrollWheel:wheel(20, true, 0)];
    CHECK_STR(in.heard->take(), "wheel -20 points", "over the pill too");
    CHECK_EQ(in.next.wheels, 2, "as over the list");
}

// The pasteboard's types alone, the place, and the Option key.
void testDrops() {
    NSPasteboard *board = [NSPasteboard pasteboardWithUniqueName];
    FakeDraggingInfo *info = [[FakeDraggingInfo alloc] init];
    info.pasteboard = board;
    const In in;
    in.scrollTo(100);
    struct Case {
        const char *name;
        NSPasteboardType type;
        NSString *text;
        const char *offers;
    };
    const Case cases[] = {
        {"a file", NSPasteboardTypeFileURL, @"file:///tmp/a.flac", " files"}, {"a link", NSPasteboardTypeURL, @"https://a.example/", " files"},
        {"a text that is a link", NSPasteboardTypeString, @"https://a.example/a.mp3", " files"}, {"another text", NSPasteboardTypeString, @"words", ""},
        {"entities", jl_pb::kEntities, @"x", " entities"}, {"a playlist's", SimPlaylistPasteboardType, @"x", " tracks"},
    };
    for (const Case &c : cases) {
        g_context = c.name;
        [board clearContents];
        [board setString:c.text forType:c.type];
        for (NSView *view in @[in.list(), in.pill()]) {
            info.location = in.seen(50, 60);
            in.list().optionHeld = @NO;
            CHECK_EQ([view draggingEntered:info], NSDragOperationCopy, "the controller's answer");
            CHECK_STR(in.heard->take(), "over 50,60" + std::string(c.offers), "what it offers");
        }
    }
    g_context = "a drop";
    const std::pair<DropEffect, NSDragOperation> effects[] = {{DropEffect::Move, NSDragOperationMove}, {DropEffect::Link, NSDragOperationLink},
                                                              {DropEffect::None, NSDragOperationNone}};
    in.list().optionHeld = @YES;
    for (const auto &[effect, operation] : effects) {
        in.heard->effect = effect;
        CHECK_EQ([in.list() draggingUpdated:info], operation, "as AppKit has it");
        CHECK_STR(in.heard->take(), "over 50,60 copy tracks", "Option held");
    }
    [in.list() draggingExited:info];
    CHECK_STR(in.heard->take(), "left", "away");
    for (NSView *view in @[in.list(), in.pill()]) {
        for (const bool taken : {true, false}) {
            in.heard->takesDrop = taken;
            CHECK([view prepareForDragOperation:info], "prepared");
            CHECK_EQ([view performDragOperation:info], taken, "taken or not");
            [view concludeDragOperation:info];
            CHECK_STR(in.heard->take(), "dropped 50,60 copy; left", "dropped");
        }
    }
    CHECK([[NSSet setWithArray:in.pill().registeredDraggedTypes] isEqualToSet:[NSSet setWithArray:in.list().registeredDraggedTypes]] &&
              in.list().registeredDraggedTypes.count > 0, "the pill has the list's types");
    [board releaseGlobally];
}

void testScene() {
    g_context = "where it is";
    In in;
    in.panel->root().hidden = YES;
    CHECK_STR(in.heard->take(), "scene", "hidden");
    in.panel->root().hidden = NO;
    CHECK_STR(in.heard->take(), "scene", "shown");
    for (NSNotificationName name in @[NSWindowDidBecomeKeyNotification, NSWindowDidResignKeyNotification, NSWindowDidMiniaturizeNotification,
                                      NSWindowDidDeminiaturizeNotification]) {
        [NSNotificationCenter.defaultCenter postNotificationName:name object:in.window];
        CHECK_STR(in.heard->take(), "scene", name.UTF8String);
    }
    NSView *root = in.panel->root();
    [root removeFromSuperview];
    CHECK_STR(in.heard->take(), "scene", "out of its window");
    [NSNotificationCenter.defaultCenter postNotificationName:NSWindowDidBecomeKeyNotification object:in.window];
    CHECK_STR(in.heard->take(), "", "whose own changes are nothing to it then");
}

// Without a controller, before it opens and once it has closed, the views take nothing.
void testClosed() {
    g_context = "closed";
    In in;
    in.focus();
    SimPlaylistPanelList *list = in.list();
    SimPlaylistPanelPart *pill = in.pill(), *header = in.panel->part(PanelPart::Header);
    in.panel->close();
    in.heard->take();
    [list keyDown:key(@"q")];
    CHECK_EQ(in.next.keys, 1, "a key goes on");
    CHECK(![list performKeyEquivalent:key(@"z", kCmd)], "a shortcut too");
    for (NSView *view in @[list, header, pill]) {
        [view mouseDown:in.mouse(NSEventTypeLeftMouseDown, in.seen(50, 60))];
        [view mouseUp:in.mouse(NSEventTypeLeftMouseUp, in.seen(50, 60))];
        [view rightMouseDown:in.mouse(NSEventTypeRightMouseDown, in.seen(50, 60))];
        [view mouseMoved:in.mouse(NSEventTypeMouseMoved, in.seen(50, 60), 0, 0)];
    }
    FakeDraggingInfo *info = [[FakeDraggingInfo alloc] init];
    info.pasteboard = [NSPasteboard pasteboardWithUniqueName];
    CHECK([list draggingEntered:info] == NSDragOperationNone && ![list performDragOperation:info], "no drop");
    CHECK(!pill.accessibilityPerformPress, "nor a screen reader's press");
    CHECK_STR(in.heard->take(), "", "and the controller hears of none");
    [info.pasteboard releaseGlobally];
}

void testTagField() {
    g_context = "the tag's field";
    const In in;
    const auto open = [&] { return in.panel->openTagField({.frame = {40, 40, 200, 22}, .text = "Old", .placeholder = "file name", .spoken = "Edit Title of Song"}); };
    CHECK(open(), "opens");
    SimPlaylistTagField *field = in.panel->tagField();
    NSTextView *editor = (NSTextView *)field.currentEditor;
    CHECK(field.hasFocus && [editor.string isEqualToString:@"Old"] && editor.selectedRange.length == 3, "with all its text selected");
    CHECK([field.accessibilityLabel isEqualToString:@"Edit Title of Song"] && [field.placeholderString isEqualToString:@"file name"], "and its label");
    const NSRect inside = NSInsetRect(field.frame, 1, 1), frame = [in.list() convertRect:editor.bounds fromView:editor];
    CHECK(NSMinX(frame) >= NSMinX(inside) && NSMinY(frame) >= NSMinY(inside), "its editor inside the border");

    g_context = "typing in it";
    const auto type = [&](NSString *text) {
        [editor setSelectedRange:NSMakeRange(0, editor.string.length)];
        [editor insertText:text replacementRange:NSMakeRange(NSNotFound, 0)];
    };
    type(@"\"New\" -- it's");
    CHECK([editor.string isEqualToString:@"\"New\" -- it's"], "stays as typed");
    CHECK(!editor.automaticQuoteSubstitutionEnabled && !editor.automaticDashSubstitutionEnabled && !editor.automaticTextReplacementEnabled &&
              !editor.automaticSpellingCorrectionEnabled, "with nothing substituted");
    in.heard->take();
    CHECK([in.window performKeyEquivalent:key(@"z", kCmd)] && [editor.string isEqualToString:@"Old"], "Cmd+Z takes it back");
    CHECK([in.window performKeyEquivalent:key(@"z", kCmd | kShift)] && [editor.string isEqualToString:@"\"New\" -- it's"], "Cmd+Shift+Z brings it");
    [in.window performKeyEquivalent:key(@"z", kCmd)];
    CHECK([in.window performKeyEquivalent:key(@"z", kCmd)], "with nothing left to undo, taken");
    CHECK_STR(in.heard->take(), "", "the playlist's undo is never asked for");
    for (SEL command : {@selector(insertTab:), @selector(insertBacktab:), @selector(insertNewlineIgnoringFieldEditor:),
                        @selector(insertTabIgnoringFieldEditor:), @selector(insertLineBreak:)}) {
        [editor doCommandBySelector:command];
        CHECK(field.hasFocus && [editor.string isEqualToString:@"Old"], "Tab and line breaks do nothing");
    }
    CHECK_STR(in.heard->take(), "", "and are told to no one");

    g_context = "its end";
    [editor doCommandBySelector:@selector(insertNewline:)];
    CHECK_STR(in.heard->take(), "field return", "Return");
    CHECK(field.hasFocus && in.panel->tagField() == field, "the controller closes it, or not");
    [editor doCommandBySelector:@selector(cancelOperation:)];
    CHECK_STR(in.heard->take(), "field escape", "Escape");
    [in.window makeFirstResponder:in.list()];
    const std::string left = in.heard->take();
    CHECK(left.find("field left") != std::string::npos, left.c_str());
}

// --- The pill ---

status::Line line(const char *said, uint32_t done = 0, uint32_t total = 0, Icon icon = Icon::None, State state = State::Running) {
    status::Line l;
    l.text = said;
    l.done = done;
    l.total = total;
    l.icon = icon;
    l.state = state;
    return l;
}
// The line on the pill, as wide as it wants to be, its lower right corner where the controller puts it.
void show(const In &in, const status::Line &shown, bool stale = false) {
    in.heard->line = shown;
    in.heard->stale = stale;
    const double width = std::ceil(status::pillWidth(shown, *jl::makeTextMeasurer()));
    in.panel->placePill(jl::Rect{380 - width, 260, width, 20});
    in.panel->redraw(PanelPart::StatusPill);
}

// A colour drawn over a premultiplied pixel.
RGBA over(RGBA source, RGBA under) {
    const double a = source.a / 255.0;
    const auto mix = [&](int s, int d) { return (int)std::lround(s * a + d * (1 - a)); };
    return {mix(source.r, under.r), mix(source.g, under.g), mix(source.b, under.b), (int)std::lround(source.a + under.a * (1 - a))};
}
bool samePixel(RGBA a, RGBA b, int tolerance) { return sameRGB(a, b, tolerance) && std::abs(a.a - b.a) <= tolerance; }
RGBA fillPixel(NSAppearanceName appearance) {
    RGBA base = resolved(fb2k_ui::headerBackgroundColor(fb2k_ui::AccentMode::None), appearance);
    base.a = (int)std::lround(base.a * 0.94);
    return over(base, RGBA{});
}

void testPillDrawing() {
    for (NSAppearanceName appearance : {NSAppearanceNameAqua, NSAppearanceNameDarkAqua}) {
        const std::string name = [appearance isEqualToString:NSAppearanceNameAqua] ? "light" : "dark";
        g_context = "the pill, running, " + name;
        const In in(false);
        const RGBA fill = fillPixel(appearance), separator = resolved(fb2k_ui::separatorColor(), appearance);
        const auto drawn = [&] { return drawSlice(in.pill(), in.pill().bounds, appearance); };
        show(in, line("Probe 3/10", 3, 10, Icon::CircleLeftHalf));
        const CGFloat w = NSWidth(in.pill().bounds);
        const Bitmap bitmap = drawn();
        CHECK(bitmap.at(0, 0).a == 0 && bitmap.at(w - 1, 19).a == 0, "nothing outside the capsule");
        CHECK(samePixel(bitmap.at(w - 4, 9), fill, 2), "the header background at 0.94, over nothing (glass, shell)");
        CHECK(samePixel(bitmap.at(w / 2, 0), over(separator, fill), 3), "a 1-point separator border at the top");
        CHECK(samePixel(bitmap.at(w / 2, 19), over(separator, fill), 3), "and at the bottom");
        CHECK(samePixel(bitmap.at(9, 16), over(resolved(fb2k_ui::accentColor(), appearance), fill), 3), "the bar's fill, in the accent colour");
        CHECK(samePixel(bitmap.at(w - 10, 16), over(separator, fill), 3), "its track, in the separator colour");
        CHECK(samePixel(bitmap.at(w - 4, 13), fill, 2) && samePixel(bitmap.at(w / 2, 18), fill, 2), "nothing above it or below");
        CHECK(fixtures::inkCount(bitmap, 8, 1, 18, 14, fill, 30) > 5, "the glyph's ink");
        CHECK(fixtures::inkCount(bitmap, 22, 1, w - 8, 14, fill, 30) > 40, "the text's ink");
        CHECK(fixtures::inkCount(bitmap, w - 7, 6, w - 3, 14, fill, 4) == 0, "none in the right padding");
        CHECK(drawn().bytes == bitmap.bytes, "the same bytes twice");

        g_context = "the pill, no bar, " + name;
        show(in, line("Probe"));
        const Bitmap plain = drawn();
        CHECK(samePixel(plain.at(9, 16), fill, 2), "none with no total");
        CHECK(fixtures::inkCount(plain, 8, 15, NSWidth(in.pill().bounds) - 8, 18, fill, 30) < 6, "the text in the middle");

        g_context = "the pill, an old line, " + name;
        const bool dark = name == "dark";
        // The darkest, in dark the brightest, that the text gets.
        const auto extreme = [&] {
            const Bitmap b = drawn();
            int most = dark ? 0 : 3 * 255;
            for (CGFloat y = 1; y < 14; y++) {
                for (CGFloat x = 8; x < NSWidth(in.pill().bounds) - 8; x++) {
                    const RGBA p = b.at(x, y);
                    most = dark ? std::max(most, p.r + p.g + p.b) : std::min(most, p.r + p.g + p.b);
                }
            }
            return most;
        };
        show(in, line("Probe 3/10"));
        const int fresh = extreme();
        show(in, line("Probe 3/10"), true);
        CHECK(dark ? extreme() < fresh - 30 : extreme() > fresh + 30, "is dimmer");

        g_context = "the pill, a state's colours, " + name;
        // The most a pixel of the glyph leans to one channel over the others.
        const auto lean = [&](int channel) {
            const Bitmap b = drawn();
            int most = -255;
            for (CGFloat y = 1; y < 19; y++) {
                for (CGFloat x = 8; x < 20; x++) {
                    const RGBA p = b.at(x, y);
                    const int c[3] = {p.r, p.g, p.b};
                    most = std::max(most, c[channel] - std::max(c[(channel + 1) % 3], c[(channel + 2) % 3]));
                }
            }
            return most;
        };
        show(in, line("Done", 0, 0, Icon::Check, State::Succeeded));
        CHECK(lean(1) > 40, "succeeded: green");
        show(in, line("Failed", 0, 0, Icon::Cross, State::Failed));
        CHECK(lean(0) > 60, "failed: red");
        show(in, line("Running", 0, 0, Icon::CircleLeftHalf));
        CHECK(lean(0) < 15 && lean(1) < 15, "running: no tint");
        show(in, line("Unknown icon"));
        CHECK(fixtures::inkCount(drawn(), 8, 2, 12, 14, fill, 30) > 0, "no glyph: the text starts at the padding");
        show(in, line("Done 10/10", 10, 10, Icon::Check, State::Succeeded));
        const Bitmap done = drawn();
        const RGBA green = over(resolved(NSColor.systemGreenColor, appearance), fill);
        CHECK(samePixel(done.at(9, 16), green, 3) && samePixel(done.at(NSWidth(in.pill().bounds) - 9, 16), green, 3), "a full bar, green");
        show(in, line("Failed 2/10", 2, 10, Icon::Cross, State::Failed));
        CHECK(samePixel(drawn().at(9, 16), over(resolved(NSColor.systemRedColor, appearance), fill), 3), "red once failed");
    }
}

// The layers as the window server puts them together: CARenderer draws them into a Metal texture from what each holds, at a
// point a pixel, row 0 at the top. renderInContext: has each view draw itself again, and can't show what a layer kept.
std::vector<uint8_t> composited(NSView *root) {
    static id<MTLDevice> device = MTLCreateSystemDefaultDevice();
    static id<MTLCommandQueue> queue = [device newCommandQueue];
    const int width = (int)NSWidth(root.bounds), height = (int)NSHeight(root.bounds);
    if (!device || !queue || width <= 0 || height <= 0) return {};
    MTLTextureDescriptor *descriptor = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm
                                                                                          width:(NSUInteger)width height:(NSUInteger)height mipmapped:NO];
    descriptor.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead;
    descriptor.storageMode = MTLStorageModeShared;
    id<MTLTexture> texture = [device newTextureWithDescriptor:descriptor];
    CARenderer *renderer = [CARenderer rendererWithMTLTexture:texture options:@{kCARendererMetalCommandQueue: queue}];
    renderer.layer = root.layer;
    renderer.bounds = CGRectMake(0, 0, width, height);
    [CATransaction flush];
    [renderer beginFrameAtTime:CACurrentMediaTime() timeStamp:nullptr];
    [renderer addUpdateRect:renderer.bounds];
    [renderer render];
    [renderer endFrame];
    renderer.layer = nil;
    // The renderer's work went on queue: a buffer committed after it ends after it.
    id<MTLCommandBuffer> after = [queue commandBuffer];
    [after commit];
    [after waitUntilCompleted];
    const size_t rowBytes = (size_t)width * 4;
    std::vector<uint8_t> upward((size_t)height * rowBytes), out((size_t)height * rowBytes);
    [texture getBytes:upward.data() bytesPerRow:rowBytes fromRegion:MTLRegionMake2D(0, 0, (NSUInteger)width, (NSUInteger)height) mipmapLevel:0];
    for (int y = 0; y < height; y++) {   // the texture's row 0 is the bottom
        std::copy_n(upward.data() + (size_t)(height - 1 - y) * rowBytes, rowBytes, out.data() + (size_t)y * rowBytes);
    }
    return out;
}

int pixelsDiffering(const std::vector<uint8_t> &render, const std::vector<uint8_t> &base, NSRect rect, bool inside) {
    if (render.size() != base.size() || render.size() != 400u * 300 * 4) return -1;
    int count = 0;
    for (int row = 0; row < 300; row++) {
        for (int x = 0; x < 400; x++) {
            if (NSPointInRect(NSMakePoint(x + 0.5, 300 - row - 0.5), rect) != inside) continue;
            const size_t from = ((size_t)row * 400 + (size_t)x) * 4;
            for (size_t c = 0; c < 4; c++) {
                if (std::abs(render[from + c] - base[from + c]) > 2) {
                    count++;
                    break;
                }
            }
        }
    }
    return count;
}

// A view that draws has a layer wider than itself: a pill that shrank, its origin moved right, once kept its wider line
// there, past its new right edge.
void testNothingOutsideThePill() {
    g_context = "nothing outside the pill, composited";
    const In in;
    in.panel->root().wantsLayer = YES;
    in.panel->placePill(std::nullopt);
    const auto commit = [&] {
        [in.window displayIfNeeded];
        [CATransaction flush];
    };
    commit();
    const std::vector<uint8_t> base = composited(in.panel->root());
    CHECK(!base.empty(), "a Metal device to composite with");
    if (base.empty()) return;
    const auto look = [&](const std::string &step) {
        commit();
        const std::vector<uint8_t> now = composited(in.panel->root());
        const bool hidden = in.pill().hidden;
        const NSRect frame = hidden ? NSZeroRect : in.pill().frame;
        CHECK_EQ(pixelsDiffering(now, base, frame, false), 0, (step + ": outside the pill's frame, as with no pill").c_str());
        if (!hidden) CHECK(pixelsDiffering(now, base, frame, true) > 100, (step + ": the pill drawn").c_str());
    };
    show(in, line("Probe 3/10", 3, 10, Icon::CircleLeftHalf));
    look("the first");
    const CGFloat narrow = NSWidth(in.pill().frame);
    for (uint32_t i = 1; i <= 150; i++) {
        char said[32];
        std::snprintf(said, sizeof said, "Probe %03u/150", i);
        show(in, line(said, i, 150, Icon::CircleLeftHalf));
        i == 1 || i == 150 ? look(said) : commit();
    }
    CHECK(NSWidth(in.pill().frame) > narrow + 10, "a wider line");
    show(in, line("Probe 150/150", 150, 150, Icon::CircleLeftHalf), true);
    look("stale");
    in.panel->placePill(std::nullopt);
    CHECK(in.pill().hidden, "hidden");
    look("hidden");
    show(in, line("Probe 3/10", 3, 10, Icon::CircleLeftHalf));
    look("narrow again, after the hide");
    show(in, line("Probe 150/150", 150, 150, Icon::CircleLeftHalf));
    look("wide");
    show(in, line("Probe 3/10", 3, 10, Icon::CircleLeftHalf));
    look("narrow, while shown");
}

void testPillMouse() {
    g_context = "the pill's mouse";
    const In in;
    NSView *root = in.panel->root();
    show(in, line("Probe 3/10"));
    const NSRect frame = in.pill().frame;
    const NSPoint middle = NSMakePoint(NSMidX(frame), NSMidY(frame)), corner = NSMakePoint(NSMinX(frame) + 1, NSMinY(frame) + 1);
    CHECK([in.pill() hitTest:middle] == in.pill() && [in.pill() hitTest:NSMakePoint(NSMaxX(frame) - 3, NSMidY(frame))] == in.pill(), "the capsule is its");
    CHECK(![in.pill() hitTest:corner] && ![in.pill() hitTest:NSMakePoint(NSMinX(frame) - 2, NSMidY(frame))], "its frame's corner isn't, nor what's beside it");
    CHECK([root hitTest:middle] == in.pill(), "in the panel too");
    CHECK([[root hitTest:corner] isDescendantOf:in.panel->scroll()], "where the corner is the list's");
    CHECK(!in.pill().acceptsFirstResponder && !in.pill().mouseDownCanMoveWindow, "it takes no focus and moves no window");
    [in.pill() mouseDown:in.mouse(NSEventTypeLeftMouseDown, middle)];
    const std::string pressed = in.heard->take();
    CHECK(pressed.starts_with("press pill "), pressed.c_str());
    [in.pill() mouseDown:in.mouse(NSEventTypeLeftMouseDown, middle, kControl)];
    [in.pill() rightMouseDown:in.mouse(NSEventTypeRightMouseDown, middle)];
    CHECK_STR(in.heard->take(), "", "Control and the other button do nothing");
    CHECK(![in.pill() menuForEvent:in.mouse(NSEventTypeRightMouseDown, middle)], "no menu");

    g_context = "the pill for a screen reader";
    CHECK(in.pill().isAccessibilityElement && [in.pill().accessibilityRole isEqualToString:NSAccessibilityButtonRole], "a button");
    CHECK([in.pill().accessibilityLabel isEqualToString:@"Probe 3/10, Running"], "with its line and state");
    show(in, line("", 0, 0, Icon::Check, State::Succeeded));
    CHECK([in.pill().accessibilityLabel isEqualToString:@"Done"], "the state alone with no text");
    for (const bool opens : {true, false}) {
        in.heard->opensList = opens;
        CHECK_EQ(in.pill().accessibilityPerformPress, opens, "a press says whether the list opened");
        CHECK_STR(in.heard->take(), "pill", "asked of the controller");
    }
    in.panel->placePill(std::nullopt);
    CHECK([[root hitTest:middle] isDescendantOf:in.panel->scroll()], "a hidden pill takes nothing");
}

}  // namespace

int main() {
    @autoreleasepool {
        startAppKitWithNoWindow();
        testKeys();
        testShortcuts();
        testBackKey();
        testFocus();
        testMouse();
        testHeaderMouse();
        testBandMouse();
        testBandBack();
        testWheel();
        testDrops();
        testScene();
        testClosed();
        testTagField();
        testPillDrawing();
        testNothingOutsideThePill();
        testPillMouse();
    }
    TEST_MAIN_END();
}
