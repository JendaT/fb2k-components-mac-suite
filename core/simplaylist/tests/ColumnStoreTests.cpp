//
//  ColumnStoreTests.cpp
//  foo_simplaylist_mac
//
//  What a launch reads and saves of the stored columns: fixtures/column-store.txt, which the component's
//  Tests/ColumnDefinitionStoreTests.mm plays too, with the real fb2k/ColumnProviders.cpp.
//

#define _CRT_SECURE_NO_WARNINGS  // getenv
#include "../ColumnStore.h"
#include "ScriptedConfig.h"
#include "common/Codec.h"
#include "common/Text.h"

using namespace jl::simplaylist;
using namespace jl::simplaylist::columns;
using namespace store_script;

namespace {

std::string idOf(const ProvidedColumn &column) { return column.guid.empty() ? "" : kSdkPrefix + column.guid; }

bool guarded(const char *what, const std::function<void()> &body) {
    try {
        body();
        return true;
    } catch (const std::exception &e) {
        say(std::string(what) + " failed: " + e.what());
    }
    return false;
}

// What fb2k/ColumnProviders.cpp makes of the script's providers.
Provided provided() {
    Provided out;
    std::set<std::string> seen;
    out.complete = guarded("Column provider enumeration", [&] {
        for (std::size_t p = 0; p < host().providers.size(); p++) {
            for (std::size_t i = 0; i < host().providers[p].size(); i++) {
                if (p == 0 && (int)i == host().providerThrowsAt) throw std::runtime_error("provider failed");
                const ProvidedColumn &each = host().providers[p][i];
                if (each.name.value_or("").empty() || each.pattern.value_or("").empty()) continue;
                if (!jl::text::isValidUtf8(*each.name) || !jl::text::isValidUtf8(*each.pattern) || !seen.insert(*each.name).second) continue;
                const Alignment alignment = each.flags & 1 ? Alignment::Right : each.flags & 2 ? Alignment::Center : Alignment::Left;
                out.columns.push_back(std::make_shared<Column>(*each.name, *each.pattern, 100, alignment));
                out.columns.back()->setId(idOf(each));
            }
        }
    });
    return out;
}

std::string sortOf(const std::string &id) {
    for (const auto &service : host().providers) {
        for (const ProvidedColumn &each : service) {
            if (id.empty() || idOf(each) != id) continue;
            return "sorts by " + (each.sort ? "\"" + *each.sort + "\"" : "its pattern") + (each.flags & 8 ? ", by position" : "");
        }
    }
    return "not found";
}

void noteColumns(const Columns &columns) {
    for (const ColumnPtr &column : columns) {
        noteColumn({column->id().empty() ? std::nullopt : std::optional<std::string>(column->id()), column->name, column->pattern(),
                    column->width, (int)column->alignment, column->stretch, column->hidden});
    }
}

}  // namespace

int main() {
    std::vector<std::vector<std::string>> traces;
    for (const auto &launch : launches("column-store.txt")) {
        g_context = launch[0];
        Store store({scriptedConfig(), provided, guarded, [] { return jl::Uuid::random().text(true); }});
        LayoutLoad load;
        CatalogueEdit edit;
        traces.push_back(play(launch, [&](const Words &words) {
            const std::string &what = words[0];
            const Set set = words.size() > 1 && words[1] == "rows" ? Set::Rows : Set::List;
            if (what == "load") {
                load = store.load(set, words.size() > 2);
                host().note("repair " + yes(load.needsPersist) + ", may be saved " + yes(load.persistable()) + ", replaces " +
                            yes(load.replacesLiveLayout()));
                noteColumns(load.columns);
            } else if (what == "persist") {
                host().note("saved " + yes(store.save(load.columns, set, words[2].c_str())));
            } else if (what == "persist-none") {
                host().note("saved " + yes(store.save({}, set, words[2].c_str())));
            } else if (what == "widen") {
                load.columns.at((std::size_t)std::stoi(words[1]))->width = std::stod(words[2]);
            } else if (what == "catalogue") {
                edit = store.customColumns();
                host().note("may be saved " + yes(edit.saveable));
                noteColumns(edit.columns);
            } else if (what == "add") {
                edit.columns.push_back(std::make_shared<Column>(words[1], words[2], 100, Alignment::Left));
            } else if (what == "save-catalogue") {
                host().note("saved " + yes(store.saveCustomColumns(edit)));
                noteColumns(edit.columns);
            } else if (what == "providers") {
                const Provided found = provided();
                host().note("complete " + yes(found.complete));
                noteColumns(found.columns);
            } else if (what == "sort") {
                host().note(sortOf(words[1]));
            } else {
                CHECK(false, what.c_str());
            }
        }));
    }
    g_context = "column-store.txt";
    check("column-store.txt", traces);
    TEST_MAIN_END();
}
