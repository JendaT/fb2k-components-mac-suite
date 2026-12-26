//
//  TagEditRules.h
//  foo_simplaylist_mac
//
//  In-place tag editing in List and Rows (S47): the rules with no view, SDK or host in them. docs/TAG_EDITING.md has the
//  whole path of an edit.
//  - Which tag a column shows (columnField, plainField), none for a calculated one, and under which name a file has it
//    (heldTag): the musical key has two.
//  - What a click on a text does (clickAction) and which mouse-up starts the wait for it (startsWait).
//  - What the field starts with (startText), what a typed text changes (changeOf) and whether the file still holds what the
//    field started from (filterStep).
//
//  The tag as stored is the only value here. What foobar2000 formats for a cell can be a fallback, such as a file name for
//  a missing title, or padded, such as 03 for 3, and must never be saved.
//
//  Users: ColumnDefinition.mm (the Key column's pattern), TagEditSession.h (the columns and the click), the panel's controller (the start and the change)
//  and fb2k/TagWriter.cpp (the filter).
//
//  Header-only, no SDK and no Foundation. Tested by tests/TagEditRulesTests.cpp; compiled as plain C++ by
//  Scripts/check_sdk_free.sh.
//

#pragma once

#include "BrowserLinks.h"
#include "common/Base.h"

#include <algorithm>
#include <cstddef>
#include <cstdint>
#include <optional>
#include <string>
#include <string_view>
#include <utility>
#include <vector>

JL_COMPONENT_BEGIN(simplaylist)
namespace TagEdit {

// --- Text ---

inline constexpr std::string_view kSpace = " \t\r\n";

inline std::string_view trimmed(std::string_view text) {
    const size_t first = text.find_first_not_of(kSpace);
    if (first == std::string_view::npos) return {};
    return text.substr(first, text.find_last_not_of(kSpace) - first + 1);
}

// ASCII letters only: a field's name.
inline std::string lowered(std::string_view text) {
    std::string out(text);
    for (char &c : out) {
        if (c >= 'A' && c <= 'Z') c = (char)(c - 'A' + 'a');
    }
    return out;
}

inline std::string raised(std::string_view text) {
    std::string out(text);
    for (char &c : out) {
        if (c >= 'a' && c <= 'z') c = (char)(c - 'a' + 'A');
    }
    return out;
}

// The bytes of the control character at i, a line break included: C0, DEL, C1 (U+0080 to U+009F) and Unicode's line and
// paragraph separators. 0 for any other character.
inline size_t controlLength(std::string_view text, size_t i) {
    const auto at = [&](size_t k) { return k < text.size() ? (unsigned char)text[k] : 0u; };
    if (at(i) < 0x20 || at(i) == 0x7F) return 1;
    if (at(i) == 0xC2 && at(i + 1) >= 0x80 && at(i + 1) <= 0x9F) return 2;
    if (at(i) == 0xE2 && at(i + 1) == 0x80 && (at(i + 2) == 0xA8 || at(i + 2) == 0xA9)) return 3;
    return 0;
}

inline bool hasControl(std::string_view text) {
    for (size_t i = 0; i < text.size(); i++) {
        if (controlLength(text, i)) return true;
    }
    return false;
}

// A pasted line break or tab becomes a space: the field has one line, and no tag gets a character the user can't see.
inline std::string withoutControls(std::string_view text) {
    std::string out;
    out.reserve(text.size());
    for (size_t i = 0; i < text.size();) {
        const size_t control = controlLength(text, i);
        if (control) {
            out += ' ';
            i += control;
        } else {
            out += text[i++];
        }
    }
    return out;
}

// --- Which tag a column shows ---

struct Field {
    std::string tag;     // the tag's own name, in upper case
    std::string shown;   // the name the pattern has, in lower case
    bool known = false;  // one of kKnownFields: no check on the track is needed
    std::string other;   // another name the same tag can have in a file, in upper case; empty for all but the Key column
};

// The built-in Key column. foobar2000 calls an ID3 tag's TKEY INITIAL KEY, and FLAC and M4A files have INITIALKEY.
inline constexpr char kKeyPattern[] = "$if2(%INITIAL KEY%,%INITIALKEY%)";

// The name in "%x%" or "[%x%]", white space around it left out. None for anything else.
inline std::optional<std::string> plainField(std::string_view pattern) {
    pattern = trimmed(pattern);
    if (pattern.size() >= 2 && pattern.front() == '[' && pattern.back() == ']') pattern = pattern.substr(1, pattern.size() - 2);
    if (pattern.size() < 3 || pattern.front() != '%' || pattern.back() != '%') return std::nullopt;
    const std::string_view name = pattern.substr(1, pattern.size() - 2);
    // %<artist>% is a field of several values split into items. = can't be in a Vorbis comment's name.
    if (name.find_first_of("%<>|=[]") != std::string_view::npos || trimmed(name) != name || hasControl(name)) return std::nullopt;
    return std::string(name);
}

// The names foobar2000 reads from a tag. To prove (docs/TAG_EDITING.md): the tag's name for each.
struct NamePair {
    std::string_view name;
    std::string_view means;
};
inline constexpr NamePair kKnownFields[] = {
    {"artist", "ARTIST"},
    {"album", "ALBUM"},
    {"title", "TITLE"},
    {"date", "DATE"},
    {"tracknumber", "TRACKNUMBER"},
    {"track number", "TRACKNUMBER"},
    {"album artist", "ALBUM ARTIST"},
    {"bpm", "BPM"},
    {"initial key", "INITIAL KEY"},
    {"initialkey", "INITIALKEY"},
    // Usual tags no component computes: one of these can be added to a file without it, which another name can't.
    {"genre", "GENRE"},
    {"comment", "COMMENT"},
    {"composer", "COMPOSER"},
    {"publisher", "PUBLISHER"},
    {"label", "LABEL"},
    {"remixer", "REMIXER"},
    {"mood", "MOOD"},
};

// The names that are never a tag to edit: technical, path, playlist, playback and playback statistics fields, and the one
// calculated from two tags.
inline bool neverEditable(std::string_view shown) {
    constexpr std::string_view kNever[] = {
        "track artist", "length", "length_seconds", "length_ex", "length_samples", "codec", "codec_profile", "bitrate",
        "samplerate", "channels", "filename", "filename_ext", "filesize", "filesize_natural", "path", "directoryname",
        "last_modified", "subsong", "list_index", "list_total", "queue_index", "queue_indexes", "queue_total", "isplaying",
        "ispaused", "playback_time", "playback_time_remaining", "rating", "play_count", "first_played", "last_played",
        "added",
    };
    constexpr std::string_view kReplayGain = "replaygain_";
    if (shown.empty() || shown.front() == '_' || shown.substr(0, kReplayGain.size()) == kReplayGain) return true;
    for (const std::string_view name : kNever) {
        if (shown == name) return true;
    }
    return false;
}

// The tag a column shows and nothing else, by its id and its pattern. A built-in column only while it has its own pattern;
// no other built-in, component or unclaimed column. Only the Key column goes by both of the key's names: a custom one shows
// the name in its pattern, and writes that one.
inline std::optional<Field> columnField(std::string_view id, std::string_view pattern) {
    constexpr std::string_view kBuiltin = "builtin.", kCustom = "custom.";
    if (id == "builtin.key") {
        if (trimmed(pattern) != kKeyPattern) return std::nullopt;
        return Field{"INITIAL KEY", "initial key", true, "INITIALKEY"};
    }
    const std::optional<std::string> name = plainField(pattern);
    if (!name) return std::nullopt;
    const std::string shown = lowered(*name);
    const NamePair *known = nullptr;
    for (const NamePair &field : kKnownFields) {
        if (shown == field.name) known = &field;
    }
    if (id.substr(0, kBuiltin.size()) == kBuiltin) {
        constexpr NamePair kColumns[] = {{"tracknumber", "tracknumber"}, {"artist", "artist"}, {"album", "album"},
                                         {"title", "title"},             {"date", "date"},     {"genre", "genre"},
                                         {"bpm", "bpm"}};
        for (const NamePair &column : kColumns) {
            if (id.substr(kBuiltin.size()) == column.name && shown == column.means) {
                return Field{std::string(known->means), shown, true, {}};
            }
        }
        return std::nullopt;
    }
    if (id.substr(0, kCustom.size()) != kCustom || neverEditable(shown)) return std::nullopt;
    if (known) return Field{std::string(known->means), shown, true, {}};
    return Field{raised(shown), shown, false, {}};
}

// Whether a file of that path has its tags in ID3, going by its extension: which name a key added to it gets.
inline bool isID3File(std::string_view path) {
    const size_t dot = path.rfind('.');
    if (dot == std::string_view::npos) return false;
    const std::string extension = lowered(path.substr(dot + 1));
    return extension == "mp3" || extension == "aif" || extension == "aiff" || extension == "wav";
}

// The tag a column shows as one file has it.
struct HeldTag {
    std::string name;                 // what an edit writes
    std::vector<std::string> values;  // none when the file has neither name
    std::string twin;                 // the other name, when it has the same values: an edit writes both
};

// By the values under the field's two names. The first name when the file has it, as the Key column shows that one. A
// second name with other values is left alone: which of the two is right isn't known here.
inline HeldTag heldTag(const Field &field, const std::vector<std::string> &ofTag, const std::vector<std::string> &ofOther,
                       bool id3) {
    if (field.other.empty()) return {field.tag, ofTag, {}};
    if (!ofTag.empty()) return {field.tag, ofTag, ofOther == ofTag ? field.other : std::string()};
    if (!ofOther.empty() || !id3) return {field.other, ofOther, {}};
    return {field.tag, {}, {}};
}

// The field's name for the user: in the message about a file that changed and in the field's accessibility label.
inline std::string displayName(const Field &field) {
    constexpr NamePair kNames[] = {{"ARTIST", "Artist"},  {"ALBUM", "Album"}, {"TITLE", "Title"},
                                   {"DATE", "Date"},      {"GENRE", "Genre"}, {"BPM", "BPM"},
                                   {"TRACKNUMBER", "Track number"},
                                   {"INITIALKEY", "Key"}, {"INITIAL KEY", "Key"},
                                   {"ALBUM ARTIST", "Album artist"}};
    for (const NamePair &name : kNames) {
        if (field.tag == name.name) return std::string(name.means);
    }
    return field.tag;
}

// --- The click ---

enum class ClickAction { None, OpenLink, Edit };

// The link_click setting's two values (SimPlaylistSettings.h, acceptedLinkClick).
enum class LinkClick : int { Open = 0, Edit = 1 };

// A live link opens by the setting, and Option does the other. Any other text is edited, Option or not, when its row was
// the only one selected before the press.
inline ClickAction clickAction(bool liveLink, bool editableText, bool wasOnlySelected, bool option, LinkClick setting) {
    if (liveLink && (setting == LinkClick::Open) != option) return ClickAction::OpenLink;
    return editableText && wasOnlySelected ? ClickAction::Edit : ClickAction::None;
}

// Whether a mouse-up starts the wait: a single click with no drag, released on the text it pressed, with no Command, Shift
// or Control, and Option the same at both ends.
inline bool startsWait(uint64_t downModifiers, uint64_t upModifiers, bool dragged, int64_t clickCount, bool samePlace) {
    constexpr uint64_t kOthers = BrowserLinks::kCommand | BrowserLinks::kShift | BrowserLinks::kControl;
    if (((downModifiers | upModifiers) & kOthers) || ((downModifiers ^ upModifiers) & BrowserLinks::kOption)) return false;
    return !dragged && clickCount == 1 && samePlace;
}

// --- The text ---

inline constexpr std::string_view kJoin = "; ";

inline std::string joined(const std::vector<std::string> &values, std::string_view separator) {
    std::string out;
    for (size_t i = 0; i < values.size(); i++) {
        if (i) out += separator;
        out += values[i];
    }
    return out;
}

// At each ;, trimmed, empty ones left out.
inline std::vector<std::string> split(std::string_view text) {
    std::vector<std::string> out;
    for (size_t from = 0; from <= text.size();) {
        const size_t to = std::min(text.find(';', from), text.size());
        const std::string_view value = trimmed(text.substr(from, to - from));
        if (!value.empty()) out.emplace_back(value);
        from = to + 1;
    }
    return out;
}

struct Start {
    bool editable = false;
    std::string text;
};

// What the field starts with: the stored values, several joined with "; ". Not editable when an edit of one part would
// change another: several values that don't split back into themselves (a ; in one, an empty one, white space at an end),
// or a control character, which a field of one line would change.
inline Start startText(const std::vector<std::string> &rawValues) {
    for (const std::string &value : rawValues) {
        if (hasControl(value)) return {};
    }
    const std::string text = joined(rawValues, kJoin);
    if (rawValues.size() > 1 && split(text) != rawValues) return {};
    return {true, text};
}

// Whether leaving the field, by a click elsewhere or another way that isn't Return, saves this text. One with no value in it
// doesn't: a stray key over the selected text and a click away would remove the tag. Return removes it.
inline bool leavingSaves(std::string_view text) {
    return !split(withoutControls(text)).empty();
}

enum class Refusal { None, TrackTotal };

struct Change {
    bool write = false;
    std::vector<std::string> values;  // empty: the field is removed
    Refusal refusal = Refusal::None;
};

// 4/12, or 4/ with no total yet.
inline bool isNumberOfTotal(std::string_view text) {
    text = trimmed(text);
    const size_t slash = text.find('/');
    if (slash == std::string_view::npos) return false;
    const auto digits = [](std::string_view part) {
        return part.find_first_not_of("0123456789") == std::string_view::npos;
    };
    const std::string_view number = trimmed(text.substr(0, slash));
    return !number.empty() && digits(number) && digits(trimmed(text.substr(slash + 1)));
}

// What the typed text does to the field. The text the field started with writes nothing, whatever is in it. Several stored
// values are split at ; again; none or one becomes one value, semicolons included, but for a genre, where ; always parts two:
// a second genre is added that way, and one text with two in it is no genre.
inline Change changeOf(const Field &field, const std::vector<std::string> &rawValues, const std::string &startText,
                       const std::string &typed) {
    Change change;
    if (typed == startText) return change;
    const std::string clean = withoutControls(typed);
    const std::string_view text = trimmed(clean);
    std::vector<std::string> values;
    if (rawValues.size() > 1 || field.tag == "GENRE") {
        values = split(text);
    } else if (!text.empty()) {
        values.emplace_back(text);
    }
    if (values == rawValues) return change;
    // foobar2000 keeps the total in a field of its own, TOTALTRACKS.
    if (field.tag == "TRACKNUMBER") {
        bool rawHasTotal = false, typedHasTotal = false;
        for (const std::string &value : rawValues) rawHasTotal = rawHasTotal || isNumberOfTotal(value);
        for (const std::string &value : values) typedHasTotal = typedHasTotal || isNumberOfTotal(value);
        if (typedHasTotal && !rawHasTotal) {
            change.refusal = Refusal::TrackTotal;
            return change;
        }
    }
    change.write = true;
    change.values = std::move(values);
    return change;
}

// --- The file ---

enum class FilterStep { Write, AlreadyThere, ChangedElsewhere };

// What to do with the field as just read from the file: written only over the values the edit started from.
inline FilterStep filterStep(const std::vector<std::string> &inFile, const std::vector<std::string> &expected,
                             const std::vector<std::string> &wanted) {
    if (inFile == wanted) return FilterStep::AlreadyThere;
    return inFile == expected ? FilterStep::Write : FilterStep::ChangedElsewhere;
}

// What the user reads when nothing was written because the file has changed.
inline std::string changedElsewhereText(const std::string &fieldName, const std::vector<std::string> &inFile,
                                        const std::vector<std::string> &wanted) {
    const auto quoted = [](const std::vector<std::string> &values) {
        return "\xE2\x80\x9C" + joined(values, kJoin) + "\xE2\x80\x9D";
    };
    return "Not saved: " + (inFile.empty() ? "the file has no " + fieldName + " now."
                                           : "the file's " + fieldName + " is now " + quoted(inFile) + ".") +
           (wanted.empty() ? " You removed it." : " You typed " + quoted(wanted) + ".");
}

}  // namespace TagEdit
JL_COMPONENT_END
