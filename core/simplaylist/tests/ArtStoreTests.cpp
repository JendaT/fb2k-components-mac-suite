//
//  ArtStoreTests.cpp
//  foo_simplaylist_mac
//
//  The local art store over files in memory, and the table of what an answer does to it. What the disk itself has a say in
//  is in the component's ArtStoreDiskTests. The files of fixtures/art-store are what users' disks hold already: never
//  record them again.
//

#include "TestHarness.h"
#include "common/tests/Fakes.h"
#include "simplaylist/ArtStore.h"

#include <fstream>
#include <iterator>
#include <sstream>
#include <string>
#include <vector>

using namespace jl::simplaylist;
using namespace jl::simplaylist::art;

namespace {

constexpr char kDirectory[] = "/profile/layout/art";

struct Lines final : jl::Log {
    std::vector<std::string> lines;
    void line(std::string_view text) override { lines.emplace_back(text); }
};

ArtStore::Limits openLimits() {
    ArtStore::Limits limits;
    limits.minFreeBytes = 0;
    return limits;
}

struct Box {
    std::shared_ptr<jl::ManualClock> clock = std::make_shared<jl::ManualClock>();
    std::shared_ptr<jl::ManualExecutor> executor = std::make_shared<jl::ManualExecutor>(clock);
    std::shared_ptr<jl::MemoryFiles> files = std::make_shared<jl::MemoryFiles>(clock);
    std::shared_ptr<Lines> log = std::make_shared<Lines>();
    jl::ShutdownGate gate;
    QuitGateOf<jl::ShutdownGate> quit{gate};
    std::vector<std::string> made;
    ArtStore store;

    explicit Box(ArtStore::Limits limits = openLimits())
        : store(kDirectory, limits, quit, {files, executor, clock, log, 77, [this](const std::string &d) { made.push_back(d); }}) {
        files->addFolder("/profile");
    }
    void deletes() { executor->runLane("simplaylist.artstore.deletes"); }
    size_t inside() { return gate.waitForDrain(jl::Millis(0)); }
};

ArtEntry image(size_t length, uint64_t hash = 7, ArtKind kind = ArtKind::Jpeg, uint8_t fill = 0x5A) {
    ArtEntry entry;
    entry.kind = kind;
    entry.sourceHash = hash;
    entry.payload = std::make_shared<const jl::Bytes>(length, fill);
    return entry;
}

std::string keyOf(int i) { return artStoreKey(("mac-volume://A/" + std::to_string(i) + ".flac").c_str(), 0); }

std::string fileText(const std::string &path) {
    std::ifstream file(path, std::ios::binary);
    return std::string(std::istreambuf_iterator<char>(file), std::istreambuf_iterator<char>());
}

void testKeys() {
    g_context = "keys";
    CHECK(artStoreKey("mac-volume://AAAA-1/music/a.flac", 0) == artStoreKey("mac-volume://BBBB-2/music/a.flac", 0),
          "two UUIDs of one share give one key");
    CHECK(artStoreKey("mac-volume://AAAA-1/music/a.flac", 0) == "v:music/a.flac#0", "the form");
    CHECK(artStoreKey("mac-volume://AAAA-1/music/a.flac", 0) != artStoreKey("mac-volume://AAAA-1/music/a.flac", 1),
          "a subsong is its own cover");
    CHECK(artStoreKey("mac-volume://AAAA-1/music/a.cue", 12) == "v:music/a.cue#12", "with its number");
    CHECK(artStoreKey("file:///Music/a.flac", 0) == "f:/Music/a.flac#0", "file:// keeps its path as it is");
    CHECK(artStoreKey("file:///Music/a%20b.flac", 0) == "f:/Music/a%20b.flac#0", "with nothing decoded");
    CHECK(artStoreKey("tidal://track/1", 0) == "o:tidal://track/1#0", "any other scheme, whole");
    CHECK(artStoreKey("/Music/a.flac", 0) == "o:/Music/a.flac#0", "a bare path");
    CHECK(artStoreKey("mac-volume://no-slash", 0) == "o:mac-volume://no-slash#0", "a volume with no path has nothing to drop");
    CHECK(artStoreKey(nullptr, 0) == "o:#0", "no path");

    // e + combining acute against the one code point: two names, as the disk has them.
    const std::string nfd = artStoreKey("mac-volume://A/caf\x65\xCC\x81.flac", 0);
    const std::string nfc = artStoreKey("mac-volume://A/caf\xC3\xA9.flac", 0);
    CHECK(nfd == "v:caf\x65\xCC\x81.flac#0", "NFD bytes stay");
    CHECK(nfd != nfc, "and aren't folded into NFC");
}

void testOldStore() {
    g_context = "a store from an earlier version";
    const std::string fixture = std::string(JL_FIXTURES) + "/art-store";
    std::istringstream index(fileText(fixture + "/index.tsv"));
    Box box, fresh;
    int rows = 0;
    for (std::string line; std::getline(index, line); rows++) {
        std::vector<std::string> f;
        std::istringstream fields(line);
        for (std::string field; std::getline(fields, field, '\t');) f.push_back(field);
        CHECK_EQ(f.size(), 8, "the fixture's columns");
        const std::string text = fileText(fixture + "/" + f[3]);
        const std::string path = std::string(kDirectory) + "/" + f[3];
        box.files->addFile(path, text);
        const std::string key = artStoreKey(f[0].c_str(), (uint32_t)std::stoul(f[1]));
        CHECK(key == f[2], "the key");
        CHECK(box.store.pathForTesting(key) == path, "the file's name");
        bool corrupt = false;
        const std::optional<ArtEntry> entry = box.store.read(key, &corrupt);
        CHECK(entry && !corrupt, "it reads");
        if (!entry) continue;
        CHECK_EQ((int)entry->kind, std::stoi(f[4]), "its kind");
        CHECK(entry->noArtSeen == (f[5] == "1"), "its flag");
        CHECK(entry->sourceHash == std::stoull(f[6], nullptr, 16), "its source");
        CHECK_EQ(entry->payload ? entry->payload->size() : 0, std::stoull(f[7]), "its image");
        CHECK(fresh.store.write(key, *entry), "written");
        CHECK(fresh.files->textAt(path) == text, "to the byte");
    }
    CHECK_EQ(rows, 4, "a JPEG, a PNG, one with the flag, and no art");
}

void testHeader() {
    g_context = "the header";
    Box box;
    CHECK(box.store.write(keyOf(1), image(3, 0x1122334455667788ull, ArtKind::Png)), "written");
    const std::string text = box.files->textAt(box.store.pathForTesting(keyOf(1))).value_or("");
    CHECK(text.substr(0, 16) == std::string("SPA1\x02\0\0\0\x88\x77\x66\x55\x44\x33\x22\x11", 16), "magic, kind, flags, and the hash low byte first");
    CHECK_EQ(text.size(), 27, "24 bytes and the image");
    CHECK(text.substr(24) == "ZZZ", "as it came");
    CHECK(box.made == std::vector<std::string>{kDirectory}, "the directory was made, and said so");
    CHECK(box.store.write(keyOf(2), ArtEntry{}), "written");
    CHECK_EQ(box.made.size(), 1, "once");
    CHECK(!box.store.header(keyOf(3)), "nothing there");
    box.files->addFile(box.store.pathForTesting(keyOf(3)), "SPA1");
    CHECK(!box.store.header(keyOf(3)), "nor in a stub");
}

void testUnsound() {
    g_context = "files that aren't sound";
    Box box;
    const std::string path = box.store.pathForTesting(keyOf(1));
    CHECK(box.store.write(keyOf(1), image(100)), "written");
    const std::string good = *box.files->textAt(path);
    for (const size_t at : {0, 4, 6, 7, 16, 24, 123}) {
        std::string bad = good;
        bad[at] ^= 0x40;
        box.files->addFile(path, bad);
        bool corrupt = false;
        CHECK(!box.store.read(keyOf(1), &corrupt) && corrupt, "one byte is enough");
        CHECK(!box.files->exists(path), "and it goes");
    }
    box.files->addFile(path, good + std::string(16 << 20, 'x'));
    bool corrupt = false;
    CHECK(!box.store.read(keyOf(1), &corrupt) && corrupt && !box.files->exists(path), "so does one over 16 MiB");
    box.files->addFolder(path);
    corrupt = false;
    CHECK(!box.store.read(keyOf(1), &corrupt) && corrupt, "a folder in its name is no entry");
    CHECK(box.files->exists(path), "nor the store's to delete");
    box.store.remove(keyOf(1));
    CHECK(box.files->exists(path), "whoever asks");
}

// No descriptors left, a permission: the file may be fine, and one that opens but can't be read isn't.
void testUnreadable() {
    g_context = "a file that doesn't read";
    Box box;
    const std::string path = box.store.pathForTesting(keyOf(1));
    CHECK(box.store.write(keyOf(1), image(100)), "written");
    box.files->failCall(1);
    box.files->failCall(3);
    bool corrupt = false;
    CHECK(!box.store.read(keyOf(1), &corrupt) && !corrupt, "one that doesn't open is a miss");
    CHECK(box.files->exists(path), "and stays");
    CHECK(box.store.read(keyOf(1)).has_value(), "to be read again");
    box.files->failCall(1);
    CHECK(!box.store.read(keyOf(1), &corrupt) && corrupt, "one that opens and doesn't read is unsound");
    CHECK(!box.files->exists(path), "and goes");
}

void testTouch() {
    g_context = "a hit counts as a use";
    Box box;
    const std::string path = box.store.pathForTesting(keyOf(1));
    const auto modified = [&] { return box.files->stat(path).value().modified; };
    CHECK(box.store.write(keyOf(1), image(10)), "written");
    const jl::WallTime written = modified();
    box.clock->advance(std::chrono::hours(24));
    CHECK(box.store.read(keyOf(1)) && modified() == written, "not within a day");
    box.clock->advance(std::chrono::seconds(1));
    CHECK(box.store.header(keyOf(1)) && modified() == written, "nor for a look at the header");
    CHECK(box.store.read(keyOf(1)) && modified() == box.clock->wall(), "after it, yes");
}

void testSweep() {
    g_context = "sweep";
    ArtStore::Limits limits = openLimits();
    limits.maxBytes = limits.floorBytes = 40960;
    Box box(limits);
    for (int i = 0; i < 12; i++) {
        CHECK(box.store.write(keyOf(i), image(100)), "written");  // a block each
        box.clock->advance(std::chrono::minutes(1));
    }
    CHECK_EQ(box.store.bytesOnDisk(), 12 * 4096, "blocks, not bytes");
    const std::string directory = kDirectory;
    box.files->addFile(directory + "/0123.tmp", "a");
    box.files->addFile(directory + "/.jl-0123.tmp", "a");
    box.files->addFile(directory + "/notes.txt", "a");
    box.files->addFile(directory + ".trash.1.2/a.art", "a");
    box.files->addFolder(directory + ".trash.1.3/inner");
    box.files->addFile("/profile/elsewhere/kept.art", "a");
    box.files->addLink(directory + ".trash.1.4", "/profile/elsewhere");
    box.files->addFile("/profile/layout/art.other", "a");

    box.store.sweep();
    CHECK(!box.files->exists(directory + "/0123.tmp") && !box.files->exists(directory + "/.jl-0123.tmp"), "temp files go at once");
    CHECK(box.files->exists(box.store.pathForTesting(keyOf(0))) && box.files->exists(directory + ".trash.1.2/a.art"), "the bulk doesn't");
    box.deletes();
    for (int i = 0; i < 12; i++) CHECK(box.files->exists(box.store.pathForTesting(keyOf(i))) == (i >= 3), "the oldest, down to 90% of the cap");
    CHECK(!box.files->exists(directory + ".trash.1.2"), "a clear's leftovers go");
    CHECK(box.files->exists(directory + ".trash.1.3/inner"), "a folder in them doesn't, nor what holds it");
    CHECK(box.files->exists("/profile/elsewhere/kept.art"), "nor what a link of that name points at");
    CHECK(box.files->exists(directory + "/notes.txt") && box.files->exists("/profile/layout/art.other"), "nor anybody else's");
    CHECK_EQ(box.inside(), 0, "no place is kept");
}

void testSweepWithoutFreeSpace() {
    g_context = "sweep: a disk that won't say what's free";
    ArtStore::Limits limits = openLimits();
    limits.maxBytes = limits.floorBytes = 4096;
    Box box(limits);
    for (int i = 0; i < 4; i++) CHECK(box.store.write(keyOf(i), image(100)), "written");
    box.files->failCall(2);  // after the list
    box.store.sweep();
    box.deletes();
    CHECK_EQ(box.store.bytesOnDisk(), 4 * 4096, "evicts nothing");
}

void testClear() {
    g_context = "clear";
    Box box;
    for (int i = 0; i < 3; i++) CHECK(box.store.write(keyOf(i), image(100)), "written");
    box.files->addFile(std::string(kDirectory) + ".trash.77.0/a.art", "a");
    box.store.clear();
    const std::string trash = std::string(kDirectory) + ".trash.77.1";
    CHECK(box.files->exists(trash), "renamed, past a name that's taken");
    CHECK_EQ(box.store.bytesOnDisk(), 0, "empty at once");
    CHECK_EQ(box.made.size(), 2, "the new directory says so too");
    CHECK(box.store.write(keyOf(1), image(5)), "and in use");
    box.deletes();
    CHECK(!box.files->exists(trash), "the old one goes later");
    CHECK(box.store.read(keyOf(1)).has_value(), "the new row stays");
}

void testQuit() {
    g_context = "a quit";
    ArtStore::Limits limits = openLimits();
    limits.maxEntries = 1;
    Box box(limits);
    for (int i = 0; i < 4; i++) CHECK(box.store.write(keyOf(i), image(100)), "written");
    const auto before = [&] { return box.files->paths(); };
    box.store.sweep();
    const std::vector<std::string> paths = before();
    box.gate.beginShutdown();
    CHECK_EQ(box.inside(), 0, "queued deletes hold no place");
    box.deletes();
    CHECK(before() == paths, "and delete nothing once it has begun");
    CHECK(!box.store.write(keyOf(9), image(1)) && !box.store.replace(keyOf(0), image(1)), "no write");
    box.store.setNoArtSeen(keyOf(0), true);
    box.store.sweep();
    box.store.clear();
    box.deletes();
    CHECK(before() == paths, "nothing's changed");
    const std::optional<ArtEntry> entry = box.store.read(keyOf(0));
    CHECK(entry && !entry->noArtSeen, "a read still works");
}

void testRefused() {
    g_context = "a disk that refuses";
    Box box;
    CHECK(box.store.write(keyOf(1), image(10)), "written");
    box.files->setFreeSpace(5);
    CHECK(!box.store.replace(keyOf(1), image(20)), "too little room");
    CHECK(!box.files->exists(box.store.pathForTesting(keyOf(1))), "what it was to replace goes");
    CHECK(!box.store.write(keyOf(2), image(20)), "again");
    CHECK_EQ(box.log->lines.size(), 1, "one line");
    CHECK(box.log->lines[0].starts_with("album art cache isn't saving to disk: "), "that says so");

    Box unreadable;
    unreadable.files->failCall(3);  // after two tries at the directory
    CHECK(!unreadable.store.write(keyOf(1), image(10)), "free space unknown");
    CHECK(unreadable.log->lines == std::vector<std::string>{"album art cache isn't saving: can't read the disk's free space"}, "its line");

    Box full(ArtStore::Limits{});
    full.files->setFreeSpace((2ull << 30) - 1);
    CHECK(!full.store.write(keyOf(1), image(10)), "under the guard");
    CHECK(full.log->lines == std::vector<std::string>{"album art cache isn't saving: under 2 GiB free on the disk"}, "its line");
    full.files->setFreeSpace(2ull << 30);
    CHECK(full.store.write(keyOf(1), image(10)), "at it is enough");
}

void testFlag() {
    g_context = "the flag byte";
    Box box;
    CHECK(box.store.write(keyOf(1), image(10)), "written");
    const std::string before = *box.files->textAt(box.store.pathForTesting(keyOf(1)));
    box.store.setNoArtSeen(keyOf(1), true);
    std::string after = *box.files->textAt(box.store.pathForTesting(keyOf(1)));
    CHECK(after[5] == 1 && box.store.header(keyOf(1))->noArtSeen && box.store.read(keyOf(1))->noArtSeen, "set");
    after[5] = 0;
    CHECK(after == before, "and nothing else");
    box.store.setNoArtSeen(keyOf(1), false);
    CHECK(*box.files->textAt(box.store.pathForTesting(keyOf(1))) == before, "cleared");
    box.store.setNoArtSeen(keyOf(2), true);
    CHECK(!box.files->exists(box.store.pathForTesting(keyOf(2))), "no file, none made");
}

void testCapFormula() {
    g_context = "the cap";
    const ArtStore::Limits limits;
    const uint64_t GiB = 1ull << 30;
    const uint64_t MiB = 1ull << 20;
    CHECK_EQ(artStoreCap(100 * GiB, 0, limits), GiB, "a roomy disk stops at 1 GiB");
    CHECK_EQ(artStoreCap(11 * GiB, 0, limits), GiB, "11 GiB free would be 1.1, so 1 GiB");
    CHECK_EQ(artStoreCap(5 * GiB, 0, limits), 5 * GiB / 10, "5 GiB free: a tenth");
    CHECK_EQ(artStoreCap(5 * GiB, GiB, limits), 6 * GiB / 10, "what the store holds counts as free");
    CHECK_EQ(artStoreCap(100 * MiB, 0, limits), 128 * MiB, "the floor");
    CHECK_EQ(artStoreCap(0, 0, limits), 128 * MiB, "even with nothing free");
}

void testDecisionTable() {
    g_context = "what an answer does";
    const uint64_t kHash = 42;
    const ArtStored none;
    ArtStored image;
    image.present = true;
    image.kind = ArtKind::Jpeg;
    image.sourceHash = kHash;
    ArtStored imageFlagged = image;
    imageFlagged.noArtSeen = true;
    ArtStored noArt;
    noArt.present = true;
    noArt.kind = ArtKind::NoArt;

    const struct {
        ArtAnswer answer;
        bool reachable;
        ArtStored stored;
        uint64_t hash;
        bool seenThisSession;
        ArtDecision::Write write;
        ArtDecision::Show show;
        const char *what;
    } kRows[] = {
        {ArtAnswer::Image, true, none, kHash, false, ArtDecision::WriteImage, ArtDecision::Image, "image, nothing stored"},
        {ArtAnswer::Image, true, image, kHash, false, ArtDecision::None, ArtDecision::Keep, "image, same hash"},
        {ArtAnswer::Image, true, imageFlagged, kHash, false, ArtDecision::ClearSeen, ArtDecision::Keep, "image, same hash, flag set"},
        {ArtAnswer::Image, true, imageFlagged, kHash, true, ArtDecision::ClearSeen, ArtDecision::Keep, "also when set this session"},
        {ArtAnswer::Image, true, image, kHash + 1, false, ArtDecision::WriteImage, ArtDecision::Image, "image, another hash"},
        {ArtAnswer::Image, true, imageFlagged, kHash + 1, false, ArtDecision::WriteImage, ArtDecision::Image, "another hash, flag set"},
        {ArtAnswer::Image, true, noArt, kHash, false, ArtDecision::WriteImage, ArtDecision::Image, "image, no art stored"},
        {ArtAnswer::Image, false, none, kHash, false, ArtDecision::WriteImage, ArtDecision::Image, "an image needs no reachability"},
        {ArtAnswer::NotFound, true, none, 0, false, ArtDecision::WriteNoArt, ArtDecision::Negative, "not found, nothing stored"},
        {ArtAnswer::NotFound, true, noArt, 0, false, ArtDecision::None, ArtDecision::Keep, "not found, no art stored"},
        {ArtAnswer::NotFound, true, image, 0, false, ArtDecision::SetSeen, ArtDecision::Keep, "not found, image: the first"},
        {ArtAnswer::NotFound, true, imageFlagged, 0, true, ArtDecision::None, ArtDecision::Keep, "the second, this session"},
        {ArtAnswer::NotFound, true, imageFlagged, 0, false, ArtDecision::WriteNoArt, ArtDecision::Negative, "the second, an earlier launch"},
        {ArtAnswer::NotFound, false, none, 0, false, ArtDecision::None, ArtDecision::RetryLater, "not reachable, nothing stored"},
        {ArtAnswer::NotFound, false, image, 0, false, ArtDecision::None, ArtDecision::Keep, "not reachable, image"},
        {ArtAnswer::NotFound, false, imageFlagged, 0, false, ArtDecision::None, ArtDecision::Keep, "not reachable, image, flag set"},
        {ArtAnswer::NotFound, false, noArt, 0, false, ArtDecision::None, ArtDecision::Keep, "not reachable, no art"},
        {ArtAnswer::Failed, true, none, 0, false, ArtDecision::None, ArtDecision::RetryLater, "failed, nothing stored"},
        {ArtAnswer::Failed, false, none, 0, false, ArtDecision::None, ArtDecision::RetryLater, "failed and not reachable"},
        {ArtAnswer::Failed, true, image, 0, false, ArtDecision::None, ArtDecision::Keep, "failed, image"},
        {ArtAnswer::Failed, true, imageFlagged, 0, false, ArtDecision::None, ArtDecision::Keep, "failed, image, flag set"},
        {ArtAnswer::Failed, true, noArt, 0, false, ArtDecision::None, ArtDecision::Keep, "failed, no art"},
        {ArtAnswer::Aborted, true, none, 0, false, ArtDecision::None, ArtDecision::Keep, "aborted, nothing stored"},
        {ArtAnswer::Aborted, true, image, 0, false, ArtDecision::None, ArtDecision::Keep, "aborted, image"},
        {ArtAnswer::Aborted, true, imageFlagged, 0, false, ArtDecision::None, ArtDecision::Keep, "aborted, image, flag set"},
        {ArtAnswer::Aborted, true, noArt, 0, false, ArtDecision::None, ArtDecision::Keep, "aborted, no art"},
    };
    for (const auto &row : kRows) {
        const ArtDecision decision = decideArtAction(row.answer, row.reachable, row.stored, row.hash, row.seenThisSession);
        CHECK(decision.write == row.write, row.what);
        CHECK(decision.show == row.show, row.what);
    }
}

}  // namespace

int main() {
    testKeys();
    testOldStore();
    testHeader();
    testUnsound();
    testUnreadable();
    testTouch();
    testSweep();
    testSweepWithoutFreeSpace();
    testClear();
    testQuit();
    testRefused();
    testFlag();
    testCapFormula();
    testDecisionTable();
    TEST_MAIN_END();
}
