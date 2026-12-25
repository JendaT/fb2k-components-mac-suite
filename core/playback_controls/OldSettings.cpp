#include "playback_controls/OldSettings.h"
#include "common/Numbers.h"
#include "playback_controls/BuiltIns.h"
#include <algorithm>

JL_COMPONENT_BEGIN(playback_controls)

namespace {
// By the numbers in the saved button_order.
constexpr ItemType kButtons[] = {ItemType::Previous, ItemType::Stop, ItemType::PlayPause, ItemType::Next, ItemType::Volume, ItemType::Text};

// Numbers that are no button are left out, and one that comes twice counts at its last place. A fraction counts as its
// whole part, true as 1, and text by the number it begins with. Anything else makes the whole the usual order.
std::vector<ItemType> orderFrom(std::string_view json) {
    const std::vector<ItemType> usual(std::begin(kButtons), std::end(kButtons));
    const Result<Json> parsed = parseJson(json);
    const Json::Array* list = parsed ? parsed.value().asArray() : nullptr;
    if (!list) return usual;
    std::vector<ItemType> order;
    for (const Json& each : *list) {
        const std::string* text = each.asString();
        const std::optional<std::int64_t> number = text ? num::leadingInt(*text) : each.numberAsInt();
        if (!number) return usual;
        if (*number < 0 || *number >= std::ssize(kButtons)) continue;
        const ItemType type = kButtons[*number];
        std::erase(order, type);
        order.push_back(type);
    }
    return order;
}

void setTexts(std::vector<Item>& items, const OldSettings& old) {
    for (Item& i : items) {
        if (i.type == ItemType::Time) i.format = old.bottomRow;
        if (i.type != ItemType::Text) continue;
        i.top = old.topRow;
        if (i.bottom) i.bottom = old.bottomRow;
    }
}
}

std::optional<OldSettings> readOldSettings(SettingsStore& store, const std::optional<std::string>& instance) {
    const std::string prefix = "foo_playback_controls." + (instance ? *instance + "." : std::string());
    for (const char* key : {"button_order", "display_mode", "top_row_format", "bottom_row_format"}) {
        if (store.presence(prefix + key) == SettingsStore::Presence::Unreadable) return std::nullopt;
    }
    OldSettings old;
    old.buttonOrder = store.getString(prefix + "button_order", old.buttonOrder);
    old.displayMode = store.getInt(prefix + "display_mode", old.displayMode);
    old.topRow = store.getString(prefix + "top_row_format", old.topRow);
    old.bottomRow = store.getString(prefix + "bottom_row_format", old.bottomRow);
    return old;
}

Arrangement importedFrom(const OldSettings& old, HostSlot slot) {
    const bool stacked = slot == HostSlot::Bar || slot == HostSlot::Top;
    const bool compact = !stacked && static_cast<std::uint32_t>(old.displayMode) == 1;
    Arrangement a = compact ? *builtIn(kCompactId) : defaultFor(slot);
    a.id.clear();
    a.name.clear();
    if (!stacked) {
        std::vector<ItemType> order = orderFrom(old.buttonOrder);
        for (const ItemType type : {ItemType::Stop, ItemType::Text}) {
            if (compact) std::erase(order, type);
            else if (std::find(order.begin(), order.end(), type) == order.end()) order.push_back(type);
        }
        std::vector<Item>& items = a.rows.front().zones.front();
        std::vector<Item> arranged;
        for (const ItemType type : order) {
            const auto item = std::find_if(items.begin(), items.end(), [&](const Item& i) { return i.type == type; });
            if (item != items.end()) arranged.push_back(*item);
        }
        items = std::move(arranged);
    }
    for (Row& row : a.rows) {
        for (std::vector<Item>& zone : row.zones) setTexts(zone, old);
    }
    return a;
}

JL_COMPONENT_END
