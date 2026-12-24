//
//  ShellPagesTests.cpp
//  foo_jl_shell
//
//  Standalone unit tests for Core/ShellPages: the pane's fold per content
//  page (S2) and its stored form, the Browser and Playlist pages (S4, S5),
//  the Browsing switch, the owner key's GUID text, and which page an
//  active-playlist change shows, at once or at mouse-up (S5).
//  Built and run by Scripts/run_tests.sh, which gates Scripts/build.sh.
//

#include "../src/Core/ShellPages.h"
#include "../src/Core/ShellSettings.h"

#include <cstdio>
#include <string>

static int g_checks = 0;
static int g_failures = 0;

#define CHECK(cond)                                                              \
    do {                                                                         \
        ++g_checks;                                                              \
        if (!(cond)) {                                                           \
            ++g_failures;                                                        \
            std::printf("FAIL %s:%d: %s\n", __FILE__, __LINE__, #cond);          \
        }                                                                        \
    } while (0)

using namespace jlshell;
using Names = std::vector<std::string>;

// --- S2: the stored form -------------------------------------------------------

static void testParsePageFolds() {
    CHECK(parsePageFolds("").empty());
    CHECK(parsePageFolds(",,,").empty());
    CHECK((parsePageFolds("simplaylist=1,jl_search=0") == PageFolds{{"simplaylist", true}, {"jl_search", false}}));
    // Trimmed, entries and both halves.
    CHECK((parsePageFolds(" simplaylist = 1 ,\tjl_search=0\t") ==
           PageFolds{{"simplaylist", true}, {"jl_search", false}}));
    // Skipped: no '=', an empty name, a value other than 0 or 1.
    CHECK((parsePageFolds("simplaylist,=1,albumart_ext=2,jl_search=yes,spectrum=,a=10,b=0") == PageFolds{{"b", false}}));
    // A later entry for a name wins.
    CHECK((parsePageFolds("jl_search=0,jl_search=1") == PageFolds{{"jl_search", true}}));
    // Only the first '=' splits: the rest is the value, which then isn't 0 or 1.
    CHECK(parsePageFolds("a=1=1").empty());
    // Names are exact (case kept).
    CHECK((parsePageFolds("JL_Search=1") == PageFolds{{"JL_Search", true}}));
}

static void testPageFoldsToStored() {
    CHECK(pageFoldsToStored({}).empty());
    // Name order, whatever order they were set in.
    CHECK(pageFoldsToStored({{"simplaylist", true}, {"jl_search", false}, {"albumart_ext", true}}) ==
          "albumart_ext=1,jl_search=0,simplaylist=1");
    // Names that couldn't be read back are left out.
    CHECK(pageFoldsToStored({{"", true}, {"a,b", true}, {"c=d", false}, {"e", false}}) == "e=0");
    // Round trip.
    const PageFolds folds{{"simplaylist", true}, {"jl_search", false}, {"tidal-browser", true}};
    CHECK(parsePageFolds(pageFoldsToStored(folds)) == folds);
    CHECK(pageFoldsToStored(parsePageFolds("jl_search=1, simplaylist=0")) == "jl_search=1,simplaylist=0");
}

// --- S2: the fold a page wants ---------------------------------------------------

static void testFoldFollowsPage() {
    CHECK(foldFollowsPage(true, false));
    CHECK(!foldFollowsPage(false, false));  // no Browser page: one shared fold, as before
    CHECK(!foldFollowsPage(true, true));    // Spectrogram over the Playlist covers every page
    CHECK(!foldFollowsPage(false, true));
}

static void testPageWantsPaneOpen() {
    // Nothing stored yet: every page as before (pane_open), the Browser page folded.
    for (bool shared : {false, true}) {
        CHECK(pageWantsPaneOpen({}, "simplaylist", shared) == shared);
        CHECK(pageWantsPaneOpen({}, "albumart_ext", shared) == shared);
        CHECK(pageWantsPaneOpen({}, "playlist", shared) == shared);
        CHECK(!pageWantsPaneOpen({}, kSearchPageElement, shared));
    }
    // A page's own fold wins over pane_open and over the Browser page's default.
    const PageFolds folds{{"simplaylist", false}, {"jl_search", true}};
    CHECK(!pageWantsPaneOpen(folds, "simplaylist", true));
    CHECK(pageWantsPaneOpen(folds, "jl_search", false));
    // Pages without one still follow pane_open.
    CHECK(pageWantsPaneOpen(folds, "albumart_ext", true));
    CHECK(!pageWantsPaneOpen(folds, "albumart_ext", false));
    // Exact names: another case is another page.
    CHECK(pageWantsPaneOpen(folds, "JL_Search", true));
}

static void testFoldsAfterToggle() {
    const Names pages{"simplaylist", "jl_search", "albumart_ext"};
    // The review's case: pane_open 0, no page toggled since the upgrade. Opening
    // the pane on the Browser page writes jl_search=1 and pane_open=1; the
    // Playlist page must stay folded, so it gets its fold (0) first.
    const PageFolds after = foldsAfterToggle({}, pages, "jl_search", true, false);
    CHECK((after == PageFolds{{"simplaylist", false}, {"jl_search", true}, {"albumart_ext", false}}));
    const bool sharedAfter = true;  // pane_open, as the toggle wrote it
    CHECK(!pageWantsPaneOpen(after, "simplaylist", sharedAfter));
    CHECK(!pageWantsPaneOpen(after, "albumart_ext", sharedAfter));
    CHECK(pageWantsPaneOpen(after, "jl_search", sharedAfter));
    // pane_open 1: the pages without a fold get open, the Browser page folded (its default).
    CHECK((foldsAfterToggle({}, pages, "simplaylist", false, true) ==
           PageFolds{{"simplaylist", false}, {"jl_search", false}, {"albumart_ext", true}}));
    // Pages with a fold of their own keep it; only the toggled one changes.
    const PageFolds own{{"simplaylist", true}, {"jl_search", false}};
    CHECK((foldsAfterToggle(own, pages, "jl_search", true, false) ==
           PageFolds{{"simplaylist", true}, {"jl_search", true}, {"albumart_ext", false}}));
    // Entries for pages not in this layout stay; a toggled page outside the list still gets its fold.
    CHECK((foldsAfterToggle({{"playlist", true}}, {"simplaylist", "jl_search"}, "simplaylist", false, true) ==
           PageFolds{{"playlist", true}, {"simplaylist", false}, {"jl_search", false}}));
    CHECK((foldsAfterToggle({}, {}, "jl_search", true, false) == PageFolds{{"jl_search", true}}));
    // Empty names are never stored.
    CHECK((foldsAfterToggle({}, {"", "jl_search"}, "", true, true) == PageFolds{{"jl_search", false}}));
    // No toggle on one page changes what another page shows, whatever pane_open does.
    for (int bits = 0; bits < 8; ++bits) {
        const bool shared = bits & 1, open = bits & 2;
        const std::string toggled = (bits & 4) ? "jl_search" : "simplaylist";
        const PageFolds before{{"albumart_ext", !shared}};
        const PageFolds next = foldsAfterToggle(before, pages, toggled, open, shared);
        for (const std::string& page : pages) {
            if (page == toggled) {
                CHECK(pageWantsPaneOpen(next, page, open) == open);
            } else {
                CHECK(pageWantsPaneOpen(next, page, open) == pageWantsPaneOpen(before, page, shared));
            }
        }
    }
}

// A short walk through S2 as the column applies it: a toggle stores
// foldsAfterToggle and writes pane_open; page switches read.
static void testFoldWalk() {
    const Names pages{"simplaylist", "jl_search", "albumart_ext"};
    PageFolds folds;
    bool shared = true;  // pane_open from before S2: the pane was left open
    const auto toggle = [&](const std::string& page, bool open) {
        folds = foldsAfterToggle(folds, pages, page, open, shared);
        shared = open;
    };
    // Launch on the Playlist page: open, as before.
    CHECK(pageWantsPaneOpen(folds, "simplaylist", shared));
    // To the Browser page: folded the first time.
    CHECK(!pageWantsPaneOpen(folds, "jl_search", shared));
    // Back: open again.
    CHECK(pageWantsPaneOpen(folds, "simplaylist", shared));
    // Opened on the Browser page: it keeps that.
    toggle("jl_search", true);
    CHECK(pageWantsPaneOpen(folds, "jl_search", shared));
    // Folded on the Playlist page: the Browser page stays open.
    toggle("simplaylist", false);
    CHECK(!pageWantsPaneOpen(folds, "simplaylist", shared));
    CHECK(pageWantsPaneOpen(folds, "jl_search", shared));
    // Now Playing, never toggled, keeps what it showed at the first toggle (open),
    // whatever later toggles on other pages do.
    CHECK(pageWantsPaneOpen(folds, "albumart_ext", shared));
    // Stored and read back, the same.
    const PageFolds read = parsePageFolds(pageFoldsToStored(folds));
    CHECK(read == folds);
}

// --- S4, S5: the pages ------------------------------------------------------------

static void testPageIndices() {
    CHECK(browserPageIndex({}) == -1);
    CHECK(playlistPageIndex({}) == -1);
    const Names withBrowser{"simplaylist", "jl_search", "albumart_ext"};
    CHECK(browserPageIndex(withBrowser) == 1);
    CHECK(playlistPageIndex(withBrowser) == 0);
    const Names without{"simplaylist", "albumart_ext"};
    CHECK(browserPageIndex(without) == -1);
    CHECK(playlistPageIndex(without) == 0);
    // foobar2000's playlist view is a Playlist page too; the first one counts.
    CHECK(playlistPageIndex({"albumart_ext", "playlist", "simplaylist"}) == 1);
    CHECK(playlistPageIndex({"jl_search", "albumart_ext"}) == -1);
    // A layout line may put the Browser page first; the first jl_search counts.
    CHECK(browserPageIndex({"jl_search", "simplaylist", "jl_search"}) == 0);
    // Exact names.
    CHECK(browserPageIndex({"JL_Search", "Search"}) == -1);
    CHECK(playlistPageIndex({"SimPlaylist", "playlist-picker"}) == -1);
}

static void testBrowsingEnabled() {
    CHECK(browsingEnabled(1));
    CHECK(!browsingEnabled(0));
    CHECK(!browsingEnabled(2));
    CHECK(!browsingEnabled(-1));
    CHECK(std::string(kBrowsingEnabledKey) == "jl.browsing.enabled");
    CHECK(std::string(kBrowserOwnerKey) == "jl.browsing.owner.browser");
}

static void testParseGuidText() {
    // pfc::print_guid's form: upper case, no braces.
    const auto upper = parseGuidText("F98B565F-C40A-4B98-9EA8-49D1DF21EE65");
    const GuidBytes expected{0xF9, 0x8B, 0x56, 0x5F, 0xC4, 0x0A, 0x4B, 0x98,
                             0x9E, 0xA8, 0x49, 0xD1, 0xDF, 0x21, 0xEE, 0x65};
    CHECK(upper && *upper == expected);
    // Either case.
    const auto lower = parseGuidText("f98b565f-c40a-4b98-9ea8-49d1df21ee65");
    CHECK(lower && *lower == expected);
    // Nothing else: braces, spaces, missing or misplaced dashes, other digits, the wrong length.
    CHECK(!parseGuidText(""));
    CHECK(!parseGuidText("{F98B565F-C40A-4B98-9EA8-49D1DF21EE65}"));
    CHECK(!parseGuidText(" F98B565F-C40A-4B98-9EA8-49D1DF21EE6"));
    CHECK(!parseGuidText("F98B565FC40A-4B98-9EA8-49D1DF21EE65-"));
    CHECK(!parseGuidText("F98B565F-C40A-4B98-9EA8-49D1DF21EE6G"));
    CHECK(!parseGuidText("F98B565F-C40A-4B98-9EA8-49D1DF21EE655"));
    CHECK(!parseGuidText("F98B565F_C40A_4B98_9EA8_49D1DF21EE65"));
    // The null GUID is no playlist.
    CHECK(!parseGuidText("00000000-0000-0000-0000-000000000000"));
    CHECK(parseGuidText("00000000-0000-0000-0000-000000000001"));
}

static ActivationFacts facts(bool on, bool toBrowser, bool hasBrowser, bool hasPlaylist, bool browserShown) {
    ActivationFacts f;
    f.browsingOn = on;
    f.toBrowserPlaylist = toBrowser;
    f.hasBrowserPage = hasBrowser;
    f.hasPlaylistPage = hasPlaylist;
    f.browserPageShown = browserShown;
    return f;
}

static void testPageForActivePlaylist() {
    // The Browser playlist made active: the Browser page, unless it shows already.
    CHECK(pageForActivePlaylist(facts(true, true, true, true, false)) == PageSwitch::Browser);
    CHECK(pageForActivePlaylist(facts(true, true, true, false, false)) == PageSwitch::Browser);
    CHECK(pageForActivePlaylist(facts(true, true, true, true, true)) == PageSwitch::None);
    // Another playlist while the Browser page shows: the Playlist page.
    CHECK(pageForActivePlaylist(facts(true, false, true, true, true)) == PageSwitch::Playlist);
    // ... and none when there is no Playlist page to go to.
    CHECK(pageForActivePlaylist(facts(true, false, true, false, true)) == PageSwitch::None);
    // Another playlist while another page shows: nothing moves.
    CHECK(pageForActivePlaylist(facts(true, false, true, true, false)) == PageSwitch::None);
    // Browsing off or no Browser page: never anything.
    for (int bits = 0; bits < 16; ++bits) {
        const bool toBrowser = bits & 1, hasPlaylist = bits & 2, shown = bits & 4, hasBrowser = bits & 8;
        CHECK(pageForActivePlaylist(facts(false, toBrowser, hasBrowser, hasPlaylist, shown)) == PageSwitch::None);
        CHECK(pageForActivePlaylist(facts(true, toBrowser, false, hasPlaylist, shown)) == PageSwitch::None);
    }
    // The defaults: nothing.
    CHECK(pageForActivePlaylist(ActivationFacts{}) == PageSwitch::None);
}

static void testDeferredChangeHolds() {
    const GuidBytes a{1}, b{2};
    // The drag hovered another playlist and the drop left it active: it holds.
    CHECK(deferredChangeHolds(a, b));
    // The active playlist went back to the one before (plorg's hover, then away): it doesn't.
    CHECK(!deferredChangeHolds(a, a));
    // From or to no active playlist.
    CHECK(deferredChangeHolds(std::nullopt, a));
    CHECK(deferredChangeHolds(a, std::nullopt));
    CHECK(!deferredChangeHolds(std::nullopt, std::nullopt));
}

int main() {
    testParsePageFolds();
    testPageFoldsToStored();
    testFoldFollowsPage();
    testPageWantsPaneOpen();
    testFoldsAfterToggle();
    testFoldWalk();
    testPageIndices();
    testBrowsingEnabled();
    testParseGuidText();
    testPageForActivePlaylist();
    testDeferredChangeHolds();
    std::printf("ShellPages: %d checks, %d failures\n", g_checks, g_failures);
    return g_failures ? 1 : 0;
}
