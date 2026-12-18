//
//  KindStyleTests.cpp
//  foo_simplaylist_mac
//
//  Core/KindStyle.h (display-profiles design A.2-A.4, A.9): the kind of a panel (role:browser, the Browser by the owner
//  key with Browsing on and off, Now Playing, linked, the role over the mark, no playlist), and which reads each answer
//  makes; the style pin (jl_style first, the kind's key, -1, a missing key and values out of range); the welcome rule;
//  the linked set from the kinds key (other families ignored, an unknown detail counted, either case); the reader's map
//  (first read, same text, another text with the same set, a changed set); and the adopt's settings (the style only, the
//  look's keys too after a welcome session ended, none when nothing differs).
//  Pure C++, compiled standalone; run by Scripts/build.sh.
//

#include "../src/Core/KindStyle.h"
#include "TestHarness.h"

#include <optional>
#include <string>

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
            [&](const PlaylistRef &ref) {
                linkedReads++;
                return linked == ref;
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
        CHECK_EQ(r.browsingReads + r.browserReads + r.linkedReads + r.nowPlayingReads, 0, "no read");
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
    g_context = "linkedPlaylists";
    const std::string text = "11111111-2222-3333-4444-555555555555 linked:traktor\n"
                             "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee linked:somethingnew\n"
                             "01234567-89AB-CDEF-0123-456789ABCDEF other:thing\n"
                             "# a comment\n"
                             "not a line\n";
    const auto linked = linkedPlaylists(text);
    CHECK_EQ(linked.size(), 2, "two linked marks");
    CHECK(linked.count(kA) == 1, "linked:traktor");
    CHECK(linked.count(kB) == 1, "an unknown detail, lower case GUID");
    CHECK(linked.count(kC) == 0, "another family is ignored");
    CHECK(linkedPlaylists("").empty(), "no marks");

    g_context = "KindsMap";
    KindsMap map;
    CHECK(!map.read(), "nothing read yet");
    CHECK(map.take("") == KindsMap::Take::First, "the first read");
    CHECK(map.read() && !map.isLinked(kA), "read, nothing linked");
    CHECK(map.take("") == KindsMap::Take::Same, "the same text");
    CHECK(map.take(text) == KindsMap::Take::Changed, "marks came");
    CHECK(map.isLinked(kA) && map.isLinked(kB) && !map.isLinked(kC), "A and B linked");
    CHECK(map.take(text) == KindsMap::Take::Same, "the same text again");
    CHECK(map.take(text + "# another comment\n") == KindsMap::Take::Unchanged, "another text, the same set");
    CHECK(map.take("11111111-2222-3333-4444-555555555555 linked:traktor\n") == KindsMap::Take::Changed, "B unmarked");
    CHECK(!map.isLinked(kB), "B no longer linked");
    CHECK(map.take("") == KindsMap::Take::Changed, "cleared");
    CHECK_EQ(map.linkedCount(), 0, "none linked");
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

}  // namespace

int main() {
    testKindOfPanel();
    testStylePin();
    testLinkedSet();
    testAdopt();
    TEST_MAIN_END();
}
