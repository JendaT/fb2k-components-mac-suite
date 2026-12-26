//
//  GroupPresets.cpp
//  foo_simplaylist_mac
//
//  See GroupPresets.h.
//

#include "GroupPresets.h"

#include "ConfigDefaults.h"
#include "ConfigKeys.h"
#include "StoredJson.h"
#include "common/Text.h"

#include <algorithm>

JL_COMPONENT_BEGIN(simplaylist)
namespace presets {
namespace {

using simplaylist_config::ConfigRead;

// What this build writes at the root as "schema". 1.6.x wrote none, and ignores the field.
const std::int64_t kSchema = 1;

// Corrupted config can put any type in these slots: null unless it's a text.
const std::string *textAt(const Json &object, std::string_view key) {
    const Json *value = object.find(key);
    return value ? value->asString() : nullptr;
}

void readPart(const Json &preset, std::string_view key, std::string &pattern, Display &display) {
    const Json *part = preset.find(key);
    if (!part) return;
    if (const std::string *text = textAt(*part, "pattern")) pattern = *text;
    if (const std::string *text = textAt(*part, "display")) display = displayFromText(*text);
}

Json part(const Json *stored, const std::string &pattern, Display display) {
    return overStored(stored, {{"pattern", Json::string(pattern)}, {"display", Json::string(displayText(display))}});
}

const Json::Array *presetEntries(const Json &root) {
    const Json *entries = root.find("presets");
    return entries ? entries->asArray() : nullptr;
}

std::vector<Preset> orDefault(std::vector<Preset> presets) {
    return !presets.empty() ? std::move(presets) : parse(simplaylist_config::getDefaultGroupPresetsJSON());
}

}  // namespace

Display displayFromText(std::string_view text) {
    const std::string lower = text::lower(text);
    for (const Display display : {Display::Front, Display::Back, Display::Disc, Display::Artist}) {
        if (lower == displayText(display)) return display;
    }
    return Display::Text;
}

const char *displayText(Display display) {
    switch (display) {
        case Display::Front: return "front";
        case Display::Back: return "back";
        case Display::Disc: return "disc";
        case Display::Artist: return "artist";
        case Display::Text: break;
    }
    return "text";
}

std::string Preset::effectiveGroupingPattern() const {
    return groupingPatternEnabled && !headerPattern.empty() && groupingPattern != headerPattern ? groupingPattern : std::string();
}

void Preset::tickGroupingPattern(bool ticked) {
    if (ticked && groupingPattern.empty()) groupingPattern = kDefaultGroupingPattern;
    groupingPatternEnabled = ticked;
}

std::string Preset::subgroupPattern() const {
    return subgroups.empty() ? std::string() : subgroups[0].pattern;
}

void Preset::setSubgroupPattern(const std::string &pattern) {
    if (!subgroups.empty()) subgroups[0].pattern = pattern;
    else if (!pattern.empty()) subgroups.push_back({pattern, Display::Text, {}});
}

std::vector<Preset> parse(std::string_view json) {
    std::vector<Preset> out;
    const Result<Json> root = parseJson(json);
    const Json::Array *entries = root ? presetEntries(root.value()) : nullptr;
    if (!entries) return out;
    for (const Json &entry : *entries) {
        const std::string *name = textAt(entry, "name");
        if (!name) continue;
        Preset preset;
        preset.name = *name;
        preset.stored = entry;
        if (const std::string *text = textAt(entry, "sorting_pattern")) preset.sortingPattern = *text;
        readPart(entry, "header", preset.headerPattern, preset.headerDisplay);
        if (const std::string *text = textAt(entry, "grouping_pattern")) preset.groupingPattern = *text;
        // A flag that isn't a number reads as missing: on with a pattern.
        const Json *enabled = entry.find("grouping_pattern_enabled");
        const std::optional<double> flag = enabled ? enabled->numberAsDouble() : std::nullopt;
        preset.groupingPatternEnabled = flag ? *flag != 0 : !preset.groupingPattern.empty();
        readPart(entry, "group_column", preset.columnPattern, preset.columnDisplay);
        const Json *subgroups = entry.find("subgroups");
        if (const Json::Array *stored = subgroups ? subgroups->asArray() : nullptr) {
            for (const Json &each : *stored) {
                const std::string *pattern = textAt(each, "pattern");
                if (!pattern) continue;
                const std::string *display = textAt(each, "display");
                preset.subgroups.push_back({*pattern, display ? displayFromText(*display) : Display::Text, each});
            }
        }
        out.push_back(std::move(preset));
    }
    return out;
}

std::int64_t activeIndex(std::string_view json) {
    const Result<Json> root = parseJson(json);
    const Json *index = root ? root.value().find("active_index") : nullptr;
    return index ? index->numberAsInt().value_or(0) : 0;
}

bool isWhole(std::string_view json) {
    const Result<Json> root = parseJson(json);
    const Json::Array *entries = root ? presetEntries(root.value()) : nullptr;
    return entries && !entries->empty() &&
           std::all_of(entries->begin(), entries->end(), [](const Json &entry) { return textAt(entry, "name") != nullptr; });
}

std::string write(const std::vector<Preset> &presets, std::int64_t activeIndex, std::string_view storedJson) {
    Json::Array entries;
    for (const Preset &preset : presets) {
        Json::Array subgroups;
        for (const Subgroup &subgroup : preset.subgroups) subgroups.push_back(part(&subgroup.stored, subgroup.pattern, subgroup.display));
        Json entry = overStored(&preset.stored, {
            {"name", Json::string(preset.name)},
            {"sorting_pattern", Json::string(preset.sortingPattern)},
            {"header", part(preset.stored.find("header"), preset.headerPattern, preset.headerDisplay)},
            {"group_column", part(preset.stored.find("group_column"), preset.columnPattern, preset.columnDisplay)},
            {"subgroups", Json::array(std::move(subgroups))},
        });
        // The group pattern's two keys only alongside a pattern (P9-D9). An empty one takes both out of
        // what's stored too (N5): a stored key nothing sets would bring a cleared pattern back at the next load.
        if (!preset.groupingPattern.empty()) {
            entry.set("grouping_pattern", Json::string(preset.groupingPattern));
            entry.set("grouping_pattern_enabled", Json::boolean(preset.groupingPatternEnabled));
        } else {
            entry.erase("grouping_pattern");
            entry.erase("grouping_pattern_enabled");
        }
        entries.push_back(std::move(entry));
    }

    const Result<Json> stored = parseJson(storedJson);
    const Json *storedRoot = stored ? &stored.value() : nullptr;
    const Json *storedSchema = storedRoot ? storedRoot->find("schema") : nullptr;
    const std::int64_t schema = storedSchema ? std::max(storedSchema->numberAsInt().value_or(kSchema), kSchema) : kSchema;
    JsonWriteOptions options;
    options.pretty = true;
    return writeJson(numbersAsWritten(overStored(storedRoot, {
                         {"schema", Json::integer(schema)},
                         {"presets", Json::array(std::move(entries))},
                         {"active_index", Json::integer(activeIndex)},
                     })),
                     options);
}

Addition addOnce(const Preset &preset, const AdditionIO &io) {
    if (io.added()) return Addition::AlreadyAdded;
    std::string stored;
    const ConfigRead read = io.readStored(stored);
    if (read == ConfigRead::Unreadable) return Addition::Stopped;
    if (read == ConfigRead::Missing) return io.markAdded() ? Addition::InDefaults : Addition::Stopped;
    if (!isWhole(stored)) return Addition::Stopped;
    std::vector<Preset> presets = parse(stored);
    for (const Preset &existing : presets) {
        if (existing.name == preset.name) return io.markAdded() ? Addition::NameTaken : Addition::Stopped;
    }
    std::int64_t active = activeIndex(stored);
    if (active < 0 || active >= (std::int64_t)presets.size()) active = 0;
    presets.push_back(preset);
    if (!io.save(presets, active)) return Addition::Stopped;
    return io.markAdded() ? Addition::Appended : Addition::Stopped;
}

// A document that can't be read in full goes aside before anything may replace it, once: the first
// copy stays. True if it's safe to replace now.
bool Store::copyAsideIfDamaged(const std::string &stored) {
    if (isWhole(stored)) return true;

    const char *const aside = simplaylist_config::kGroupPresetsCorrupt;
    std::string copy;
    const ConfigRead read = m_io.read(aside, copy);
    if (read == ConfigRead::Value) return true;
    if (read == ConfigRead::Unreadable) return false;

    if (!m_io.write(aside, stored)) return false;
    if (m_io.read(aside, copy) != ConfigRead::Value || copy != stored) return false;
    m_io.log(std::string("Group presets couldn't be read in full. Copied to ") + aside);
    return true;
}

std::vector<Preset> Store::load() {
    std::string stored;
    if (m_io.read(simplaylist_config::kGroupPresets, stored) != ConfigRead::Value) return orDefault({});
    // Once a launch: this runs at every settings load. A save checks again.
    if (!m_checked) {
        m_checked = true;
        copyAsideIfDamaged(stored);
    }
    return orDefault(parse(stored));
}

std::vector<Preset> Store::read() const {
    std::string stored;
    return orDefault(m_io.read(simplaylist_config::kGroupPresets, stored) == ConfigRead::Value ? parse(stored) : std::vector<Preset>());
}

std::int64_t Store::loadActiveIndex() const {
    std::string stored;
    return m_io.read(simplaylist_config::kGroupPresets, stored) == ConfigRead::Value ? activeIndex(stored) : 0;
}

bool Store::save(const std::vector<Preset> &presets, std::int64_t activeIndex) {
    std::string stored;
    const ConfigRead read = m_io.read(simplaylist_config::kGroupPresets, stored);
    if (read == ConfigRead::Unreadable) return false;
    if (read == ConfigRead::Value && !copyAsideIfDamaged(stored)) return false;
    return m_io.write(simplaylist_config::kGroupPresets, write(presets, activeIndex, stored));
}

Addition Store::addAlbumArtistPresetOnce() {
    for (const Preset &preset : parse(simplaylist_config::getDefaultGroupPresetsJSON())) {
        if (preset.name != kAlbumArtistName) continue;
        AdditionIO io;
        io.added = [this] { return m_io.readInt(simplaylist_config::kAlbumArtistPresetAdded, 0) != 0; };
        io.readStored = [this](std::string &json) { return m_io.read(simplaylist_config::kGroupPresets, json); };
        io.save = [this](const std::vector<Preset> &presets, std::int64_t index) { return save(presets, index); };
        io.markAdded = [this] { return m_io.writeIntConfirmed(simplaylist_config::kAlbumArtistPresetAdded, 1); };
        const Addition outcome = addOnce(preset, io);
        if (outcome == Addition::Appended) {
            m_io.log(std::string("Added the group preset \"") + kAlbumArtistName + "\" to Preferences");
        }
        return outcome;
    }
    return Addition::Stopped;
}

}  // namespace presets
JL_COMPONENT_END
