//
//  SimPlaylistSettingsTests.mm
//  foo_simplaylist_mac
//
//  Unit tests for the settings snapshot: each field's class, and the defaults.
//  Compiled standalone (no SDK); gating phase of Scripts/build.sh.
//
// TEST_DEPS: src/Core/GroupLayout.mm

#import <Foundation/Foundation.h>
#include "simplaylist/SimPlaylistSettings.h"
#include "../src/Core/CoreNames.h"
#import "../src/Core/GroupLayout.h"
#import "TestHarness.h"

#include <functional>
#include <string>
#include <vector>

using namespace simplaylist;

namespace {

struct FieldRow {
    const char *name;
    unsigned expected;
    std::function<void(SimPlaylistSettings &)> flip;
};

// One row per field. The same check as in SimPlaylistSettings.cpp, so that a new field stops
// the tests from compiling here too, next to the table it needs a row in.
static_assert(sizeof(SimPlaylistSettings) - 3 * sizeof(std::string) == 128, "A settings field changed: add its row below, then update this");

std::vector<FieldRow> fieldRows() {
    return {
        {"headerPattern", kGrouping, [](SimPlaylistSettings &s) { s.headerPattern += "x"; }},
        {"subgroupPattern", kGrouping, [](SimPlaylistSettings &s) { s.subgroupPattern += "x"; }},
        {"groupPattern", kGrouping, [](SimPlaylistSettings &s) { s.groupPattern += "x"; }},
        {"showFirstSubgroup", kGrouping, [](SimPlaylistSettings &s) { s.showFirstSubgroup = !s.showFirstSubgroup; }},

        {"hideSingleSubgroup", kLayout, [](SimPlaylistSettings &s) { s.hideSingleSubgroup = !s.hideSingleSubgroup; }},
        {"rowHeight", kLayout, [](SimPlaylistSettings &s) { s.rowHeight += 1; }},
        {"albumArtSize", kLayout, [](SimPlaylistSettings &s) { s.albumArtSize += 1; }},
        {"headerHeight", kLayout, [](SimPlaylistSettings &s) { s.headerHeight += 1; }},
        {"headerStyle", kLayout, [](SimPlaylistSettings &s) { s.headerStyle += 1; }},
        {"inlineSpacing", kLayout, [](SimPlaylistSettings &s) { s.inlineSpacing = 2; }},
        {"displayStyle", kLayout, [](SimPlaylistSettings &s) { s.displayStyle += 1; }},
        {"rowsGroupHeaders", kLayout, [](SimPlaylistSettings &s) { s.rowsGroupHeaders = !s.rowsGroupHeaders; }},
        {"gridTileSize", kLayout, [](SimPlaylistSettings &s) { s.gridTileSize += 1; }},

        {"nowPlayingShading", kAppearance, [](SimPlaylistSettings &s) { s.nowPlayingShading = !s.nowPlayingShading; }},
        {"dimParentheses", kAppearance, [](SimPlaylistSettings &s) { s.dimParentheses = !s.dimParentheses; }},
        {"showGroupDuration", kAppearance, [](SimPlaylistSettings &s) { s.showGroupDuration = !s.showGroupDuration; }},
        {"glass", kAppearance, [](SimPlaylistSettings &s) { s.glass = !s.glass; }},
        {"debugRendering", kAppearance, [](SimPlaylistSettings &s) { s.debugRendering = !s.debugRendering; }},
        {"dragToFinderMove", kAppearance, [](SimPlaylistSettings &s) { s.dragToFinderMove = !s.dragToFinderMove; }},
        {"albumColors", kAppearance, [](SimPlaylistSettings &s) { s.albumColors = !s.albumColors; }},
        {"linkClick", kAppearance, [](SimPlaylistSettings &s) { s.linkClick = 1; }},
        {"queueStyle", kAppearance, [](SimPlaylistSettings &s) { s.queueStyle += 1; }},
        {"displaySize", kAppearance, [](SimPlaylistSettings &s) { s.displaySize += 1; }},
        {"groupHeaderSpacing", kAppearance, [](SimPlaylistSettings &s) { s.groupHeaderSpacing += 1; }},
        {"headerBarSize", kAppearance, [](SimPlaylistSettings &s) { s.headerBarSize += 1; }},
        {"accentMode", kAppearance, [](SimPlaylistSettings &s) { s.accentMode += 1; }},
    };
}

bool sameSpec(const GroupSpec &a, const GroupSpec &b) {
    return a.headerPattern == b.headerPattern && a.subgroupPattern == b.subgroupPattern &&
           a.showFirstSubgroup == b.showFirstSubgroup && a.groupPattern == b.groupPattern;
}

bool samePolicy(const DisplayPolicy &a, const DisplayPolicy &b) {
    return a.hideSingleSubgroup == b.hideSingleSubgroup && a.albumArtSize == b.albumArtSize &&
           a.rowHeight == b.rowHeight && a.headerStyle == b.headerStyle &&
           a.inlineSpacingRows == b.inlineSpacingRows && a.displayStyle == b.displayStyle;
}

}  // namespace

int main() {
    @autoreleasepool {
        const SimPlaylistSettings base;

        g_context = "diff";
        CHECK_EQ(diffSettings(base, base), 0, "nothing differs");

        const std::vector<FieldRow> rows = fieldRows();
        CHECK_EQ(rows.size(), 26, "a row per field");
        for (const FieldRow &row : rows) {
            g_context = row.name;
            SimPlaylistSettings changed = base;
            row.flip(changed);
            CHECK_EQ(diffSettings(base, changed), row.expected, "flipped alone");
            CHECK_EQ(diffSettings(changed, base), row.expected, "either way round");
        }

        // The classes say what a change costs because of these: a grouping field moves
        // the spec and nothing else, an appearance field moves neither, and a layout field
        // moves the policy. headerHeight is the exception: pixels only, no padding rows. So are
        // the Rows and Grid options: what they change is the view's (styledViewSettings), and
        // the styled derive has no padding rows whatever they say.
        for (const FieldRow &row : rows) {
            g_context = std::string("projection: ") + row.name;
            SimPlaylistSettings changed = base;
            row.flip(changed);
            const bool specMoved = !sameSpec(groupSpec(base), groupSpec(changed));
            const bool policyMoved = !samePolicy(displayPolicy(base), displayPolicy(changed));
            const std::string name = row.name;
            const bool viewOnly = name == "headerHeight" || name == "rowsGroupHeaders" || name == "gridTileSize";
            CHECK_EQ(specMoved, row.expected == kGrouping, "spec");
            CHECK_EQ(policyMoved, row.expected == kLayout && !viewOnly, "policy");
        }

        g_context = "group column fits the art";
        CHECK_DOUBLE_EQ(groupColumnWidthFittingArt(80, 64), 80, "room to spare");
        CHECK_DOUBLE_EQ(groupColumnWidthFittingArt(76, 64), 76, "just fits");
        CHECK_DOUBLE_EQ(groupColumnWidthFittingArt(75, 64), 76, "a point short");
        CHECK_DOUBLE_EQ(groupColumnWidthFittingArt(80, 300), 312, "the slider's largest");

        g_context = "projection values";
        SimPlaylistSettings projected;
        projected.headerPattern = "%album%";
        projected.subgroupPattern = "%discnumber%";
        projected.groupPattern = "%album%|%date%";
        projected.showFirstSubgroup = false;
        projected.hideSingleSubgroup = true;
        projected.albumArtSize = 154;
        projected.rowHeight = 26;
        projected.headerStyle = 2;
        projected.inlineSpacing = 2;
        projected.displayStyle = 2;
        const GroupSpec spec = groupSpec(projected);
        CHECK(spec.headerPattern == "%album%", "header pattern");
        CHECK(spec.subgroupPattern == "%discnumber%", "subgroup pattern");
        CHECK(!spec.showFirstSubgroup, "show first");
        CHECK(spec.groupPattern == "%album%|%date%", "group pattern");
        CHECK(spec.hasGroupPattern(), "a group pattern is in the spec");
        CHECK(!groupSpec(base).hasGroupPattern(), "none by default");
        CHECK(spec.grouped(), "a header pattern groups");
        CHECK(!groupSpec(base).grouped(), "no header pattern doesn't");
        const DisplayPolicy policy = displayPolicy(projected);
        CHECK(policy.hideSingleSubgroup, "hide single");
        CHECK_FLOAT_EQ(policy.albumArtSize, 154, "art size");
        CHECK_FLOAT_EQ(policy.rowHeight, 26, "row height");
        CHECK_EQ(policy.headerStyle, 2, "header style");
        CHECK_EQ(policy.inlineSpacingRows, 2, "inline spacing");
        CHECK_EQ(policy.displayStyle, 2, "display style");
        CHECK_EQ(displayPolicy(base).displayStyle, 0, "List by default");

        g_context = "several classes";
        SimPlaylistSettings several = base;
        several.headerPattern = "x";
        several.glass = !several.glass;
        CHECK_EQ(diffSettings(base, several), kGrouping | kAppearance, "grouping and appearance");
        several.albumArtSize += 1;
        CHECK_EQ(diffSettings(base, several), kGrouping | kLayout | kAppearance, "all three");

        // displaySize alone is appearance, but the loader moves rowHeight with it.
        g_context = "derived values";
        SimPlaylistSettings larger = base;
        larger.displaySize = 2;
        larger.rowHeight = 26;
        larger.headerHeight = groupHeaderHeight(larger.rowHeight, larger.headerStyle, larger.groupHeaderSpacing);
        CHECK_EQ(diffSettings(base, larger), kLayout | kAppearance, "display size");

        SimPlaylistSettings spaced = base;
        spaced.groupHeaderSpacing = 2;
        spaced.headerHeight = groupHeaderHeight(spaced.rowHeight, spaced.headerStyle, spaced.groupHeaderSpacing);
        CHECK_EQ(diffSettings(base, spaced), kLayout | kAppearance, "header spacing");

        // Inline ignores the spacing, so the same change is appearance only there.
        SimPlaylistSettings inlineBase = base;
        inlineBase.headerStyle = 2;
        inlineBase.headerHeight = groupHeaderHeight(inlineBase.rowHeight, 2, inlineBase.groupHeaderSpacing);
        SimPlaylistSettings inlineSpaced = inlineBase;
        inlineSpaced.groupHeaderSpacing = 2;
        inlineSpaced.headerHeight = groupHeaderHeight(inlineSpaced.rowHeight, 2, inlineSpaced.groupHeaderSpacing);
        CHECK_EQ(diffSettings(inlineBase, inlineSpaced), kAppearance, "header spacing under Inline");

        g_context = "header height";
        CHECK_FLOAT_EQ(groupHeaderHeight(22, 0, 0), 22, "compact");
        CHECK_FLOAT_EQ(groupHeaderHeight(22, 0, 1), 28, "normal");
        CHECK_FLOAT_EQ(groupHeaderHeight(22, 0, 2), 34, "larger");
        CHECK_FLOAT_EQ(groupHeaderHeight(22, 0, 7), 28, "unknown value is normal");
        CHECK_FLOAT_EQ(groupHeaderHeight(19, 1, 2), 31, "art aligned");
        CHECK_FLOAT_EQ(groupHeaderHeight(26, 3, 0), 26, "under art");
        for (long spacing = 0; spacing <= 2; spacing++) {
            CHECK_FLOAT_EQ(groupHeaderHeight(22, 2, spacing), 22, "Inline is a plain row");
        }

        g_context = "defaults";
        CHECK_FLOAT_EQ(base.rowHeight, 22, "row height");
        CHECK_FLOAT_EQ(base.headerHeight, 28, "header height");
        CHECK_FLOAT_EQ(base.albumArtSize, 64, "art size");
        CHECK_EQ(base.headerStyle, 0, "header style");
        CHECK_EQ(base.inlineSpacing, 3, "Album spacing defaults to Inset");
        auto inset = base;
        for (long style : {0L, 1L, 2L, 3L}) {
            inset.headerStyle = style;
            CHECK(inset.usesAlbumInset(), "Inset applies to all List headers");
            CHECK_EQ(displayPolicy(inset).inlineSpacingRows, 1, "one short padding row");
        }
        for (long saved : {0L, 1L, 2L}) {
            auto old = inset;
            old.inlineSpacing = saved;
            CHECK(!old.usesAlbumInset(), "stored whole-row options keep their old meaning");
            CHECK_EQ(displayPolicy(old).inlineSpacingRows, saved, "stored spacing row count");
            CHECK_EQ(diffSettings(inset, old), kLayout, "switching to Inset reflows without detection");
        }
        CHECK_EQ(base.displaySize, 1, "display size");
        CHECK_EQ(base.groupHeaderSpacing, 1, "header spacing");
        CHECK(base.headerPattern.empty(), "no pattern, no grouping, until loaded");
        CHECK(base.groupPattern.empty(), "no group pattern");
        CHECK(base.showFirstSubgroup, "show first subgroup");
        CHECK(!base.hideSingleSubgroup, "hide single subgroup");
        CHECK(base.nowPlayingShading, "shading");
        CHECK(base.dimParentheses, "dim parentheses");
        CHECK(!base.showGroupDuration, "group duration");
        CHECK(!base.glass, "glass");
        CHECK(!base.debugRendering, "debug rendering");
        CHECK(!base.dragToFinderMove, "drag to Finder copies");
        CHECK_EQ(base.linkClick, 0, "a click on a link opens it");
        for (int64_t stored : {-1, 0, 2, 7}) CHECK_EQ(acceptedLinkClick(stored), 0, "anything but 1 opens");
        CHECK_EQ(acceptedLinkClick(1), 1, "1 edits");
        CHECK(!base.albumColors, "album colors off (opt-in)");
        CHECK_EQ(base.displayStyle, 0, "List");
        CHECK_EQ(base.rowsGroupHeaders, 1, "Rows' headers light");
        CHECK_EQ(base.gridTileSize, 1, "Grid's tiles medium");
    }
    TEST_MAIN_END();
}
