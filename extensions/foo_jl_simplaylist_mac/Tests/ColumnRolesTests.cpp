//
//  ColumnRolesTests.cpp
//  foo_simplaylist_mac
//
//  Unit tests for ColumnRoles.h: which List columns take the track text's font and which the details'. Compiled standalone (no
//  SDK, no Foundation); gating phase of Scripts/build.sh.
//

#include "../src/Core/ColumnRoles.h"
#include "TestHarness.h"

#include <string>
#include <vector>

using namespace simplaylist;
using Columns = std::vector<std::size_t>;

int main() {
    {
        g_context = "patternReadsTitle";
        CHECK(patternReadsTitle("%title%") && patternReadsTitle("$upper(%TITLE%)") && patternReadsTitle("[%artist% - ]%title%"), "reads it");
        CHECK(!patternReadsTitle("%tracknumber%") && !patternReadsTitle("") && !patternReadsTitle("%title"), "doesn't");
    }

    {
        g_context = "the default columns";
        // Playing, #, Title, Artist, Duration
        const std::vector<std::string> defaults = {"", "%tracknumber%", "%title%", "%artist%", "%length%"};
        CHECK(trackFontColumns(defaults) == Columns({0, 2}), "the Playing column and the Title");
    }

    {
        g_context = "the title first";
        CHECK(trackFontColumns({"%title%", "%artist%", "%length%"}) == Columns({0}), "the title alone");
        CHECK(trackFontColumns({"%tracknumber%. %title%", "%artist%"}) == Columns({0}), "a title with more in it");
    }

    {
        g_context = "the title later";
        CHECK(trackFontColumns({"%artist%", "%title%"}) == Columns({1}), "the first column isn't the title");
        CHECK(trackFontColumns({"", "", "%title%"}) == Columns({0, 2}), "two empty columns");
        CHECK(trackFontColumns({"%title%", "%title% (again)"}) == Columns({0}), "the first title column");
    }

    {
        g_context = "no title";
        CHECK(trackFontColumns({"", "%tracknumber%", "%artist%"}) == Columns({0, 1}), "the first with a pattern");
        CHECK(trackFontColumns({"%artist%", "%album%"}) == Columns({0}), "the first");
        CHECK(trackFontColumns({"", ""}) == Columns({0}), "no patterns at all: the first");
        CHECK(trackFontColumns({""}) == Columns({0}), "one empty column");
    }

    {
        g_context = "edges";
        CHECK(trackFontColumns({}).empty(), "no columns");
        CHECK(trackFontColumns({"%title%"}) == Columns({0}), "one column");
    }

    TEST_MAIN_END();
}
