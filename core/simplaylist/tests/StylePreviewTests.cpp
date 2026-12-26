//
//  StylePreviewTests.cpp
//  foo_simplaylist_mac
//
//  The live style preview's session and the switch pin (core/simplaylist/StylePreview.h). pinnedAnchor into the pin's own
//  style, exact, and into another, re-based for the column header from the capture's first track at or below the top. A
//  session that begins, shows A, B and the stored settings with the anchor each should have, and reverts to the pin
//  exactly, with no drift over A -> B -> C -> A. A commit that shows its choice once, stores two keys once, and whose own
//  load applies nothing. A load from another panel meanwhile, which keeps the preview; an edit of the pin's playlist, which
//  moves the pin with its tracks. isStyleSwitch. The switch pin, kept while the viewport stays put and dropped when it
//  moves, and never held for another playlist. The welcome sheet's look: applyLook reads each key as the loader does; its
//  session keeps the look over a load, ignores the menu's calls, keeps after Done's writes with nothing applied, and
//  reverts to the pin; its pin holds while its tracks are where the last step left them on screen. List's sideways scroll
//  as a preview holds it (PreviewOriginHold). A kind's style pinned as the base, and "Same as Playlists" on a linked panel.
//
//  The same on a real list: extensions/foo_jl_simplaylist_mac/Tests/StylePreviewTests.mm.
//

#include "simplaylist/StylePreview.h"
#include "simplaylist/DisplayStyle.h"
#include "simplaylist/DisplayStyleOptions.h"
#include "simplaylist/PlaylistDelta.h"
#include "common/UiMetrics.h"
#include "TestHarness.h"

#include <cmath>
#include <cstdint>
#include <map>
#include <optional>
#include <string>
#include <vector>

using namespace jl::simplaylist;

namespace {

#define CHECK_ANCHOR(got, wantIndex, wantOffset, what)                                                                  \
    do {                                                                                                                \
        const ScrollAnchor chk_got = (got);                                                                             \
        CHECK_EQ(chk_got.index, (wantIndex), what);                                                                     \
        CHECK_FLOAT_EQ(chk_got.offset, (wantOffset), what);                                                             \
    } while (0)

// The column header at its normal size, shown in List only (DisplayStyle.h), as the controller's showsColumnHeaderFor:
// has it with the host's chrome showing one.
const double kHeader = 28;
double headerTop(const SimPlaylistSettings &settings) {
    return styleShowsColumnHeader(settings.displayStyle) ? kHeader : 0;
}

// The choices by name (kDisplayStyleChoices' order).
constexpr std::int64_t kListUnderArt = 3;
constexpr std::int64_t kRowsLight = 4;
constexpr std::int64_t kRowsNone = 5;
constexpr std::int64_t kGridSmall = 6;
constexpr std::int64_t kGridMedium = 7;

SimPlaylistSettings storedDefaults() {
    SimPlaylistSettings s;
    s.headerHeight = groupHeaderHeight(s.rowHeight, s.headerStyle, s.groupHeaderSpacing);
    return s;
}

// What the controller does with a step: applies what differs from what the panel shows, at the step's anchor.
struct FakePanel {
    SimPlaylistSettings shown = storedDefaults();
    ScrollAnchor at;
    int applies = 0;
    unsigned lastClasses = 0;

    void apply(const StylePreviewStep &step) {
        lastClasses = diffSettings(shown, step.settings);
        if (lastClasses == 0) return;
        applies++;
        shown = step.settings;
        at = step.anchor;
    }
    // A SettingsChanged: the load, through the session's overlay; the anchor isn't the pin's (the capture path).
    void load(const StylePreview &preview, const SimPlaylistSettings &stored) {
        lastClasses = diffSettings(shown, preview.overlay(stored));
        if (lastClasses == 0) return;
        applies++;
        shown = preview.overlay(stored);
    }
};

// The keys the item's action writes, onto a stored copy, as the loader reads them back (DisplayStyleOptionsTests checks
// the loader's side).
int writeChoice(SimPlaylistSettings &stored, std::int64_t choice) {
    int writes = 0;
    for (const DisplayStyleKeyWrite &write : choiceKeyWrites(kDisplayStyleChoices[choice])) {
        writes++;
        switch (write.key) {
            case DisplayStyleKey::DisplayStyle:
                stored.displayStyle = write.value;
                break;
            case DisplayStyleKey::HeaderStyle:
                stored.headerStyle = write.value;
                stored.headerHeight = groupHeaderHeight(stored.rowHeight, stored.headerStyle, stored.groupHeaderSpacing);
                break;
            case DisplayStyleKey::RowsGroupHeaders:
                stored.rowsGroupHeaders = write.value;
                break;
            case DisplayStyleKey::GridTileSize:
                stored.gridTileSize = write.value;
                break;
            case DisplayStyleKey::LinkedDisplayStyle:
            case DisplayStyleKey::SearchDisplayStyle:
            case DisplayStyleKey::RadioDisplayStyle:
                break;  // a kind's style: choiceKeyWrites never gives one
        }
    }
    return writes;
}

void testPinnedAnchor() {
    g_context = "pinned anchor";
    // The right-clicked track 300 points below the top of List, the header shown.
    const StylePin item = pinOfItem(ScrollAnchor{1503, -300}, kDisplayStyleList, kHeader);
    CHECK_ANCHOR(pinnedAnchor(item, kDisplayStyleList, kHeader), 1503, -300, "List again: as read");
    CHECK_ANCHOR(pinnedAnchor(item, kDisplayStyleRows, 0), 1503, -328, "Rows: the header gone, the track where it was");
    CHECK_ANCHOR(pinnedAnchor(item, kDisplayStyleGrid, 0), 1503, -328, "Grid too");
    // Read in Rows, where no header shows: into List the header comes back above it.
    const StylePin rows = pinOfItem(ScrollAnchor{1503, -300}, kDisplayStyleRows, 0);
    CHECK_ANCHOR(pinnedAnchor(rows, kDisplayStyleList, kHeader), 1503, -272, "into List: the header back");
    CHECK_ANCHOR(pinnedAnchor(rows, kDisplayStyleRows, 0), 1503, -300, "Rows with other options: as read");
    // A capture with its track partly above the top: into another style from the next track, as the switch has done
    // since Y4; into its own style, as captured.
    const StylePin capture = pinOfCapture(ScrollAnchor{1503, 10}, -12.0, kDisplayStyleList, kHeader);
    CHECK_ANCHOR(pinnedAnchor(capture, kDisplayStyleList, kHeader), 1503, 10, "a capture into its own style: as captured");
    CHECK_ANCHOR(pinnedAnchor(capture, kDisplayStyleRows, 0), 1504, -40, "into Rows: the next track, the header gone");
    const StylePin last = pinOfCapture(ScrollAnchor{1503, 10}, std::nullopt, kDisplayStyleList, kHeader);
    CHECK_ANCHOR(pinnedAnchor(last, kDisplayStyleRows, 0), 1503, -18, "the last track stays, the header's height lower");
    // What the controller gave before D190 for a fresh pin: anchorAtOrBelowTop, then anchorAcrossStyles.
    for (double offset : {-300.0, -28.0, 0.0, 10.0, 25.0}) {
        for (std::int64_t from : {0L, 1L, 2L}) {
            for (std::int64_t to : {0L, 1L, 2L}) {
                g_context = "pinned anchor: as before D190, offset " + std::to_string(offset) + ", " + std::to_string(from) +
                            " to " + std::to_string(to);
                const ScrollAnchor captured{700, offset};
                const double fromTop = from == kDisplayStyleList ? kHeader : 0;
                const double toTop = to == kDisplayStyleList ? kHeader : 0;
                const StylePin fresh = pinOfCapture(captured, -40.0, from, fromTop);
                const ScrollAnchor before =
                    from == to ? captured : anchorAcrossStyles(anchorAtOrBelowTop(captured, -40.0), false, fromTop - toTop);
                CHECK_ANCHOR(pinnedAnchor(fresh, to, toTop), before.index, before.offset, "the same anchor");
            }
        }
    }
}

void testSessionSteps() {
    g_context = "session: begin, A, B, the stored settings, revert";
    const SimPlaylistSettings stored = storedDefaults();
    StylePreview preview;
    FakePanel panel;
    CHECK(!preview.active(), "no session before the menu opens");
    CHECK(preview.begin(pinOfItem(ScrollAnchor{40, -120}, kDisplayStyleList, kHeader)), "begins");
    CHECK(preview.active() && !preview.committed() && preview.choice() == -1, "shows the stored settings");
    CHECK(!preview.begin(pinOfItem(ScrollAnchor{1, 0}, kDisplayStyleRows, 0)), "a second open resumes: no new pin");
    CHECK_EQ(preview.pin().anchor.index, 40, "the first pin kept");

    panel.apply(preview.preview(stored, kRowsLight, headerTop));
    CHECK_EQ(panel.shown.displayStyle, kDisplayStyleRows, "A: Rows");
    CHECK_EQ(panel.shown.rowsGroupHeaders, 1, "with light headers");
    CHECK_ANCHOR(panel.at, 40, -148, "A: the track where it was, the header gone");
    CHECK_EQ(panel.lastClasses & kGrouping, 0, "nothing detects");

    panel.apply(preview.preview(stored, kGridMedium, headerTop));
    CHECK_EQ(panel.shown.displayStyle, kDisplayStyleGrid, "B: Grid");
    CHECK_EQ(panel.shown.gridTileSize, 1, "medium tiles");
    CHECK_ANCHOR(panel.at, 40, -148, "B: from the pin, not from A");

    panel.apply(preview.preview(stored, -1, headerTop));
    CHECK(diffSettings(panel.shown, stored) == 0, "a title or nothing: the stored settings");
    CHECK_ANCHOR(panel.at, 40, -120, "at the pin exactly");
    CHECK_EQ(preview.choice(), -1, "nothing shown over them");

    panel.apply(preview.preview(stored, kListUnderArt, headerTop));
    CHECK_EQ(panel.shown.headerStyle, 3, "List under the art");
    CHECK(panel.shown.headerHeight == groupHeaderHeight(panel.shown.rowHeight, 3, panel.shown.groupHeaderSpacing),
          "its header height as the loader has it");
    CHECK_ANCHOR(panel.at, 40, -120, "List's own style: the pin as read");

    panel.apply(preview.preview(stored, 99, headerTop));
    CHECK(diffSettings(panel.shown, stored) == 0, "an index out of range: the stored settings");

    panel.apply(preview.preview(stored, kGridSmall, headerTop));
    const int applies = panel.applies;
    const std::optional<StylePreviewStep> back = preview.revert(stored, headerTop);
    CHECK(back.has_value(), "a revert");
    if (back) panel.apply(*back);
    CHECK(diffSettings(panel.shown, stored) == 0, "reverted: the stored settings");
    CHECK_ANCHOR(panel.at, 40, -120, "at the pin exactly");
    CHECK_EQ(panel.applies, applies + 1, "one apply");
    CHECK(!preview.active(), "the session is over");
    CHECK(!preview.revert(stored, headerTop).has_value(), "a second revert: nothing");
    CHECK(diffSettings(preview.overlay(stored), stored) == 0, "a load after it: as stored");
}

void testNoDrift() {
    g_context = "session: A, B, C, A";
    const SimPlaylistSettings stored = storedDefaults();
    StylePreview preview;
    FakePanel panel;
    preview.begin(pinOfCapture(ScrollAnchor{900, 6}, -16.0, kDisplayStyleList, kHeader));
    panel.apply(preview.preview(stored, kRowsLight, headerTop));
    const ScrollAnchor firstA = panel.at;
    const SimPlaylistSettings firstShown = panel.shown;
    for (std::int64_t choice : {kGridMedium, kRowsNone, kListUnderArt, kGridSmall, kRowsLight}) panel.apply(preview.preview(stored, choice, headerTop));
    CHECK(diffSettings(panel.shown, firstShown) == 0, "A again: the same settings");
    CHECK_ANCHOR(panel.at, firstA.index, firstA.offset, "and the same anchor: no drift");
    CHECK_ANCHOR(firstA, 901, -44, "from the capture's next track, the header gone");
    const std::optional<StylePreviewStep> back = preview.revert(stored, headerTop);
    if (back) panel.apply(*back);
    CHECK_ANCHOR(panel.at, 900, 6, "the revert: the capture exactly");
}

void testCommit() {
    g_context = "session: commit";
    SimPlaylistSettings stored = storedDefaults();
    StylePreview preview;
    FakePanel panel;
    preview.begin(pinOfItem(ScrollAnchor{12, -60}, kDisplayStyleList, kHeader));
    panel.apply(preview.preview(stored, kRowsLight, headerTop));
    const int applies = panel.applies;

    // Grid chosen before its highlight's delay ran out: the commit shows it at the pin, then the action stores it.
    const std::optional<StylePreviewStep> step = preview.commit(stored, kGridMedium, headerTop);
    CHECK(step.has_value(), "a step");
    if (step) panel.apply(*step);
    CHECK_EQ(panel.applies, applies + 1, "shown once");
    CHECK_EQ(panel.shown.displayStyle, kDisplayStyleGrid, "Grid");
    CHECK_ANCHOR(panel.at, 12, -88, "at the pin");
    CHECK(preview.committed(), "committed");
    const int writes = writeChoice(stored, kGridMedium);
    CHECK_EQ(writes, 2, "two keys stored, once each: the style and its option");
    // The action's SettingsChanged: this panel loads what's now stored, with the choice kept over it.
    panel.load(preview, stored);
    CHECK_EQ(panel.lastClasses, 0, "this panel's load finds nothing to apply");
    CHECK_EQ(panel.applies, applies + 1, "applied once in all");
    CHECK(!preview.revert(stored, headerTop).has_value(), "the menu's revert after it: nothing");
    CHECK(preview.preview(stored, kRowsNone, headerTop).settings.displayStyle == kDisplayStyleGrid,
          "a highlight after it changes nothing");
    preview.end();
    panel.load(preview, stored);
    CHECK_EQ(panel.lastClasses, 0, "the session over: what's stored is what it shows");

    g_context = "session: commit of what's shown";
    StylePreview again;
    FakePanel shown;
    again.begin(pinOfItem(ScrollAnchor{12, -60}, kDisplayStyleList, kHeader));
    shown.apply(again.preview(storedDefaults(), kGridMedium, headerTop));
    const int before = shown.applies;
    const std::optional<StylePreviewStep> same = again.commit(storedDefaults(), kGridMedium, headerTop);
    if (same) shown.apply(*same);
    CHECK_EQ(shown.applies, before, "the choice already shown: nothing to apply");

    g_context = "session: commit with no session";
    StylePreview none;
    CHECK(!none.commit(storedDefaults(), kGridMedium, headerTop).has_value(),
          "no step: the stored choice's SettingsChanged applies it at the capture");
}

void testLoadMidPreview() {
    g_context = "session: a load mid-preview";
    SimPlaylistSettings stored = storedDefaults();
    StylePreview preview;
    FakePanel panel;
    preview.begin(pinOfItem(ScrollAnchor{5, -30}, kDisplayStyleList, kHeader));
    panel.apply(preview.preview(stored, kRowsNone, headerTop));
    const SimPlaylistSettings previewed = panel.shown;

    // A redraw notification: nothing stored changed.
    panel.load(preview, stored);
    CHECK_EQ(panel.lastClasses, 0, "a load with nothing new keeps the preview, and applies nothing");

    // Another panel's Preferences change: the glass background, an appearance setting.
    stored.glass = !stored.glass;
    panel.load(preview, stored);
    CHECK_EQ(panel.lastClasses, kAppearance, "only that applies");
    CHECK_EQ(panel.shown.displayStyle, kDisplayStyleRows, "the preview kept");
    CHECK_EQ(panel.shown.rowsGroupHeaders, 0, "with its option");
    CHECK(panel.shown.glass == stored.glass, "and the change taken");

    // A stored style change from elsewhere doesn't undo it either: the choice is over the stored settings.
    stored.displayStyle = kDisplayStyleGrid;
    panel.load(preview, stored);
    CHECK_EQ(panel.shown.displayStyle, kDisplayStyleRows, "the stored style under it");

    // The revert goes to what's stored now, the change from elsewhere included, at the pin re-based into that style.
    const std::optional<StylePreviewStep> back = preview.revert(stored, headerTop);
    if (back) panel.apply(*back);
    CHECK_EQ(panel.shown.displayStyle, kDisplayStyleGrid, "the revert: the stored style");
    CHECK(panel.shown.glass == stored.glass, "and the glass");
    CHECK_ANCHOR(panel.at, 5, -58, "the pin re-based into Grid");
    (void)previewed;
}

// A2a (display-profiles design A.3, C1): the controller hands the session the stored settings with the kind's style
// pinned (-panelStoredSettings, withLayoutStyle), so on a linked panel, display_style List with the kind in Rows, a
// preview with no option, a revert and a keep step back to Rows, not Main's List. The control: handed the raw stored
// settings, as before A2a, the same revert lands in List.
void testKindPinnedBase() {
    g_context = "kind-pinned base: the menu";
    const SimPlaylistSettings stored = storedDefaults();  // display_style List
    const SimPlaylistSettings linked = withLayoutStyle(stored, kDisplayStyleRows);
    {
        StylePreview preview;
        FakePanel panel;
        panel.shown = linked;
        preview.begin(pinOfItem(ScrollAnchor{40, -92}, kDisplayStyleRows, 0));
        panel.apply(preview.preview(linked, kGridMedium, headerTop));
        CHECK_EQ(panel.shown.displayStyle, kDisplayStyleGrid, "Grid previewed over the linked base");
        panel.apply(preview.preview(linked, -1, headerTop));
        CHECK_EQ(panel.shown.displayStyle, kDisplayStyleRows, "no option: the kind's Rows, not Main's List");
        panel.apply(preview.preview(linked, kListUnderArt, headerTop));
        CHECK_EQ(panel.shown.displayStyle, kDisplayStyleList, "a List option previewed");
        const std::optional<StylePreviewStep> back = preview.revert(linked, headerTop);
        CHECK(back.has_value(), "a revert");
        if (back) panel.apply(*back);
        CHECK_EQ(panel.shown.displayStyle, kDisplayStyleRows, "reverted to the kind's Rows");
        CHECK(diffSettings(panel.shown, linked) == 0, "the linked base exactly");
        CHECK_ANCHOR(panel.at, 40, -92, "at the pin");
    }
    {
        // The control: the raw stored settings, as the sites passed before -panelStoredSettings.
        StylePreview preview;
        FakePanel panel;
        panel.shown = linked;
        preview.begin(pinOfItem(ScrollAnchor{40, -92}, kDisplayStyleRows, 0));
        panel.apply(preview.preview(stored, kGridMedium, headerTop));
        const std::optional<StylePreviewStep> back = preview.revert(stored, headerTop);
        if (back) panel.apply(*back);
        CHECK_EQ(panel.shown.displayStyle, kDisplayStyleList, "control: the raw base reverts a linked panel to List");
    }

    g_context = "kind-pinned base: the welcome keep";
    {
        // A panel that went to a linked playlist with the sheet up had its session ended there; one that showed Main's
        // look on its own base keeps, after Done stored Grid, what its own base says: Grid for Main, Rows for linked.
        StylePreview preview;
        FakePanel panel;
        panel.shown = linked;
        preview.begin(pinOfItem(ScrollAnchor{12, -40}, kDisplayStyleRows, 0), StylePreviewOwner::Welcome);
        PreviewLook look;
        look.displayStyle = kDisplayStyleGrid;
        panel.apply(preview.previewLook(linked, look, headerTop));
        CHECK_EQ(panel.shown.displayStyle, kDisplayStyleGrid, "the look shown");
        SimPlaylistSettings doneStored = stored;
        doneStored.displayStyle = kDisplayStyleGrid;  // Done writes Main's display_style
        const std::optional<StylePreviewStep> kept = preview.keep(withLayoutStyle(doneStored, kDisplayStyleRows), headerTop);
        CHECK(kept.has_value(), "a keep step");
        if (kept) panel.apply(*kept);
        CHECK_EQ(panel.shown.displayStyle, kDisplayStyleRows, "kept on the linked base: Rows, not Main's new Grid");
    }
}

// A2b (display-profiles design A.5, answer 4): on a linked panel, "Same as Playlists" previews and commits display_style
// as stored, the ordinary style the controller hands in, over the panel's base, its options as stored; without one it is
// the stored settings, as -1. A revert steps back to the kind's base.
void testSameAsPlaylists() {
    g_context = "Same as Playlists";
    SimPlaylistSettings stored = storedDefaults();
    stored.gridTileSize = 2;
    const SimPlaylistSettings linked = withLayoutStyle(stored, kDisplayStyleRows);  // the linked base: Rows
    {
        StylePreview preview;
        FakePanel panel;
        panel.shown = linked;
        preview.begin(pinOfItem(ScrollAnchor{40, -92}, kDisplayStyleRows, 0));
        panel.apply(preview.preview(linked, kStyleChoiceSameAsPlaylists, headerTop, kDisplayStyleGrid));
        CHECK_EQ(panel.shown.displayStyle, kDisplayStyleGrid, "the ordinary style shown");
        CHECK_EQ(panel.shown.gridTileSize, 2, "with the options as stored");
        CHECK_EQ(preview.choice(), kStyleChoiceSameAsPlaylists, "the session's choice");
        CHECK_EQ(preview.overlay(linked).displayStyle, kDisplayStyleGrid, "a load mid-preview keeps it");
        panel.apply(preview.preview(linked, kGridMedium, headerTop));
        CHECK(panel.shown.displayStyle == kDisplayStyleGrid && panel.shown.gridTileSize == 1, "an option after it");
        panel.apply(preview.preview(linked, kStyleChoiceSameAsPlaylists, headerTop, kDisplayStyleList));
        CHECK_EQ(panel.shown.displayStyle, kDisplayStyleList, "Same as again, Main in List");
        const std::optional<StylePreviewStep> back = preview.revert(linked, headerTop);
        if (back) panel.apply(*back);
        CHECK(back.has_value() && panel.shown.displayStyle == kDisplayStyleRows, "reverted to the kind's Rows");
        CHECK(diffSettings(panel.shown, linked) == 0, "the linked base exactly");
    }
    {
        StylePreview preview;
        FakePanel panel;
        panel.shown = linked;
        preview.begin(pinOfItem(ScrollAnchor{40, -92}, kDisplayStyleRows, 0));
        panel.apply(preview.preview(linked, kStyleChoiceSameAsPlaylists, headerTop));
        CHECK_EQ(panel.shown.displayStyle, kDisplayStyleRows, "no ordinary style handed in: the stored settings, as -1");
        CHECK_EQ(preview.choice(), -1, "no choice");
        const std::optional<StylePreviewStep> step =
            preview.commit(linked, kStyleChoiceSameAsPlaylists, headerTop, kDisplayStyleList);
        if (step) panel.apply(*step);
        CHECK(step.has_value() && panel.shown.displayStyle == kDisplayStyleList, "committed: Main's List");
        // The commit's own SettingsChanged load: the kind now follows, so the base is Main's own settings.
        CHECK_EQ(preview.overlay(stored).displayStyle, kDisplayStyleList, "the overlay holds List over the new base");
        preview.end();
        CHECK(diffSettings(preview.overlay(linked), linked) == 0, "ended: as stored");
    }
}

// The row height the loader gives a row size, as common/UiMetrics.h has it.
double rowHeightOf(std::int64_t size) {
    return (double)jl::ui::rowHeight(static_cast<jl::ui::SizeVariant>(size));
}

// The welcome sheet's look (D310): each key as the loader reads it back, and nothing else.
void testApplyLook() {
    g_context = "applyLook";
    const SimPlaylistSettings stored = storedDefaults();
    CHECK(diffSettings(applyLook(stored, PreviewLook{}), stored) == 0, "an empty look: the stored settings");

    PreviewLook style;
    style.displayStyle = kDisplayStyleRows;
    const SimPlaylistSettings rows = applyLook(stored, style);
    CHECK_EQ(rows.displayStyle, kDisplayStyleRows, "the style");
    CHECK(rows.rowHeight == stored.rowHeight && rows.displaySize == stored.displaySize, "the row size as stored");
    CHECK_EQ(diffSettings(stored, rows), kLayout, "a style is kLayout");

    PreviewLook large;
    large.displaySize = 2;
    large.rowHeight = rowHeightOf(2);
    SimPlaylistSettings spaced = stored;
    spaced.groupHeaderSpacing = 2;
    spaced.headerHeight = groupHeaderHeight(spaced.rowHeight, spaced.headerStyle, spaced.groupHeaderSpacing);
    const SimPlaylistSettings big = applyLook(spaced, large);
    CHECK_EQ(big.displaySize, 2, "the row size");
    CHECK_FLOAT_EQ(big.rowHeight, 26.0, "its row height, as the loader gives Large");
    CHECK_FLOAT_EQ(big.headerHeight, groupHeaderHeight(26.0, spaced.headerStyle, 2), "the header row from it, with the spacing");
    CHECK_EQ(big.displayStyle, spaced.displayStyle, "the style as stored");
    CHECK_EQ(diffSettings(spaced, big), kAppearance | kLayout, "a row size is kAppearance and kLayout");

    PreviewLook tiles;
    tiles.displayStyle = kDisplayStyleGrid;
    tiles.gridTileSize = 0;
    const SimPlaylistSettings grid = applyLook(stored, tiles);
    CHECK_EQ(grid.displayStyle, kDisplayStyleGrid, "Grid");
    CHECK_EQ(grid.gridTileSize, 0, "small tiles");

    PreviewLook odd;
    odd.displayStyle = 9;
    odd.gridTileSize = 7;
    const SimPlaylistSettings read = applyLook(stored, odd);
    CHECK_EQ(read.displayStyle, kDisplayStyleList, "a style no build draws reads as List, as the loader reads it");
    CHECK_EQ(read.gridTileSize, 2, "a tile size clamps, as the loader clamps it");
}

// The welcome sheet's session (D310): its look over the stored settings at the pin, kept over a load, untouched by the
// menu's calls; Done's keep after the writes applies nothing; the revert goes back to the pin exactly.
void testWelcomeSession() {
    g_context = "welcome: a look, a load, the menu's calls, Done's keep";
    SimPlaylistSettings stored = storedDefaults();
    StylePreview preview;
    FakePanel panel;
    CHECK(preview.begin(pinOfItem(ScrollAnchor{30, -90}, kDisplayStyleList, kHeader), StylePreviewOwner::Welcome),
          "begins for the sheet");
    CHECK(preview.owner() == StylePreviewOwner::Welcome && !preview.look(), "its owner, no look yet");
    CHECK(diffSettings(preview.overlay(stored), stored) == 0, "nothing over the stored settings before the first look");
    CHECK(!preview.begin(pinOfItem(ScrollAnchor{1, 0}, kDisplayStyleRows, 0)), "a menu opening: nothing begins");
    CHECK(preview.owner() == StylePreviewOwner::Welcome, "the sheet's still");

    PreviewLook look;
    look.displayStyle = kDisplayStyleRows;
    panel.apply(preview.previewLook(stored, look, headerTop));
    CHECK_EQ(panel.shown.displayStyle, kDisplayStyleRows, "Rows shown");
    CHECK_ANCHOR(panel.at, 30, -118, "the track where it was, the header gone");
    look.displaySize = 2;
    look.rowHeight = rowHeightOf(2);
    panel.apply(preview.previewLook(stored, look, headerTop));
    CHECK_EQ(panel.shown.displaySize, 2, "then Large rows");
    CHECK_ANCHOR(panel.at, 30, -118, "from the pin again");
    CHECK(preview.look() && *preview.look() == look, "the look held");

    // The menu's calls leave the sheet's session as it is.
    const int applies = panel.applies;
    panel.apply(preview.preview(stored, kGridSmall, headerTop));
    CHECK_EQ(panel.applies, applies, "a menu's highlight shows nothing new");
    CHECK_EQ(preview.choice(), -1, "and takes no choice");
    CHECK(!preview.commit(stored, kGridSmall, headerTop).has_value(), "a menu's commit is no step of it");
    CHECK(!preview.committed(), "nor commits it");
    CHECK(!preview.revert(stored, headerTop).has_value(), "the menu's revert: nothing");
    preview.end();
    CHECK(preview.active(), "the menu's end: the sheet's session goes on");

    // Another panel's change meanwhile: kept under the look.
    stored.glass = !stored.glass;
    panel.load(preview, stored);
    CHECK_EQ(panel.lastClasses, kAppearance, "only the change applies");
    CHECK_EQ(panel.shown.displayStyle, kDisplayStyleRows, "the look kept");

    // Done: its writes stored, the SettingsChanged load keeps the look over them and finds nothing; the keep neither.
    stored.displayStyle = kDisplayStyleRows;
    stored.displaySize = 2;
    stored.rowHeight = rowHeightOf(2);
    stored.headerHeight = groupHeaderHeight(stored.rowHeight, stored.headerStyle, stored.groupHeaderSpacing);
    const int beforeDone = panel.applies;
    panel.load(preview, stored);
    CHECK_EQ(panel.lastClasses, 0, "Done's SettingsChanged: nothing to apply");
    const std::optional<StylePreviewStep> kept = preview.keep(stored, headerTop);
    CHECK(kept.has_value(), "a keep step");
    if (kept) panel.apply(*kept);
    CHECK_EQ(panel.lastClasses, 0, "the keep applies nothing: no revert, no second draw");
    CHECK_EQ(panel.applies, beforeDone, "nothing applied since the answer");
    CHECK(preview.committed() && !preview.look(), "committed, nothing over the stored settings");
    CHECK(!preview.revert(stored, headerTop, StylePreviewOwner::Welcome).has_value(), "a revert after it: nothing");
    preview.end(StylePreviewOwner::Welcome);
    CHECK(!preview.active(), "over");
    panel.load(preview, stored);
    CHECK_EQ(panel.lastClasses, 0, "what's stored is what it shows");

    g_context = "welcome: a keep where a write didn't take";
    SimPlaylistSettings partly = storedDefaults();
    StylePreview again;
    FakePanel shown;
    again.begin(pinOfItem(ScrollAnchor{30, -90}, kDisplayStyleList, kHeader), StylePreviewOwner::Welcome);
    shown.apply(again.previewLook(partly, look, headerTop));
    partly.displayStyle = kDisplayStyleRows;  // the style took, the row size didn't
    const std::optional<StylePreviewStep> step = again.keep(partly, headerTop);
    if (step) shown.apply(*step);
    CHECK_EQ(shown.shown.displayStyle, kDisplayStyleRows, "the style written");
    CHECK_EQ(shown.shown.displaySize, partly.displaySize, "the row size as stored");
    CHECK_EQ(shown.lastClasses, kAppearance | kLayout, "applied back");

    g_context = "welcome: Skip reverts to the pin exactly";
    const SimPlaylistSettings base = storedDefaults();
    StylePreview skip;
    FakePanel skipped;
    skip.begin(pinOfCapture(ScrollAnchor{900, 6}, -16.0, kDisplayStyleList, kHeader), StylePreviewOwner::Welcome);
    skipped.apply(skip.previewLook(base, look, headerTop));
    CHECK_EQ(skipped.shown.displayStyle, kDisplayStyleRows, "the look shown");
    CHECK(!skip.revert(base, headerTop).has_value(), "the menu's revert can't end it");
    const std::optional<StylePreviewStep> back = skip.revert(base, headerTop, StylePreviewOwner::Welcome);
    CHECK(back.has_value(), "the sheet's revert");
    if (back) skipped.apply(*back);
    CHECK(diffSettings(skipped.shown, base) == 0, "the stored settings");
    CHECK_ANCHOR(skipped.at, 900, 6, "at the pin exactly");
    CHECK(!skip.active(), "over");

    g_context = "welcome: the sheet's calls leave a menu's session alone";
    StylePreview menu;
    FakePanel menuPanel;
    menu.begin(pinOfItem(ScrollAnchor{12, -60}, kDisplayStyleList, kHeader));
    menuPanel.apply(menu.preview(base, kGridMedium, headerTop));
    const int menuApplies = menuPanel.applies;
    menuPanel.apply(menu.previewLook(base, look, headerTop));
    CHECK_EQ(menuPanel.applies, menuApplies, "the sheet's look shows nothing new");
    CHECK(!menu.look(), "and isn't held");
    CHECK(!menu.keep(base, headerTop).has_value(), "no keep");
    CHECK(!menu.revert(base, headerTop, StylePreviewOwner::Welcome).has_value(), "no revert by the sheet");
    menu.end(StylePreviewOwner::Welcome);
    CHECK(menu.active() && menu.choice() == kGridMedium, "nor an end: the menu's choice still shown");
    CHECK(!StylePreview().keep(base, headerTop).has_value(), "no keep with no session");
}

// Where tracks are on screen, for StylePreview's landed and pinHolds: a track's offset as the controller reads it from the
// view (-offsetOfPlaylistIndex:offset:), from a table; a track not in it has no row.
struct Screen {
    std::map<size_t, double> offsets;
    auto offsetOf() const {
        return [this](size_t index) -> std::optional<double> {
            const auto found = offsets.find(index);
            if (found == offsets.end()) return std::nullopt;
            return found->second;
        };
    }
};

// The welcome sheet's session lasts while the sheet is up, and its panels stay in use: its pin holds only while its tracks
// are where the last step left them on screen, in a clip of the same size, in the playlist it was read in (pinHolds, D313);
// otherwise the controller reads it again where the panel is (repin), and the next step, the keep and the revert go by
// that, not by the begin's. A reload that moves nothing on screen keeps it.
void testWelcomeRepin() {
    g_context = "welcome: the pin while the panel stays put";
    const SimPlaylistSettings stored = storedDefaults();
    PreviewLook rows;
    rows.displayStyle = kDisplayStyleRows;
    PreviewLook large = rows;
    large.displaySize = 2;
    large.rowHeight = rowHeightOf(2);
    const ViewportMark at{1200, 400, 300, 90000, 7};
    StylePreview preview;
    FakePanel panel;
    preview.begin(pinOfItem(ScrollAnchor{10, -40}, kDisplayStyleList, kHeader), StylePreviewOwner::Welcome);
    Screen screen;
    CHECK(!preview.pinHolds(at, true, screen.offsetOf()), "nothing landed yet: no step to hold it by");
    panel.apply(preview.previewLook(stored, rows, headerTop));
    CHECK_ANCHOR(panel.at, 10, -68, "Rows: the track where it was, the header gone above it");
    screen.offsets = {{10, -68}, {11, -90}};
    preview.landed(at, screen.offsetOf());
    CHECK(preview.pinHolds(at, true, screen.offsetOf()), "where the step left it: held");
    Screen slop = screen;
    slop.offsets[10] += kViewportMarkSlopPt / 2;
    CHECK(preview.pinHolds(at, true, slop.offsetOf()), "within the slop: held");
    ViewportMark reloaded = at;
    reloaded.generation++;
    CHECK(preview.pinHolds(reloaded, true, screen.offsetOf()),
          "a reload of the rows that moved nothing (a regroup that found the same groups): held");
    ViewportMark regroupedAbove = reloaded;
    regroupedAbove.top += 28;
    regroupedAbove.documentHeight += 28;
    CHECK(preview.pinHolds(regroupedAbove, true, screen.offsetOf()),
          "a regroup above the view, the viewport's top track held to the pixel: nothing moved on screen, held");
    Screen regroupedBetween = screen;
    regroupedBetween.offsets[10] -= 28;
    CHECK(!preview.pinHolds(reloaded, true, regroupedBetween.offsetOf()),
          "a regroup between the top and the pinned track, the document's height the same: it moved on screen, not held");
    ViewportMark scrolled = at;
    scrolled.top += 9000;
    Screen scrolledScreen;
    scrolledScreen.offsets = {{10, 8932}, {11, 8910}};
    CHECK(!preview.pinHolds(scrolled, true, scrolledScreen.offsetOf()), "a scroll: not held");
    ViewportMark resized = at;
    resized.width -= 20;
    CHECK(!preview.pinHolds(resized, true, screen.offsetOf()), "a resize: not held");
    ViewportMark shorter = at;
    shorter.height -= 15;
    CHECK(!preview.pinHolds(shorter, true, screen.offsetOf()), "a shorter clip: not held");
    CHECK(!preview.pinHolds(at, true, Screen{}.offsetOf()), "the pinned track has no row: not held");
    CHECK(!preview.pinHolds(at, false, screen.offsetOf()), "another playlist on screen: not held");

    g_context = "welcome: a reload between two looks, then Skip";
    {
        StylePreview kept;
        FakePanel shown;
        kept.begin(pinOfItem(ScrollAnchor{10, -40}, kDisplayStyleList, kHeader), StylePreviewOwner::Welcome);
        shown.apply(kept.previewLook(stored, rows, headerTop));
        kept.landed(at, screen.offsetOf());
        // The rows reloaded with nothing moved: the controller finds the pin held and leaves it.
        CHECK(kept.pinHolds(reloaded, true, screen.offsetOf()), "held");
        shown.apply(kept.previewLook(stored, large, headerTop));
        CHECK_ANCHOR(shown.at, 10, -68, "Large rows at the pin the session began with");
        kept.landed(reloaded, screen.offsetOf());
        const std::optional<StylePreviewStep> back = kept.revert(stored, headerTop, StylePreviewOwner::Welcome);
        if (back) shown.apply(*back);
        CHECK(diffSettings(shown.shown, stored) == 0, "Skip: the stored settings");
        CHECK_ANCHOR(shown.at, 10, -40, "exactly where the session began");
    }

    g_context = "welcome: a scroll between two looks";
    // The capture there: track 500 starting 12 points above the top, the next 40 below it.
    preview.repin(pinOfCapture(ScrollAnchor{500, 12}, -40.0, kDisplayStyleRows, 0));
    CHECK_EQ(preview.pin().anchor.index, 500, "read again where the panel is");
    CHECK(preview.look() && *preview.look() == rows, "the look shown stays");
    Screen there;
    there.offsets = {{500, 12}, {501, -40}};
    CHECK(!preview.pinHolds(scrolled, true, there.offsetOf()), "nothing landed since: not held until the next step lands");
    panel.apply(preview.previewLook(stored, large, headerTop));
    CHECK_ANCHOR(panel.at, 500, 12, "Large rows where the panel was scrolled to, not back at track 10");
    preview.landed(scrolled, there.offsetOf());
    CHECK(preview.pinHolds(scrolled, true, there.offsetOf()), "held again where that step left it");

    g_context = "welcome: Skip after a scroll";
    const std::optional<StylePreviewStep> back = preview.revert(stored, headerTop, StylePreviewOwner::Welcome);
    CHECK(back.has_value(), "the sheet's revert");
    if (back) panel.apply(*back);
    CHECK(diffSettings(panel.shown, stored) == 0, "the stored settings");
    CHECK_ANCHOR(panel.at, 501, -12, "List from the first track at or below the top there, the header back above it");
    CHECK(!preview.active() && preview.pinHolds(scrolled, false, there.offsetOf()), "over: nothing left to hold");

    g_context = "welcome: Done after a playlist switch";
    StylePreview done;
    done.begin(pinOfItem(ScrollAnchor{10, -40}, kDisplayStyleList, kHeader), StylePreviewOwner::Welcome);
    done.previewLook(stored, rows, headerTop);
    done.landed(at, screen.offsetOf());
    CHECK(!done.pinHolds(at, false, screen.offsetOf()), "the panel shows another playlist: not held");
    done.repin(pinOfItem(ScrollAnchor{800, -60}, kDisplayStyleRows, 0));
    SimPlaylistSettings written = stored;
    written.displayStyle = kDisplayStyleRows;
    const std::optional<StylePreviewStep> kept = done.keep(written, headerTop);
    CHECK(kept.has_value(), "a keep step");
    if (kept) CHECK_ANCHOR(kept->anchor, 800, -60, "at the track in the playlist on screen");
    CHECK_EQ(done.pin().anchor.index, 800, "the pin Done holds as the switch pin");
    done.repin(pinOfItem(ScrollAnchor{1, 0}, kDisplayStyleRows, 0));
    CHECK_EQ(done.pin().anchor.index, 800, "after the keep: no repin");

    g_context = "welcome: the menu's session never reads its pin again";
    StylePreview menu;
    menu.begin(pinOfItem(ScrollAnchor{12, -60}, kDisplayStyleList, kHeader));
    menu.landed(at, screen.offsetOf());
    CHECK(menu.pinHolds(scrolled, false, Screen{}.offsetOf()), "always held: its tracking takes every event");
    menu.repin(pinOfItem(ScrollAnchor{1, 0}, kDisplayStyleRows, 0));
    CHECK_EQ(menu.pin().anchor.index, 12, "no repin");
    CHECK(StylePreview().pinHolds(scrolled, false, Screen{}.offsetOf()), "no session: nothing to read again");
}

// List's sideways scroll as a preview holds it (PreviewOriginHold): the menu's hold never moves; the welcome sheet's takes
// the user's sideways scroll in List between its steps (D313), and nothing else.
void testPreviewOriginHold() {
    g_context = "origin hold: the menu's session";
    PreviewOriginHold menu;
    CHECK(!menu.held().has_value(), "nothing held at first");
    CHECK(!menu.follow(30, true), "nothing to follow with nothing held");
    menu.hold(120);
    CHECK(!menu.follow(30, true), "no step noted: the menu's hold never moves");
    CHECK(menu.held() && *menu.held() == 120, "held where the session began");

    g_context = "origin hold: the welcome sheet's session";
    PreviewOriginHold welcome;
    welcome.landed(0);
    CHECK(!welcome.follow(30, true), "a note with nothing held is no note");
    welcome.hold(120);
    welcome.landed(120);  // a step in List: put back where it was
    CHECK(!welcome.follow(120, true), "nothing scrolled since: kept");
    CHECK(welcome.follow(40, true), "the user scrolled sideways in List: taken");
    CHECK(welcome.held() && *welcome.held() == 40, "at the user's position");
    CHECK(!welcome.follow(40, true), "and again: nothing new");
    welcome.landed(0);  // a step into Rows or Grid, as wide as the clip
    CHECK(!welcome.follow(0, false), "Rows or Grid: nothing to take");
    CHECK(!welcome.follow(15, false), "nor a change there that wasn't List's");
    CHECK(welcome.held() && *welcome.held() == 40, "the user's position kept for the step back into List");
    welcome.hold(200);
    CHECK(!welcome.follow(60, true), "a hold taken anew notes nothing until its first step");
    welcome.release();
    CHECK(!welcome.held().has_value(), "released");
    welcome.landed(10);
    CHECK(!welcome.follow(50, true), "nothing follows once released");
}

// An edit to the pin's playlist while the menu is open: the pin follows the tracks it names, through the edit's deltas
// as the session's held position does (PlaylistViewportSession::holdPositionThrough), so a step and the revert still land
// on them.
void testEditMidPreview() {
    const PlaylistRef list = *PlaylistRef::parse("00000000-0000-0000-0000-00000000000A");
    const SimPlaylistSettings stored = storedDefaults();
    // What the controller hands the session and the pin alike: the deltas for the playlist on screen.
    auto through = [](const PlaylistDelta &delta) {
        return [&delta](size_t index) { return translateIndex(std::vector<const PlaylistDelta *>{&delta}, index); };
    };

    g_context = "session: tracks inserted above the pin mid-preview";
    {
        StylePreview preview;
        FakePanel panel;
        // A capture of track 900 partly above the top: into another style from track 901.
        preview.begin(pinOfCapture(ScrollAnchor{900, 6}, -16.0, kDisplayStyleList, kHeader));
        panel.apply(preview.preview(stored, kRowsLight, headerTop));
        CHECK_ANCHOR(panel.at, 901, -44, "Rows: from the capture's next track");
        PlaylistChangeAccumulator changes;
        changes.noteInserted(list, 100, 3, 2000);
        const PlaylistDelta delta = changes.take();
        CHECK_EQ(through(delta)(900), 903, "the session's own anchor moves three on");
        preview.movePinThrough(through(delta));
        CHECK_ANCHOR(preview.pin().anchor, 903, 6, "the pin: its track, at its offset");
        CHECK_ANCHOR(preview.pin().across, 904, -16, "and the next track it goes by into another style");
        panel.apply(preview.preview(stored, kGridMedium, headerTop));
        CHECK_ANCHOR(panel.at, 904, -44, "Grid: the same track as Rows went by, moved with it");
        const std::optional<StylePreviewStep> back = preview.revert(stored, headerTop);
        if (back) panel.apply(*back);
        CHECK_ANCHOR(panel.at, 903, 6, "the revert: the captured track, moved, exactly");
    }

    g_context = "session: the pinned track removed mid-preview";
    {
        StylePreview preview;
        preview.begin(pinOfItem(ScrollAnchor{40, -120}, kDisplayStyleList, kHeader));
        PlaylistChangeAccumulator changes;
        changes.noteRemoved(list, {IndexRange{38, 41}}, 2000, 1997);
        const PlaylistDelta delta = changes.take();
        preview.movePinThrough(through(delta));
        CHECK_ANCHOR(preview.pin().anchor, 38, -120, "its next survivor, at its offset, as the session's anchor goes");
        CHECK_EQ(preview.pin().across.index, 38, "into another style too");
    }

    g_context = "session: tracks inserted below the pin mid-preview";
    {
        StylePreview preview;
        preview.begin(pinOfItem(ScrollAnchor{40, -120}, kDisplayStyleList, kHeader));
        PlaylistChangeAccumulator changes;
        changes.noteInserted(list, 1500, 10, 2000);
        const PlaylistDelta delta = changes.take();
        preview.movePinThrough(through(delta));
        CHECK_ANCHOR(preview.pin().anchor, 40, -120, "where it was");
    }

    g_context = "session: an edit with no session";
    {
        StylePreview none;
        none.movePinThrough([](size_t index) { return index + 5; });
        CHECK_EQ(none.pin().anchor.index, 0, "nothing moves");
        CHECK(!none.active(), "and nothing begins");
    }
}

void testIsStyleSwitch() {
    g_context = "isStyleSwitch";
    const SimPlaylistSettings list = storedDefaults();
    SimPlaylistSettings listInline = list;
    listInline.headerStyle = 2;
    SimPlaylistSettings listTiles = list;
    listTiles.gridTileSize = 2;
    SimPlaylistSettings rows = list;
    rows.displayStyle = kDisplayStyleRows;
    SimPlaylistSettings rowsNone = rows;
    rowsNone.rowsGroupHeaders = 0;
    SimPlaylistSettings rowsGlass = rows;
    rowsGlass.glass = !rows.glass;
    SimPlaylistSettings grid = list;
    grid.displayStyle = kDisplayStyleGrid;
    CHECK(!isStyleSwitch(list, list), "nothing");
    CHECK(!isStyleSwitch(list, listInline), "List's header style: List's own path, as before");
    CHECK(!isStyleSwitch(list, listTiles), "an option of another style, in List");
    CHECK(isStyleSwitch(list, rows) && isStyleSwitch(rows, list), "List and Rows");
    CHECK(isStyleSwitch(rows, rowsNone), "Rows' option");
    CHECK(isStyleSwitch(rows, grid) && isStyleSwitch(grid, list), "Grid");
    CHECK(!isStyleSwitch(rows, rowsGlass), "not a style field");
}

void testSwitchPinTable() {
    g_context = "switch pin";
    StyleSwitchPin held;
    const ViewportMark at{1200, 400, 300, 90000, 7};
    const StylePin first = pinOfCapture(ScrollAnchor{50, -28}, -50.0, kDisplayStyleList, kHeader);
    const StylePin second = pinOfCapture(ScrollAnchor{49, 20}, -28.0, kDisplayStyleRows, 0);
    CHECK(!held.holds(at), "nothing held at first");
    CHECK_EQ(held.pinFor(at, first).anchor.index, 50, "the first switch: its fresh pin");
    ViewportMark landed{1150, 400, 328, 80000, 8};
    held.landed(landed);
    CHECK(held.holds(landed), "held where the switch left the viewport");
    CHECK_EQ(held.pinFor(landed, second).anchor.index, 50, "the next switch with nothing moved: the first pin");
    held.landed(landed);
    ViewportMark scrolled = landed;
    scrolled.top += 5;
    CHECK(!held.holds(scrolled), "a scroll lets it go");
    ViewportMark pushed = landed;
    pushed.generation++;
    CHECK(!held.holds(pushed), "a push lets it go");
    ViewportMark resized = landed;
    resized.width -= 20;
    CHECK(!held.holds(resized), "a resize lets it go");
    ViewportMark taller = landed;
    taller.documentHeight += 22;
    CHECK(!held.holds(taller), "another document height lets it go");
    ViewportMark slop = landed;
    slop.top += kViewportMarkSlopPt / 2;
    CHECK(held.holds(slop), "within the slop: held");
    CHECK_EQ(held.pinFor(scrolled, second).anchor.index, 49, "after a scroll: the fresh pin");
    CHECK(!held.holds(scrolled), "and nothing landed yet");
    held.drop();
    CHECK(!held.pin().has_value() && !held.holds(landed), "dropped");
    held.hold(first, landed);
    CHECK(held.holds(landed) && held.pin()->anchor.index == 50, "a committed preview's pin held");

    g_context = "switch pin: a menu session's pin";
    CHECK_EQ(held.heldOr(landed, second).anchor.index, 50, "held: a session from the empty space begins with it");
    CHECK_EQ(held.heldOr(landed, second).style, kDisplayStyleList, "as read, in the style it was read in");
    CHECK_EQ(held.heldOr(scrolled, second).anchor.index, 49, "after a scroll: the capture");
    held.drop();
    CHECK_EQ(held.heldOr(landed, second).anchor.index, 49, "nothing held: the capture");

    g_context = "switch pin: a commit after a switch to another playlist";
    held.holdCommitted(first, landed, true);
    CHECK(held.holds(landed) && held.pin()->anchor.index == 50, "the same playlist: held");
    held.holdCommitted(first, landed, false);
    CHECK(!held.pin().has_value() && !held.holds(landed), "another playlist: dropped, not held");
    CHECK_EQ(held.heldOr(landed, second).anchor.index, 49, "the next menu session: its own capture");
    CHECK_EQ(held.pinFor(landed, second).anchor.index, 49, "the next config switch: its fresh pin");

    g_context = "switch pin: a revert";
    ViewportMark after = landed;
    after.generation += 3;  // the preview's own applies
    held.hold(first, landed);
    held.keepThroughRevert(landed, after, true);
    CHECK(held.holds(after) && held.pin()->anchor.index == 50, "back where the preview found it: kept");
    held.hold(first, landed);
    held.keepThroughRevert(landed, after, false);
    CHECK(!held.pin().has_value(), "another playlist on screen: dropped");
    held.hold(first, landed);
    ViewportMark elsewhere = after;
    elsewhere.top += 15;
    held.keepThroughRevert(landed, elsewhere, true);
    CHECK(!held.pin().has_value(), "the viewport elsewhere: dropped");
}

}  // namespace

int main() {
    testPinnedAnchor();
    testSessionSteps();
    testNoDrift();
    testCommit();
    testLoadMidPreview();
    testKindPinnedBase();
    testSameAsPlaylists();
    testApplyLook();
    testWelcomeSession();
    testWelcomeRepin();
    testPreviewOriginHold();
    testEditMidPreview();
    testIsStyleSwitch();
    testSwitchPinTable();
    TEST_MAIN_END();
}
