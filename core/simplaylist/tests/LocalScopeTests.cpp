//
//  LocalScopeTests.cpp
//  foo_simplaylist_mac
//
//  core/simplaylist/LocalScope.h: a Build row's scope at the library's boundary (the rule itself, library first and the first
//  place kept, is CorpusDedupTests'); All holds every row; Local's sources with the split off and on, and their names;
//  the menu item's words.
//  Pure C++, compiled standalone; run by Scripts/build.sh.
//

#include "simplaylist/LocalScope.h"
#include "TestHarness.h"

#include <string>
#include <vector>

using namespace jl::simplaylist;

namespace {

void testBoundary() {
    g_context = "boundary";
    CHECK(scopeOf(0, 3) == LocalScope::Library, "the first row, with library rows");
    CHECK(scopeOf(2, 3) == LocalScope::Library, "the library's last row");
    CHECK(scopeOf(3, 3) == LocalScope::Elsewhere, "the first row after it");
    CHECK(scopeOf(0, 0) == LocalScope::Elsewhere, "no library rows: every row Elsewhere");
    CHECK(scopeOf(99, 100) == LocalScope::Library && scopeOf(100, 100) == LocalScope::Elsewhere,
          "a corpus all library: its last row Library, a row past it Elsewhere");
}

void testInScope() {
    g_context = "in scope";
    CHECK(inScope(LocalScope::All, 0, 0) && inScope(LocalScope::All, 5, 3) && inScope(LocalScope::All, 1, 3),
          "All holds every row");
    CHECK(inScope(LocalScope::Library, 2, 3) && !inScope(LocalScope::Library, 3, 3), "Library to the boundary");
    CHECK(!inScope(LocalScope::Elsewhere, 2, 3) && inScope(LocalScope::Elsewhere, 3, 3), "Elsewhere from it");
    size_t library = 0, elsewhere = 0;
    for (size_t row = 0; row < 10; row++) {
        CHECK(inScope(LocalScope::Library, row, 4) != inScope(LocalScope::Elsewhere, row, 4), "each row in one part");
        library += inScope(LocalScope::Library, row, 4) ? 1 : 0;
        elsewhere += inScope(LocalScope::Elsewhere, row, 4) ? 1 : 0;
    }
    CHECK(library == 4 && elsewhere == 6, "the parts sum to the corpus");
}

void testSources() {
    g_context = "sources";
    CHECK(localScopes(false) == std::vector<LocalScope>{LocalScope::All}, "off: one source, All");
    CHECK((localScopes(true) == std::vector<LocalScope>{LocalScope::Library, LocalScope::Elsewhere}),
          "on: Library then Elsewhere");
    CHECK(localScopeName(LocalScope::All, "Local") == "Local", "All: the provider's name");
    CHECK(localScopeName(LocalScope::Library, "Local") == "Library", "Library");
    CHECK(localScopeName(LocalScope::Elsewhere, "Local") == "Only in Playlists", "Elsewhere says where (S46)");
    CHECK(std::string(localScopeNote(LocalScope::All)) != localScopeNote(LocalScope::Library) &&
              std::string(localScopeNote(LocalScope::Library)) != localScopeNote(LocalScope::Elsewhere),
          "each scope's own note");
    CHECK(std::string(kSplitLocalTitle) == "Split Local Results (Test)", "the menu item's title");
    CHECK(std::string(kSplitLocalToolTip).find("counts as Only in Playlists") != std::string::npos &&
              std::string(kSplitLocalToolTip).find("/Volumes") != std::string::npos,
          "the tooltip says a path alias counts as Elsewhere (D27)");
}

}  // namespace

int main() {
    testBoundary();
    testInScope();
    testSources();
    TEST_MAIN_END();
}
