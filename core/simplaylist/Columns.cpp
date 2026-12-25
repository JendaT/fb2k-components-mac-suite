//
//  Columns.cpp
//  foo_simplaylist_mac
//
//  See Columns.h.
//

#include "Columns.h"

#include "ConfigDefaults.h"
#include "StoredJson.h"
#include "TagEditRules.h"
#include "common/Text.h"

#include <algorithm>
#include <cmath>

JL_COMPONENT_BEGIN(simplaylist)
namespace columns {
namespace {

const char *const kQueuePositionPattern = "__queue_position__";

// Duration's in Rows, wherever it's added from: nothing for a track with no length, where %length% would be "?".
const char *const kRowsDurationPattern = "[%length%]";

const char *const kRowsAlwaysShown[] = {"builtin.playing", "builtin.title", "builtin.artist"};

// What this build writes at the root of a column document as "schema". 1.6.x wrote none, and ignores the field. The gate for
// any later migration of these documents (p8-design 2.2): a 1.6.x save drops it, along with the ids.
const std::int64_t kSchema = 1;

const double kDefaultWidth = 100;
const double kWidestStored = 10000;

struct Look {
    const char *id;
    Presentation presentation;
    const char *shortHeading;
};
const Look kLooks[] = {
    {"builtin.title", Presentation::Title, nullptr},
    {"builtin.title_track_artist", Presentation::Title, nullptr},
    {"builtin.artist", Presentation::Credit, nullptr},
    {"builtin.album", Presentation::Credit, nullptr},
    {"builtin.artist_album", Presentation::Credit, nullptr},
    {"builtin.genre", Presentation::Credit, nullptr},
    {"builtin.duration", Presentation::Duration, "Time"},
    {"builtin.samplerate", Presentation::SampleRate, "Rate"},
    {"builtin.key", Presentation::MusicalKey, nullptr},
    {"builtin.codec", Presentation::Metadata, "Fmt"},
    {"builtin.bitrate", Presentation::Number, "kbps"},
    {"builtin.list_index", Presentation::Number, "Index"},
    {"builtin.tracknumber", Presentation::Number, nullptr},
    {"builtin.date", Presentation::Number, nullptr},
    {"builtin.bpm", Presentation::Number, nullptr},
    {"builtin.filesize", Presentation::Number, nullptr},
    {"builtin.queue_position", Presentation::Default, "Q"},
};

bool startsWith(std::string_view text, std::string_view start) { return text.substr(0, start.size()) == start; }

double usableWidth(double width) { return std::isfinite(width) && width > 0 ? width : kDefaultWidth; }

std::optional<std::size_t> indexOfObject(const Columns &columns, const ColumnPtr &column) {
    const auto at = std::find(columns.begin(), columns.end(), column);
    return at == columns.end() ? std::nullopt : std::optional<std::size_t>((std::size_t)(at - columns.begin()));
}

// The columns with fix's change made to copies of those it's for. Nothing if it was for none.
template <class Needs>
std::optional<Columns> withPattern(const Columns &columns, Needs needs, const char *pattern) {
    bool changed = false;
    Columns out;
    out.reserve(columns.size());
    for (const ColumnPtr &column : columns) {
        out.push_back(column);
        if (!needs(*column)) continue;
        out.back() = copied(column);
        out.back()->setPattern(pattern);
        changed = true;
    }
    return changed ? std::optional<Columns>(std::move(out)) : std::nullopt;
}

const std::string *textAt(const Json &object, std::string_view key) {
    const Json *value = object.find(key);
    return value ? value->asString() : nullptr;
}

}  // namespace

Column::Column(std::string columnName, std::string pattern, double columnWidth, Alignment columnAlignment, bool stretches)
    : name(std::move(columnName)), width(columnWidth), alignment(columnAlignment), stretch(stretches) {
    setPattern(std::move(pattern));
}

void Column::setId(std::string id) {
    m_id = std::move(id);
    m_presentation = Presentation::Default;
    m_shortHeading = nullptr;
    for (const Look &look : kLooks) {
        if (m_id != look.id) continue;
        m_presentation = look.presentation;
        m_shortHeading = look.shortHeading;
    }
}

bool Column::hasOwnId() const { return !m_id.empty() && !startsWith(m_id, kLegacyPrefix); }

void Column::setPattern(std::string pattern) {
    m_pattern = std::move(pattern);
    m_kind = m_pattern == kQueuePositionPattern ? Kind::QueuePosition : Kind::TitleFormat;
}

std::optional<std::string> Column::displayValue(std::string_view value) const {
    switch (m_presentation) {
        case Presentation::Number:
        case Presentation::Duration:
        case Presentation::MusicalKey:
            return value == "?" ? std::optional<std::string>("\xE2\x80\x93") : std::nullopt;
        case Presentation::SampleRate: {
            // Shift the decimal point without rounding. Leave unusual values and any following bit depth intact.
            const std::string_view unit = " Hz";
            const std::size_t digits = value.find(unit);
            if (digits == std::string_view::npos || digits < 4 || digits > 7) return std::nullopt;
            if (value.find_first_not_of("0123456789") != digits) return std::nullopt;
            const std::size_t split = digits - 3;
            std::size_t end = digits;
            while (end > split && value[end - 1] == '0') --end;
            std::string khz(value.substr(0, split));
            if (end > split) khz += "." + std::string(value.substr(split, end - split));
            return khz + " kHz" + std::string(value.substr(digits + unit.size()));
        }
        default: return std::nullopt;
    }
}

std::optional<std::string> Column::rowsDisplayValue(std::string_view value) const {
    if (value == "?" && startsWith(m_id, kBuiltinPrefix)) return std::string();
    return displayValue(value);
}

ColumnPtr copied(const ColumnPtr &column) { return std::make_shared<Column>(*column); }

Alignment alignmentFromText(std::string_view text) {
    const std::string lower = text::lower(text);
    return lower == "center" ? Alignment::Center : lower == "right" ? Alignment::Right : Alignment::Left;
}

const char *alignmentText(Alignment alignment) {
    switch (alignment) {
        case Alignment::Center: return "center";
        case Alignment::Right: return "right";
        case Alignment::Left: break;
    }
    return "left";
}

Columns templates() {
    struct BuiltIn {
        const char *key, *name, *pattern;
        double width;
        Alignment alignment;
        bool stretch;
    };
    // In the order of the default playlist's UI. The keys are explicit, and stored in people's config: a display name can
    // change, and a key can't. Play Count, First Played, Last Played, Date Added and Rating are foobar2000's own provider's.
    static const BuiltIn kBuiltIns[] = {
        {"tracknumber", "#", "%tracknumber%", 32, Alignment::Right, false},
        {"list_index", "Item index", "%list_index%", 50, Alignment::Right, false},
        {"artist", "Artist", "%artist%", 150, Alignment::Left, true},
        {"album", "Album", "%album%", 150, Alignment::Left, true},
        {"artist_album", "Artist/album", "$if2(%album artist%,%artist%)[ / %album%]", 200, Alignment::Left, true},
        {"title", "Title", "%title%", 250, Alignment::Left, true},
        {"title_track_artist", "Title / track artist", "%title%[ / %track artist%]", 250, Alignment::Left, true},
        {"date", "Date", "%date%", 60, Alignment::Left, false},
        {"genre", "Genre", "%genre%", 120, Alignment::Left, true},
        {"duration", "Duration", "%length%", 50, Alignment::Right, false},
        {"codec", "Codec", "%codec%", 60, Alignment::Left, false},
        {"bitrate", "Bitrate", "%bitrate%", 60, Alignment::Right, false},
        {"samplerate", "Sample Rate", "[%samplerate% Hz][, %__bitspersample%-bit]", 100, Alignment::Left, false},
        {"bpm", "BPM", "%BPM%", 50, Alignment::Right, false},
        {"key", "Key", TagEdit::kKeyPattern, 50, Alignment::Left, false},
        {"queue_position", "Queue #", kQueuePositionPattern, 40, Alignment::Center, false},
        {"playing", "Playing", "", 24, Alignment::Center, false},
        {"filename", "File name", "%filename%", 200, Alignment::Left, true},
        {"filename_ext", "File extension", "%filename_ext%", 50, Alignment::Left, false},
        {"path", "File path", "%path%", 300, Alignment::Left, true},
        {"filesize", "File size", "%filesize%", 60, Alignment::Right, false},
    };
    Columns out;
    for (const BuiltIn &each : kBuiltIns) {
        out.push_back(std::make_shared<Column>(each.name, each.pattern, each.width, each.alignment, each.stretch));
        out.back()->setId(std::string(kBuiltinPrefix) + each.key);
    }
    return out;
}

Columns defaultListColumns() { return parse(simplaylist_config::getDefaultColumnsJSON()).columns.value_or(Columns()); }

Columns defaultRowsColumns() {
    for (const ColumnPtr &column : templates()) {
        if (column->presentation() != Presentation::Duration) continue;
        column->setPattern(kRowsDurationPattern);
        return {column};
    }
    return {};
}

bool showsQueuePosition(const Columns &columns) {
    return std::any_of(columns.begin(), columns.end(), [](const ColumnPtr &column) { return column->kind() == Kind::QueuePosition; });
}

bool rowsSizesToText(const Columns &columns) {
    return columns.size() == 1 && columns[0]->presentation() == Presentation::Duration;
}

bool rowsAlwaysShows(const Column &column) {
    return std::any_of(std::begin(kRowsAlwaysShown), std::end(kRowsAlwaysShown), [&](const char *id) { return column.id() == id; });
}

Columns rowsAlwaysShownColumns() {
    Columns out;
    const Columns all = templates();
    for (const char *id : kRowsAlwaysShown) {
        for (const ColumnPtr &column : all) {
            if (column->id() == id) out.push_back(column);
        }
    }
    return out;
}

Columns shown(const Columns &layout) {
    Columns out;
    for (const ColumnPtr &column : layout) {
        if (!column->hidden) out.push_back(column);
    }
    return out;
}

std::optional<Columns> moving(const Columns &layout, const ColumnPtr &moved, const ColumnPtr &before) {
    if (before == moved || !indexOfObject(layout, moved)) return std::nullopt;
    Columns out = layout;
    out.erase(std::remove(out.begin(), out.end(), moved), out.end());
    const std::optional<std::size_t> at = before ? indexOfObject(out, before) : std::nullopt;
    out.insert(out.begin() + (std::ptrdiff_t)at.value_or(out.size()), moved);
    return out;
}

Columns chooserItems(Set set, const Columns &components, const Columns &custom) {
    Columns items;
    for (const ColumnPtr &item : templates()) {
        if (set == Set::Rows) {
            if (rowsAlwaysShows(*item)) continue;
            if (item->presentation() == Presentation::Duration) item->setPattern(kRowsDurationPattern);
        }
        items.push_back(item);
    }
    items.insert(items.end(), components.begin(), components.end());
    items.insert(items.end(), custom.begin(), custom.end());
    return items;
}

std::optional<std::size_t> indexForChooserItem(const ColumnPtr &item, const Columns &columns, const Columns &items) {
    if (item->hasOwnId()) {
        for (std::size_t i = 0; i < columns.size(); i++) {
            if (!columns[i]->hidden && columns[i]->id() == item->id()) return i;
        }
    }

    const auto first = std::find_if(items.begin(), items.end(), [&](const ColumnPtr &other) { return other->name == item->name; });
    if (first != items.end() && *first != item) return std::nullopt;
    for (std::size_t i = 0; i < columns.size(); i++) {
        const Column &column = *columns[i];
        if (!column.hidden && (!column.hasOwnId() || !item->hasOwnId()) && column.name == item->name) return i;
    }
    return std::nullopt;
}

bool canToggle(const ColumnPtr &item, const Columns &columns, const Columns &items) {
    return !indexForChooserItem(item, columns, items) || shown(columns).size() > 1;
}

std::optional<Columns> toggling(const Columns &layout, const ColumnPtr &item, const Columns &items, Set set) {
    const Columns visible = shown(layout);
    std::optional<std::size_t> at = indexOfObject(visible, item);
    if (!at) at = indexForChooserItem(item, visible, items);

    Columns changed = layout;
    if (!at) {
        const ColumnPtr added = copied(item);
        added->stored = Json();
        changed.push_back(added);
        return changed;
    }
    if (set == Set::List && visible.size() == 1) return std::nullopt;
    changed.erase(std::remove(changed.begin(), changed.end(), visible[*at]), changed.end());
    return changed;
}

std::optional<std::size_t> indexOf(const Column &column, const Columns &columns) {
    const bool byId = column.hasOwnId();
    std::optional<std::size_t> givenAnId;
    for (std::size_t i = 0; i < columns.size(); i++) {
        if (byId) {
            if (columns[i]->id() == column.id()) return i;
            continue;
        }
        if (columns[i]->name != column.name || columns[i]->pattern() != column.pattern()) continue;
        if (!columns[i]->hasOwnId()) return i;
        if (!givenAnId) givenAnId = i;
    }
    return givenAnId;
}

std::optional<Columns> withoutLegacyPlayingPattern(const Columns &columns) {
    return withPattern(
        columns, [](const Column &column) { return column.name == "Playing" && column.pattern() == "$if(%isplaying%,>,)"; }, "");
}

std::optional<Columns> withTodaysKeyPattern(const Columns &columns) {
    return withPattern(
        columns,
        [](const Column &column) {
            return (column.hasOwnId() ? column.id() == "builtin.key" : column.name == "Key") && column.pattern() == "%INITIALKEY%";
        },
        TagEdit::kKeyPattern);
}

Parsed parse(std::string_view json) {
    Parsed parsed;
    const Result<Json> root = parseJson(json);
    const Json *entries = root ? root.value().find("columns") : nullptr;
    if (!entries || !entries->asArray()) return parsed;

    Columns columns;
    for (const Json &entry : *entries->asArray()) {
        // Corrupted config can put any type in these slots.
        const std::string *name = textAt(entry, "name");
        const std::string *pattern = textAt(entry, "pattern");
        if (!name || !pattern) {
            parsed.skipped++;
            continue;
        }
        const Json *width = entry.find("width");
        const Json *stretch = entry.find("auto_resize");
        const std::string *alignment = textAt(entry, "alignment");
        // A stored width may be infinite or not positive, which would flow into the drawing's math and hit-testing. No higher
        // floor: stock columns legitimately persist widths of 24.
        const double stored = usableWidth(width ? width->numberAsDouble().value_or(kDefaultWidth) : kDefaultWidth);
        const ColumnPtr column =
            std::make_shared<Column>(*name, *pattern, std::min(kWidestStored, stored),
                                     alignment ? alignmentFromText(*alignment) : Alignment::Left,
                                     stretch && stretch->numberAsDouble().value_or(0) != 0);
        if (const std::string *id = textAt(entry, "id")) column->setId(*id);
        column->stored = entry;
        columns.push_back(column);
    }
    // Entries and none usable is corrupt, not empty.
    if (!columns.empty() || parsed.skipped == 0) parsed.columns = std::move(columns);
    return parsed;
}

std::string write(const Columns &columns, std::string_view storedJson) {
    Json::Array entries;
    entries.reserve(columns.size());
    for (const ColumnPtr &column : columns) {
        // What 1.6.x reads, plus id, over whatever else the stored entry had. Array order is the order, and hidden and kind
        // are worked out at load: neither is stored.
        Json entry = overStored(&column->stored, {
            {"name", Json::string(column->name)},
            {"pattern", Json::string(column->pattern())},
            {"width", Json::number(usableWidth(column->width))},
            {"alignment", Json::string(alignmentText(column->alignment))},
        });
        // The optional two win as well: a stored value of either can't outlive the column's own.
        if (!column->id().empty()) entry.set("id", Json::string(column->id()));
        else entry.erase("id");
        if (column->stretch) entry.set("auto_resize", Json::boolean(true));
        else entry.erase("auto_resize");
        entries.push_back(std::move(entry));
    }

    const Result<Json> stored = parseJson(storedJson);
    const Json *storedRoot = stored ? &stored.value() : nullptr;
    const Json *storedSchema = storedRoot ? storedRoot->find("schema") : nullptr;
    JsonWriteOptions options;
    options.pretty = true;
    options.keys = JsonWriteOptions::Keys::Apple;
    return writeJson(numbersAsWritten(overStored(storedRoot, {
                         {"schema", Json::integer(std::max(storedSchema ? storedSchema->numberAsInt().value_or(kSchema) : kSchema, kSchema))},
                         {"columns", Json::array(std::move(entries))},
                     })),
                     options);
}

}  // namespace columns
JL_COMPONENT_END
