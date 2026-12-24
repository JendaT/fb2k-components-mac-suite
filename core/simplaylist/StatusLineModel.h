//
//  StatusLineModel.h
//  foo_simplaylist_mac
//
//  The status pill's rules (p9s-design section 2, S3, with corrections C1 and C2): what a provider's line and items
//  become once read, which provider's line shows, how its change callbacks become reads, which panel gets the pill,
//  where the pill sits in it, what the host does after each event, and what a popover row says. The host
//  (Integration/StatusHost.mm, S5) reads the jl_status_provider services of shared/jl_status_api.h and does what this
//  header decides; the pill and its popover (UI/SimPlaylistStatusPill, UI/SimPlaylistStatusPopover, S4) draw it.
//
//  Its types are plain mirrors of the header's (D1), because that header includes the SDK: State has jl_status_state's
//  values and Icon jl_icon_id's, and StatusHost.mm static_asserts them, and kKnownIconCount, against the header (C1).
//
//  Header-only, no SDK and no Foundation. Tested by tests/StatusLineModelTests.cpp; compiled as plain C++ by
//  Scripts/check_sdk_free.sh.
//

#pragma once

#include "common/Base.h"

#include <algorithm>
#include <cmath>
#include <cstddef>
#include <cstdint>
#include <cstdio>
#include <optional>
#include <string>
#include <string_view>
#include <tuple>
#include <utility>
#include <vector>

JL_COMPONENT_BEGIN(simplaylist)
namespace status {

// --- The mirror types (D1, C1) ---

// jl_status_state's values. The header's enum is append-only, and a host shows a value it doesn't know as running.
enum class State : uint32_t {
    Queued = 0,
    Running = 1,
    Succeeded = 2,
    Failed = 3,
};

constexpr State stateFrom(uint32_t value) {
    return value <= static_cast<uint32_t>(State::Failed) ? static_cast<State>(value) : State::Running;
}

constexpr bool stateEnded(State state) {
    return state == State::Succeeded || state == State::Failed;
}

// jl_icon_id's values (shared/jl_decorator_api.h), which UI/IconGlyphs.h draws. kKnownIconCount is how many this build
// knows, None included; a value from there up is unknown and draws nothing.
enum class Icon : uint32_t {
    None = 0,
    CircleOpen = 1,
    CircleLeftHalf = 2,
    CircleRightHalf = 3,
    CircleFilled = 4,
    Warning = 5,
    Cross = 6,
    Check = 7,
    ArrowRight = 8,
};
inline constexpr uint32_t kKnownIconCount = 9;

// An icon that draws: known, and not None.
constexpr bool knownIcon(uint32_t icon) {
    return icon != static_cast<uint32_t>(Icon::None) && icon < kKnownIconCount;
}

// jl_status_line as read (lineFrom): the text sanitized, the icon a known one or None, the state through stateFrom.
struct Line {
    std::string text;
    uint32_t done = 0;
    uint32_t total = 0;
    Icon icon = Icon::None;
    State state = State::Running;

    bool operator==(const Line &) const = default;
};

// jl_status_item as read (itemFrom). A time that isn't positive is missing: the header's 0 means not started, or not
// ended.
struct Item {
    uint64_t id = 0;
    std::string title;
    std::string detail;
    State state = State::Running;
    uint32_t done = 0;
    uint32_t total = 0;
    int64_t startedMs = 0;  // Unix epoch milliseconds
    int64_t endedMs = 0;

    bool operator==(const Item &) const = default;
};

// --- Text ---

// The most a line, an item's title or its detail keeps, in bytes of UTF-8.
inline constexpr size_t kMaxTextBytes = 1024;

namespace detail {

inline constexpr uint32_t kReplacement = 0xFFFD;

struct Decoded {
    uint32_t codePoint = kReplacement;
    size_t length = 1;
};

// The code point at text[at], or U+FFFD for the ill-formed sequence there, and the bytes taken: at least 1, and for an
// ill-formed sequence its maximal subpart (Unicode's recommended practice: the lead byte and the continuation bytes
// that were still possible). Overlongs, surrogates and anything above U+10FFFF are ill-formed.
inline Decoded decodeAt(std::string_view text, size_t at) {
    const auto byte = [&](size_t i) { return static_cast<uint8_t>(text[i]); };
    const uint8_t lead = byte(at);
    if (lead < 0x80) return {lead, 1};

    size_t continuation = 0;
    uint32_t codePoint = 0;
    uint8_t low = 0x80, high = 0xBF;  // the second byte's range, narrowed for E0, ED, F0 and F4
    if (lead >= 0xC2 && lead <= 0xDF) {
        continuation = 1;
        codePoint = lead & 0x1F;
    } else if (lead >= 0xE0 && lead <= 0xEF) {
        continuation = 2;
        codePoint = lead & 0x0F;
        if (lead == 0xE0) low = 0xA0;
        if (lead == 0xED) high = 0x9F;
    } else if (lead >= 0xF0 && lead <= 0xF4) {
        continuation = 3;
        codePoint = lead & 0x07;
        if (lead == 0xF0) low = 0x90;
        if (lead == 0xF4) high = 0x8F;
    } else {
        return {kReplacement, 1};
    }

    for (size_t i = 1; i <= continuation; i++) {
        if (at + i >= text.size()) return {kReplacement, i};
        const uint8_t next = byte(at + i);
        if (next < low || next > high) return {kReplacement, i};
        low = 0x80;
        high = 0xBF;
        codePoint = (codePoint << 6) | (next & 0x3F);
    }
    return {codePoint, continuation + 1};
}

inline size_t utf8Length(uint32_t codePoint) {
    if (codePoint < 0x80) return 1;
    if (codePoint < 0x800) return 2;
    if (codePoint < 0x10000) return 3;
    return 4;
}

inline void appendUtf8(std::string &out, uint32_t codePoint) {
    if (codePoint < 0x80) {
        out += static_cast<char>(codePoint);
    } else if (codePoint < 0x800) {
        out += static_cast<char>(0xC0 | (codePoint >> 6));
        out += static_cast<char>(0x80 | (codePoint & 0x3F));
    } else if (codePoint < 0x10000) {
        out += static_cast<char>(0xE0 | (codePoint >> 12));
        out += static_cast<char>(0x80 | ((codePoint >> 6) & 0x3F));
        out += static_cast<char>(0x80 | (codePoint & 0x3F));
    } else {
        out += static_cast<char>(0xF0 | (codePoint >> 18));
        out += static_cast<char>(0x80 | ((codePoint >> 12) & 0x3F));
        out += static_cast<char>(0x80 | ((codePoint >> 6) & 0x3F));
        out += static_cast<char>(0x80 | (codePoint & 0x3F));
    }
}

// Read as a space: C0 controls (CR, LF and tab among them), DEL, C1 controls (NEL among them), and the line and paragraph
// separators, U+2028 and U+2029, which would break the line as LF does.
constexpr bool breaksAsSpace(uint32_t codePoint) {
    return codePoint < 0x20 || codePoint == 0x7F || (codePoint >= 0x80 && codePoint <= 0x9F) || codePoint == 0x2028 ||
           codePoint == 0x2029;
}

}  // namespace detail

// One line of text for the pill or a popover row: controls become spaces, runs of spaces become one, the ends are
// trimmed, ill-formed UTF-8 becomes U+FFFD, and the result keeps at most maxBytes bytes, cut before the first code point
// that doesn't fit (never inside one, and never leaving a space at the end).
inline std::string sanitizeLine(std::string_view text, size_t maxBytes = kMaxTextBytes) {
    std::string out;
    bool spacePending = false;
    for (size_t at = 0; at < text.size() && out.size() < maxBytes;) {
        const detail::Decoded decoded = detail::decodeAt(text, at);
        at += decoded.length;
        const uint32_t codePoint = detail::breaksAsSpace(decoded.codePoint) ? 0x20 : decoded.codePoint;
        if (codePoint == 0x20) {
            spacePending = !out.empty();
            continue;
        }
        const size_t needed = detail::utf8Length(codePoint) + (spacePending ? 1 : 0);
        if (out.size() + needed > maxBytes) break;
        if (spacePending) out += ' ';
        spacePending = false;
        detail::appendUtf8(out, codePoint);
    }
    return out;
}

// --- Reading a provider ---

// What a provider wrote, as raw values: the text as given, the icon and the state as their uint32_t.
struct RawLine {
    std::string_view text;
    uint32_t done = 0;
    uint32_t total = 0;
    uint32_t icon = 0;
    uint32_t state = static_cast<uint32_t>(State::Running);
};

struct RawItem {
    uint64_t id = 0;
    std::string_view title;
    std::string_view detail;
    uint32_t state = static_cast<uint32_t>(State::Running);
    uint32_t done = 0;
    uint32_t total = 0;
    int64_t startedMs = 0;
    int64_t endedMs = 0;
};

inline Line lineFrom(const RawLine &raw) {
    Line line;
    line.text = sanitizeLine(raw.text);
    line.done = raw.done;
    line.total = raw.total;
    line.icon = knownIcon(raw.icon) ? static_cast<Icon>(raw.icon) : Icon::None;
    line.state = stateFrom(raw.state);
    return line;
}

inline Item itemFrom(const RawItem &raw) {
    Item item;
    item.id = raw.id;
    item.title = sanitizeLine(raw.title);
    item.detail = sanitizeLine(raw.detail);
    item.state = stateFrom(raw.state);
    item.done = raw.done;
    item.total = raw.total;
    item.startedMs = raw.startedMs;
    item.endedMs = raw.endedMs;
    return item;
}

// A line the pill has something to show for: text, a known icon, or a bar.
inline bool showable(const Line &line) {
    return !line.text.empty() || line.icon != Icon::None || line.total > 0;
}

// The bar's fill, 0 to 1. None with no total (0/0, and n/0, which has no fraction): no bar.
inline std::optional<double> barFraction(uint32_t done, uint32_t total) {
    if (total == 0) return std::nullopt;
    return std::min(1.0, static_cast<double>(done) / static_cast<double>(total));
}

// The chosen provider, by its index in the host's list (enumeration order), and its line.
struct Shown {
    size_t provider = 0;
    Line line;

    bool operator==(const Shown &) const = default;
};

// The first provider, in enumeration order, whose status_line returns true (the header's contract, C2), and no provider
// after it is read. read(index, out) is provider index's status_line turned into out (lineFrom), false when it answered
// false or threw. Each call gets a fresh Line, so what a provider wrote before answering false never reaches the
// result. A chosen line need not be showable: afterRead then shows no pill.
template <typename Read>
std::optional<Shown> firstShownLine(size_t count, Read &&read) {
    for (size_t i = 0; i < count; i++) {
        Line line;
        if (read(i, line)) return Shown{i, std::move(line)};
    }
    return std::nullopt;
}

// --- Coalescing (D4) ---

// Turns a provider's change callbacks, each marshalled to main, into reads: the first change after a quiet interval is
// read at once, in the same main hop; later ones merge into one read at the last read plus the interval. So at most one
// read per interval after the first, and one armed timer at a time. Time is the caller's, in milliseconds of a
// monotonic clock. Main thread only.
class Coalescer {
public:
    static constexpr int64_t kIntervalMs = 250;

    enum class Action {
        ReadNow,  // read in this hop
        ArmAt,    // arm the timer for atMs, then call timerFired and read
        Wait,     // the armed timer covers this change
    };

    struct Decision {
        Action action = Action::Wait;
        int64_t atMs = 0;  // ArmAt's time; the armed time for Wait; now for ReadNow
    };

    // intervalMs: kIntervalMs, or 0 to read every change (the probe's nocoalesce control, S6).
    explicit Coalescer(int64_t intervalMs = kIntervalMs) : m_intervalMs(std::max<int64_t>(intervalMs, 0)) {}

    Decision noteChange(int64_t nowMs) {
        if (m_armed) return {Action::Wait, m_armedAtMs};
        if (!m_hasRead || nowMs - m_lastReadMs >= m_intervalMs) {
            m_hasRead = true;
            m_lastReadMs = nowMs;
            return {Action::ReadNow, nowMs};
        }
        m_armed = true;
        m_armedAtMs = m_lastReadMs + m_intervalMs;
        return {Action::ArmAt, m_armedAtMs};
    }

    // The armed timer fired, and the caller reads now: nothing is armed, and the interval counts from here.
    void timerFired(int64_t nowMs) {
        m_armed = false;
        m_hasRead = true;
        m_lastReadMs = nowMs;
    }

    bool armed() const { return m_armed; }
    int64_t intervalMs() const { return m_intervalMs; }

private:
    int64_t m_intervalMs;
    bool m_hasRead = false;
    int64_t m_lastReadMs = 0;
    bool m_armed = false;
    int64_t m_armedAtMs = 0;
};

// --- The panel rule (D6, D7) ---

// A panel, by its draw order: a global counter set at its first draw, from 1, so unique and never reused. kNoPanel is
// none, and a panel not drawn yet.
using PanelId = uint64_t;
inline constexpr PanelId kNoPanel = 0;

struct PanelFacts {
    PanelId drawOrder = kNoPanel;  // 0: not drawn yet
    bool visible = false;
    bool chromeNone = false;     // jl_chrome=none: never the pill's
    bool followsActive = false;  // follows the active playlist
    bool showsActive = false;    // follows it, or its current playlist is the active one (D7)
    bool keyWindow = false;      // in the key window
};

// A panel the pill may go to: drawn once, visible, and not jl_chrome=none.
inline bool panelCandidate(const PanelFacts &facts) {
    return facts.drawOrder != kNoPanel && facts.visible && !facts.chromeNone;
}

// The candidate that gets the pill, by its index in facts: the best first by showing the active playlist, then by
// following it, then by being in the key window, then by having drawn first. With no candidate showing the active
// playlist, the same order picks the best bound or role panel, so a provider's status stays reachable (D6). None with
// no candidate. A panel that follows the active playlist counts as showing it, as D7 has it.
inline std::optional<size_t> chosenPanel(const std::vector<PanelFacts> &facts) {
    const auto rank = [](const PanelFacts &f) {
        return std::make_tuple(!(f.showsActive || f.followsActive), !f.followsActive, !f.keyWindow, f.drawOrder);
    };
    std::optional<size_t> best;
    for (size_t i = 0; i < facts.size(); i++) {
        if (!panelCandidate(facts[i])) continue;
        if (!best || rank(facts[i]) < rank(facts[*best])) best = i;
    }
    return best;
}

// --- Where the pill sits ---

// Points, in the panel root's coordinates, which aren't flipped: y grows up, so y is the bottom edge.
struct Rect {
    double x = 0;
    double y = 0;
    double width = 0;
    double height = 0;

    double maxX() const { return x + width; }
    double maxY() const { return y + height; }

    bool operator==(const Rect &) const = default;
};

inline constexpr double kPillHeight = 20;
inline constexpr double kPillMargin = 6;
inline constexpr double kPillMaxWidth = 320;
inline constexpr double kPillMaxClipShare = 0.6;
inline constexpr double kPillMinClipWidth = 160;
inline constexpr double kPillMinClipHeight = 60;

// The pill's frame at the clip's bottom right. clipInRoot: the scroll view's clip, in the root's coordinates. width: the
// pill's own width, as it measures its glyph, text and padding; rounded up to whole points, never less than the height
// (so the capsule keeps round ends), and at most 320 or 0.6 of the clip's width. overlayThickness: the overlay
// scroller's thickness, added to the margin on the right and at the bottom; 0 with legacy scrollers, which lie outside
// the clip. None when the clip is narrower than 160 or lower than 60: the pill hides.
inline std::optional<Rect> pillFrame(const Rect &clipInRoot, double width, double overlayThickness) {
    if (!(clipInRoot.width >= kPillMinClipWidth) || !(clipInRoot.height >= kPillMinClipHeight)) return std::nullopt;
    const double overlay = overlayThickness > 0 ? overlayThickness : 0;
    // The 1e-9 keeps a product that rounds just below a whole number (0.6 is inexact) from flooring to the one below.
    const double maxWidth = std::floor(std::min(kPillMaxWidth, kPillMaxClipShare * clipInRoot.width + 1e-9));
    const double wanted = width >= kPillHeight ? std::ceil(width) : kPillHeight;
    const double pillWidth = std::min(wanted, maxWidth);
    return Rect{clipInRoot.maxX() - kPillMargin - overlay - pillWidth, clipInRoot.y + kPillMargin + overlay, pillWidth,
                kPillHeight};
}

// --- What the host does after each event (D5, D8, D9) ---

struct HostState {
    std::optional<Line> shown;       // the line the pill shows, or would with a panel
    std::optional<size_t> provider;  // whose line it is: the one the popover lists
    PanelId pillPanel = kNoPanel;    // the panel the pill belongs to, chosen by afterChoice
    bool popoverOpen = false;
    bool stale = false;  // read with the popover open and no fresh line from its provider: the last line, dimmed (D9)
};

// What the host does, in this order: close the popover if closePopover; hide the pill if !show, else hide it on its old
// panel if move and give the pill on panel the state's line and stale flag if redraw (creating the pill there at the
// first, D3); read the provider's status_items for the popover if readItems; and read the line and apply the panel rule
// again if reread. After afterPanelGone the host queues that reread one main hop (C3: a panel leaving its window still
// reads as visible until then); otherwise it does it in the same hop.
struct Step {
    bool show = false;          // the pill shows after this step, on panel
    PanelId panel = kNoPanel;   // where it shows; kNoPanel when it doesn't
    bool redraw = false;        // it shows on panel, and that panel's pill is new or its line or stale flag changed (D5)
    bool move = false;          // it showed on another panel: hide it there
    bool closePopover = false;  // the popover closes now
    bool readItems = false;     // the popover is open: read its provider's status_items on this tick (D9)
    bool reread = false;        // read the line and apply the panel rule again

    bool operator==(const Step &) const = default;
};

namespace detail {

inline PanelId pillAt(const HostState &state) {
    return state.shown && state.pillPanel != kNoPanel ? state.pillPanel : kNoPanel;
}

inline Step stepBetween(const HostState &before, const HostState &after) {
    Step step;
    const PanelId from = pillAt(before), to = pillAt(after);
    step.show = to != kNoPanel;
    step.panel = to;
    step.move = to != kNoPanel && from != kNoPanel && to != from;
    step.redraw = to != kNoPanel && (to != from || before.shown != after.shown || before.stale != after.stale);
    return step;
}

inline bool candidateWithId(const std::vector<PanelFacts> &facts, PanelId panel) {
    if (panel == kNoPanel) return false;
    for (const PanelFacts &f : facts) {
        if (f.drawOrder == panel) return panelCandidate(f);
    }
    return false;
}

}  // namespace detail

// After a read (firstShownLine). With the popover closed, the chosen line shows when it is showable and nothing shows
// otherwise (C2). With it open the pill stays (D9): a showable line from the provider it lists replaces the shown one;
// anything else (a false, a line with nothing to show, another provider chosen first) keeps the last line, stale; and
// the popover's items are read on the same tick.
inline Step afterRead(HostState &state, const std::optional<Shown> &read) {
    const HostState before = state;
    const bool fresh = read && showable(read->line);
    if (state.popoverOpen) {
        if (fresh && state.provider == read->provider) {
            state.shown = read->line;
            state.stale = false;
        } else {
            state.stale = true;
        }
        Step step = detail::stepBetween(before, state);
        step.readItems = true;
        return step;
    }
    if (fresh) {
        state.shown = read->line;
        state.provider = read->provider;
    } else {
        state.shown.reset();
        state.provider.reset();
    }
    state.stale = false;
    return detail::stepBetween(before, state);
}

// After the panel rule's facts are read (D8). The pill goes to chosenPanel's panel, moving with its last line. With the
// popover open it stays frozen on its panel (D9), unless that panel is no longer a candidate (gone, hidden, or never
// drawn): then the popover closes, the rule applies, and the line is read again.
inline Step afterChoice(HostState &state, const std::vector<PanelFacts> &facts) {
    const HostState before = state;
    bool closed = false;
    if (state.popoverOpen) {
        if (detail::candidateWithId(facts, state.pillPanel)) return detail::stepBetween(before, state);
        state.popoverOpen = false;
        closed = true;
    }
    const std::optional<size_t> chosen = chosenPanel(facts);
    state.pillPanel = chosen ? facts[*chosen].drawOrder : kNoPanel;
    Step step = detail::stepBetween(before, state);
    step.closePopover = closed;
    step.reread = closed;
    return step;
}

// The pill was pressed and its popover opened: the items are read. Nothing changes when no pill shows, or the popover is
// open already.
inline Step afterPopoverOpened(HostState &state) {
    const HostState before = state;
    if (state.popoverOpen || detail::pillAt(state) == kNoPanel) return detail::stepBetween(before, state);
    state.popoverOpen = true;
    Step step = detail::stepBetween(before, state);
    step.readItems = true;
    return step;
}

// The popover closed (an outside click, Escape, or the host's own close): the line is read and the panel rule applied
// again (D9). After a close the host asked for itself (closePopover), the popover is already closed here, and nothing
// changes.
inline Step afterPopoverClosed(HostState &state) {
    const HostState before = state;
    if (!state.popoverOpen) return detail::stepBetween(before, state);
    state.popoverOpen = false;
    Step step = detail::stepBetween(before, state);
    step.reread = true;
    return step;
}

// A panel went away or was hidden (C3: its pill saw a hide or a nil window; or its controller's dealloc). For the pill's
// panel: the pill hides, the popover closes if open, and the line is read and the rule applied again, a hop later. Any
// other panel changes nothing here.
inline Step afterPanelGone(HostState &state, PanelId panel) {
    const HostState before = state;
    if (panel == kNoPanel || panel != state.pillPanel) return detail::stepBetween(before, state);
    const bool wasOpen = state.popoverOpen;
    state.pillPanel = kNoPanel;
    state.popoverOpen = false;
    Step step = detail::stepBetween(before, state);
    step.closePopover = wasOpen;
    step.reread = true;
    return step;
}

// --- Popover rows (D10) ---

inline constexpr const char *stateWord(State state) {
    switch (state) {
        case State::Queued: return "Queued";
        case State::Running: return "Running";
        case State::Succeeded: return "Done";
        case State::Failed: return "Failed";
    }
    return "Running";
}

inline constexpr Icon stateGlyph(State state) {
    switch (state) {
        case State::Queued: return Icon::CircleOpen;
        case State::Running: return Icon::CircleLeftHalf;
        case State::Succeeded: return Icon::Check;
        case State::Failed: return Icon::Cross;
    }
    return Icon::CircleLeftHalf;
}

// A duration, floored to whole seconds: m:ss under an hour, h:mm:ss from there. Empty for a negative one.
inline std::string durationText(int64_t ms) {
    if (ms < 0) return {};
    const long long seconds = ms / 1000;
    char text[32];
    if (seconds < 3600) {
        std::snprintf(text, sizeof text, "%lld:%02lld", seconds / 60, seconds % 60);
    } else {
        std::snprintf(text, sizeof text, "%lld:%02lld:%02lld", seconds / 3600, (seconds / 60) % 60, seconds % 60);
    }
    return text;
}

struct ItemText {
    const char *stateWord = "";          // "Queued", "Running", "Done" or "Failed"
    const char *timeLabel = "";          // before the clock time: "Started" while running, the state word once ended
    std::optional<int64_t> clockMs;      // the epoch ms the popover shows as a clock time; none for a missing time
    std::string duration;                // once ended, ended less started (durationText); empty when either is
                                         // missing or ended comes before started
    std::string progress;                // "done/total" when total > 0
    Icon glyph = Icon::CircleLeftHalf;   // the state's (stateGlyph)

    bool operator==(const ItemText &) const = default;
};

// What a row says, apart from its title and detail. Times are absolute, so a row needs no timer (D10): the start while
// running, the end once ended, nothing while queued.
inline ItemText itemText(const Item &item) {
    ItemText text;
    text.stateWord = stateWord(item.state);
    text.glyph = stateGlyph(item.state);
    const bool hasStart = item.startedMs > 0, hasEnd = item.endedMs > 0;
    if (item.state == State::Running && hasStart) {
        text.timeLabel = "Started";
        text.clockMs = item.startedMs;
    } else if (stateEnded(item.state) && hasEnd) {
        text.timeLabel = text.stateWord;
        text.clockMs = item.endedMs;
        if (hasStart && item.endedMs >= item.startedMs) text.duration = durationText(item.endedMs - item.startedMs);
    }
    if (item.total > 0) text.progress = std::to_string(item.done) + "/" + std::to_string(item.total);
    return text;
}

// A row's time line, with clock the popover's formatting of clockMs: "Started 14:03", "Done 14:05 · 2:10"; the state
// word alone with no clock time.
inline std::string timeLine(const ItemText &text, std::string_view clock) {
    if (!text.clockMs) return text.stateWord;
    std::string line = std::string(text.timeLabel) + " " + std::string(clock);
    if (!text.duration.empty()) line += " · " + text.duration;
    return line;
}

inline constexpr size_t kMaxItemRows = 100;

// The popover's rows for count items: one for each of the first `items`, then, when more > 0, one reading "and <more>
// more" (moreRowText) as the last of at most 100.
struct ItemRows {
    size_t items = 0;
    size_t more = 0;

    bool operator==(const ItemRows &) const = default;
};

inline ItemRows itemRows(size_t count) {
    if (count <= kMaxItemRows) return {count, 0};
    return {kMaxItemRows - 1, count - (kMaxItemRows - 1)};
}

inline std::string moreRowText(size_t more) {
    return "and " + std::to_string(more) + " more";
}

}  // namespace status
JL_COMPONENT_END
