#pragma once
#include "common/Codec.h"
#include "common/Json.h"

// What a panel shows and where: one to three rows, each with a left, a centre and a right zone of items, and a block of
// items at either end that spans all rows. Kept as JSON.
JL_COMPONENT_BEGIN(playback_controls)

enum class ItemType { Previous, Stop, PlayPause, Next, Random, JumpBack, JumpForward, StopAfterCurrent, Mute, Volume,
                      Seek, Time, Text, Art, Order, Selector, Command, Space, Divider, Group, Unknown };
enum class ItemSize { Small, Medium, Large, Extra };
enum class Keep { Low, Normal, High, Always };                 // who stays longer when space is tight
enum class Zone { Left, Centre, Right, Lead, Trail };          // the last two span all rows
enum class TimeShown { Elapsed, Remaining, Total, ElapsedTotal, Custom };
enum class Face { Icon, Text, Both };

using ItemId = std::uint32_t;                                  // in memory only; keeps a selection through edits

constexpr double points(ItemSize size) {
    return size == ItemSize::Small ? 20 : size == ItemSize::Medium ? 28 : size == ItemSize::Large ? 32 : 48;
}
Keep defaultKeep(ItemType type);

struct Item {
    explicit Item(ItemType type = ItemType::Unknown);          // with the type's defaults

    ItemId id = 0;
    ItemType type;
    ItemSize size = ItemSize::Medium;
    Keep keep;
    bool disc = false;                                         // PlayPause: on a filled circle
    int seconds = 10;                                          // JumpBack, JumpForward
    double width;                                              // Volume, Space
    bool flexible = false;                                     // Space
    TimeShown show = TimeShown::ElapsedTotal;                  // Time
    std::string format;                                        // Time, if Custom. Title formatting, as the next two
    std::string top;                                           // Text
    std::optional<std::string> bottom;                         // Text: nothing for a single row
    std::optional<Uuid> source;                                // Selector
    std::string name;                                          // Selector
    std::optional<Uuid> command, sub;                          // Command
    std::string path, label;                                   // Command
    bool context = false;                                      // Command: of the context menu
    bool selection = false;                                    // Command: for the selected tracks, not the playing one
    std::string symbol;                                        // Selector, Command
    Face face;                                                 // Selector, Command
    bool background = false;                                   // Group
    std::vector<Item> children;                                // Group. None of them is a group
    // What this version doesn't know or can't use, written back unless a field of that name is written. All there is of an
    // unknown item.
    Json rest;
};
struct Row {
    std::array<std::vector<Item>, 3> zones;                    // by Zone
    Json rest;
};
struct Arrangement {
    std::string id, name;
    double spacing = 6;                                        // between items
    double rowGap = 4;
    bool margins = false;                                      // around the whole
    std::vector<Row> rows;
    std::vector<Item> lead, trail;
    Json rest;
};

// Each item, a group before those in it: the block on the left, the rows, the block on the right.
template <class F> void eachItem(const std::vector<Item>& items, F& f) {
    for (const Item& i : items) {
        f(i);
        eachItem(i.children, f);
    }
}
template <class F> void eachItem(const Arrangement& a, F f) {
    eachItem(a.lead, f);
    for (const Row& row : a.rows) {
        for (const auto& zone : row.zones) eachItem(zone, f);
    }
    eachItem(a.trail, f);
}

constexpr std::size_t kMaxRows = 3, kMaxItems = 64, kMaxTextBytes = 64 * 1024;

// The items get ids from 1 on, in the order of blocks and rows. Numbers out of range are limited. An error if it is no
// arrangement, breaks a limit (TooLarge) or was made by a newer version: then the text has to be left as it is.
Result<Arrangement> readArrangement(std::string_view json);
std::string writeArrangement(const Arrangement& a);
bool sameContent(const Arrangement& a, const Arrangement& b);   // without id and name, and the items' ids

JL_COMPONENT_END
