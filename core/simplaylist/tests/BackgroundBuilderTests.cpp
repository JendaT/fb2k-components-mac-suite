//
//  BackgroundBuilderTests.cpp
//  foo_simplaylist_mac
//
//  The background builder with time and its lane run by hand: when it begins, what it builds and what it leaves, how it
//  paces itself, what stops a build and what a quit finds. BackgroundBuildPolicyTests.cpp has the rules one by one.
//

#include "TestHarness.h"
#include "common/tests/Fakes.h"
#include "simplaylist/BackgroundBuilder.h"

#include <map>
#include <stdexcept>

using namespace jl::simplaylist;

namespace {

constexpr char kLane[] = "foo_simplaylist.background_layouts";

PlaylistRef refNumbered(int n) {
    PlaylistRef ref;
    ref.bytes[0] = (uint8_t)(n + 1);
    return ref;
}
GroupSpec specOf(const std::string &header) {
    GroupSpec spec;
    spec.headerPattern = header;
    return spec;
}

struct Box final : BackgroundBuilder::Host {
    std::shared_ptr<jl::ManualClock> clock = std::make_shared<jl::ManualClock>();
    std::shared_ptr<jl::ManualExecutor> executor = std::make_shared<jl::ManualExecutor>(clock);
    std::shared_ptr<jl::MemoryFiles> files = std::make_shared<jl::MemoryFiles>(clock);
    jl::ShutdownGate gate;
    // A pause passes the time it asks for.
    struct PausingGate final : QuitGate {
        Box &box;
        QuitGateOf<jl::ShutdownGate> real;
        explicit PausingGate(Box &b) : box(b), real(b.gate) {}
        Entry enter() override { return real.enter(); }
        bool isShuttingDown() const override { return real.isShuttingDown(); }
        bool hasTimedOut() const override { return real.hasTimedOut(); }
        bool pauseUnlessClosing(std::chrono::duration<double> time) override {
            box.pauses.push_back(time.count());
            box.clock->advance(std::chrono::duration_cast<jl::MonoTime>(time));
            if (box.whilePausing) box.whilePausing();
            return isShuttingDown();
        }
    } quit{*this};
    BuildActivity activity;
    std::unique_ptr<CachedLayouts> store;
    std::vector<double> pauses;
    std::vector<std::string> reads;           // the playlists read, and how each ended
    std::function<void(size_t chunk)> atChunk;
    std::function<void()> whilePausing;
    double chunkSeconds = 0.01;
    bool on = true, art = false, throws = false;
    int readsAlive = 0;
    BackgroundBuilder::Panels panelsNow{{specOf("H")}, true};
    std::map<int, BackgroundBuilder::Listed> lists;
    std::optional<PlaylistRef> firstOne;
    BackgroundBuilder builder{*this, *executor, quit, activity};

    Box() {
        files->addFolder("/p");
        store = std::make_unique<CachedLayouts>("/p/layouts", CachedLayouts::Limits{},
                                                CachedLayouts::Host{files, executor, clock, CachedLayouts::entering(gate), nullptr});
    }

    struct Reading final : BackgroundBuilder::Read {
        Box &box;
        std::string name;
        size_t tracks;
        std::string key;
        Reading(Box &b, std::string n, size_t c, std::string k) : box(b), name(std::move(n)), tracks(c), key(std::move(k)) { box.readsAlive++; }
        ~Reading() override { box.readsAlive--; }
        size_t count() const override { return tracks; }
        GroupLayoutPtr run(size_t chunkTracks, const Cancelled &between) override {
            size_t chunk = 0;
            for (size_t at = 0; at < tracks; at += chunkTracks) {
                if (between()) {
                    box.reads.push_back(name + " stopped after " + std::to_string(chunk));
                    return nullptr;
                }
                chunk++;
                if (box.throws) throw std::runtime_error("no");
                box.clock->advance(std::chrono::duration_cast<jl::MonoTime>(std::chrono::duration<double>(box.chunkSeconds)));
                if (box.atChunk) box.atChunk(chunk);
            }
            box.reads.push_back(name + " x" + std::to_string(chunk));
            GroupLayout layout;
            layout.itemCount = layout.detectedEnd = tracks;
            layout.groupStarts = std::vector<int64_t>{0};
            layout.groupHeaders = std::vector<std::string>{name};
            layout.groupDurations = std::vector<double>{1};
            layout.specKey = key;
            layout.fingerprint = 1;
            return std::make_shared<const GroupLayout>(layout);
        }
    };

    bool enabled() override { return on; }
    double now() override { return std::chrono::duration<double>(clock->awake()).count(); }
    BackgroundBuilder::Panels panels() override { return panelsNow; }
    bool isWaitingForArtInView() override { return art; }
    std::vector<PlaylistRef> playlists() override {
        std::vector<PlaylistRef> refs;
        for (const auto &[n, list] : lists) refs.push_back(refNumbered(n));
        return refs;
    }
    std::optional<PlaylistRef> first() override { return firstOne; }
    BackgroundBuilder::Listed find(const PlaylistRef &ref) override {
        const auto found = lists.find(ref.bytes[0] - 1);
        return found == lists.end() ? BackgroundBuilder::Listed() : found->second;
    }
    std::unique_ptr<BackgroundBuilder::Read> read(const PlaylistRef &ref, const GroupSpec &spec) override {
        const int n = ref.bytes[0] - 1;
        return std::make_unique<Reading>(*this, std::to_string(n), lists.at(n).count, spec.key());
    }
    CachedLayouts &layouts() override { return *store; }
    size_t layoutBytes(const std::string &directory) override { return CachedLayouts::layoutBytes(*files, directory); }
    bool guarded(const char *, const std::function<void()> &body) override {
        try {
            body();
            return true;
        } catch (const std::exception &) {
            return false;
        }
    }

    void add(int n, size_t tracks, bool shown = false) { lists[n] = {(size_t)n, shown, tracks}; }
    bool has(int n) const { return store->hasFile(refNumbered(n)); }
    // Time goes on, and every lane with it.
    void pass(double seconds) {
        for (double at = 0; at < seconds; at += 0.05) {
            executor->advance(jl::Millis(50));
            executor->runAll();
        }
    }
    void expect(const std::vector<std::string> &want, const char *what) {
        CHECK(reads == want, what);
        if (reads != want) for (const std::string &one : reads) printf("  %s\n", one.c_str());
        reads.clear();
    }
};

}  // namespace

int main() {
    {
        g_context = "a pass";
        Box box;
        box.add(0, 1000, true);
        box.add(1, 640);
        box.add(2, 512);
        box.add(3, 100001);
        box.add(4, 700);
        box.pass(20);
        box.expect({}, "nothing before a panel opens a list");
        box.builder.noteOpen(refNumbered(0));
        box.pass(9.5);
        box.expect({}, "nor in the first ten seconds");
        box.pass(3);
        box.expect({"1 x10", "4 x11"}, "then each that has no file and is worth one");
        CHECK(box.has(1) && box.has(4) && !box.has(0) && !box.has(2) && !box.has(3), "their files");
        CHECK_EQ(box.store->entryCount(), 0, "none of them in memory");
        const auto progress = box.builder.progress();
        CHECK(progress.passOver && !progress.reading && progress.built == 2 && progress.skipped == 3, "and it's over");
        CHECK_EQ(box.pauses.size(), 9 + 10, "a sleep after each chunk but the last");
        CHECK(std::abs(box.pauses[0] - 0.01) < 0.001, "as long as the chunk took");
        box.builder.noteOpen(refNumbered(0));
        box.add(5, 900);
        box.pass(20);
        box.expect({}, "one pass a session");
        CHECK(box.readsAlive == 0 && box.gate.waitForDrain(jl::Millis(0)) == 0, "nothing held");
    }
    {
        g_context = "what it waits for";
        Box box;
        box.add(1, 600);
        box.panelsNow.idle = false;
        box.builder.noteOpen(std::nullopt);
        box.pass(12);
        box.expect({}, "the panels");
        box.panelsNow.idle = true;
        box.art = true;
        box.pass(5);
        box.expect({}, "the first art");
        box.art = false;
        box.activity.jobBegan();
        box.pass(5);
        box.expect({}, "a detection job");
        box.activity.jobEnded(box.now());
        box.pass(2.5);
        box.expect({}, "quiet after it");
        box.pass(1);
        box.expect({"1 x10"}, "then it goes");
    }
    {
        g_context = "specs that differ, and off";
        Box box;
        box.add(1, 600);
        box.panelsNow.specs = {specOf("H"), specOf("X")};
        box.builder.noteOpen(std::nullopt);
        box.pass(20);
        box.panelsNow.specs = {specOf("H")};
        box.pass(20);
        box.expect({}, "no spec: nothing looks again by itself");
        box.on = false;
        box.builder.noteOpen(std::nullopt);
        box.pass(20);
        box.expect({}, "nor while it's off");
        box.on = true;
        box.builder.enabledNow();
        box.pass(4);
        box.expect({"1 x10"}, "until it's on");
    }
    {
        g_context = "a scroll while it reads";
        Box box;
        box.add(1, 640);
        box.atChunk = [&](size_t chunk) { if (chunk == 4) box.activity.note(box.now()); };
        box.builder.noteOpen(std::nullopt);
        box.pass(20);
        box.expect({"1 x10"}, "it reads on");
        CHECK(box.pauses.size() > 9 + 55 && box.pauses.size() < 9 + 65, "after three quiet seconds, looked at every 50 ms");
    }
    {
        g_context = "edits and opens of the playlist it reads";
        Box box;
        box.add(1, 640);
        box.add(2, 640);
        int edits = 0;
        box.atChunk = [&](size_t chunk) {
            if (chunk == 2 && box.reads.empty()) box.builder.noteEdited(refNumbered(1)), edits++;
        };
        box.builder.noteOpen(std::nullopt);
        box.pass(15);
        box.expect({"1 stopped after 2", "2 x10", "1 x10"}, "it's read again at the end");
        CHECK_EQ(edits, 1, "after one edit");
    }
    {
        g_context = "edited each time";
        Box box;
        box.add(1, 640);
        box.atChunk = [&](size_t) { box.builder.noteEdited(refNumbered(1)); };
        box.builder.noteOpen(std::nullopt);
        box.pass(15);
        box.expect({"1 stopped after 1", "1 stopped after 1"}, "two tries");
        CHECK(!box.has(1) && box.builder.progress().passOver, "and no file");
    }
    {
        g_context = "what a finished read finds";
        for (int what = 0; what < 6; what++) {
            Box box;
            box.add(1, 640);
            int reads = 0;
            box.atChunk = [&](size_t chunk) {
                if (chunk != 10 || reads++) return;
                if (what == 0) box.lists.clear();
                if (what == 1 || what == 5) box.panelsNow.specs = {specOf("X")};
                if (what == 2) box.builder.noteOpen(refNumbered(1));
                if (what == 3 || what == 5) {
                    GroupLayout own;
                    own.itemCount = own.detectedEnd = 640;
                    own.groupStarts = std::vector<int64_t>{0};
                    own.groupHeaders = std::vector<std::string>{"own"};
                    own.groupDurations = std::vector<double>{1};
                    own.specKey = "own";
                    box.store->put(refNumbered(1), std::make_shared<const GroupLayout>(own), 1, 0);
                }
            };
            box.throws = what == 4;
            box.builder.noteOpen(std::nullopt);
            box.pass(25);
            switch (what) {
                case 0: CHECK(!box.has(1), "the playlist went"); break;
                case 1: box.expect({"1 x10", "1 x10"}, "another spec: read again"); break;
                case 2: box.expect({"1 x10", "1 x10"}, "opened meanwhile: again"); break;
                case 3: CHECK(box.store->holds(refNumbered(1)) && box.builder.progress().built == 0, "a panel's own layout stays"); break;
                case 5:
                    box.expect({"1 x10"}, "a panel's own layout, and another spec: not read again");
                    CHECK_EQ(box.builder.progress().skipped, 0, "nor looked at again");
                    break;
                case 4: CHECK(box.builder.progress().passOver && box.readsAlive == 0, "a read that throws, twice"); break;
            }
        }
    }
    {
        g_context = "a full folder";
        Box box;
        box.add(1, 640);
        box.files->addFile("/p/layouts/" + refNumbered(9).toString() + ".json", std::string(64u << 20, 'x'));
        box.builder.noteOpen(std::nullopt);
        box.pass(15);
        box.expect({}, "nothing is read");
        CHECK(box.builder.progress().passOver, "and the pass ends");
    }
    {
        g_context = "a disk that refuses";
        Box box;
        box.add(1, 640);
        box.add(2, 640);
        box.files->setFreeSpace(10);
        box.builder.noteOpen(std::nullopt);
        box.pass(20);
        box.expect({"1 x10"}, "no other is read after the first refusal");
        CHECK(!box.has(1) && box.store->diskRefused() && box.builder.progress().passOver, "and the pass ends");
    }
    {
        g_context = "a second open during the delay";
        Box box;
        box.add(1, 640);
        box.builder.noteOpen(std::nullopt);
        box.pass(8);
        box.builder.noteOpen(std::nullopt);
        box.pass(2.5);
        box.expect({}, "waits for quiet");
        box.pass(2.5);
        box.expect({"1 x10"}, "but not for the whole delay again");
    }
    {
        g_context = "one to begin with";
        Box box;
        box.add(1, 640);
        box.add(2, 640);
        box.firstOne = refNumbered(2);
        box.builder.noteOpen(std::nullopt);
        box.pass(15);
        box.expect({"2 x10", "1 x10"}, "first");
    }
    {
        g_context = "a quit while it reads";
        Box box;
        box.add(1, 640);
        box.add(2, 640);
        box.atChunk = [&](size_t chunk) { if (chunk == 3) box.gate.beginShutdown(); };
        box.builder.noteOpen(std::nullopt);
        box.pass(9);
        while (box.reads.empty()) box.pass(0.1);
        box.builder.stopForQuit();
        box.pass(20);
        box.expect({"1 stopped after 3"}, "its chunk is the last");
        CHECK(!box.has(1) && box.readsAlive == 0 && box.gate.waitForDrain(jl::Millis(0)) == 0, "no file, and it's out");
        CHECK_EQ(box.pauses.size(), 2, "with no sleep after the gate closed");
    }
    {
        g_context = "a quit while it waits for quiet";
        Box box;
        box.add(1, 640);
        box.atChunk = [&](size_t chunk) { if (chunk == 3) box.activity.jobBegan(); };
        box.whilePausing = [&] { if (box.pauses.size() == 20) box.gate.beginShutdown(); };
        box.builder.noteOpen(std::nullopt);
        box.pass(15);
        box.expect({"1 stopped after 3"}, "the pause ends with the gate");
        CHECK_EQ(box.pauses.size(), 20, "at once");
    }
    {
        g_context = "a quit before the lane's turn, and with the answer on its way";
        Box box;
        box.add(1, 640);
        box.builder.noteOpen(std::nullopt);
        while (box.readsAlive == 0) box.executor->advance(jl::Millis(50));
        CHECK_EQ(box.gate.waitForDrain(jl::Millis(0)), 1, "a quit's wait covers it");
        box.gate.beginShutdown();
        box.builder.stopForQuit();
        box.pass(5);
        box.expect({}, "it reads nothing");
        CHECK(box.readsAlive == 0, "and lets go");

        Box late;
        late.add(1, 640);
        late.builder.noteOpen(std::nullopt);
        while (late.readsAlive == 0) late.executor->advance(jl::Millis(50));
        late.executor->runLane(kLane);
        late.gate.beginShutdown();
        late.builder.stopForQuit();
        late.pass(5);
        CHECK(!late.has(1), "an answer after the gate closed writes nothing");
    }
    TEST_MAIN_END();
}
