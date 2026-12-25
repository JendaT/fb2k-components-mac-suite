//
//  StylePreviewTests.mm
//  foo_simplaylist_mac
//
//  The live style preview's session and the switch pin (core/simplaylist/StylePreview.h, p6-design Y14, D179, D190).
//
//  Tables first: pinnedAnchor into the pin's own style (exact) and into another (re-based for the column header, from the
//  capture's first track at or below the top); a session that begins, shows A, B and the stored settings with the anchors
//  each should have, and reverts to the pin exactly; A -> B -> C -> A with no drift; a commit that shows its choice once,
//  stores two keys once, and whose own SettingsChanged load applies nothing; a load from another panel mid-preview that
//  keeps the preview; an edit to the pin's playlist mid-preview, which moves the pin with its tracks through the edit's
//  deltas as the session's held position moves (an insert above, the pinned tracks removed, an insert below, no session);
//  isStyleSwitch; the switch pin kept while the viewport stays put and dropped when it moves, and never held for another
//  playlist than its own, after a commit or a revert.
//
//  Then D190 on a real view, window-less as the view suites are (Tests/ViewFixtures.h), stepped as the controller's
//  -applySettings:classes: and -applySettings:classes:anchor: step it: the capture, the pin, the group column and the
//  column header (the scroll view taller by the header's height outside List), the view's settings, the push's derive and
//  the anchor's apply. List -> Rows light -> Rows none -> List with no scroll comes back to the same track and offset, and
//  the same clip origin, with a group header in view at the top and with a padded group's last track partly hidden;
//  without the pin (each switch from its own capture, as before D190) the same sequence lands elsewhere; and a scroll
//  between two switches lets the pin go. The same round trip chosen from the empty-space menu, every switch or the middle
//  one between two config switches, comes back too: each session begins with the held pin (StyleSwitchPin::heldOr), and
//  each from its own capture (the controller at Y14) lands elsewhere. The welcome sheet's look (D310): applyLook reads each
//  key as the loader does; its session shows the look at the pin, keeps it over a load, ignores the menu's calls (and the
//  menu's session the sheet's), keeps after Done's writes with nothing applied, and reverts to the pin exactly; its pin
//  holds while its tracks are where the last step left them on screen, in a clip of the same size, in its playlist (D313):
//  through a reload that moved nothing and a regroup above the view, not through a regroup that moved the pinned track, a
//  scroll, a resize, a track with no row or a playlist switch; read again, the next look, Skip's revert and Done's keep go
//  by it (the menu's session never reads it again). List's sideways scroll as a preview holds it (PreviewOriginHold): the
//  welcome sheet's hold takes the user's scroll in List between its steps, the menu's never moves. On a view (D313): a
//  reload that moves nothing between a look and Skip leaves the clip where the session began, where the viewport's mark
//  with its generation would have read the pin again from Rows' capture and landed off (the control); a regroup above the
//  view keeps the track and offset; a regroup between the top and a selected track's pin reads it again, so Skip keeps
//  that track where the regroup left it. A2a's kind-pinned base (display-profiles design C1): a preview with no option, a
//  revert and a welcome keep from the stored settings with a kind's style pinned step back to that style, not Main's; the
//  raw base, the control, lands in Main's. A2b's "Same as Playlists" on a linked panel: its preview and commit show the
//  ordinary style handed in, the options as stored, a revert steps back to the kind's base, and with none handed in it is
//  the stored settings. Run by Scripts/build.sh.
//
// TEST_DEPS: src/UI/SimPlaylistView.mm src/UI/SimPlaylistView+Rows.mm src/UI/SimPlaylistView+Grid.mm
// TEST_DEPS: src/UI/SimPlaylistView+Links.mm src/UI/SimPlaylistView+Edit.mm
// TEST_DEPS: src/UI/SimPlaylistDragItem.mm src/UI/SimPlaylistDropPayload.mm
// TEST_DEPS: src/UI/AlbumArtPlaceholder.mm src/Core/PlaylistLayoutModel.mm src/Core/PlaylistSelectionModel.mm
// TEST_DEPS: src/Core/DecorationStore.mm src/Core/ColumnDefinition.mm src/Core/GroupLayout.mm
// TEST_DEPS: src/Core/SimPlaylistSettings.cpp src/Core/PlaylistDelta.mm src/Core/DetectionCore.mm
// TEST_DEPS: src/Core/SimPlaylistNotifications.mm
// TEST_FRAMEWORKS: AppKit QuartzCore
// TEST_DEPS: src/Core/GroupLists.mm src/Core/LayoutModel.cpp ../../shared/mac/MacBridge.mm
// TEST_CFLAGS: -DJL_OBJC_PREFIX=foo_jl_simplaylist

#import "ViewFixtures.h"
#import "TestHarness.h"
#import "../../../shared/UIStyles.h"
#include "simplaylist/DisplayStyle.h"
#include "simplaylist/DisplayStyleOptions.h"
#include "../src/Core/PlaylistDelta.h"
#include "simplaylist/StylePreview.h"
#include "../src/Core/CoreNames.h"

#include <cmath>
#include <map>
#include <optional>
#include <string>
#include <vector>

using namespace simplaylist;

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
constexpr long kListUnderArt = 3;
constexpr long kRowsLight = 4;
constexpr long kRowsNone = 5;
constexpr long kGridSmall = 6;
constexpr long kGridMedium = 7;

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
int writeChoice(SimPlaylistSettings &stored, long choice) {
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
        for (long from : {0L, 1L, 2L}) {
            for (long to : {0L, 1L, 2L}) {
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
    for (long choice : {kGridMedium, kRowsNone, kListUnderArt, kGridSmall, kRowsLight}) panel.apply(preview.preview(stored, choice, headerTop));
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

// The row height the loader gives a row size, as shared/UIStyles.h's rowHeight does.
double rowHeightOf(long size) {
    return (double)fb2k_ui::rowHeight(static_cast<fb2k_ui::SizeVariant>(size));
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

// --- D190 on a view ---

// 240 tracks: groups of 10, then a group of 2 that List pads with two rows for its 64-point art (GroupPadding.h), and so
// on, so a padded group's last track and a group's header both come up mid-list.
// split: a track the groups break at too, as a regroup after a tag change finds them (D313); none by default.
GroupLayout rawPadded(std::optional<size_t> split = std::nullopt) {
    std::vector<int64_t> starts;
    std::vector<std::string> headers;
    size_t start = 0;
    size_t groups = 0;
    while (start < 240) {
        headers.push_back("Album " + std::to_string(headers.size()));
        starts.push_back(start);
        groups++;
        const size_t next = start + (groups % 2 == 1 ? 10 : 2);
        if (split && *split > start && *split < next) {
            headers.push_back("Album " + std::to_string(headers.size()));
            starts.push_back(*split);
        }
        start = next;
    }
    return makeGroupLayout(240, 240, starts, headers, {}, {});
}

const NSSize kRoot = NSMakeSize(400, 328);

// A panel stepped as the controller steps it (SimPlaylistController.mm, -applySettings:classes: and
// -applySettings:classes:anchor:), the column header 28 points above the scroll view in List and none outside it.
struct Panel {
    fixtures::HostedView host;
    GroupLayout raw = rawPadded();
    SimPlaylistSettings settings;
    StyleSwitchPin switchPin;
    bool usePin = true;
    // A menu session begins with the held pin while it holds (StyleSwitchPin::heldOr); false is the controller before
    // that, each session from its own capture.
    bool menuGoesByHeldPin = true;

    explicit Panel(bool pin, bool menuHeld = true) : usePin(pin), menuGoesByHeldPin(menuHeld) {
        settings = fixtures::settings();
        host = fixtures::hostedView(NSMakeSize(kRoot.width, kRoot.height - kHeader), settings);
        [host.view applyDisplayLayout:deriveDisplayLayout(raw, displayPolicy(settings), 0)];
    }

    ViewportMark mark() const {
        const NSRect clip = host.scrollView.contentView.bounds;
        return ViewportMark{NSMinY(clip), NSWidth(clip), NSHeight(clip), NSHeight(host.view.frame), host.view.reloadGeneration};
    }

    ScrollAnchor capture() const {
        NSInteger index = 0;
        double offset = 0;
        const BOOL found = [host.view anchorIndex:&index offset:&offset];
        CHECK(found, "a capture");
        return ScrollAnchor{(size_t)index, offset};
    }

    std::optional<double> offsetOfTrackAfter(const ScrollAnchor &anchor) const {
        double offset = 0;
        if (![host.view offsetOfPlaylistIndex:(NSInteger)anchor.index + 1 offset:&offset]) return std::nullopt;
        return offset;
    }

    StylePin pinOf(const ScrollAnchor &captured) const {
        return pinOfCapture(captured, offsetOfTrackAfter(captured), settings.displayStyle, headerTop(settings));
    }

    // A track where it is on screen, as the controller's trackOffsetOf reads it for the welcome sheet's pin (D313); none
    // with no row.
    std::optional<double> offsetOfTrack(size_t index) const {
        double offset = 0;
        if (![host.view offsetOfPlaylistIndex:(NSInteger)index offset:&offset]) return std::nullopt;
        return offset;
    }
    auto offsetOf() const {
        return [this](size_t index) { return offsetOfTrack(index); };
    }

    // The session's reload of the rows with these groups, as a regroup after a tag change or a correction makes it: the
    // viewport's top track held to the pixel (commitEditedLayout's held anchor), then the reload (m_sink.reload()).
    void regroup(const GroupLayout &next) {
        const ScrollAnchor held = capture();
        raw = next;
        [host.view applyDisplayLayout:deriveDisplayLayout(raw, displayPolicy(settings), 0)];
        [host.view scrollToPlaylistIndex:(NSInteger)held.index pixelOffset:held.offset];
        [host.view reloadData];
    }

    // -applySettings:classes:anchor:: a new style's group column and column header, the view's settings, the push's
    // derive, and the anchor.
    void applyAt(const SimPlaylistSettings &next, const ScrollAnchor &anchor) {
        const bool styleChanged = next.displayStyle != settings.displayStyle;
        settings = next;
        if (styleChanged) {
            host.view.groupColumnWidth = styleShowsGroupColumn(next.displayStyle) ? simplaylist_config::kDefaultGroupColumnWidth : 0;
            host.scrollView.frame = NSMakeRect(0, 0, kRoot.width, kRoot.height - headerTop(next));
        }
        [host.view applySettings:styledViewSettings(next)];
        [host.view applyDisplayLayout:deriveDisplayLayout(raw, displayPolicy(next), 0)];
        [host.view scrollToPlaylistIndex:(NSInteger)anchor.index pixelOffset:anchor.offset];
    }

    // A switch through the config (Preferences, another panel's choice): -applySettings:classes:.
    void switchTo(const SimPlaylistSettings &next) {
        const ScrollAnchor captured = capture();
        ScrollAnchor anchor = captured;
        if (isStyleSwitch(settings, next)) {
            const StylePin fresh = pinOf(captured);
            const StylePin pin = usePin ? switchPin.pinFor(mark(), fresh) : fresh;
            anchor = pinnedAnchor(pin, next.displayStyle, headerTop(next));
        }
        applyAt(next, anchor);
        if (usePin) switchPin.landed(mark());
    }

    // A choice from the empty-space menu, stepped as SimPlaylistController+Styles.mm steps it: the session begins with the
    // capture, or the held pin while it holds; resting on the option shows it at that pin; the click commits what's shown,
    // so nothing more applies, and its own SettingsChanged finds nothing (the config path's pin isn't reached); the switch
    // pin then holds the session's pin where the commit left the viewport.
    void chooseFromMenu(long choice) {
        const StylePin fresh = pinOf(capture());
        StylePreview preview;
        preview.begin(menuGoesByHeldPin ? switchPin.heldOr(mark(), fresh) : fresh);
        const SimPlaylistSettings stored = settings;
        const StylePreviewStep shown = preview.preview(stored, choice, headerTop);
        if (diffSettings(settings, shown.settings) != 0) applyAt(shown.settings, shown.anchor);
        const std::optional<StylePreviewStep> chosen = preview.commit(stored, choice, headerTop);
        CHECK(chosen && diffSettings(settings, chosen->settings) == 0, "the commit finds its choice shown");
        switchPin.hold(preview.pin(), mark());
        preview.end();
    }
};

SimPlaylistSettings rowsSettings(long groupHeaders) {
    SimPlaylistSettings s = fixtures::settings();
    s.displayStyle = kDisplayStyleRows;
    s.rowsGroupHeaders = groupHeaders;
    return s;
}

struct Where {
    double clipY = 0;
    ScrollAnchor anchor;
};

// List -> Rows light -> Rows none -> List from a clip origin, as the styles trial runs it, with no scroll between.
Where roundTrip(bool usePin, CGFloat startY, Where *start) {
    Panel panel(usePin);
    fixtures::scrollTo(panel.host, startY);
    if (start) *start = Where{fixtures::clipOriginY(panel.host), panel.capture()};
    panel.switchTo(rowsSettings(1));
    panel.switchTo(rowsSettings(0));
    panel.switchTo(fixtures::settings());
    return Where{fixtures::clipOriginY(panel.host), panel.capture()};
}

// The top of a row in List's document, from a panel at the top.
CGFloat listRowTop(NSInteger row) {
    Panel panel(true);
    return [panel.host.view yOffsetForRow:row];
}

void testRoundTripOnAView(const char *name, CGFloat startY) {
    Where start;
    g_context = std::string("D190 on a view: ") + name;
    const Where pinned = roundTrip(true, startY, &start);
    CHECK_FLOAT_EQ(pinned.clipY, start.clipY, "the clip back where it was");
    CHECK_ANCHOR(pinned.anchor, start.anchor.index, start.anchor.offset, "the same track and offset");
    // Each switch from its own capture, as before D190: the same sequence lands elsewhere, which is what the pin fixes.
    g_context = std::string("D190 on a view, no pin (control): ") + name;
    const Where compounded = roundTrip(false, startY, nullptr);
    CHECK(std::fabs(compounded.clipY - start.clipY) > 1, "without the pin it lands off");
}

void testRoundTripsOnAView() {
    Panel probe(true);
    SimPlaylistView *view = probe.host.view;
    // Group 2 (index 12, after groups of 10 and 2) and its header row: a group header in view at the top.
    const NSInteger headerRow = [view rowForGroupHeader:2];
    CHECK([view isRowGroupHeader:headerRow], "a header row");
    {
        g_context = "D190 on a view: a header at the top";
        Panel at(true);
        fixtures::scrollTo(at.host, listRowTop(headerRow));
        const ScrollAnchor captured = at.capture();
        CHECK_EQ(captured.index, 12, "List names the group's first track");
        CHECK(captured.offset < 0, "with its header in view above it");
    }
    testRoundTripOnAView("a header at the top", listRowTop(headerRow));

    // Group 1 is two tracks, 10 and 11, padded with two rows: 11's row 10 points above the top.
    const NSInteger lastRow = [view rowForPlaylistIndex:11];
    CHECK_EQ([view playlistIndexForRow:lastRow + 1], -1, "padding rows after it");
    {
        g_context = "D190 on a view: a padded group's last track partly hidden";
        Panel at(true);
        fixtures::scrollTo(at.host, listRowTop(lastRow) + 10);
        const ScrollAnchor captured = at.capture();
        CHECK_EQ(captured.index, 11, "List names the partly hidden track");
        CHECK_FLOAT_EQ(captured.offset, 10, "10 points above the top");
    }
    testRoundTripOnAView("a padded group's last track partly hidden", listRowTop(lastRow) + 10);

    // A track row's top at the top: exact before D190 too (DisplayStyle.h), and with the pin.
    g_context = "D190 on a view: a track at the top";
    Where start;
    const NSInteger trackRow = [view rowForPlaylistIndex:30];
    const Where pinned = roundTrip(true, listRowTop(trackRow), &start);
    CHECK_FLOAT_EQ(pinned.clipY, start.clipY, "the clip back where it was");
    CHECK_ANCHOR(pinned.anchor, start.anchor.index, start.anchor.offset, "the same track and offset");
    const Where unpinned = roundTrip(false, listRowTop(trackRow), nullptr);
    CHECK_FLOAT_EQ(unpinned.clipY, start.clipY, "and without it, as before");
}

void testScrollLetsThePinGo() {
    g_context = "D190 on a view: a scroll between switches";
    const NSInteger headerRow = [Panel(true).host.view rowForGroupHeader:2];
    Panel pinned(true);
    Panel fresh(false);
    for (Panel *panel : {&pinned, &fresh}) {
        fixtures::scrollTo(panel->host, listRowTop(headerRow));
        panel->switchTo(rowsSettings(1));
        fixtures::scrollTo(panel->host, fixtures::clipOriginY(panel->host) + 5);
    }
    CHECK(!pinned.switchPin.holds(pinned.mark()), "the pin no longer holds");
    pinned.switchTo(fixtures::settings());
    fresh.switchTo(fixtures::settings());
    CHECK_FLOAT_EQ(fixtures::clipOriginY(pinned.host), fixtures::clipOriginY(fresh.host),
                   "the switch after the scroll goes from its own capture, as without the pin");
}

// --- The welcome sheet's pin on a view (D313) ---

// How a welcome run decides whether its pin holds before Skip: by the pin's tracks on screen (pinHolds, D313), or by the
// viewport's mark with its generation (80e5b860's rule, as D190's switch pin), the control.
enum class PinRule { Tracks, MarkWithGeneration };

struct WelcomeRun {
    Where start;
    Where end;
    bool held = false;
    std::optional<double> watchedStart;  // the watched track's offset as the run began, in List
    std::optional<double> watchedEnd;    // and after Skip
};

// The welcome sheet's session on a panel at startY, stepped as SimPlaylistController+Styles.mm steps it: the session begins
// pinned by `pin` (the column header menu's rule: a selected track in view, else the capture), Rows shown, its landing
// noted; then `between` (what the panel does while the sheet is up); then Skip, by the pin as it holds, or read again by
// the same rule where the panel is. watch: a track whose offset the run notes as it begins and after Skip.
template <class PinRead, class Between>
WelcomeRun welcomeSkip(CGFloat startY, PinRule rule, PinRead &&pin, Between &&between, size_t watch = 0) {
    WelcomeRun run;
    Panel panel(true);
    fixtures::scrollTo(panel.host, startY);
    run.start = Where{fixtures::clipOriginY(panel.host), panel.capture()};
    run.watchedStart = panel.offsetOfTrack(watch);
    const SimPlaylistSettings stored = panel.settings;
    StylePreview preview;
    preview.begin(pin(panel), StylePreviewOwner::Welcome);
    PreviewLook rows;
    rows.displayStyle = kDisplayStyleRows;
    const StylePreviewStep shown = preview.previewLook(stored, rows, headerTop);
    panel.applyAt(shown.settings, shown.anchor);
    const ViewportMark landed = panel.mark();
    preview.landed(landed, panel.offsetOf());
    between(panel);
    run.held = rule == PinRule::Tracks ? preview.pinHolds(panel.mark(), true, panel.offsetOf())
                                       : sameViewport(landed, panel.mark());
    if (!run.held) preview.repin(pin(panel));
    const std::optional<StylePreviewStep> back = preview.revert(stored, headerTop, StylePreviewOwner::Welcome);
    CHECK(back.has_value(), "Skip reverts");
    if (back) panel.applyAt(back->settings, back->anchor);
    CHECK(diffSettings(panel.settings, stored) == 0, "back on the stored settings");
    run.end = Where{fixtures::clipOriginY(panel.host), panel.capture()};
    run.watchedEnd = panel.offsetOfTrack(watch);
    return run;
}

void testWelcomeReloadOnAView() {
    Panel probe(true);
    SimPlaylistView *view = probe.host.view;
    // Group 1 is two tracks, 10 and 11, padded: 11's row 10 points above the top, where a pin read again from Rows' capture
    // lands off on the way back (D190's accepted limitation).
    const CGFloat partlyHidden = listRowTop([view rowForPlaylistIndex:11]) + 10;
    auto capturePin = [](Panel &panel) { return panel.pinOf(panel.capture()); };

    g_context = "welcome on a view: a reload that moves nothing, then Skip";
    {
        uint64_t before = 0, after = 0;
        const WelcomeRun run = welcomeSkip(partlyHidden, PinRule::Tracks, capturePin, [&](Panel &panel) {
            before = panel.host.view.reloadGeneration;
            [panel.host.view reloadData];  // a regroup that found the same groups: detectSpanOver, then the reload
            after = panel.host.view.reloadGeneration;
        });
        CHECK(after == before + 1, "the reload moved the layout's generation on");
        CHECK(run.held, "the pin holds: nothing moved on screen");
        CHECK_FLOAT_EQ(run.end.clipY, run.start.clipY, "Skip puts the clip back where it was");
        CHECK_ANCHOR(run.end.anchor, run.start.anchor.index, run.start.anchor.offset, "on the same track and offset");
    }
    g_context = "welcome on a view: a reload that moves nothing, the mark's generation counted (control)";
    {
        const WelcomeRun run = welcomeSkip(partlyHidden, PinRule::MarkWithGeneration, capturePin,
                                           [](Panel &panel) { [panel.host.view reloadData]; });
        CHECK(!run.held, "the generation lets the pin go");
        CHECK(std::fabs(run.end.clipY - run.start.clipY) > 1,
              "and Skip, by a pin read again from Rows' capture, lands off: what D313 fixes");
    }

    g_context = "welcome on a view: a regroup above the view, then Skip";
    {
        double topBefore = 0, topAfter = 0;
        const WelcomeRun run = welcomeSkip(partlyHidden, PinRule::Tracks, capturePin, [&](Panel &panel) {
            topBefore = fixtures::clipOriginY(panel.host);
            panel.regroup(rawPadded(5));  // group 0 breaks at track 5: a header more above the view
            topAfter = fixtures::clipOriginY(panel.host);
        });
        CHECK(std::fabs(topAfter - topBefore) > 1, "the clip's top moved in the document, the top track held to the pixel");
        CHECK(run.held, "nothing moved on screen: the pin holds");
        CHECK_ANCHOR(run.end.anchor, run.start.anchor.index, run.start.anchor.offset,
                     "Skip lands on the track and offset the session began on");
    }

    g_context = "welcome on a view: a regroup between the top and the pinned track, then Skip";
    {
        // The column header menu's rule with track 30 selected and in view: its pin, where it is on screen.
        auto selectedPin = [](Panel &panel) {
            const std::optional<double> offset = panel.offsetOfTrack(30);
            CHECK(offset.has_value(), "track 30 has a row");
            return pinOfItem(ScrollAnchor{30, offset.value_or(0)}, panel.settings.displayStyle, headerTop(panel.settings));
        };
        double beforeRegroup = 0, afterRegroup = 0, topBefore = 0, topAfter = 0;
        StylePin readBeforeSkip;
        const WelcomeRun run = welcomeSkip(
            listRowTop([view rowForPlaylistIndex:25]), PinRule::Tracks, selectedPin,
            [&](Panel &panel) {
                beforeRegroup = panel.offsetOfTrack(30).value_or(0);
                topBefore = fixtures::clipOriginY(panel.host);
                panel.regroup(rawPadded(28));  // the group from 24 breaks at 28 too: a header between the top and 30
                afterRegroup = panel.offsetOfTrack(30).value_or(0);
                topAfter = fixtures::clipOriginY(panel.host);
                readBeforeSkip = selectedPin(panel);
            },
            30);
        CHECK_FLOAT_EQ(topAfter, topBefore, "the viewport's top stays: the regroup is below its top track");
        CHECK(std::fabs(afterRegroup - beforeRegroup) > 1, "track 30 moved on screen");
        CHECK(!run.held, "so the pin no longer names what the panel shows: read again");
        const ScrollAnchor want = pinnedAnchor(readBeforeSkip, kDisplayStyleList, kHeader);
        CHECK(run.watchedEnd.has_value() && run.watchedStart.has_value(), "track 30 has a row before and after");
        CHECK_FLOAT_EQ(run.watchedEnd.value_or(0), want.offset,
                       "Skip keeps track 30 where the regroup left it on screen, re-based for the column header");
        CHECK(std::fabs(want.offset - run.watchedStart.value_or(0)) > 1,
              "not where it began, which the pin as first read would have put it back to, a header off");
    }
}

// --- D190 for switches chosen from the menu ---

constexpr long kListAbove = 0;

// How each of the round trip's three switches is made: through the config, or chosen from the empty-space menu.
enum class Via { Config, Menu };

// List -> Rows light -> Rows none -> List, each switch made as `via` says, with no scroll between.
Where roundTripVia(const Via (&via)[3], bool menuGoesByHeldPin, CGFloat startY, Where *start) {
    Panel panel(true, menuGoesByHeldPin);
    fixtures::scrollTo(panel.host, startY);
    if (start) *start = Where{fixtures::clipOriginY(panel.host), panel.capture()};
    const long choices[3] = {kRowsLight, kRowsNone, kListAbove};
    // List's choice writes the style and List's header style (choiceKeyWrites), so Rows' option stays as it was.
    SimPlaylistSettings list = fixtures::settings();
    list.rowsGroupHeaders = 0;
    const SimPlaylistSettings targets[3] = {rowsSettings(1), rowsSettings(0), list};
    for (int i = 0; i < 3; i++) {
        if (via[i] == Via::Menu) {
            panel.chooseFromMenu(choices[i]);
        } else {
            panel.switchTo(targets[i]);
        }
        CHECK(diffSettings(panel.settings, targets[i]) == 0, "each switch lands on its settings");
    }
    return Where{fixtures::clipOriginY(panel.host), panel.capture()};
}

// controlOff: whether the same round trip with each menu session from its own capture lands off from here. It does where
// the style in between captures another track or offset than the first pin re-bases to.
void testMenuRoundTrip(const char *name, CGFloat startY, const Via (&via)[3], const char *order, bool controlOff) {
    Where start;
    g_context = std::string("D190 from the menu, ") + order + ": " + name;
    const Where pinned = roundTripVia(via, true, startY, &start);
    CHECK_FLOAT_EQ(pinned.clipY, start.clipY, "the clip back where it was");
    CHECK_ANCHOR(pinned.anchor, start.anchor.index, start.anchor.offset, "the same track and offset");
    // Each menu session from its own capture, as the controller had it at Y14: the round trip compounds.
    g_context = std::string("D190 from the menu, ") + order + ", each session from its capture (control): " + name;
    const Where compounded = roundTripVia(via, false, startY, nullptr);
    if (controlOff) CHECK(std::fabs(compounded.clipY - start.clipY) > 1, "it lands off");
}

void testMenuRoundTrips() {
    Panel probe(true);
    SimPlaylistView *view = probe.host.view;
    const CGFloat headerAtTop = listRowTop([view rowForGroupHeader:2]);
    const CGFloat partlyHidden = listRowTop([view rowForPlaylistIndex:11]) + 10;
    const Via allMenu[3] = {Via::Menu, Via::Menu, Via::Menu};
    const Via mixed[3] = {Via::Config, Via::Menu, Via::Config};
    // Without the held pin: 28 points off (the header) every switch from the menu with a header at the top, 18 points
    // off both ways with a padded group's last track partly hidden. A header at the top between config switches lands
    // where it began either way: Rows light's capture there re-bases to the same place.
    testMenuRoundTrip("a header at the top", headerAtTop, allMenu, "every switch", true);
    testMenuRoundTrip("a header at the top", headerAtTop, mixed, "between config switches", false);
    testMenuRoundTrip("a padded group's last track partly hidden", partlyHidden, allMenu, "every switch", true);
    testMenuRoundTrip("a padded group's last track partly hidden", partlyHidden, mixed, "between config switches", true);

    // A scroll after a menu switch lets its pin go: the next session begins with the capture.
    g_context = "D190 from the menu: a scroll between";
    Panel scrolled(true);
    fixtures::scrollTo(scrolled.host, headerAtTop);
    scrolled.chooseFromMenu(kRowsLight);
    CHECK(scrolled.switchPin.holds(scrolled.mark()), "the commit holds its pin");
    fixtures::scrollTo(scrolled.host, fixtures::clipOriginY(scrolled.host) + 5);
    const StylePin capture = scrolled.pinOf(scrolled.capture());
    const StylePin begun = scrolled.switchPin.heldOr(scrolled.mark(), capture);
    CHECK_EQ(begun.anchor.index, capture.anchor.index, "the capture's track");
    CHECK_FLOAT_EQ(begun.anchor.offset, capture.anchor.offset, "and offset");
    CHECK_EQ(begun.style, kDisplayStyleRows, "read in Rows");
}

}  // namespace

int main() {
    @autoreleasepool {
        startAppKitWithNoWindow();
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
        testRoundTripsOnAView();
        testScrollLetsThePinGo();
        testMenuRoundTrips();
        testWelcomeReloadOnAView();
    }
    TEST_MAIN_END();
}
