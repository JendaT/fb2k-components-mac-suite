//
//  PlaylistNotesTests.cpp
//  foo_simplaylist_mac
//
//  Where a playlist's notes stand after each change of it.
//

#include "simplaylist/PlaylistNotes.h"
#include "TestHarness.h"

#include <algorithm>
#include <random>
#include <set>

using namespace jl::simplaylist;

namespace {

struct FakeTracks : NoteTracks {
    std::vector<TrackKey> keys;
    size_t count() const override { return keys.size(); }
    TrackAt at(size_t i) const override { return {keys.at(i).path, keys.at(i).subsong}; }
};

bool noHeader(size_t) { return false; }

// A playlist with notes, changed the way the host does it. A track is one letter, or a number in the random run.
struct List {
    FakeTracks tracks;
    NoteList notes;
    NoteSnapshots snapshots;

    explicit List(const std::string &letters = "") {
        tracks.keys = keysOf(letters);
        notes.count = tracks.count();
    }
    static std::vector<TrackKey> keysOf(const std::string &letters) {
        std::vector<TrackKey> keys;
        for (const char letter : letters) keys.push_back({std::string("file:///m/") + letter + ".flac", 0});
        return keys;
    }
    uint64_t note(const std::string &words, size_t at, bool underHeader = false) {
        return noteAdd(notes, words, "plain", at, tracks, underHeader);
    }

    void add(size_t base, const std::vector<TrackKey> &keys) {
        tracks.keys.insert(tracks.keys.begin() + (std::ptrdiff_t)base, keys.begin(), keys.end());
        notesAfterAdd(notes, base, keys.size(), tracks);
    }
    void add(size_t base, const std::string &letters) { add(base, keysOf(letters)); }
    void remove(const std::set<size_t> &gone) {
        std::vector<TrackKey> kept;
        for (size_t i = 0; i < tracks.keys.size(); i++) {
            if (!gone.count(i)) kept.push_back(tracks.keys[i]);
        }
        tracks.keys = kept;
        notesAfterRemove(notes, [&gone](size_t i) { return gone.count(i) > 0; }, tracks);
    }
    void clear() {
        tracks.keys.clear();
        notesAfterRemove(notes, [](size_t) { return true; }, tracks);
    }
    void reorder(const std::vector<size_t> &order) {
        std::vector<TrackKey> moved;
        for (const size_t from : order) moved.push_back(tracks.keys[from]);
        tracks.keys = moved;
        notesAfterReorder(notes, order.data(), tracks);
    }
    void settle() { notesSettle(notes, tracks, snapshots); }
    // As the host's undo and redo do it.
    void refill(const std::string &letters) {
        clear();
        add(0, letters);
        settle();
    }

    // The letters and the notes' texts in [], a lost one with ! after its text.
    std::string shown() const {
        std::string out;
        size_t k = 0;
        for (size_t i = 0; i <= tracks.count(); i++) {
            for (; k < notes.notes.size() && notes.notes[k].at == i; k++) {
                out += "[" + notes.notes[k].words + (notes.notes[k].lost ? "!" : "") + "]";
            }
            if (i < tracks.count()) out += tracks.keys[i].path.substr(10, 1);
        }
        if (k < notes.notes.size()) out += " and notes past the end or out of order";
        return out;
    }
};

void checkShownImpl(const List &list, const std::string &want, const char *file, int line) {
    g_checks++;
    const std::string got = list.shown();
    if (got != want) FAIL_AT(file, line, "got %s, expected %s", got.c_str(), want.c_str());
}
#define CHECK_SHOWN(list, want) checkShownImpl(list, want, __FILE__, __LINE__)

List abcdWithNotes() {
    List list("abcd");
    list.note("1", 1);
    list.note("e", 4);
    return list;
}

void testAdd() {
    g_context = "add";
    List list = abcdWithNotes();
    CHECK_SHOWN(list, "a[1]bcd[e]");
    list.add(0, "x");
    CHECK_SHOWN(list, "xa[1]bcd[e]");
    list.add(2, "y");
    CHECK_SHOWN(list, "xay[1]bcd[e]");
    list.add(4, "z");
    CHECK_SHOWN(list, "xay[1]bzcd[e]");
    list.add(7, "w");
    CHECK_SHOWN(list, "xay[1]bzcdw[e]");

    List empty;
    empty.note("n", 0);
    CHECK_SHOWN(empty, "[n]");
    empty.add(0, "ab");
    CHECK_SHOWN(empty, "ab[n]");
}

void testRemove() {
    g_context = "remove";
    const struct {
        std::set<size_t> gone;
        const char *want;
    } cases[] = {
        {{0}, "[1]bcd[e]"},       {{3}, "a[1]bc[e]"},    {{1}, "a[1]cd[e]"}, {{0, 1}, "[1]cd[e]"},
        {{0, 2, 3}, "[1]b[e]"},   {{1, 2, 3}, "a[1][e]"}, {{0, 1, 2, 3}, "[1][e]"},
    };
    for (const auto &c : cases) {
        List list = abcdWithNotes();
        list.remove(c.gone);
        CHECK_SHOWN(list, c.want);
    }
}

void testReorder() {
    g_context = "reorder";
    List list = abcdWithNotes();
    list.reorder({0, 1, 2, 3});
    CHECK_SHOWN(list, "a[1]bcd[e]");
    list.reorder({3, 2, 1, 0});
    CHECK_SHOWN(list, "dc[1]ba[e]");
    list.reorder({2, 0, 1, 3});  // b to the front, and its note with it
    CHECK_SHOWN(list, "[1]bdca[e]");
    list.reorder({0, 2, 3, 1});
    CHECK_SHOWN(list, "[1]bcad[e]");
}

void testUndoThroughRefill() {
    g_context = "undo of a remove";
    List list = abcdWithNotes();
    list.settle();
    list.remove({1});
    list.settle();
    CHECK_SHOWN(list, "a[1]cd[e]");
    list.refill("abcd");
    CHECK_SHOWN(list, "a[1]bcd[e]");
    g_context = "redo, then undo again";
    list.refill("acd");
    CHECK_SHOWN(list, "a[1]cd[e]");
    list.refill("abcd");
    CHECK_SHOWN(list, "a[1]bcd[e]");

    g_context = "undo of a sort";
    list.reorder({3, 2, 1, 0});
    list.settle();
    CHECK_SHOWN(list, "dc[1]ba[e]");
    list.refill("abcd");
    CHECK_SHOWN(list, "a[1]bcd[e]");
    list.refill("dcba");
    CHECK_SHOWN(list, "dc[1]ba[e]");

    g_context = "undo of an add";
    List added = abcdWithNotes();
    added.settle();
    added.add(1, "xy");
    added.add(6, "z");
    added.settle();
    CHECK_SHOWN(added, "axy[1]bcdz[e]");
    added.refill("abcd");
    CHECK_SHOWN(added, "a[1]bcd[e]");

    g_context = "two deletes, two undos";
    List twice = abcdWithNotes();
    twice.settle();
    twice.remove({1});
    twice.settle();
    twice.remove({1});
    twice.settle();
    CHECK_SHOWN(twice, "a[1]d[e]");
    twice.refill("acd");
    CHECK_SHOWN(twice, "a[1]cd[e]");
    twice.refill("abcd");
    CHECK_SHOWN(twice, "a[1]bcd[e]");

    g_context = "one track over and over";
    List same("aaaaaa");
    same.note("1", 2);
    same.note("2", 5);
    same.note("e", 6);
    same.settle();
    same.remove({0, 3});
    same.settle();
    CHECK_SHOWN(same, "a[1]aa[2]a[e]");
    same.refill("aaaaaa");
    CHECK_SHOWN(same, "aa[1]aaa[2]a[e]");
    same.refill("aaaa");
    CHECK_SHOWN(same, "a[1]aa[2]a[e]");

    g_context = "undo of the last 63 changes";
    List longAgo("aaaa");
    longAgo.note("n", 1);
    longAgo.settle();
    for (int i = 0; i < 63; i++) {
        longAgo.add(0, "a");
        longAgo.settle();
    }
    longAgo.refill("aaaa");
    CHECK_SHOWN(longAgo, "a[n]aaa");

    g_context = "both undos in one turn";
    List quick = abcdWithNotes();
    quick.settle();
    quick.remove({1});
    quick.settle();
    quick.remove({1});
    quick.settle();
    quick.clear();
    quick.add(0, "acd");
    quick.clear();
    quick.add(0, "abcd");
    quick.settle();
    CHECK_SHOWN(quick, "a[1]bcd[e]");

    g_context = "removing everything, undone";
    List all = abcdWithNotes();
    all.settle();
    all.clear();
    all.settle();
    CHECK_SHOWN(all, "[1][e]");
    all.refill("abcd");
    CHECK_SHOWN(all, "a[1]bcd[e]");

    g_context = "a note written after the state an undo returns to";
    List late("abcd");
    late.note("1", 1);
    late.settle();
    late.remove({3});
    late.settle();
    late.note("new", 2);
    late.refill("abcd");
    CHECK_SHOWN(late, "a[1]b[new]cd");

    g_context = "a note the user moved isn't moved back";
    List moved("abcd");
    const uint64_t id = moved.note("1", 1);
    moved.settle();
    moved.remove({3});
    moved.settle();
    CHECK(noteMove(moved.notes, id, false, moved.tracks, noHeader), "moves");
    moved.snapshots.forget(id);
    moved.settle();
    moved.refill("abcd");
    CHECK_SHOWN(moved, "ab[1]cd");
}

void testRefillWithoutSnapshot() {
    g_context = "refill in several adds";
    List list = abcdWithNotes();
    list.note("3", 3);
    list.clear();
    for (size_t i = 0; i < 4; i++) list.add(i, std::string(1, "abcd"[i]));
    list.settle();
    CHECK_SHOWN(list, "a[1]bc[3]d[e]");

    g_context = "refill in several adds, a turn for each";
    list = abcdWithNotes();
    list.note("3", 3);
    list.clear();
    list.settle();
    for (size_t i = 0; i < 4; i++) {
        list.add(i, std::string(1, "abcd"[i]));
        list.settle();
    }
    CHECK_SHOWN(list, "a[1]bc[3]d[e]");

    g_context = "repeated tracks: the previous one decides, then the nearest";
    List repeated("abxbcb");
    repeated.note("n", 3);
    repeated.refill("babxbcbb");
    CHECK_SHOWN(repeated, "babx[n]bcbb");
    List nearest("abcdb");
    nearest.note("n", 4);
    nearest.refill("bxxxxb");
    CHECK_SHOWN(nearest, "bxxxx[n]b");

    g_context = "next gone, previous there";
    List previous("abcd");
    previous.note("n", 2);
    previous.refill("xabd");
    CHECK_SHOWN(previous, "xab[n]d");

    g_context = "both gone, then back";
    List gone("abcd");
    gone.note("n", 2);
    gone.refill("xyzwv");
    CHECK_SHOWN(gone, "xy[n!]zwv");
    gone.add(0, "q");
    CHECK_SHOWN(gone, "qxy[n!]zwv");
    gone.add(6, "ec");
    CHECK_SHOWN(gone, "qxyzwve[n]c");

    g_context = "both gone, the list shorter";
    List shorter("abcdef");
    shorter.note("n", 4);
    shorter.refill("xy");
    CHECK_SHOWN(shorter, "xy[n!]");
    shorter.add(2, "z");
    CHECK_SHOWN(shorter, "xyz[n!]");
    shorter.add(3, "wvu");
    CHECK_SHOWN(shorter, "xyzw[n!]vu");

    g_context = "an end note is never lost";
    List end("ab");
    end.note("e", 2);
    end.refill("xyz");
    CHECK_SHOWN(end, "xyz[e]");
}

void testSeveralAtOnePlace() {
    g_context = "several at one place";
    List list("abc");
    list.note("1", 1);
    list.note("2", 1);
    list.note("3", 1);
    list.settle();
    CHECK_SHOWN(list, "a[1][2][3]bc");
    list.add(1, "x");
    list.settle();
    CHECK_SHOWN(list, "ax[1][2][3]bc");
    list.reorder({3, 2, 1, 0});
    list.settle();
    CHECK_SHOWN(list, "c[1][2][3]bxa");
    list.remove({1});
    list.settle();
    CHECK_SHOWN(list, "c[1][2][3]xa");
    list.refill("cbxa");
    CHECK_SHOWN(list, "c[1][2][3]bxa");
    list.refill("bqq");  // no state it knows
    CHECK_SHOWN(list, "[1][2][3]bqq");
    list.refill("zz");
    CHECK_SHOWN(list, "[1!][2!][3!]zz");
}

void testMove() {
    g_context = "move";
    List list("abc");
    list.note("1", 1);
    const uint64_t two = list.note("2", 1);
    const auto move = [&](bool up) { return noteMove(list.notes, two, up, list.tracks, noHeader); };
    CHECK(move(true), "past a note");
    CHECK_SHOWN(list, "a[2][1]bc");
    CHECK(move(true), "past a track");
    CHECK_SHOWN(list, "[2]a[1]bc");
    CHECK(!noteCanMove(list.notes, two, true, noHeader) && !move(true), "not past the start");
    CHECK(move(false), "down past a track");
    CHECK_SHOWN(list, "a[2][1]bc");
    CHECK(move(false), "down past a note");
    CHECK_SHOWN(list, "a[1][2]bc");
    CHECK(move(false) && move(false), "to the end");
    CHECK_SHOWN(list, "a[1]bc[2]");
    CHECK(!noteCanMove(list.notes, two, false, noHeader) && !move(false), "not past the end");
    list.add(3, "d");
    CHECK_SHOWN(list, "a[1]bcd[2]");
    CHECK(move(true), "back up");
    list.add(4, "e");
    CHECK_SHOWN(list, "a[1]bc[2]de");

    g_context = "moving or editing a lost note";
    List lost("abcd");
    const uint64_t a = lost.note("a", 1), b = lost.note("b", 2);
    lost.refill("wxyz");
    CHECK_SHOWN(lost, "w[a!]x[b!]yz");
    CHECK(noteMove(lost.notes, a, true, lost.tracks, noHeader), "moves");
    CHECK(noteEdit(lost.notes, b, "b2", "quiet", lost.tracks), "edits");
    CHECK_SHOWN(lost, "[a]wx[b2]yz");
    lost.reorder({3, 2, 1, 0});
    CHECK_SHOWN(lost, "z[b2]yx[a]w");
}

// With an underscore after a note under its track's header.
std::string sides(const List &list) {
    std::string out;
    for (const Note &note : list.notes.notes) out += note.words + std::to_string(note.at) + (note.underHeader ? "_ " : " ");
    return out;
}
void checkSidesImpl(const List &list, const std::string &want, const char *file, int line) {
    g_checks++;
    const std::string got = sides(list);
    if (got != want) FAIL_AT(file, line, "got %s, expected %s", got.c_str(), want.c_str());
}
#define CHECK_SIDES(list, want) checkSidesImpl(list, want, __FILE__, __LINE__)

void testHeaders() {
    g_context = "above and under a header";
    const auto headed = [](size_t at) { return at == 0 || at == 2; };  // albums ab and cd
    List list("abcd");
    const uint64_t u = list.note("u", 2, true);
    list.note("v", 2);
    CHECK_SIDES(list, "v2 u2_ ");
    const auto move = [&](bool up) { return noteMove(list.notes, u, up, list.tracks, headed); };
    CHECK(move(true), "past the header");
    CHECK_SIDES(list, "v2 u2 ");
    CHECK(move(true), "past the note");
    CHECK_SIDES(list, "u2 v2 ");
    CHECK(move(true), "past a track");
    CHECK_SIDES(list, "u1_ v2 ");
    CHECK(move(true), "and the next");
    CHECK_SIDES(list, "u0_ v2 ");
    CHECK(noteCanMove(list.notes, u, true, headed) && !noteCanMove(list.notes, u, true, noHeader), "the first header is left");
    CHECK(move(true) && !move(true), "above it is the top");
    CHECK_SIDES(list, "u0 v2 ");
    CHECK(move(false) && move(false) && move(false), "and down again");
    CHECK_SIDES(list, "u2 v2 ");
    CHECK(move(false) && move(false), "past the note and the header");
    CHECK_SIDES(list, "v2 u2_ ");
    CHECK(move(false) && move(false) && !move(false), "to the end");
    CHECK_SIDES(list, "v2 u4 ");

    g_context = "over a track";
    List over("abcd");
    const uint64_t o = noteAdd(over.notes, "o", "sticky", 1, over.tracks, true);
    const uint64_t p = over.note("p", 1, true);
    CHECK(noteSetOver(over.notes, o, true, over.tracks), "a sticky note goes over");
    CHECK(!noteSetOver(over.notes, p, true, over.tracks), "a plain one doesn't");
    CHECK(over.notes.notes.back().id == o, "it's the last of its track's");
    CHECK(noteMove(over.notes, p, false, over.tracks, noHeader), "a row note passes it with the track");
    CHECK(noteWithId(over.notes, p)->at == 2 && noteWithId(over.notes, o)->at == 1, "in one step");
    CHECK(noteMove(over.notes, p, true, over.tracks, noHeader) && noteWithId(over.notes, p)->at == 1, "and back");
    CHECK(noteMove(over.notes, o, true, over.tracks, headed) && noteWithId(over.notes, o)->at == 0, "it moves by tracks");
    CHECK(!noteCanMove(over.notes, o, true, headed), "to the first");
    while (noteMove(over.notes, o, false, over.tracks, headed)) {}
    CHECK_EQ(noteWithId(over.notes, o)->at, 3, "and the last");
    CHECK(noteEdit(over.notes, o, "o", "plain", over.tracks), "another style");
    CHECK(!noteWithId(over.notes, o)->over && noteWithId(over.notes, o)->underHeader, "puts it above its track");
    const uint64_t e = noteAdd(over.notes, "e", "sticky", 4, over.tracks);
    CHECK(!noteSetOver(over.notes, e, true, over.tracks), "nothing to lie over at the end");
    CHECK(noteSetLook(over.notes, e, {0, 9999, true}), "a look");
    CHECK(noteWithId(over.notes, e)->look == (NoteLook{1, 1000, true}), "kept in its limits");

    g_context = "a header with the tracks changing";
    List gone("abcd");
    gone.note("x", 1, true);
    gone.note("y", 2);
    gone.note("z", 2, true);
    gone.settle();
    gone.remove({1});
    CHECK_SIDES(gone, "x1 y1 z1_ ");
    gone.settle();
    gone.refill("abcd");
    CHECK_SIDES(gone, "x1_ y2 z2_ ");
    gone.reorder({2, 0, 1, 3});
    CHECK_SIDES(gone, "y0 z0_ x2_ ");
    gone.settle();
    gone.refill("bq");
    CHECK_SIDES(gone, "y0 z0_ x0_ ");
}

void testLimits() {
    g_context = "limits";
    List list("ab");
    CHECK_EQ(list.note("", 0), 0, "empty text");
    CHECK_EQ(list.note(" \n\t", 0), 0, "blank text");
    CHECK_EQ(list.note(std::string(kMaxNoteLength + 1, 'x'), 0), 0, "too long");
    std::string accented;
    for (size_t i = 0; i < kMaxNoteLength; i++) accented += "\xC5\x99";
    const uint64_t id = list.note(accented, 0);
    CHECK(id != 0, "characters, not bytes");
    CHECK(!noteEdit(list.notes, id, " ", "plain", list.tracks), "no edit to nothing");
    CHECK(list.notes.notes[0].words == accented, "and it keeps its text");
    for (size_t i = 1; i < kMaxNotes; i++) CHECK(list.note("n", i % 3) != 0, "up to the limit");
    CHECK_EQ(list.note("n", 0), 0, "one too many");
    CHECK_EQ(noteAddDraft(list.notes, 0, list.tracks), 0, "nor a draft");
    CHECK(noteDelete(list.notes, id) && !noteDelete(list.notes, id), "deleted once");
    CHECK_EQ(list.notes.notes.size(), kMaxNotes - 1, "one fewer");
}

void testLoaded() {
    // As the codec gives it: `was` and `at` the stored number, atEnd worked out.
    const auto stored = [](const std::string &letters) {
        List list = List(letters);
        list.note("1", 1);
        list.note("3", 3);
        list.note("e", letters.size());
        for (Note &note : list.notes.notes) note.was = note.at;
        return list;
    };
    const auto load = [](List list, const std::vector<TrackKey> &now) {
        const bool sameCount = list.notes.count == now.size();
        list.tracks.keys = now;
        notesCheckLoaded(list.notes, list.tracks, sameCount);
        return list;
    };
    g_context = "loaded, unchanged";
    CHECK_SHOWN(load(stored("abcd"), List::keysOf("abcd")), "a[1]bc[3]d[e]");
    g_context = "loaded, reordered since";
    CHECK_SHOWN(load(stored("abcd"), List::keysOf("dcba")), "[3]dc[1]ba[e]");
    g_context = "loaded, tracks added since";
    CHECK_SHOWN(load(stored("abcd"), List::keysOf("xyabcdz")), "xya[1]bc[3]dz[e]");
    g_context = "loaded, other tracks";
    CHECK_SHOWN(load(stored("abcd"), List::keysOf("vwxyz")), "v[1!]wx[3!]yz[e]");
    g_context = "loaded, one note's tracks gone";
    CHECK_SHOWN(load(stored("abcd"), List::keysOf("abxy")), "a[1]bx[3!]y[e]");

    g_context = "loaded, every path changed";
    std::vector<TrackKey> elsewhere = List::keysOf("abcd");
    for (TrackKey &key : elsewhere) key.path = "file:///other/" + key.path.substr(10);
    List moved = load(stored("abcd"), elsewhere);
    CHECK_EQ(moved.notes.notes[0].at, 1, "the numbers are trusted");
    CHECK_EQ(moved.notes.notes[1].at, 3, "each of them");
    CHECK(!moved.notes.notes[0].lost, "not lost");
    CHECK(moved.notes.notes[0].next->path == elsewhere[1].path, "and the keys read again");

    g_context = "loaded, the volume mounted under another UUID";
    List volume("abcd");
    for (TrackKey &key : volume.tracks.keys) key.path = "mac-volume://11-22/" + key.path.substr(10);
    volume.note("2", 2);
    volume.notes.notes[0].was = 2;
    std::vector<TrackKey> remounted;
    for (const size_t i : {3, 2, 1, 0}) {
        remounted.push_back({"mac-volume://33-44/" + volume.tracks.keys[i].path.substr(19), 0});
    }
    remounted.push_back({"file:///c.flac", 0});
    volume.tracks.keys = remounted;
    notesCheckLoaded(volume.notes, volume.tracks, false);
    CHECK_EQ(volume.notes.notes[0].at, 1, "found by the rest of its path");

    g_context = "loaded into an empty list";
    List empty = load(stored("abcd"), {});
    CHECK_SHOWN(empty, "[1][3][e]");
    empty.add(0, "xabcd");
    empty.settle();
    CHECK_SHOWN(empty, "xa[1]bc[3]d[e]");

    g_context = "subsongs are different tracks";
    CHECK(!sameTrack({"file:///a.cue", 1}, {"file:///a.cue", 2}), "by number");
    CHECK(!sameTrack({"mac-volume://x/a", 0}, {"file:///a", 0}), "nor is a volume a file");
}

// Tracks and notes as one list of elements, which is what the rules in PlaylistNotes.h describe.
struct Model {
    struct Element {
        bool isNote;
        uint64_t id;
    };
    std::vector<Element> elements;

    size_t indexOfTrack(size_t track) const {  // or the size, for the count
        for (size_t i = 0, seen = 0; i < elements.size(); i++) {
            if (!elements[i].isNote && seen++ == track) return i;
        }
        return elements.size();
    }
    void add(size_t base, const std::vector<uint64_t> &ids) {
        const size_t after = base == 0 ? 0 : indexOfTrack(base - 1) + 1;  // so above the notes there
        std::vector<Element> added;
        for (const uint64_t id : ids) added.push_back({false, id});
        elements.insert(elements.begin() + (std::ptrdiff_t)after, added.begin(), added.end());
    }
    void remove(const std::set<size_t> &gone) {
        std::vector<Element> kept;
        size_t track = 0;
        for (const Element &element : elements) {
            if (element.isNote || !gone.count(track++)) kept.push_back(element);
        }
        elements = kept;
    }
    void reorder(const std::vector<size_t> &order) {
        std::vector<std::vector<Element>> runs(1);  // each track with the notes above it, the end's last
        for (const Element &element : elements) {
            runs.back().push_back(element);
            if (!element.isNote) runs.emplace_back();
        }
        std::vector<Element> moved;
        for (const size_t from : order) moved.insert(moved.end(), runs[from].begin(), runs[from].end());
        moved.insert(moved.end(), runs.back().begin(), runs.back().end());
        elements = moved;
    }
    std::vector<uint64_t> tracks() const {
        std::vector<uint64_t> out;
        for (const Element &element : elements) {
            if (!element.isNote) out.push_back(element.id);
        }
        return out;
    }
};

// names: how many different tracks there are, 0 for each its own.
void testRandomRun(uint64_t names) {
    g_context = names ? "random run, repeated tracks" : "random run";
    std::mt19937 random(20261225);
    const auto below = [&random](size_t limit) { return limit == 0 ? 0 : (size_t)(random() % limit); };
    const auto nameOf = [names](uint64_t id) { return names ? id % names : id; };
    const auto keyFor = [&nameOf](uint64_t id) { return TrackKey{"file:///r/" + std::to_string(nameOf(id)), 0}; };
    List list;
    Model model;
    uint64_t nextTrack = 1;
    const auto addTracks = [&](size_t base, size_t n) {
        std::vector<uint64_t> ids;
        std::vector<TrackKey> keys;
        for (size_t i = 0; i < n; i++) {
            ids.push_back(nextTrack);
            keys.push_back(keyFor(nextTrack++));
        }
        model.add(base, ids);
        list.add(base, keys);
    };
    addTracks(0, 40);
    for (size_t at : {0, 0, 5, 9, 9, 9, 20, 39, 40, 40}) {
        const uint64_t id = list.note("n", at);
        // Below the notes already there, so directly above the track.
        model.elements.insert(model.elements.begin() + (std::ptrdiff_t)model.indexOfTrack(at), {true, id});
    }
    int wrong = 0;
    for (int event = 0; event < 10000; event++) {
        const size_t count = list.tracks.count();
        const size_t kind = below(count > 80 ? 2 : 4);
        if (count == 1 || kind == 3) {
            addTracks(below(count + 1), 1 + below(6));
        } else if (kind == 0) {
            std::set<size_t> gone;
            const size_t n = 1 + below(std::min<size_t>(count - 1, 12));
            while (gone.size() < n) gone.insert(below(count));
            model.remove(gone);
            list.remove(gone);
        } else {
            std::vector<size_t> order(count);
            for (size_t i = 0; i < count; i++) order[i] = i;
            if (kind == 1) std::shuffle(order.begin(), order.end(), random);
            else std::rotate(order.begin(), order.begin() + (std::ptrdiff_t)below(count), order.end());
            model.reorder(order);
            list.reorder(order);
        }
        if (event % 7 == 0) list.settle();
        // Now and then an undo and its redo: every note comes back to where it is.
        if (event % 11 == 0) {
            const std::vector<TrackKey> keys = list.tracks.keys;
            list.settle();
            list.clear();
            list.add(0, keys);
            list.settle();
        }
        std::vector<Model::Element> got;
        size_t k = 0;
        for (size_t i = 0; i <= list.tracks.count(); i++) {
            for (; k < list.notes.notes.size() && list.notes.notes[k].at == i; k++) {
                got.push_back({true, list.notes.notes[k].id});
            }
            if (i < list.tracks.count()) got.push_back({false, std::stoull(list.tracks.keys[i].path.substr(10))});
        }
        const bool same = std::equal(got.begin(), got.end(), model.elements.begin(), model.elements.end(),
                                     [&nameOf](const Model::Element &a, const Model::Element &b) {
                                         return a.isNote == b.isNote && a.id == (b.isNote ? b.id : nameOf(b.id));
                                     });
        const bool keysRight = std::all_of(list.notes.notes.begin(), list.notes.notes.end(), [&](const Note &note) {
            const size_t n = list.tracks.count();
            return !note.lost && note.atEnd == (note.at == n) && note.next.has_value() == (note.at < n) &&
                   note.prev.has_value() == (note.at > 0) &&
                   (!note.next || *note.next == list.tracks.keys[note.at]) &&
                   (!note.prev || *note.prev == list.tracks.keys[note.at - 1]);
        });
        if ((!same || !keysRight) && wrong++ == 0) {
            FAIL_AT(__FILE__, __LINE__, "event %d: %s", event, same ? "keys" : "places");
            break;
        }
    }
    CHECK_EQ(wrong, 0, "every note where the model has it");
    CHECK_EQ(list.notes.notes.size(), 10, "none missing");
}

}  // namespace

int main() {
    testAdd();
    testRemove();
    testReorder();
    testUndoThroughRefill();
    testRefillWithoutSnapshot();
    testSeveralAtOnePlace();
    testMove();
    testHeaders();
    testLimits();
    testLoaded();
    testRandomRun(0);
    testRandomRun(1);
    testRandomRun(5);
    TEST_MAIN_END();
}
