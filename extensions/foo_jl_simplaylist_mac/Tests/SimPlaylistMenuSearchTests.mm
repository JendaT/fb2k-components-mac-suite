//
//  SimPlaylistMenuSearchTests.mm
//  foo_simplaylist_mac
//
//  The main-menu walk Cmd+F runs (SimPlaylistMenuSearch.h), on menus made here: an item matches when its title has
//  "search" in it, in any case, anywhere in the title, and it has an action, enabled or not; the walk looks one level
//  down, in each top item's submenu, in menu order, and never at a top item or deeper; the first match is the one Cmd+F
//  runs, and is the first the probe's M8 step logs, as both go through the same walk; a stop ends it. Each case is the
//  walk as it was in SimPlaylistView's performKeyEquivalent:. Run by Scripts/build.sh.
//
// TEST_FRAMEWORKS: AppKit

#import <AppKit/AppKit.h>
#import "../src/UI/SimPlaylistMenuSearch.h"
#import "TestHarness.h"

#include <string>
#include <vector>

using namespace simplaylist;

namespace {

#define CHECK_STR(actual, expected, what)                                        \
    do {                                                                         \
        g_checks++;                                                              \
        const std::string chk_a = (actual), chk_e = (expected);                  \
        if (chk_a != chk_e) {                                                    \
            FAIL_AT(__FILE__, __LINE__, "%s: got \"%s\", expected \"%s\"", what, \
                    chk_a.c_str(), chk_e.c_str());                               \
        }                                                                        \
    } while (0)

// An item with this title, and an action unless action is nil.
NSMenuItem *item(NSString *title, SEL action) {
    return [[NSMenuItem alloc] initWithTitle:title action:action keyEquivalent:@""];
}

NSMenuItem *item(NSString *title) {
    return item(title, @selector(performSearch:));
}

// A top item with this title whose submenu holds items, in order.
NSMenuItem *topItem(NSString *title, NSArray<NSMenuItem *> *items) {
    NSMenuItem *top = [[NSMenuItem alloc] initWithTitle:title action:nil keyEquivalent:@""];
    NSMenu *submenu = [[NSMenu alloc] initWithTitle:title];
    for (NSMenuItem *each in items) [submenu addItem:each];
    top.submenu = submenu;
    return top;
}

NSMenu *menuOf(NSArray<NSMenuItem *> *topItems) {
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@"Main"];
    for (NSMenuItem *each in topItems) [menu addItem:each];
    return menu;
}

// What the walk visits, in order, as "Menu/Title" joined by " | "; what firstSearchMenuItem gives, as the same.
std::string named(NSMenuItem *_Nullable found) {
    if (!found) return "nil";
    return std::string(found.menu.title.UTF8String) + "/" + found.title.UTF8String;
}

std::string visited(NSMenu *_Nullable menu) {
    __block std::string out;
    eachSearchMenuItem(menu, ^(NSMenuItem *found, BOOL *) {
        if (!out.empty()) out += " | ";
        out += named(found);
    });
    return out;
}

// The first the walk visits: what the probe's M8 step logs first.
std::string firstVisited(NSMenu *_Nullable menu) {
    __block std::string out = "nil";
    eachSearchMenuItem(menu, ^(NSMenuItem *found, BOOL *) {
        if (out == "nil") out = named(found);
    });
    return out;
}

}  // namespace

int main(void) {
    @autoreleasepool {

    {
        g_context = "no menu, or nothing in it";
        CHECK(firstSearchMenuItem(nil) == nil, "no main menu: none");
        CHECK_STR(visited(nil), "", "no main menu: nothing visited");
        CHECK(firstSearchMenuItem(menuOf(@[])) == nil, "an empty menu: none");
        NSMenu *noSubmenus = menuOf(@[item(@"Search"), item(@"Edit", nil)]);
        CHECK(firstSearchMenuItem(noSubmenus) == nil, "top items with no submenus: none, a matching title or not");
        CHECK_STR(visited(noSubmenus), "", "nothing visited");
    }

    {
        g_context = "the title rule";
        CHECK(isSearchMenuItem(item(@"Search")), "Search");
        CHECK(isSearchMenuItem(item(@"Search...")), "Search... (the title as the host writes it)");
        CHECK(isSearchMenuItem(item(@"SEARCH")), "any case");
        CHECK(isSearchMenuItem(item(@"Quick search")), "anywhere in the title");
        CHECK(isSearchMenuItem(item(@"Research")), "inside a word too: a substring, not a word");
        CHECK(!isSearchMenuItem(item(@"Find")), "another word: no");
        CHECK(!isSearchMenuItem(item(@"Sea rch")), "split: no");
        CHECK(!isSearchMenuItem(item(@"")), "no title: no");
        CHECK(!isSearchMenuItem(item(@"Search", nil)), "no action: no");
        NSMenuItem *disabled = item(@"Search");
        disabled.enabled = NO;
        CHECK(isSearchMenuItem(disabled), "disabled: still a match, as the walk doesn't read enabled (D45)");
    }

    {
        g_context = "one level down";
        NSMenuItem *deeper = [[NSMenuItem alloc] initWithTitle:@"More" action:nil keyEquivalent:@""];
        NSMenu *deeperMenu = [[NSMenu alloc] initWithTitle:@"More"];
        [deeperMenu addItem:item(@"Search deeper")];
        deeper.submenu = deeperMenu;
        NSMenuItem *searchTop = topItem(@"Search", @[item(@"Open")]);
        searchTop.action = @selector(performSearch:);
        NSMenu *menu = menuOf(@[searchTop, topItem(@"Edit", @[deeper, item(@"Find")])]);
        CHECK(firstSearchMenuItem(menu) == nil, "a top item, or an item two levels down, is never one");
        CHECK_STR(visited(menu), "", "nothing visited");

        [menu.itemArray[1].submenu addItem:item(@"Search...")];
        CHECK_STR(named(firstSearchMenuItem(menu)), "Edit/Search...", "one level down: found");
    }

    {
        g_context = "menu order";
        NSMenu *menu = menuOf(@[
            topItem(@"File", @[item(@"Open"), item(@"Search folder", nil), item(@"Search files")]),
            topItem(@"Edit", @[item(@"Find"), item(@"Search..."), item(@"Search again")]),
            topItem(@"Library", @[item(@"Search library")]),
        ]);
        CHECK_STR(visited(menu), "File/Search files | Edit/Search... | Edit/Search again | Library/Search library",
                  "every match, by top item and then by item, skipping one with no action");
        CHECK_STR(named(firstSearchMenuItem(menu)), "File/Search files", "the first is the one Cmd+F runs");
        CHECK_STR(firstVisited(menu), named(firstSearchMenuItem(menu)), "the first the probe logs is the same item");

        NSMenu *editFirst = menuOf(@[
            topItem(@"Edit", @[item(@"Search...")]),
            topItem(@"File", @[item(@"Search files")]),
        ]);
        CHECK_STR(named(firstSearchMenuItem(editFirst)), "Edit/Search...", "the order of the top items decides");
    }

    {
        g_context = "a stop ends the walk";
        NSMenu *menu = menuOf(@[
            topItem(@"File", @[item(@"Search files"), item(@"Search folders")]),
            topItem(@"Edit", @[item(@"Search...")]),
        ]);
        __block int visits = 0;
        eachSearchMenuItem(menu, ^(NSMenuItem *, BOOL *stop) {
            visits++;
            if (visits == 2) *stop = YES;
        });
        CHECK_EQ(visits, 2, "stopped at the second, inside the first submenu, and the next submenu not walked");
    }

    }
    TEST_MAIN_END();
}
