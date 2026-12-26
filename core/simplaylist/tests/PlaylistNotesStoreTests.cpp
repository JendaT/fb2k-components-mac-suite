//
//  PlaylistNotesStoreTests.cpp
//  foo_simplaylist_mac
//
//  When notes are read, kept and written, against a host that isn't foobar2000.
//

#include "simplaylist/PlaylistNotesStore.h"
#include "simplaylist/PlaylistNotesCodec.h"
#include "TestHarness.h"

#include <map>
#include <set>
#include <stdexcept>

using namespace jl::simplaylist;

namespace {

PlaylistRef refOf(uint8_t number) {
    PlaylistRef ref;
    ref.bytes[15] = number;
    return ref;
}
const PlaylistRef kA = refOf(1), kB = refOf(2);

struct FakePlaylist {
    std::vector<TrackKey> tracks;
    std::optional<std::string> property;
    bool role = false;
};

struct FakeTracks : NoteTracks {
    const FakePlaylist *list;
    explicit FakeTracks(const FakePlaylist *playlist) : list(playlist) {}
    size_t count() const override { return list ? list->tracks.size() : 0; }
    TrackAt at(size_t i) const override { return {list->tracks.at(i).path, list->tracks.at(i).subsong}; }
};

struct FakeHost : NotesHost {
    std::map<uint8_t, FakePlaylist> lists;
    std::vector<std::pair<double, std::function<void()>>> queued;
    std::vector<std::string> lines;
    int asked = 0, reads = 0, writes = 0, removes = 0;
    bool writeThrows = false, writeForgets = false;

    FakePlaylist *find(const PlaylistRef &ref) {
        const auto found = lists.find(ref.bytes[15]);
        return found == lists.end() ? nullptr : &found->second;
    }
    bool exists(const PlaylistRef &ref) override { return find(ref) != nullptr; }
    bool takesNotes(const PlaylistRef &ref) override { return !find(ref) || !find(ref)->role; }
    std::unique_ptr<NoteTracks> tracks(const PlaylistRef &ref) override { return std::make_unique<FakeTracks>(find(ref)); }
    bool hasProperty(const PlaylistRef &ref) override {
        asked++;
        return find(ref) && find(ref)->property.has_value();
    }
    std::string readProperty(const PlaylistRef &ref) override {
        reads++;
        return find(ref)->property.value();
    }
    void writeProperty(const PlaylistRef &ref, const std::string &bytes) override {
        writes++;
        if (writeThrows) throw std::runtime_error("disk full");
        if (!writeForgets) find(ref)->property = bytes;
    }
    void removeProperty(const PlaylistRef &ref) override {
        removes++;
        if (writeThrows) throw std::runtime_error("disk full");
        find(ref)->property.reset();
    }
    void later(double seconds, std::function<void()> work) override { queued.emplace_back(seconds, std::move(work)); }
    void log(const std::string &line) override { lines.push_back(line); }

    // The next turn of the main queue; what it queues waits for the one after. Delayed work only if a second passes.
    void turn(bool second = false) {
        std::vector<std::pair<double, std::function<void()>>> now;
        now.swap(queued);
        for (auto &work : now) {
            if (work.first == 0 || second) work.second();
            else queued.push_back(std::move(work));
        }
    }
};

struct Fixture {
    FakeHost host;
    PlaylistNotesStore store{host};

    Fixture() { host.lists[1].tracks = keysOf("abcd"); }
    static std::vector<TrackKey> keysOf(const std::string &letters) {
        std::vector<TrackKey> keys;
        for (const char letter : letters) keys.push_back({std::string("file:///") + letter, 0});
        return keys;
    }
    void add(size_t base, const std::string &letters) {
        const std::vector<TrackKey> keys = keysOf(letters);
        std::vector<TrackKey> &tracks = host.lists[1].tracks;
        tracks.insert(tracks.begin() + (std::ptrdiff_t)base, keys.begin(), keys.end());
        store.itemsAdded(kA, base, keys.size());
    }
    void remove(size_t index) {
        std::vector<TrackKey> &tracks = host.lists[1].tracks;
        const size_t old = tracks.size();
        tracks.erase(tracks.begin() + (std::ptrdiff_t)index);
        store.itemsRemoved(kA, [index](size_t i) { return i == index; }, old);
    }
    void clear() {
        const size_t old = host.lists[1].tracks.size();
        host.lists[1].tracks.clear();
        store.itemsRemoved(kA, [](size_t) { return true; }, old);
    }
    void reorder(const std::vector<size_t> &order) {
        std::vector<TrackKey> moved;
        for (const size_t from : order) moved.push_back(host.lists[1].tracks[from]);
        host.lists[1].tracks = moved;
        store.itemsReordered(kA, order.data(), order.size());
    }
    void replace(size_t index, char letter) {
        host.lists[1].tracks[index] = keysOf(std::string(1, letter))[0];
        store.itemsReplaced(kA, [index](size_t i) { return i == index; });
    }
    NoteSave note(const std::string &words, size_t at) {
        const uint64_t draft = store.beginDraft(kA, at);
        const NoteSave outcome = draft ? store.edit(kA, draft, words, "plain") : NoteSave::Refused;
        if (outcome != NoteSave::Saved) store.dropDraft(kA, draft);
        return outcome;
    }
    std::string shown() {
        std::string out;
        const std::vector<Note> notes = store.notesOf(kA);
        const std::vector<TrackKey> &tracks = host.lists[1].tracks;
        size_t k = 0;
        for (size_t i = 0; i <= tracks.size(); i++) {
            for (; k < notes.size() && notes[k].at == i; k++) out += "[" + notes[k].words + (notes[k].lost ? "!" : "") + "]";
            if (i < tracks.size()) out += tracks[i].path.substr(8);
        }
        return k == notes.size() ? out : out + " and more";
    }
    std::string stored() { return host.lists[1].property.value_or("none"); }
};

void checkTextImpl(const std::string &got, const std::string &want, int line) {
    g_checks++;
    if (got != want) FAIL_AT(__FILE__, line, "got %s, expected %s", got.c_str(), want.c_str());
}
#define CHECK_TEXT(got, want) checkTextImpl(got, want, __LINE__)

void testNoNotes() {
    g_context = "a playlist without notes";
    Fixture f;
    CHECK_TEXT(f.shown(), "abcd");
    f.add(0, "x");
    f.remove(1);
    f.clear();
    f.add(0, "ab");
    CHECK(f.host.queued.empty(), "nothing queued");
    const int asked = f.host.asked;
    f.add(0, "x");
    CHECK_EQ(f.host.asked, asked, "an event costs a lookup only");
    f.store.flushForQuit();
    CHECK_EQ(f.host.reads + f.host.writes + f.host.removes, 0, "and its property is never touched");
}

void testWrites() {
    g_context = "a note is saved at once";
    Fixture f;
    CHECK(f.note("n", 2) == NoteSave::Saved, "saved");
    CHECK_EQ(f.host.writes, 1, "one write");
    CHECK(f.stored().find("\"at\":2") != std::string::npos, "with its place");
    CHECK_TEXT(f.shown(), "ab[n]cd");

    g_context = "places are written later, together";
    f.add(0, "x");
    f.host.turn();
    f.add(0, "y");
    f.host.turn();
    CHECK_EQ(f.host.writes, 1, "not in the event or its turn");
    f.host.turn(true);
    CHECK_EQ(f.host.writes, 1, "a change came after the wait began, so another second");
    f.host.turn(true);
    CHECK_EQ(f.host.writes, 2, "then once for both");
    CHECK(f.stored().find("\"at\":4") != std::string::npos, "the last place");
    f.host.turn(true);
    CHECK_EQ(f.host.writes, 2, "and no more");
    CHECK(f.host.queued.empty(), "nothing left queued");

    g_context = "the last note deleted";
    const uint64_t id = f.store.notesOf(kA)[0].id;
    CHECK(f.store.remove(kA, id) == NoteSave::Saved, "deleted");
    CHECK_TEXT(f.stored(), "none");
    CHECK(f.store.remove(kA, id) == NoteSave::Gone, "gone");
    f.add(0, "z");
    f.host.turn(true);
    CHECK_EQ(f.host.writes, 2, "a playlist without notes again");
}

void testFailures() {
    g_context = "the host refuses a new note";
    Fixture f;
    f.host.writeThrows = true;
    const uint64_t draft = f.store.beginDraft(kA, 1);
    CHECK(f.store.edit(kA, draft, "n", "plain") == NoteSave::Failed, "said so");
    CHECK_TEXT(f.shown(), "abcd");
    CHECK_EQ(f.host.lines.size(), 1, "one line");
    f.host.writeThrows = false;
    f.add(0, "x");
    CHECK(f.store.edit(kA, draft, "n", "plain") == NoteSave::Saved, "the draft is there to try again");
    CHECK_TEXT(f.shown(), "xa[n]bcd");

    g_context = "the host doesn't keep an edit";
    const uint64_t id = f.store.notesOf(kA)[0].id;
    const std::string before = f.stored();
    f.host.writeForgets = true;
    CHECK(f.store.edit(kA, id, "other", "quiet") == NoteSave::Failed, "the read back tells");
    CHECK(f.store.remove(kA, id) == NoteSave::Saved, "a removal it does do");
    f.host.writeForgets = false;

    g_context = "places the host refuses";
    Fixture g;
    CHECK(g.note("n", 2) == NoteSave::Saved, "saved");
    g.host.writeThrows = true;
    g.add(0, "x");
    g.host.turn(true);
    CHECK_EQ(g.host.lines.size(), 1, "one line");
    CHECK(g.host.queued.empty(), "no retry on its own");
    g.host.writeThrows = false;
    g.store.flushForQuit();
    CHECK(g.stored().find("\"at\":3") != std::string::npos, "quitting saves them");

    g_context = "a failed delete";
    Fixture h;
    CHECK(h.note("n", 2) == NoteSave::Saved, "saved");
    h.host.writeThrows = true;
    CHECK(h.store.remove(kA, h.store.notesOf(kA)[0].id) == NoteSave::Failed, "said so");
    CHECK_TEXT(h.shown(), "ab[n]cd");
}

void testUnreadable() {
    g_context = "a newer version's notes";
    Fixture f;
    const std::string newer = "{\"v\":2,\"notes\":\"?\"}";
    f.host.lists[1].property = newer;
    CHECK_TEXT(f.shown(), "abcd");
    CHECK(f.store.allowed(kA) == NotesAllowed::Unreadable, "none can be added");
    CHECK_EQ(f.store.beginDraft(kA, 0), 0, "nor a draft");
    f.add(0, "x");
    CHECK_TEXT(f.shown(), "xabcd");
    f.host.turn(true);
    f.store.flushForQuit();
    CHECK_TEXT(f.stored(), newer);
    CHECK_EQ(f.host.writes + f.host.removes, 0, "never written");
    CHECK_EQ(f.host.lines.size(), 1, "one line");
}

// The property as a session before this one left it, one note above c.
std::string storedAboveC() {
    Fixture f;
    f.note("n", 2);
    return f.stored();
}

void testFirstEventBeforeShow() {
    const std::string property = storedAboveC();
    g_context = "an event before the first show";
    Fixture added;
    added.host.lists[1].property = property;
    added.add(0, "xy");
    CHECK_TEXT(added.shown(), "xyab[n]cd");
    Fixture removed;
    removed.host.lists[1].property = property;
    removed.remove(2);
    CHECK_TEXT(removed.shown(), "ab[n]d");
    Fixture cleared;
    cleared.host.lists[1].property = property;
    cleared.clear();
    CHECK_TEXT(cleared.shown(), "[n]");
    cleared.add(0, "qabcd");
    CHECK_TEXT(cleared.shown(), "qab[n]cd");
    Fixture reordered;
    reordered.host.lists[1].property = property;
    reordered.host.lists[1].tracks = Fixture::keysOf("dcba");
    const size_t order[] = {3, 2, 1, 0};
    reordered.store.itemsReordered(kA, order, 4);
    CHECK_TEXT(reordered.shown(), "d[n]cba");

    g_context = "and the list had changed before that too";
    Fixture stale;
    stale.host.lists[1].property = property;
    stale.host.lists[1].tracks = Fixture::keysOf("zzcab");
    stale.add(5, "y");
    CHECK_TEXT(stale.shown(), "zz[n]caby");

    // The same count, so only the tracks tell. Each starts from the stored abcd, a note above c.
    const auto was = [&property](const std::string &letters, const std::function<void(Fixture &)> &change) {
        Fixture f;
        f.host.lists[1].property = property;
        f.host.lists[1].tracks = Fixture::keysOf(letters);
        change(f);
        return f.shown();
    };
    g_context = "reordered unheard, then the first event";
    CHECK_TEXT(was("dcba", [](Fixture &f) { f.add(4, "y"); }), "d[n]cbay");
    CHECK_TEXT(was("dcba", [](Fixture &f) { f.add(0, "y"); }), "yd[n]cba");
    CHECK_TEXT(was("dcba", [](Fixture &f) { f.remove(0); }), "[n]cba");
    CHECK_TEXT(was("dcba", [](Fixture &f) { f.remove(2); }), "d[n]ca");
    CHECK_TEXT(was("dcba", [](Fixture &f) { f.reorder({1, 0, 2, 3}); }), "[n]cdba");
    CHECK_TEXT(was("dcba", [](Fixture &f) { f.replace(3, 'y'); }), "d[n]cby");
    g_context = "not reordered: the change itself takes a track beside a note";
    CHECK_TEXT(was("abcd", [](Fixture &f) { f.remove(2); }), "ab[n]d");
    CHECK_TEXT(was("abcd", [](Fixture &f) { f.remove(1); }), "a[n]cd");
    CHECK_TEXT(was("abcd", [](Fixture &f) { f.add(2, "y"); }), "aby[n]cd");
    CHECK_TEXT(was("abcd", [](Fixture &f) { f.replace(2, 'y'); }), "ab[n]yd");
    CHECK_TEXT(was("abcd", [](Fixture &f) {
        f.host.lists[1].tracks = Fixture::keysOf("ad");
        f.store.itemsRemoved(kA, [](size_t i) { return i == 1 || i == 2; }, 4);
    }), "a[n]d");
    g_context = "every path changed unheard, then the first event";
    CHECK_TEXT(was("pqrs", [](Fixture &f) { f.add(0, "y"); }), "ypq[n]rs");
    CHECK_TEXT(was("pqrs", [](Fixture &f) { f.remove(0); }), "q[n]rs");

    g_context = "shown first, unchanged";
    Fixture shown;
    shown.host.lists[1].property = property;
    CHECK_TEXT(shown.shown(), "ab[n]cd");
    CHECK(shown.host.queued.empty(), "nothing to write");

    g_context = "shown first, sorted meanwhile";
    Fixture sorted;
    sorted.host.lists[1].property = property;
    sorted.host.lists[1].tracks = Fixture::keysOf("dcba");
    CHECK_TEXT(sorted.shown(), "d[n]cba");
    sorted.host.turn(true);
    CHECK(sorted.stored().find("\"at\":1") != std::string::npos, "and saved");

    g_context = "a property that comes after the first events";
    Fixture restored;
    restored.add(0, "x");
    restored.remove(0);
    restored.host.lists[1].property = property;
    CHECK_TEXT(restored.shown(), "ab[n]cd");
}

void testUndo() {
    g_context = "undo of a remove, as the host does it";
    Fixture f;
    f.note("n", 2);
    f.note("e", 4);
    f.host.turn();
    f.remove(2);
    f.host.turn();
    CHECK_TEXT(f.shown(), "ab[n]d[e]");
    f.clear();
    f.add(0, "abcd");
    CHECK_TEXT(f.shown(), "ab[n]cd[e]");
    f.host.turn();
    CHECK_TEXT(f.shown(), "ab[n]cd[e]");

    g_context = "nine edits of one repeated track, each undone";
    Fixture nine;
    nine.host.lists[1].tracks = Fixture::keysOf(std::string(20, 'a'));
    nine.note("n", 12);
    nine.host.turn();
    for (int i = 0; i < 9; i++) {
        nine.remove(0);
        nine.host.turn();
    }
    CHECK_TEXT(nine.shown(), "aaa[n]aaaaaaaa");
    for (size_t at = 4; at <= 12; at++) {
        nine.clear();
        nine.add(0, std::string(at + 8, 'a'));
        nine.host.turn();
        CHECK_TEXT(nine.shown(), std::string(at, 'a') + "[n]aaaaaaaa");
    }

    g_context = "a note deleted meanwhile stays deleted";
    CHECK(f.store.remove(kA, f.store.notesOf(kA)[0].id) == NoteSave::Saved, "deleted");
    f.clear();
    f.add(0, "abd");
    CHECK_TEXT(f.shown(), "abd[e]");

    g_context = "an event nobody told of";
    Fixture missed;
    missed.note("n", 2);
    missed.host.lists[1].tracks = Fixture::keysOf("xyzabcd");
    CHECK_TEXT(missed.shown(), "xyzab[n]cd");
}

void testDraftsAndRoles() {
    g_context = "a draft moves and isn't shown or saved";
    Fixture f;
    f.note("n", 1);
    const uint64_t draft = f.store.beginDraft(kA, 3);
    CHECK(draft != 0, "begun");
    f.add(0, "xy");
    CHECK_TEXT(f.shown(), "xya[n]bcd");
    f.host.turn(true);
    CHECK(f.stored().find("\"text\":\"\"") == std::string::npos, "not in the property");
    CHECK(f.store.edit(kA, draft, " ", "plain") == NoteSave::Refused, "blank text is refused");
    CHECK(f.store.edit(kA, draft, "new", "plain") == NoteSave::Saved, "saved");
    CHECK_TEXT(f.shown(), "xya[n]bc[new]d");

    g_context = "a dropped draft leaves nothing";
    Fixture dropped;
    dropped.store.dropDraft(kA, dropped.store.beginDraft(kA, 0));
    dropped.add(0, "x");
    dropped.host.turn(true);
    dropped.store.flushForQuit();
    CHECK_EQ(dropped.host.writes + dropped.host.removes, 0, "no property call");

    g_context = "the playlist goes while a note is written";
    const uint64_t orphan = f.store.beginDraft(kA, 0);
    f.host.lists.erase(1);
    f.store.playlistsRemoved();
    CHECK(f.store.edit(kA, orphan, "text", "plain") == NoteSave::Gone, "said so");
    f.host.turn(true);
    f.store.flushForQuit();

    g_context = "the Browser";
    Fixture browser;
    browser.host.lists[1].property = storedAboveC();
    browser.host.lists[1].role = true;
    CHECK_TEXT(browser.shown(), "abcd");
    browser.add(0, "x");
    CHECK(browser.store.allowed(kA) == NotesAllowed::NotHere, "takes no note");
    CHECK_EQ(browser.host.reads, 0, "never read");

    g_context = "a playlist that becomes the Browser";
    Fixture turned;
    turned.note("n", 2);
    const std::string kept = turned.stored();
    turned.add(0, "x");  // not saved yet
    turned.host.lists[1].role = true;
    turned.clear();
    turned.add(0, "pqr");
    CHECK(turned.store.notesOf(kA).empty(), "shows none");
    turned.host.turn(true);
    turned.host.turn(true);
    turned.store.flushForQuit();
    CHECK_TEXT(turned.stored(), kept);
    Fixture idle;
    idle.note("n", 2);
    idle.add(0, "x");
    idle.host.lists[1].role = true;  // and no event after that
    idle.host.turn(true);
    CHECK_TEXT(idle.stored(), kept);
    idle.host.lists[1].role = false;
    CHECK_TEXT(idle.shown(), "xab[n]cd");

    Fixture back;  // the Browser for a while, and not when the places are saved
    back.note("n", 2);
    back.host.lists[1].role = true;
    back.clear();
    back.add(0, "pqr");
    back.host.lists[1].role = false;
    back.store.flushForQuit();
    CHECK_TEXT(back.stored(), kept);

    g_context = "one playlist's notes aren't another's";
    Fixture two;
    two.host.lists[2].tracks = Fixture::keysOf("ab");
    two.note("n", 1);
    CHECK(two.store.notesOf(kB).empty(), "none there");

    g_context = "full";
    Fixture full;
    for (size_t i = 0; i < kMaxNotes; i++) full.note("n", 0);
    CHECK(full.store.allowed(kA) == NotesAllowed::Full, "said so");
}

void testMove() {
    g_context = "move";
    Fixture f;
    f.note("n", 1);
    const uint64_t id = f.store.notesOf(kA)[0].id;
    CHECK(f.store.canMove(kA, id, true, [](size_t) { return false; }), "up");
    CHECK(f.store.move(kA, id, true, [](size_t) { return false; }) == NoteSave::Saved, "moved");
    CHECK(!f.store.canMove(kA, id, true, [](size_t) { return false; }), "no further");
    CHECK_TEXT(f.shown(), "[n]abcd");
    CHECK(f.stored().find("\"at\":0") != std::string::npos, "saved at once");
    f.clear();
    f.add(0, "abcd");
    CHECK_TEXT(f.shown(), "[n]abcd");
}

void testSticky() {
    g_context = "a sticky note's look and place";
    Fixture f;
    const uint64_t id = f.store.beginDraft(kA, 1, true, true);
    CHECK(f.store.edit(kA, id, "n", "sticky") == NoteSave::Saved, "written over a track");
    CHECK(f.store.notesOf(kA)[0].over, "it lies over it");
    CHECK(f.store.setLook(kA, id, {4, 300, true}) == NoteSave::Saved, "resized");
    CHECK(f.stored().find("\"width\":300") != std::string::npos, "saved at once");
    f.clear();
    f.add(0, "abcd");
    CHECK(f.store.notesOf(kA)[0].at == 1 && f.store.notesOf(kA)[0].look == (NoteLook{4, 300, true}), "kept over an undo");
    CHECK(f.store.setOver(kA, id, false) == NoteSave::Saved && !f.store.notesOf(kA)[0].over, "back in a row");
    CHECK(f.store.edit(kA, id, "n", "plain") == NoteSave::Saved, "plain");
    CHECK(f.store.setOver(kA, id, true) == NoteSave::Refused, "which lies over nothing");
    CHECK(f.store.setLook(kA, 9999, {}) == NoteSave::Gone, "no such note");
    CHECK(f.store.setOver(kA, 9999, true) == NoteSave::Gone, "nor to lie over one");
}

}  // namespace

int main() {
    testNoNotes();
    testWrites();
    testFailures();
    testUnreadable();
    testFirstEventBeforeShow();
    testUndo();
    testDraftsAndRoles();
    testMove();
    testSticky();
    TEST_MAIN_END();
}
