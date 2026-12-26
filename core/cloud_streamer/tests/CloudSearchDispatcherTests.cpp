#include "ThreadExecutor.h"
#include "cloud_streamer/CloudSearchDispatcher.h"
#include "common/tests/Check.h"

using namespace jl::cloud_streamer;

static ThreadExecutor& executor() {
    static auto* const made = new ThreadExecutor;
    return *made;
}

// Controls and observes a fake backend from the test.
struct FakeControl {
    std::atomic<int> entered{0};
    std::atomic<int> running{0};
    std::atomic<int> maxRunning{0};
    std::atomic<int> sawAbort{0};
    std::atomic<bool> release{false};
    int waitForPeers = 0;   // > 0: return once this many calls ran at the same time
    bool immediate = false; // return results at once
    JLCloudError failWith = JLCloudError::None;
    bool failNetworkDown = false;
};

static SearchBackend makeBackend(std::shared_ptr<FakeControl> ctl) {
    return [ctl](const std::string& query, int, int, std::atomic<bool>* abort) {
        SearchOutcome result;
        ctl->entered++;
        int now = ++ctl->running;
        int seen = ctl->maxRunning.load();
        while (now > seen && !ctl->maxRunning.compare_exchange_weak(seen, now)) {}

        const auto start = std::chrono::steady_clock::now();
        while (!ctl->immediate) {
            if (abort->load()) {
                ctl->sawAbort++;
                ctl->running--;
                result.error = JLCloudError::SearchCancelled;
                result.message = "Operation cancelled";
                return result;
            }
            if (ctl->release.load()) break;
            if (ctl->waitForPeers > 0 && ctl->maxRunning.load() >= ctl->waitForPeers) break;
            if (std::chrono::steady_clock::now() - start > std::chrono::seconds(20)) {
                ctl->running--;
                result.error = JLCloudError::SearchTimeout;
                result.message = "fake timeout";
                return result;
            }
            std::this_thread::sleep_for(std::chrono::milliseconds(2));
        }
        ctl->running--;
        if (ctl->failWith != JLCloudError::None) {
            result.error = ctl->failWith;
            result.networkDown = ctl->failNetworkDown;
            result.message = "fake failure";
            return result;
        }
        CloudTrack track;
        track.title = query;
        result.tracks = {track};
        return result;
    };
}

// Never destroyed: a lane may still run.
static CloudSearchDispatcher& dispatcher(std::shared_ptr<FakeControl> soundCloud, std::shared_ptr<FakeControl> mixcloud,
                                         std::shared_ptr<FakeControl> youTube = std::make_shared<FakeControl>()) {
    const std::shared_ptr<jl::Executor> shared(&executor(), [](jl::Executor*) {});
    return *new CloudSearchDispatcher(shared, {makeBackend(soundCloud), makeBackend(mixcloud), makeBackend(youTube)});
}

// Records one job's completions.
struct Recorder {
    int calls = 0;
    SearchOutcome outcome;
    bool offMain = false, insideStart = false;
};

static bool starting = false;

static std::shared_ptr<SearchJob> start(CloudSearchDispatcher& d, const std::string& query, SearchSite site,
                                        SearchClient client, Recorder& rec) {
    starting = true;
    auto job = d.start(query, site, client, 50, 30, [&rec](const SearchOutcome& outcome) {
        rec.calls++;
        rec.outcome = outcome;
        if (!executor().onMain()) rec.offMain = true;
        if (starting) rec.insideStart = true;
    });
    starting = false;
    return job;
}

// Overlapping searches: the first is cancelled and its backend sees the abort
// (the shared flag used to be reset by the second search); only the second delivers
TEST(overlapCancel) {
    auto sc = std::make_shared<FakeControl>();
    auto mc = std::make_shared<FakeControl>();
    CloudSearchDispatcher& d = dispatcher(sc, mc);
    Recorder& first = *new Recorder;
    Recorder& second = *new Recorder;

    const auto a = start(d, "first", SearchSite::SoundCloud, SearchClient::Browser, first);
    CHECK(a != nullptr);  // first job started
    CHECK(executor().spinUntil([&] { return sc->entered.load() == 1; }, 2));  // first backend running

    a->cancel();
    a->cancel();
    const auto b = start(d, "second", SearchSite::SoundCloud, SearchClient::Browser, second);
    CHECK(b && b->id() != a->id());  // second job has its own id

    CHECK(executor().spinUntil([&] { return sc->sawAbort.load() == 1; }, 2));  // first backend saw its abort
    sc->release = true;
    CHECK(executor().spinUntil([&] { return first.calls > 0 && second.calls > 0; }, 3));  // both completed
    executor().spinFor(0.05);

    CHECK(first.calls == 1);  // first completed once
    CHECK(first.outcome.tracks.empty());  // first delivered no results
    CHECK(first.outcome.cancelled());  // first reports cancelled
    CHECK(first.outcome.error == JLCloudError::SearchCancelled);  // raw cancel code carried
    CHECK(second.calls == 1);  // second completed once
    CHECK(second.outcome.error == JLCloudError::None);  // second has no error
    CHECK(second.outcome.tracks.size() == 1 && second.outcome.tracks[0].title == "second");  // second delivered its own results
    CHECK(sc->sawAbort.load() == 1);  // second backend was not aborted
    CHECK(!first.offMain && !second.offMain);  // delivered on main
}

// Each service has its own backend and queue; an unknown one is SoundCloud
TEST(services) {
    std::shared_ptr<FakeControl> controls[3];
    for (auto& control : controls) {
        control = std::make_shared<FakeControl>();
        control->immediate = true;
    }
    CloudSearchDispatcher& d = dispatcher(controls[0], controls[1], controls[2]);
    for (int service = 0; service < 3; service++) {
        Recorder& r = *new Recorder;
        const auto job = start(d, "q", static_cast<SearchSite>(service), SearchClient::Browser, r);
        CHECK(job->site() == static_cast<SearchSite>(service));  // the job names its service
        CHECK(executor().spinUntil([&] { return r.calls == 1; }, 2));  // completes
        for (int other = 0; other < 3; other++) {
            CHECK(controls[other]->entered.load() == (other <= service ? 1 : 0));  // only its own backend ran
        }
    }
    Recorder& r = *new Recorder;
    const auto odd = start(d, "q", static_cast<SearchSite>(7), SearchClient::Browser, r);
    CHECK(odd->site() == SearchSite::SoundCloud);  // a number from a newer version is SoundCloud
    CHECK(executor().spinUntil([&] { return r.calls == 1; }, 2));  // and completes
}

// A cancel after the backend returned still reports cancelled
TEST(cancelAfterReturn) {
    auto sc = std::make_shared<FakeControl>();
    sc->immediate = true;
    CloudSearchDispatcher& d = dispatcher(sc, sc);
    Recorder& rec = *new Recorder;
    const auto job = start(d, "q", SearchSite::SoundCloud, SearchClient::Browser, rec);
    // Main is not spun, so the delivery hop can't run before the cancel.
    for (int i = 0; i < 200 && !(sc->entered.load() == 1 && sc->running.load() == 0); i++) {
        std::this_thread::sleep_for(std::chrono::milliseconds(5));
    }
    CHECK(sc->entered.load() == 1 && sc->running.load() == 0);  // backend returned
    job->cancel();
    CHECK(executor().spinUntil([&] { return rec.calls > 0; }, 2));  // completed
    CHECK(rec.outcome.tracks.empty() && rec.outcome.cancelled());  // cancelled, not results
}

// A browser job and a provider job for the same service run side by side
TEST(clientsSideBySide) {
    auto sc = std::make_shared<FakeControl>();
    sc->waitForPeers = 2;
    auto mc = std::make_shared<FakeControl>();
    CloudSearchDispatcher& d = dispatcher(sc, mc);
    Recorder& browser = *new Recorder;
    Recorder& provider = *new Recorder;
    start(d, "b", SearchSite::SoundCloud, SearchClient::Browser, browser);
    start(d, "p", SearchSite::SoundCloud, SearchClient::Provider, provider);
    CHECK(executor().spinUntil([&] { return browser.calls > 0 && provider.calls > 0; }, 5));  // both completed
    CHECK(sc->maxRunning.load() == 2);  // ran at the same time
    CHECK(browser.outcome.tracks.size() == 1 && provider.outcome.tracks.size() == 1);  // both delivered results
}

// SoundCloud and Mixcloud browser jobs run side by side
TEST(servicesSideBySide) {
    auto both = std::make_shared<FakeControl>();
    both->waitForPeers = 2;
    CloudSearchDispatcher& d = dispatcher(both, both);
    Recorder& sc = *new Recorder;
    Recorder& mc = *new Recorder;
    start(d, "s", SearchSite::SoundCloud, SearchClient::Browser, sc);
    start(d, "m", SearchSite::Mixcloud, SearchClient::Browser, mc);
    CHECK(executor().spinUntil([&] { return sc.calls > 0 && mc.calls > 0; }, 5));  // both completed
    CHECK(both->maxRunning.load() == 2);  // ran at the same time
    CHECK(sc.outcome.tracks.size() == 1 && mc.outcome.tracks.size() == 1);  // both delivered results
}

// Two jobs of one client and service run one after the other
TEST(sameQueueSerial) {
    auto sc = std::make_shared<FakeControl>();
    CloudSearchDispatcher& d = dispatcher(sc, sc);
    Recorder& one = *new Recorder;
    Recorder& two = *new Recorder;
    start(d, "1", SearchSite::SoundCloud, SearchClient::Browser, one);
    start(d, "2", SearchSite::SoundCloud, SearchClient::Browser, two);
    executor().spinFor(0.1);
    CHECK(sc->entered.load() == 1);  // second waits for the first
    sc->release = true;
    CHECK(executor().spinUntil([&] { return one.calls > 0 && two.calls > 0; }, 3));  // both completed
    CHECK(sc->maxRunning.load() == 1);  // never at the same time
}

// A job cancelled while it waits for its turn never asks the service
TEST(cancelledBeforeItsTurn) {
    auto sc = std::make_shared<FakeControl>();
    CloudSearchDispatcher& d = dispatcher(sc, sc);
    Recorder& one = *new Recorder;
    Recorder& two = *new Recorder;
    start(d, "1", SearchSite::SoundCloud, SearchClient::Browser, one);
    CHECK(executor().spinUntil([&] { return sc->entered.load() == 1; }));
    start(d, "2", SearchSite::SoundCloud, SearchClient::Browser, two)->cancel();
    sc->release = true;
    CHECK(executor().spinUntil([&] { return one.calls > 0 && two.calls > 0; }));
    CHECK(one.outcome.tracks.size() == 1 && two.outcome.cancelled());
    CHECK(sc->entered.load() == 1);
}

// Nothing is delivered inside the start call
TEST(notInsideStart) {
    auto sc = std::make_shared<FakeControl>();
    sc->immediate = true;
    CloudSearchDispatcher& d = dispatcher(sc, sc);
    Recorder& rec = *new Recorder;
    Recorder& empty = *new Recorder;
    start(d, "q", SearchSite::SoundCloud, SearchClient::Browser, rec);
    start(d, "", SearchSite::Mixcloud, SearchClient::Provider, empty);
    CHECK(rec.calls == 0 && empty.calls == 0);  // no completion before the run loop turns
    CHECK(executor().spinUntil([&] { return rec.calls > 0 && empty.calls > 0; }, 2));  // completed later
    CHECK(!rec.insideStart && !empty.insideStart);  // never inside the start call
    CHECK(rec.outcome.tracks.size() == 1);  // results delivered
    CHECK(empty.outcome.error == JLCloudError::SearchNoResults);  // empty query reports no results
    CHECK(sc->entered.load() == 1);  // empty query never reaches the backend
}

// Backend errors pass through with the raw code and networkDown
TEST(errorPassThrough) {
    auto mc = std::make_shared<FakeControl>();
    mc->immediate = true;
    mc->failWith = JLCloudError::RateLimited;
    auto mc2 = std::make_shared<FakeControl>();
    mc2->immediate = true;
    mc2->failWith = JLCloudError::NetworkError;
    mc2->failNetworkDown = true;
    CloudSearchDispatcher& d1 = dispatcher(mc2, mc);
    Recorder& limited = *new Recorder;
    Recorder& offline = *new Recorder;
    start(d1, "q", SearchSite::Mixcloud, SearchClient::Browser, limited);
    start(d1, "q", SearchSite::SoundCloud, SearchClient::Browser, offline);
    CHECK(executor().spinUntil([&] { return limited.calls > 0 && offline.calls > 0; }, 2));  // completed
    CHECK(limited.outcome.error == JLCloudError::RateLimited);  // rate limited code
    CHECK(static_cast<uint32_t>(limited.outcome.error) == 24);  // raw 24
    CHECK(!limited.outcome.networkDown);  // network not down
    CHECK(limited.outcome.message == "fake failure");  // message kept
    CHECK(offline.outcome.error == JLCloudError::NetworkError);  // network error code
    CHECK(offline.outcome.networkDown);  // network down carried
}

// Nothing is delivered after shutdown, and nothing starts
TEST(shutdown) {
    auto sc = std::make_shared<FakeControl>();
    auto fast = std::make_shared<FakeControl>();
    fast->immediate = true;
    CloudSearchDispatcher& d = dispatcher(sc, fast);
    Recorder& running = *new Recorder;
    Recorder& finished = *new Recorder;
    Recorder& late = *new Recorder;
    start(d, "slow", SearchSite::SoundCloud, SearchClient::Browser, running);
    CHECK(executor().spinUntil([&] { return sc->entered.load() == 1; }, 2));  // slow backend running
    start(d, "fast", SearchSite::Mixcloud, SearchClient::Provider, finished);
    // Let the fast backend return without spinning main, so its delivery hop is pending.
    for (int i = 0; i < 200 && fast->entered.load() == 0; i++) {
        std::this_thread::sleep_for(std::chrono::milliseconds(5));
    }
    std::this_thread::sleep_for(std::chrono::milliseconds(20));

    d.shutdown();
    d.shutdown();
    const auto after = start(d, "after", SearchSite::SoundCloud, SearchClient::Browser, late);
    CHECK(after == nullptr);  // start after shutdown gives nil

    CHECK(executor().spinUntil([&] { return sc->sawAbort.load() == 1; }, 2));  // running backend aborted
    executor().spinFor(0.2);
    CHECK(running.calls == 0);  // running job delivers nothing
    CHECK(finished.calls == 0);  // finished job's pending delivery dropped
    CHECK(late.calls == 0);  // nothing delivered for a refused start
    CHECK(sc->entered.load() == 1);  // refused start never reaches the backend
}

TEST(laneNames) {
    CHECK_EQ(CloudSearchDispatcher::laneName(SearchClient::Provider, SearchSite::SoundCloud), "com.jendalen.cloudsearch.provider.soundcloud");
    CHECK_EQ(CloudSearchDispatcher::laneName(SearchClient::Provider, SearchSite::Mixcloud), "com.jendalen.cloudsearch.provider.mixcloud");
    CHECK_EQ(CloudSearchDispatcher::laneName(SearchClient::Browser, SearchSite::YouTube), "com.jendalen.cloudsearch.browser.youtube");
}
