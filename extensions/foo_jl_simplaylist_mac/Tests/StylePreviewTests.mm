//
//  StylePreviewTests.mm
//  foo_simplaylist_mac
//
//  The style preview's pin (core/simplaylist/StylePreview.h, D190, whose tables are core's StylePreviewTests) on a real list
//  without a window (Tests/HostedView.h), stepped as core's PanelController steps it: the capture, the pin, the covers' column
//  and the column header (the scroll view taller by the header's height outside List), the settings, the layout and the
//  anchor. List -> Rows light -> Rows none -> List with no scroll comes back to the same track and offset, and the same
//  clip origin, with a group header in view at the top and with a padded group's last track partly hidden; without the pin
//  (each switch from its own capture) the same sequence lands elsewhere; and a scroll between two switches lets the pin go.
//  The same round trip chosen from the empty-space menu, every switch or the middle one between two config switches, comes
//  back too, as each session begins with the held pin (StyleSwitchPin::heldOr).
//
//  The welcome sheet's (D313): a reload that moves nothing between a look and Skip leaves the clip where the session began,
//  where the viewport's mark with its generation would have read the pin again from Rows' capture and landed off (the
//  control); a regroup above the view keeps the track and offset; a regroup between the top and a selected track's pin
//  reads it again, so Skip keeps that track where the regroup left it.
//
// TEST_LIBS: panel
//

#import "HostedView.h"
#include "simplaylist/DisplayStyle.h"
#include "simplaylist/DisplayStyleOptions.h"
#include "simplaylist/StylePreview.h"
#include "../src/Core/CoreNames.h"

#include <cmath>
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
constexpr long kRowsLight = 4;
constexpr long kRowsNone = 5;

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

// A panel stepped as core's PanelController steps it, the column header 28 points above the scroll view in List and none outside it.
struct Stepped {
    fixtures::HostedView host;
    GroupLayout raw = rawPadded();
    SimPlaylistSettings settings;
    StyleSwitchPin switchPin;
    bool usePin = true;
    // A menu session begins with the held pin while it holds (StyleSwitchPin::heldOr); false is the controller before
    // that, each session from its own capture.
    bool menuGoesByHeldPin = true;

    explicit Stepped(bool pin, bool menuHeld = true) : usePin(pin), menuGoesByHeldPin(menuHeld) {
        settings = fixtures::settings();
        host = fixtures::hostedView(NSMakeSize(kRoot.width, kRoot.height - kHeader), settings);
        [host.view applyDisplayLayout:deriveDisplayLayout(raw, displayPolicy(settings), 0)];
    }

    ViewportMark mark() const {
        const NSRect clip = host.scrollView.contentView.bounds;
        return ViewportMark{NSMinY(clip), NSWidth(clip), NSHeight(clip), NSHeight(host.view.frame), host.view.at.generation()};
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

    // A choice from the empty-space menu, stepped as the controller steps it: the session begins with the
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
    Stepped panel(usePin);
    fixtures::scrollTo(panel.host, startY);
    if (start) *start = Where{fixtures::clipOriginY(panel.host), panel.capture()};
    panel.switchTo(rowsSettings(1));
    panel.switchTo(rowsSettings(0));
    panel.switchTo(fixtures::settings());
    return Where{fixtures::clipOriginY(panel.host), panel.capture()};
}

// The top of a row in List's document, from a panel at the top.
CGFloat listRowTop(NSInteger row) {
    Stepped panel(true);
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
    Stepped probe(true);
    SimPlaylistPanelList *view = probe.host.view;
    // Group 2 (index 12, after groups of 10 and 2) and its header row: a group header in view at the top.
    const NSInteger headerRow = [view rowForGroupHeader:2];
    CHECK([view isRowGroupHeader:headerRow], "a header row");
    {
        g_context = "D190 on a view: a header at the top";
        Stepped at(true);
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
        Stepped at(true);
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
    const NSInteger headerRow = [Stepped(true).host.view rowForGroupHeader:2];
    Stepped pinned(true);
    Stepped fresh(false);
    for (Stepped *panel : {&pinned, &fresh}) {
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

// The welcome sheet's session on a panel at startY, stepped as the controller steps it: the session begins
// pinned by `pin` (the column header menu's rule: a selected track in view, else the capture), Rows shown, its landing
// noted; then `between` (what the panel does while the sheet is up); then Skip, by the pin as it holds, or read again by
// the same rule where the panel is. watch: a track whose offset the run notes as it begins and after Skip.
template <class PinRead, class Between>
WelcomeRun welcomeSkip(CGFloat startY, PinRule rule, PinRead &&pin, Between &&between, size_t watch = 0) {
    WelcomeRun run;
    Stepped panel(true);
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
    Stepped probe(true);
    SimPlaylistPanelList *view = probe.host.view;
    // Group 1 is two tracks, 10 and 11, padded: 11's row 10 points above the top, where a pin read again from Rows' capture
    // lands off on the way back (D190's accepted limitation).
    const CGFloat partlyHidden = listRowTop([view rowForPlaylistIndex:11]) + 10;
    auto capturePin = [](Stepped &panel) { return panel.pinOf(panel.capture()); };

    g_context = "welcome on a view: a reload that moves nothing, then Skip";
    {
        uint64_t before = 0, after = 0;
        const WelcomeRun run = welcomeSkip(partlyHidden, PinRule::Tracks, capturePin, [&](Stepped &panel) {
            before = panel.host.view.at.generation();
            [panel.host.view reloadData];  // a regroup that found the same groups: detectSpanOver, then the reload
            after = panel.host.view.at.generation();
        });
        CHECK(after == before + 1, "the reload moved the layout's generation on");
        CHECK(run.held, "the pin holds: nothing moved on screen");
        CHECK_FLOAT_EQ(run.end.clipY, run.start.clipY, "Skip puts the clip back where it was");
        CHECK_ANCHOR(run.end.anchor, run.start.anchor.index, run.start.anchor.offset, "on the same track and offset");
    }
    g_context = "welcome on a view: a reload that moves nothing, the mark's generation counted (control)";
    {
        const WelcomeRun run = welcomeSkip(partlyHidden, PinRule::MarkWithGeneration, capturePin,
                                           [](Stepped &panel) { [panel.host.view reloadData]; });
        CHECK(!run.held, "the generation lets the pin go");
        CHECK(std::fabs(run.end.clipY - run.start.clipY) > 1,
              "and Skip, by a pin read again from Rows' capture, lands off: what D313 fixes");
    }

    g_context = "welcome on a view: a regroup above the view, then Skip";
    {
        double topBefore = 0, topAfter = 0;
        const WelcomeRun run = welcomeSkip(partlyHidden, PinRule::Tracks, capturePin, [&](Stepped &panel) {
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
        auto selectedPin = [](Stepped &panel) {
            const std::optional<double> offset = panel.offsetOfTrack(30);
            CHECK(offset.has_value(), "track 30 has a row");
            return pinOfItem(ScrollAnchor{30, offset.value_or(0)}, panel.settings.displayStyle, headerTop(panel.settings));
        };
        double beforeRegroup = 0, afterRegroup = 0, topBefore = 0, topAfter = 0;
        StylePin readBeforeSkip;
        const WelcomeRun run = welcomeSkip(
            listRowTop([view rowForPlaylistIndex:25]), PinRule::Tracks, selectedPin,
            [&](Stepped &panel) {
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
    Stepped panel(true, menuGoesByHeldPin);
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
    Stepped probe(true);
    SimPlaylistPanelList *view = probe.host.view;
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
    Stepped scrolled(true);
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
        startHostedViews();
        testRoundTripsOnAView();
        testScrollLetsThePinGo();
        testMenuRoundTrips();
        testWelcomeReloadOnAView();
    }
    TEST_MAIN_END();
}
