//
//  ColumnStore.cpp
//  foo_simplaylist_mac
//
//  See ColumnStore.h.
//

#include "ColumnStore.h"

#include "ConfigKeys.h"
#include "common/Text.h"

#include <algorithm>

JL_COMPONENT_BEGIN(simplaylist)
namespace columns {
namespace {

const char *keyOf(Slot slot) {
    switch (slot) {
        case Slot::Catalogue: return simplaylist_config::kCustomColumns;
        case Slot::Backup: return simplaylist_config::kColumnsPreIds;
        case Slot::List: return simplaylist_config::kColumns;
        case Slot::CatalogueCorrupt: return simplaylist_config::kCustomColumnsCorrupt;
        case Slot::ListCorrupt: return simplaylist_config::kColumnsCorrupt;
        case Slot::Rows: return simplaylist_config::kRowsColumns;
        case Slot::RowsCorrupt: return simplaylist_config::kRowsColumnsCorrupt;
    }
    return "";
}

}  // namespace

Store::Store(Host host) : m_host(std::move(host)) {
    m_io.read = [this](Slot slot, std::string &out) { return m_host.config.read(keyOf(slot), out); };
    m_io.write = [this](Slot slot, const std::string &value) { return m_host.config.write(keyOf(slot), value); };
    m_io.newUuid = m_host.newUuid;
}

std::optional<Columns> Store::provided() const {
    Provided found = m_host.provided();
    return found.complete ? std::optional<Columns>(std::move(found.columns)) : std::nullopt;
}

// Once a launch, before the first read of a column document acts on what it finds. However it ends, the rest of the launch goes
// on with whatever is stored then.
void Store::ensureMigrated() {
    std::call_once(m_migrated, [this] {
        m_host.guard("Column id migration", [this] {
            const Outcome outcome = migrate(m_io, templates(), provided());
            if (outcome != Outcome::NothingToDo) m_host.config.log(std::string("Column ids: ") + describe(outcome));
        });
    });
}

// A line for anything but a good document. The state lasts until something replaces the document, and comes through here once per
// load or save.
void Store::logState(DocumentState state, const char *what, const char *corruptKey) const {
    const std::string stored = std::string("The stored ") + what;
    switch (state) {
        case DocumentState::Missing:
        case DocumentState::Whole: break;
        case DocumentState::CopiedAside:
            m_host.config.log(stored + " is malformed. It's kept in " + corruptKey + ", and the next save replaces it");
            break;
        case DocumentState::CopyFailed:
            m_host.config.log(stored + " is malformed, and couldn't be copied to " + corruptKey + ". Nothing will replace it");
            break;
        case DocumentState::Unreadable: m_host.config.log(stored + " can't be read. Nothing will replace it"); break;
    }
}

LayoutLoad Store::load(Set set, bool readOnly) {
    ensureMigrated();
    const bool rows = set == Set::Rows;
    const LayoutLoad load = loadLayout(set, m_io, templates(), provided(), rows ? defaultRowsColumns() : defaultListColumns(), readOnly);
    if (readOnly) return load;
    logState(load.layoutState, rows ? "Rows column layout" : "column layout",
             rows ? simplaylist_config::kRowsColumnsCorrupt : simplaylist_config::kColumnsCorrupt);
    logState(load.catalogueState, "custom column list", simplaylist_config::kCustomColumnsCorrupt);
    return load;
}

bool Store::save(const Columns &columns, Set set, const char *reason) {
    const Outcome outcome = saveLayout(columns, set, m_io);
    if (outcome == Outcome::Saved) return true;
    m_host.config.log(std::string(set == Set::Rows ? "Rows column" : "Column") + " layout not saved (" + reason + "): " + describe(outcome));
    return false;
}

CatalogueEdit Store::customColumns() {
    ensureMigrated();
    return catalogueForEditing(m_io);
}

std::string Store::newCustomId() const { return kCustomPrefix + m_host.newUuid(); }

bool Store::saveCustomColumns(CatalogueEdit &edit) {
    ensureMigrated();
    const bool storable = std::all_of(edit.columns.begin(), edit.columns.end(), [](const ColumnPtr &column) {
        return text::isValidUtf8(column->id()) && text::isValidUtf8(column->name) && text::isValidUtf8(column->pattern());
    });
    DocumentState prior = DocumentState::Whole;
    const Outcome outcome = storable ? saveCatalogueEdit(edit, m_io, prior) : Outcome::StoppedCatalogueWrite;
    logState(prior, "custom column list", simplaylist_config::kCustomColumnsCorrupt);
    if (outcome == Outcome::Saved) return true;
    m_host.config.log(std::string("Custom columns not saved: ") + describe(outcome));
    return false;
}

}  // namespace columns
JL_COMPONENT_END
