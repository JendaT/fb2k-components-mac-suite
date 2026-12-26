//
//  ColumnStore.h
//  foo_simplaylist_mac
//
//  The stored columns, for one launch: moves them to ids before the first read, loads and saves them by ColumnDocuments.h's
//  rules, and says in the console what went wrong.
//
//  Unit tested in tests/ColumnStoreTests.cpp and the component's Tests/ColumnDefinitionStoreTests.mm.
//

#pragma once

#include "ColumnDocuments.h"
#include "ConfigIO.h"

#include <mutex>

JL_COMPONENT_BEGIN(simplaylist)
namespace columns {

// Runs body, and says in the console what it throws, after what it was for. False if something was thrown.
using Guard = std::function<bool(const char *what, const std::function<void()> &body)>;

// The columns that other components provide. Not complete if asking for them failed on the way.
struct Provided {
    Columns columns;
    bool complete = true;
};

class Store {
public:
    struct Host {
        simplaylist_config::ConfigIO config;
        std::function<Provided()> provided;
        Guard guard;
        std::function<std::string()> newUuid;
    };
    explicit Store(Host host);

    // A set's stored layout, or its defaults. A read-only load writes nothing but the move to ids, and says nothing.
    LayoutLoad load(Set set, bool readOnly);
    // False if it wasn't saved, which the console says with the reason of the save.
    bool save(const Columns &columns, Set set, const char *reason);

    // What there is of other components' columns, to choose from. Fewer than all if asking for them failed on the way.
    Columns components() const { return m_host.provided().columns; }
    CatalogueEdit customColumns();
    // Refused as well for a text that isn't UTF-8: the document would have another text in its place.
    bool saveCustomColumns(CatalogueEdit &edit);
    std::string newCustomId() const;

    // What other components offer, as far as asking for it got.
    Columns providedColumns() const { return m_host.provided().columns; }

    // A line in the console, for who decides not to save.
    void say(const std::string &line) const { m_host.config.log(line); }

private:
    void ensureMigrated();
    std::optional<Columns> provided() const;
    void logState(DocumentState state, const char *what, const char *corruptKey) const;

    const Host m_host;
    DocumentIO m_io;
    std::once_flag m_migrated;
};

}  // namespace columns
JL_COMPONENT_END
