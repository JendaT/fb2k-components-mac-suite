//
//  SimPlaylistHeaderSortMenuTests.mm
//  foo_simplaylist_mac
//
//  The column header menu's sort block as menu items (UI/SimPlaylistHeaderSortMenu.h, p9-design P9-7, N4), window-less:
//  for each state core/simplaylist/ColumnSort.h's headerSortItems gives, the items in order with their titles, enabled as it says,
//  the check mark on the mark's direction only in its column's menu, Undo Sort only with a live mark whose sort made an
//  undo point, showing Cmd+Z; every item targets what it was given, the sort items with the sort action and tag 0
//  ascending or 1 descending, Undo Sort with the undo action; and sending an item's action, as the menu does when it's
//  clicked, reaches the target with that item. Run by Scripts/build.sh.
//
// TEST_DEPS: src/UI/SimPlaylistHeaderSortMenu.mm
// TEST_FRAMEWORKS: AppKit

#import <AppKit/AppKit.h>
#import "../src/UI/SimPlaylistHeaderSortMenu.h"
#import "TestHarness.h"

#include <optional>
#include <string>
#include <vector>

using namespace simplaylist;

@interface SortMenuTarget : NSObject
@property (nonatomic) std::vector<NSInteger> sorts;
@property (nonatomic) int undos;
@end

@implementation SortMenuTarget
- (void)sortItem:(NSMenuItem *)sender {
    _sorts.push_back(sender.tag);
}
- (void)undoItem:(NSMenuItem *)sender {
    _undos++;
}
@end

namespace {

SortMark markOn(const std::string &column, bool descending, bool undo) {
    SortMark mark;
    mark.columnId = column;
    mark.descending = descending;
    mark.madeUndoPoint = undo;
    return mark;
}

NSArray<NSMenuItem *> *itemsFor(SortMenuTarget *target, bool sortable, ColumnSortState state,
                                const std::optional<SortMark> &mark) {
    return [SimPlaylistHeaderSortMenu itemsFor:headerSortItems("Title", "builtin.title", sortable, state, mark)
                                        target:target
                                    sortAction:@selector(sortItem:)
                                    undoAction:@selector(undoItem:)];
}

// "A+ D-* U+" style, from the items themselves.
std::string described(NSArray<NSMenuItem *> *items) {
    std::string out;
    for (NSMenuItem *item in items) {
        if (!out.empty()) out += " ";
        out += item.tag == SimPlaylistHeaderSortTagAscending ? "A" : item.tag == SimPlaylistHeaderSortTagDescending ? "D" : "U";
        out += item.enabled ? "+" : "-";
        if (item.state == NSControlStateValueOn) out += "*";
    }
    return out;
}

void testItems() {
    struct Row {
        const char *what;
        bool sortable;
        ColumnSortState state;
        std::optional<SortMark> mark;
        const char *items;
    };
    const Row rows[] = {
        {"no mark", true, ColumnSortState::Enabled, std::nullopt, "A+ D+"},
        {"can't sort", false, ColumnSortState::Enabled, std::nullopt, "A- D-"},
        {"a reorder lock", true, ColumnSortState::Disabled, std::nullopt, "A- D-"},
        {"nothing to order", true, ColumnSortState::Hidden, std::nullopt, "A- D-"},
        {"sorted ascending here", true, ColumnSortState::Enabled, markOn("builtin.title", false, true), "A+* D+ U+"},
        {"sorted descending here", true, ColumnSortState::Enabled, markOn("builtin.title", true, true), "A+ D+* U+"},
        {"in order already here", true, ColumnSortState::Enabled, markOn("builtin.title", false, false), "A+* D+"},
        {"sorted by another column", true, ColumnSortState::Enabled, markOn("builtin.artist", true, true), "A+ D+ U+"},
    };
    for (const Row &row : rows) {
        g_context = std::string("items: ") + row.what;
        SortMenuTarget *target = [[SortMenuTarget alloc] init];
        NSArray<NSMenuItem *> *items = itemsFor(target, row.sortable, row.state, row.mark);
        CHECK(described(items) == row.items, ("the items: " + described(items)).c_str());
        if (items.count < 2) continue;
        CHECK([items[0].title isEqualToString:@"Sort Ascending by “Title”"], "Sort Ascending by “Title”");
        CHECK([items[1].title isEqualToString:@"Sort Descending by “Title”"], "then Sort Descending");
        for (NSUInteger i = 0; i < items.count; i++) {
            CHECK(items[i].target == target, "each targets what it was given");
        }
        CHECK(items[0].action == @selector(sortItem:) && items[1].action == @selector(sortItem:), "the sort action");
        CHECK(items[0].keyEquivalent.length == 0 && items[1].keyEquivalent.length == 0, "no key equivalent");
        if (items.count == 3) {
            CHECK([items[2].title isEqualToString:@"Undo Sort"], "Undo Sort last");
            CHECK(items[2].action == @selector(undoItem:), "the undo action");
            CHECK([items[2].keyEquivalent isEqualToString:@"z"] &&
                      items[2].keyEquivalentModifierMask == NSEventModifierFlagCommand,
                  "showing Cmd+Z");
        }
    }
}

void testActions() {
    g_context = "actions";
    SortMenuTarget *target = [[SortMenuTarget alloc] init];
    NSArray<NSMenuItem *> *items = itemsFor(target, true, ColumnSortState::Enabled, markOn("builtin.title", false, true));
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@"Columns"];
    menu.autoenablesItems = NO;
    for (NSMenuItem *item in items) [menu addItem:item];
    [menu performActionForItemAtIndex:1];
    [menu performActionForItemAtIndex:0];
    [menu performActionForItemAtIndex:2];
    CHECK(target.sorts.size() == 2 && target.sorts[0] == SimPlaylistHeaderSortTagDescending &&
              target.sorts[1] == SimPlaylistHeaderSortTagAscending,
          "each sort item with its own tag");
    CHECK_EQ(target.undos, 1, "Undo Sort once");

    g_context = "actions: new items each call";
    NSArray<NSMenuItem *> *again = itemsFor(target, true, ColumnSortState::Enabled, std::nullopt);
    CHECK(again.count == 2 && again[0] != items[0], "a new item each call, for another menu");
}

}  // namespace

int main() {
    @autoreleasepool {
        [NSApplication sharedApplication];
        testItems();
        testActions();
    }
    TEST_MAIN_END();
}
