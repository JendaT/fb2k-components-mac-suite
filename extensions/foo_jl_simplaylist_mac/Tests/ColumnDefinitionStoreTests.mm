//
//  ColumnDefinitionStoreTests.mm
//  foo_simplaylist_mac
//
//  What a launch reads and saves of the stored columns, through the config keys, other components' columns and the
//  console: core/simplaylist/tests/fixtures/column-store.txt, played over the stand-ins of Tests/FakeStoreSdk. The rules
//  themselves are ColumnMigrationTests.mm's.
//
// TEST_CFLAGS: -I@PROJECT@/Tests/FakeStoreSdk -I@PROJECT@/Tests/FakeStoreSdk/foobar2000
// TEST_DEPS: src/Core/ColumnDefinition.mm src/Core/ColumnMigration.mm
// TEST_DEPS: ../../core/simplaylist/fb2k/ConfigStore.cpp ../../core/simplaylist/fb2k/ColumnProviders.cpp

#import "../src/Core/ColumnDefinitionStore.h"
#import "../src/Core/ColumnMigration.h"
#include "StoreScriptRunner.h"
#include "simplaylist/fb2k/SDKGuard.h"

#include <SDK/foobar2000.h>

// The guard over the stand-ins, whose SDK has no more than a store needs: a failure is said in the console.
bool jl::simplaylist::runGuarded(const char *what, const std::function<void()> &body) noexcept {
    try {
        body();
        return true;
    } catch (const std::exception &e) {
        FB2K_console_formatter() << "[SimPlaylist] " << what << " failed: " << e.what();
    }
    return false;
}

using namespace store_script;

namespace {

ColumnLayoutLoad *g_load = nil;
ColumnCatalogueEdit *g_edit = nil;

std::string utf8(NSString *text) { return text.UTF8String ?: ""; }

void noteColumns(NSArray<ColumnDefinition *> *columns) {
    for (ColumnDefinition *column in columns) {
        noteColumn({column.identifier ? std::optional<std::string>(utf8(column.identifier)) : std::nullopt, utf8(column.name),
                    utf8(column.pattern), column.width, (int)column.alignment, (bool)column.autoResize, (bool)column.hidden});
    }
}

void perform(const Words &words) {
    const std::string &what = words[0];
    const ColumnSet set = words.size() > 1 && words[1] == "rows" ? ColumnSetRows : ColumnSetList;
    if (what == "load") {
        g_load = [ColumnDefinition loadColumnsOfSet:set readOnly:words.size() > 2];
        host().note("repair " + yes(g_load.needsPersist) + ", may be saved " + yes(g_load.persistable) + ", replaces " +
                    yes(g_load.replacesLiveLayout));
        noteColumns(g_load.columns);
    } else if (what == "persist") {
        host().note("saved " + yes([ColumnDefinition persistColumns:g_load.columns ofSet:set reason:words[2].c_str()]));
    } else if (what == "persist-none") {
        host().note("saved " + yes([ColumnDefinition persistColumns:@[] ofSet:set reason:words[2].c_str()]));
    } else if (what == "widen") {
        g_load.columns[(NSUInteger)std::stoi(words[1])].width = std::stod(words[2]);
    } else if (what == "catalogue") {
        g_edit = [ColumnDefinition customColumnEdit];
        host().note("may be saved " + yes(g_edit.saveable));
        noteColumns(g_edit.columns);
    } else if (what == "add") {
        [g_edit.columns addObject:[ColumnDefinition columnWithName:@(words[1].c_str())
                                                           pattern:@(words[2].c_str())
                                                             width:100
                                                         alignment:ColumnAlignmentLeft]];
    } else if (what == "save-catalogue") {
        host().note("saved " + yes([ColumnDefinition saveCustomColumnEdit:g_edit]));
        noteColumns(g_edit.columns);
    } else if (what == "providers") {
        BOOL complete = NO;
        NSArray<ColumnDefinition *> *columns = [ColumnDefinition columnsFromSDKProvidersComplete:&complete];
        host().note("complete " + yes(complete));
        noteColumns(columns);
    } else if (what == "sort") {
        NSString *script = nil;
        BOOL position = NO;
        const BOOL found = [ColumnDefinition providerSortInfoForColumnID:@(words[1].c_str()) sortScript:&script positionDependent:&position];
        host().note(found ? "sorts by " + (script ? "\"" + utf8(script) + "\"" : "its pattern") + (position ? ", by position" : "")
                          : "not found");
    } else {
        CHECK(false, what.c_str());
    }
}

// Half an emoji, which UTF-8 can't have. A save says no, and what's stored stays.
void checkLoneSurrogates() {
    g_context = "a text that can't be stored";
    NSString *lone = [NSString stringWithFormat:@"a%Cb", (unichar)0xD83D];
    const auto column = [](NSString *name, NSString *pattern) {
        return [ColumnDefinition columnWithName:name pattern:pattern width:100 alignment:ColumnAlignmentLeft];
    };
    using Trace = std::vector<std::string>;
    for (ColumnDefinition *broken in @[column(lone, @"%a%"), column(@"A", lone)]) {
        host() = Host();
        CHECK((![ColumnDefinition persistColumns:@[column(@"B", @"%b%"), broken] ofSet:ColumnSetList reason:"test"]), "List's layout");
        CHECK(![ColumnDefinition persistColumns:@[broken] ofSet:ColumnSetRows reason:"test"], "Rows'");
        CHECK(host().texts.empty(), "nothing written");
        CHECK(host().trace == Trace({"    console: [SimPlaylist] Column layout not saved (test): stopped: the layout wasn't saved",
                                     "    console: [SimPlaylist] Rows column layout not saved (test): stopped: the layout wasn't saved"}),
              "and it's said");

        host() = Host();
        ColumnCatalogueEdit *edit = [ColumnDefinition customColumnEdit];
        [edit.columns addObject:broken];
        host().trace.clear();
        CHECK(![ColumnDefinition saveCustomColumnEdit:edit], "the custom columns");
        CHECK(host().texts.empty(), "nothing written of them");
        CHECK(host().trace == Trace({"    console: [SimPlaylist] Custom columns not saved: stopped: the custom column catalogue wasn't saved"}),
              "and it's said too");
    }
    host() = Host();
    CHECK(([ColumnDefinition persistColumns:@[column(@"a\uFFFD\U0001F3B5", @"%a%")] ofSet:ColumnSetList reason:"test"]),
          "a real U+FFFD and a whole emoji can be");
}

}  // namespace

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        if (argc == 1) checkLoneSurrogates();
        return runLaunches("column-store.txt", argc, argv, perform);
    }
}
