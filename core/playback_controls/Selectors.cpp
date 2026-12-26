#include "playback_controls/Selectors.h"

JL_COMPONENT_BEGIN(playback_controls)

bool isCommand(const SelectorState& state, std::size_t index) {
    return index + 1 == state.values.size() && index != state.selected && state.values[index] == "Configure...";
}

std::string selectorName(std::string_view longName, std::string_view shortName) {
    if (longName.empty()) return std::string(shortName);
    for (const std::string_view end : {" Switcher", " Selector"}) {
        if (longName.size() > end.size() && longName.ends_with(end)) longName.remove_suffix(end.size());
    }
    return std::string(longName);
}

JL_COMPONENT_END
