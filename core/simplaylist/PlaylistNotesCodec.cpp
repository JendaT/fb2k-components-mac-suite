//
//  PlaylistNotesCodec.cpp
//  foo_simplaylist_mac
//
//  See PlaylistNotesCodec.h.
//

#include "PlaylistNotesCodec.h"

#include "HostText.h"
#include "common/Json.h"

#include <algorithm>
#include <climits>
#include <cmath>
#include <utility>

JL_COMPONENT_BEGIN(simplaylist)

namespace {

const int64_t kVersion = 1;
const double kMaxCount = 9007199254740992.0;  // 2^53, as the layout files'
const double kMaxSubsong = 4294967296.0;
// What no version of this wrote: ten times the limits, and ten bytes a character.
const size_t kMostNotes = 10 * kMaxNotes;
const size_t kMostTextBytes = 100 * kMaxNoteLength;

// A bool is no number here.
std::optional<uint64_t> wholeNumberBelow(const Json *value, double limit) {
    const std::optional<double> number = value ? value->asDouble() : std::nullopt;
    if (!number || !(*number >= 0 && *number < limit) || *number != std::floor(*number)) return std::nullopt;
    return (uint64_t)*number;
}

bool readString(const Json *value, std::string *out) {
    const std::string *words = value ? value->asString() : nullptr;
    std::optional<std::string> read = words ? readHostText(*words) : std::nullopt;
    if (read) *out = std::move(*read);
    return read.has_value();
}

// A missing one is false.
std::optional<bool> readFlag(const Json *value) {
    if (!value) return false;
    const std::optional<double> number = value->numberAsDouble();
    return number ? std::optional<bool>(*number != 0) : std::nullopt;
}

// A missing one stays as it is.
bool readSize(const Json *value, int *out) {
    if (!value) return true;
    const std::optional<uint64_t> number = wholeNumberBelow(value, INT_MAX);
    if (number) *out = (int)*number;
    return number.has_value();
}

// A missing key is a note at the start or the end; one of another form is damage.
bool readKey(const Json *value, std::optional<TrackKey> *out) {
    if (!value) return true;
    TrackKey key;
    const std::optional<uint64_t> subsong = wholeNumberBelow(value->find("s"), kMaxSubsong);
    if (!readString(value->find("p"), &key.path) || !subsong) return false;
    key.subsong = (uint32_t)*subsong;
    *out = std::move(key);
    return true;
}

void writeKey(Json &entry, const char *name, const std::optional<TrackKey> &key) {
    std::optional<std::string> path = key ? readHostText(key->path) : std::nullopt;
    if (!path) return;
    entry.set(name, Json::object({{"p", Json::string(std::move(*path))}, {"s", Json::integer(key->subsong)}}));
}

}  // namespace

// The bytes are those NSJSONSerialization gave with sorted keys, which wrote the first ones (tests/fixtures/notes-written.tsv).
std::optional<std::string> encodeNotes(const NoteList &list) {
    Json notes = Json::array();
    for (const Note &note : list.notes) {
        if (note.draft) continue;
        std::optional<std::string> words = readHostText(note.words);
        std::optional<std::string> style = readHostText(note.style);
        if (!words || !style) return std::nullopt;
        Json entry = Json::object();
        entry.set("text", Json::string(std::move(*words)));
        entry.set("style", Json::string(std::move(*style)));
        // In an emptied list the numbers say nothing, so the ones from before are kept.
        entry.set("at", Json::integer((int64_t)(list.count == 0 ? note.was : note.at)));
        writeKey(entry, "next", note.next);
        writeKey(entry, "prev", note.prev);
        if (note.lost) entry.set("lost", Json::boolean(true));
        if (note.underHeader) entry.set("under", Json::boolean(true));
        if (note.over) entry.set("over", Json::boolean(true));
        const NoteLook usual;
        if (note.look.lines != usual.lines) entry.set("lines", Json::integer(note.look.lines));
        if (note.look.width != usual.width) entry.set("width", Json::integer(note.look.width));
        if (note.look.collapsed) entry.set("collapsed", Json::boolean(true));
        notes.push(std::move(entry));
    }
    JsonWriteOptions options;
    options.keys = JsonWriteOptions::Keys::Bytes;
    options.escapeSlashes = false;
    return writeJson(Json::object({{"v", Json::integer(kVersion)},
                                   {"count", Json::integer((int64_t)list.count)},
                                   {"notes", std::move(notes)}}),
                     options);
}

std::optional<NoteList> decodeNotes(const std::string &bytes) {
    const std::optional<std::string> readable = readHostText(bytes);
    const Result<Json> read = parseJson(readable ? *readable : bytes);
    if (!read) return std::nullopt;
    const Json &root = read.value();
    const std::optional<uint64_t> count = wholeNumberBelow(root.find("count"), kMaxCount);
    if (wholeNumberBelow(root.find("v"), kMaxCount) != (uint64_t)kVersion || !count) return std::nullopt;
    const Json *stored = root.find("notes");
    const Json::Array *entries = stored ? stored->asArray() : nullptr;
    if (!entries || entries->size() > kMostNotes) return std::nullopt;

    NoteList list;
    list.count = (size_t)*count;
    for (const Json &entry : *entries) {
        Note note;
        if (!readString(entry.find("text"), &note.words) || !readString(entry.find("style"), &note.style)) return std::nullopt;
        if (note.words.size() > kMostTextBytes || note.style.size() > kMostTextBytes) return std::nullopt;
        const std::optional<uint64_t> at = wholeNumberBelow(entry.find("at"), kMaxCount);
        if (!at || !readKey(entry.find("next"), &note.next) || !readKey(entry.find("prev"), &note.prev)) return std::nullopt;
        const std::optional<bool> lost = readFlag(entry.find("lost")), under = readFlag(entry.find("under"));
        const std::optional<bool> over = readFlag(entry.find("over")), collapsed = readFlag(entry.find("collapsed"));
        if (!lost || !under || !over || !collapsed) return std::nullopt;
        if (!readSize(entry.find("lines"), &note.look.lines) || !readSize(entry.find("width"), &note.look.width)) return std::nullopt;
        note.look.collapsed = *collapsed;
        note.look = allowedLook(note.look);
        note.over = *over && note.style == kStickyStyle;
        note.id = newNoteId();
        note.underHeader = *under;
        note.lost = *lost;
        note.was = (size_t)*at;
        note.at = std::min(note.was, list.count);
        note.order = list.notes.size();
        note.atEnd = !note.lost && !note.next && note.was >= list.count;
        list.notes.push_back(std::move(note));
    }
    // As the list keeps them: above the header, under it, over the track.
    const auto side = [](const Note &note) { return note.over ? 2 : note.underHeader ? 1 : 0; };
    std::stable_sort(list.notes.begin(), list.notes.end(), [&](const Note &a, const Note &b) {
        if (a.at != b.at) return a.at < b.at;
        return a.at < list.count && side(a) < side(b);
    });
    return list;
}

JL_COMPONENT_END
