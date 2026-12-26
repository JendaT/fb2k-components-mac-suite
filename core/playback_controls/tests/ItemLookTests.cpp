#include "common/tests/Check.h"
#include "playback_controls/ItemLook.h"
#include "playback_controls/PlayButton.h"

using namespace jl;
using namespace jl::playback_controls;

namespace {
ControlsState playing() {
    ControlsState s;
    s.playing = s.canSeek = s.inPlaylist = true;
    s.length = 100;
    s.headline.clear();
    return s;
}
Item jump(ItemType type, int seconds) { Item i(type); i.seconds = seconds; return i; }
Item text(const char* top, std::optional<std::string> bottom = {}) {
    Item i(ItemType::Text);
    i.id = 1;
    i.top = top;
    i.bottom = std::move(bottom);
    return i;
}
}

TEST(everyItemHasLabelAndTooltip) {
    for (int t = 0; t <= static_cast<int>(ItemType::Unknown); t++) {
        const ItemType type = static_cast<ItemType>(t);
        const bool drawnOnly = type == ItemType::Space || type == ItemType::Divider || type == ItemType::Group || type == ItemType::Unknown;
        for (const ControlsState& s : {ControlsState(), playing()}) {
            const ItemLook look = lookOf(Item(type), s);
            CHECK_EQ(look.label.empty(), drawnOnly);
            CHECK_EQ(look.tooltip.empty(), drawnOnly);
            const bool button = !drawnOnly && type != ItemType::Seek && type != ItemType::Time && type != ItemType::Text;
            CHECK_EQ(!look.symbol.empty(), button);
        }
    }
}

TEST(playAndPause) {
    ControlsState s;
    CHECK_EQ(lookOf(Item(ItemType::PlayPause), s).symbol, "play.fill");
    CHECK_EQ(lookOf(Item(ItemType::PlayPause), s).label, "Play");
    s.opening = true;
    CHECK_EQ(lookOf(Item(ItemType::PlayPause), s).symbol, "pause.fill");
    s = playing();
    CHECK_EQ(lookOf(Item(ItemType::PlayPause), s).tooltip, "Pause");
    s.paused = true;
    CHECK_EQ(lookOf(Item(ItemType::PlayPause), s).symbol, "play.fill");
}

TEST(jumps) {
    const ItemLook back = lookOf(jump(ItemType::JumpBack, 10), playing());
    CHECK_EQ(back.symbol, "gobackward.10");
    CHECK_EQ(back.label, "Back 10 Seconds");
    CHECK(back.enabled);
    CHECK_EQ(lookOf(jump(ItemType::JumpForward, 90), playing()).symbol, "goforward.90");
    CHECK_EQ(lookOf(jump(ItemType::JumpForward, 12), playing()).symbol, "goforward");
    CHECK_EQ(lookOf(jump(ItemType::JumpForward, 1), playing()).tooltip, "Forward 1 Second");
    ControlsState s = playing();
    s.canSeek = false;
    CHECK(!lookOf(jump(ItemType::JumpBack, 10), s).enabled);
    CHECK(!lookOf(jump(ItemType::JumpForward, 10), ControlsState()).enabled);
}

TEST(position) {
    CHECK(lookOf(Item(ItemType::Seek), playing()).enabled);
    ControlsState s = playing();
    s.length = 0;                                              // a stream
    CHECK(!lookOf(Item(ItemType::Seek), s).enabled);
    s = playing();
    s.canSeek = false;
    CHECK(!lookOf(Item(ItemType::Seek), s).enabled);
    CHECK(!lookOf(Item(ItemType::Seek), ControlsState()).enabled);
}

TEST(cover) {
    CHECK(!lookOf(Item(ItemType::Art), ControlsState()).enabled);
    ControlsState s = playing();
    CHECK(lookOf(Item(ItemType::Art), s).enabled);
    s.inPlaylist = false;
    CHECK(!lookOf(Item(ItemType::Art), s).enabled);
    CHECK_EQ(lookOf(Item(ItemType::Art), s).tooltip, "The playing track is in no playlist");
}

TEST(modes) {
    ControlsState s;
    CHECK_EQ(lookOf(Item(ItemType::StopAfterCurrent), s).pressed.value_or(true), false);
    s.stopAfterCurrent = true;
    CHECK_EQ(lookOf(Item(ItemType::StopAfterCurrent), s).pressed.value_or(false), true);
    CHECK(!lookOf(Item(ItemType::Stop), s).pressed);

    const std::pair<const char*, const char*> orders[] = {
        {"Default", "arrow.right"}, {"Repeat (playlist)", "repeat"}, {"Repeat (track)", "repeat.1"}, {"Random", "dice"},
        {"Shuffle (tracks)", "shuffle"}, {"Shuffle (albums)", "shuffle"}, {"Something else", "arrow.right"}};
    for (const auto& [name, symbol] : orders) {
        s.order = name;
        const ItemLook look = lookOf(Item(ItemType::Order), s);
        CHECK_EQ(look.symbol, symbol);
        CHECK_EQ(look.tooltip, std::string("Playback Order: ") + name);
        CHECK_EQ(look.value, name);
    }
}

TEST(volumeAndMute) {
    ControlsState s;
    s.volumeShown.db = -12.5f;
    CHECK_EQ(lookOf(Item(ItemType::Volume), s).tooltip, "Volume: -12.5 dB");
    CHECK_EQ(lookOf(Item(ItemType::Mute), s).label, "Mute");
    CHECK_EQ(lookOf(Item(ItemType::Mute), s).symbol, "speaker.wave.2.fill");
    s.volumeShown.db = -100;
    CHECK_EQ(lookOf(Item(ItemType::Mute), s).label, "Unmute");
    CHECK_EQ(lookOf(Item(ItemType::Volume), s).symbol, "speaker.slash.fill");
    s.volumeShown = {.stepped = true, .value = 40, .deviceMuted = true};
    CHECK_EQ(lookOf(Item(ItemType::Volume), s).value, "40");
    CHECK_EQ(lookOf(Item(ItemType::Mute), s).label, "Unmute");
}

TEST(texts) {
    ControlsState s;
    s.headlineItem = 1;
    ItemLook look = lookOf(text("%title%", "%album%"), s);
    CHECK_EQ(look.value, "Not Playing");
    CHECK_EQ(look.second.value_or("-"), "");
    CHECK(look.dimmed);
    Item other = text("%title%");
    other.id = 2;
    CHECK_EQ(lookOf(other, s).value, "");                      // it is said once
    CHECK_EQ(lookOf(other, s).tooltip, "Playing Track");

    s = playing();
    s.headlineItem = 1;
    s.texts = {{"%title%", "Title"}, {"%album%", "Album"}};
    look = lookOf(text("%title%", "%album%"), s);
    CHECK_EQ(look.value, "Title");
    CHECK_EQ(look.second.value_or("-"), "Album");
    CHECK_EQ(look.tooltip, "Title\nAlbum");
    CHECK(!look.dimmed);
    look = lookOf(text("%title%"), s);
    CHECK(!look.second);
    CHECK_EQ(look.tooltip, "Title");
}

TEST(aClickOnTheText) {
    CHECK(!lookOf(text("%title%"), ControlsState()).enabled);  // nothing to go to
    ControlsState s = playing();
    s.texts = {{"%title%", "Title"}};
    CHECK(lookOf(text("%title%"), s).enabled);
    s.inPlaylist = false;
    const ItemLook look = lookOf(text("%title%"), s);
    CHECK(!look.enabled && !look.dimmed);
    CHECK_EQ(look.tooltip, "Title\nThe playing track is in no playlist");
    s.opening = true;                                          // it isn't known yet
    CHECK_EQ(lookOf(text("%title%"), s).tooltip, "Title");
}

TEST(times) {
    ControlsState s = playing();
    Item time(ItemType::Time);
    const std::pair<TimeShown, const char*> kinds[] = {
        {TimeShown::Elapsed, "%playback_time%"}, {TimeShown::Remaining, "[%playback_time_remaining%]"}, {TimeShown::Total, "[%length%]"},
        {TimeShown::ElapsedTotal, "%playback_time%[ / %length%]"}, {TimeShown::Custom, "%codec%"}};
    time.format = "%codec%";
    for (const auto& [show, format] : kinds) {
        time.show = show;
        CHECK_EQ(timeFormat(time), format);
        s.texts = {{format, "1:23"}};
        CHECK_EQ(lookOf(time, s).value, "1:23");
    }
    s.clearTrack();
    CHECK_EQ(lookOf(time, s).value, "");
}

TEST(whatIsNotThereYet) {
    Item command(ItemType::Command);
    command.path = "Playback/Order/Default";
    ItemLook look = lookOf(command, playing());
    CHECK(!look.enabled);
    CHECK_EQ(look.tooltip, "Not available: Playback/Order/Default");
    CHECK_EQ(look.value, "Default");
    command.label = "Mine";
    command.symbol = "star";
    look = lookOf(command, playing());
    CHECK_EQ(look.label, "Mine");
    CHECK_EQ(look.symbol, "star");
    Item selector(ItemType::Selector);
    selector.name = "Output";
    CHECK_EQ(lookOf(selector, playing()).tooltip, "Not available: Output");
}

TEST(selectors) {
    ControlsState s;
    Item item(ItemType::Selector);
    item.source = Uuid{{1}};
    CHECK_EQ(lookOf(item, s).tooltip, "Not available: selector");
    s.selectors[*item.source] = {"DSP", {"Loud", "Configure..."}, std::nullopt};
    ItemLook look = lookOf(item, s);
    CHECK(look.enabled);
    CHECK_EQ(look.label + "|" + look.value + "|" + look.tooltip, "DSP|DSP|DSP");
    s.selectors[*item.source].selected = 0;
    look = lookOf(item, s);
    CHECK_EQ(look.label + "|" + look.value + "|" + look.tooltip, "DSP|Loud|DSP: Loud");
    item.name = "Sound";
    item.symbol = "waveform";
    look = lookOf(item, s);
    CHECK_EQ(look.symbol + "|" + look.tooltip, "waveform|Sound: Loud");
    s.selectors[*item.source].values.clear();
    CHECK(!lookOf(item, s).enabled);
    CHECK_EQ(lookOf(item, s).value, "Sound");
}

TEST(menuCommands) {
    ControlsState s;
    Item item(ItemType::Command);
    item.path = "View/Console";
    item.command = Uuid{{1}};
    const auto look = [&](const CommandState& state) {
        s.commands[refOf(item).value()] = state;
        return lookOf(item, s);
    };
    CHECK_EQ(lookOf(item, s).tooltip, "Not available: View/Console");
    CHECK_EQ(look({}).tooltip, "Not available: View/Console");
    CHECK(look({.available = true, .enabled = true}).enabled);
    CHECK_EQ(look({.available = true, .enabled = true}).tooltip, "Console");
    CHECK(!look({.available = true, .enabled = true}).pressed);
    CHECK_EQ(look({.available = true, .enabled = true, .checked = true}).pressed.value_or(false), true);
    CHECK_EQ(look({.available = true, .enabled = true, .checked = false}).pressed.value_or(true), false);
    CHECK(!look({.available = true}).enabled);
    CHECK_EQ(look({.available = true}).tooltip, "Console");
}

TEST(titles) {
    for (int t = 0; t <= static_cast<int>(ItemType::Unknown); t++) CHECK(!titleOf(Item(static_cast<ItemType>(t))).empty());
    CHECK_EQ(titleOf(Item(ItemType::PlayPause)), "Play/Pause");
    CHECK_EQ(titleOf(Item(ItemType::Next)), "Next");
    CHECK_EQ(titleOf(Item(ItemType::Unknown)), "Not available");
    Item space(ItemType::Space), command(ItemType::Command);
    space.flexible = true;
    CHECK_EQ(titleOf(space), "Flexible Space");
    command.path = "View/Console";
    CHECK_EQ(titleOf(command), "Console");
}

TEST(iconSizes) {
    const auto of = [](ItemType type, ItemSize size) { Item i(type); i.size = size; return iconSize(i); };
    CHECK_EQ(of(ItemType::Next, ItemSize::Medium), 14.0);
    CHECK_EQ(of(ItemType::Stop, ItemSize::Medium), 12.0);
    for (const ItemType type : {ItemType::Next, ItemType::Stop}) {
        CHECK(of(type, ItemSize::Small) < of(type, ItemSize::Medium));
        CHECK(of(type, ItemSize::Medium) < of(type, ItemSize::Large));
        CHECK(of(type, ItemSize::Large) < of(type, ItemSize::Extra));
        CHECK(of(type, ItemSize::Extra) < 48);
    }
    CHECK_EQ(play_button::iconSize(32), play_button::kIconSize);
    CHECK_EQ(play_button::iconSize(16), 6.5);
}
