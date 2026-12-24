//
//  SimPlaylistTrackMenuTests.mm
//  foo_simplaylist_mac
//
//  The track context menu's own items (SimPlaylistTrackMenu.h), window-less, with a fake source standing in for
//  SimPlaylistContextMenu, its commands and its host, and a block for the host's commands and a decorator's action.
//  The mode-0 snapshot (p7-design W16): with Browsing off the titles, separators and order are the ones 7e6fc44's
//  SimPlaylistContextMenu.mm built, the Sort submenu's titles, tags and patterns with them, in each of its shapes (one
//  track or a selection, Sort enabled, disabled or hidden, with and without the Display Style item, with reload progress
//  rows, Focus Playing Now enabled or not, no host command); the source is read in 7e6fc44's order, each once, Focus
//  Playing Now after the host's commands. With Browsing on (W16, K14) the same menu under Show in Browser and a
//  separator, the item showing Option+Return, and in the Browser's own panel neither Show in Browser nor Remove (S43,
//  K1); each item's action reaches the source. The Go to items (K6): first, with their separator, above Show in Browser;
//  each left out with no title; their titles are core/simplaylist/BrowserLinks.h's for the fake's clicked track, a cut one included.
//  The Go to submenu (S48): its items, their order and separator, what each hands its action; none for a track with nothing.
//  The radio of the track's own source (S50): last of the Go to items, for one track alone, disabled as the source says.
//  Run by Scripts/build.sh.
//
// TEST_DEPS: src/UI/SimPlaylistTrackMenu.mm
// TEST_FRAMEWORKS: AppKit

#import <AppKit/AppKit.h>
#import "../src/UI/SimPlaylistTrackMenu.h"
#include "simplaylist/BrowserLinks.h"
#include "../src/Core/CoreNames.h"
#import "TestHarness.h"

#include <string>
#include <vector>

// The clicked track's album and artist, for the Go to items: linksLive as with Browsing on and an element that can be
// reached, clickedIndex -1 for a click on empty space.
@interface FakeTrackMenuSource : NSObject <SimPlaylistTrackMenuSource>
@property (nonatomic) BOOL linksLive;
@property (nonatomic) NSInteger clickedIndex;
@property (nonatomic, copy) NSString *album;
@property (nonatomic, copy) NSString *artist;
@property (nonatomic, copy) NSArray<SimPlaylistGoToTag *> *tags;
@property (nonatomic, copy) NSArray<SimPlaylistSourceItem *> *sources;
@property (nonatomic) BOOL showsShowInBrowser;
@property (nonatomic) BOOL showsRemove;
@property (nonatomic, copy) NSArray<NSString *> *progress;
@property (nonatomic) PlaylistSortMenu sortMenu;
@property (nonatomic) BOOL hasStyleItem;
@property (nonatomic) BOOL focusEnabled;
@end

@implementation FakeTrackMenuSource {
@public
    std::vector<std::string> _reads;   // what the menu asked, in order
    std::vector<std::string> _clicks;  // the actions that reached the source, in order
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _progress = @[];
        _showsRemove = YES;
        _sortMenu = PlaylistSortMenuEnabled;
        _hasStyleItem = YES;
        _focusEnabled = YES;
    }
    return self;
}

// As SimPlaylistController+Links.mm makes them.
- (NSString *)titleOfKind:(BrowserLinks::LinkKind)kind {
    if (!_linksLive || _clickedIndex < 0) return nil;
    LocalGroups::Fields fields;
    fields.album = _album.UTF8String ?: "";
    fields.artist = _artist.UTF8String ?: "";
    const std::string title = BrowserLinks::goToTitle(kind, BrowserLinks::linkTarget(kind, fields).label);
    return title.empty() ? nil : [NSString stringWithUTF8String:title.c_str()] ?: @"";
}

- (NSString *)trackMenuGoToAlbumTitle {
    _reads.push_back("album");
    return [self titleOfKind:BrowserLinks::LinkKind::Album];
}

- (NSString *)trackMenuGoToArtistTitle {
    _reads.push_back("artist");
    return [self titleOfKind:BrowserLinks::LinkKind::Artist];
}

- (NSArray<SimPlaylistGoToTag *> *)trackMenuGoToTags {
    _reads.push_back("tags");
    return _linksLive && _clickedIndex >= 0 && _tags ? _tags : @[];
}

- (NSArray<SimPlaylistSourceItem *> *)trackMenuSourceItems {
    _reads.push_back("sources");
    return _linksLive && _clickedIndex >= 0 && _sources ? _sources : @[];
}

- (void)goToSourceClicked:(NSMenuItem *)sender {
    SimPlaylistSourceItem *item = sender.representedObject;
    _clicks.push_back(std::string(SourceRelations::relationKind(item.relation)) + ":" + item.provider.UTF8String);
}

- (void)goToTagClicked:(NSMenuItem *)sender {
    SimPlaylistGoToTag *tag = sender.representedObject;
    _clicks.push_back(std::string(TagValues::kindName(*BrowserLinks::tagKind(tag.kind))) + ":" + tag.value.UTF8String);
}

- (void)goToAlbumClicked:(NSMenuItem *)sender {
    _clicks.push_back("album");
}

- (void)goToArtistClicked:(NSMenuItem *)sender {
    _clicks.push_back("artist");
}

- (BOOL)trackMenuShowsShowInBrowser {
    _reads.push_back("show");
    return _showsShowInBrowser;
}

- (BOOL)trackMenuShowsRemove {
    _reads.push_back("remove");
    return _showsRemove;
}

- (NSArray<NSString *> *)trackMenuReloadProgressTitles {
    _reads.push_back("progress");
    return _progress;
}

- (PlaylistSortMenu)trackMenuSortMenu {
    _reads.push_back("sort");
    return _sortMenu;
}

- (NSMenuItem *)trackMenuDisplayStyleItem {
    _reads.push_back("style");
    if (!_hasStyleItem) return nil;
    NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:@"Display Style" action:nil keyEquivalent:@""];
    item.submenu = [[NSMenu alloc] initWithTitle:@"Display Style"];
    return item;
}

- (BOOL)trackMenuFocusPlayingNowEnabled {
    _reads.push_back("focus");
    return _focusEnabled;
}

- (void)showInBrowserClicked:(NSMenuItem *)sender {
    _clicks.push_back("show");
}

- (void)reloadInfoClicked:(NSMenuItem *)sender {
    _clicks.push_back("reload");
}

- (void)removeSelectedTracksClicked:(NSMenuItem *)sender {
    _clicks.push_back("remove");
}

- (void)sortMenuItemClicked:(NSMenuItem *)sender {
    _clicks.push_back("sort " + std::to_string((long)sender.tag));
}

- (void)focusPlayingNowClicked:(NSMenuItem *)sender {
    _clicks.push_back("focus");
}

@end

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

// The items as titles joined by " | ", a separator as "-".
std::string titlesOf(NSMenu *menu) {
    std::string joined;
    for (NSMenuItem *item in menu.itemArray) {
        if (!joined.empty()) joined += " | ";
        joined += item.isSeparatorItem ? "-" : item.title.UTF8String;
    }
    return joined;
}

std::string joined(const std::vector<std::string> &parts) {
    std::string out;
    for (const std::string &part : parts) {
        if (!out.empty()) out += " ";
        out += part;
    }
    return out;
}

// What the host's commands and a decorator's action put in the menu, in place of the SDK's.
void hostCommands(NSMenu *menu) {
    [menu addItem:[[NSMenuItem alloc] initWithTitle:@"Host A" action:nil keyEquivalent:@""]];
    [menu addItem:[NSMenuItem separatorItem]];
    [menu addItem:[[NSMenuItem alloc] initWithTitle:@"Host B" action:nil keyEquivalent:@""]];
    [menu addItem:[[NSMenuItem alloc] initWithTitle:@"Decorator C" action:nil keyEquivalent:@""]];
}

NSMenu *build(FakeTrackMenuSource *source, NSUInteger selectedCount) {
    return [SimPlaylistTrackMenu menuWithSource:source
                                  selectedCount:selectedCount
                                   hostCommands:^(NSMenu *menu) {
        source->_reads.push_back("host");
        hostCommands(menu);
    }];
}

NSMenuItem *itemTitled(NSMenu *menu, NSString *title) {
    for (NSMenuItem *item in menu.itemArray) {
        if ([item.title isEqualToString:title]) return item;
    }
    return nil;
}

// The titles 7e6fc44's SimPlaylistContextMenu.mm built around the host's commands: its reload section, its Sort and
// Display Style section, the host's commands and the decorators', then Focus Playing Now. With the host block above.
const char *const k7e6fc44Menu =
    "Reload Info | Remove | - | Sort | Display Style | - | Host A | - | Host B | Decorator C | - | Focus Playing Now";
const char *const k7e6fc44SortTitles =
    "Sort by disc and track number | Sort by... | Randomize | Reverse | Sort by album | Sort by artist | "
    "Sort by file path | Sort by title | Sort by track number";
// Each Sort entry's action and pattern, as 7e6fc44 tagged them.
struct SortEntry {
    NSInteger action;
    const char *pattern;  // nullptr for none
};
const SortEntry k7e6fc44SortEntries[] = {
    {kSortActionPattern, "$num(%discnumber%,3)$num(%tracknumber%,4)"},
    {kSortActionPrompt, nullptr},
    {kSortActionRandomize, nullptr},
    {kSortActionReverse, nullptr},
    {kSortActionPattern, "%album%"},
    {kSortActionPattern, "%artist%"},
    {kSortActionPattern, "%path%"},
    {kSortActionPattern, "%title%"},
    {kSortActionPattern, "%tracknumber%"},
};

// The Sort submenu's entries against 7e6fc44's: titles, then each one's tag (with the selection flag when selectionOnly),
// pattern, enabled state, target and action.
void checkSortSubmenu(NSMenuItem *sortItem, FakeTrackMenuSource *source, BOOL selectionOnly, BOOL enabled) {
    CHECK(sortItem.submenu != nil, "the Sort item has a submenu");
    NSMenu *submenu = sortItem.submenu;
    CHECK_STR(titlesOf(submenu), k7e6fc44SortTitles, "the Sort entries, 7e6fc44's");
    CHECK(!submenu.autoenablesItems, "no autoenabling in the submenu");
    const size_t count = sizeof(k7e6fc44SortEntries) / sizeof(k7e6fc44SortEntries[0]);
    CHECK_EQ(submenu.numberOfItems, (NSInteger)count, "nine entries");
    for (size_t i = 0; i < count && (NSInteger)i < submenu.numberOfItems; i++) {
        NSMenuItem *entry = [submenu itemAtIndex:(NSInteger)i];
        const SortEntry &want = k7e6fc44SortEntries[i];
        CHECK_EQ(entry.tag, want.action | (selectionOnly ? kSortSelectionOnlyFlag : 0), "its tag");
        NSString *pattern = [entry.representedObject isKindOfClass:[NSString class]] ? entry.representedObject : nil;
        CHECK_STR(pattern ? pattern.UTF8String : "(none)", want.pattern ? want.pattern : "(none)", "its pattern");
        CHECK(entry.enabled == enabled, "enabled as the Sort state says");
        CHECK(entry.target == source && entry.action == @selector(sortMenuItemClicked:), "it reaches the source's sort action");
    }
}

void testMode0Snapshot() {
    g_context = "Browsing off: 7e6fc44's menu";
    FakeTrackMenuSource *source = [[FakeTrackMenuSource alloc] init];
    NSMenu *menu = build(source, 1);
    CHECK_STR(titlesOf(menu), k7e6fc44Menu, "titles, separators and order as 7e6fc44's");
    CHECK(!menu.autoenablesItems, "no autoenabling");
    CHECK_STR(joined(source->_reads), "album artist sources tags show remove progress sort style host focus",
              "read in 7e6fc44's order, each once (the Browsing reads first, new), Focus Playing Now after the host's commands");
    NSMenuItem *reload = itemTitled(menu, @"Reload Info");
    NSMenuItem *remove = itemTitled(menu, @"Remove");
    NSMenuItem *focus = itemTitled(menu, @"Focus Playing Now");
    CHECK(reload.target == source && reload.action == @selector(reloadInfoClicked:) && reload.enabled, "Reload Info");
    CHECK(remove.target == source && remove.action == @selector(removeSelectedTracksClicked:) && remove.enabled, "Remove");
    CHECK(focus.target == source && focus.action == @selector(focusPlayingNowClicked:) && focus.enabled,
          "Focus Playing Now, enabled as the source says");
    for (NSMenuItem *item in menu.itemArray) {
        CHECK(item.keyEquivalent.length == 0, "no key equivalent on any item");
    }
    checkSortSubmenu(itemTitled(menu, @"Sort"), source, NO, YES);
    CHECK(itemTitled(menu, @"Show in Browser") == nil, "no Show in Browser");

    g_context = "Browsing off: a selection";
    FakeTrackMenuSource *selection = [[FakeTrackMenuSource alloc] init];
    NSMenu *selected = build(selection, 2);
    CHECK_STR(titlesOf(selected),
              "Reload Info | Remove | - | Sort Selection | Display Style | - | Host A | - | Host B | Decorator C | - | "
              "Focus Playing Now",
              "two tracks: Sort Selection");
    checkSortSubmenu(itemTitled(selected, @"Sort Selection"), selection, YES, YES);

    g_context = "Browsing off: Sort disabled";
    FakeTrackMenuSource *locked = [[FakeTrackMenuSource alloc] init];
    locked.sortMenu = PlaylistSortMenuDisabled;
    NSMenu *lockedMenu = build(locked, 1);
    CHECK_STR(titlesOf(lockedMenu), k7e6fc44Menu, "the same titles");
    checkSortSubmenu(itemTitled(lockedMenu, @"Sort"), locked, NO, NO);

    g_context = "Browsing off: Sort hidden, with and without the Display Style item";
    FakeTrackMenuSource *hidden = [[FakeTrackMenuSource alloc] init];
    hidden.sortMenu = PlaylistSortMenuHidden;
    CHECK_STR(titlesOf(build(hidden, 1)),
              "Reload Info | Remove | - | Display Style | - | Host A | - | Host B | Decorator C | - | Focus Playing Now",
              "the style item alone, with its separator");
    hidden.hasStyleItem = NO;
    CHECK_STR(titlesOf(build(hidden, 1)), "Reload Info | Remove | - | Host A | - | Host B | Decorator C | - | Focus Playing Now",
              "neither: no section and no separator");
    FakeTrackMenuSource *noStyle = [[FakeTrackMenuSource alloc] init];
    noStyle.hasStyleItem = NO;
    CHECK_STR(titlesOf(build(noStyle, 1)),
              "Reload Info | Remove | - | Sort | - | Host A | - | Host B | Decorator C | - | Focus Playing Now",
              "Sort alone, with its separator");

    g_context = "Browsing off: reload progress, Focus Playing Now disabled, no host command";
    FakeTrackMenuSource *busy = [[FakeTrackMenuSource alloc] init];
    busy.progress = @[@"Reloading: 1 / 4", @"Reloading: 0 / 2"];
    busy.focusEnabled = NO;
    NSMenu *busyMenu = [SimPlaylistTrackMenu menuWithSource:busy selectedCount:1 hostCommands:^(NSMenu *) {
    }];
    CHECK_STR(titlesOf(busyMenu),
              "Reload Info | Remove | Reloading: 1 / 4 | Reloading: 0 / 2 | - | Sort | Display Style | - | - | Focus Playing Now",
              "a row for each reload after Remove; with no host command the two separators meet, as at 7e6fc44");
    NSMenuItem *row = itemTitled(busyMenu, @"Reloading: 1 / 4");
    CHECK(row && !row.enabled && row.action == nil, "a progress row is disabled and does nothing");
    CHECK(!itemTitled(busyMenu, @"Focus Playing Now").enabled, "Focus Playing Now disabled, as the source says");
}

void testMode1() {
    g_context = "Browsing on: Show in Browser first";
    FakeTrackMenuSource *source = [[FakeTrackMenuSource alloc] init];
    source.showsShowInBrowser = YES;
    NSMenu *menu = build(source, 3);
    const std::string selectionMenu =
        "Reload Info | Remove | - | Sort Selection | Display Style | - | Host A | - | Host B | Decorator C | - | "
        "Focus Playing Now";
    CHECK_STR(titlesOf(menu), "Show in Browser | - | " + selectionMenu, "Show in Browser and a separator, then the rest");
    CHECK_STR(joined(source->_reads), "album artist sources tags show remove progress sort style host focus", "read in the same order");
    NSMenuItem *show = [menu itemAtIndex:0];
    CHECK(show.target == source && show.action == @selector(showInBrowserClicked:), "it reaches the source's Show action");
    CHECK(show.enabled, "enabled");
    CHECK_STR(show.keyEquivalent.UTF8String, "\r", "it shows Return");
    CHECK_EQ((long)(show.keyEquivalentModifierMask & NSEventModifierFlagDeviceIndependentFlagsMask),
             (long)NSEventModifierFlagOption, "with Option alone");
    checkSortSubmenu(itemTitled(menu, @"Sort Selection"), source, YES, YES);

    g_context = "Browsing on: the Browser's own panel";
    FakeTrackMenuSource *browser = [[FakeTrackMenuSource alloc] init];
    browser.showsRemove = NO;
    browser.progress = @[@"Reloading: 1 / 4"];
    CHECK_STR(titlesOf(build(browser, 1)),
              "Reload Info | Reloading: 1 / 4 | - | Sort | Display Style | - | Host A | - | Host B | Decorator C | - | "
              "Focus Playing Now",
              "no Remove and no Show in Browser, the rest as it is");
}

// The Go to items (S43, K6).
void testGoToItems() {
    const std::string rest = std::string("Show in Browser | - | ") + k7e6fc44Menu;
    const auto menuFor = [](NSString *album, NSString *artist) {
        FakeTrackMenuSource *source = [[FakeTrackMenuSource alloc] init];
        source.showsShowInBrowser = YES;
        source.linksLive = YES;
        source.clickedIndex = 3;
        source.album = album;
        source.artist = artist;
        return source;
    };
    g_context = "the Go to items";
    FakeTrackMenuSource *both = menuFor(@"First Light", @"The Examples");
    NSMenu *menu = build(both, 1);
    CHECK_STR(titlesOf(menu), "Go to Album \"First Light\" | Go to Artist \"The Examples\" | - | " + rest,
              "first, then their separator, then Show in Browser");
    NSMenuItem *album = [menu itemAtIndex:0], *artist = [menu itemAtIndex:1];
    CHECK(album.enabled && artist.enabled && album.keyEquivalent.length == 0 && artist.keyEquivalent.length == 0,
          "enabled, with no key");
    CHECK([NSApp sendAction:album.action to:album.target from:album] && [NSApp sendAction:artist.action to:artist.target from:artist],
          "sent");
    CHECK_STR(joined(both->_clicks), "album artist", "each to its own action");

    g_context = "a Go to item left out";
    CHECK_STR(titlesOf(build(menuFor(@"", @"The Examples"), 1)), "Go to Artist \"The Examples\" | - | " + rest, "no album");
    CHECK_STR(titlesOf(build(menuFor(@"First Light", @""), 1)), "Go to Album \"First Light\" | - | " + rest, "no artist");
    CHECK_STR(titlesOf(build(menuFor(@"", @""), 1)), rest, "neither: no separator either");
    FakeTrackMenuSource *empty = menuFor(@"First Light", @"The Examples");
    empty.clickedIndex = -1;
    CHECK_STR(titlesOf(build(empty, 1)), rest, "a click on empty space: neither");
    FakeTrackMenuSource *none = menuFor(@"First Light", @"The Examples");
    none.linksLive = NO;
    none.showsShowInBrowser = NO;
    CHECK_STR(titlesOf(build(none, 1)), k7e6fc44Menu, "Browsing off, or no element: 7e6fc44's menu");

    g_context = "a long album";
    NSString *fifty = [[@"" stringByPaddingToLength:49 withString:@"a" startingAtIndex:0] stringByAppendingString:@"\u00E9"];
    NSMenu *cut = build(menuFor([fifty stringByAppendingString:@"\u00E8"], @""), 1);
    CHECK_STR([cut itemAtIndex:0].title.UTF8String, std::string("Go to Album \"") + fifty.UTF8String + "\u2026\"",
              "51 characters: cut after the 50th, a two-byte one, and valid");
    CHECK_STR([build(menuFor(fifty, @""), 1) itemAtIndex:0].title.UTF8String,
              std::string("Go to Album \"") + fifty.UTF8String + "\"", "50: whole");
}

SimPlaylistGoToTag *tagOf(BrowserLinks::LinkKind kind, const char *label, NSString *value) {
    NSString *title = @(BrowserLinks::goToTitle(kind, label).c_str());
    return [[SimPlaylistGoToTag alloc] initWithTitle:title kind:kind value:value];
}

// The Go to submenu (S48).
void testGoToTags() {
    using BrowserLinks::LinkKind;
    SimPlaylistGoToTag *year = tagOf(LinkKind::Year, "2001", @""), *bpm = tagOf(LinkKind::Bpm, "128 BPM", @"");
    NSArray<SimPlaylistGoToTag *> *genres =
        @[tagOf(LinkKind::Genre, "House", @"House"), tagOf(LinkKind::Genre, "Deep House", @" Deep  House"),
          tagOf(LinkKind::Genre, "Dub", @"Dub")];
    const auto menuFor = [](NSArray<SimPlaylistGoToTag *> *tags) {
        FakeTrackMenuSource *source = [[FakeTrackMenuSource alloc] init];
        source.linksLive = YES;
        source.clickedIndex = 3;
        source.album = @"First Light";
        source.artist = @"The Examples";
        source.tags = tags;
        return source;
    };
    const std::string first = "Go to Album \"First Light\" | Go to Artist \"The Examples\" | ";
    g_context = "the Go to submenu";
    FakeTrackMenuSource *all = menuFor([@[year, bpm] arrayByAddingObjectsFromArray:genres]);
    NSMenu *menu = build(all, 1);
    CHECK_STR(titlesOf(menu), first + "Go to | - | " + k7e6fc44Menu, "one item after the two, whatever is in it");
    NSMenu *into = [menu itemAtIndex:2].submenu;
    CHECK([menu itemAtIndex:2].enabled && into != nil, "enabled, with a submenu");
    CHECK_STR(titlesOf(into), "Year 2001 | 128 BPM | - | Genre \"House\" | Genre \"Deep House\" | Genre \"Dub\"",
              "the year and the BPM, then each genre");
    for (NSMenuItem *item in into.itemArray) {
        if (item.separatorItem) continue;
        CHECK(item.enabled && [NSApp sendAction:item.action to:item.target from:item], "sent");
    }
    CHECK_STR(joined(all->_clicks), "year: bpm: genre:House genre: Deep  House genre:Dub", "each with its kind and its value as the tag has it");

    g_context = "a part of it left out";
    CHECK_STR(titlesOf([build(menuFor(@[bpm]), 1) itemAtIndex:2].submenu), "128 BPM", "one alone: no separator");
    CHECK_STR(titlesOf([build(menuFor(genres), 1) itemAtIndex:2].submenu),
              "Genre \"House\" | Genre \"Deep House\" | Genre \"Dub\"", "genres alone: no separator");
    CHECK_STR(titlesOf(build(menuFor(@[]), 1)), first + "- | " + k7e6fc44Menu, "none: no Go to");
    FakeTrackMenuSource *tagsAlone = menuFor(@[year]);
    tagsAlone.album = tagsAlone.artist = @"";
    CHECK_STR(titlesOf(build(tagsAlone, 1)), std::string("Go to | - | ") + k7e6fc44Menu, "alone it has the separator too");
    FakeTrackMenuSource *dead = menuFor(@[year]);
    dead.linksLive = NO;
    CHECK_STR(titlesOf(build(dead, 1)), k7e6fc44Menu, "links not live: none of the three");
}

void testActions() {
    g_context = "each item's action reaches the source";
    FakeTrackMenuSource *source = [[FakeTrackMenuSource alloc] init];
    source.showsShowInBrowser = YES;
    NSMenu *menu = build(source, 1);
    for (NSString *title in @[@"Show in Browser", @"Reload Info", @"Remove", @"Focus Playing Now"]) {
        NSMenuItem *item = itemTitled(menu, title);
        CHECK([NSApp sendAction:item.action to:item.target from:item], "sent");
    }
    NSMenuItem *reverse = [itemTitled(menu, @"Sort").submenu itemAtIndex:3];
    CHECK([NSApp sendAction:reverse.action to:reverse.target from:reverse], "sent");
    CHECK_STR(joined(source->_clicks), "show reload remove focus sort 3", "in order, Reverse with its tag");
}

SimPlaylistSourceItem *sourceItem(SourceRelations::Relation relation, NSString *title, BOOL enabled) {
    return [[SimPlaylistSourceItem alloc] initWithTitle:title provider:@"{GUID}" relation:relation enabled:enabled];
}

// The track's own source's radio (S50), album and artist (S51).
void testSourceItems() {
    using SourceRelations::Relation;
    const auto menuFor = [](BOOL enabled) {
        FakeTrackMenuSource *source = [[FakeTrackMenuSource alloc] init];
        source.linksLive = YES;
        source.clickedIndex = 3;
        source.album = @"First Light";
        source.artist = @"The Examples";
        source.tags = @[tagOf(BrowserLinks::LinkKind::Year, "2001", @"")];
        source.sources = @[sourceItem(Relation::Radio, @"TIDAL Track Radio", enabled)];
        return source;
    };
    const std::string first = "Go to Album \"First Light\" | Go to Artist \"The Examples\" | Go to | ";
    g_context = "the source's radio";
    FakeTrackMenuSource *source = menuFor(YES);
    NSMenu *menu = build(source, 1);
    CHECK_STR(titlesOf(menu), first + "TIDAL Track Radio | - | " + k7e6fc44Menu, "after the Go to items, before their separator");
    NSMenuItem *radio = itemTitled(menu, @"TIDAL Track Radio");
    CHECK(radio.enabled, "enabled");
    CHECK([NSApp sendAction:radio.action to:radio.target from:radio], "sent");
    CHECK_STR(joined(source->_clicks), "radio:{GUID}", "with its provider and what it is");

    g_context = "a source signed out";
    CHECK(!itemTitled(build(menuFor(NO), 1), @"TIDAL Track Radio").enabled, "there, disabled");

    g_context = "a selection of two";
    CHECK(itemTitled(build(menuFor(YES), 2), @"TIDAL Track Radio") == nil, "a radio is one track's");

    g_context = "the source's album and artist";
    FakeTrackMenuSource *linked = menuFor(YES);
    linked.sources = @[sourceItem(Relation::Album, @"Go to Album \"First Light\" on TIDAL", YES),
                       sourceItem(Relation::Artist, @"Go to Artist \"The Examples\" on TIDAL", YES),
                       sourceItem(Relation::Radio, @"TIDAL Track Radio", YES)];
    const std::string both = "Go to Album \"First Light\" | Go to Album \"First Light\" on TIDAL | "
                             "Go to Artist \"The Examples\" | Go to Artist \"The Examples\" on TIDAL | Go to | ";
    NSMenu *four = build(linked, 1);
    CHECK_STR(titlesOf(four), both + "TIDAL Track Radio | - | " + k7e6fc44Menu, "each under Local's, the radio last");
    for (NSString *title in @[@"Go to Album \"First Light\"", @"Go to Album \"First Light\" on TIDAL",
                              @"Go to Artist \"The Examples\" on TIDAL"]) {
        NSMenuItem *item = itemTitled(four, title);
        CHECK([NSApp sendAction:item.action to:item.target from:item], "sent");
    }
    CHECK_STR(joined(linked->_clicks), "album album:{GUID} artist:{GUID}", "Local's item stays Local's");
    CHECK(itemTitled(build(linked, 2), @"Go to Album \"First Light\" on TIDAL") != nil, "there for a selection, as Local's");

    g_context = "a radio alone";
    FakeTrackMenuSource *alone = menuFor(YES);
    alone.album = @"";
    alone.artist = @"";
    alone.tags = @[];
    CHECK_STR(titlesOf(build(alone, 1)), std::string("TIDAL Track Radio | - | ") + k7e6fc44Menu, "with its separator");
}

}  // namespace

int main() {
    @autoreleasepool {
        // The actions go through NSApp, as a chosen item's do.
        [NSApplication sharedApplication];
        testMode0Snapshot();
        testMode1();
        testGoToItems();
        testGoToTags();
        testSourceItems();
        testActions();
    }
    TEST_MAIN_END();
}
