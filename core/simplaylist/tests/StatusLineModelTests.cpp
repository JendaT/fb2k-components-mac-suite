//
//  StatusLineModelTests.cpp
//  foo_simplaylist_mac
//
//  The status pill's rules (core/simplaylist/StatusLineModel.h, p9s-design section 2, S3, with C2), one case per rule: states a
//  build doesn't know read as running; a line's text is one sanitized line of valid UTF-8, cut on a code point; what is
//  showable and what a bar fills; the first provider answering true is chosen, and nothing a false one wrote leaks; the
//  coalescer reads a quiet change at once and a storm at most every 250 ms; the panel rule's candidates, order and
//  fallback; the pill's frame; the host's steps, the popover's freeze and stale line included; and a popover row's
//  texts, rows and durations. Pure C++, compiled standalone; run by Scripts/build.sh.
//

#include "simplaylist/StatusLineModel.h"
#include "TestHarness.h"

#include <cstdint>
#include <optional>
#include <string>
#include <string_view>
#include <utility>
#include <vector>

using namespace jl::simplaylist;

using namespace jl::simplaylist::status;

namespace {

// U+FFFD in UTF-8.
const std::string kFFFD = "\xEF\xBF\xBD";

Line makeLine(std::string text, uint32_t done = 0, uint32_t total = 0, Icon icon = Icon::None,
              State state = State::Running) {
    Line line;
    line.text = std::move(text);
    line.done = done;
    line.total = total;
    line.icon = icon;
    line.state = state;
    return line;
}

std::optional<Shown> shownBy(size_t provider, Line line) {
    return Shown{provider, std::move(line)};
}

PanelFacts panel(PanelId drawOrder, bool showsActive = false, bool followsActive = false, bool keyWindow = false) {
    PanelFacts facts;
    facts.drawOrder = drawOrder;
    facts.visible = true;
    facts.showsActive = showsActive;
    facts.followsActive = followsActive;
    facts.keyWindow = keyWindow;
    return facts;
}

// The panel chosen, by its draw order, or kNoPanel.
PanelId chosenId(const std::vector<PanelFacts> &facts) {
    const std::optional<size_t> chosen = chosenPanel(facts);
    return chosen ? facts[*chosen].drawOrder : kNoPanel;
}

bool sameRect(const std::optional<Rect> &rect, const Rect &want) {
    return rect && *rect == want;
}

void testUnknownStatesReadAsRunning() {
    g_context = "stateFrom";
    CHECK(stateFrom(0) == State::Queued, "0 is queued");
    CHECK(stateFrom(1) == State::Running, "1 is running");
    CHECK(stateFrom(2) == State::Succeeded, "2 is succeeded");
    CHECK(stateFrom(3) == State::Failed, "3 is failed");
    CHECK(stateFrom(4) == State::Running, "4, appended after this build, reads as running");
    CHECK(stateFrom(0xFFFFFFFFu) == State::Running, "0xFFFFFFFF reads as running");
    CHECK(!stateEnded(State::Queued) && !stateEnded(State::Running), "queued and running haven't ended");
    CHECK(stateEnded(State::Succeeded) && stateEnded(State::Failed), "succeeded and failed have");
}

void testControlsBecomeOneSpace() {
    g_context = "sanitizeLine: controls";
    CHECK(sanitizeLine("Scanning\r\n3/10\tfiles") == "Scanning 3/10 files", "CR, LF and tab become spaces");
    CHECK(sanitizeLine("  Placing    12/40  ") == "Placing 12/40", "runs collapse and the ends are trimmed");
    CHECK(sanitizeLine("a\x01\x1b[0mb") == "a [0mb", "other C0 controls, escape included");
    CHECK(sanitizeLine("a\x7f" "b") == "a b", "DEL");
    CHECK(sanitizeLine("a\xC2\x85" "b\xC2\x9B" "c") == "a b c", "C1 controls, NEL included");
    CHECK(sanitizeLine("a\xE2\x80\xA8" "b\xE2\x80\xA9" "c") == "a b c", "the line and paragraph separators");
    CHECK(sanitizeLine(std::string_view("a\0b", 3)) == "a b", "an embedded NUL");
    CHECK(sanitizeLine("\r\n\t \x01") == "", "nothing but controls and spaces: empty");
    CHECK(sanitizeLine("\xC2\xA0" "x") == "\xC2\xA0" "x", "a no-break space isn't a control, and stays");
}

void testInvalidUtf8BecomesReplacement() {
    g_context = "sanitizeLine: UTF-8";
    CHECK(sanitizeLine("caf\xC3\xA9 \xE2\x9C\x93 \xF0\x9D\x84\x9E") == "caf\xC3\xA9 \xE2\x9C\x93 \xF0\x9D\x84\x9E",
          "two-, three- and four-byte sequences stay");
    CHECK(sanitizeLine("a\x80" "b") == "a" + kFFFD + "b", "a lone continuation byte");
    CHECK(sanitizeLine("\xC0\xAF") == kFFFD + kFFFD, "an overlong: each byte");
    CHECK(sanitizeLine("a\xE2\x82") == "a" + kFFFD, "a sequence cut at the end: one replacement");
    CHECK(sanitizeLine("\xE2\x82" "A") == kFFFD + "A", "a sequence cut by an ASCII byte: one, then the byte");
    CHECK(sanitizeLine("\xF0\x9F\x8E" "x") == kFFFD + "x", "a four-byte sequence cut short");
    CHECK(sanitizeLine("\xED\xA0\x80") == kFFFD + kFFFD + kFFFD, "a surrogate");
    CHECK(sanitizeLine("\xF4\x90\x80\x80") == kFFFD + kFFFD + kFFFD + kFFFD, "above U+10FFFF");
    CHECK(sanitizeLine("\xF5\xFF") == kFFFD + kFFFD, "bytes that never lead");
}

void testCutOnACodePoint() {
    g_context = "sanitizeLine: the cut";
    CHECK(sanitizeLine("abcdef", 4) == "abcd", "at most maxBytes");
    CHECK(sanitizeLine("ab\xE2\x9C\x93", 4) == "ab", "a code point that doesn't fit whole is left out");
    CHECK(sanitizeLine("ab\xE2\x9C\x93", 5) == "ab\xE2\x9C\x93", "one that just fits stays");
    CHECK(sanitizeLine("abcd efg", 5) == "abcd", "no space left at the end of a cut");
    CHECK(sanitizeLine("abc", 0) == "", "maxBytes 0: empty");
    CHECK_EQ(sanitizeLine(std::string(2000, 'a')).size(), kMaxTextBytes, "the default keeps 1024 bytes");
    std::string threes;
    for (int i = 0; i < 400; i++) threes += "\xE2\x9C\x93";
    const std::string cut = sanitizeLine(threes);
    CHECK_EQ(cut.size(), 1023, "three-byte code points: 341 of them, 1023 bytes");
    CHECK(sanitizeLine(cut) == cut, "and the cut is valid UTF-8: sanitizing it again changes nothing");
    const std::string mixed = sanitizeLine("\x80 a\r\nb \xE2\x82 c \xF0\x9D\x84\x9E  ");
    CHECK(sanitizeLine(mixed) == mixed, "sanitizing is idempotent");
}

void testReadingAProvider() {
    g_context = "lineFrom, itemFrom";
    RawLine raw;
    raw.text = " Scanning\n3/10 ";
    raw.done = 3;
    raw.total = 10;
    raw.icon = static_cast<uint32_t>(Icon::Check);
    raw.state = 7;
    CHECK(lineFrom(raw) == makeLine("Scanning 3/10", 3, 10, Icon::Check, State::Running),
          "the text sanitized, an unknown state running, the rest as given");
    raw.icon = kKnownIconCount;
    CHECK(lineFrom(raw).icon == Icon::None, "an icon this build doesn't know: none");
    raw.icon = 0xFFFFFFFFu;
    CHECK(lineFrom(raw).icon == Icon::None, "nor that one");

    RawItem rawItem;
    rawItem.id = 42;
    rawItem.title = "Placing\t12/40";
    rawItem.detail = "Album\r\nName \xFF";
    rawItem.state = 3;
    rawItem.done = 12;
    rawItem.total = 40;
    rawItem.startedMs = 1000;
    rawItem.endedMs = 2000;
    const Item item = itemFrom(rawItem);
    CHECK(item.title == "Placing 12/40", "the title sanitized");
    CHECK(item.detail == "Album Name " + kFFFD, "the detail sanitized");
    CHECK(item.id == 42 && item.state == State::Failed && item.done == 12 && item.total == 40 &&
              item.startedMs == 1000 && item.endedMs == 2000,
          "the rest as given");
}

void testShowable() {
    g_context = "showable";
    CHECK(!showable(Line{}), "an empty line: nothing to show");
    CHECK(showable(makeLine("x")), "text");
    CHECK(showable(makeLine("", 0, 0, Icon::Warning)), "a known icon alone");
    CHECK(showable(makeLine("", 0, 5)), "a bar alone");
    CHECK(!showable(makeLine("", 5, 0)), "done with no total isn't a bar");
    CHECK(!showable(makeLine("", 0, 0, Icon::None, State::Failed)), "a state alone isn't");
}

void testBarFraction() {
    g_context = "barFraction";
    CHECK(!barFraction(0, 0), "0/0: no bar");
    CHECK(!barFraction(5, 0), "5/0: no bar either");
    CHECK_DOUBLE_EQ(*barFraction(0, 10), 0.0, "0/10");
    CHECK_FLOAT_EQ(*barFraction(3, 10), 0.3, "3/10");
    CHECK_DOUBLE_EQ(*barFraction(10, 10), 1.0, "10/10");
    CHECK_DOUBLE_EQ(*barFraction(12, 10), 1.0, "12/10 is clamped");
}

void testFirstTrueProviderIsChosen() {
    g_context = "firstShownLine";
    int reads = 0;
    CHECK(!firstShownLine(0, [&](size_t, Line &) { reads++; return true; }), "no provider: none");
    CHECK_EQ(reads, 0, "and nothing read");

    std::vector<size_t> asked;
    const std::optional<Shown> shown = firstShownLine(3, [&](size_t i, Line &out) {
        asked.push_back(i);
        if (i == 0) {
            out = makeLine("leak", 1, 2, Icon::Cross, State::Failed);
            return false;
        }
        return true;  // provider 1 writes nothing: an empty line
    });
    CHECK(shown && shown->provider == 1, "the first true is chosen");
    CHECK(shown && shown->line == Line{}, "with nothing from the false before it (C2: chosen though not showable)");
    CHECK(asked == (std::vector<size_t>{0, 1}), "and the provider after it isn't read");

    asked.clear();
    CHECK(!firstShownLine(2, [&](size_t i, Line &out) { asked.push_back(i); out.text = "x"; return false; }),
          "all false: none, whatever they wrote");
    CHECK(asked == (std::vector<size_t>{0, 1}), "each read once");
}

void testCoalescerLeadingEdge() {
    g_context = "Coalescer: leading edge";
    Coalescer coalescer;
    CHECK_EQ(coalescer.intervalMs(), 250, "the interval");
    Coalescer::Decision decision = coalescer.noteChange(1000);
    CHECK(decision.action == Coalescer::Action::ReadNow, "the first change is read at once");
    decision = coalescer.noteChange(1100);
    CHECK(decision.action == Coalescer::Action::ArmAt && decision.atMs == 1250, "a change 100 ms later arms read + 250");
    decision = coalescer.noteChange(1200);
    CHECK(decision.action == Coalescer::Action::Wait && coalescer.armed(), "another meanwhile never arms twice");
    coalescer.timerFired(1250);
    CHECK(!coalescer.armed(), "the timer's fire resets it");
    decision = coalescer.noteChange(1260);
    CHECK(decision.action == Coalescer::Action::ArmAt && decision.atMs == 1500, "the interval counts from the timer's read");
    coalescer.timerFired(1500);
    decision = coalescer.noteChange(1800);
    CHECK(decision.action == Coalescer::Action::ReadNow, "a change 300 ms after a read is read at once");
}

// A storm at hz for durationMs, timers fired when due: the read times.
std::vector<int64_t> storm(Coalescer &coalescer, int hz, int64_t durationMs) {
    std::vector<int64_t> reads;
    std::optional<int64_t> armedAt;
    const int64_t step = 1000 / hz;
    for (int64_t t = 0; t < durationMs; t += step) {
        if (armedAt && *armedAt <= t) {
            coalescer.timerFired(*armedAt);
            reads.push_back(*armedAt);
            armedAt.reset();
        }
        const Coalescer::Decision decision = coalescer.noteChange(t);
        if (decision.action == Coalescer::Action::ReadNow) reads.push_back(t);
        if (decision.action == Coalescer::Action::ArmAt) armedAt = decision.atMs;
    }
    if (armedAt) {
        coalescer.timerFired(*armedAt);
        reads.push_back(*armedAt);
    }
    return reads;
}

void testCoalescerStorm() {
    g_context = "Coalescer: a 50 Hz storm for 3000 ms";
    Coalescer coalescer;
    const std::vector<int64_t> reads = storm(coalescer, 50, 3000);
    CHECK(reads.size() <= 13, "at most 13 reads (3000 / 250 + 1)");
    CHECK(reads.size() >= 12, "and the storm is read through, not dropped");
    bool spaced = true;
    for (size_t i = 1; i < reads.size(); i++) spaced = spaced && reads[i] - reads[i - 1] >= 250;
    CHECK(spaced, "reads at least 250 ms apart");
    CHECK(!reads.empty() && reads.back() >= 2980, "the last change is read");
}

void testCoalescerWithoutInterval() {
    g_context = "Coalescer: interval 0 (the probe's nocoalesce)";
    Coalescer coalescer(0);
    const std::vector<int64_t> reads = storm(coalescer, 50, 3000);
    CHECK_EQ(reads.size(), 150, "every change is read");
}

void testNonCandidatesNeverChosen() {
    g_context = "chosenPanel: candidates";
    PanelFacts chromeNone = panel(1, true, true, true);
    chromeNone.chromeNone = true;
    PanelFacts notDrawn = panel(kNoPanel, true, true, true);
    PanelFacts hidden = panel(3, true, true, true);
    hidden.visible = false;
    CHECK_EQ(chosenId({chromeNone, notDrawn, hidden}), kNoPanel, "chrome none, not drawn and hidden: none");
    CHECK_EQ(chosenId({chromeNone, notDrawn, hidden, panel(4)}), 4,
             "a bound panel showing another playlist rather than any of them");
}

void testPanelOrder() {
    g_context = "chosenPanel: order";
    CHECK_EQ(chosenId({panel(1, false, false, true), panel(2, true)}), 2,
             "showing the active playlist beats the key window and drawing first");
    CHECK_EQ(chosenId({panel(1, true, false, true), panel(2, true, true)}), 2,
             "following beats bound when both show the active playlist, key window or not");
    CHECK_EQ(chosenId({panel(1, true, true), panel(2, true, true, true)}), 2, "the key window beats draw order");
    CHECK_EQ(chosenId({panel(5, true, true), panel(3, true, true)}), 3, "then the panel that drew first");
    CHECK_EQ(chosenId({panel(1, true, false, true), panel(2, false, true)}), 2,
             "following counts as showing the active playlist (D7), though its showsActive wasn't set");
}

void testPanelFallback() {
    g_context = "chosenPanel: fallback";
    PanelFacts chromeNone = panel(1, true, true, true);
    chromeNone.chromeNone = true;
    CHECK_EQ(chosenId({chromeNone, panel(2), panel(3)}), 2,
             "no candidate shows the active playlist: a bound panel takes the pill, the first drawn");
    CHECK_EQ(chosenId({panel(2), panel(3, false, false, true)}), 3, "the key window first among them");
    CHECK_EQ(chosenId({chromeNone}), kNoPanel, "no candidate: none");
    CHECK_EQ(chosenId({}), kNoPanel, "no panel: none");
}

void testPillFrame() {
    g_context = "pillFrame";
    const Rect clip{0, 0, 400, 300};
    CHECK(sameRect(pillFrame(clip, 100.4, 0), Rect{400 - 6 - 101, 6, 101, 20}),
          "bottom right, 6 pt in, 20 pt high, the width rounded up");
    CHECK(sameRect(pillFrame(clip, 100, 15), Rect{400 - 6 - 15 - 100, 6 + 15, 100, 20}),
          "the overlay thickness adds to the right and bottom margins");
    CHECK(sameRect(pillFrame(clip, 100, -3), Rect{400 - 6 - 100, 6, 100, 20}), "a negative thickness counts as 0");
    CHECK(sameRect(pillFrame(Rect{50, 30, 400, 300}, 100, 0), Rect{50 + 400 - 6 - 100, 36, 100, 20}),
          "in the root's coordinates, from the clip's origin");
    CHECK(sameRect(pillFrame(Rect{0, 0, 1000, 300}, 500, 0), Rect{1000 - 6 - 320, 6, 320, 20}), "at most 320 wide");
    CHECK(sameRect(pillFrame(Rect{0, 0, 200, 300}, 150, 0), Rect{200 - 6 - 120, 6, 120, 20}),
          "at most 0.6 of the clip's width");
    CHECK(sameRect(pillFrame(clip, 4, 0), Rect{400 - 6 - 20, 6, 20, 20}), "never narrower than its height");
    CHECK(!pillFrame(Rect{0, 0, 159.9, 300}, 100, 0), "a clip narrower than 160: none");
    CHECK(!pillFrame(Rect{0, 0, 400, 59}, 100, 0), "a clip lower than 60: none");
    CHECK(pillFrame(Rect{0, 0, 160, 60}, 100, 0).has_value(), "160 by 60 fits");
}

void testRedrawOnlyWhenTheLineChanges() {
    g_context = "afterRead: redraws (D5)";
    HostState state;
    state.pillPanel = 7;
    Step step = afterRead(state, shownBy(0, makeLine("Scanning 3/10", 3, 10)));
    CHECK(step.show && step.panel == 7 && step.redraw && !step.move, "the first line shows on the pill's panel");
    step = afterRead(state, shownBy(0, makeLine("Scanning 3/10", 3, 10)));
    CHECK(step.show && step.panel == 7 && !step.redraw, "the same line again: no redraw");
    step = afterRead(state, shownBy(1, makeLine("Scanning 3/10", 3, 10)));
    CHECK(!step.redraw && state.provider == 1u, "the same line from another provider: no redraw, its provider kept");

    const std::vector<std::pair<const char *, Line>> changes = {
        {"text", makeLine("Scanning 4/10", 3, 10)},
        {"done", makeLine("Scanning 4/10", 4, 10)},
        {"total", makeLine("Scanning 4/10", 4, 11)},
        {"icon", makeLine("Scanning 4/10", 4, 11, Icon::Warning)},
        {"state", makeLine("Scanning 4/10", 4, 11, Icon::Warning, State::Failed)},
    };
    for (const auto &[field, line] : changes) {
        step = afterRead(state, shownBy(1, line));
        CHECK(step.show && step.redraw, (std::string("a change of ") + field + " redraws").c_str());
    }
}

void testNothingShowableShowsNoPill() {
    g_context = "afterRead: hides";
    HostState state;
    state.pillPanel = 7;
    afterRead(state, shownBy(0, makeLine("x")));
    Step step = afterRead(state, std::nullopt);
    CHECK(!step.show && step.panel == kNoPanel && !state.shown && !state.provider, "every provider false: the pill hides");
    afterRead(state, shownBy(0, makeLine("x")));
    step = afterRead(state, shownBy(0, Line{}));
    CHECK(!step.show && !state.shown, "the chosen line has nothing to show: no pill (C2)");
    step = afterRead(state, std::nullopt);
    CHECK(!step.show && !step.redraw, "hidden stays hidden");
}

void testPillFollowsThePanelRule() {
    g_context = "afterChoice";
    HostState state;
    Step step = afterRead(state, shownBy(0, makeLine("x")));
    CHECK(!step.show && state.shown, "a line with no panel yet: kept, not shown");
    step = afterChoice(state, {panel(3, true)});
    CHECK(step.show && step.panel == 3 && step.redraw && !step.move, "a panel chosen: the pill shows there");
    step = afterChoice(state, {panel(3, true)});
    CHECK(step.show && !step.redraw && !step.move, "the same choice: nothing to do");
    step = afterChoice(state, {panel(3), panel(4, true)});
    CHECK(step.show && step.panel == 4 && step.move && step.redraw, "another panel shows the active playlist: it moves");
    CHECK(state.shown == makeLine("x"), "with its last line");
    step = afterChoice(state, {});
    CHECK(!step.show && state.pillPanel == kNoPanel, "no candidate: the pill hides");
}

void testPopoverFreezesThePill() {
    g_context = "the popover (D9)";
    HostState state;
    afterChoice(state, {panel(3, true)});
    afterRead(state, shownBy(0, makeLine("Scanning 3/10")));
    Step step = afterPopoverOpened(state);
    CHECK(state.popoverOpen && step.readItems && step.show && !step.redraw, "opening reads the items");

    step = afterChoice(state, {panel(3), panel(4, true)});
    CHECK(step.show && step.panel == 3 && !step.move && !step.closePopover, "the pill stays frozen on its panel");

    step = afterRead(state, std::nullopt);
    CHECK(step.show && state.shown == makeLine("Scanning 3/10") && state.stale, "a false keeps the last line, stale");
    CHECK(step.redraw && step.readItems, "redrawn dimmed, and the items read on the same tick");
    step = afterRead(state, std::nullopt);
    CHECK(!step.redraw && step.readItems, "still stale: no redraw, the items read again");

    step = afterRead(state, shownBy(0, makeLine("Scanning 5/10")));
    CHECK(state.shown == makeLine("Scanning 5/10") && !state.stale && step.redraw, "its provider's fresh line shows");
    step = afterRead(state, shownBy(1, makeLine("Other")));
    CHECK(state.shown == makeLine("Scanning 5/10") && state.stale, "another provider chosen first: stale, the list stays");
    step = afterRead(state, shownBy(0, Line{}));
    CHECK(state.stale, "nothing to show from its provider: stale too");

    step = afterPopoverClosed(state);
    CHECK(!state.popoverOpen && step.reread && step.show && step.panel == 3, "on close: read and choose again");
    step = afterRead(state, std::nullopt);
    CHECK(!step.show && !state.stale, "and the reread's false hides it");
    step = afterChoice(state, {panel(3), panel(4, true)});
    CHECK(!step.show && state.pillPanel == 4, "the rule applies again");
}

void testPopoverClosesWhenItsPanelIsHidden() {
    g_context = "the popover's panel hidden at a tick";
    HostState state;
    afterChoice(state, {panel(3, true), panel(4)});
    afterRead(state, shownBy(0, makeLine("x")));
    afterPopoverOpened(state);
    PanelFacts hidden = panel(3, true);
    hidden.visible = false;
    const Step step = afterChoice(state, {hidden, panel(4)});
    CHECK(step.closePopover && !state.popoverOpen, "the popover closes");
    CHECK(step.show && step.panel == 4 && step.move, "the pill goes to the next candidate");
    CHECK(step.reread, "and the line is read again");
    const Step again = afterChoice(state, {panel(4)});
    CHECK(again.show && again.panel == 4 && !again.redraw && !again.move && !again.closePopover && !again.reread,
          "a second choice changes nothing");
}

void testPanelGone() {
    g_context = "afterPanelGone (C3)";
    HostState state;
    afterChoice(state, {panel(3, true), panel(4)});
    afterRead(state, shownBy(0, makeLine("x")));
    Step step = afterPanelGone(state, 4);
    CHECK(step.show && step.panel == 3 && !step.redraw && !step.reread, "another panel gone: nothing changes");

    afterPopoverOpened(state);
    step = afterPanelGone(state, 3);
    CHECK(step.closePopover && !state.popoverOpen, "the pill's panel gone with the popover open: it closes");
    CHECK(!step.show && step.reread, "the pill hides, and the rule applies again a hop later");
    step = afterPopoverClosed(state);
    CHECK(!step.reread && !step.show, "the close the host asked for comes back as nothing new");
    step = afterChoice(state, {panel(4)});
    CHECK(step.show && step.panel == 4 && step.redraw && !step.move, "the next choice shows it on the other panel");

    step = afterPanelGone(state, 4);
    CHECK(!step.closePopover && !step.show && step.reread, "with the popover closed: it hides, nothing to close");
}

void testPopoverNeedsAPill() {
    g_context = "afterPopoverOpened";
    HostState state;
    afterRead(state, shownBy(0, makeLine("x")));
    Step step = afterPopoverOpened(state);
    CHECK(!state.popoverOpen && !step.readItems, "no panel, no pill: it can't open");
    afterChoice(state, {panel(3, true)});
    afterPopoverOpened(state);
    step = afterPopoverOpened(state);
    CHECK(state.popoverOpen && !step.readItems, "open already: nothing new");
}

void testItemTextPerState() {
    g_context = "itemText";
    Item item;
    item.state = State::Queued;
    ItemText text = itemText(item);
    CHECK(std::string(text.stateWord) == "Queued" && text.glyph == Icon::CircleOpen, "queued: its word, circle_open");
    CHECK(!text.clockMs && std::string(text.timeLabel).empty(), "and no time");

    item.state = State::Running;
    item.startedMs = 1'700'000'000'000;
    item.endedMs = 1'700'000'100'000;
    text = itemText(item);
    CHECK(std::string(text.stateWord) == "Running" && text.glyph == Icon::CircleLeftHalf, "running: circle_left_half");
    CHECK(text.clockMs == item.startedMs && std::string(text.timeLabel) == "Started" && text.duration.empty(),
          "the start, no duration (no timer)");

    item.state = State::Succeeded;
    item.endedMs = item.startedMs + 130'000;
    text = itemText(item);
    CHECK(std::string(text.stateWord) == "Done" && text.glyph == Icon::Check, "succeeded: Done, check");
    CHECK(text.clockMs == item.endedMs && std::string(text.timeLabel) == "Done" && text.duration == "2:10",
          "the end, and the duration");

    item.state = State::Failed;
    text = itemText(item);
    CHECK(std::string(text.stateWord) == "Failed" && text.glyph == Icon::Cross, "failed: cross");
    CHECK(text.clockMs == item.endedMs && std::string(text.timeLabel) == "Failed", "the end");

    item.startedMs = 0;
    CHECK(itemText(item).duration.empty() && itemText(item).clockMs, "no start: the end, no duration");
    item.startedMs = item.endedMs + 1;
    CHECK(itemText(item).duration.empty(), "ended before started: no duration");
    item.endedMs = 0;
    CHECK(!itemText(item).clockMs, "ended with no end time: no clock");
    item.state = State::Running;
    item.startedMs = 0;
    CHECK(!itemText(item).clockMs, "running with no start time: no clock");
}

void testDurations() {
    g_context = "durationText";
    CHECK(durationText(59'999) == "0:59", "59 999 ms reads 0:59 (floored)");
    CHECK(durationText(3'723'000) == "1:02:03", "3 723 000 ms reads 1:02:03");
    CHECK(durationText(0) == "0:00", "0");
    CHECK(durationText(3'599'999) == "59:59", "just under an hour");
    CHECK(durationText(3'600'000) == "1:00:00", "an hour");
    CHECK(durationText(-1).empty(), "negative: none");
}

void testProgressAndTimeLine() {
    g_context = "progress, timeLine";
    Item item;
    item.state = State::Running;
    CHECK(itemText(item).progress.empty(), "no total: no n/m");
    item.done = 3;
    item.total = 10;
    CHECK(itemText(item).progress == "3/10", "n/m with a total");
    item.startedMs = 1000;
    CHECK(timeLine(itemText(item), "14:03") == "Started 14:03", "running");
    item.state = State::Succeeded;
    item.endedMs = 1000 + 130'000;
    CHECK(timeLine(itemText(item), "14:05") == "Done 14:05 \xC2\xB7 2:10", "ended, with its duration");
    item.startedMs = 0;
    CHECK(timeLine(itemText(item), "14:05") == "Done 14:05", "ended with no start: no duration");
    item.state = State::Queued;
    CHECK(timeLine(itemText(item), "ignored") == "Queued", "queued: the word alone");
}

void testItemRowsCap() {
    g_context = "itemRows";
    CHECK(itemRows(0) == (ItemRows{0, 0}), "none");
    CHECK(itemRows(100) == (ItemRows{100, 0}), "100 items: 100 rows");
    CHECK(itemRows(101) == (ItemRows{99, 2}), "101: 99 rows and \"and 2 more\", 100 in all");
    CHECK(itemRows(1000) == (ItemRows{99, 901}), "1000: 99 and \"and 901 more\"");
    CHECK(moreRowText(901) == "and 901 more", "the last row's text");
}

}  // namespace

int main() {
    testUnknownStatesReadAsRunning();
    testControlsBecomeOneSpace();
    testInvalidUtf8BecomesReplacement();
    testCutOnACodePoint();
    testReadingAProvider();
    testShowable();
    testBarFraction();
    testFirstTrueProviderIsChosen();
    testCoalescerLeadingEdge();
    testCoalescerStorm();
    testCoalescerWithoutInterval();
    testNonCandidatesNeverChosen();
    testPanelOrder();
    testPanelFallback();
    testPillFrame();
    testRedrawOnlyWhenTheLineChanges();
    testNothingShowableShowsNoPill();
    testPillFollowsThePanelRule();
    testPopoverFreezesThePill();
    testPopoverClosesWhenItsPanelIsHidden();
    testPanelGone();
    testPopoverNeedsAPill();
    testItemTextPerState();
    testDurations();
    testProgressAndTimeLine();
    testItemRowsCap();

    TEST_MAIN_END();
}
