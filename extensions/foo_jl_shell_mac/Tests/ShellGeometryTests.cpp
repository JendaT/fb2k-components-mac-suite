//
//  ShellGeometryTests.cpp
//  foo_jl_shell
//
//  Standalone unit tests for Core/ShellGeometry: band and slot sizes, what
//  fits in them, the top-offset rule and side widths. The worked example is
//  the design's (window 1440 x 900, full-bleed titlebar inset 38).
//  Built and run by Scripts/run_tests.sh, which gates Scripts/build.sh.
//

#include "../src/Core/ShellGeometry.h"

#include <cstdio>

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

static bool isFrame(const std::optional<SlotFrame>& f, double x, double y, double w, double h) {
    return f && *f == SlotFrame{x, y, w, h};
}

static void testBandHeights() {
    CHECK(bandHeight(Edge::Bottom) == 76);
    CHECK(bandHeight(Edge::Top) == 136);
    CHECK(bandHeight(Edge::None) == 0);
    CHECK(bandSlotHeight(Edge::Bottom) == 60);
    CHECK(bandSlotHeight(Edge::Top) == 120);
    CHECK(bandSlotHeight(Edge::None) == 0);
}

static void testWhatFits() {
    // Playback Controls' stacked group (foo_jl_playback_controls_ext,
    // ShellHostParams.h / PlaybackControlsStackedView): title row 16, gap 4,
    // controls row 32.
    const double stackedGroup = 16 + 4 + 32;
    CHECK(bandSlotHeight(Edge::Bottom) >= stackedGroup);

    // Waveform Seekbar (WaveformSeekbarView.mm): the ruler shows when the
    // view is at least TS(22) + 40 tall, margins 8 + 8 need 40 + 16 of
    // waveform; TS scales by text size / 10, 1.6 at the largest size, 16.
    const double waveformWithMargins = 40 + 2 * 8;
    const double rulerAtSize16 = 22 * 1.6;  // 35.2
    CHECK(bandSlotHeight(Edge::Top) >= waveformWithMargins + rulerAtSize16);

    // Playback Controls' stacked fixed widths (kStackedFixedWidth): buttons
    // 134 + gap 12 + gap 12 + volume 80; the time label gets the rest.
    CHECK(kControlsWidth >= 238);
}

static void testBandSlotsWorkedExample() {
    // Bottom bar under "Player bar at the bottom": 1440 - 2 * 8 = 1424 wide.
    BandSlots bar = bandSlots(1424, Edge::Bottom, true, true);
    CHECK(isFrame(bar.controls, 12, 8, 320, 60));
    CHECK(isFrame(bar.seekbar, 12 + 320 + 12, 8, 1068, 60));

    // "Waveform on top": the waveform alone across the top band, the
    // controls alone across the bar.
    BandSlots top = bandSlots(1424, Edge::Top, false, true);
    CHECK(!top.controls);
    CHECK(isFrame(top.seekbar, 12, 8, 1400, 120));
    BandSlots controlsOnly = bandSlots(1424, Edge::Bottom, true, false);
    CHECK(isFrame(controlsOnly.controls, 12, 8, 1400, 60));
    CHECK(!controlsOnly.seekbar);
}

static void testBandSlotsEdgeCases() {
    // Nothing on the edge, or no edge.
    BandSlots none = bandSlots(1424, Edge::Bottom, false, false);
    CHECK(!none.controls && !none.seekbar);
    BandSlots noEdge = bandSlots(1424, Edge::None, true, true);
    CHECK(!noEdge.controls && !noEdge.seekbar);

    // Too narrow for both: the controls shrink to the inner width and the
    // seekbar to nothing; never a negative width.
    BandSlots narrow = bandSlots(300, Edge::Bottom, true, true);
    CHECK(isFrame(narrow.controls, 12, 8, 276, 60));
    CHECK(narrow.seekbar && narrow.seekbar->width == 0);
    BandSlots tiny = bandSlots(10, Edge::Top, false, true);
    CHECK(isFrame(tiny.seekbar, 12, 8, 0, 120));

    // Just wide enough for the seekbar to start.
    BandSlots exact = bandSlots(12 + 320 + 12 + 12, Edge::Bottom, true, true);
    CHECK(exact.seekbar && exact.seekbar->width == 0);
    BandSlots oneMore = bandSlots(12 + 320 + 12 + 12 + 1, Edge::Bottom, true, true);
    CHECK(oneMore.seekbar && oneMore.seekbar->width == 1);
}

static void testTopOffset() {
    CHECK(topOffset(0) == 8);    // standard titlebar: the content starts below it
    CHECK(topOffset(4) == 8);
    CHECK(topOffset(8) == 8);
    CHECK(topOffset(38) == 38);  // full-bleed, as measured in run 2
}

static void testWorkedExampleRows() {
    // Window 1440 x 900, full-bleed, inset 38.
    const double window = 900, inset = 38;
    const double barTop = window - kGap - bandHeight(Edge::Bottom);  // 816
    CHECK(barTop == 816);

    // Bottom preset: the split from the top offset to kGap above the bar.
    const double splitTop = topOffset(inset);
    const double splitBottom = barTop - kGap;
    CHECK(splitTop == 38 && splitBottom == 808 && splitBottom - splitTop == 770);

    // Top preset: the band from the top offset, the split kGap below it.
    const double bandBottom = topOffset(inset) + bandHeight(Edge::Top);  // 174
    CHECK(bandBottom == 174);
    CHECK(splitBottom - (bandBottom + kGap) == 626);

    // Split widths at the defaults: 240 | 8 | 888 | 8 | 280 in 1424.
    CHECK(1424 - kSidebarMetrics.initial - kInspectorMetrics.initial - 2 * kGap == 888);
}

static void testSideWidth() {
    CHECK(sideWidth(0, kSidebarMetrics) == 240);
    CHECK(sideWidth(-5, kSidebarMetrics) == 240);
    CHECK(sideWidth(300, kSidebarMetrics) == 300);
    CHECK(sideWidth(50, kSidebarMetrics) == 200);
    CHECK(sideWidth(1000, kSidebarMetrics) == 320);
    CHECK(sideWidth(0, kInspectorMetrics) == 280);
    CHECK(sideWidth(221, kInspectorMetrics) == 221);
    CHECK(sideWidth(100, kInspectorMetrics) == 220);
    CHECK(sideWidth(500, kInspectorMetrics) == 380);
}

static void testInitialWidthsMinimum() {
    CHECK(initialWidthsMinimum(true, true) == 200 + 8 + 320 + 8 + 220);
    CHECK(initialWidthsMinimum(true, false) == 200 + 8 + 320);
    CHECK(initialWidthsMinimum(false, true) == 320 + 8 + 220);
    CHECK(initialWidthsMinimum(false, false) == 320);
}

static void testFitSideWidths() {
    // Room for everything: the wanted widths.
    SideWidths roomy = fitSideWidths(1424, SideWidths{240, 280});
    CHECK(roomy.sidebar == 240 && roomy.inspector == 280);
    // Exactly enough: unchanged.
    SideWidths exact = fitSideWidths(240 + 8 + 320 + 8 + 280, SideWidths{240, 280});
    CHECK(exact.sidebar == 240 && exact.inspector == 280);

    // At the minimum split: both sides at their minimums, the content at 320.
    SideWidths tight = fitSideWidths(initialWidthsMinimum(true, true), SideWidths{240, 280});
    CHECK(tight.sidebar == 200 && tight.inspector == 220);

    // In between: proportional to the width above each minimum (40 and 60),
    // whole points, the content never below its minimum.
    const double split = 800;  // 56 short of 240 + 8 + 320 + 8 + 280
    SideWidths between = fitSideWidths(split, SideWidths{240, 280});
    CHECK(between.sidebar >= 200 && between.inspector >= 220);
    CHECK(between.sidebar == 217 && between.inspector == 246);  // 240 - 22.4, 280 - 33.6, rounded down
    CHECK(split - between.sidebar - between.inspector - 2 * kGap >= kContentMin);

    // One side shown: it alone gives way.
    SideWidths inspectorOnly = fitSideWidths(320 + 8 + 250, SideWidths{0, 280});
    CHECK(inspectorOnly.sidebar == 0 && inspectorOnly.inspector == 250);
    SideWidths sidebarOnly = fitSideWidths(320 + 8 + 210, SideWidths{300, 0});
    CHECK(sidebarOnly.sidebar == 210 && sidebarOnly.inspector == 0);

    // A side already at its minimum gives nothing; the other gives it all.
    SideWidths oneAtMin = fitSideWidths(200 + 8 + 320 + 8 + 250, SideWidths{200, 280});
    CHECK(oneAtMin.sidebar == 200 && oneAtMin.inspector == 250);

    // Called below the minimum anyway: never under a side's minimum.
    SideWidths below = fitSideWidths(600, SideWidths{240, 280});
    CHECK(below.sidebar == 200 && below.inspector == 220);

    // No side shown.
    SideWidths neither = fitSideWidths(320, SideWidths{});
    CHECK(neither.sidebar == 0 && neither.inspector == 0);
}

static void testSlotNames() {
    CHECK(std::string(slotFor(Edge::Bottom)) == "bar");
    CHECK(std::string(slotFor(Edge::Top)) == "top");
}

static void testDefaultPaneHeight() {
    // The worked example's columns: 770 (bottom preset), 626 (top preset).
    CHECK(defaultPaneHeight(770) == 381);
    CHECK(defaultPaneHeight(626) == 309);
    CHECK(defaultPaneHeight(900) == 446);
    CHECK(defaultPaneHeight(287) == 139.5);
    CHECK(defaultPaneHeight(8) == 0);
    CHECK(defaultPaneHeight(0) == 0);   // never negative
    CHECK(defaultPaneHeight(-50) == 0);
}

static void testClampPaneHeight() {
    // Column 900: the pane between 120 and 900 - 8 - 160 = 732.
    CHECK(clampPaneHeight(446, 900) == 446);
    CHECK(clampPaneHeight(50, 900) == 120);
    CHECK(clampPaneHeight(120, 900) == 120);
    CHECK(clampPaneHeight(732, 900) == 732);
    CHECK(clampPaneHeight(800, 900) == 732);
    // Column 288: both minimums exactly, whatever is asked.
    CHECK(clampPaneHeight(50, 288) == 120);
    CHECK(clampPaneHeight(120, 288) == 120);
    CHECK(clampPaneHeight(500, 288) == 120);
    // Below 288 both minimums can't hold: pane and pages share equally.
    CHECK(clampPaneHeight(50, 287) == 139.5);
    CHECK(clampPaneHeight(500, 287) == 139.5);
    CHECK(clampPaneHeight(300, 200) == 96);
    CHECK(clampPaneHeight(300, 0) == 0);     // never negative
    CHECK(clampPaneHeight(300, -20) == 0);
    CHECK(clampPaneHeight(-5, 900) == 120);

    // Whenever both minimums fit, both hold.
    bool held = true;
    for (double column = 288; column <= 1600; column += 7) {
        for (double h : {0.0, 60.0, 120.0, 300.0, 900.0, 5000.0}) {
            const double pane = clampPaneHeight(h, column);
            held = held && pane >= kPaneMinHeight && column - kGap - pane >= kPagesMinHeight - 1e-9;
        }
    }
    CHECK(held);
}

static void testColumnHoldsPane() {
    CHECK(columnHoldsPane(288));    // 120 + 8 + 160
    CHECK(columnHoldsPane(900));
    CHECK(!columnHoldsPane(287));
    CHECK(!columnHoldsPane(0));
    // The same threshold as clampPaneHeight's equal shares.
    CHECK(clampPaneHeight(500, 288) == 120 && clampPaneHeight(500, 287) == 139.5);
}

static void testOpenPaneMinimums() {
    // A column that holds both: the usual minimums, whatever height
    // clampPaneHeight gives.
    CHECK((openPaneMinimums(446, 900) == PaneMinimums{160, 120}));
    CHECK((openPaneMinimums(732, 900) == PaneMinimums{160, 120}));
    CHECK((openPaneMinimums(120, 288) == PaneMinimums{160, 120}));
    CHECK((openPaneMinimums(428, 596) == PaneMinimums{160, 120}));  // 600 remembered, fitted to 596
    // Under 288: equal shares, and each minimum lowered to its share.
    CHECK((openPaneMinimums(139.5, 287) == PaneMinimums{139.5, 120}));
    CHECK(paneHeight(0, 300) == 132);  // half (146) leaves the pages under 160
    CHECK((openPaneMinimums(132, 300) == PaneMinimums{160, 120}));
    CHECK((openPaneMinimums(96, 200) == PaneMinimums{96, 96}));
    CHECK((openPaneMinimums(76, 160) == PaneMinimums{76, 76}));
    // A height the column doesn't leave the pages 160 for (not one from
    // clampPaneHeight): the pages get what is left.
    CHECK((openPaneMinimums(300, 400) == PaneMinimums{92, 120}));
    CHECK((openPaneMinimums(500, 400) == PaneMinimums{0, 120}));
    // Never negative.
    CHECK((openPaneMinimums(0, 0) == PaneMinimums{0, 0}));
    CHECK((openPaneMinimums(-5, 4) == PaneMinimums{0, 0}));
    // With clampPaneHeight's height the minimums and the gap never ask for
    // more than the column, and are the usual ones exactly when it holds both.
    bool fits = true, usual = true;
    for (double column = 8; column <= 1200; column += 1.5) {
        for (double stored = 0; stored <= 1200; stored += 37) {
            const double pane = paneHeight(static_cast<long long>(stored), column);
            const PaneMinimums m = openPaneMinimums(pane, column);
            fits = fits && m.pages + kGap + m.pane <= column + 1e-9 && m.pane <= pane && m.pages <= column - kGap - pane + 1e-9;
            usual = usual && ((m == PaneMinimums{}) == columnHoldsPane(column));
        }
    }
    CHECK(fits);
    CHECK(usual);
}

static void testPaneHeightFromStored() {
    CHECK(paneHeight(0, 770) == 381);      // nothing stored: half
    CHECK(paneHeight(-3, 770) == 381);
    CHECK(paneHeight(300, 770) == 300);
    CHECK(paneHeight(300, 400) == 232);    // 400 - 8 - 160
    CHECK(paneHeight(50, 770) == 120);
    CHECK(paneHeight(300, 250) == 121);    // short column: equal shares
}

static void testPaneItemFrames() {
    using K = PaneKind;
    // Worked example, bottom preset: content 888 wide, pane 381 tall.
    // Spectrum takes what Vectorscope's square leaves.
    std::vector<SlotFrame> f = paneItemFrames(888, 381, {K::Flexible, K::Square});
    CHECK(f.size() == 2);
    CHECK(f.size() == 2 && f[0] == (SlotFrame{0, 0, 499, 381}) && f[1] == (SlotFrame{507, 0, 381, 381}));
    // Top preset: pane 309 tall.
    f = paneItemFrames(888, 309, {K::Flexible, K::Square});
    CHECK(f.size() == 2 && f[0] == (SlotFrame{0, 0, 571, 309}) && f[1] == (SlotFrame{579, 0, 309, 309}));

    // Vectorscope only: no Flexible item, so it gets the whole width.
    f = paneItemFrames(888, 381, {K::Square});
    CHECK(f.size() == 1 && f[0] == (SlotFrame{0, 0, 888, 381}));
    f = paneItemFrames(888, 381, {K::Flexible});
    CHECK(f.size() == 1 && f[0] == (SlotFrame{0, 0, 888, 381}));

    // Three items: the square keeps its height, the two flexible ones share the rest.
    f = paneItemFrames(1400, 300, {K::Flexible, K::Square, K::Flexible});
    CHECK(f.size() == 3 && f[0] == (SlotFrame{0, 0, 542, 300}) && f[1] == (SlotFrame{550, 0, 300, 300}) &&
          f[2] == (SlotFrame{858, 0, 542, 300}));
    // A square narrower than tall when the share is smaller than the height.
    f = paneItemFrames(616, 400, {K::Flexible, K::Square, K::Square});
    CHECK(f.size() == 3 && f[1].width == 200 && f[2].width == 200 && f[0].width == 200);
    // Squares only: equal shares, even when wider than tall.
    f = paneItemFrames(916, 100, {K::Square, K::Square, K::Square});
    CHECK(f.size() == 3 && f[0].width == 300 && f[1].x == 308 && f[2].x == 616 && f[2].width == 300);

    // Narrow: shares shrink together; never negative.
    f = paneItemFrames(100, 381, {K::Flexible, K::Square});
    CHECK(f.size() == 2 && f[0] == (SlotFrame{0, 0, 46, 381}) && f[1] == (SlotFrame{54, 0, 46, 381}));
    f = paneItemFrames(4, 381, {K::Flexible, K::Square});
    CHECK(f.size() == 2 && f[0].width == 0 && f[1].width == 0);
    f = paneItemFrames(888, -10, {K::Flexible, K::Square});
    CHECK(f.size() == 2 && f[0].height == 0 && f[1].width == 0 && f[0].width == 880);

    // Every frame spans the pane's height, and the items with their gaps fill its width.
    f = paneItemFrames(1000, 250, {K::Flexible, K::Square});
    CHECK(f.size() == 2 && f[0].height == 250 && f[1].x + f[1].width == 1000);

    CHECK(paneItemFrames(888, 381, {}).empty());
}

static void testPaneFitsTheWorkedExample() {
    // Bottom preset at 1440 x 900: the content column is the split, 770
    // tall; the pane opens at half, the pages panel (header included) keeps
    // the other half.
    const double column = 770;
    const double pane = paneHeight(0, column);
    CHECK(pane == 381 && column - kGap - pane == 381);
    CHECK(column - kGap - pane >= kPagesMinHeight + kHeaderHeight);
}

static void testOverflowPinPriorities() {
    // A drawer tab's pins must lose to the side column's holding priorities,
    // or the tab's own hugging moves that split (P12-3: drawer 384 -> 120 pt,
    // sidebar 240 -> 200 pt with a pin above them).
    CHECK(kOverflowPinWidthPriority < kSidebarMetrics.holding);
    CHECK(kOverflowPinWidthPriority < kInspectorMetrics.holding);
    CHECK(kOverflowPinHeightPriority < kPaneHolding);
    // And win over default hugging, so ordinary content fills the slot:
    // NSTextField labels hug at 251 across, NSStackView at 250 (measured).
    CHECK(kOverflowPinWidthPriority > 251);
    CHECK(kOverflowPinHeightPriority > 250);
}

// --- the column footer (P13b) -------------------------------------------------

static void testColumnFooterSlot() {
    CHECK(kColumnFooterHeight == 76 && kColumnFooterHeight == bandHeight(Edge::Bottom));
    CHECK(kColumnFooterReserve == 84);
    CHECK(columnFooterSlot(320) == (SlotFrame{8, 8, 304, 60}));
    CHECK(columnFooterSlot(380) == (SlotFrame{8, 8, 364, 60}));
    CHECK(columnFooterSlot(888) == (SlotFrame{8, 8, 872, 60}));
    CHECK(columnFooterSlot(16) == (SlotFrame{8, 8, 0, 60}));
    CHECK(columnFooterSlot(10) == (SlotFrame{8, 8, 0, 60}));  // never negative
    CHECK(columnFooterSlot(0).width == 0);
    // The same slot height as the bar's, which Playback Controls' stacked
    // group (16 + 4 + 32 = 52) is tested against.
    CHECK(columnFooterSlot(320).height == bandSlotHeight(Edge::Bottom));
    CHECK(16 + 4 + 32 <= columnFooterSlot(320).height);
}

static void testControlsColumnWidth() {
    // Playback Controls' stacked row 2: buttons 3 x 28 + 32 + 3 x 6 = 134,
    // then 12 to the time label, at least 12 to the volume, volume 80.
    CHECK(kControlsFixedWidth == 134 + 12 + 12 + 80);
    // The measured "9:59 / 9:59" (63) fits the time label's room.
    CHECK(63 <= kControlsTimeWidth);
    CHECK(kControlsFixedWidth + kControlsTimeWidth + 2 * kFooterPaddingX == 320);
    CHECK(kControlsColumnMinWidth == 320);
    CHECK(kControlsColumnMinWidth <= kSidebarMetrics.maximum);
    CHECK(kControlsColumnMinWidth <= kInspectorMetrics.maximum);
    // A side at that width leaves the time label exactly its room.
    CHECK(columnFooterSlot(kControlsColumnMinWidth).width - kControlsFixedWidth == kControlsTimeWidth);
    // The content column's minimum holds the footer too.
    CHECK(kContentMin >= kControlsColumnMinWidth);
}

static void testSideMetricsHoldingControls() {
    const SideMetrics sidebar = sideMetricsHoldingControls(kSidebarMetrics);
    CHECK(sidebar.minimum == 320 && sidebar.maximum == 320 && sidebar.initial == 320);
    CHECK(sidebar.holding == kSidebarMetrics.holding);
    const SideMetrics inspector = sideMetricsHoldingControls(kInspectorMetrics);
    CHECK(inspector.minimum == 320 && inspector.maximum == 380 && inspector.initial == 320);
    CHECK(inspector.holding == kInspectorMetrics.holding);
    // A side whose maximum is under 320 is raised to its maximum only.
    const SideMetrics narrow = sideMetricsHoldingControls(SideMetrics{150, 300, 200, 260});
    CHECK(narrow.minimum == 300 && narrow.maximum == 300 && narrow.initial == 300);
    // A side already wider keeps its own.
    const SideMetrics wide = sideMetricsHoldingControls(SideMetrics{340, 500, 400, 260});
    CHECK(wide.minimum == 340 && wide.maximum == 500 && wide.initial == 400);
    // Remembered widths read through the holding metrics.
    CHECK(sideWidth(0, sidebar) == 320 && sideWidth(240, sidebar) == 320);
    CHECK(sideWidth(0, inspector) == 320 && sideWidth(280, inspector) == 320 && sideWidth(350, inspector) == 350);
}

static void testControlsSideMinimum() {
    // Room above 320: 320.
    CHECK(controlsSideMinimum(1424, 280, true, kSidebarMetrics) == 320);
    CHECK(controlsSideMinimum(1424, 0, false, kInspectorMetrics) == 320);
    // Room between the side's minimum and 320: the room, so the window keeps
    // its size. 960 - 320 - 280 - 16 = 344; 900 - 320 - 280 - 16 = 284.
    CHECK(controlsSideMinimum(960, 280, true, kSidebarMetrics) == 320);
    CHECK(controlsSideMinimum(900, 280, true, kSidebarMetrics) == 284);
    CHECK(controlsSideMinimum(900, 280, true, kInspectorMetrics) == 284);
    CHECK(controlsSideMinimum(600, 0, false, kSidebarMetrics) == 272);  // 600 - 320 - 8
    // Room below the side's own minimum: that minimum (never lo > hi).
    CHECK(controlsSideMinimum(700, 280, true, kSidebarMetrics) == 200);
    CHECK(controlsSideMinimum(700, 280, true, kInspectorMetrics) == 220);
    CHECK(controlsSideMinimum(0, 0, false, kSidebarMetrics) == 200);
    CHECK(controlsSideMinimum(-50, 300, true, kInspectorMetrics) == 220);
    // Never above the side's maximum.
    CHECK(controlsSideMinimum(2000, 0, false, SideMetrics{150, 300, 200, 260}) == 300);
    // Exactly the room that leaves the content its minimum.
    const double split = 1000, other = 280;
    const double minimum = controlsSideMinimum(split, other, true, kSidebarMetrics);
    CHECK(split - minimum - other - 2 * kGap >= kContentMin);
}

static void testFoldHeight() {
    CHECK(foldHeight(770, false) == 770);
    CHECK(foldHeight(770, true) == 686);
    CHECK(foldHeight(84, true) == 0);
    CHECK(foldHeight(50, true) == 0);  // never negative
    CHECK(foldHeight(0, false) == 0);
    // The holding column's minimums: 160 folded, 288 open, plus the footer.
    CHECK(foldHeight(kPagesMinHeight + kColumnFooterReserve, true) == kPagesMinHeight);
    CHECK(columnHoldsPane(foldHeight(288 + kColumnFooterReserve, true)));
    CHECK(!columnHoldsPane(foldHeight(288 + kColumnFooterReserve - 1, true)));
}

static ShellPlan bandsPlan(Edge controls, Edge seekbar, bool tabs = false) {
    ShellPlan plan;
    plan.tabs = tabs;
    if (controls != Edge::None) {
        plan.controls = Region{"playback_controls"};
        plan.controlsEdge = controls;
    }
    if (seekbar != Edge::None) {
        plan.seekbar = Region{"waveform-seekbar"};
        plan.seekbarEdge = seekbar;
    }
    return plan;
}

static void testSplitHeightFor() {
    // The worked example (window 900, full-bleed inset 38), as
    // testWorkedExampleRows computes it by hand.
    CHECK(splitHeightFor(bandsPlan(Edge::Bottom, Edge::Bottom), 900, 38) == 770);
    CHECK(splitHeightFor(bandsPlan(Edge::Bottom, Edge::Top), 900, 38) == 626);
    // Controls in a column footer under Waveform on top: no bar, 84 more.
    ShellPlan footer = bandsPlan(Edge::None, Edge::Top);
    footer.controls = Region{"playback_controls"};
    footer.controlsColumn = Column::Middle;
    CHECK(splitHeightFor(footer, 900, 38) == 710);
    CHECK(splitHeightFor(footer, 900, 38) - splitHeightFor(bandsPlan(Edge::Bottom, Edge::Top), 900, 38) ==
          kColumnFooterReserve);
    // The holding fold gets what it had with the bar: net 0.
    CHECK(foldHeight(splitHeightFor(footer, 900, 38), true) == splitHeightFor(bandsPlan(Edge::Bottom, Edge::Top), 900, 38));
    // No bands: kGap at the bottom, the top offset at the top.
    CHECK(splitHeightFor(bandsPlan(Edge::None, Edge::None), 900, 38) == 900 - 38 - 8);
    CHECK(splitHeightFor(bandsPlan(Edge::None, Edge::None), 900, 0) == 900 - 8 - 8);
    // A standard titlebar (safe area 0) starts the top row kGap down.
    CHECK(splitHeightFor(bandsPlan(Edge::Bottom, Edge::Bottom), 900, 0) == 900 - 8 - 8 - 76 - 8);
    // Tabs mode: the split at the root's top, kGap above its bar.
    CHECK(splitHeightFor(bandsPlan(Edge::None, Edge::None, true), 600, 38) == 600);
    CHECK(splitHeightFor(bandsPlan(Edge::Bottom, Edge::Bottom, true), 600, 38) == 600 - 8 - 76 - 8);
    // Never negative.
    CHECK(splitHeightFor(bandsPlan(Edge::Bottom, Edge::Top), 100, 38) == 0);
}

// --- Compact titlebar (P13c) ------------------------------------------------

static void testCompactLightsRoom() {
    // Measured offscreen on macOS 27: zoom button x 55-69, the first column at kGap.
    CHECK(compactLightsRoom(69, 8, false, false) == 69);
    CHECK(compactLightsRoom(68.5, 8, false, false) == 69);  // whole points, rounded up
    CHECK(compactLightsRoom(69, 208, false, false) == 0);   // a column past the buttons needs none
    CHECK(compactLightsRoom(69, 70, false, false) == 7);
    CHECK(compactLightsRoom(-10, 8, false, false) == 0);    // never negative
    // Full screen: the buttons are in the hidden titlebar.
    CHECK(compactLightsRoom(69, 8, true, false) == 0);
    // Hidden buttons.
    CHECK(compactLightsRoom(69, 8, false, true) == 0);
    CHECK(kCompactLightsGap == 8);
}

static void testCompactStrip() {
    CHECK(compactStrip(28) == 20);
    CHECK(compactStrip(32) == 24);    // measured offscreen on macOS 27 (titlebar 32)
    CHECK(compactStrip(52) == 44);
    CHECK(compactStrip(0) == 20);     // the floor
    CHECK(compactStrip(10) == 20);
    CHECK(compactStrip(31.2) == 24);  // whole points
    CHECK(kCompactStripMin == 20);
}

static void testCompactButton() {
    CHECK(kCompactButtonWidth == 28 && kCompactButtonHeight == 24);  // the fold toggle's size
    CHECK(kCompactButtonReserve == 36);
    CHECK(kCompactStripButtonHeight == 20);
    CHECK(kCompactStripButtonHeight <= compactStrip(28));  // it fits the smallest strip
}

static void testBandWithStrip() {
    // The band grows by the strip; None stays 0.
    CHECK(bandHeight(Edge::Top, 24) == 160);
    CHECK(bandHeight(Edge::Top, 0) == 136);
    CHECK(bandHeight(Edge::Bottom, 20) == 96);
    CHECK(bandHeight(Edge::None, 20) == 0);
    CHECK(bandHeight(Edge::Top, -5) == 136);  // a negative strip is none
    // The slots in a band with a strip, placed as JLShellBandContentView
    // places them: bandSlots' frames in a view that is not flipped (y from
    // the band's bottom) and is bandHeight(Top, strip) tall. Each slot is the
    // worked example's frame (testBandSlotsWorkedExample: the hosted views
    // keep their size), its top kBandPaddingY below the strip and its bottom
    // inside the band. The view not being flipped is checked offscreen (rig
    // X3b-6: the waveform below the strip, at its Full-bleed size).
    const auto belowStrip = [](const std::optional<SlotFrame>& slot, double band, double strip) {
        return slot && band - (slot->y + slot->height) == strip + kBandPaddingY && slot->y >= 0;
    };
    for (double strip : {0.0, 20.0, 24.0, 44.0}) {
        const double band = bandHeight(Edge::Top, strip);
        // Waveform on top: the waveform alone.
        const BandSlots waveform = bandSlots(1424, Edge::Top, false, true);
        CHECK(isFrame(waveform.seekbar, 12, 8, 1400, 120));
        CHECK(belowStrip(waveform.seekbar, band, strip));
        // The controls and the waveform in one top band (the layout line).
        const BandSlots both = bandSlots(1424, Edge::Top, true, true);
        CHECK(isFrame(both.controls, 12, 8, 320, 120));
        CHECK(isFrame(both.seekbar, 12 + 320 + 12, 8, 1068, 120));
        CHECK(belowStrip(both.controls, band, strip));
        CHECK(belowStrip(both.seekbar, band, strip));
    }
}

static void testFrameFromWindowTop() {
    // The zoom button measured offscreen on macOS 27 (x 55-69, y 9-23 from
    // the top) in a window 872 tall: y 849 in window coordinates.
    const SlotFrame zoom{55, 849, 14, 14};
    CHECK(frameFromWindowTop(zoom, 872) == (SlotFrame{55, 9, 14, 14}));
    // A vertical resize moves it in window coordinates, not from the top:
    // the same measurement, so no change is reported.
    CHECK(frameFromWindowTop(SlotFrame{55, 577, 14, 14}, 600) == frameFromWindowTop(zoom, 872));
    CHECK(frameFromWindowTop(SlotFrame{55, 1177, 14, 14}, 1200) == frameFromWindowTop(zoom, 872));
    // A real move: a toolbar shown lowers the buttons in the taller titlebar.
    CHECK(!(frameFromWindowTop(SlotFrame{55, 839, 14, 14}, 872) == frameFromWindowTop(zoom, 872)));
    // A missing button stays empty whatever the height.
    CHECK(frameFromWindowTop(SlotFrame{}, 872) == SlotFrame{});
    CHECK(frameFromWindowTop(SlotFrame{}, 600) == frameFromWindowTop(SlotFrame{}, 872));
    CHECK(frameFromWindowTop(SlotFrame{55, 849, 0, 14}, 872) == SlotFrame{});
}

static void testSplitHeightWithStrip() {
    ShellPlan plan;
    plan.seekbar = Region{"waveform-seekbar"};
    plan.seekbarEdge = Edge::Top;
    plan.controls = Region{"playback_controls"};
    plan.controlsEdge = Edge::Bottom;
    // Full-bleed with the toolbar (safe top 66): 66 + 136 + 8 at the top.
    CHECK(splitHeightFor(plan, 900, 66) == 900 - 66 - 136 - 8 - 8 - 76 - 8);
    // Compact: the top row at kGap (safe top passed as 0), the band 24 taller.
    CHECK(splitHeightFor(plan, 900, 0, 24) == 900 - 8 - 160 - 8 - 8 - 76 - 8);
    // Compact gains 34 pt over Full-bleed with a 66 pt titlebar and toolbar.
    CHECK(splitHeightFor(plan, 900, 0, 24) - splitHeightFor(plan, 900, 66) == 34);
    // Without a top band the strip doesn't count.
    ShellPlan columns = plan;
    columns.seekbarEdge = Edge::Bottom;
    CHECK(splitHeightFor(columns, 900, 0, 24) == splitHeightFor(columns, 900, 0));
    CHECK(splitHeightFor(columns, 900, 0) == 900 - 8 - 8 - 76 - 8);
}

int main() {
    testBandHeights();
    testWhatFits();
    testBandSlotsWorkedExample();
    testBandSlotsEdgeCases();
    testTopOffset();
    testWorkedExampleRows();
    testSideWidth();
    testInitialWidthsMinimum();
    testFitSideWidths();
    testSlotNames();
    testDefaultPaneHeight();
    testClampPaneHeight();
    testColumnHoldsPane();
    testOpenPaneMinimums();
    testPaneHeightFromStored();
    testPaneItemFrames();
    testPaneFitsTheWorkedExample();
    testOverflowPinPriorities();
    testColumnFooterSlot();
    testControlsColumnWidth();
    testSideMetricsHoldingControls();
    testControlsSideMinimum();
    testFoldHeight();
    testSplitHeightFor();
    testCompactLightsRoom();
    testCompactStrip();
    testCompactButton();
    testBandWithStrip();
    testFrameFromWindowTop();
    testSplitHeightWithStrip();
    std::printf("ShellGeometry: %d checks, %d failures\n", g_checks, g_failures);
    return g_failures ? 1 : 0;
}
