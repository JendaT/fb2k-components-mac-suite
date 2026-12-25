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

}  // namespace

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        return runLaunches("column-store.txt", argc, argv, perform);
    }
}
