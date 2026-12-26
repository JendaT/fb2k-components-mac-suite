#include "playback_controls/ItemLook.h"
#include "playback_controls/PlayButton.h"
#include "playback_controls/VolumeModel.h"
#include <algorithm>

JL_COMPONENT_BEGIN(playback_controls)

namespace {
ItemLook button(std::string symbol, std::string label) {
    return {.symbol = std::move(symbol), .label = label, .tooltip = label};
}

constexpr const char* kInNoPlaylist = "The playing track is in no playlist";

ItemLook jump(const Item& item, const ControlsState& state, const char* symbol, const char* label) {
    constexpr int kNumbered[] = {5, 10, 15, 30, 45, 60, 75, 90};
    const std::string seconds = std::to_string(item.seconds);
    // There are arrows with these numbers in them.
    const bool numbered = std::ranges::find(kNumbered, item.seconds) != std::end(kNumbered);
    ItemLook look = button(numbered ? symbol + ("." + seconds) : symbol,
                           label + (" " + seconds) + (item.seconds == 1 ? " Second" : " Seconds"));
    look.enabled = state.playing && state.canSeek;
    return look;
}

const char* orderSymbol(const std::string& name) {
    const auto has = [&](const char* word) { return name.find(word) != std::string::npos; };
    if (has("Shuffle")) return "shuffle";
    if (has("Repeat")) return has("track") ? "repeat.1" : "repeat";
    if (has("Random")) return "dice";
    return "arrow.right";
}

const char* timeLabel(TimeShown show) {
    switch (show) {
        case TimeShown::Elapsed: return "Elapsed Time";
        case TimeShown::Remaining: return "Remaining Time";
        case TimeShown::Total: return "Length";
        case TimeShown::ElapsedTotal:
        case TimeShown::Custom: break;
    }
    return "Time";
}

// The last part of a menu path, "Playback/Order/Default".
std::string lastPart(const std::string& path) {
    const std::size_t slash = path.rfind('/');
    return slash == std::string::npos ? path : path.substr(slash + 1);
}

ItemLook notAvailable(const std::string& symbol, const std::string& label, const std::string& what) {
    ItemLook look = button(symbol, label);
    look.tooltip = "Not available: " + what;
    look.value = label;
    look.enabled = false;
    return look;
}
}

std::string titleOf(const Item& item) {
    switch (item.type) {
        case ItemType::PlayPause: return "Play/Pause";
        case ItemType::Seek: return "Seek Slider";
        case ItemType::Text: return "Text";
        case ItemType::Art: return "Cover";
        case ItemType::Space: return item.flexible ? "Flexible Space" : "Space";
        case ItemType::Divider: return "Divider";
        case ItemType::Group: return "Group";
        case ItemType::Unknown: return "Not available";
        default: return lookOf(item, {}).label;
    }
}

std::string timeFormat(const Item& item) {
    switch (item.show) {
        case TimeShown::Elapsed: return "%playback_time%";
        case TimeShown::Remaining: return "[%playback_time_remaining%]";
        case TimeShown::Total: return "[%length%]";
        case TimeShown::ElapsedTotal: return "%playback_time%[ / %length%]";
        case TimeShown::Custom: break;
    }
    return item.format;
}

double iconSize(const Item& item) {
    const double medium = item.type == ItemType::Stop ? 12 : 14;   // a square looks larger than the arrows
    switch (item.size) {
        case ItemSize::Small: return medium - 3;
        case ItemSize::Medium: break;
        case ItemSize::Large: return medium + 2;
        case ItemSize::Extra: return medium + 10;
    }
    return medium;
}

ItemLook lookOf(const Item& item, const ControlsState& state) {
    const auto textOf = [&](const std::string& format) {
        const auto found = state.texts.find(format);
        return state.headline.empty() && found != state.texts.end() ? found->second : std::string();
    };
    switch (item.type) {
        case ItemType::Previous: return button("backward.fill", "Previous");
        case ItemType::Stop: return button("stop.fill", "Stop");
        case ItemType::PlayPause:
            return button(state.showsPause() ? "pause.fill" : "play.fill", play_button::label(state.showsPause()));
        case ItemType::Next: return button("forward.fill", "Next");
        case ItemType::Random: return button("dice", "Random Track");
        case ItemType::JumpBack: return jump(item, state, "gobackward", "Back");
        case ItemType::JumpForward: return jump(item, state, "goforward", "Forward");
        case ItemType::StopAfterCurrent: {
            ItemLook look = button("stop.circle", "Stop After Current");
            look.pressed = state.stopAfterCurrent;
            return look;
        }
        case ItemType::Mute: {
            const VolumeModel volume(state.volumeShown);
            return button(speakerSymbol(volume.speaker()), volume.muteLabel());
        }
        case ItemType::Order: {
            ItemLook look = button(orderSymbol(state.order), "Playback Order");
            look.value = state.order;
            if (!state.order.empty()) look.tooltip += ": " + state.order;
            return look;
        }
        case ItemType::Volume: {
            const VolumeModel volume(state.volumeShown);
            ItemLook look = button(speakerSymbol(volume.speaker()), slider::kLabel);
            look.value = state.volumeShown.stepped ? std::to_string(state.volumeShown.value) : volume.tooltip();
            look.tooltip += ": " + look.value;
            return look;
        }
        case ItemType::Seek: return {.label = "Position", .tooltip = "Position", .enabled = state.playing && state.canSeek && state.length > 0};
        case ItemType::Time: {
            const char* label = timeLabel(item.show);
            return {.label = label, .tooltip = label, .value = textOf(timeFormat(item)), .dimmed = true};
        }
        case ItemType::Text: {
            ItemLook look{.label = "Playing Track", .value = textOf(item.top), .dimmed = state.dimsTrack()};
            if (!state.headline.empty() && item.id == state.headlineItem) look.value = state.headline;
            if (item.bottom) look.second = textOf(*item.bottom);
            look.tooltip = look.value;
            if (look.second && !look.second->empty()) look.tooltip += (look.tooltip.empty() ? "" : "\n") + *look.second;
            if (look.tooltip.empty()) look.tooltip = look.label;
            look.enabled = state.playing && state.inPlaylist;
            if (state.playing && !state.opening && !state.inPlaylist) look.tooltip += std::string("\n") + kInNoPlaylist;
            return look;
        }
        case ItemType::Art: {
            ItemLook look = button("music.note", "Show Playing Track");
            look.enabled = state.playing && state.inPlaylist;
            if (state.playing && !state.opening && !state.inPlaylist) look.tooltip = kInNoPlaylist;
            return look;
        }
        case ItemType::Selector: {
            const std::string symbol = item.symbol.empty() ? "slider.horizontal.3" : item.symbol;
            const auto found = item.source ? state.selectors.find(*item.source) : state.selectors.end();
            if (found == state.selectors.end()) {
                return notAvailable(symbol, item.name.empty() ? "Selector" : item.name, item.name.empty() ? "selector" : item.name);
            }
            const SelectorState& list = found->second;
            ItemLook look = button(symbol, item.name.empty() ? list.name : item.name);
            look.enabled = !list.values.empty();
            const bool selected = list.selected && *list.selected < list.values.size();
            look.value = selected ? list.values[*list.selected] : look.label;
            if (selected) look.tooltip += ": " + look.value;
            return look;
        }
        case ItemType::Command: {
            const std::string name = !item.label.empty() ? item.label : !item.path.empty() ? lastPart(item.path) : "Menu Command";
            const std::string symbol = item.symbol.empty() ? "command" : item.symbol;
            const auto ref = refOf(item);
            const auto found = ref ? state.commands.find(*ref) : state.commands.end();
            if (found == state.commands.end() || !found->second.available) return notAvailable(symbol, name, item.path.empty() ? name : item.path);
            ItemLook look = button(symbol, name);
            look.value = name;
            look.enabled = found->second.enabled;
            look.pressed = found->second.checked;
            return look;
        }
        case ItemType::Space:
        case ItemType::Divider:
        case ItemType::Group:
        case ItemType::Unknown: break;
    }
    return {};
}

JL_COMPONENT_END
