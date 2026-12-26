//
//  PanelViewTests.mm
//  foo_jl_playback_controls_ext
//
//  The panel with an arrangement as a real view: the player bar's frames
//  against Tests/fixtures/stacked-frames.txt, a change while it shows, what is
//  read out, clicks, and what has no room.
//
// TEST_DEPS: src/UI/PlaybackControlsPanelView.mm src/UI/PlaybackControlsEditOverlay.mm src/UI/PlaybackControlsItemViews.mm src/UI/PlaybackControlsSlider.mm src/UI/PlaybackPlayButton.mm src/UI/TrackInfoView.mm src/UI/VolumeSliderView.mm ../../shared/mac/MacBridge.mm ../../shared/mac/MacImages.mm
// TEST_LIBS: -framework Cocoa -framework ImageIO -framework QuartzCore -DJL_OBJC_PREFIX=playback_controls_tests

#import <Cocoa/Cocoa.h>
#import "../src/UI/PlaybackControlsItemViews.h"
#import "../src/UI/PlaybackControlsPanelView.h"
#import "../src/UI/PlaybackPlayButton.h"
#import "../src/UI/TrackInfoView.h"
#import "../src/UI/VolumeSliderView.h"
#include "Bridge.h"
#include "StackedFrames.h"
#include "TestHarness.h"
#include "playback_controls/tests/ControlsFakes.h"

using namespace jl::playback_controls;
using jl::playback_controls::fakes::ModelSetup;

static CGFloat g_scale = 1;

@interface ScaledWindow : NSWindow
@end
@implementation ScaledWindow
- (CGFloat)backingScaleFactor { return g_scale; }
@end

@interface PlaybackControlsPanelView (Tests)
- (NSMenu *)moreMenu;
@end
@interface PlaybackControlsVolumeItem (Tests)
- (NSPopover *)makePopover;
@end

// A panel in a window of its own that is never on screen
struct Panel {
    PlaybackControlsPanelDisplay display;
    std::unique_ptr<PanelModel> model;
    fakes::FakePlayer *player;
    PlaybackControlsPanelView *view;
    NSWindow *window;

    Panel(ModelSetup &s, const jl::HostParameters &parameters, NSSize size) {
        model = s.panel(parameters, display);
        player = s.player;
        view = [[PlaybackControlsPanelView alloc] initWithModel:*model memory:s.memory];
        display.view = view;
        window = [[ScaledWindow alloc] initWithContentRect:NSMakeRect(0, 0, 1200, 300)
                                                 styleMask:NSWindowStyleMaskBorderless
                                                   backing:NSBackingStoreBuffered
                                                     defer:YES];
        window.releasedWhenClosed = NO;
        [window.contentView addSubview:view];
        resize(size);
    }
    ~Panel() {
        [view clearModel];
        [view removeFromSuperview];
    }
    void layOut() { [window.contentView layoutSubtreeIfNeeded]; }
    void resize(NSSize size) {
        view.frame = NSMakeRect(0, 0, size.width, size.height);
        layOut();
    }
    template <class View> std::vector<View *> all(Class kind) const {
        std::vector<View *> found;
        for (NSView *v in view.subviews) {
            if ([v isKindOfClass:kind] && !v.hidden) found.push_back((View *)v);
        }
        return found;
    }
    NSButton *button(NSString *label) const {
        for (NSButton *b : all<NSButton>(NSButton.class)) {
            if ([b.accessibilityLabel isEqual:label]) return b;
        }
        return nil;
    }
};

static jl::Rect frameOf(NSView *view) {
    return view && !view.hidden ? jl::rect([view alignmentRectForFrame:view.frame]) : jl::Rect{-999, -999, 0, 0};
}

static void click(NSButton *button) {
    CHECK(button != nil, "there is a button to click");
    [NSApp sendAction:button.action to:button.target from:button];
}

static std::string save(ModelSetup &s, const char *id, std::vector<Item> items) {
    Arrangement a;
    a.id = a.name = id;
    a.rows.push_back({.zones = {std::move(items)}});
    CHECK(static_cast<bool>(s.store.save(a)), "saved");
    return id;
}

static void choose(ModelSetup &s, const char *panel, const std::string &id) {
    CHECK(static_cast<bool>(s.store.choose({panel}, id)), "chosen");
}

#pragma mark -

static void checkPlayerBarFrames() {
    g_context = "player bar";
    std::string endless;
    for (int i = 0; i < 80; i++) endless += "0:00 ";
    int compared = 0;
    std::unique_ptr<ModelSetup> setup;
    std::unique_ptr<Panel> panel;
    bool longTime = false;
    stacked_frames::each([&](const stacked_frames::Record &record) {
        @autoreleasepool {
            if (!panel || g_scale != record.scale || longTime != record.longTime) {
                g_scale = record.scale;
                longTime = record.longTime;
                panel.reset();
                setup = std::make_unique<ModelSetup>();
                panel = std::make_unique<Panel>(*setup, fakes::kBar, NSMakeSize(320, 60));
                panel->player->stateNow->playing = true;
                panel->player->texts = {{"%artist% - %title%", "Artist - Title"},
                                        {"%playback_time% / %length%", longTime ? endless : ""}};
                panel->model->refresh();
            }
            panel->resize(NSMakeSize(record.view.w, record.view.h));
            const auto times = panel->all<NSView>(PlaybackControlsTimeLabel.class);
            const auto titles = panel->all<NSView>(TrackInfoView.class);
            const auto volumes = panel->all<NSView>(PlaybackControlsVolumeItem.class);
            CHECK(titles.size() == 1 && volumes.size() == 1, "a title and a volume");
            if (titles.empty() || volumes.empty()) return;
            NSView *const views[] = {titles[0], panel->button(@"Previous"), panel->button(@"Stop"), panel->button(@"Pause"),
                                     panel->button(@"Next"), times.empty() ? nil : times[0], volumes[0]};
            for (size_t i = 0; i < std::size(views); i++) {
                g_checks++;
                compared++;
                const jl::Rect expected = record.frames[i];
                const bool scrap = i == 5 && longTime && expected.w < 30;
                if (scrap ? !views[i] : frameOf(views[i]) == expected) continue;
                g_failures++;
                const jl::Rect r = frameOf(views[i]);
                printf("FAIL item %zu at %g x %g, scale %g: %g,%g %gx%g, expected '%s'\n", i, record.view.w, record.view.h,
                       record.scale, r.x, r.y, r.w, r.h, record.line.c_str());
            }
        }
    });
    CHECK_EQ(compared, 7 * stacked_frames::kRecords, "every width, height and scale");
    g_scale = 1;
}

static void checkLiveChange() {
    g_context = "live change";
    ModelSetup s;
    Panel one(s, {}, NSMakeSize(400, 50)), two(s, {}, NSMakeSize(600, 50)), bar(s, fakes::kBar, NSMakeSize(320, 60));
    CHECK(one.button(@"Stop") && two.button(@"Stop"), "the classic arrangement");
    choose(s, "main", kCompactId);
    for (Panel *panel : {&one, &two}) {
        panel->layOut();
        CHECK(!panel->button(@"Stop") && panel->button(@"Next"), "the compact one at once");
        CHECK_EQ(panel->view.subviews.count, 5, "nothing is left of the one before");
        CHECK(panel->all<NSView>(TrackInfoView.class).empty(), "without the text");
    }
    CHECK(bar.button(@"Stop") != nil, "the bar has its own");

    Item large(ItemType::Next);
    large.size = ItemSize::Extra;
    choose(s, "main", save(s, "mine", {large}));
    one.layOut();
    CHECK_FLOAT_EQ(frameOf(one.button(@"Next")).w, 48, "a size");
    large.size = ItemSize::Small;
    save(s, "mine", {large});
    one.layOut();
    CHECK_FLOAT_EQ(frameOf(one.button(@"Next")).w, 20, "an edited one");
}

static BOOL demandsWidth(NSView *view) {
    for (NSLayoutConstraint *c in view.constraints) {
        if (c.active && c.priority == NSLayoutPriorityRequired && (c.firstItem == view || c.secondItem == view)) return YES;
    }
    return NO;
}

static void checkWishes() {
    g_context = "wishes";
    ModelSetup s;
    for (const Arrangement &a : builtIns()) {
        choose(s, "main", a.id);
        choose(s, "shell.bar", a.id);
        Panel other(s, {}, NSMakeSize(400, 60)), bar(s, fakes::kBar, NSMakeSize(320, 60));
        CHECK(!demandsWidth(other.view) && !demandsWidth(bar.view), "no required size");
        CHECK_FLOAT_EQ(other.view.fittingSize.width, 0, "no width is asked for");
        CHECK_FLOAT_EQ(bar.view.fittingSize.width, 238, "in the bar the one of before");
        CHECK_FLOAT_EQ(bar.view.fittingSize.height, 52, "and the height");
        // The window's own constraints may make it as narrow as they like
        bar.view.translatesAutoresizingMaskIntoConstraints = NO;
        [NSLayoutConstraint activateConstraints:@[ [bar.view.widthAnchor constraintEqualToConstant:90],
                                                   [bar.view.heightAnchor constraintEqualToConstant:30] ]];
        bar.layOut();
        CHECK_FLOAT_EQ(NSWidth(bar.view.frame), 90, "a host may give less");
    }
}

static void checkLabels() {
    g_context = "labels";
    ModelSetup s;
    std::vector<Item> items;
    for (int t = 0; t < static_cast<int>(ItemType::Unknown); t++) {
        if (static_cast<ItemType>(t) != ItemType::Group) items.emplace_back(static_cast<ItemType>(t));
    }
    Item disc(ItemType::PlayPause), group(ItemType::Group);
    disc.disc = true;
    group.background = true;
    group.children = {Item(ItemType::Next)};
    items.push_back(disc);
    items.push_back(group);
    choose(s, "main", save(s, "all", items));
    Panel panel(s, {}, NSMakeSize(1200, 60));
    int buttons = 0, silent = 0, seeks = 0;
    for (NSView *view in panel.view.subviews) {
        if (view.hidden) continue;
        if ([view isKindOfClass:PlaybackControlsDividerView.class] || [view isKindOfClass:PlaybackControlsGroupBackground.class]) {
            silent++;
            continue;
        }
        if ([view isKindOfClass:PlaybackControlsVolumeItem.class]) {
            NSSlider *slider = [[view valueForKey:@"slider"] valueForKey:@"slider"];
            CHECK([slider.accessibilityLabel isEqual:@"Volume"] && slider.toolTip.length, "the slider");
            continue;
        }
        CHECK(view.accessibilityLabel.length > 0, view.className.UTF8String);
        if ([view isKindOfClass:PlaybackControlsSeekItem.class]) {
            seeks++;  // its tooltips have the time
            continue;
        }
        CHECK(view.toolTip.length > 0, view.className.UTF8String);
        if (![view isKindOfClass:PlaybackControlsItemButton.class]) continue;
        buttons++;
        // A symbol, or as a selector has it at first, only the text
        CHECK((((NSButton *)view).image != nil) != (((NSButton *)view).title.length > 0), view.accessibilityLabel.UTF8String);
    }
    CHECK_EQ(silent, 2, "a divider and a group's background");
    CHECK_EQ(seeks, 1, "a position");
    // 9 from Previous to Mute, Art, Order, Selector, Command, and Next in the group. The disc draws its own symbol.
    CHECK_EQ(buttons, 14, "buttons");
}

static void checkLooks() {
    g_context = "looks";
    ModelSetup s;
    Item text(ItemType::Text), command(ItemType::Command), disc(ItemType::PlayPause);
    text.top = "%title%";
    text.bottom = "%album%";
    command.label = "Rescan";
    command.face = Face::Text;
    disc.disc = true;
    choose(s, "main", save(s, "mine", {disc, Item(ItemType::StopAfterCurrent), Item(ItemType::JumpBack), text, command}));
    Panel panel(s, {}, NSMakeSize(500, 50));
    TrackInfoView *info = panel.all<TrackInfoView>(TrackInfoView.class).at(0);
    CHECK([info.topRowText isEqual:@"Not Playing"] && [info.topRowColor isEqual:NSColor.secondaryLabelColor], "nothing plays");
    CHECK(!panel.button(@"Back 10 Seconds").enabled, "no jump");
    CHECK([panel.button(@"Rescan").title isEqual:@"Rescan"], "a button with a text");
    CHECK(NSWidth(panel.button(@"Rescan").frame) > 40, "as wide as that");

    panel.player->stateNow = Player::State{.playing = true, .canSeek = true, .stopAfterCurrent = true};
    panel.player->texts = {{"%title%", "Title"}, {"%album%", "Album"}};
    panel.model->refresh();
    CHECK([info.topRowText isEqual:@"Title"] && [info.bottomRowText isEqual:@"Album"], "both rows");
    CHECK([info.topRowColor isEqual:NSColor.labelColor], "in the text's colour");
    CHECK(panel.button(@"Back 10 Seconds").enabled, "a jump");
    CHECK(((PlaybackPlayButton *)panel.button(@"Pause")).showsPause, "the disc shows pause");
    NSButton *stop = panel.button(@"Stop After Current");
    CHECK([stop.accessibilityValue isEqual:@YES] && [stop.accessibilitySubrole isEqual:NSAccessibilityToggleSubrole], "read out as on");
    CHECK([stop.contentTintColor isEqual:NSColor.controlAccentColor], "and drawn so");
    s.take();
    click(stop);
    panel.model->playbackChanged();  // foobar2000 reports it
    CHECK([stop.accessibilityValue isEqual:@NO], "off after a click");
    CHECK([stop.contentTintColor isEqual:NSColor.labelColor], "and drawn so");
    click(panel.button(@"Pause"));
    CHECK(s.take() == "run Stop After Current;run Play;", "what the clicks do");
}

static void checkGrowingTime() {
    g_context = "time";
    ModelSetup s;
    Panel panel(s, fakes::kBar, NSMakeSize(600, 60));
    const auto widthWith = [&](const char *time) {
        panel.player->stateNow->playing = true;
        panel.player->texts = {{"%playback_time% / %length%", time}};
        panel.model->trackChanged();
        panel.layOut();
        return frameOf(panel.all<NSView>(PlaybackControlsTimeLabel.class).at(0)).w;
    };
    const double before = widthWith("9:59 / 1:00:00"), after = widthWith("10:00 / 1:00:00");
    CHECK(before > 30 && after > before, "the time gets the width that its text needs");
}

static void checkNoRoom() {
    g_context = "no room";
    ModelSetup s;
    Panel panel(s, fakes::kBar, NSMakeSize(320, 60));
    PlaybackControlsVolumeItem *volume = panel.all<PlaybackControlsVolumeItem>(PlaybackControlsVolumeItem.class).at(0);
    CHECK(!volume.collapsed, "the slider");
    CHECK(!panel.button(@"More Controls"), "all have room");
    panel.resize(NSMakeSize(184, 60));
    CHECK(volume.collapsed && [[volume valueForKey:@"slider"] isHidden] && ![[volume valueForKey:@"button"] isHidden], "a speaker button");
    CHECK(panel.button(@"Previous") && panel.button(@"Stop") && panel.button(@"Play") && panel.button(@"Next"), "all four buttons");

    // What the speaker button opens follows the player and sets the volume.
    panel.player->volumeNow = Player::Volume{.db = -30.0f};
    panel.model->volumeChanged();
    NSPopover *popover = [volume makePopover];
    VolumeSliderView *slider = popover.contentViewController.view.subviews.firstObject;
    CHECK_FLOAT_EQ(slider.volumeDB, -30, "the slider in the popover");
    s.take();
    NSButton *mute = [slider valueForKey:@"muteButton"];
    click(mute);
    CHECK(s.take() == "set -100;", "it mutes");

    panel.resize(NSMakeSize(120, 60));
    NSButton *more = panel.button(@"More Controls");
    CHECK(more != nil && more.toolTip.length, "the rest is in a menu");
    NSMenu *menu = [panel.view moreMenu];
    CHECK([[menu.itemArray valueForKey:@"title"] containsObject:@"Volume Up"], "the volume");
    const NSInteger stop = [menu indexOfItemWithTitle:@"Stop"];
    CHECK(stop >= 0, "Stop");
    if (stop >= 0) [menu performActionForItemAtIndex:stop];
    CHECK(s.take() == "run Stop;", "it stops");
    panel.resize(NSMakeSize(320, 60));
    CHECK(!panel.button(@"More Controls") && !volume.collapsed && panel.button(@"Stop"), "all are back");

    // Too low: a size less, and back.
    panel.resize(NSMakeSize(320, 47));
    CHECK_FLOAT_EQ(frameOf(panel.button(@"Next")).w, 20, "smaller buttons");
    CHECK_FLOAT_EQ(frameOf(panel.button(@"Play")).w, 28, "and a smaller disc");
    click(panel.button(@"Next"));
    CHECK(s.take() == "run Next;", "that still work");
    panel.resize(NSMakeSize(320, 60));
    CHECK_FLOAT_EQ(frameOf(panel.button(@"Play")).w, 32, "as before");
}

static NSMenuItem *entry(NSMenu *menu, NSString *title) {
    const NSInteger at = [menu indexOfItemWithTitle:title];
    CHECK(at >= 0, title.UTF8String);
    return at < 0 ? nil : menu.itemArray[(NSUInteger)at];
}

static void choose(NSMenuItem *item) {
    if (item) [item.menu performActionForItemAtIndex:[item.menu indexOfItem:item]];
}

static NSEvent *mouse(NSEventType type, NSPoint at, NSWindow *window) {
    return [NSEvent mouseEventWithType:type location:at modifierFlags:0 timestamp:0 windowNumber:window.windowNumber
                               context:nil eventNumber:0 clickCount:1 pressure:1];
}

// What the host around the panel gets
@interface HostView : NSView
@property (nonatomic) int presses, rightPresses, wheels;
@end
@implementation HostView
- (void)mouseDown:(NSEvent *)event { self.presses++; }
- (void)rightMouseDown:(NSEvent *)event { self.rightPresses++; }
- (void)scrollWheel:(NSEvent *)event { self.wheels++; }
@end

static void checkContextMenu() {
    g_context = "context menu";
    ModelSetup s;
    Panel one(s, {}, NSMakeSize(400, 50)), two(s, {}, NSMakeSize(400, 50)), bar(s, fakes::kBar, NSMakeSize(320, 60));
    const auto menuOf = [](Panel &panel) {
        return [panel.view menuForEvent:mouse(NSEventTypeRightMouseDown, NSMakePoint(390, 5), panel.window)];
    };
    __block int command = 0;
    one.view.onMenuCommand = ^(int c) { command = c; };
    NSMenu *menu = menuOf(one);
    choose(entry(entry(menu, @"Arrangement").submenu, @"Compact"));
    for (Panel *panel : {&one, &two}) {
        panel->layOut();
        CHECK(!panel->button(@"Stop") && panel->button(@"Next"), "it shows at once, in both panels");
    }
    CHECK_EQ(command, 0, "nothing for the controller");
    CHECK(entry(entry(menuOf(two), @"Arrangement").submenu, @"Compact").state == NSControlStateValueOn, "with a check mark");
    choose(entry(entry(menu, @"Arrangement").submenu, @"Save as New..."));
    CHECK_EQ(command, MenuSaveAsNew, "save");
    choose(entry(menu, @"Use a Separate Arrangement for This Panel..."));
    CHECK_EQ(command, MenuSeparate, "separate");
    choose(entry(menu, @"Playback Controls Settings..."));
    CHECK_EQ(command, MenuSettings, "settings");
    choose(entry(menu, @"Customize Controls..."));
    CHECK_EQ(command, MenuCustomize, "customize");

    // JL Shell shows its own menu there, and moves the window from empty space.
    HostView *host = [[HostView alloc] initWithFrame:NSMakeRect(0, 0, 320, 60)];
    [bar.window.contentView addSubview:host];
    [host addSubview:bar.view];
    bar.layOut();
    CHECK(menuOf(bar) == nil, "no menu in the bar");
    NSView *const places[] = {bar.view, bar.button(@"Next"), bar.button(@"Play"), bar.all<NSView>(TrackInfoView.class).at(0),
                              bar.all<NSView>(PlaybackControlsVolumeItem.class).at(0)};
    for (NSView *place : places) {
        const int before = host.rightPresses;
        [place rightMouseDown:mouse(NSEventTypeRightMouseDown, NSMakePoint(5, 5), bar.window)];
        CHECK_EQ(host.rightPresses, before + 1, place.className.UTF8String);
    }
    [bar.view mouseDown:mouse(NSEventTypeLeftMouseDown, NSMakePoint(200, 5), bar.window)];
    CHECK_EQ(host.presses, 1, "a press on empty space");

    menu = menuOf(one);
    [one.view clearModel];
    choose(entry(entry(menu, @"Arrangement").submenu, @"Classic"));
    CHECK(two.model->arrangement().id == kCompactId, "a menu left over does nothing");
    CHECK(menuOf(one) == nil, "and there is no new one");
}

@interface CursorText : TrackInfoView
@property (nonatomic) int hands;
@end
@implementation CursorText
- (void)addCursorRect:(NSRect)rect cursor:(NSCursor *)cursor {
    if (cursor == NSCursor.pointingHandCursor && NSEqualRects(rect, self.bounds)) self.hands++;
}
@end

static NSEvent *spaceKey(BOOL repeat) {
    return [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:0 timestamp:0 windowNumber:0 context:nil
                          characters:@" " charactersIgnoringModifiers:@" " isARepeat:repeat keyCode:49];
}

static void checkText() {
    g_context = "text";
    ModelSetup s;
    Panel panel(s, {}, NSMakeSize(290, 50));
    HostView *host = [[HostView alloc] initWithFrame:NSMakeRect(0, 0, 400, 60)];
    [panel.window.contentView addSubview:host];
    [host addSubview:panel.view];
    TrackInfoView *info = panel.all<TrackInfoView>(TrackInfoView.class).at(0);
    for (NSLayoutConstraint *c in info.constraints) {
        CHECK(c.firstItem != info || c.firstAttribute != NSLayoutAttributeWidth, "it takes what there is");
    }
    CHECK_FLOAT_EQ(NSWidth(info.frame), 42, "also less than 100");
    const NSPoint inside = [info convertPoint:NSMakePoint(5, 5) toView:nil], outside = NSMakePoint(5, 5);
    const auto press = [&](NSPoint up) {
        [info mouseDown:mouse(NSEventTypeLeftMouseDown, inside, panel.window)];
        const double alpha = info.alphaValue;
        [info mouseUp:mouse(NSEventTypeLeftMouseUp, up, panel.window)];
        CHECK_FLOAT_EQ(info.alphaValue, 1, "as before after the press");
        return alpha;
    };
    const auto set = [&](bool inPlaylist) {
        panel.player->stateNow = Player::State{.playing = true, .inPlaylist = inPlaylist};
        panel.player->texts = {{"%artist% - %title%", "Artist - Title"}, {"%playback_time% / %length%", "0:01"}};
        panel.model->refresh();
        s.take();
    };

    set(true);
    CHECK_FLOAT_EQ(press(inside), 0.7, "a press shows");
    CHECK(s.take() == "show;", "a click shows the track");
    press(outside);
    CHECK(s.take().empty(), "let go outside");
    [info keyDown:spaceKey(NO)];
    CHECK(s.take() == "show;", "the space bar does the same");
    [info keyDown:spaceKey(YES)];
    CHECK(s.take().empty(), "but not again while it is held");
    CHECK([info accessibilityPerformPress] && s.take() == "show;", "and VoiceOver");
    CHECK([info isAccessibilityElement] && [info.accessibilityRole isEqual:NSAccessibilityButtonRole], "a button");
    CHECK([info.accessibilityLabel isEqual:@"Playing Track"] && [info.accessibilityValue isEqual:@"Artist - Title, 0:01"], "read out");
    [info mouseEntered:[NSEvent new]];
    CHECK([[[info valueForKey:@"topRowLabel"] textColor] isEqual:NSColor.controlAccentColor], "the colour under the mouse");

    set(false);
    CHECK([[[info valueForKey:@"topRowLabel"] textColor] isEqual:NSColor.labelColor], "none if a click does nothing");
    CHECK([info.toolTip hasSuffix:@"The playing track is in no playlist"], "and why");
    CHECK_FLOAT_EQ(press(inside), 1, "no press");
    CHECK_EQ(host.presses, 1, "it is the host's");
    [info keyDown:spaceKey(NO)];
    CHECK(![info accessibilityPerformPress] && ![info isAccessibilityEnabled] && s.take().empty(), "nothing at all");

    CursorText *text = [[CursorText alloc] initSingleRow];
    text.frame = NSMakeRect(0, 0, 80, 16);
    [text resetCursorRects];
    CHECK_EQ(text.hands, 1, "a hand over it");
    text.enabled = NO;
    [text resetCursorRects];
    CHECK_EQ(text.hands, 1, "only if a click does something");
}

static void checkEmptySpace() {
    g_context = "empty space";
    ModelSetup s;
    Item group(ItemType::Group);
    group.background = true;
    group.children = {Item(ItemType::Next)};
    choose(s, "main", save(s, "mine", {group}));
    Panel panel(s, {}, NSMakeSize(300, 40));
    CHECK([panel.view hitTest:NSMakePoint(200, 20)] == panel.view, "a click beside the items is the panel's");
    CHECK([panel.view hitTest:NSMakePoint(2, 20)] == panel.view, "and one on a group's edge");
    CHECK([panel.view hitTest:NSMakePoint(18, 20)] == panel.button(@"Next"), "a button in the group");

    // Without a model it only stays what it was.
    [panel.view clearModel];
    click(panel.button(@"Next"));
    [panel.view showArrangement];
    panel.resize(NSMakeSize(200, 40));
    CHECK(s.take().empty(), "nothing happens");
}

static void checkSeek() {
    g_context = "seek";
    ModelSetup s;
    choose(s, "main", save(s, "mine", {Item(ItemType::Seek)}));
    Panel panel(s, {}, NSMakeSize(400, 40));
    PlaybackControlsSeekItem *seek = panel.all<PlaybackControlsSeekItem>(PlaybackControlsSeekItem.class).at(0);
    const auto plays = [&](double position, double length) {
        panel.player->stateNow = Player::State{.playing = true, .canSeek = true, .position = position, .length = length};
        panel.model->trackChanged();
    };
    CHECK(!seek.enabled, "nothing plays");
    plays(50, 200);
    CHECK(seek.enabled, "one can seek");
    CHECK_FLOAT_EQ(seek.doubleValue, 0.25, "where the track is");
    CHECK([seek.accessibilityValueDescription isEqual:@"0:50 of 3:20"], "read out");
    s.take();

    // AppKit follows the real mouse, whose button isn't down, so the drag is told from inside the press.
    void (^began)(void) = seek.dragBegan;
    ModelSetup *setup = &s;
    __weak PlaybackControlsSeekItem *weakSeek = seek;
    __block std::string during;
    __block int moves = 0;
    seek.dragBegan = ^{
        began();
        for (double to : {0.5, 0.75, 0.9}) {
            weakSeek.doubleValue = to;
            [NSApp sendAction:weakSeek.action to:weakSeek.target from:weakSeek];
            plays(51, 200);
            if (weakSeek.doubleValue == to) moves++;
        }
        during = setup->take();
    };
    const NSPoint middle = [seek convertPoint:NSMakePoint(NSMidX(seek.knobRange), NSMidY(seek.bounds)) toView:nil];
    [seek mouseDown:mouse(NSEventTypeLeftMouseDown, middle, panel.window)];
    CHECK_EQ(moves, 3, "the player doesn't move the knob meanwhile");
    CHECK(during.empty(), "nothing is sent before the release");
    const std::string sent = s.take();
    CHECK(sent.starts_with("seek ") && sent.find(';') == sent.size() - 1, "and then once");
    CHECK(sent == "seek 100;" || sent == "seek 180;", sent.c_str());  // 180 if AppKit takes no place from the press
    seek.dragBegan = began;

    seek.doubleValue = 0.5;  // a key, or VoiceOver
    [NSApp sendAction:seek.action to:seek.target from:seek];
    CHECK(s.take() == "seek 100;", "at once without the mouse");

    const NSRect range = seek.knobRange;
    const auto tip = [&](double x) { return [(id<NSViewToolTipOwner>)seek view:seek stringForToolTip:0 point:NSMakePoint(x, 5) userData:nullptr]; };
    CHECK([tip(NSMinX(range)) isEqual:@"0:00"] && [tip(NSMidX(range)) isEqual:@"1:40"] && [tip(NSMaxX(range)) isEqual:@"3:20"], "the time under the pointer");
    plays(50, 0);
    CHECK(!seek.enabled && seek.doubleValue == 0, "a stream");
    [seek mouseDown:mouse(NSEventTypeLeftMouseDown, middle, panel.window)];
    CHECK(s.take().empty(), "has no other place");
}

static NSEvent *wheel(int lines, double seconds) {
    CGEventRef made = CGEventCreateScrollWheelEvent(nullptr, kCGScrollEventUnitLine, 1, lines);
    CGEventSetTimestamp(made, (CGEventTimestamp)(seconds * 1e9));
    NSEvent *event = [NSEvent eventWithCGEvent:made];
    CFRelease(made);
    return event;
}

static void checkWheel() {
    g_context = "wheel";
    ModelSetup s;
    Panel panel(s, fakes::kBar, NSMakeSize(320, 60));
    HostView *host = [[HostView alloc] initWithFrame:NSMakeRect(0, 0, 320, 60)];
    [panel.window.contentView addSubview:host];
    [host addSubview:panel.view];
    panel.player->volumeNow = Player::Volume{.db = -30.0f};
    panel.model->refresh();
    PlaybackControlsVolumeItem *volume = panel.all<PlaybackControlsVolumeItem>(PlaybackControlsVolumeItem.class).at(0);
    NSView *slider = [[volume valueForKey:@"slider"] valueForKey:@"slider"];
    s.take();
    const bool inverted = wheel(1, 100).isDirectionInvertedFromDevice;
    [slider scrollWheel:wheel(inverted ? -1 : 1, 100)];
    CHECK(s.take() == "set -29;", "away from you is louder");
    [slider scrollWheel:wheel(inverted ? 1 : -1, 101)];
    CHECK(s.take() == "set -31;", "and back");
    [panel.button(@"Next") scrollWheel:wheel(1, 102)];
    CHECK(s.take().empty(), "only over the volume");
    panel.resize(NSMakeSize(184, 60));
    CHECK(volume.collapsed, "a speaker button");
    [[volume valueForKey:@"button"] scrollWheel:wheel(inverted ? -1 : 1, 103)];
    CHECK(s.take() == "set -29;", "turns too");

    s.settings->setBool(kVolumeScroll, false);
    [[volume valueForKey:@"button"] scrollWheel:wheel(inverted ? -1 : 1, 104)];
    panel.resize(NSMakeSize(320, 60));
    const int before = host.wheels;
    [slider scrollWheel:wheel(inverted ? -1 : 1, 105)];
    CHECK(s.take().empty() && host.wheels == before + 1, "switched off it is the host's");
}

static void checkMenusOfFoobar() {
    g_context = "selector and command";
    ModelSetup s;
    Item selector(ItemType::Selector), command(ItemType::Command);
    selector.source = jl::Uuid{{1}};
    selector.face = Face::Both;
    command.command = jl::Uuid{{2}};
    command.label = "Always on Top";
    s.selectors.lists[*selector.source] = {"Output", {"Default", "A device with a longer name"}, 0};
    s.menus.states[*refOf(command)] = {.available = true, .enabled = true, .checked = false};
    choose(s, "main", save(s, "mine", {selector, command}));
    Panel panel(s, {}, NSMakeSize(400, 50));
    panel.model->shown();
    panel.layOut();
    NSButton *output = panel.button(@"Output"), *top = panel.button(@"Always on Top");
    CHECK([output.title isEqual:@"Default"] && output.image && [output.toolTip isEqual:@"Output: Default"], "the value beside the symbol");
    const CGFloat before = NSWidth(output.frame);
    s.selectors.select(*selector.source, 1);
    s.executor->advance(Selectors::kWait);
    panel.layOut();
    CHECK([output.title isEqual:@"A device with a longer name"] && NSWidth(output.frame) > before, "another one, with its room");

    CHECK(top.enabled && [top.accessibilityValue isEqual:@NO], "a command that is off");
    s.take();
    click(top);
    CHECK(s.take().empty(), "nothing runs inside the click");
    s.executor->runMain();
    CHECK(s.take() == "command 2;", "but right after it");
    CHECK([top.accessibilityValue isEqual:@YES] && [top.contentTintColor isEqual:NSColor.controlAccentColor], "and then it is on");
}

static jl::SharedBytes png(NSColor *colour, NSInteger w, NSInteger h) {
    NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:nullptr pixelsWide:w pixelsHigh:h bitsPerSample:8 samplesPerPixel:4
        hasAlpha:YES isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
    [NSGraphicsContext saveGraphicsState];
    NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithBitmapImageRep:rep];
    [colour setFill];
    NSRectFill(NSMakeRect(0, 0, w, h));
    [NSGraphicsContext restoreGraphicsState];
    return std::make_shared<const jl::Bytes>(jl::bytes([rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}]));
}

static void checkCover() {
    g_context = "cover";
    ModelSetup s;
    choose(s, "main", "builtin.artwork");
    Panel panel(s, {}, NSMakeSize(320, 60));
    NSButton *art = panel.button(@"Show Playing Track");
    CHECK(art != nil, "there is one");
    NSImage *const note = art.image;
    CHECK(note != nil && note.isTemplate, "a symbol without a cover");
    // Waits for a picture of this width
    const auto comes = [&](NSInteger pixels) {
        for (int i = 0; i < 1000; i++) {
            if (art.image.size.width == pixels && !art.image.isTemplate) return true;
            [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
        }
        return false;
    };
    panel.player->stateNow = Player::State{.playing = true, .inPlaylist = true};
    panel.player->coverNow = png(NSColor.redColor, 600, 300);
    panel.model->refresh();
    CHECK(art.image == note, "not on the drawing path");
    CHECK(comes((NSInteger)NSWidth(art.bounds)), "as large as it shows");
    CHECK(art.enabled, "a click");
    s.take();
    click(art);
    CHECK(s.take() == "show;", "shows the track");
    g_scale = 2;
    [art viewDidChangeBackingProperties];
    CHECK(comes((NSInteger)NSWidth(art.bounds) * 2), "sharp on another screen");
    g_scale = 1;

    // Two at once: the last one stays.
    panel.player->coverNow = png(NSColor.greenColor, 500, 500);
    panel.model->coverChanged();
    panel.player->coverNow = png(NSColor.blueColor, 20, 20);
    panel.model->coverChanged();
    CHECK(comes(20), "the newest cover");
    panel.player->coverNow = std::make_shared<const jl::Bytes>(jl::Bytes{1, 2, 3});
    panel.model->coverChanged();
    for (int i = 0; i < 1000 && !art.image.isTemplate; i++) [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
    CHECK(art.image.isTemplate, "a file that is no picture");
    panel.player->coverNow = png(NSColor.redColor, 600, 300);
    panel.model->coverChanged();
    panel.player->coverNow = nullptr;
    panel.model->coverChanged();
    [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.2]];
    CHECK(art.image.isTemplate, "none, also if one was just being read");
}

int main() {
    @autoreleasepool {
        [NSApplication sharedApplication];
        checkPlayerBarFrames();
        checkLiveChange();
        checkWishes();
        checkLabels();
        checkLooks();
        checkGrowingTime();
        checkNoRoom();
        checkContextMenu();
        checkText();
        checkEmptySpace();
        checkSeek();
        checkWheel();
        checkCover();
        checkMenusOfFoobar();
    }
    TEST_MAIN_END();
}
