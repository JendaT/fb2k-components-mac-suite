//
//  BrowserLinks.h
//  foo_simplaylist_mac
//
//  Go to the album, artist, year, genre or BPM (unified-search design S43, K6, S48): the rules with no view, SDK or host in
//  them.
//  - Which text links: a column's, by its id or its pattern (columnLink, patternLink); a cell's, by its key and drawn text
//    (cellLinks); a group header's, by what its tracks share (groupLink).
//  - Where a link leads: LocalGroups' key, which Local's container resolve takes, and the name shown (linkTarget), and
//    the track menu's item titles (goToTitle). A year's, genre's or BPM's (S48) from the track's tag (yearTarget,
//    genreTarget, bpmTarget), as TagValues.h reads it.
//  - When a click navigates: a plain single click starts a wait at its mouse-up (startsPending), due once the system's
//    double-click interval has passed (pendingDeadline, pendingDue); what cancels it (cancelsPending, modifierCancels,
//    scrollCancels, fireCancels).
//  - Which jl_search element runs it (pickElement).
//
//  Users: SimPlaylistView+Links.mm (the links and the wait), SimPlaylistController+Links.mm (the kinds, the targets, the
//  element, the menu items' titles) and SimPlaylistMenuSearch.h (pickElement). Event types and modifiers are AppKit's own
//  values; SimPlaylistView+Links.mm asserts that they are.
//
//  Header-only, no SDK and no Foundation. Tested by tests/BrowserLinksTests.cpp; compiled as plain C++ by
//  Scripts/check_sdk_free.sh.
//

#pragma once

#include "LocalGroups.h"
#include "SourceRelations.h"
#include "TagValues.h"
#include "common/Base.h"

#include <cstddef>
#include <cstdint>
#include <optional>
#include <string>
#include <string_view>
#include <utility>
#include <vector>

JL_COMPONENT_BEGIN(simplaylist)
namespace BrowserLinks {

enum class LinkKind { None, Album, Artist, Year, Genre, Bpm };

// The tag kinds' own (S48); none for the album and the artist, which go by LocalGroups' keys.
inline std::optional<TagValues::Kind> tagKind(LinkKind kind) {
    switch (kind) {
        case LinkKind::Year: return TagValues::Kind::Year;
        case LinkKind::Genre: return TagValues::Kind::Genre;
        case LinkKind::Bpm: return TagValues::Kind::Bpm;
        case LinkKind::None:
        case LinkKind::Album:
        case LinkKind::Artist: break;
    }
    return std::nullopt;
}

// --- Which text links ---

// A format's: exactly the album, the artist, the date or its year, the genre or the BPM, brackets or not, with white space
// around it left out. The last three in any case, as the built-in BPM column's own is %BPM%.
inline LinkKind patternLink(std::string_view pattern) {
    constexpr std::string_view kSpace = " \t\r\n";
    const size_t first = pattern.find_first_not_of(kSpace);
    if (first == std::string_view::npos) return LinkKind::None;
    pattern = pattern.substr(first, pattern.find_last_not_of(kSpace) - first + 1);
    if (pattern == "%artist%" || pattern == "[%artist%]") return LinkKind::Artist;
    if (pattern == "%album%" || pattern == "[%album%]") return LinkKind::Album;
    std::string lower(pattern);
    for (char &c : lower) {
        if (c >= 'A' && c <= 'Z') c = (char)(c + ('a' - 'A'));
    }
    if (lower.size() > 2 && lower.front() == '[' && lower.back() == ']') lower = lower.substr(1, lower.size() - 2);
    if (lower == "%date%" || lower == "$year(%date%)") return LinkKind::Year;
    if (lower == "%genre%") return LinkKind::Genre;
    return lower == "%bpm%" ? LinkKind::Bpm : LinkKind::None;
}

// A column's, List's or Rows': the built-in Artist, Album, Date, Genre and BPM, and a custom column by its pattern. No
// other links: not Album Artist, Artist/album, an SDK column, nor another built-in whose pattern the user changed to one
// of these.
inline LinkKind columnLink(std::string_view id, std::string_view pattern) {
    constexpr std::string_view kCustom = "custom.";
    if (id == "builtin.artist") return LinkKind::Artist;
    if (id == "builtin.album") return LinkKind::Album;
    if (id == "builtin.date") return LinkKind::Year;
    if (id == "builtin.genre") return LinkKind::Genre;
    if (id == "builtin.bpm") return LinkKind::Bpm;
    return id.substr(0, kCustom.size()) == kCustom ? patternLink(pattern) : LinkKind::None;
}

// Whether a cell or line of such a column is a link: its track has the key, and what it draws is a name. "?" is what
// foobar2000 formats a missing field as.
inline bool cellLinks(std::string_view key, std::string_view drawnText) {
    return !key.empty() && !drawnText.empty() && drawnText != "?";
}

// The most tracks of a group read for its header's link: 200 formats take about 0.5 ms warm and 11 ms cold on main (S43).
inline constexpr size_t kGroupLinkMaxTracks = 200;

// A group header's: the album when every track has the first one's album key, else the artist when every track has its
// artist key, else none. fields: the group's tracks'; a group past the limit has no link, whatever it was given.
inline LinkKind groupLink(const std::vector<LocalGroups::Fields> &fields) {
    if (fields.empty() || fields.size() > kGroupLinkMaxTracks) return LinkKind::None;
    const std::string album = LocalGroups::albumKey(fields.front());
    const std::string &artist = LocalGroups::artistKey(fields.front());
    bool sameAlbum = !album.empty();
    bool sameArtist = !artist.empty();
    for (const LocalGroups::Fields &track : fields) {
        sameAlbum = sameAlbum && LocalGroups::albumKey(track) == album;
        sameArtist = sameArtist && LocalGroups::artistKey(track) == artist;
    }
    if (sameAlbum) return LinkKind::Album;
    return sameArtist ? LinkKind::Artist : LinkKind::None;
}

// --- Where a link leads ---

struct LinkTarget {
    std::string key;    // LocalGroups' albumKey or artistKey, or TagValues::Ref's (S48); empty when the track has none, and
                        // then there is no link
    std::string label;  // %album% or %artist%, or "2001", the genre or "128 BPM": the Browser's band and the menu item
};

inline LinkTarget linkTarget(LinkKind kind, const LocalGroups::Fields &track) {
    LinkTarget out;
    if (kind == LinkKind::Album) {
        out.key = LocalGroups::albumKey(track);
        if (!out.key.empty()) out.label = track.album;
    } else if (kind == LinkKind::Artist) {
        out.key = LocalGroups::artistKey(track);
        out.label = out.key;
    }
    return out;
}

// A tag's (S48): empty for a date with no year and a BPM that is no number.
inline LinkTarget yearTarget(std::string_view date) {
    const uint16_t year = TagValues::yearOf(date);
    if (year == 0) return {};
    return {std::to_string(year), std::to_string(year)};
}

inline LinkTarget bpmTarget(std::string_view bpm) {
    const uint16_t whole = TagValues::bpmOf(bpm);
    if (whole == 0) return {};
    return {std::to_string(whole), std::to_string(whole) + " BPM"};
}

// key: SearchFold.h's tagKey of the value, which the caller makes. The label is the value as this track spells it.
inline LinkTarget genreTarget(std::string_view value, std::string key) {
    if (key.empty()) return {};
    return {std::move(key), TagValues::trimmed(value)};
}

inline constexpr size_t kTitleMaxCodePoints = 50;

// The text's first limit code points, with an ellipsis when that cuts it. A cut never lands inside a UTF-8 sequence: a
// continuation byte belongs to the byte before it. Bytes that aren't UTF-8 go through as they are.
inline std::string cutText(std::string_view text, size_t limit) {
    size_t points = 0;
    for (size_t i = 0; i < text.size(); i++) {
        if (((unsigned char)text[i] & 0xC0) == 0x80) continue;
        if (points++ == limit) return std::string(text.substr(0, i)) + "\xE2\x80\xA6";
    }
    return std::string(text);
}

// The track menu's item: Go to Album "X" or Go to Artist "Y"; in its Go to submenu (S48) Year 2001, Genre "Z" or 128 BPM.
// Empty for no kind or no label: the item is left out.
inline std::string goToTitle(LinkKind kind, std::string_view label) {
    if (label.empty()) return {};
    const std::string cut = cutText(label, kTitleMaxCodePoints);
    switch (kind) {
        case LinkKind::None: break;
        case LinkKind::Album: return "Go to Album \"" + cut + "\"";
        case LinkKind::Artist: return "Go to Artist \"" + cut + "\"";
        case LinkKind::Year: return "Year " + cut;
        case LinkKind::Genre: return "Genre \"" + cut + "\"";
        case LinkKind::Bpm: return cut;
    }
    return {};
}

// What a click on a link of that kind asks the track's own source for first (S51); none for a tag's, which are Local's.
inline std::optional<SourceRelations::Relation> linkRelation(LinkKind kind) {
    if (kind == LinkKind::Album) return SourceRelations::Relation::Album;
    if (kind == LinkKind::Artist) return SourceRelations::Relation::Artist;
    return std::nullopt;
}

// The track menu's item for the same album or artist at that source (S51), under Local's: Go to Album "X" on TIDAL. Empty
// where Local's is, and for a source with no name.
inline std::string sourceGoToTitle(LinkKind kind, std::string_view label, std::string_view provider) {
    const std::string title = goToTitle(kind, label);
    return title.empty() || provider.empty() ? std::string() : title + " on " + std::string(provider);
}

// --- When a click navigates ---

// NSEventModifierFlags' values.
inline constexpr uint64_t kShift = 1ull << 17, kControl = 1ull << 18, kOption = 1ull << 19, kCommand = 1ull << 20;

// NSEventType's values.
inline constexpr uint64_t kLeftMouseDown = 1, kRightMouseDown = 3, kKeyDown = 10, kFlagsChanged = 12,
                          kOtherMouseDown = 25;

// A link in a panel: the track it goes from, a header's its group's first, and which text of the row it is.
inline constexpr int kHeaderPlace = -2;      // a group header's heading
inline constexpr int kArtistLinePlace = -3;  // the Rows style's artist line
inline constexpr int kTitleLinePlace = -4;   // and its title's, never a link: tag editing's (S47)
struct Link {
    LinkKind kind = LinkKind::None;
    int64_t index = -1;  // the playlist index
    int place = -1;      // a shown column's number, or one of the two above
    std::string value;   // a genre's (S48), as the tag has it: a cell can hold several; empty for the other kinds
    explicit operator bool() const { return kind != LinkKind::None; }
    friend bool operator==(const Link &a, const Link &b) {
        return a.kind == b.kind && a.index == b.index && a.place == b.place && a.value == b.value;
    }
    friend bool operator!=(const Link &a, const Link &b) { return !(a == b); }
};

// Command, Shift, Option or Control down. Caps Lock and fn don't count.
inline bool modifierCancels(uint64_t modifiers) { return (modifiers & (kShift | kControl | kOption | kCommand)) != 0; }

// Whether a mouse-up starts the wait: a plain single click, released over the link it pressed.
inline bool startsPending(const Link &pressed, const Link &released, bool dragged, uint64_t modifiers, int64_t clickCount) {
    return pressed && pressed == released && !dragged && !modifierCancels(modifiers) && clickCount == 1;
}

// Whether a press and its release are one click, whatever it then does: on no link at all, or on the same one. From a link
// to another, or to a text beside it, is neither a way to open nor to edit (S48: two genres are in one cell).
inline bool sameLink(const Link &pressed, const Link &released) { return pressed == released || (!pressed && !released); }

// Seconds on the events' uptime clock, from the mouse-up: so the wait outlasts any press the system counts as a
// double-click's second.
inline double pendingDeadline(double upAt, double doubleClickInterval) { return upAt + doubleClickInterval; }
inline bool pendingDue(double deadline, double now) { return now >= deadline; }

// Any button's press, or a key's.
inline bool isPressOrKey(uint64_t eventType) {
    return eventType == kLeftMouseDown || eventType == kRightMouseDown || eventType == kOtherMouseDown ||
           eventType == kKeyDown;
}

// Whether an event in the wait cancels it, wherever in the app it goes: a press, a key, or one of the four modifiers
// going down.
inline bool cancelsPending(uint64_t eventType, uint64_t modifiers) {
    return isPressOrKey(eventType) || (eventType == kFlagsChanged && modifierCancels(modifiers));
}

// travelled: the points scrolled since the mouse-up. Less than a drag's threshold is a finger resting on the trackpad.
inline bool scrollCancels(double travelled, double dragThreshold) { return travelled > dragThreshold; }

// As the wait ends: a button down, or a press or key waiting in the queue, would have cancelled it on arrival.
inline bool fireCancels(bool buttonsDown, bool pressOrKeyQueued) { return buttonsDown || pressOrKeyQueued; }

// --- Which element runs it ---

// What the clicked panel gives the element: where to, and the track it comes from.
struct Navigation {
    LinkKind kind = LinkKind::None;
    LinkTarget target;
    std::optional<TagValues::Ref> tag;  // a year, genre or BPM (S48): what Local finds it by, with target's key
    std::string location;
    uint32_t subsong = 0;
    // Another source's than Local (S50): its provider's GUID text, and what of that track's. tag is then not read, and kind
    // and target's key only where a link goes on to Local, its source out of reach (S51); no key, and it doesn't.
    std::string provider;
    SourceRelations::Relation relation = SourceRelations::Relation::Radio;
    bool fromBrowserPanel = false;  // the panel shows the Browser: it keeps the focus, and is the one on screen
};

// A registered jl_search element, as the clicked panel sees it.
struct ElementPlace {
    bool reachable = false;         // its Browser is on screen, or the shell can bring it up; otherwise never picked
    bool embedsPanel = false;       // the clicked panel is its embedded Browser
    bool holdsShow = false;         // the Browser holds its Show, so Back returns to its results
    bool inPanelWindow = false;     // in the clicked panel's window
    bool visible = false;           // the user can see it
};

// Its place in the list (S43): the one embedding the panel, the one whose Show the Browser holds, the first seen in the
// panel's window, the first in that window, the first. From a panel that doesn't show the Browser the window's two come
// before the holder, so a click doesn't act in another window when its own has an element. None: no links and no items.
inline std::optional<size_t> pickElement(const std::vector<ElementPlace> &elements, bool panelShowsBrowser) {
    const auto first = [&](auto &&test) -> std::optional<size_t> {
        for (size_t i = 0; i < elements.size(); i++) {
            if (elements[i].reachable && test(elements[i])) return i;
        }
        return std::nullopt;
    };
    const auto embeds = [](const ElementPlace &e) { return e.embedsPanel; };
    const auto holds = [](const ElementPlace &e) { return e.holdsShow; };
    const auto seen = [](const ElementPlace &e) { return e.inPanelWindow && e.visible; };
    const auto inWindow = [](const ElementPlace &e) { return e.inPanelWindow; };
    if (const auto at = first(embeds)) return at;
    if (panelShowsBrowser) {
        if (const auto at = first(holds)) return at;
    }
    if (const auto at = first(seen)) return at;
    if (const auto at = first(inWindow)) return at;
    if (const auto at = first(holds)) return at;
    return first([](const ElementPlace &) { return true; });
}

}  // namespace BrowserLinks
JL_COMPONENT_END
