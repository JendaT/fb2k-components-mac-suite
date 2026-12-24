//
//  jl_playlist_kinds.h
//  JL components, shared
//
//  The playlist kinds contract (the display-profiles design, docs/design/2026-12-18-display-profiles-and-file-info.md,
//  A.6): one configStore string key, kKindsKey, that marks playlists with a kind, so a component can treat a playlist
//  another component owns in its own way. SimPlaylist reads it (a playlist marked linked:* shows in the Linked display
//  style); plorg writes the linked family (linked:traktor, later linked:tidal). Pure C++20: no foobar2000 SDK, no
//  Foundation, no Objective-C, so it compiles anywhere. SimPlaylist's Tests/PlaylistKindsTests.cpp tests it.
//
//  Why a key and not a playlist property: the SDK has no callback for a property change, and a duplicated playlist
//  copies its properties, so the copy would claim the kind too. A GUID list in one key has neither problem.
//
//  The key's text (unprefixed, as the jl.browsing.* keys are):
//    One line per mark: "<playlist GUID> <kind>\n". A missing or empty key is no marks; a writer clears the key by
//    writing "" (configStore's delete idiom).
//    GUID   8-4-4-4-12 hex digits, no braces, nothing around them. Written upper case (pfc::print_guid's form); read in
//           either case and given out upper case.
//    kind   "family:detail": exactly one colon, each side one or more of a-z, 0-9, '-' and '_'. Defined kinds:
//           linked:traktor, linked:tidal, radio:tidal.
//    Exactly one space between the two, nothing before the GUID or after the kind.
//
//  How parse reads:
//    - Lines end in "\n"; one "\r" before it is taken off (CRLF), and the last line needs no "\n".
//    - At most kMaxLines lines are looked at, every line counted (comments, blank and malformed lines too); the rest of
//      the text is ignored.
//    - A line that starts with '#' is a comment. A line that isn't exactly a GUID, one space and a kind is malformed.
//      Both are dropped, and so is a blank line. A kind with no colon, an empty side, a second colon, an upper case
//      letter or any other character is malformed: kinds are compared byte for byte, so one kind has one spelling,
//      and a writer's replaceFamily never folds another writer's line into its own.
//    - Marks that are the same once the GUID is upper case collapse into one. The result is sorted by GUID, then kind.
//    - One GUID may carry several kinds, of several families or of one.
//    - Every well-formed kind is kept, whatever its family. A reader ignores the families it doesn't know and counts an
//      unknown detail in a known family as that family (family()); a writer keeps the other families' marks.
//
//  How a writer writes: each family has one writer (plorg for linked, SimPlaylist for radio). It builds its whole set and writes
//  replaceFamily(current text, its family, its set), and only when that differs from the current text. The result is
//  format's: the other families' marks kept, the family's replaced, comments and malformed lines not carried over. For
//  text that is already format's, the same set gives the same text, so a writer whose set didn't change writes nothing.
//
//  The change signal: configStore's notify. An in-process set and delete fire it on the main thread, never inside the
//  write call (SimPlaylist's A0, 2026-12-18), so there is no notification of the contract's own.
//
//  Header hygiene (D218), because every component that adopts the contract compiles its own copy into its own bundle:
//  - The body sits in "#pragma GCC visibility push(hidden)" and in namespace jl_kinds::v1 (inline). A component's
//    bundle exports no jl_kinds symbol (gate: nm -gU -C on the binary), so the dynamic loader can't coalesce two
//    components' inline functions into one, which would mix versions. SimPlaylist's run_tests.sh suite shared_versions
//    (Scripts/check_shared_versions.sh) loads two builds of this header with different versions into one process and
//    checks each keeps its own.
//  - No mutable inline variable and no static member.
//  - A change that alters behaviour bumps kPlaylistKindsVersion; one that changes a layout or a signature also bumps
//    the inline namespace (v1 -> v2). A change to what the key means takes a new key name instead.
//
//  Threads: none of its own. Everything here can run on any thread.
//

#pragma once

#include <algorithm>
#include <cstddef>
#include <string>
#include <string_view>
#include <tuple>
#include <utility>
#include <vector>

#pragma GCC visibility push(hidden)

namespace jl_kinds {
inline namespace v1 {

// ---------------------------------------------------------------------------------------------------------------------
// Key, version and limits

inline constexpr const char *kKindsKey = "jl.playlist.kinds";  // configStore string: the marks, one per line

// The defined family and kinds, so a writer and a reader spell them alike.
inline constexpr const char *kLinkedFamily = "linked";              // a playlist linked to another library
inline constexpr const char *kKindLinkedTraktor = "linked:traktor";  // ... to a Traktor playlist (plorg)
inline constexpr const char *kKindLinkedTidal = "linked:tidal";      // ... to a TIDAL playlist (plorg, later)

inline constexpr const char *kRadioFamily = "radio";                // a radio saved from the Browser
inline constexpr const char *kKindRadioTidal = "radio:tidal";        // ... of a TIDAL track (SimPlaylist)

inline constexpr int kPlaylistKindsVersion = 1;

// Lines parse looks at; the rest of the text is ignored.
inline constexpr size_t kMaxLines = 10000;

// "jl.playlist.kinds (kinds 1)". Readers and writers log it once at start.
inline std::string versionName() {
    return std::string(kKindsKey) + " (kinds " + std::to_string(kPlaylistKindsVersion) + ")";
}

// One line of the key: a playlist's GUID (8-4-4-4-12) and one of its kinds (family:detail).
struct Mark {
    std::string guid;
    std::string kind;

    bool operator==(const Mark &) const = default;
};

// ---------------------------------------------------------------------------------------------------------------------
// Helpers

namespace detail {

inline constexpr size_t kGuidLength = 36;

inline bool isHex(char c) {
    return (c >= '0' && c <= '9') || (c >= 'a' && c <= 'f') || (c >= 'A' && c <= 'F');
}

// The GUID upper case, or false when text isn't exactly 8-4-4-4-12 hex digits.
inline bool upperGuid(std::string_view text, std::string &out) {
    if (text.size() != kGuidLength) return false;
    std::string guid(text);
    for (size_t i = 0; i < guid.size(); i++) {
        const char c = guid[i];
        if (i == 8 || i == 13 || i == 18 || i == 23) {
            if (c != '-') return false;
        } else if (!isHex(c)) {
            return false;
        } else if (c >= 'a' && c <= 'f') {
            guid[i] = (char)(c - 'a' + 'A');
        }
    }
    out = std::move(guid);
    return true;
}

inline bool isKindChar(char c) {
    return (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') || c == '-' || c == '_';
}

// family:detail, exactly one colon, each side one or more of a-z, 0-9, '-' and '_'.
inline bool validKind(std::string_view kind) {
    const size_t colon = kind.find(':');
    if (colon == std::string_view::npos || colon == 0 || colon + 1 == kind.size()) return false;
    for (size_t i = 0; i < kind.size(); i++) {
        if (i != colon && !isKindChar(kind[i])) return false;
    }
    return true;
}

// The part before the first colon; empty when there is none.
inline std::string_view familyOf(std::string_view kind) {
    const size_t colon = kind.find(':');
    return colon == std::string_view::npos ? std::string_view() : kind.substr(0, colon);
}

// A mark as it is stored (its GUID upper case), or false when it isn't well-formed.
inline bool normalized(const Mark &mark, Mark &out) {
    if (!validKind(mark.kind)) return false;
    std::string guid;
    if (!upperGuid(mark.guid, guid)) return false;
    out.guid = std::move(guid);
    out.kind = mark.kind;
    return true;
}

// One line, its "\r\n" or "\n" taken off.
inline bool parseLine(std::string_view line, Mark &out) {
    if (line.size() < kGuidLength + 2 || line.front() == '#' || line[kGuidLength] != ' ') return false;
    const std::string_view kind = line.substr(kGuidLength + 1);
    if (!validKind(kind)) return false;
    std::string guid;
    if (!upperGuid(line.substr(0, kGuidLength), guid)) return false;
    out.guid = std::move(guid);
    out.kind = std::string(kind);
    return true;
}

// Sorted by GUID, then kind, byte for byte; duplicates collapsed.
inline void sortUnique(std::vector<Mark> &marks) {
    std::sort(marks.begin(), marks.end(), [](const Mark &a, const Mark &b) {
        return std::tie(a.guid, a.kind) < std::tie(b.guid, b.kind);
    });
    marks.erase(std::unique(marks.begin(), marks.end()), marks.end());
}

}  // namespace detail

// ---------------------------------------------------------------------------------------------------------------------
// Reading and writing

// The marks in the key's text ("" for a missing key), by the rules at the top: well-formed lines only, GUIDs upper
// case, duplicates collapsed, sorted by GUID then kind, from the first kMaxLines lines.
inline std::vector<Mark> parse(std::string_view text) {
    std::vector<Mark> marks;
    size_t start = 0;
    size_t lines = 0;
    while (start < text.size() && lines < kMaxLines) {
        size_t end = text.find('\n', start);
        if (end == std::string_view::npos) end = text.size();
        std::string_view line = text.substr(start, end - start);
        start = end + 1;
        lines++;
        if (!line.empty() && line.back() == '\r') line.remove_suffix(1);
        Mark mark;
        if (detail::parseLine(line, mark)) marks.push_back(std::move(mark));
    }
    detail::sortUnique(marks);
    return marks;
}

// The key's text for these marks: "<GUID> <kind>\n" each, GUIDs upper case, sorted by GUID then kind, duplicates
// collapsed; a mark that isn't well-formed is left out, so the text always parses back to what was written. No marks
// give "". No cap: a reader reads the first kMaxLines lines.
inline std::string format(const std::vector<Mark> &marks) {
    std::vector<Mark> kept;
    kept.reserve(marks.size());
    for (const Mark &mark : marks) {
        Mark stored;
        if (detail::normalized(mark, stored)) kept.push_back(std::move(stored));
    }
    detail::sortUnique(kept);
    std::string text;
    for (const Mark &mark : kept) {
        text += mark.guid;
        text += ' ';
        text += mark.kind;
        text += '\n';
    }
    return text;
}

// A kind's family: the part before the colon ("linked" for "linked:traktor"). Empty when the kind has no colon. It
// doesn't check the rest of the kind.
inline std::string family(std::string_view kind) {
    return std::string(detail::familyOf(kind));
}

// The writer's helper: the key's new text, with every mark of family in currentText replaced by those of mine. The
// other families' marks are kept. A mark of mine of another family, or one not well-formed, is left out. The result is
// format's (see the top), so it is currentText itself when currentText is format's and mine holds the family's marks
// already there. A family that isn't well-formed (empty, a colon, upper case) matches no mark: the result keeps every
// mark of currentText and none of mine.
inline std::string replaceFamily(std::string_view currentText, std::string_view family,
                                 const std::vector<Mark> &mine) {
    std::vector<Mark> marks;
    for (Mark &mark : parse(currentText)) {
        if (detail::familyOf(mark.kind) != family) marks.push_back(std::move(mark));
    }
    for (const Mark &mark : mine) {
        Mark stored;
        if (detail::normalized(mark, stored) && detail::familyOf(stored.kind) == family) {
            marks.push_back(std::move(stored));
        }
    }
    return format(marks);
}

}  // namespace v1
}  // namespace jl_kinds

#pragma GCC visibility pop
