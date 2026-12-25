//
//  CachedLayoutsTests.cpp
//  foo_simplaylist_mac
//
//  The LRU and its files, over files in memory and a lane that runs when it's told to. Tests/GroupCacheStoreTests.mm has
//  the same store over a disk and a real queue.
//

#include "../CachedLayouts.h"
#include "../LayoutFile.h"
#include "TestHarness.h"
#include "common/tests/Fakes.h"

using namespace jl;
using namespace jl::simplaylist;
using Freshness = LayoutFreshness;
using BuiltWrite = CachedLayouts::BuiltWrite;

namespace {

const char kLane[] = "simplaylist.layoutcache";
const std::string kFolder = "/profile/simplaylist_layout";
const std::string kSpec = std::string("H\0S\0" "1", 5);

PlaylistRef refNumbered(int n) {
    PlaylistRef ref;
    ref.bytes[0] = ref.bytes[15] = (std::uint8_t)(n + 1);
    return ref;
}

GroupLayoutPtr layoutOf(std::size_t itemCount, std::uint64_t fingerprint = 1, const std::string &spec = kSpec) {
    std::vector<std::int64_t> starts;
    std::vector<std::string> headers;
    std::vector<double> durations;
    for (std::size_t i = 0; i < itemCount; i += 5) {
        starts.push_back((std::int64_t)i);
        headers.push_back("Album " + std::to_string(i));
        durations.push_back(120.5);
    }
    GroupLayout layout = makeGroupLayout(itemCount, itemCount, starts, headers);
    layout.groupDurations = durations;
    layout.specKey = spec;
    layout.fingerprint = fingerprint;
    return std::make_shared<const GroupLayout>(std::move(layout));
}

std::string fileOf(std::size_t itemCount) { return *layoutfile::encode(*layoutOf(itemCount)); }

struct Box {
    std::shared_ptr<ManualClock> clock = std::make_shared<ManualClock>();
    std::shared_ptr<ManualExecutor> executor = std::make_shared<ManualExecutor>(clock);
    std::shared_ptr<MemoryFiles> files = std::make_shared<MemoryFiles>(clock);
    ShutdownGate gate;
    std::vector<std::string> logged;
    std::vector<BuiltWrite> built;
    CachedLayouts::Limits limits;
    std::function<void()> beforeWrite;

    Box() { files->addFolder("/profile"); }
    std::unique_ptr<CachedLayouts> store() {
        CachedLayouts::Host host;
        host.files = files;
        host.executor = executor;
        host.clock = clock;
        host.enter = CachedLayouts::entering(gate);
        host.log = [this](const std::string &line) { logged.push_back(line); };
        CachedLayouts::Watch watch;
        watch.beforeWrite = [this] { if (beforeWrite) beforeWrite(); };
        watch.builtEnds = [this](std::size_t, BuiltWrite outcome) { built.push_back(outcome); };
        return std::make_unique<CachedLayouts>(kFolder, limits, std::move(host), std::move(watch));
    }
    void run() { executor->runLane(kLane); }
    static std::string path(const PlaylistRef &ref) { return kFolder + "/" + ref.toString() + ".json"; }
    bool has(const PlaylistRef &ref) const { return files->exists(path(ref)); }
};

std::uint64_t fingerprintOf(const std::optional<LayoutHit> &hit) { return hit ? hit->layout->fingerprint : 0; }

}  // namespace

int main() {
    const PlaylistRef a = refNumbered(1), b = refNumbered(2), c = refNumbered(3);

    {
        g_context = "a file outlives the store";
        Box box;
        {
            auto store = box.store();
            CHECK(!store->lookup(a, kSpec, 50, 1), "nothing yet");
            store->put(a, layoutOf(50), 7, 0);
            CHECK(!box.has(a), "main doesn't write");
            box.run();
            CHECK(box.has(a), "the first full layout goes to disk, its folder made for it");
            CHECK(box.files->textAt(Box::path(a)) == fileOf(50), "as it encodes");
            CHECK(!box.files->exists(kFolder + "/" + a.toString() + ".json.tmp"), "with no temp file left");
            CHECK(store->lookup(a, kSpec, 50, 7)->clean(), "clean at its epoch");
            CHECK(store->lookup(a, kSpec, 50, 8)->freshness == Freshness::OtherEpoch, "not at another");
        }
        auto store = box.store();
        const auto hit = store->lookup(a, kSpec, 50, 7);
        CHECK(hit && equalRaw(*hit->layout, *layoutOf(50)) && hit->layout->groupDurations == layoutOf(50)->groupDurations &&
                  hit->layout->specKey == kSpec && hit->layout->fingerprint == 1, "a later launch reads the same layout");
        CHECK(hit && hit->freshness == Freshness::FromFile, "never clean");
        CHECK(!store->lookup(a, "other", 50, 7), "another spec misses");
        CHECK(!store->lookup(a, kSpec, 51, 7), "another count misses");
        CHECK_EQ(store->counts().fileReads, 1, "read once");
        CHECK_DOUBLE_EQ(*store->staleAverageGroupSize(a), 5, "its average, whatever the spec");
        CHECK(!store->staleAverageGroupSize(b), "none for a playlist with nothing");
    }
    {
        g_context = "what isn't read";
        Box box;
        box.files->addFile(Box::path(a), "{");
        box.files->addFolder(Box::path(b));
        const std::string whole = fileOf(70);
        box.files->addFile(Box::path(c), whole);
        box.limits.syncDecodeCap = whole.size() - 1;
        auto store = box.store();
        CHECK(!store->lookup(a, kSpec, 50, 1), "a damaged file");
        CHECK(!store->lookup(b, kSpec, 50, 1), "a folder of its name");
        CHECK(!store->lookup(c, kSpec, 70, 1), "one over the cap");
        CHECK_EQ(store->counts().fileReads, 1, "which costs no read");
        box.limits.syncDecodeCap = whole.size();
        CHECK(box.store()->lookup(c, kSpec, 70, 1).has_value(), "one at it is fine");
    }
    {
        g_context = "a read the disk refuses";
        Box box;
        box.files->addFile(Box::path(a), fileOf(50));
        auto store = box.store();
        box.files->failCall(2, {ErrorKind::Denied, 13, "no"});  // after the look at its size
        CHECK(!store->lookup(a, kSpec, 50, 1), "a miss");
        CHECK_EQ(store->counts().fileReads, 1, "that counts as a read");
        CHECK(!store->holds(a), "with nothing kept");
        CHECK_DOUBLE_EQ(*store->staleAverageGroupSize(a), 5, "the next try reads it");
        CHECK_EQ(store->counts().fileReads, 1, "for an average, uncounted");
    }
    {
        g_context = "a file marked read-only";
        Box box;
        box.files->addFile(Box::path(a), fileOf(50));
        auto store = box.store();
        store->put(a, layoutOf(50, 2), 1, 0);
        box.files->failCall(2, {ErrorKind::Denied, 13, "no"});  // the rename onto it
        box.run();
        CHECK_EQ(fingerprintOf(box.store()->lookup(a, kSpec, 50, 1)), 2, "is replaced all the same");
        CHECK(!store->diskRefused() && store->counts().fileWrites == 1, "as any other");
        CHECK(!box.files->exists(kFolder + "/" + a.toString() + ".json.tmp"), "with no temp file left");
        store->put(b, layoutOf(50), 1, 0);
        box.files->failCall(2, {ErrorKind::Denied, 13, "no"});
        box.run();
        CHECK(store->diskRefused() && !box.has(b), "with no file there it's the disk that refuses");
    }
    {
        g_context = "when it writes";
        Box box;
        auto store = box.store();
        store->put(a, layoutOf(50), 1, 0);
        box.run();
        store->put(a, layoutOf(50), 2, 0);
        store->saveIfNeeded(a);
        box.run();
        CHECK_EQ(store->counts().fileWrites, 1, "no change, no write");
        store->put(a, layoutOf(50, 2), 2, 0);
        box.run();
        CHECK_EQ(store->counts().fileWrites, 1, "a change waits for a save point");
        store->saveIfNeeded(a);
        store->saveIfNeeded(a);
        box.run();
        CHECK_EQ(store->counts().fileWrites, 2, "which writes it once");
        GroupLayout part = *layoutOf(50, 3);
        part.detectedEnd = 40;
        store->put(a, std::make_shared<const GroupLayout>(part), 3, 0);
        store->put(a, nullptr, 3, 0);
        CHECK_EQ(fingerprintOf(store->lookup(a, kSpec, 50, 2)), 2, "only full layouts");
    }
    {
        g_context = "marks";
        Box box;
        auto store = box.store();
        const std::uint64_t read = store->markSequence();
        store->markDirty(a);
        CHECK(store->markedSince(a, read) && !store->markedSince(b, read), "that playlist");
        store->put(a, layoutOf(50), 5, read);
        CHECK(store->lookup(a, kSpec, 50, 5)->freshness == Freshness::Marked, "a put that read before the mark leaves it");
        CHECK(store->lookup(a, kSpec, 50, 6)->freshness == Freshness::Marked, "over another epoch too");
        store->put(a, layoutOf(50), 5, store->markSequence());
        CHECK(store->lookup(a, kSpec, 50, 5)->clean(), "one that read after it clears it");
        store->put(b, layoutOf(50), kNoMetadbEpoch, store->markSequence());
        CHECK(store->lookup(b, kSpec, 50, 1)->freshness == Freshness::OtherEpoch, "clean at no epoch");
        store->markDirty(c);
        store->sweep({a, b});
        store->put(c, layoutOf(50), 5, read);
        CHECK(store->lookup(c, kSpec, 50, 5)->clean(), "a sweep lets go of a gone playlist's");
    }
    {
        g_context = "what memory holds";
        Box box;
        box.limits.lruEntries = 2;
        auto store = box.store();
        store->put(a, layoutOf(50), 1, 0);
        store->put(b, layoutOf(50), 1, 0);
        store->put(c, layoutOf(50), 1, 0);
        CHECK_EQ(store->entryCount(), 3, "an entry stays while its write is on the way");
        box.run();
        store->put(c, layoutOf(50), 1, 0);
        CHECK(store->entryCount() == 2 && !store->holds(a) && store->holds(b), "then the oldest goes");
        store->put(b, layoutOf(50, 2), 1, 0);
        store->put(c, layoutOf(50), 1, 0);
        CHECK(store->lookup(a, kSpec, 50, 1).has_value(), "read again");
        CHECK(store->holds(b) && !store->holds(c), "a changed one is written first, and a saved one goes in its place");
        CHECK_EQ(fingerprintOf(box.store()->lookup(b, kSpec, 50, 1)), 1, "not written yet");
        box.run();
        CHECK_EQ(fingerprintOf(box.store()->lookup(b, kSpec, 50, 1)), 2, "then it is");

        // 10 groups, whose headers have 78 characters in all.
        CHECK_EQ(CachedLayouts::memoryBytes(*layoutOf(50)), 256 + 10 * 80 + 78, "about what one takes");
        GroupLayout discs = makeGroupLayout(4, 4, {0, 2}, {"M\xC3\xA1j", "\xF0\x9F\x8E\xB5"}, {0, 1, 2}, {"1", "2", ""});
        CHECK_EQ(CachedLayouts::memoryBytes(discs), 256 + 2 * 80 + 3 * 64 + 5 + 2, "a header's text by its UTF-16 length");

        Box tiny;
        tiny.limits.lruBytes = 1500;
        auto tight = tiny.store();
        tight->put(a, layoutOf(50), 1, 0);
        CHECK(tight->holds(a), "the newest stays whatever its size");
        tiny.run();
        tight->put(b, layoutOf(50), 1, 0);
        CHECK(!tight->holds(a) && tight->holds(b), "by bytes too");

        // The bytes follow what an entry holds, whether its next layout keeps the last one's headers or not.
        Box changing;
        changing.limits.lruBytes = 2 * CachedLayouts::memoryBytes(*layoutOf(50));
        auto both = changing.store();
        const GroupLayoutPtr first = layoutOf(50);
        both->put(a, first, 1, 0);
        both->put(b, layoutOf(50), 1, 0);
        GroupLayout edited = *first;
        edited.fingerprint = 2;
        both->put(a, std::make_shared<const GroupLayout>(edited), 1, 0);
        both->saveIfNeeded(a);
        changing.run();
        both->saveIfNeeded(a);
        CHECK_EQ(both->entryCount(), 2, "two at the limit, one of them an edit with the same headers");
        edited.groupHeaders = std::vector<std::string>(10, "A longer one");
        edited.fingerprint = 3;
        both->put(a, std::make_shared<const GroupLayout>(edited), 1, 0);
        CHECK(both->holds(a) && !both->holds(b), "new, longer headers are over it");
    }
    {
        g_context = "the disk refuses";
        Box box;
        box.files->setFreeSpace(10);
        auto store = box.store();
        store->put(a, layoutOf(50), 1, 0);
        box.run();
        CHECK(store->diskRefused() && box.logged.empty(), "known at once, said at the next call on main");
        store->saveIfNeeded(a);
        box.run();
        store->put(b, layoutOf(50), 1, 0);
        box.run();
        store->saveIfNeeded(b);
        CHECK_EQ(box.logged.size(), 1, "one line a launch");
        CHECK(box.logged.at(0).rfind("layout cache isn't saving to disk: ", 0) == 0, "that says so");
        CHECK(store->lookup(a, kSpec, 50, 1)->clean(), "memory goes on");
        CHECK(!box.files->exists(kFolder + "/" + a.toString() + ".json.tmp"), "no part of a file is left");
    }
    {
        g_context = "why, without the path";
        Box box;
        box.files->addFolder(kFolder);
        auto store = box.store();
        const std::string temp = kFolder + "/" + a.toString() + ".json.tmp";
        box.files->failCall(1, {ErrorKind::Denied, 13, temp + ": Permission denied"});
        store->put(a, layoutOf(50), 1, 0);
        box.run();
        store->saveIfNeeded(a);
        CHECK(box.logged == std::vector<std::string>{"layout cache isn't saving to disk: Permission denied"}, "the system's words alone");
    }
    {
        g_context = "too big for a file";
        Box box;
        box.files->addFile(Box::path(a), fileOf(50));
        box.limits.fileCap = 100;
        auto store = box.store();
        store->put(a, layoutOf(50, 2), 1, 0);
        box.run();
        CHECK(!box.has(a), "the old file goes");
        CHECK_EQ(store->counts().filesRemoved, 1, "counted");
        store->saveIfNeeded(a);
        box.run();
        CHECK_EQ(store->counts().filesRemoved, 1, "and it isn't tried again");
    }
    {
        g_context = "the sweep";
        Box box;
        for (const PlaylistRef &ref : {a, b, c}) box.files->addFile(Box::path(ref), fileOf(50));
        box.files->addFile(kFolder + "/" + a.toString() + ".json.tmp", "part");
        box.files->addFile(kFolder + "/notes.json", "not ours");
        box.files->addFile(kFolder + "/art/x", "x");
        box.files->addFolder(kFolder + "/" + refNumbered(9).toString() + ".json");
        auto store = box.store();
        store->sweep({});
        box.run();
        CHECK(box.has(c), "no playlists says nothing");
        store->sweep({a, b});
        box.run();
        CHECK(box.has(a) && box.has(b) && !box.has(c), "the files of playlists that are gone");
        CHECK(!box.files->exists(kFolder + "/" + a.toString() + ".json.tmp"), "and a crash's");
        CHECK(box.files->exists(kFolder + "/notes.json") && box.files->exists(kFolder + "/art/x"), "nobody else's");
        CHECK(box.has(refNumbered(9)), "and no folder");
        CHECK_EQ(store->counts().filesRemoved, 2, "counted");

        const std::size_t one = fileOf(50).size();
        CHECK_EQ(CachedLayouts::layoutBytes(*box.files, kFolder), 2 * one, "what the layouts take up");
        CHECK_EQ(CachedLayouts::layoutBytes(*box.files, "/none"), 0, "no folder");
        box.files->setInfo(Box::path(a), [](FileInfo &info) { info.modified = WallTime(std::chrono::seconds(500)); });
        box.files->setInfo(Box::path(b), [](FileInfo &info) { info.modified = WallTime(std::chrono::seconds(400)); });
        box.limits.dirCap = one;
        auto capped = box.store();
        capped->sweep({a, b});
        box.run();
        CHECK(box.has(a) && !box.has(b), "over the folder's cap the oldest goes");
        box.limits.dirCap = 0;
        auto holding = box.store();
        (void)holding->lookup(a, kSpec, 50, 1);
        holding->sweep({a, b});
        box.run();
        CHECK(box.has(a), "but none of a layout in memory");
    }
    {
        g_context = "quit";
        Box box;
        auto store = box.store();
        store->put(a, layoutOf(50), 1, 0);
        CHECK_EQ(box.gate.waitForDrain(Millis(0)), 1, "a queued write has a place in the gate");
        box.run();
        CHECK_EQ(box.gate.waitForDrain(Millis(0)), 0, "and gives it back");
        box.gate.beginShutdown();
        store->put(a, layoutOf(50, 2), 1, 0);
        store->saveIfNeeded(a);
        store->put(b, layoutOf(50), 1, 0);
        CHECK(!store->writeBuilt(c, layoutOf(50), 1000000), "nothing is queued once it closes");
        CHECK_EQ(store->counts().fileWrites, 1, "so nothing is written");
        store->flush(1);
        CHECK_EQ(store->counts().fileWrites, 3, "flush writes what's unsaved");
        CHECK_EQ(fingerprintOf(box.store()->lookup(a, kSpec, 50, 1)), 2, "the new one");

        Box late;
        auto slow = late.store();
        for (const PlaylistRef &ref : {a, b}) slow->put(ref, layoutOf(50), 1, 0);
        late.run();
        for (const PlaylistRef &ref : {a, b}) slow->put(ref, layoutOf(50, 2), 1, 0);
        late.beforeWrite = [&late] { late.clock->advance(std::chrono::seconds(3)); };
        slow->flush(2);
        CHECK_EQ(slow->counts().fileWrites, 3, "no write starts once the time is up");
        CHECK_EQ(fingerprintOf(late.store()->lookup(b, kSpec, 50, 1)), 2, "the newest was first");
        CHECK_EQ(fingerprintOf(late.store()->lookup(a, kSpec, 50, 1)), 1, "the other keeps its old file");

        Box stuck;
        auto waiting = stuck.store();
        waiting->put(a, layoutOf(50), 1, 0);
        waiting->put(b, layoutOf(50), 1, 0);
        stuck.executor->stallLane(kLane, true);
        waiting->flush(2);
        CHECK_EQ(waiting->counts().fileWrites, 0, "with a write stuck it touches no file");
        stuck.executor->stallLane(kLane, false);
        stuck.run();
        CHECK(stuck.has(a) && stuck.has(b), "which are written if they still can be");
    }
    {
        g_context = "built files";
        Box box;
        auto store = box.store();
        CHECK(store->writeBuilt(a, layoutOf(50), 1000000), "queued");
        box.run();
        CHECK(box.files->stat(Box::path(a)).value().modified == WallTime(std::chrono::seconds(CachedLayouts::kBuiltFileTime)), "with the oldest date");
        CHECK_EQ(store->entryCount(), 0, "and no place in memory");
        CHECK(store->writeBuilt(a, layoutOf(50, 2), 1000000), "queued again");
        CHECK(store->writeBuilt(b, layoutOf(50), 1), "over the budget");
        box.limits.syncDecodeCap = 100;
        box.run();
        auto tiny = box.store();
        CHECK(tiny->writeBuilt(b, layoutOf(50), 1000000), "too big to be read back");
        box.run();
        box.files->setFreeSpace(1);
        CHECK(store->writeBuilt(b, layoutOf(50), 1000000), "a full disk");
        box.run();
        CHECK(box.built == std::vector<BuiltWrite>({BuiltWrite::Written, BuiltWrite::HadFile, BuiltWrite::OverBudget, BuiltWrite::TooBig, BuiltWrite::Failed}),
              "each outcome");
        CHECK(store->diskRefused(), "the last of them the disk's");
        CHECK_EQ(store->counts().builtWrites, 1, "one written");
        CHECK_EQ(store->counts().builtRefused, 3, "three not, by this store");
        box.files->setFreeSpace(1u << 30);

        CHECK(store->hasFile(a) && !store->hasFile(b), "whether a file is there");
        CHECK(store->lookup(a, kSpec, 50, 1).has_value(), "a panel opens it");
        CHECK(!store->writeBuilt(a, layoutOf(50), 1000000), "from then on it's the panel's");
        store->saveIfNeeded(a);
        box.run();
        CHECK(box.files->stat(Box::path(a)).value().modified == box.clock->wall(), "and is saved again with today's date");
    }
    TEST_MAIN_END();
}
