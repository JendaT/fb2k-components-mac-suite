#pragma once
#include "common/Base.h"

JL_COMPONENT_BEGIN(playback_controls)

// The classic view's items. The numbers are those in the saved button_order.
enum class Button { Previous = 0, Stop = 1, PlayPause = 2, Next = 3, Volume = 4, TrackInfo = 5 };
constexpr std::int64_t kButtonCount = 6;

// Which items the classic view shows, from left to right.
class ButtonOrder {
public:
    explicit ButtonOrder(bool compact);                        // all six in the order of their numbers

    // The saved order. Numbers that are no button are kept but not shown, and one that comes twice shows at its last
    // place.
    void set(std::vector<std::int64_t> saved);
    // Drops the item shown at `from` before the one at `to`; `to` is limited to the places there are. The place where
    // it ends up, or nothing if there is no item at `from`.
    std::optional<std::size_t> move(std::int64_t from, std::int64_t to);

    const std::vector<Button>& shown() const { return shown_; }   // compact: without Stop and the track info
    // As it was set. After a move only what is shown: from the compact view, Stop and the track info are lost.
    const std::vector<std::int64_t>& saved() const { return saved_; }

private:
    bool compact_;
    std::vector<std::int64_t> saved_;
    std::vector<Button> shown_;
};

JL_COMPONENT_END
