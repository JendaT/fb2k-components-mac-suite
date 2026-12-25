//
//  ArtCacheEngineTests.cpp
//  foo_simplaylist_mac
//
//  The art cache with its lanes run by hand, for what only an order of events shows: a clear, a mount and a quit at each
//  point of a read, a load and a recheck, who holds a track and a place in the gate then, and how rechecks wait. The
//  component's AlbumArtCacheTests drives it with real threads, a disk and images.
//

#include "TestHarness.h"
#include "ArtFakes.h"
#include "simplaylist/ArtCacheEngine.h"
#include "simplaylist/ArtWash.h"

using namespace art_fakes;

namespace {

constexpr char kStore[] = "simplaylist.artstore";
constexpr char kLoads[] = "simplaylist.artloads";
constexpr char kRechecks[] = "simplaylist.artrechecks";

std::string trackPath(const std::string &name) { return "mac-volume://A1/" + name + ".flac"; }
std::string coverOf(const std::string &name) { return artStoreKey(trackPath(name).c_str(), 0); }
std::string keyOf(const std::string &name, int pixels = 64) { return artSizeKey(coverOf(name), pixels); }

struct Box {
    std::shared_ptr<jl::ManualClock> clock = std::make_shared<jl::ManualClock>();
    std::shared_ptr<jl::ManualExecutor> executor = std::make_shared<jl::ManualExecutor>(clock);
    std::shared_ptr<SlashFiles> files = std::make_shared<SlashFiles>(clock);
    std::shared_ptr<FakePictures> pictures = std::make_shared<FakePictures>();
    std::shared_ptr<Lines> log = std::make_shared<Lines>();
    jl::ShutdownGate gate;
    QuitGateOf<jl::ShutdownGate> quit{gate};
    FakeHost host;
    std::vector<std::string> announced;  // "*" for all
    std::unique_ptr<ArtStore> store;
    std::unique_ptr<ArtCacheEngine> engine;
    uint64_t panel = 0;

    explicit Box(ArtLoadSlots slots = kArtLoadSlots) {
        files->addFolder("/p");
        launch(slots);
    }
    // Another launch, with the disk as it was.
    void launch(ArtLoadSlots slots = kArtLoadSlots) {
        ArtStore::Limits limits;
        limits.minFreeBytes = 0;
        ArtPlatform platform{files, executor, clock, log, pictures, std::make_shared<FakeFolders>(files), nullptr, nullptr, nullptr};
        engine.reset();
        store = std::make_unique<ArtStore>("/p/art", limits, quit, ArtStore::Platform{files, executor, clock, log, 1, nullptr});
        engine = std::make_unique<ArtCacheEngine>(platform, *store, quit, slots,
                                                  [this](const std::string *cover) { announced.push_back(cover ? *cover : "*"); });
        panel = engine->newPanel();
    }

    ArtCacheEngine::Want want(const std::string &name, int pixels = 64) {
        return {keyOf(name, pixels), std::make_shared<FakeJob>(host, trackPath(name))};
    }
    void wish(std::vector<ArtCacheEngine::Want> visible, std::vector<ArtCacheEngine::Want> overscan = {}) {
        engine->setWanted(panel, std::move(visible), std::move(overscan));
    }
    // A row, with the host saying the same.
    void stored(const std::string &name, const std::string &file, bool seen = false) {
        store->write(coverOf(name), {ArtKind::Jpeg, seen, artSourceHash(file.data(), file.size()), sharedBytes(file)});
        host.image(trackPath(name), file);
    }
    void changed(std::vector<std::string> names) {
        for (std::string &name : names) name = trackPath(name);
        engine->tracksChanged(std::make_unique<FakeChange>(host, std::move(names)));
    }
    std::string shown(const std::string &name, int pixels = 64) { return nameOf(engine->cached(keyOf(name, pixels))); }
    std::string rowOf(const std::string &name) {
        const auto entry = store->read(coverOf(name));
        return !entry ? "(none)" : entry->kind == ArtKind::NoArt ? "no art" : textOf(entry->payload);
    }
    int asked(const std::string &name) const { return host.count(trackPath(name)); }
    int told(const std::string &name) const { return static_cast<int>(std::count(announced.begin(), announced.end(), coverOf(name))); }
    size_t inside() { return gate.waitForDrain(jl::Millis(0)); }

    void lane() { executor->runLane(kStore); }
    void loads() { executor->runLane(kLoads); }
    void rechecks() { executor->runLane(kRechecks); }
    void main() { executor->runMain(); }
    void all() { executor->runAll(); }
};

void testHitAndMiss() {
    g_context = "a hit and a miss";
    Box box;
    box.stored("hit", "img:hit");
    box.host.image(trackPath("miss"), "img:miss");
    box.wish({box.want("hit"), box.want("miss"), box.want("miss", 128)});
    CHECK_EQ(box.engine->pendingInView(), 3, "three keys to answer");
    box.lane();
    CHECK(box.host.asked.empty(), "the store first");
    box.main();
    CHECK(box.shown("hit") == "img:hit@64" && box.told("hit") == 1, "a hit shows");
    CHECK_EQ(box.engine->loadsOut(), 1, "a cover is loaded once, whatever its sizes");
    box.rechecks();
    CHECK_EQ(box.asked("hit"), 0, "a recheck waits while a load is out");
    box.loads();
    CHECK(box.rowOf("miss") == "(none)" && box.shown("miss") == "(none)", "the lane writes, and main shows");
    box.lane();
    CHECK(box.rowOf("miss") == "img:miss", "written");
    box.main();
    CHECK(box.shown("miss") == "img:miss@64" && box.shown("miss", 128) == "(none)", "one size");
    box.all();
    CHECK(box.shown("miss", 128) == "img:miss@128", "the other from the store");
    CHECK(box.asked("miss") == 1 && box.asked("hit") == 1, "each asked about once");
    CHECK_EQ(box.told("hit"), 1, "and the same bytes change nothing");
    CHECK(box.engine->pendingInView() == 0 && box.engine->loadsOut() == 0, "all answered");
    CHECK(box.host.alive == 0 && box.inside() == 0, "nobody holds a track or a place");
    CHECK(nameOf(box.engine->standIn(coverOf("miss"), 100)) == "img:miss@128", "the larger one stands in");
}

void testRetry() {
    g_context = "trying again";
    Box box;
    box.host.none(trackPath("a")).reachable = false;
    box.wish({box.want("a")});
    box.all();
    CHECK(box.engine->hasNoImage(coverOf("a")) && !box.engine->hasConfirmedNoArt(coverOf("a")), "nothing to draw, for now");
    CHECK(box.rowOf("a") == "(none)", "and nothing written");
    box.executor->advance(std::chrono::seconds(59));
    CHECK(box.engine->hasNoImage(coverOf("a")), "for a minute");
    box.clock->sleep(std::chrono::hours(1));
    CHECK(box.engine->hasNoImage(coverOf("a")), "awake");
    box.executor->advance(std::chrono::seconds(1));
    CHECK(!box.engine->hasNoImage(coverOf("a")), "then it may be asked for");

    box.host.none(trackPath("b"));
    box.wish({box.want("b")});
    box.all();
    CHECK(box.engine->hasConfirmedNoArt(coverOf("b")) && box.rowOf("b") == "no art", "one that's there and has none");

    // Too large for the budget: no image, rather than one that's asked for at every draw.
    box.pictures->size = ArtBudget::kDefaultBytes;
    box.host.image(trackPath("c"), "img:c");
    box.wish({box.want("c")});
    box.all();
    CHECK(box.shown("c") == "(none)" && box.engine->hasNoImage(coverOf("c")), "one that memory won't have");
}

// Two not-founds in two launches take an image away, and two in one don't.
void testTwoLaunches() {
    g_context = "gone from the host";
    Box box;
    box.stored("a", "img:a");
    box.host.none(trackPath("a"));
    box.wish({box.want("a")});
    box.all();
    box.changed({"a"});
    box.all();
    CHECK(box.asked("a") == 2 && box.shown("a") == "img:a@64" && box.rowOf("a") == "img:a", "twice in one launch");
    box.launch();
    box.wish({box.want("a")});
    box.all();
    CHECK(box.shown("a") == "(none)" && box.rowOf("a") == "no art" && box.engine->hasConfirmedNoArt(coverOf("a")), "once more in the next");

    box.stored("b", "img:b", true);
    box.wish({box.want("b")});
    box.all();
    CHECK(!box.store->read(coverOf("b"))->noArtSeen, "found again, the note goes");
}

void testChange() {
    g_context = "a change";
    Box box;
    box.stored("a", "img:old");
    box.wish({box.want("a"), box.want("a", 128)});
    box.all();
    box.host.image(trackPath("a"), "img:new");
    box.changed({"never", "", "a"});
    box.all();
    CHECK(box.engine->isOutOfDate(keyOf("a")) && box.engine->isOutOfDate(keyOf("a", 128)), "out of date at every size");
    CHECK(box.shown("a") == "img:old@64" && box.rowOf("a") == "img:new", "still shown, the row is new");
    CHECK_EQ(box.asked("never"), 0, "one never seen isn't asked about");
    box.wish({box.want("a")});
    box.all();
    CHECK(box.shown("a") == "img:new@64" && !box.engine->isOutOfDate(keyOf("a")), "asked for again");
    CHECK(box.engine->isOutOfDate(keyOf("a", 128)), "size by size");

    CHECK(!ArtCacheEngine::isWorthChecking(0) && ArtCacheEngine::isWorthChecking(2000) && !ArtCacheEngine::isWorthChecking(2001), "how many");
}

// One cover waits once, 64 wait at most, and a change of tags has as many places more.
void testRecheckLimits() {
    g_context = "how many rechecks wait";
    Box box;
    std::vector<ArtCacheEngine::Want> wants;
    std::vector<std::string> names;
    for (int i = 0; i < 70; i++) {
        names.push_back("t" + std::to_string(i));
        box.stored(names.back(), "img:t");
        wants.push_back(box.want(names.back()));
    }
    box.executor->stallLane(kRechecks, true);
    box.wish(std::move(wants));
    box.all();
    CHECK_EQ(box.engine->stopRechecks(), 0, "all dropped, and counted out");
    CHECK_EQ(box.host.alive, 0, "with their tracks");
    box.changed(names);
    box.all();
    CHECK_EQ(box.host.alive, 70, "a change of 70 has room");
    box.changed(names);
    box.all();
    CHECK_EQ(box.host.alive, 70, "and waits once");
    box.executor->stallLane(kRechecks, false);
    box.all();
    CHECK_EQ(box.host.asked.size(), 70, "all asked");

    Box reads;
    wants.clear();
    for (const std::string &name : names) {
        reads.stored(name, "img:t");
        wants.push_back(reads.want(name));
    }
    reads.executor->stallLane(kRechecks, true);
    reads.wish(std::move(wants));
    reads.all();
    CHECK_EQ(reads.host.alive, 64, "reads fill 64 places");
    reads.executor->stallLane(kRechecks, false);
    reads.all();
    reads.wish({reads.want("t69", 128)});
    reads.all();
    CHECK_EQ(reads.asked("t69"), 1, "one that didn't fit has its turn at its next read");
    reads.wish({reads.want("t0", 128)});
    reads.all();
    CHECK_EQ(reads.asked("t0"), 1, "one that did, doesn't again");
}

// At every point where it can come between two steps of a load, nothing of it's left.
void testClearDuringLoad() {
    g_context = "a clear during a load";
    for (int steps = 0; steps < 6; steps++) {
        Box box;
        box.host.image(trackPath("a"), "img:a");
        box.wish({box.want("a")});
        const std::function<void()> run[] = {[&] { box.lane(); }, [&] { box.main(); }, [&] { box.loads(); }, [&] { box.lane(); }, [] {}};
        for (int i = 0; i < steps && i < 5; i++) run[i]();
        const bool written = box.rowOf("a") != "(none)";
        box.announced.clear();
        box.engine->clear();
        CHECK(box.announced == std::vector<std::string>{"*"}, "told once, for all");
        box.all();
        CHECK(box.announced.size() == 1 && box.shown("a") == "(none)", "and nothing's delivered");
        CHECK((box.rowOf("a") != "(none)") == written, "nor written after it");
        CHECK(box.host.alive == 0 && box.inside() == 0 && box.engine->loadsOut() == 0, "nothing's out");
        box.wish({box.want("a")});
        box.all();
        CHECK(box.shown("a") == "img:a@64", "asked for again, it comes");
    }

    Box box;
    box.host.image(trackPath("a"), "img:a").during = [&](ArtTrack &) { box.engine->clear(); };
    box.wish({box.want("a")});
    box.all();
    CHECK(box.host.aborted == std::vector<std::string>{trackPath("a")}, "one in the host gets its abort");
    CHECK(box.shown("a") == "(none)" && box.rowOf("a") == "(none)", "and its image isn't kept");
}

void testClearDuringRecheck() {
    g_context = "a clear during a recheck";
    for (int steps = 0; steps < 5; steps++) {
        Box box;
        box.stored("a", "img:old");
        box.host.image(trackPath("a"), "img:new");
        box.wish({box.want("a")});
        const std::function<void()> run[] = {[&] { box.lane(); }, [&] { box.main(); }, [&] { box.rechecks(); }, [&] { box.lane(); }};
        for (int i = 0; i < steps; i++) run[i]();
        const std::string row = box.rowOf("a");
        CHECK(row == (steps == 4 ? "img:new" : "img:old"), "written by its last step");
        box.engine->clear();
        box.announced.clear();
        box.all();
        CHECK(box.announced.empty() && box.rowOf("a") == row, "nothing comes of it");
        CHECK(box.host.alive == 0 && box.inside() == 0, "nothing's held");
        box.wish({box.want("a")});
        box.all();
        CHECK(box.shown("a") == row + "@64", "the row shows again");
    }

    Box box;
    box.stored("a", "img:a");
    box.wish({box.want("a")});
    box.all();
    bool done = false;
    box.engine->clearStore([&] { done = box.executor->onMain(); });
    CHECK(!done && box.rowOf("a") == "img:a", "the store's turn comes on its lane");
    box.all();
    CHECK(done && box.rowOf("a") == "(none)", "then it's empty, and main hears");
    box.changed({"a"});
    box.all();
    CHECK_EQ(box.asked("a"), 1, "with nothing read since, a change has nothing to ask");
    uint64_t bytes = 1;
    box.engine->storeBytes([&](uint64_t b) { bytes = b; });
    box.all();
    CHECK_EQ(bytes, 0, "nothing on the disk");
}

void testMount() {
    g_context = "a mount";
    Box box;
    box.host.none(trackPath("gone")).reachable = false;
    box.host.none(trackPath("none"));
    box.wish({box.want("gone"), box.want("none")});
    box.all();
    box.announced.clear();
    const uint64_t before = box.engine->generation();
    box.engine->volumeMounted();
    CHECK(box.log->lines == std::vector<std::string>{"A volume mounted: cleared 2 missing art key(s); cover art will be retried."}, "its line");
    CHECK(box.engine->generation() != before && box.announced == std::vector<std::string>{"*"}, "told");
    CHECK(!box.engine->hasNoImage(coverOf("gone")) && !box.engine->hasNoImage(coverOf("none")), "nothing's known to be missing");
    box.engine->volumeMounted();
    CHECK_EQ(box.log->lines.size(), 1, "with nothing to forget there's no line");

    // During a load: shown, and not written, as it knows what it knows from before.
    box.host.image(trackPath("a"), "img:a").during = [&](ArtTrack &) { box.engine->volumeMounted(); };
    box.wish({box.want("a")});
    box.all();
    CHECK(box.shown("a") == "img:a@64" && box.rowOf("a") == "(none)", "a load goes on");
    box.host.none(trackPath("b")).during = [&](ArtTrack &) { box.engine->volumeMounted(); };
    box.wish({box.want("b")});
    box.all();
    CHECK(!box.engine->hasNoImage(coverOf("b")) && box.rowOf("b") == "(none)", "and its not-found isn't kept");

    // During a read: read again.
    box.stored("c", "img:c");
    box.wish({box.want("c")});
    box.lane();
    box.engine->volumeMounted();
    box.main();
    CHECK(box.shown("c") == "(none)", "what a read found before it is dropped");
    box.all();
    CHECK(box.shown("c") == "img:c@64", "and read again");

    // During a recheck: asked again, once.
    Box again;
    again.stored("a", "img:old");
    int times = 0;
    again.host.image(trackPath("a"), "img:new").during = [&](ArtTrack &) {
        if (times++ == 0) again.engine->volumeMounted();
    };
    again.wish({again.want("a")});
    again.lane();
    again.main();  // Before the mount, so the read isn't repeated.
    again.all();
    CHECK_EQ(again.asked("a"), 2, "a recheck asks again");
    CHECK(again.engine->isOutOfDate(keyOf("a")) && again.rowOf("a") == "img:new", "and its answer counts");

    // Queued before it, a recheck only waited through it.
    Box waited;
    waited.stored("a", "img:old");
    waited.host.image(trackPath("a"), "img:new");
    waited.wish({waited.want("a")});
    waited.lane();
    waited.main();
    waited.engine->volumeMounted();
    waited.all();
    CHECK(waited.asked("a") == 1 && waited.engine->isOutOfDate(keyOf("a")), "one that waited through it asks once");
}

// The gate closes, the cache stops, and main waits, running nothing: from there every place has to come free by the
// lanes and workers alone. After it, what main still has queued does nothing.
void testQuit() {
    g_context = "a quit";
    for (int steps = 0; steps < 6; steps++) {
        for (const bool recheck : {false, true}) {
            Box box({2, 1});
            for (const char *name : {"a", "b", "c"}) {
                if (recheck) box.stored(name, "img:old");
                box.host.image(trackPath(name), "img:new");
            }
            box.wish({box.want("a"), box.want("b"), box.want("c")});
            const std::function<void()> work = recheck ? std::function<void()>([&] { box.rechecks(); }) : [&] { box.loads(); };
            const std::function<void()> run[] = {[&] { box.lane(); }, [&] { box.main(); }, work, [&] { box.lane(); }, [&] { box.main(); }};
            for (int i = 0; i < steps && i < 5; i++) run[i]();
            const std::vector<std::string> rows = {box.rowOf("a"), box.rowOf("b"), box.rowOf("c")};
            const size_t asked = box.host.asked.size();
            box.announced.clear();

            box.gate.beginShutdown();
            box.engine->stopForShutdown();
            // Not the loads' lane or the rechecks': with their workers stuck, what's queued there has no turn.
            box.executor->runWorkers();
            box.lane();
            CHECK_EQ(box.inside(), 0, "every place is free");
            CHECK_EQ(box.host.alive, 0, "and no track is held");
            CHECK_EQ(box.host.asked.size(), asked, "nothing starts");
            box.all();
            box.wish({box.want("d")});
            box.changed({"a"});
            box.engine->removePanel(box.panel);
            box.engine->sweepStore();
            box.all();
            CHECK(box.announced.empty(), "nobody hears a thing");
            CHECK((rows == std::vector<std::string>{box.rowOf("a"), box.rowOf("b"), box.rowOf("c")}), "nothing's written");
            CHECK_EQ(box.host.asked.size(), asked, "nor asked");
        }
    }

    // In the host at that moment: the abort reaches the ones there.
    Box box;
    box.host.image(trackPath("a"), "img:a").during = [&](ArtTrack &track) {
        box.gate.beginShutdown();
        box.engine->stopForShutdown();
        CHECK(!track.isAborting(), "not from main itself");
        box.executor->runWorkers();
        CHECK(track.isAborting(), "but from a worker");
        CHECK_EQ(box.inside(), 1, "it's what the wait is for");
    };
    box.wish({box.want("a")});
    box.all();
    CHECK(box.inside() == 0 && box.announced.empty() && box.rowOf("a") == "(none)", "and then it's out, with nothing kept");
}

// The wait gave up on one stuck in the host: exit() may be running by the time it's back, so it lets go of nothing.
void testQuitTimedOut() {
    g_context = "a quit that gave up";
    Box box;
    box.host.none(trackPath("a")).during = [&](ArtTrack &) {
        box.gate.beginShutdown();
        box.engine->stopForShutdown();
        CHECK_EQ(box.gate.waitForDrain(jl::Millis(0)), 1, "still inside");
    };
    box.wish({box.want("a")});
    box.all();
    CHECK_EQ(box.host.alive, 1, "its track is never released");
    CHECK_EQ(box.inside(), 0, "but its place is");
}

void testPanels() {
    g_context = "panels";
    Box box({1, 0});
    const uint64_t other = box.engine->newPanel();
    CHECK(other != box.panel, "each has its number");
    for (const char *name : {"a", "b"}) box.host.none(trackPath(name));
    box.wish({box.want("a")});
    box.engine->setWanted(other, {box.want("b")}, {});
    box.lane();
    box.main();
    box.engine->removePanel(other);
    CHECK(box.engine->isWanted(box.panel, keyOf("a")) && !box.engine->isWanted(other, keyOf("b")), "one closes");
    box.all();
    CHECK(box.asked("a") == 1 && box.asked("b") == 0, "and what it wanted isn't loaded");

    box.engine->setSlots({3, 1});
    std::vector<ArtCacheEngine::Want> many;
    for (int i = 0; i < 5; i++) {
        box.host.none(trackPath("n" + std::to_string(i)));
        many.push_back(box.want("n" + std::to_string(i)));
    }
    box.wish({}, std::move(many));
    box.lane();
    box.main();
    CHECK_EQ(box.engine->loadsOut(), 1, "near the view, as many as may be");
    box.all();
}

void testAlbumColors() {
    g_context = "album colours";
    Box box;
    box.stored("a", "img:a");
    box.wish({box.want("a")});
    box.all();
    setWashWanted(false);
    box.engine->setAlbumColorsWanted(false);
    CHECK(box.shown("a") == "img:a@64", "off clears nothing");
    box.engine->setAlbumColorsWanted(true);
    CHECK(box.shown("a") == "(none)" && washWanted(), "on clears memory");
    box.wish({box.want("a")});
    box.all();
    box.engine->setAlbumColorsWanted(true);
    CHECK(box.shown("a") == "img:a@64", "once");
    setWashWanted(false);
}

}  // namespace

int main() {
    testHitAndMiss();
    testRetry();
    testTwoLaunches();
    testChange();
    testRecheckLimits();
    testClearDuringLoad();
    testClearDuringRecheck();
    testMount();
    testQuit();
    testQuitTimedOut();
    testPanels();
    testAlbumColors();
    TEST_MAIN_END();
}
