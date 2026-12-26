#include "playback_controls/Customize.h"
#include "common/Text.h"
#include "playback_controls/BuiltIns.h"
#include "playback_controls/ItemLook.h"
#include <algorithm>
#include <cmath>

JL_COMPONENT_BEGIN(playback_controls)

namespace {
// foobar2000's list of the playback orders, which the item Order has already.
constexpr const char* kOrderSelector = "350740EC-578D-419C-A14E-479D43239BB7";

PaletteEntry entry(Item item) {
    std::string title = titleOf(item);
    std::string symbol = item.type == ItemType::Text ? "textformat" : item.type == ItemType::Time ? "clock" : lookOf(item, {}).symbol;
    return {std::move(title), std::move(symbol), std::move(item)};
}

using ChangeItem = std::function<void(Item&, const FieldValue&)>;
template <class E> double number(E value) { return static_cast<double>(static_cast<int>(value)); }
template <class E> E choice(const FieldValue& v) { return static_cast<E>(static_cast<int>(v.number)); }

bool contains(const std::vector<Item>& items, ItemId id) { return std::ranges::find(items, id, &Item::id) != items.end(); }

std::optional<Item> selectedItem(const ArrangementEditor& editor) {
    std::optional<Item> found;
    eachItem(editor.now(), [&](const Item& i) { if (i.id == editor.selected()) found = i; });
    return found;
}

bool showsNothing(const Item& item) {
    return item.type == ItemType::Space || (item.type == ItemType::Group && std::ranges::all_of(item.children, showsNothing));
}

// An art in a block is as high as the rows.
bool hasSize(const Item& item, const Arrangement& a) {
    switch (item.type) {
        case ItemType::Volume:
        case ItemType::Seek:
        case ItemType::Time:
        case ItemType::Text:
        case ItemType::Space:
        case ItemType::Group:
        case ItemType::Unknown: return false;
        case ItemType::Art: {
            bool inBlock = false;
            for (const auto* block : {&a.lead, &a.trail}) {
                inBlock = inBlock || contains(*block, item.id);
                for (const Item& i : *block) inBlock = inBlock || contains(i.children, item.id);
            }
            return !inBlock;
        }
        default: return true;
    }
}
}

std::vector<PaletteSection> palette(const std::vector<std::pair<Uuid, std::string>>& selectors) {
    const auto entries = [](std::initializer_list<ItemType> types) {
        std::vector<PaletteEntry> all;
        for (const ItemType type : types) all.push_back(entry(Item(type)));
        return all;
    };
    using enum ItemType;
    Item text(Text), wide(Space);
    text.top = "%artist% - %title%";
    wide.flexible = true;
    std::vector<PaletteSection> all = {
        {"Playback", entries({Previous, Stop, PlayPause, Next, Random, JumpBack, JumpForward, StopAfterCurrent})},
        {"Position", entries({Seek, Time})},
        {"Volume", entries({Volume, Mute})},
        {"Track", {entry(std::move(text)), entry(Item(Art))}},
        {"Modes", entries({Order})},
        {"Layout", {entry(Item(Space)), entry(std::move(wide)), entry(Item(Divider)),
                    {.title = "New Row", .does = PaletteEntry::Does::AddRow}}},
        {"Menus", {{.title = kPickCommand, .symbol = "command", .does = PaletteEntry::Does::PickCommand}}},
    };
    for (const auto& [id, name] : selectors) {
        if (id == Uuid::parse(kOrderSelector)) continue;
        Item selector(Selector);
        selector.source = id;
        selector.name = name;
        all[4].entries.push_back(entry(std::move(selector)));
    }
    return all;
}

std::string textOf(const Item& item) {
    Arrangement a;
    a.rows.push_back({.zones = {{{item}}}});
    return writeArrangement(a);
}
std::optional<Item> itemOf(std::string_view text) {
    const Result<Arrangement> read = readArrangement(text);
    if (!read || read.value().rows[0].zones[0].empty()) return std::nullopt;
    return read.value().rows[0].zones[0].front();
}

std::string inspectorTitle(const ArrangementEditor& editor) {
    const auto item = selectedItem(editor);
    return item ? titleOf(*item) : "All Controls";
}

bool isGroupSelected(const ArrangementEditor& editor) {
    const auto item = selectedItem(editor);
    return item && item->type == ItemType::Group;
}

std::vector<Field> inspector(const ArrangementEditor& editor) {
    using Kind = Field::Kind;
    std::vector<Field> fields;
    const auto selected = selectedItem(editor);
    if (!selected) {
        constexpr double kSpacings[] = {4, 6, 10};
        const double now = editor.now().spacing;
        Field spacing{.kind = Kind::Choice, .label = "Spacing", .choices = {"Tight", "Normal", "Wide"}};
        const auto known = std::ranges::find(kSpacings, now);
        spacing.value.number = static_cast<double>(known - std::begin(kSpacings));
        if (known == std::end(kSpacings)) spacing.choices.push_back("Other");   // which stays if it is chosen
        spacing.set = [kSpacings](ArrangementEditor& e, const FieldValue& v) {
            const auto index = static_cast<std::size_t>(v.number);
            return e.change([&](Arrangement& a) { if (index < std::size(kSpacings)) a.spacing = kSpacings[index]; });
        };
        fields.push_back(std::move(spacing));
        fields.push_back({.kind = Kind::Toggle, .label = "Margins", .value = {number(editor.now().margins)},
                          .set = [](ArrangementEditor& e, const FieldValue& v) { return e.change([&](Arrangement& a) { a.margins = v.number != 0; }); }});
        return fields;
    }

    const Item& item = *selected;
    const auto add = [&](Field field, ChangeItem how) {
        field.set = [id = item.id, how = std::move(how)](ArrangementEditor& e, const FieldValue& v) {
            return e.change(id, [&](Item& i) { how(i, v); });
        };
        fields.push_back(std::move(field));
    };
    if (hasSize(item, editor.now())) {
        add({.kind = Kind::Choice, .label = "Size", .value = {number(item.size)}, .choices = {"Small", "Medium", "Large", "Extra Large"}},
            [](Item& i, const FieldValue& v) { i.size = choice<ItemSize>(v); });
    }
    if (item.type != ItemType::Space && item.type != ItemType::Unknown) {
        add({.kind = Kind::Choice, .label = "When space is tight", .value = {number(item.keep)},
             .choices = {"Hide first", "Normal", "Hide late", "Always show"}},
            [](Item& i, const FieldValue& v) { i.keep = choice<Keep>(v); });
    }
    const auto addWidth = [&](double low, double high) {
        add({.kind = Kind::Number, .label = "Width", .value = {item.width}, .low = low, .high = high},
            [=](Item& i, const FieldValue& v) { i.width = std::round(std::clamp(v.number, low, high)); });
    };
    switch (item.type) {
        case ItemType::PlayPause:
            add({.kind = Kind::Toggle, .label = "Filled circle", .value = {number(item.disc)}},
                [](Item& i, const FieldValue& v) { i.disc = v.number != 0; });
            break;
        case ItemType::JumpBack:
        case ItemType::JumpForward:
            add({.kind = Kind::Number, .label = "Seconds", .value = {number(item.seconds)}, .low = 1, .high = 600},
                [](Item& i, const FieldValue& v) { i.seconds = static_cast<int>(std::lround(std::clamp(v.number, 1.0, 600.0))); });
            break;
        case ItemType::Volume: addWidth(60, 400); break;
        case ItemType::Space:
            if (!item.flexible) addWidth(2, 200);
            break;
        case ItemType::Time:
            add({.kind = Kind::Choice, .label = "Show", .value = {number(item.show)},
                 .choices = {"Elapsed", "Remaining", "Total", "Elapsed and total", "Custom"}},
                [](Item& i, const FieldValue& v) {
                    const auto show = choice<TimeShown>(v);
                    if (show == TimeShown::Custom && i.format.empty()) i.format = timeFormat(i);   // to start from
                    i.show = show;
                });
            if (item.show == TimeShown::Custom) {
                add({.kind = Kind::Format, .label = "Format", .value = {.text = item.format}},
                    [](Item& i, const FieldValue& v) { i.format = v.text; });
            }
            break;
        case ItemType::Text:
            add({.kind = Kind::Format, .label = "First row", .value = {.text = item.top}},
                [](Item& i, const FieldValue& v) { i.top = v.text; });
            add({.kind = Kind::Format, .label = "Second row", .value = {.text = item.bottom.value_or("")}},
                [](Item& i, const FieldValue& v) { i.bottom = v.text.empty() ? std::nullopt : std::optional(v.text); });
            break;
        case ItemType::Selector:
        case ItemType::Command: {
            const bool isCommand = item.type == ItemType::Command;
            Item plain = item;
            plain.symbol.clear();
            add({.kind = Kind::Symbol, .label = "Symbol", .value = {.text = item.symbol}, .usual = lookOf(plain, {}).symbol},
                [](Item& i, const FieldValue& v) { i.symbol = text::trim(v.text); });
            add({.kind = Kind::Text, .label = "Label", .value = {.text = isCommand ? item.label : item.name}},
                [=](Item& i, const FieldValue& v) { (isCommand ? i.label : i.name) = text::trim(v.text); });
            add({.kind = Kind::Choice, .label = "Icon and text", .value = {number(item.face)}, .choices = {"Icon", "Text", "Both"}},
                [](Item& i, const FieldValue& v) { i.face = choice<Face>(v); });
            if (isCommand && item.context) {
                add({.kind = Kind::Choice, .label = "Use on", .value = {number(item.selection)}, .choices = {"Playing track", "Selected tracks"}},
                    [](Item& i, const FieldValue& v) { i.selection = v.number != 0; });
            }
            break;
        }
        case ItemType::Group:
            add({.kind = Kind::Toggle, .label = "Background", .value = {number(item.background)}},
                [](Item& i, const FieldValue& v) { i.background = v.number != 0; });
            break;
        default: break;
    }
    return fields;
}

std::optional<std::size_t> emptyRow(const Arrangement& a) {
    if (a.rows.size() < 2) return std::nullopt;
    for (std::size_t r = a.rows.size(); r-- > 0;) {
        if (std::ranges::all_of(a.rows[r].zones, [](const auto& zone) { return std::ranges::all_of(zone, showsNothing); })) return r;
    }
    return std::nullopt;
}

std::span<const char* const> symbols() {
    static constexpr const char* kAll[] = {
        "play.fill", "pause.fill", "stop.fill", "playpause.fill", "backward.end.fill", "forward.end.fill", "shuffle", "repeat",
        "repeat.1", "infinity", "gobackward", "goforward", "arrow.clockwise", "arrow.uturn.backward", "speaker.wave.2.fill", "speaker.slash.fill",
        "hifispeaker", "headphones", "airplayaudio", "slider.horizontal.3", "slider.vertical.3", "waveform", "music.note", "music.note.list",
        "music.mic", "guitars", "pianokeys", "opticaldisc", "text.badge.plus", "list.bullet", "star", "heart",
        "hand.thumbsup", "hand.thumbsdown", "bookmark", "flag", "plus", "minus", "checkmark", "xmark",
        "pencil", "trash", "magnifyingglass", "info.circle", "folder", "doc", "doc.on.doc", "square.and.arrow.up",
        "link", "tag", "photo", "gearshape", "command", "keyboard", "terminal", "clock",
        "moon", "bolt", "eye", "globe", "power", "dice", "macwindow", "sidebar.left"};
    return kAll;
}

std::string detailOf(const CommandEntry& entry) {
    const std::string menu = entry.ref.context ? "Context menu" : "Main menu";
    return entry.description.empty() ? menu : menu + ": " + entry.description;
}

std::string sharedNote(const Arrangement& a) {
    return builtIn(a.id) ? "The first change makes a copy." : "Changes every panel that uses \"" + a.name + "\".";
}

NotShown notShown(const Arrangement& a, const Solved& solved) {
    NotShown all;
    eachItem(a, [&](const Item& i) {
        if (i.type == ItemType::Unknown) {
            const std::string type = i.rest.stringOr("type");
            all.unknown.push_back({i.id, type.empty() ? "Unknown" : type});
        } else if (std::ranges::count(solved.overflow, i.id) + std::ranges::count(solved.hidden, i.id) > 0) {
            all.noRoom.push_back({i.id, titleOf(i)});
        } else if (i.type == ItemType::Space && std::ranges::find(solved.items, i.id, &Placed::id) == solved.items.end()) {
            all.spaces.push_back({i.id, titleOf(i)});
        }
    });
    return all;
}

JL_COMPONENT_END
