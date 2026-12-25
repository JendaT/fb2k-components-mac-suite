//
//  ColumnDocumentsTests.cpp
//  foo_simplaylist_mac
//
//  Stable column ids: the resolution table, and what each failure of a read or a write leaves behind. This is permanent user
//  data, so every row and every failure has its own case. The component's Tests/ColumnMigrationTests.mm has more of them, and
//  what a 1.6.x build makes of the documents.
//
//  Names and patterns only: test files are public.
//

#include "../ColumnDocuments.h"
#include "TestHarness.h"

#include <map>
#include <set>

using namespace jl::simplaylist;
using namespace jl::simplaylist::columns;
using simplaylist_config::ConfigRead;

namespace {

ColumnPtr column(const std::string &name, const std::string &pattern, const std::string &id = "", Alignment alignment = Alignment::Left) {
    const ColumnPtr made = std::make_shared<Column>(name, pattern, 77, alignment);
    made->setId(id);
    return made;
}

std::string describe(const Columns &columns) {
    std::string out;
    for (const ColumnPtr &each : columns) {
        out += (out.empty() ? "" : ", ") + (each->id().empty() ? "-" : each->id()) + "=" + each->name + "/" + each->pattern() + (each->hidden ? " hidden" : "");
    }
    return out;
}

struct Disk {
    std::map<Slot, std::string> values;
    std::set<Slot> unreadable, refused, dropped;
    std::vector<Slot> writes;
    int made = 0;

    DocumentIO io() {
        DocumentIO io;
        io.read = [this](Slot slot, std::string &out) {
            out.clear();
            if (unreadable.count(slot)) return ConfigRead::Unreadable;
            if (!values.count(slot)) return ConfigRead::Missing;
            out = values[slot];
            return ConfigRead::Value;
        };
        io.write = [this](Slot slot, const std::string &value) {
            writes.push_back(slot);
            if (refused.count(slot)) return false;
            if (!dropped.count(slot)) values[slot] = value;
            return true;
        };
        io.newUuid = [this] { return "new" + std::to_string(++made); };
        return io;
    }
    Outcome migrate(const std::optional<Columns> &sdk = Columns()) {
        writes.clear();
        return columns::migrate(io(), templates(), sdk);
    }
    LayoutLoad load(Set set, bool readOnly = false, const std::optional<Columns> &sdk = Columns()) {
        writes.clear();
        return loadLayout(set, io(), templates(), sdk, {column("Default", "d")}, readOnly);
    }
    std::string stored(Slot slot) { return describe(parse(values[slot]).columns.value_or(Columns())); }
};

using Slots = std::vector<Slot>;

}  // namespace

int main() {
    const Columns sdk = {column("Plays", "%plays%", "sdk.P", Alignment::Right), column("No guid", "%n%"), column("Date", "%sdkdate%", "sdk.D")};
    const Columns custom = {column("Mine", "%mine%", "custom.1", Alignment::Center), column("Mine", "%mine2%", "custom.2"),
                            column("Genre", "%mygenre%", "custom.3")};

    g_context = "resolution";
    {
        const struct { const char *what; ColumnPtr stored; const char *result; bool changes; } rows[] = {
            {"a built-in one", column("Title", "%title%"), "builtin.title=Title/%title%", true},
            {"with its id", column("Title", "%title%", "builtin.title"), "builtin.title=Title/%title%", false},
            {"with an id and its own pattern", column("Title", "%t%", "builtin.title"), "builtin.title=Title/%t%", false},
            {"with another pattern", column("Title", "%t%"), "legacy.Title=Title/%t%", true},
            {"Playing's old pattern", column("Playing", "$if(%isplaying%,>,)"), "builtin.playing=Playing/", true},
            {"a custom one", column("Mine", "%mine2%"), "custom.2=Mine/%mine2%", true},
            {"with another pattern, the first of its name", column("Mine", "%m%"), "custom.1=Mine/%mine%", true},
            {"by id", column("Old name", "%o%", "custom.2"), "custom.2=Mine/%mine2%", true},
            {"deleted", column("Gone", "%g%", "custom.9"), "", true},
            {"a provider's", column("Plays", "%plays%"), "sdk.P=Plays/%plays%", true},
            {"with another pattern", column("Plays", "%p%"), "sdk.P=Plays/%plays%", true},
            {"by id", column("P", "%p%", "sdk.P"), "sdk.P=Plays/%plays%", true},
            {"away", column("Q", "%q%", "sdk.Q"), "sdk.Q=Q/%q% hidden", false},
            {"with no GUID", column("No guid", "%n%"), "legacy.No guid=No guid/%n%", true},
            {"a built-in name with a provider's pattern", column("Date", "%sdkdate%"), "legacy.Date=Date/%sdkdate%", true},
            {"Genre is a custom one's first", column("Genre", "%g%"), "custom.3=Genre/%mygenre%", true},
            {"unknown", column("Who", "%w%"), "legacy.Who=Who/%w% hidden", true},
            {"a legacy one that has found an owner", column("Plays", "%x%", "legacy.Plays"), "sdk.P=Plays/%plays%", true},
            {"a later version's", column("L", "%l%", "later.L"), "later.L=L/%l%", false},
        };
        for (const auto &row : rows) {
            const Resolution resolution = resolve({row.stored}, templates(), sdk, custom);
            CHECK(describe(resolution.columns) == row.result, row.what);
            CHECK_EQ(resolution.needsPersist, row.changes, row.what);
            if (!resolution.columns.empty()) CHECK_DOUBLE_EQ(resolution.columns[0]->width, 77, "the layout's width");
        }
        CHECK(describe(resolve({column("Mine", "%x%"), column("Mine", "%mine%"), column("Mine", "%y%")}, templates(), sdk, custom).columns) ==
                  "custom.2=Mine/%mine2%, custom.1=Mine/%mine%, legacy.Mine=Mine/%y%",
              "an exact match claims before the rest, and each entry once");
        CHECK(resolve({column("Mine", "%mine%")}, templates(), sdk, custom).columns[0]->alignment == Alignment::Center, "the catalogue's alignment");
        CHECK(resolve({column("Plays", "%p%")}, templates(), sdk, custom).columns[0]->alignment == Alignment::Left, "not a provider's");
        CHECK(describe(resolve({column("Genre", "%g%")}, templates(), sdk, Columns()).columns) == "legacy.Genre=Genre/%g%", "a Genre of nobody's is shown");

        const Columns some = {column("Title", "%title%"), column("Who", "%w%"), column("Gone", "%g%", "custom.9")};
        for (const auto &[knownSdk, knownCustom] : {std::pair(std::optional<Columns>(), std::optional<Columns>(custom)),
                                                    std::pair(std::optional<Columns>(sdk), std::optional<Columns>()),
                                                    std::pair(std::optional<Columns>(sdk), std::optional<Columns>({column("No id", "p")}))}) {
            const Resolution resolution = resolve(some, templates(), knownSdk, knownCustom);
            CHECK(!resolution.needsPersist, "nothing is stored on the strength of a missing answer");
            CHECK(resolution.columns[0]->id() == "builtin.title" && resolution.columns[1]->id().empty() && !resolution.columns[1]->hidden,
                  "what needs none is settled, the rest stays");
            CHECK_EQ(resolution.columns.size(), knownCustom && knownCustom->size() == 3 ? 2 : 3, "deleted only by a catalogue that's known");
        }
    }

    const std::string oldLayout = write({column("Title", "%title%"), column("Mine", "%mine%")});
    const std::string oldCatalogue = write({column("Mine", "%mine%")});
    g_context = "the move to ids";
    {
        Disk disk;
        disk.values = {{Slot::List, oldLayout}, {Slot::Catalogue, oldCatalogue}};
        CHECK(disk.migrate() == Outcome::Migrated, "done");
        CHECK(disk.writes == Slots({Slot::Catalogue, Slot::Backup, Slot::List}), "in the order that loses nothing");
        CHECK(disk.values[Slot::Backup] == oldLayout, "the old layout as it was");
        CHECK(disk.stored(Slot::List) == "builtin.title=Title/%title%, custom.new1=Mine/%mine%", "with ids");
        CHECK(disk.migrate() == Outcome::NothingToDo && disk.writes.empty(), "once");

        // 1.6.x edits the catalogue, which drops its ids, and the column is in Rows alone.
        disk.values[Slot::Catalogue] = write({column("Mine", "%changed%"), column("Rows only", "%r%")});
        disk.values[Slot::Rows] = write({column("Rows only", "%r%", "custom.r")});
        CHECK(disk.migrate() == Outcome::Migrated, "again");
        CHECK(disk.stored(Slot::Catalogue) == "custom.new1=Mine/%changed%, custom.r=Rows only/%r%", "ids come back from the layouts");
        CHECK(disk.values[Slot::Backup] == oldLayout, "the backup stays the first one");
    }
    {
        Disk empty;
        CHECK(empty.migrate() == Outcome::NothingToDo && empty.writes.empty(), "nothing stored");
        CHECK(empty.migrate(std::nullopt) == Outcome::StoppedSdkIncomplete, "providers that didn't answer");
        for (const Slot slot : {Slot::Catalogue, Slot::List, Slot::Backup, Slot::Rows}) {
            Disk disk;
            disk.values = {{Slot::List, oldLayout}, {Slot::Catalogue, oldCatalogue}};
            disk.unreadable = {slot};
            CHECK(disk.migrate() == Outcome::StoppedUnreadable && disk.writes.empty(), "an unreadable document stops it before any write");
        }
        for (const Slot slot : {Slot::Catalogue, Slot::List}) {
            for (const char *damaged : {"{", "\xff", "{\"columns\":[{\"name\":\"A\",\"pattern\":\"a\"},7]}"}) {
                Disk disk;
                disk.values = {{Slot::List, oldLayout}, {Slot::Catalogue, oldCatalogue}};
                disk.values[slot] = damaged;
                CHECK(disk.migrate() == Outcome::StoppedMalformed && disk.writes.empty(), "so does a damaged one");
            }
        }
        const std::pair<Slot, Outcome> stops[] = {{Slot::Catalogue, Outcome::StoppedCatalogueWrite}, {Slot::Backup, Outcome::StoppedBackupWrite},
                                                  {Slot::List, Outcome::StoppedLayoutWrite}};
        for (const auto &[slot, outcome] : stops) {
            for (const bool silent : {false, true}) {
                Disk disk;
                disk.values = {{Slot::List, oldLayout}, {Slot::Catalogue, oldCatalogue}};
                (silent ? disk.dropped : disk.refused) = {slot};
                CHECK(disk.migrate() == outcome && disk.writes.back() == slot, columns::describe(outcome));
                CHECK(disk.values[Slot::List] == oldLayout, "the layout as it was");
                disk.dropped = disk.refused = {};
                disk.made = 0;
                CHECK(disk.migrate() == Outcome::Migrated, "the next launch goes on");
                CHECK(disk.stored(Slot::List) == "builtin.title=Title/%title%, custom.new1=Mine/%mine%" && disk.values[Slot::Backup] == oldLayout,
                      "to the same end");
            }
        }
        Disk emptied;
        emptied.values = {{Slot::List, write({column("Gone", "%g%", "custom.9")})}, {Slot::Catalogue, write({})}};
        CHECK(emptied.migrate() == Outcome::StoppedWouldEmpty && emptied.writes.empty(), "List's isn't emptied");
    }

    g_context = "loads";
    for (const Set set : {Set::List, Set::Rows}) {
        const bool rows = set == Set::Rows;
        const Slot slot = rows ? Slot::Rows : Slot::List, aside = rows ? Slot::RowsCorrupt : Slot::ListCorrupt;
        Disk disk;
        LayoutLoad load = disk.load(set);
        CHECK(describe(load.columns) == "-=Default/d" && load.persistable() && !load.needsPersist, "nothing stored: the defaults");
        disk.values[slot] = write({});
        CHECK(describe(disk.load(set).columns) == (rows ? "" : "-=Default/d"), "an empty one is an answer for Rows alone");
        disk.values[slot] = write({column("Date", "%date%"), column("Away", "%a%", "sdk.A")});
        load = disk.load(set);
        CHECK(describe(load.columns) == "builtin.date=Date/%date%, sdk.A=Away/%a% hidden" && load.needsPersist, "resolved");
        CHECK(!disk.load(set, true).needsPersist, "a read-only load repairs nothing");
        disk.values[slot] = write({column("Title", "%title%", "builtin.title")});
        CHECK(disk.load(set).columns[0]->hidden == rows, "Rows hides what it draws anyway");

        disk.unreadable = {slot};
        load = disk.load(set);
        CHECK(!load.persistable() && !load.replacesLiveLayout() && describe(load.columns) == "-=Default/d", "unreadable: nothing may replace it");
        disk.unreadable = {};

        const std::string damaged = "{\"columns\":[{\"name\":\"Date\",\"pattern\":\"%date%\"},7]}";
        disk.values[slot] = damaged;
        load = disk.load(set, true);
        CHECK(disk.writes.empty() && !load.persistable() && load.replacesLiveLayout(), "a read-only load copies nothing");
        disk.refused = {aside};
        CHECK(disk.load(set).layoutState == DocumentState::CopyFailed, "a copy that fails");
        disk.refused = {};
        load = disk.load(set);
        CHECK(load.layoutState == DocumentState::CopiedAside && load.persistable() && disk.values[aside] == damaged, "damaged: copied aside");
        CHECK(describe(load.columns) == "builtin.date=Date/%date%" && !load.needsPersist, "what's left of it");
        CHECK(disk.load(set).layoutState == DocumentState::CopiedAside && disk.writes.empty(), "copied once");
    }

    g_context = "saves";
    {
        Disk disk;
        disk.values = {{Slot::List, oldLayout}};
        const Columns layout = {column("Title", "%title%", "builtin.title")};
        disk.refused = {Slot::Backup};
        CHECK(saveLayout(layout, Set::List, disk.io()) == Outcome::StoppedBackupWrite && disk.values[Slot::List] == oldLayout, "no backup, no save");
        disk.refused = {};
        CHECK(saveLayout(layout, Set::List, disk.io()) == Outcome::Saved && disk.values[Slot::Backup] == oldLayout, "the backup first");
        CHECK(saveLayout({}, Set::List, disk.io()) == Outcome::StoppedWouldEmpty, "List's isn't emptied");
        CHECK(saveLayout({}, Set::Rows, disk.io()) == Outcome::Saved && parse(disk.values[Slot::Rows]).columns->empty(), "Rows' may be");
        disk.dropped = {Slot::List};
        CHECK(saveLayout(layout, Set::List, disk.io()) == Outcome::Saved, "the same bytes read back");
        layout[0]->width = 78;
        CHECK(saveLayout(layout, Set::List, disk.io()) == Outcome::StoppedLayoutWrite, "a write that didn't take");
        disk.unreadable = {Slot::List};
        CHECK(saveLayout(layout, Set::List, disk.io()) == Outcome::StoppedUnreadable, "nothing over what can't be read");
    }

    g_context = "the catalogue";
    {
        Disk disk;
        disk.values = {{Slot::Catalogue, "{\"columns\":[{\"name\":\"Mine\",\"pattern\":\"%m%\"},7]}"},
                       {Slot::List, write({column("Mine", "%mine%", "custom.1"), column("Lost", "%l%", "custom.2")})}};
        CatalogueEdit edit = catalogueForEditing(disk.io());
        CHECK(edit.saveable && describe(edit.columns) == "custom.1=Mine/%m%, custom.2=Lost/%l%", "a damaged one with what the layouts hold");
        CHECK(disk.writes.empty(), "and nothing written");
        edit.columns.push_back(column("New", "%n%"));
        DocumentState prior = DocumentState::Whole;
        disk.refused = {Slot::CatalogueCorrupt};
        CHECK(saveCatalogueEdit(edit, disk.io(), prior) == Outcome::StoppedCopyAside && prior == DocumentState::CopyFailed, "it goes aside first");
        disk.refused = {Slot::Catalogue};
        CHECK(saveCatalogueEdit(edit, disk.io(), prior) == Outcome::StoppedCatalogueWrite && edit.columns[2]->id().empty(), "no id without a save");
        disk.refused = {};
        CHECK(saveCatalogueEdit(edit, disk.io(), prior) == Outcome::Saved && prior == DocumentState::CopiedAside, "saved");
        CHECK(edit.columns[2]->id() == "custom.new2" && disk.stored(Slot::Catalogue) == describe(edit.columns), "with the ids it got");

        disk.unreadable = {Slot::Rows};
        CHECK(catalogueForEditing(disk.io()).saveable, "whole, with ids: the layouts aren't read");
        disk.values[Slot::Catalogue] = oldCatalogue;
        CatalogueEdit partial = catalogueForEditing(disk.io());
        CHECK(!partial.saveable, "a layout that can't be read may hold more");
        disk.writes.clear();
        CHECK(saveCatalogueEdit(partial, disk.io(), prior) == Outcome::StoppedUnreadable && disk.writes.empty(), "so it isn't saved");
    }
    TEST_MAIN_END();
}
