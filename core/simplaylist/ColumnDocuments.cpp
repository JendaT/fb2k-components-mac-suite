//
//  ColumnDocuments.cpp
//  foo_simplaylist_mac
//
//  See ColumnDocuments.h.
//

#include "ColumnDocuments.h"

#include <algorithm>
#include <map>
#include <set>

JL_COMPONENT_BEGIN(simplaylist)
namespace columns {
namespace {

using simplaylist_config::ConfigRead;

bool startsWith(const std::string &text, const char *start) { return text.rfind(start, 0) == 0; }

bool isCustomId(const std::string &id) { return startsWith(id, kCustomPrefix) && id != kCustomPrefix; }

// Whether every entry has a custom id of its own. Anything else can't be linked to.
bool catalogueHasIds(const Columns &catalogue) {
    std::set<std::string> seen;
    return std::all_of(catalogue.begin(), catalogue.end(),
                       [&](const ColumnPtr &entry) { return isCustomId(entry->id()) && seen.insert(entry->id()).second; });
}

// What a stored document has to change for, unlike hidden, which isn't stored.
bool storedFieldsDiffer(const Column &a, const Column &b) {
    return a.id() != b.id() || a.name != b.name || a.pattern() != b.pattern() || a.alignment != b.alignment;
}

template <class Matches>
Column *firstOf(const Columns &columns, Matches matches) {
    for (const ColumnPtr &column : columns) {
        if (matches(*column)) return column.get();
    }
    return nullptr;
}

// One resolution: what can claim a column, and which catalogue entries already have one.
class Resolver {
public:
    Resolver(const Columns &builtins, const std::optional<Columns> &sdk, const std::optional<Columns> &custom)
        : m_sdkKnown(sdk.has_value()), m_customUsable(custom && catalogueHasIds(*custom)), m_sdk(sdk.value_or(Columns())),
          m_custom(custom.value_or(Columns())) {
        for (const ColumnPtr &builtin : builtins) m_builtinsByName[builtin->name] = builtin.get();
    }

    bool complete() const { return m_sdkKnown && m_customUsable; }

    // nullptr means dropped. Mutates only its own copies.
    Columns resolve(const Columns &stored) {
        // An id-holder keeps its catalogue entry from any entry without one.
        if (m_customUsable) {
            for (const ColumnPtr &entry : stored) {
                if (isCustomId(entry->id()) && byId(m_custom, entry->id())) m_claimed.insert(entry->id());
            }
        }

        // Entries that may still be claimed. Exact matches claim first, whole layout.
        Columns out, open;
        for (const ColumnPtr &entry : stored) {
            ColumnPtr result = copied(entry);
            result->hidden = false;
            const std::string &id = entry->id();
            if (id.empty() || startsWith(id, kLegacyPrefix)) {
                if (!claimExact(*result)) open.push_back(result);
            } else if (isCustomId(id)) {
                if (!resolveCustomId(*result)) result = nullptr;
            } else if (startsWith(id, kSdkPrefix)) {
                resolveSdkId(*result);
            }
            // builtin.*, or something else that's not for this code to judge, stays.
            out.push_back(result);
        }

        // The rest needs every answer. Without them it stays as stored and shown.
        if (complete()) {
            for (const ColumnPtr &column : open) claimRest(*column);
        }
        return out;
    }

private:
    static Column *byId(const Columns &columns, const std::string &id) {
        return firstOf(columns, [&](const Column &column) { return column.id() == id; });
    }

    // The first entry of that name with no column yet, of that pattern if one is given.
    Column *unclaimedCustom(const std::string &name, const std::string *pattern) const {
        return firstOf(m_custom, [&](const Column &entry) {
            return entry.name == name && (!pattern || entry.pattern() == *pattern) && !m_claimed.count(entry.id());
        });
    }

    void takeCustom(Column &column, const Column &entry) {
        column.setId(entry.id());
        column.name = entry.name;
        column.setPattern(entry.pattern());
        column.alignment = entry.alignment;
        m_claimed.insert(entry.id());
    }

    static void becomeLegacy(Column &column) { column.setId(kLegacyPrefix + column.name); }

    const Column *builtinNamed(const std::string &name) const {
        const auto at = m_builtinsByName.find(name);
        return at == m_builtinsByName.end() ? nullptr : at->second;
    }

    // The two rows that need nothing but an exact match. The built-in row doesn't need the catalogue or the SDK at all, so it's
    // settled even without them.
    bool claimExact(Column &column) {
        const Column *builtin = builtinNamed(column.name);
        if (builtin && builtin->pattern() == column.pattern()) {
            column.setId(builtin->id());
            return true;
        }
        const Column *entry = m_customUsable ? unclaimedCustom(column.name, &column.pattern()) : nullptr;
        if (entry) takeCustom(column, *entry);
        return entry != nullptr;
    }

    void claimRest(Column &column) {
        const Column *builtin = builtinNamed(column.name);
        // Genre joined the built-ins last (S48), when people had a Genre of their own or a component's: it goes on following
        // that one, and only with none is it a built-in whose pattern was changed.
        if (builtin && builtin->id() != "builtin.genre") {
            becomeLegacy(column);
            return;
        }
        // Before the catalogue row: a custom column named like a provider's, with the visible one on the provider's pattern, is
        // the provider's. Date's collision again. A null GUID gives nothing to link by.
        const Column *sdkExact =
            firstOf(m_sdk, [&](const Column &each) { return each.name == column.name && each.pattern() == column.pattern(); });
        if (sdkExact) {
            if (!sdkExact->id().empty()) column.setId(sdkExact->id());
            else becomeLegacy(column);
            return;
        }
        if (const Column *entry = unclaimedCustom(column.name, nullptr)) {
            takeCustom(column, *entry);
            return;
        }
        if (firstOf(m_custom, [&](const Column &entry) { return entry.name == column.name; })) {
            becomeLegacy(column);
            return;
        }
        if (const Column *sdkNamed = firstOf(m_sdk, [&](const Column &each) { return each.name == column.name; })) {
            if (!sdkNamed->id().empty()) {
                column.setId(sdkNamed->id());
                column.setPattern(sdkNamed->pattern());
            } else {
                becomeLegacy(column);
            }
            return;
        }
        becomeLegacy(column);
        column.hidden = builtin == nullptr;
    }

    // False if it's to be dropped.
    bool resolveCustomId(Column &column) {
        if (!m_customUsable) return true;
        const Column *entry = byId(m_custom, column.id());
        if (!entry) return false;
        column.name = entry->name;
        column.setPattern(entry->pattern());
        column.alignment = entry->alignment;
        return true;
    }

    void resolveSdkId(Column &column) {
        if (!m_sdkKnown) return;
        const Column *provider = byId(m_sdk, column.id());
        if (provider) {
            column.name = provider->name;
            column.setPattern(provider->pattern());
        } else {
            column.hidden = true;
        }
    }

    const bool m_sdkKnown;
    const bool m_customUsable;
    const Columns m_sdk, m_custom;
    std::map<std::string, const Column *> m_builtinsByName;
    std::set<std::string> m_claimed;
};

// Both layouts' columns, List's first: where an id the catalogue lost is looked for.
Columns columnsOfLayouts(const std::optional<Columns> &list, const std::optional<Columns> &rows) {
    Columns out = list.value_or(Columns());
    if (rows) out.insert(out.end(), rows->begin(), rows->end());
    return out;
}

// A catalogue with an id on every entry, or nothing if it has them already. See the header on why an id-less entry looks in the
// layouts first. With no newUuid, an entry they have nothing for stays as it is.
std::optional<Columns> catalogueWithIds(const Columns &catalogue, const Columns &laidOut, const std::function<std::string()> &newUuid) {
    if (catalogueHasIds(catalogue)) return std::nullopt;

    // Who keeps an id: the first entry holding it, if it's a custom one at all.
    std::set<std::string> taken;
    std::vector<bool> needsId;
    for (const ColumnPtr &entry : catalogue) needsId.push_back(!isCustomId(entry->id()) || !taken.insert(entry->id()).second);

    // What a layout holds an id for, and the catalogue no longer has.
    Columns lost;
    for (const ColumnPtr &column : laidOut) {
        if (isCustomId(column->id()) && !taken.count(column->id())) lost.push_back(column);
    }

    Columns out;
    for (std::size_t i = 0; i < catalogue.size(); i++) {
        const ColumnPtr entry = copied(catalogue[i]);
        out.push_back(entry);
        if (!needsId[i]) continue;
        // Same pattern if there is one, otherwise the first of that name.
        const Column *match =
            firstOf(lost, [&](const Column &column) { return column.name == entry->name && column.pattern() == entry->pattern(); });
        if (!match) match = firstOf(lost, [&](const Column &column) { return column.name == entry->name; });
        if (match) {
            entry->setId(match->id());
            lost.erase(std::remove_if(lost.begin(), lost.end(), [&](const ColumnPtr &column) { return column->id() == entry->id(); }),
                       lost.end());
        } else if (newUuid) {
            entry->setId(kCustomPrefix + newUuid());
        }
    }
    return out;
}

// The value as it is, which for a malformed document may not even be UTF-8.
bool confirmedWrite(const DocumentIO &io, Slot slot, const std::string &value) {
    // An empty value is the config store's delete idiom.
    if (value.empty() || !io.write(slot, value)) return false;
    std::string back;
    return io.read(slot, back) == ConfigRead::Value && back == value;
}

// A stored document and what can be made of it. Reading one writes nothing.
struct StoredDocument {
    ConfigRead read = ConfigRead::Missing;
    std::string json;
    std::optional<Columns> parsed;  // what can be used of it, none if there's nothing stored or nothing usable
    bool whole = false;             // rewriting it from parsed would lose nothing
};

StoredDocument readDocument(const DocumentIO &io, Slot slot) {
    StoredDocument document;
    document.read = io.read(slot, document.json);
    if (document.read != ConfigRead::Value) {
        document.json.clear();
        return document;
    }
    Parsed parsed = parse(document.json);
    document.parsed = std::move(parsed.columns);
    document.whole = document.parsed && parsed.skipped == 0;
    return document;
}

// What a document is, once a malformed one is safe in its .corrupt slot. The only write here, and readOnly leaves it to the next
// load that may.
DocumentState settleDocument(const DocumentIO &io, const StoredDocument &document, Slot aside, bool readOnly = false) {
    if (document.read == ConfigRead::Missing) return DocumentState::Missing;
    if (document.read == ConfigRead::Unreadable) return DocumentState::Unreadable;
    if (document.whole) return DocumentState::Whole;

    // Every panel and launch comes through here until something replaces it. A newer malformed document takes the slot: there's
    // been a save since the older one, or nothing of ours wrote either.
    std::string held;
    if (io.read(aside, held) == ConfigRead::Value && held == document.json) return DocumentState::CopiedAside;
    if (readOnly) return DocumentState::CopyFailed;
    return confirmedWrite(io, aside, document.json) ? DocumentState::CopiedAside : DocumentState::CopyFailed;
}

Slot layoutSlot(Set set) { return set == Set::Rows ? Slot::Rows : Slot::List; }

bool holdsCustomIds(const Columns &columns) {
    return firstOf(columns, [](const Column &column) { return isCustomId(column.id()); }) != nullptr;
}

bool holdsEntryWithNoId(const Columns &columns) {
    return firstOf(columns, [](const Column &column) { return column.id().empty(); }) != nullptr;
}

// The catalogue to resolve a layout against, nothing if "not in it" wouldn't mean anything. An emptied catalogue is stored as an
// empty list, and ids only come from a stored catalogue. So custom ids with the key gone aren't the user deleting anything.
std::optional<Columns> catalogueToResolveAgainst(const StoredDocument &catalogue, const Columns &layout) {
    switch (catalogue.read) {
        case ConfigRead::Unreadable: break;
        case ConfigRead::Value: return catalogue.whole ? catalogue.parsed : std::nullopt;
        case ConfigRead::Missing: return holdsCustomIds(layout) ? std::nullopt : std::optional<Columns>(Columns());
    }
    return std::nullopt;
}

}  // namespace

const char *describe(Outcome outcome) {
    switch (outcome) {
        case Outcome::NothingToDo: return "nothing to do";
        case Outcome::Migrated: return "migrated";
        case Outcome::Saved: return "saved";
        case Outcome::StoppedUnreadable: return "stopped: a stored document can't be read";
        case Outcome::StoppedMalformed: return "stopped: a stored document is malformed";
        case Outcome::StoppedSdkIncomplete: return "stopped: column provider enumeration was incomplete";
        case Outcome::StoppedCatalogueWrite: return "stopped: the custom column catalogue wasn't saved";
        case Outcome::StoppedBackupWrite: return "stopped: the layout backup wasn't saved";
        case Outcome::StoppedLayoutWrite: return "stopped: the layout wasn't saved";
        case Outcome::StoppedWouldEmpty: return "stopped: the layout would be empty";
        case Outcome::StoppedCopyAside: return "stopped: a malformed document couldn't be copied aside";
    }
    return "unknown";
}

Resolution resolve(const Columns &stored, const Columns &builtins, const std::optional<Columns> &sdk, const std::optional<Columns> &custom) {
    // Old patterns of two built-in columns, which then match their templates.
    const std::optional<Columns> playing = withoutLegacyPlayingPattern(stored);
    const std::optional<Columns> key = withTodaysKeyPattern(playing ? *playing : stored);
    const Columns &input = key ? *key : playing ? *playing : stored;

    Resolver resolver(builtins, sdk, custom);
    const Columns resolved = resolver.resolve(input);
    bool changed = key || playing;
    Resolution out;
    for (std::size_t i = 0; i < input.size(); i++) {
        if (!resolved[i]) {
            changed = true;
            continue;
        }
        if (storedFieldsDiffer(*resolved[i], *input[i])) changed = true;
        out.columns.push_back(resolved[i]);
    }
    out.needsPersist = changed && resolver.complete();
    return out;
}

Outcome migrate(const DocumentIO &io, const Columns &builtins, const std::optional<Columns> &sdk) {
    if (!sdk) return Outcome::StoppedSdkIncomplete;

    // Every read first: a write only ever follows a full and good picture.
    const StoredDocument catalogueDocument = readDocument(io, Slot::Catalogue);
    const StoredDocument layoutDocument = readDocument(io, Slot::List);
    std::string backup;
    const ConfigRead backupRead = io.read(Slot::Backup, backup);
    if (catalogueDocument.read == ConfigRead::Unreadable || layoutDocument.read == ConfigRead::Unreadable ||
        backupRead == ConfigRead::Unreadable) {
        return Outcome::StoppedUnreadable;
    }
    if ((catalogueDocument.read == ConfigRead::Value && !catalogueDocument.whole) ||
        (layoutDocument.read == ConfigRead::Value && !layoutDocument.whole)) {
        return Outcome::StoppedMalformed;
    }

    Columns catalogue = catalogueDocument.parsed.value_or(Columns());
    const Columns layout = layoutDocument.parsed.value_or(Columns());

    // The last read, and only for a catalogue that lost ids. An id this can't see would read as a new column's, and Rows' own as a
    // deleted one.
    std::optional<Columns> rows;
    if (!catalogueHasIds(catalogue)) {
        StoredDocument rowsDocument = readDocument(io, Slot::Rows);
        if (rowsDocument.read == ConfigRead::Unreadable) return Outcome::StoppedUnreadable;
        rows = std::move(rowsDocument.parsed);
    }

    Outcome outcome = Outcome::NothingToDo;
    if (std::optional<Columns> withIds = catalogueWithIds(catalogue, columnsOfLayouts(layout, rows), io.newUuid)) {
        if (!confirmedWrite(io, Slot::Catalogue, write(*withIds, catalogueDocument.json))) return Outcome::StoppedCatalogueWrite;
        catalogue = std::move(*withIds);
        outcome = Outcome::Migrated;
    }
    if (layout.empty()) return outcome;

    const bool catalogueKnown = catalogueToResolveAgainst(catalogueDocument, layout).has_value();
    const Resolution resolution = resolve(layout, builtins, sdk, catalogueKnown ? std::optional<Columns>(catalogue) : std::nullopt);
    if (!resolution.needsPersist) return outcome;
    if (resolution.columns.empty()) return Outcome::StoppedWouldEmpty;

    if (backupRead == ConfigRead::Missing && !confirmedWrite(io, Slot::Backup, layoutDocument.json)) return Outcome::StoppedBackupWrite;
    if (!confirmedWrite(io, Slot::List, write(resolution.columns, layoutDocument.json))) return Outcome::StoppedLayoutWrite;
    return Outcome::Migrated;
}

LayoutLoad loadLayout(Set set, const DocumentIO &io, const Columns &builtins, const std::optional<Columns> &sdk, const Columns &defaults,
                      bool readOnly) {
    LayoutLoad load;
    const StoredDocument catalogue = readDocument(io, Slot::Catalogue);
    load.catalogueState = settleDocument(io, catalogue, Slot::CatalogueCorrupt, readOnly);
    const StoredDocument layout = readDocument(io, layoutSlot(set));
    load.layoutState = settleDocument(io, layout, set == Set::Rows ? Slot::RowsCorrupt : Slot::ListCorrupt, readOnly);

    Resolution resolution;
    if (layout.parsed && !layout.parsed->empty()) {
        resolution = resolve(*layout.parsed, builtins, sdk, catalogueToResolveAgainst(catalogue, *layout.parsed));
    }
    if (set == Set::Rows) {
        for (const ColumnPtr &column : resolution.columns) {
            if (rowsAlwaysShows(*column)) column->hidden = true;
        }
    }
    // For Rows no column is an answer too, so long as a document gave it.
    const bool answered = set == Set::Rows ? layout.parsed.has_value() : !shown(resolution.columns).empty();
    load.columns = answered ? resolution.columns : defaults;
    load.needsPersist = answered && !readOnly && resolution.needsPersist && load.layoutState == DocumentState::Whole;
    return load;
}

Outcome saveLayout(const Columns &columns, Set set, const DocumentIO &io) {
    const bool list = set == Set::List;
    if (list && shown(columns).empty()) return Outcome::StoppedWouldEmpty;

    std::string backup;
    const ConfigRead backupRead = list ? io.read(Slot::Backup, backup) : ConfigRead::Value;
    if (backupRead == ConfigRead::Unreadable) return Outcome::StoppedUnreadable;
    const StoredDocument stored = readDocument(io, layoutSlot(set));
    if (stored.read == ConfigRead::Unreadable) return Outcome::StoppedUnreadable;

    // Only a document that parses is what the backup is for. A malformed one has its own slot, and the loader's "persistable" says
    // it's in there. Rows' has no backup to owe.
    if (backupRead == ConfigRead::Missing && stored.whole && holdsEntryWithNoId(*stored.parsed) &&
        !confirmedWrite(io, Slot::Backup, stored.json)) {
        return Outcome::StoppedBackupWrite;
    }
    return confirmedWrite(io, layoutSlot(set), write(columns, stored.json)) ? Outcome::Saved : Outcome::StoppedLayoutWrite;
}

CatalogueEdit catalogueForEditing(const DocumentIO &io) {
    const StoredDocument stored = readDocument(io, Slot::Catalogue);
    if (stored.whole && catalogueHasIds(*stored.parsed)) return {*stored.parsed, true};

    const StoredDocument list = readDocument(io, Slot::List);
    const StoredDocument rows = readDocument(io, Slot::Rows);
    const Columns laidOut = columnsOfLayouts(list.parsed, rows.parsed);
    Columns result = stored.parsed.value_or(Columns());
    if (!stored.whole) {
        for (const ColumnPtr &column : laidOut) {
            if (!isCustomId(column->id())) continue;
            // An entry with no id takes the layout's: see catalogueWithIds.
            const bool listed = firstOf(result, [&](const Column &entry) {
                return entry.id() == column->id() || (!isCustomId(entry.id()) && entry.name == column->name);
            });
            if (listed) continue;
            // The layout entry's fields from a later version are the layout's: the catalogue entry made from it starts with none.
            result.push_back(copied(column));
            result.back()->stored = Json();
        }
    }
    return {catalogueWithIds(result, laidOut, nullptr).value_or(result),
            stored.read != ConfigRead::Unreadable && list.read != ConfigRead::Unreadable && rows.read != ConfigRead::Unreadable};
}

Outcome saveCatalogueEdit(CatalogueEdit &edit, const DocumentIO &io, DocumentState &prior) {
    prior = DocumentState::Unreadable;
    if (!edit.saveable) return Outcome::StoppedUnreadable;

    const StoredDocument stored = readDocument(io, Slot::Catalogue);
    prior = settleDocument(io, stored, Slot::CatalogueCorrupt);
    if (prior == DocumentState::Unreadable) return Outcome::StoppedUnreadable;
    if (prior == DocumentState::CopyFailed) return Outcome::StoppedCopyAside;

    const std::optional<Columns> list = readDocument(io, Slot::List).parsed;
    const std::optional<Columns> rows = catalogueHasIds(edit.columns) ? std::nullopt : readDocument(io, Slot::Rows).parsed;
    const Columns withIds = catalogueWithIds(edit.columns, columnsOfLayouts(list, rows), io.newUuid).value_or(edit.columns);
    if (!confirmedWrite(io, Slot::Catalogue, write(withIds, stored.json))) return Outcome::StoppedCatalogueWrite;
    // Same entries in the same order, and these are what the next edit changes.
    for (std::size_t i = 0; i < withIds.size(); i++) edit.columns[i]->setId(withIds[i]->id());
    return Outcome::Saved;
}

}  // namespace columns
JL_COMPONENT_END
