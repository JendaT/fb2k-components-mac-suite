//
//  PlaylistNotesCodecTests.cpp
//  foo_simplaylist_mac
//
//  The notes property's bytes: their form, and that nothing unreadable passes for an empty list of notes. The two tables
//  in fixtures were recorded with the Mac's codec of before (NSJSONSerialization): every byte written and every answer to
//  unusual or damaged bytes must stay as it was.
//

#define _CRT_SECURE_NO_WARNINGS  // getenv
#include "simplaylist/PlaylistNotesCodec.h"
#include "FixtureFile.h"

#include <cstdint>
#include <optional>
#include <string>

using namespace jl::simplaylist;

namespace {

void testExactForm() {
    g_context = "exact form";
    NoteList list;
    list.count = 128;
    Note opener;
    opener.words = "Opener, keep";
    opener.style = "heading";
    opener.at = 12;
    opener.next = TrackKey{"file:///m/a.flac", 0};
    opener.prev = TrackKey{"file:///m/b.cue", 3};
    Note draft;
    draft.draft = true;
    Note end;
    end.words = "Ends too quiet?";
    end.style = "plain";
    end.at = 128;
    end.lost = true;
    list.notes = {opener, draft, end};
    const std::string want =
        "{\"count\":128,\"notes\":[{\"at\":12,\"next\":{\"p\":\"file:///m/a.flac\",\"s\":0},"
        "\"prev\":{\"p\":\"file:///m/b.cue\",\"s\":3},\"style\":\"heading\",\"text\":\"Opener, keep\"},"
        "{\"at\":128,\"lost\":true,\"style\":\"plain\",\"text\":\"Ends too quiet?\"}],\"v\":1}";
    CHECK(encodeNotes(list).value_or("") == want, "the bytes, without the draft");
}

void testRoundTrip() {
    g_context = "round trip";
    NoteList list;
    list.count = 5;
    Note note;
    note.words = "P\u0159\u00edli\u0161 \U0001F3B5\nsecond \"line\"\t\\ end";
    note.style = "sparkling";  // one this version doesn't know
    note.at = 2;
    note.next = TrackKey{"file:///m/Bjo\u0308rk/a.flac", 7};       // decomposed, as the file system gives it
    note.prev = TrackKey{"file:///m/Bj\u00f6rk/a.flac", 4294967295u};  // and composed: another path
    Note end;
    end.words = "end";
    end.style = "plain";
    end.at = 5;
    end.prev = note.next;
    note.underHeader = true;
    list.notes = {note, end};
    const std::optional<std::string> bytes = encodeNotes(list);
    const std::optional<NoteList> back = decodeNotes(bytes.value_or(""));
    CHECK(back && back->notes.size() == 2 && back->count == 5, "read back");
    if (!back || back->notes.size() != 2) return;
    CHECK(back->notes[0].words == note.words, "the text, byte for byte");
    CHECK(back->notes[0].style == "sparkling", "an unknown style is kept");
    CHECK(back->notes[0].next == note.next && back->notes[0].prev == note.prev, "the keys");
    CHECK(back->notes[0].at == 2 && !back->notes[0].atEnd && !back->notes[0].lost, "its place");
    CHECK(back->notes[0].underHeader && !back->notes[1].underHeader, "and its side of the header");
    CHECK(back->notes[1].atEnd && !back->notes[1].next, "the end note");
    CHECK(back->notes[0].id != 0 && back->notes[0].id != back->notes[1].id, "an id each");
    CHECK(encodeNotes(*back) == bytes, "and the same bytes again");

    g_context = "text that isn't UTF-8";
    list.notes[0].next->path = "file:///m/\xff.flac";
    const std::optional<NoteList> without = decodeNotes(encodeNotes(list).value_or(""));
    CHECK(without && !without->notes[0].next && without->notes[0].prev, "a path costs only its key");
    CHECK(without && !without->notes[0].atEnd, "and makes no end note");
    list.notes[0].words = "\xff";
    CHECK(!encodeNotes(list), "a note's own text is never dropped silently");
}

void testSticky() {
    g_context = "a sticky note";
    NoteList list;
    list.count = 5;
    Note note;
    note.words = "n";
    note.style = "sticky";
    note.at = 4;
    note.over = true;
    note.look = {5, 320, true};
    list.notes = {note};
    const std::string bytes = encodeNotes(list).value_or("");
    CHECK(bytes == "{\"count\":5,\"notes\":[{\"at\":4,\"collapsed\":true,\"lines\":5,\"over\":true,\"style\":\"sticky\",\"text\":\"n\",\"width\":320}],\"v\":1}",
          "its bytes");
    std::optional<NoteList> back = decodeNotes(bytes);
    CHECK(back && back->notes[0].over && back->notes[0].look == note.look, "its place and look are read back");
    list.notes[0].look = {};
    CHECK(encodeNotes(list).value_or("").find("width") == std::string::npos, "the usual size isn't written");
    back = decodeNotes(R"({"count":5,"notes":[{"at":4,"lines":0,"width":99999,"style":"sticky","text":"n"}],"v":1})");
    CHECK(back && back->notes[0].look == (NoteLook{1, 1000, false}), "a size past the limits is brought within them");
    back = decodeNotes(R"({"count":5,"notes":[{"at":4,"over":true,"style":"plain","text":"n"}],"v":1})");
    CHECK(back && !back->notes[0].over, "only a sticky note lies over a track");
    back = decodeNotes(R"({"count":5,"notes":[{"at":4,"over":true,"style":"sticky","text":"o"},{"at":4,"style":"plain","text":"n","under":true}],"v":1})");
    CHECK(back && back->notes[1].words == "o", "after those above it");
    for (const char *damaged : {"\"lines\":\"two\"", "\"width\":2.5", "\"width\":2147483647", "\"lines\":-1", "\"over\":\"yes\"", "\"collapsed\":\"no\""}) {
        const std::string text = std::string("{\"count\":5,\"notes\":[{\"at\":4,") + damaged + ",\"style\":\"sticky\",\"text\":\"n\"}],\"v\":1}";
        CHECK(!decodeNotes(text), "damage");
    }
}

void testEmptiedList() {
    g_context = "emptied list";
    NoteList list;
    list.refilling = true;
    Note note;
    note.words = "n";
    note.style = "plain";
    note.was = 12;
    note.next = TrackKey{"file:///a", 0};
    list.notes = {note};
    const std::optional<NoteList> back = decodeNotes(encodeNotes(list).value_or(""));
    CHECK(back && back->notes[0].was == 12 && back->notes[0].at == 0, "the number from before is kept");
    CHECK(back && !back->notes[0].atEnd, "and it's no end note");
}

void testUnreadable() {
    g_context = "at past the count";
    const std::optional<NoteList> clamped =
        decodeNotes("{\"v\":1,\"count\":3,\"notes\":[{\"text\":\"a\",\"style\":\"plain\",\"at\":9}]}");
    CHECK(clamped && clamped->notes[0].at == 3 && clamped->notes[0].was == 9, "clamped");

    const std::string good = "{\"v\":1,\"count\":3,\"notes\":[{\"text\":\"a\",\"style\":\"plain\",\"at\":1,"
                             "\"next\":{\"p\":\"x\",\"s\":0}}]}";
    CHECK(decodeNotes(good).has_value(), "a good one");
    for (size_t length = 0; length < good.size(); length++) {
        if (decodeNotes(good.substr(0, length))) CHECK(false, "cut short");
    }
    const char *bad[] = {
        "[]",
        "{}",
        "{\"count\":3,\"notes\":[]}",
        "{\"v\":2,\"count\":3,\"notes\":[]}",
        "{\"v\":true,\"count\":3,\"notes\":[]}",
        "{\"v\":1,\"count\":-3,\"notes\":[]}",
        "{\"v\":1,\"count\":1.5,\"notes\":[]}",
        "{\"v\":1,\"count\":3,\"notes\":{}}",
        "{\"v\":1,\"count\":3,\"notes\":[1]}",
        "{\"v\":1,\"count\":3,\"notes\":[{\"text\":1,\"style\":\"plain\",\"at\":1}]}",
        "{\"v\":1,\"count\":3,\"notes\":[{\"text\":\"a\",\"at\":1}]}",
        "{\"v\":1,\"count\":3,\"notes\":[{\"text\":\"a\",\"style\":\"plain\",\"at\":\"1\"}]}",
        "{\"v\":1,\"count\":3,\"notes\":[{\"text\":\"a\",\"style\":\"plain\"}]}",
        "{\"v\":1,\"count\":3,\"notes\":[{\"text\":\"a\",\"style\":\"plain\",\"at\":1,\"next\":\"x\"}]}",
        "{\"v\":1,\"count\":3,\"notes\":[{\"text\":\"a\",\"style\":\"plain\",\"at\":1,\"next\":{\"p\":\"x\"}}]}",
        "{\"v\":1,\"count\":3,\"notes\":[{\"text\":\"a\",\"style\":\"plain\",\"at\":1,\"lost\":\"yes\"}]}",
    };
    for (const char *bytes : bad) {
        g_context = bytes;
        CHECK(!decodeNotes(bytes), "unreadable");
    }

    g_context = "more than any version writes";
    const auto notes = [](size_t count, size_t length) {
        NoteList list;
        Note note;
        note.words = std::string(length, 'a');
        note.style = "plain";
        list.notes.assign(count, note);
        return encodeNotes(list).value_or("");
    };
    CHECK(decodeNotes(notes(kMaxNotes + 1, kMaxNoteLength + 1)).has_value(), "a little over the limits is read");
    CHECK(!decodeNotes(notes(100 * kMaxNotes, 1)), "far too many notes are not");
    CHECK(!decodeNotes(notes(1, 1000 * kMaxNoteLength)), "nor a far too long one");
}

std::string shownKey(const std::optional<TrackKey> &key) {
    return key ? std::to_string(key->subsong) + " " + key->path : "-";
}

// A path of "-" is no track.
void testWrittenAsBefore() {
    g_context = "written as before";
    fixture::checkTable("notes-written.tsv", 10, [](const fixture::Fields &in) {
        const auto key = [](const std::string &path, const std::string &subsong) {
            return path == "-" ? std::nullopt : std::optional<TrackKey>(TrackKey{path, (uint32_t)std::stoull(subsong)});
        };
        NoteList list;
        list.count = (size_t)std::stoull(in[0]);
        Note note;
        note.words = in[1];
        note.style = in[2];
        note.at = (size_t)std::stoull(in[3]);
        note.was = (size_t)std::stoull(in[4]);
        note.lost = in[5].find('l') != std::string::npos;
        note.underHeader = in[5].find('u') != std::string::npos;
        note.next = key(in[6], in[7]);
        note.prev = key(in[8], in[9]);
        list.notes = {note};
        return fixture::Fields{encodeNotes(list).value_or("none")};
    });
}

void testReadAsBefore() {
    g_context = "read as before";
    fixture::checkTable("notes-read.tsv", 1, [](const fixture::Fields &in) {
        const std::optional<NoteList> list = decodeNotes(in[0]);
        if (!list) return fixture::Fields{"unreadable"};
        fixture::Fields out = {std::to_string(list->count)};
        for (const Note &note : list->notes) {
            out.push_back(std::to_string(note.at) + " " + std::to_string(note.was) + " " + std::to_string(note.order) + " " +
                          (note.lost ? "l" : "") + (note.underHeader ? "u" : "") + (note.atEnd ? "e" : ""));
            out.push_back(note.words);
            out.push_back(note.style);
            out.push_back(shownKey(note.next));
            out.push_back(shownKey(note.prev));
        }
        out.push_back(encodeNotes(*list).value_or("none"));
        return out;
    });
}

}  // namespace

int main() {
    testExactForm();
    testRoundTrip();
    testSticky();
    testEmptiedList();
    testUnreadable();
    testWrittenAsBefore();
    testReadAsBefore();
    TEST_MAIN_END();
}
