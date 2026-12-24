#include "playback_controls/ButtonOrder.h"
#include <algorithm>

JL_COMPONENT_BEGIN(playback_controls)

ButtonOrder::ButtonOrder(bool compact) : compact_(compact) { set({0, 1, 2, 3, 4, 5}); }

void ButtonOrder::set(std::vector<std::int64_t> saved) {
    saved_ = std::move(saved);
    shown_.clear();
    for (const std::int64_t number : saved_) {
        if (number < 0 || number >= kButtonCount) continue;
        const Button button = static_cast<Button>(number);
        if (compact_ && (button == Button::Stop || button == Button::TrackInfo)) continue;
        std::erase(shown_, button);
        shown_.push_back(button);
    }
}

std::optional<std::size_t> ButtonOrder::move(std::int64_t from, std::int64_t to) {
    const std::int64_t count = static_cast<std::int64_t>(shown_.size());
    if (from < 0 || from >= count) return std::nullopt;
    std::int64_t place = std::clamp<std::int64_t>(to, 0, count);
    if (place > from) place--;                                 // the item itself is no longer before it

    const Button button = shown_[static_cast<std::size_t>(from)];
    shown_.erase(shown_.begin() + static_cast<std::ptrdiff_t>(from));
    shown_.insert(shown_.begin() + static_cast<std::ptrdiff_t>(place), button);
    saved_.clear();
    for (const Button b : shown_) saved_.push_back(static_cast<std::int64_t>(b));
    return static_cast<std::size_t>(place);
}

JL_COMPONENT_END
