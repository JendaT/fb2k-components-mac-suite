//
//  KindStyleTests.cpp
//  foo_simplaylist_mac
//
//  Core/KindStyle.h (display-profiles design A.2-A.4, A.9): the kind of a panel (role:browser, the Browser by the owner
//  key with Browsing on and off, Now Playing, linked, the role over the mark, no playlist), and which reads each answer
//  makes; the style pin (jl_style first, the kind's key, -1, a missing key and values out of range); the welcome rule;
//  the linked set from the kinds key (other families ignored, an unknown detail counted, either case); the reader's map
//  (first read, same text, another text with the same set, a changed set); and the adopt's settings (the style only, the
//  look's keys too after a welcome session ended, none when nothing differs). A2b (A.5): what a menu choice stores from a
//  Main, linked or search view panel, with and without jl_style, "Same as Playlists" among them; the menu's kind line and
//  check; Preferences' kind pop-ups (items, values, writes) and the styles in use that enable the options (M1); the search
//  strip's icons (H6); the welcome sheet's Begin rule and when a session ends (I2).
//  Pure C++, compiled standalone; run by Scripts/build.sh.
//

#include "../src/Core/KindStyle.h"
#include "TestHarness.h"

#include <optional>
#include <string>
#include <vector>

using namespace simplaylist;

namespace {

const PlaylistRef kA = *PlaylistRef::parse("11111111-2222-3333-4444-555555555555");
const PlaylistRef kB = *PlaylistRef::parse("AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE");
const PlaylistRef kC = *PlaylistRef::parse("01234567-89AB-CDEF-0123-456789ABCDEF");

// What the callables saw: each read, counted.
struct Reads {
    bool on = false;
    std::optional<PlaylistRef> browser;
    std::optional<PlaylistRef> nowPlaying;
    std::optional<PlaylistRef> linked;
    std::optional<PlaylistRef> saved;  // marked radio:*
    bool radio = false;                // the Browser holds one
    int radioReads = 0;
    int browsingReads = 0;
    int browserReads = 0;
    int nowPlayingReads = 0;
    int linkedReads = 0;

    PlaylistKind kindOf(KindRoleBind role, const std::optional<PlaylistRef> &shown) {
        return panelKind(
            role, shown,
            [&] {
                browsingReads++;
                return on;
            },
            [&] {
                browserReads++;
                return browser;
            },
            [&] {
                radioReads++;
                return radio;
            },
            [&](const PlaylistRef &ref) {
                linkedReads++;
                return linked == ref ? PlaylistKind::Linked : saved == ref ? PlaylistKind::Radio : PlaylistKind::Main;
            },
            [&] {
                nowPlayingReads++;
                return nowPlaying;
            });
    }
};

void testKindOfPanel() {
    g_context = "role:browser";
    {
        Reads r;
        CHECK(r.kindOf(KindRoleBind::Browser, kA) == PlaylistKind::Search, "a role:browser panel is Search");
        CHECK(r.kindOf(KindRoleBind::Browser, std::nullopt) == PlaylistKind::Search, "with nothing on screen too");
        r.linked = kA;
        CHECK(r.kindOf(KindRoleBind::Browser, kA) == PlaylistKind::Search, "its playlist marked linked: still Search");
        CHECK_EQ(r.browserReads + r.linkedReads + r.nowPlayingReads + r.radioReads, 0, "Browsing off: only that read");
    }

    g_context = "role:nowplaying";
    {
        Reads r;
        r.linked = kA;
        r.on = true;
        CHECK(r.kindOf(KindRoleBind::NowPlaying, kA) == PlaylistKind::Main, "a role:nowplaying panel is Main");
        CHECK_EQ(r.browsingReads + r.browserReads + r.linkedReads + r.nowPlayingReads, 0, "no read");
    }

    g_context = "no playlist";
    {
        Reads r;
        CHECK(r.kindOf(KindRoleBind::None, std::nullopt) == PlaylistKind::Main, "Main");
        CHECK_EQ(r.browsingReads + r.browserReads + r.linkedReads + r.nowPlayingReads, 0, "no read");
    }

    g_context = "the Browser by its owner key";
    {
        Reads r;
        r.browser = kA;
        r.on = true;
        CHECK(r.kindOf(KindRoleBind::None, kA) == PlaylistKind::Search, "Browsing on: the owner's playlist is Search");
        CHECK_EQ(r.browserReads, 1, "one owner read");
        CHECK_EQ(r.linkedReads, 0, "Search before the mark is looked at");
        CHECK(r.kindOf(KindRoleBind::None, kB) == PlaylistKind::Main, "another playlist is Main");
        r.on = false;
        r.browserReads = 0;
        CHECK(r.kindOf(KindRoleBind::None, kA) == PlaylistKind::Main, "Browsing off: the same playlist is Main");
        CHECK_EQ(r.browserReads, 0, "Browsing off: no owner read");
        r.on = true;
        r.browser.reset();
        CHECK(r.kindOf(KindRoleBind::None, kA) == PlaylistKind::Main, "no owner recorded: Main");
    }

    g_context = "linked";
    {
        Reads r;
        r.linked = kB;
        CHECK(r.kindOf(KindRoleBind::None, kB) == PlaylistKind::Linked, "a marked playlist is Linked");
        CHECK_EQ(r.browserReads + r.nowPlayingReads, 0, "Browsing off: no owner read");
        CHECK(r.kindOf(KindRoleBind::None, kC) == PlaylistKind::Main, "an unmarked one is Main");
        r.on = true;
        r.browser = kA;
        r.nowPlaying = kC;
        r.browserReads = 0;
        r.nowPlayingReads = 0;
        CHECK(r.kindOf(KindRoleBind::None, kB) == PlaylistKind::Linked, "Browsing on, neither role: Linked");
        CHECK_EQ(r.browserReads, 1, "the Browser's owner read");
        CHECK_EQ(r.nowPlayingReads, 1, "Now Playing's owner read, for a marked playlist");
        r.nowPlayingReads = 0;
        CHECK(r.kindOf(KindRoleBind::None, kC) == PlaylistKind::Main, "Now Playing unmarked: Main");
        CHECK_EQ(r.nowPlayingReads, 0, "an unmarked playlist reads no Now Playing owner");
    }

    g_context = "the role over the mark";
    {
        Reads r;
        r.on = true;
        r.linked = kA;
        r.browser = kA;
        CHECK(r.kindOf(KindRoleBind::None, kA) == PlaylistKind::Search, "the Browser marked linked: Search");
        r.browser = kB;
        r.nowPlaying = kA;
        CHECK(r.kindOf(KindRoleBind::None, kA) == PlaylistKind::Main, "Now Playing marked linked: Main");
        r.on = false;
        CHECK(r.kindOf(KindRoleBind::None, kA) == PlaylistKind::Linked, "Browsing off: no role, so Linked");
    }

    g_context = "a radio (S50)";
    {
        Reads r;
        r.browser = kA;
        r.radio = true;
        CHECK(r.kindOf(KindRoleBind::Browser, kA) == PlaylistKind::Search, "Browsing off: a role:browser panel is Search");
        CHECK(r.kindOf(KindRoleBind::None, kA) == PlaylistKind::Main, "and the Browser's playlist Main");
        CHECK_EQ(r.radioReads + r.browserReads, 0, "with no radio and no owner read");
        r.on = true;
        CHECK(r.kindOf(KindRoleBind::Browser, kA) == PlaylistKind::Radio, "the Browser holds one: its role panel is Radio");
        CHECK(r.kindOf(KindRoleBind::None, kA) == PlaylistKind::Radio, "and any other panel on it");
        r.radioReads = 0;
        CHECK(r.kindOf(KindRoleBind::None, kB) == PlaylistKind::Main, "another playlist isn't");
        CHECK(r.kindOf(KindRoleBind::NowPlaying, kB) == PlaylistKind::Main, "nor Now Playing");
        CHECK_EQ(r.radioReads, 0, "and neither asks");
        r.radio = false;
        CHECK(r.kindOf(KindRoleBind::Browser, kA) == PlaylistKind::Search, "none held any more: Search");
        r.saved = kB;
        CHECK(r.kindOf(KindRoleBind::None, kB) == PlaylistKind::Radio, "a saved one, by its mark");
        r.nowPlaying = kB;
        CHECK(r.kindOf(KindRoleBind::None, kB) == PlaylistKind::Main, "marked, but Now Playing: Main");
        r.on = false;
        CHECK(r.kindOf(KindRoleBind::None, kB) == PlaylistKind::Radio, "Browsing off: by its mark");
    }
    CHECK(browserKindTurns(PlaylistKind::Search, true) && browserKindTurns(PlaylistKind::Radio, false), "came and went");
    CHECK(!browserKindTurns(PlaylistKind::Search, false) && !browserKindTurns(PlaylistKind::Radio, true), "as it was");
    CHECK(!browserKindTurns(PlaylistKind::Main, true) && !browserKindTurns(PlaylistKind::Linked, true), "no Browser panel");
}

void testStylePin() {
    g_context = "acceptedKindStyle";
    CHECK_EQ(acceptedKindStyle(-1, 1), -1, "-1 is Same as Playlists");
    CHECK_EQ(acceptedKindStyle(0, 1), 0, "List");
    CHECK_EQ(acceptedKindStyle(1, -1), 1, "Rows");
    CHECK_EQ(acceptedKindStyle(2, -1), 2, "Grid");
    CHECK_EQ(acceptedKindStyle(3, 1), 1, "3 reads as the default");
    CHECK_EQ(acceptedKindStyle(-2, -1), -1, "-2 reads as the default");
    CHECK_EQ(acceptedKindStyle(INT64_MAX, 1), 1, "a large value reads as the default");
    CHECK_EQ(acceptedKindStyle(INT64_MIN, -1), -1, "a large negative one too");
    CHECK(!kindStylePin(-1).has_value(), "-1 pins nothing");
    CHECK(kindStylePin(2) == std::optional<DisplayStyle>(kDisplayStyleGrid), "2 pins Grid");

    g_context = "resolveKindPin";
    int reads = 0;
    int64_t stored = 1;
    auto read = [&](PlaylistKind) {
        reads++;
        return acceptedKindStyle(stored, 1);
    };
    {
        const KindPin pin = resolveKindPin(std::nullopt, PlaylistKind::Main, read);
        CHECK(!pin.style && pin.from == StylePinFrom::None && pin.kind == PlaylistKind::Main, "Main: no pin");
        CHECK_EQ(reads, 0, "Main reads no kind key");
    }
    {
        const KindPin pin = resolveKindPin(std::nullopt, PlaylistKind::Linked, read);
        CHECK(pin.style == std::optional<DisplayStyle>(kDisplayStyleRows), "Linked, its key at 1: Rows");
        CHECK(pin.from == StylePinFrom::Kind, "from the kind");
        CHECK_EQ(reads, 1, "one kind key read");
    }
    {
        reads = 0;
        const KindPin pin = resolveKindPin(kDisplayStyleList, PlaylistKind::Linked, read);
        CHECK(pin.style == std::optional<DisplayStyle>(kDisplayStyleList), "jl_style first");
        CHECK(pin.from == StylePinFrom::Layout, "from the layout");
        CHECK(pin.kind == PlaylistKind::Linked, "the kind still said");
        CHECK_EQ(reads, 0, "jl_style: no kind key read");
    }
    {
        stored = -1;
        const KindPin pin = resolveKindPin(std::nullopt, PlaylistKind::Search, read);
        CHECK(!pin.style && pin.from == StylePinFrom::None, "Same as Playlists: no pin");
        CHECK(pin.kind == PlaylistKind::Search, "Search");
        CHECK(!pinnedAwayFromMain(pin), "the welcome sheet previews it");
    }
    {
        stored = 7;
        const KindPin pin = resolveKindPin(std::nullopt, PlaylistKind::Linked, read);
        CHECK(pin.style == std::optional<DisplayStyle>(kDisplayStyleRows), "out of range: Linked's default, Rows");
        CHECK(pinnedAwayFromMain(pin), "the welcome sheet leaves it alone");
    }
    {
        // A missing key: the caller's read gives the default it was handed.
        const KindPin pin = resolveKindPin(std::nullopt, PlaylistKind::Search, [](PlaylistKind) {
            return acceptedKindStyle(kKindStyleSameAsPlaylists, kKindStyleSameAsPlaylists);
        });
        CHECK(!pin.style, "Search's default: Same as Playlists");
    }
    CHECK(std::string(kindName(PlaylistKind::Linked)) == "linked", "kindName");
    CHECK(std::string(stylePinFromName(StylePinFrom::Layout)) == "layout", "stylePinFromName");
}

void testLinkedSet() {
    g_context = "markedPlaylists";
    const std::string text = "11111111-2222-3333-4444-555555555555 linked:traktor\n"
                             "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee linked:somethingnew\n"
                             "01234567-89AB-CDEF-0123-456789ABCDEF other:thing\n"
                             "# a comment\n"
                             "not a line\n";
    const auto linked = markedPlaylists(text).linked;
    CHECK_EQ(linked.size(), 2, "two linked marks");
    CHECK(linked.count(kA) == 1, "linked:traktor");
    CHECK(linked.count(kB) == 1, "an unknown detail, lower case GUID");
    CHECK(linked.count(kC) == 0, "another family is ignored");
    CHECK(markedPlaylists(text).radio.empty(), "no radio among them");
    CHECK(markedPlaylists("") == MarkedPlaylists{}, "no marks");
    const auto radios = markedPlaylists("01234567-89AB-CDEF-0123-456789ABCDEF radio:tidal\n");
    CHECK(radios.radio.count(kC) == 1 && radios.linked.empty(), "radio:tidal (S50)");

    g_context = "KindsMap";
    KindsMap map;
    CHECK(!map.read(), "nothing read yet");
    CHECK(map.take("") == KindsMap::Take::First, "the first read");
    CHECK(map.read() && map.kindOf(kA) == PlaylistKind::Main, "read, nothing linked");
    CHECK(map.take("") == KindsMap::Take::Same, "the same text");
    CHECK(map.take(text) == KindsMap::Take::Changed, "marks came");
    CHECK(map.kindOf(kA) == PlaylistKind::Linked && map.kindOf(kB) == PlaylistKind::Linked && map.kindOf(kC) == PlaylistKind::Main, "A and B linked");
    CHECK(map.take(text) == KindsMap::Take::Same, "the same text again");
    CHECK(map.take(text + "# another comment\n") == KindsMap::Take::Unchanged, "another text, the same set");
    CHECK(map.take("11111111-2222-3333-4444-555555555555 linked:traktor\n") == KindsMap::Take::Changed, "B unmarked");
    CHECK(map.kindOf(kB) == PlaylistKind::Main, "B no longer linked");
    CHECK(map.take("") == KindsMap::Take::Changed, "cleared");
    CHECK_EQ(map.linkedCount(), 0, "none linked");
    CHECK(map.take("11111111-2222-3333-4444-555555555555 radio:tidal\n") == KindsMap::Take::Changed, "a radio saved");
    CHECK(map.kindOf(kA) == PlaylistKind::Radio, "Radio");
    CHECK(map.take("11111111-2222-3333-4444-555555555555 linked:tidal\n"
                   "11111111-2222-3333-4444-555555555555 radio:tidal\n") == KindsMap::Take::Changed, "and linked since");
    CHECK(map.kindOf(kA) == PlaylistKind::Linked, "Linked wins over Radio");
}

void testAdopt() {
    g_context = "adoptedSettings";
    SimPlaylistSettings current;
    current.displayStyle = kDisplayStyleList;
    current.displaySize = 1;
    current.rowHeight = 22;
    current.headerHeight = 28;
    current.gridTileSize = 1;
    current.headerPattern = "shown";
    SimPlaylistSettings folded = current;
    CHECK(!adoptedSettings(current, folded, false), "nothing differs");
    CHECK(!adoptedSettings(current, folded, true), "nothing differs, a session ended or not");

    folded.headerPattern = "stored since";
    folded.displayStyle = kDisplayStyleRows;
    folded.displaySize = 2;
    folded.rowHeight = 26;
    folded.headerHeight = 32;
    folded.gridTileSize = 2;
    {
        const auto next = adoptedSettings(current, folded, false);
        CHECK(next.has_value(), "a style to adopt");
        CHECK_EQ(next->displayStyle, kDisplayStyleRows, "the incoming style");
        CHECK(next->headerPattern == "shown", "any other field as shown: its SettingsChanged still finds it");
        CHECK_EQ(next->displaySize, 1, "the size as shown");
        CHECK_EQ(next->gridTileSize, 1, "the tile size as shown");
    }
    {
        const auto next = adoptedSettings(current, folded, true);
        CHECK(next.has_value(), "a welcome session ended");
        CHECK_EQ(next->displayStyle, kDisplayStyleRows, "the incoming style");
        CHECK_EQ(next->displaySize, 2, "the look's size back as stored");
        CHECK_DOUBLE_EQ(next->rowHeight, 26, "its row height");
        CHECK_DOUBLE_EQ(next->headerHeight, 32, "its header height");
        CHECK_EQ(next->gridTileSize, 2, "the tile size as stored");
        CHECK(next->headerPattern == "shown", "any other field as shown");
    }
    {
        SimPlaylistSettings sameStyle = folded;
        sameStyle.displayStyle = kDisplayStyleList;
        CHECK(!adoptedSettings(current, sameStyle, false), "the same style, no session ended: nothing");
        const auto next = adoptedSettings(current, sameStyle, true);
        CHECK(next.has_value() && next->displaySize == 2, "the same style, a session ended: the look goes back");
    }
}

// The writes as "key=value" joined by commas, the key by DisplayStyleKey's name.
std::string writesText(const std::vector<DisplayStyleKeyWrite> &writes) {
    static const char *const kNames[] = {"display_style", "header_display_style", "rows_group_headers", "grid_tile_size",
                                         "linked_display_style", "search_display_style", "radio_display_style"};
    std::string text;
    for (const DisplayStyleKeyWrite &write : writes) {
        text += (text.empty() ? "" : ",") + std::string(kNames[(int)write.key]) + "=" + std::to_string(write.value);
    }
    return text;
}

KindPin pinOf(PlaylistKind kind, std::optional<DisplayStyle> style, StylePinFrom from) {
    KindPin pin;
    pin.kind = kind;
    pin.style = style;
    pin.from = from;
    return pin;
}

// A2b (display-profiles design A.5): what a menu choice stores from each kind of panel, with jl_style and without.
void testMenuWrites() {
    g_context = "menu writes: Main as before";
    for (std::size_t i = 0; i < kDisplayStyleChoiceCount; i++) {
        const std::vector<DisplayStyleKeyWrite> before = panelChoiceKeyWrites(kDisplayStyleChoices[i], std::nullopt);
        CHECK(writesText(panelChoiceKeyWrites((long)i, std::nullopt, PlaylistKind::Main)) == writesText(before),
              kDisplayStyleChoices[i].title);
    }
    CHECK(writesText(panelChoiceKeyWrites(7, std::nullopt, PlaylistKind::Main)) == "display_style=2,grid_tile_size=1",
          "Medium Tiles on Main: display_style and the tile size");

    g_context = "menu writes: a kind's style to its key, the option global";
    CHECK(writesText(panelChoiceKeyWrites(7, std::nullopt, PlaylistKind::Linked)) ==
              "linked_display_style=2,grid_tile_size=1",
          "Medium Tiles on a linked panel (K5)");
    CHECK(writesText(panelChoiceKeyWrites(4, std::nullopt, PlaylistKind::Search)) ==
              "search_display_style=1,rows_group_headers=1",
          "Rows with group headers on the search view");
    CHECK(writesText(panelChoiceKeyWrites(2, std::nullopt, PlaylistKind::Linked)) ==
              "linked_display_style=0,header_display_style=2",
          "Inline on a linked panel");
    for (std::size_t i = 0; i < kDisplayStyleChoiceCount; i++) {
        for (PlaylistKind kind : {PlaylistKind::Linked, PlaylistKind::Search, PlaylistKind::Radio}) {
            const std::vector<DisplayStyleKeyWrite> writes = panelChoiceKeyWrites((long)i, std::nullopt, kind);
            bool noMain = writes.size() == 2;
            for (const DisplayStyleKeyWrite &write : writes) noMain = noMain && write.key != DisplayStyleKey::DisplayStyle;
            CHECK(noMain, "two writes, never display_style");
            CHECK(!writes.empty() && writes.front().key == *kindStyleKey(kind) &&
                      writes.front().value == kDisplayStyleChoices[i].style,
                  "the style to the kind's key");
        }
    }

    g_context = "menu writes: Same as Playlists";
    CHECK(writesText(panelChoiceKeyWrites(kStyleChoiceSameAsPlaylists, std::nullopt, PlaylistKind::Linked)) ==
              "linked_display_style=-1",
          "-1 to the linked key alone");
    CHECK(writesText(panelChoiceKeyWrites(kStyleChoiceSameAsPlaylists, std::nullopt, PlaylistKind::Search)) ==
              "search_display_style=-1",
          "-1 to the search key alone");
    CHECK(panelChoiceKeyWrites(kStyleChoiceSameAsPlaylists, std::nullopt, PlaylistKind::Main).empty(), "nothing on Main");
    CHECK(panelChoiceKeyWrites(kStyleChoiceSameAsPlaylists, kDisplayStyleRows, PlaylistKind::Linked).empty(),
          "nothing with jl_style");

    g_context = "menu writes: jl_style as before";
    for (PlaylistKind kind : {PlaylistKind::Main, PlaylistKind::Linked, PlaylistKind::Search, PlaylistKind::Radio}) {
        for (std::size_t i = 0; i < kDisplayStyleChoiceCount; i++) {
            CHECK(writesText(panelChoiceKeyWrites((long)i, kDisplayStyleGrid, kind)) ==
                      writesText(panelChoiceKeyWrites(kDisplayStyleChoices[i], kDisplayStyleGrid)),
                  kDisplayStyleChoices[i].title);
        }
    }
    CHECK(writesText(panelChoiceKeyWrites(8, kDisplayStyleGrid, PlaylistKind::Linked)) == "grid_tile_size=2",
          "a jl_style Grid linked panel: the option alone");

    g_context = "menu writes: out of range";
    for (long choice : {-1L, kStyleChoiceSameAsPlaylists + 1, 99L}) {
        CHECK(panelChoiceKeyWrites(choice, std::nullopt, PlaylistKind::Linked).empty(), "nothing");
    }

    g_context = "the menu's kind line";
    CHECK(std::string(kindTitle(PlaylistKind::Linked)) == "Linked playlists", "Linked's title");
    CHECK(std::string(kindTitle(PlaylistKind::Search)) == "Search view", "the search view's");
    CHECK(std::string(kindTitle(PlaylistKind::Radio)) == "Radios", "the radios'");
    CHECK(kindTitle(PlaylistKind::Main) == nullptr, "none for Main");
    CHECK(!kindStyleKey(PlaylistKind::Main), "Main has no kind key");
    CHECK(menuSetsKindStyle(pinOf(PlaylistKind::Linked, kDisplayStyleRows, StylePinFrom::Kind)), "a linked panel in Rows");
    CHECK(menuSetsKindStyle(pinOf(PlaylistKind::Search, std::nullopt, StylePinFrom::None)), "the search view following");
    CHECK(!menuSetsKindStyle(pinOf(PlaylistKind::Linked, kDisplayStyleGrid, StylePinFrom::Layout)), "not with jl_style");
    CHECK(!menuSetsKindStyle(pinOf(PlaylistKind::Main, std::nullopt, StylePinFrom::None)), "not on Main");
    CHECK(menuFollowsPlaylists(pinOf(PlaylistKind::Search, std::nullopt, StylePinFrom::None)), "the check on Same as");
    CHECK(!menuFollowsPlaylists(pinOf(PlaylistKind::Linked, kDisplayStyleRows, StylePinFrom::Kind)), "not with a style");
    CHECK(!menuFollowsPlaylists(pinOf(PlaylistKind::Main, std::nullopt, StylePinFrom::None)), "not on Main");
}

// Preferences' three pop-ups: items, the values they store and show, the M1 set; the search strip's icons.
void testPrefsAndStrip() {
    g_context = "kind pop-up items";
    CHECK_EQ(kKindPopupItemCount, 4u, "four items");
    // The Style pop-up's titles after Same as Playlists, so the three pop-ups name the styles alike.
    const char *const titles[] = {"Same as Playlists", "List (Classic SimPlaylist)", "Rows (Experimental)",
                                  "Grid (Prototype)"};
    for (long item = 0; item < 4; item++) {
        CHECK(kindPopupItemTitle(item) && std::string(kindPopupItemTitle(item)) == titles[item], titles[item]);
        CHECK(kindPopupItemValue(item) == std::optional<int64_t>(item - 1), "item i stores i - 1");
        CHECK_EQ(kindPopupItemOf(item - 1), item, "and shows it");
    }
    CHECK(kindPopupItemTitle(-1) == nullptr && kindPopupItemTitle(4) == nullptr, "no title outside");
    CHECK(!kindPopupItemValue(-1) && !kindPopupItemValue(4), "no value outside");
    CHECK_EQ(kindPopupItemOf(3), -1, "a value no item has");
    CHECK_EQ(kindPopupItemOf(acceptedKindStyle(7, 1)), 2, "an unknown stored value shows as its default: Linked's Rows");
    {
        const auto write = kindPopupKeyWrite(PlaylistKind::Linked, 3);
        CHECK(write && write->key == DisplayStyleKey::LinkedDisplayStyle && write->value == 2, "Linked Grid");
        const auto same = kindPopupKeyWrite(PlaylistKind::Search, 0);
        CHECK(same && same->key == DisplayStyleKey::SearchDisplayStyle && same->value == -1, "Search Same as Playlists");
        CHECK(!kindPopupKeyWrite(PlaylistKind::Main, 1), "none for Main");
        CHECK(!kindPopupKeyWrite(PlaylistKind::Linked, 4), "none outside");
    }

    g_context = "the styles in use (M1)";
    {
        const StylesInUse defaults = kindStylesInUse(kDisplayStyleList, 1, -1, 1);
        CHECK(defaults.has(kDisplayStyleList) && defaults.has(kDisplayStyleRows) && !defaults.has(kDisplayStyleGrid),
              "the defaults: Main List, linked and radios Rows, search Same as");
        CHECK(prefsControlEnabled(DisplayStylePrefsControl::RowsGroupHeaders, defaults),
              "so Rows' option is enabled with Main in List");
        CHECK(!prefsControlEnabled(DisplayStylePrefsControl::GridTileSize, defaults), "Grid's isn't");
        CHECK(prefsListHeaderSettingsEnabled(defaults), "List's header settings are");
        CHECK(kindStylesInUse(kDisplayStyleList, -1, -1, 2).has(kDisplayStyleGrid), "a radio's own (S50)");
        const StylesInUse grid = kindStylesInUse(kDisplayStyleGrid, -1, -1, -1);
        CHECK(grid.has(kDisplayStyleGrid) && !grid.has(kDisplayStyleList) && !grid.has(kDisplayStyleRows),
              "all Same as: Main's alone");
        CHECK(!prefsListHeaderSettingsEnabled(grid) && !prefsControlEnabled(DisplayStylePrefsControl::RowsGroupHeaders, grid),
              "List's and Rows' off");
        CHECK(prefsControlEnabled(DisplayStylePrefsControl::Style, StylesInUse{}), "Style always");
        StylesInUse none;
        none.add(5);
        none.add(-1);
        CHECK_EQ(none.bits, 0u, "a value that is no style adds nothing");
        for (long style : {0L, 1L, 2L}) {
            for (DisplayStylePrefsControl control :
                 {DisplayStylePrefsControl::Style, DisplayStylePrefsControl::RowsGroupHeaders,
                  DisplayStylePrefsControl::GridTileSize}) {
                CHECK_EQ(prefsControlEnabled(control, style), prefsControlEnabled(control, StylesInUse::only(style)),
                         "one style: as the long overload");
            }
        }
    }

    g_context = "the search strip's icons (H6)";
    CHECK_EQ(kindShownStyle(-1, kDisplayStyleGrid), (long)kDisplayStyleGrid, "Same as: Main's lit");
    CHECK_EQ(kindShownStyle(1, kDisplayStyleGrid), (long)kDisplayStyleRows, "its own");
    {
        const auto write = searchStripKeyWrite(PlaylistKind::Search, kDisplayStyleRows, -1, kDisplayStyleList);
        CHECK(write && write->key == DisplayStyleKey::SearchDisplayStyle && write->value == 1, "Rows over Same as (List)");
        CHECK(!searchStripKeyWrite(PlaylistKind::Search, kDisplayStyleList, -1, kDisplayStyleList), "the lit one: nothing, Same as kept");
        CHECK(!searchStripKeyWrite(PlaylistKind::Search, kDisplayStyleGrid, 2, kDisplayStyleList), "the lit own style: nothing");
        const auto list = searchStripKeyWrite(PlaylistKind::Search, kDisplayStyleList, 2, kDisplayStyleList);
        CHECK(list && list->value == 0, "List over its own Grid, Main in List: List stored, not -1");
        const auto radio = searchStripKeyWrite(PlaylistKind::Radio, kDisplayStyleGrid, 1, kDisplayStyleList);
        CHECK(radio && radio->key == DisplayStyleKey::RadioDisplayStyle && radio->value == 2, "a radio's to its own key (S50)");
        CHECK(!searchStripKeyWrite(PlaylistKind::Main, kDisplayStyleGrid, 1, kDisplayStyleList), "none for Main");
        CHECK(!searchStripKeyWrite(PlaylistKind::Search, 3, -1, kDisplayStyleList) && !searchStripKeyWrite(PlaylistKind::Search, -1, 1, kDisplayStyleList),
              "no style: nothing");
    }
}

// The welcome sheet's rules (A.5, I2): which panels Begin leaves alone, and when a session under way ends.
void testWelcomeRules() {
    g_context = "welcome rules";
    const KindPin main = pinOf(PlaylistKind::Main, std::nullopt, StylePinFrom::None);
    const KindPin following = pinOf(PlaylistKind::Search, std::nullopt, StylePinFrom::None);
    const KindPin linked = pinOf(PlaylistKind::Linked, kDisplayStyleRows, StylePinFrom::Kind);
    const KindPin layout = pinOf(PlaylistKind::Main, kDisplayStyleGrid, StylePinFrom::Layout);
    CHECK(!welcomeLeavesPanel(false, main), "Main: previewed");
    CHECK(!welcomeLeavesPanel(false, following), "a kind at Same as Playlists: previewed");
    CHECK(welcomeLeavesPanel(false, linked), "a linked playlist in Rows: left alone");
    CHECK(welcomeLeavesPanel(true, layout), "jl_style: left alone");
    CHECK(welcomeLookEnds(linked, true), "a session on a panel whose pin went off Main: ends");
    CHECK(!welcomeLookEnds(linked, false), "no session: nothing to end");
    CHECK(!welcomeLookEnds(following, true), "Browsing on with the search view following: goes on");
    CHECK(!welcomeLookEnds(main, true), "Main: goes on");
}

}  // namespace

// The mark a saved radio gets (S50).
void testRadioMark() {
    g_context = "withRadioMark";
    const std::string a = kA.toString() + " radio:tidal\n";
    CHECK(withRadioMark("", kA, "radio:tidal") == a, "the first one");
    const std::string linked = kB.toString() + " linked:tidal\n";
    const std::string both = withRadioMark(linked, kA, "radio:tidal");
    CHECK(markedPlaylists(both).linked.count(kB) == 1 && markedPlaylists(both).radio.count(kA) == 1, "plorg's kept");
    const std::string two = withRadioMark(both, kC, "radio:tidal");
    CHECK(markedPlaylists(two).radio.size() == 2 && markedPlaylists(two).linked.size() == 1, "an earlier radio's too");
    CHECK(withRadioMark(two, kC, "radio:tidal") == two, "marked already: the same text, so nothing to write");
    CHECK(withRadioMark(a, kC, "linked:tidal") == a, "no other family's");
}

int main() {
    testKindOfPanel();
    testStylePin();
    testLinkedSet();
    testRadioMark();
    testAdopt();
    testMenuWrites();
    testPrefsAndStrip();
    testWelcomeRules();
    TEST_MAIN_END();
}
