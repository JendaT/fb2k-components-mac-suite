//
//  PanelViewTests.mm
//  foo_jl_playback_controls_ext
//
//  The panel with an arrangement as a real view: the player bar's frames
//  against Tests/fixtures/stacked-frames.txt, a change while it shows, what is
//  read out, clicks, and what has no room.
//
// TEST_DEPS: src/UI/PlaybackControlsPanelView.mm src/UI/PlaybackControlsItemViews.mm src/UI/PlaybackPlayButton.mm src/UI/TrackInfoView.mm src/UI/VolumeSliderView.mm ../../shared/mac/MacBridge.mm
// TEST_LIBS: -framework Cocoa -framework QuartzCore -DJL_OBJC_PREFIX=playback_controls_tests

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
    int buttons = 0, silent = 0;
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
        CHECK(view.toolTip.length > 0, view.className.UTF8String);
        if (![view isKindOfClass:PlaybackControlsItemButton.class]) continue;
        buttons++;
        CHECK(((NSButton *)view).image != nil, view.accessibilityLabel.UTF8String);
    }
    CHECK_EQ(silent, 2, "a divider and a group's background");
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
        checkEmptySpace();
    }
    TEST_MAIN_END();
}
