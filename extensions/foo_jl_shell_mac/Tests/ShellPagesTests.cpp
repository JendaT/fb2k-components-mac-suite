//
//  ShellPagesTests.cpp
//  foo_jl_shell
//
//  Standalone unit tests for Core/ShellPages: the pane's fold per content
//  page (S2) and its stored form, and the Browser page.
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

// A short walk through S2 as the column applies it: toggles write the
// page's fold and pane_open; page switches read.
static void testFoldWalk() {
    PageFolds folds;
    bool shared = true;  // pane_open from before S2: the pane was left open
    const auto toggle = [&](const std::string& page, bool open) {
        folds[page] = open;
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
    // Now Playing, never toggled, follows the last toggle, as every page did before.
    CHECK(!pageWantsPaneOpen(folds, "albumart_ext", shared));
    // Stored and read back, the same.
    const PageFolds read = parsePageFolds(pageFoldsToStored(folds));
    CHECK(read == folds);
}

// --- The pages ------------------------------------------------------------------

static void testPageIndices() {
    CHECK(browserPageIndex({}) == -1);
    CHECK(browserPageIndex({"simplaylist", "jl_search", "albumart_ext"}) == 1);
    CHECK(browserPageIndex({"simplaylist", "albumart_ext"}) == -1);
    // A layout line may put the Browser page first; the first jl_search counts.
    CHECK(browserPageIndex({"jl_search", "simplaylist", "jl_search"}) == 0);
    // Exact names.
    CHECK(browserPageIndex({"JL_Search", "Search"}) == -1);
}

int main() {
    testParsePageFolds();
    testPageFoldsToStored();
    testFoldFollowsPage();
    testPageWantsPaneOpen();
    testFoldWalk();
    testPageIndices();
    std::printf("ShellPages: %d checks, %d failures\n", g_checks, g_failures);
    return g_failures ? 1 : 0;
}
