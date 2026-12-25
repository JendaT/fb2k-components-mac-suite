#pragma once
#include "playback_controls/Arrangement.h"
#include "playback_controls/ControlsState.h"

JL_COMPONENT_BEGIN(playback_controls)

// What an item shows. Spaces, dividers and groups are only drawn and have neither label nor tooltip.
struct ItemLook {
    std::string symbol;                                        // SF Symbols. Empty for what is no button
    std::string label;                                         // read out, and the title in the "..." menu
    std::string tooltip;
    bool enabled = true;
    std::optional<bool> pressed;                               // nothing if the item can't be on
    std::string value;                                         // Text: the upper row. Time, Volume: as text. Selector, Command: beside the symbol
    std::optional<std::string> second;                         // Text: the lower row
    bool dimmed = false;                                       // in the secondary colour
    bool operator==(const ItemLook&) const = default;
};
ItemLook lookOf(const Item& item, const ControlsState& state);

std::string titleOf(const Item& item);                         // of any item, whatever the player does, for the editor
std::string timeFormat(const Item& item);                      // the title format that a Time shows
double iconSize(const Item& item);                             // of the symbol, in points. Not for a disc

constexpr const char* kMoreSymbol = "ellipsis";                // the button for what has no room
constexpr const char* kMoreLabel = "More Controls";

JL_COMPONENT_END
