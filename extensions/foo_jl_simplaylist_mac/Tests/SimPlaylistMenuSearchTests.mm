//
//  SimPlaylistMenuSearchTests.mm
//  foo_simplaylist_mac
//
//  The main-menu walk Cmd+Shift+F's last step runs (SimPlaylistMenuSearch.h), on menus made here: an item matches when
//  its title has "search" in it, in any case, anywhere in the title, and it has an action, enabled or not; the walk looks
//  one level down, in each top item's submenu, in menu order, and never at a top item or deeper; the first match is the
//  one that runs, and is the first the probe's M8 step logs, as both go through the same walk; a stop ends it. Each case
//  is the walk as it was in SimPlaylistView's performKeyEquivalent:. Run by Scripts/build.sh.
//
//  U2-3 (unified-search design 2.5, S29) and S37 (H5): searchPageStep, the registry of jl_search elements and which one
//  counts in a window (its view in that window, the window visible, nothing on the way up hidden, the element still
//  alive), Cmd+F in jl_search's field (isSearchKeyEquivalent) and the Cmd+Shift+F shortcut (isSearchPageShortcut). The
//  windows here are never ordered in: their visibility is a property the test sets.
//
//  S43: Back's key (isBackKey, isDeleteKeyEvent), its element in a window (backOwner) and its steps (backStep); and for a
//  navigation (K6), which elements the user can reach (searchReachable, anySearchReachable) and which one runs it from a
//  panel (navigationOwner; the order itself is Tests/BrowserLinksTests.cpp's).
//
// TEST_FRAMEWORKS: AppKit

#import <AppKit/AppKit.h>
#import "../src/UI/SimPlaylistMenuSearch.h"
#import "TestHarness.h"

#include <string>
#include <vector>

// A window whose isVisible the test sets, so nothing is put on screen.
@interface MenuSearchTestWindow : NSWindow
@property (nonatomic) BOOL shown;
@end

@implementation MenuSearchTestWindow
- (BOOL)isVisible {
    return self.shown;
}
@end

// A jl_search as the registry sees it: a view, and how often its field was focused.
@interface MenuSearchTestOwner : NSObject <SimPlaylistSearchFieldOwner>
@property (nonatomic, strong, nullable) NSView *view;
@property (nonatomic) int focused;
@end

@implementation MenuSearchTestOwner
- (NSView *)searchFieldOwnerView {
    return self.view;
}
- (void)focusField {
    self.focused++;
}
@end

// A jl_search that can go back: whether the Browser holds its Show, and how often it was asked to.
@interface MenuSearchTestBackOwner : MenuSearchTestOwner
@property (nonatomic) BOOL held;
@end

@implementation MenuSearchTestBackOwner
- (BOOL)canGoBackFromBrowser {
    return self.held;
}
- (void)backFromBrowser {
}
@end

// One that goes to an album or artist, as every jl_search does, with whether its page was asked for in vain.
@interface MenuSearchTestNavigator : MenuSearchTestBackOwner
@property (nonatomic) BOOL pageUnanswered;
@property (nonatomic) NSInteger pageAsked;  // how often: jl_search's answer forgets the page once the element is seen
@end

@implementation MenuSearchTestNavigator
- (BOOL)pageUnanswered {
    self.pageAsked++;
    return _pageUnanswered;
}
- (void)navigateTo:(const BrowserLinks::Navigation &)navigation {
}
@end

using namespace simplaylist;

namespace {

MenuSearchTestWindow *testWindow(BOOL shown) {
    MenuSearchTestWindow *window = [[MenuSearchTestWindow alloc] initWithContentRect:NSMakeRect(0, 0, 400, 300)
                                                                           styleMask:NSWindowStyleMaskTitled
                                                                             backing:NSBackingStoreBuffered
                                                                               defer:YES];
    window.releasedWhenClosed = NO;
    window.shown = shown;
    return window;
}

NSEvent *keyEvent(NSString *characters, NSEventModifierFlags flags, NSEventType type = NSEventTypeKeyDown,
                  BOOL repeat = NO) {
    return [NSEvent keyEventWithType:type
                            location:NSZeroPoint
                       modifierFlags:flags
                           timestamp:0
                        windowNumber:0
                             context:nil
                          characters:characters
         charactersIgnoringModifiers:characters
                           isARepeat:repeat
                             keyCode:3];
}

NSString *keyText(unichar key) {
    return [NSString stringWithCharacters:&key length:1];
}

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

    {
        g_context = "searchPageStep (design S37)";
        CHECK(searchPageStep(true, false) == SearchPageStep::FocusField, "a jl_search in the window: its field");
        CHECK(searchPageStep(true, true) == SearchPageStep::FocusField, "one after the shell was asked: its field");
        CHECK(searchPageStep(false, false) == SearchPageStep::RequestPage, "none: ask the shell for its page");
        CHECK(searchPageStep(false, true) == SearchPageStep::CoreSearch, "still none after that: the core's search item");
    }

    {
        g_context = "the key equivalent";
        CHECK(isSearchKeyEquivalent(keyEvent(@"f", NSEventModifierFlagCommand)), "Cmd+F");
        CHECK(isSearchKeyEquivalent(keyEvent(@"F", NSEventModifierFlagCommand | NSEventModifierFlagCapsLock)),
              "Cmd+F with Caps Lock");
        CHECK(!isSearchKeyEquivalent(keyEvent(@"f", NSEventModifierFlagCommand | NSEventModifierFlagShift)), "not Cmd+Shift+F");
        CHECK(!isSearchKeyEquivalent(keyEvent(@"f", NSEventModifierFlagCommand | NSEventModifierFlagOption)), "not Cmd+Option+F");
        CHECK(!isSearchKeyEquivalent(keyEvent(@"f", 0)), "not F alone");
        CHECK(!isSearchKeyEquivalent(keyEvent(@"g", NSEventModifierFlagCommand)), "not Cmd+G");
        CHECK(!isSearchKeyEquivalent(nil), "no event");
    }

    {
        g_context = "the shortcut (design S37)";
        CHECK(isSearchPageShortcut(keyEvent(@"F", NSEventModifierFlagCommand | NSEventModifierFlagShift)), "Cmd+Shift+F");
        CHECK(isSearchPageShortcut(keyEvent(@"f", NSEventModifierFlagCommand | NSEventModifierFlagShift)),
              "Cmd+Shift+F with a lowercase f");
        CHECK(isSearchPageShortcut(keyEvent(@"F", NSEventModifierFlagCommand | NSEventModifierFlagShift |
                                                      NSEventModifierFlagCapsLock)),
              "Cmd+Shift+F with Caps Lock");
        CHECK(!isSearchPageShortcut(keyEvent(@"f", NSEventModifierFlagCommand)), "not Cmd+F");
        CHECK(!isSearchPageShortcut(keyEvent(@"F", NSEventModifierFlagCommand | NSEventModifierFlagShift |
                                                       NSEventModifierFlagOption)),
              "not Cmd+Shift+Option+F");
        CHECK(!isSearchPageShortcut(keyEvent(@"F", NSEventModifierFlagShift)), "not Shift+F");
        CHECK(!isSearchPageShortcut(keyEvent(@"G", NSEventModifierFlagCommand | NSEventModifierFlagShift)),
              "not Cmd+Shift+G");
        CHECK(!isSearchPageShortcut(nil), "no event");
    }

    {
        g_context = "Back's key (S43)";
        NSString *del = keyText(NSDeleteCharacter), *back = keyText(NSBackspaceCharacter);
        NSString *forward = keyText(NSDeleteFunctionKey);
        CHECK(isBackKey(keyEvent(del, 0)), "Backspace");
        CHECK(isBackKey(keyEvent(back, 0)), "as its other character");
        for (NSEventModifierFlags flags : {NSEventModifierFlagCommand, NSEventModifierFlagShift, NSEventModifierFlagOption,
                                           NSEventModifierFlagControl}) {
            CHECK(isBackKey(keyEvent(del, flags)), "with any modifier");
        }
        CHECK(!isBackKey(keyEvent(del, 0, NSEventTypeKeyDown, YES)), "not its repeat");
        CHECK(!isBackKey(keyEvent(del, 0, NSEventTypeKeyUp)), "not its key-up");
        CHECK(!isBackKey(keyEvent(forward, 0)), "not forward delete");
        CHECK(!isBackKey(keyEvent(@"a", 0)), "not a letter");
        CHECK(!isBackKey(nil), "no event");
        CHECK(isDeleteKeyEvent(keyEvent(forward, NSEventModifierFlagCommand), true), "forward delete, when asked for");
        CHECK(isDeleteKeyEvent(keyEvent(del, 0, NSEventTypeKeyDown, YES), true), "a repeat");
        CHECK(isDeleteKeyEvent(keyEvent(del, 0, NSEventTypeKeyUp), true), "a key-up");
        CHECK(!isDeleteKeyEvent(keyEvent(@"", 0), true), "a dead key, with no character");
        CHECK(!isDeleteKeyEvent(nil, true), "no event");
    }

    {
        g_context = "backStep (S43)";
        CHECK(backStep(true, true, false) == BackStep::Back, "the element in sight: back");
        CHECK(backStep(true, false, false) == BackStep::RequestPage, "on a hidden page: ask the shell");
        CHECK(backStep(true, true, true) == BackStep::Back, "shown when asked: back");
        CHECK(backStep(true, false, true) == BackStep::Nothing, "not shown when asked: nothing");
        CHECK(backStep(false, false, false) == BackStep::Nothing, "no element: the shell isn't asked");
        CHECK(backStep(false, false, true) == BackStep::Nothing, "its Show gone meanwhile: nothing");
    }

    {
        g_context = "backOwner (S43)";
        MenuSearchTestWindow *window = testWindow(YES);
        MenuSearchTestWindow *other = testWindow(YES);
        NSView *page = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 400, 300)];
        [window.contentView addSubview:page];
        MenuSearchTestOwner *plain = [[MenuSearchTestOwner alloc] init];
        MenuSearchTestBackOwner *first = [[MenuSearchTestBackOwner alloc] init];
        MenuSearchTestBackOwner *second = [[MenuSearchTestBackOwner alloc] init];
        for (MenuSearchTestOwner *each in @[plain, first, second]) {
            each.view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 200, 100)];
            [page addSubview:each.view];
            registerSearchFieldOwner(each);
        }
        CHECK(backOwner(window) == nil, "no Show held: none");
        second.held = YES;
        CHECK(backOwner(window) == second, "the one whose Show is held, not the first in sight");
        CHECK(backOwner(other) == nil, "another window: none");
        CHECK(backOwner(nil) == nil, "no window: none");
        page.hidden = YES;
        CHECK(backOwner(window) == second, "on a hidden page too");
        CHECK(!searchFieldOwnerShowsIn(second.view, window), "which the step sees as hidden");
        [second.view removeFromSuperview];
        CHECK(backOwner(window) == nil, "out of the window: none");
        [page removeFromSuperview];
    }

    {
        g_context = "the registry (S29)";
        MenuSearchTestWindow *window = testWindow(YES);
        MenuSearchTestWindow *other = testWindow(YES);
        CHECK(visibleSearchFieldOwner(window) == nil, "nothing registered for this window: none");
        CHECK(visibleSearchFieldOwner(nil) == nil, "no window: none");

        MenuSearchTestOwner *owner = [[MenuSearchTestOwner alloc] init];
        registerSearchFieldOwner(owner);
        CHECK(visibleSearchFieldOwner(window) == nil, "registered, its view not loaded: none");

        NSView *page = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 400, 300)];
        owner.view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 200, 100)];
        [page addSubview:owner.view];
        CHECK(visibleSearchFieldOwner(window) == nil, "its view in no window: none");
        [window.contentView addSubview:page];
        CHECK(visibleSearchFieldOwner(window) == owner, "in the window, the window visible: it");
        CHECK(visibleSearchFieldOwner(other) == nil, "another window: none");
        window.shown = NO;
        CHECK(visibleSearchFieldOwner(window) == nil, "the window not visible: none");
        window.shown = YES;
        page.hidden = YES;
        CHECK(visibleSearchFieldOwner(window) == nil, "a hidden ancestor, as a shell page out of sight: none");
        page.hidden = NO;
        owner.view.hidden = YES;
        CHECK(visibleSearchFieldOwner(window) == nil, "its view hidden: none");
        owner.view.hidden = NO;
        CHECK(visibleSearchFieldOwner(window) == owner, "shown again: it");
        owner.view.frame = NSMakeRect(0, 0, 200, 0);
        CHECK(visibleSearchFieldOwner(window) == nil, "collapsed to no height, as a pane dragged shut: none");
        owner.view.frame = NSMakeRect(500, 0, 200, 100);
        CHECK(visibleSearchFieldOwner(window) == nil, "clipped away by its page: none");
        owner.view.frame = NSMakeRect(0, 0, 200, 100);
        CHECK(visibleSearchFieldOwner(window) == owner, "back in view: it");

        // Two in one window: the first registered the user can see.
        MenuSearchTestOwner *second = [[MenuSearchTestOwner alloc] init];
        second.view = [[NSView alloc] initWithFrame:NSMakeRect(0, 100, 200, 100)];
        [window.contentView addSubview:second.view];
        registerSearchFieldOwner(second);
        registerSearchFieldOwner(second);
        CHECK(visibleSearchFieldOwner(window) == owner, "two: the first that shows");
        page.hidden = YES;
        CHECK(visibleSearchFieldOwner(window) == second, "the first hidden: the second");
        page.hidden = NO;

        // Eight more, registered in reverse creation order: always registration order, never a hash table's (a random
        // order passes this once in 8! runs).
        NSMutableArray<MenuSearchTestOwner *> *row = [NSMutableArray array];
        for (int i = 0; i < 8; i++) {
            MenuSearchTestOwner *each = [[MenuSearchTestOwner alloc] init];
            each.view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 10, 10)];
            [window.contentView addSubview:each.view];
            [row addObject:each];
        }
        for (NSInteger i = 7; i >= 0; i--) registerSearchFieldOwner(row[i]);
        page.hidden = YES;
        second.view.hidden = YES;
        bool ordered = true;
        for (NSInteger i = 7; i >= 0; i--) {
            if (visibleSearchFieldOwner(window) != row[i]) ordered = false;
            row[i].view.hidden = YES;
        }
        CHECK(ordered, "eight more: each in the order they registered");
        CHECK(visibleSearchFieldOwner(window) == nil, "all hidden: none");
        page.hidden = NO;
        second.view.hidden = NO;
        for (MenuSearchTestOwner *each in row) [each.view removeFromSuperview];
        [row removeAllObjects];
        CHECK(visibleSearchFieldOwner(window) == owner, "the eight out of the window: the first again");

        // The registry holds them weakly: an element released is gone from it, though its view stays in the window.
        __weak MenuSearchTestOwner *gone = nil;
        NSView *left = nil;
        @autoreleasepool {
            MenuSearchTestOwner *brief = [[MenuSearchTestOwner alloc] init];
            brief.view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 10, 10)];
            [other.contentView addSubview:brief.view];
            registerSearchFieldOwner(brief);
            CHECK(visibleSearchFieldOwner(other) == brief, "the other window's own");
            left = brief.view;
            gone = brief;
        }
        CHECK(gone == nil, "the element released");
        CHECK(left.window == other, "its view still in the window");
        CHECK(visibleSearchFieldOwner(other) == nil, "released: none");
        [left removeFromSuperview];
        [second.view removeFromSuperview];
        [page removeFromSuperview];
        CHECK(visibleSearchFieldOwner(window) == nil, "both views out of the window: none");
    }

    g_context = "which elements a navigation can reach";
    @autoreleasepool {
        MenuSearchTestWindow *window = testWindow(YES);
        MenuSearchTestWindow *other = testWindow(YES);
        const auto element = [](NSView *parent) {
            MenuSearchTestNavigator *made = [[MenuSearchTestNavigator alloc] init];
            made.view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 100, 100)];
            [parent addSubview:made.view];
            registerSearchFieldOwner(made);
            return made;
        };
        CHECK(!anySearchReachable(true), "none registered: none");
        MenuSearchTestNavigator *unloaded = [[MenuSearchTestNavigator alloc] init];
        CHECK(!searchReachable(unloaded, true), "one whose view isn't loaded: no");
        NSView *page = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 200, 200)];
        [window.contentView addSubview:page];
        MenuSearchTestNavigator *first = element(page);
        CHECK(searchReachable(first, true), "on screen with a Browser panel: yes");
        CHECK(!searchReachable(first, false), "on screen with none, so nothing would bring one up: no");
        CHECK_EQ(first.pageAsked, 0, "neither asks for the page's answer, which would make it forget");
        page.hidden = YES;
        CHECK(searchReachable(first, false), "on a hidden page of a visible window: the shell can show it");
        first.pageUnanswered = YES;
        CHECK(!searchReachable(first, false), "but not once its page was asked for in vain");
        first.pageAsked = 0;
        CHECK(searchReachable(first, true), "while a Browser panel shows, it counts");
        first.pageUnanswered = NO;
        window.shown = NO;
        CHECK(!searchReachable(first, false) && !searchReachable(first, true), "in a closed window: no");
        CHECK_EQ(first.pageAsked, 0, "and none of these asks");
        window.shown = YES;
        CHECK(anySearchReachable(false), "and any reachable one makes links live");
        MenuSearchTestOwner *plain = [[MenuSearchTestOwner alloc] init];
        plain.view = page;
        CHECK(!searchReachable(plain, true), "an owner that doesn't navigate: no");
        CHECK(!searchReachable(nil, true), "nor nil");

        g_context = "which element runs a navigation";
        page.hidden = NO;
        MenuSearchTestNavigator *second = element(window.contentView);
        MenuSearchTestNavigator *far = element(other.contentView);
        NSView *embedded = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 50, 50)];
        [second.view addSubview:embedded];
        NSView *panel = [[NSView alloc] initWithFrame:NSMakeRect(200, 0, 50, 50)];
        [window.contentView addSubview:panel];
        CHECK(navigationOwner(embedded, true, true) == second, "the one that embeds the panel");
        CHECK(navigationOwner(panel, false, true) == first, "from a plain panel, the first seen in its window");
        page.hidden = YES;
        CHECK(navigationOwner(panel, false, true) == second, "not one on a hidden page while another shows");
        far.held = YES;
        CHECK(navigationOwner(panel, true, true) == far, "from a panel showing the Browser, the one whose Show it holds");
        CHECK(navigationOwner(panel, false, true) == second, "from a plain one, its own window's first");
        second.view.hidden = YES;
        CHECK(navigationOwner(panel, false, true) == first, "with none seen there, the first in it");
        [first.view removeFromSuperview];
        [second.view removeFromSuperview];
        CHECK(navigationOwner(panel, false, true) == far, "with none there, the holder elsewhere");
        CHECK(navigationOwner(panel, false, false) == nil, "none reachable: none");
        [far.view removeFromSuperview];
        [page removeFromSuperview];
        [panel removeFromSuperview];
    }

    }
    TEST_MAIN_END();
}
