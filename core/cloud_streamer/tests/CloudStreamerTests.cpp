#include "CacheTestSupport.h"
#include "ThreadExecutor.h"
#include "cloud_streamer/CloudStreamer.h"
#include <algorithm>

// The parts put together: who searches where, and the start and the end of the component.
using namespace jl;
using namespace jl::cloud_streamer;

namespace {
constexpr bool kWindows = path::kNative == path::Style::Windows;
const std::string kMetadata = kWindows ? "C:\\metadata" : "/metadata", kPictures = kWindows ? "C:\\pictures" : "/pictures";

// yt-dlp: gives its version, and one search result named after its last argument. While held, it runs until it is ended.
struct FakeYtDlp final : Processes {
    struct Started final : RunningProcess {
        ProcessId id() const override { return {}; }
        void terminateTree() override { ended = true; }
        std::atomic<bool> ended{false};
    };
    Result<std::shared_ptr<RunningProcess>> start(ProcessSpec spec, std::function<void(ProcessResult)> done) override {
        { std::lock_guard lock(mutex); specs.push_back(spec); }
        const auto process = std::make_shared<Started>();
        std::thread([this, spec, done = std::move(done), process] {
            if (spec.arguments.back() == "--version") return done({.output = "2026.12.01\n"});
            ++searching;
            while (held && !process->ended) std::this_thread::sleep_for(Millis(1));
            if (process->ended) return done({.exitCode = 15, .signalled = true});
            done({.output = R"({"entries": [{"id": "1", "title": ")" + spec.arguments.back() + R"(", "url": "https://soundcloud.com/dj-one/a", "duration": 60}]})"});
        }).detach();
        return std::shared_ptr<RunningProcess>(process);
    }
    bool isAlive(ProcessId) override { return false; }
    std::optional<std::string> findProgram(std::string_view) override { return std::nullopt; }
    ProcessSpec last() { std::lock_guard lock(mutex); return specs.back(); }
    size_t count() { std::lock_guard lock(mutex); return specs.size(); }
    std::mutex mutex;
    std::vector<ProcessSpec> specs;
    std::atomic<bool> held{false};
    std::atomic<int> searching{0};
};
struct Online final : Reachability {
    bool online() const override { return true; }
    TimerToken onChange(Task) override { return {}; }
};

struct World {
    ThreadExecutor& executor = *new ThreadExecutor;                // a worker may still end after the test
    std::shared_ptr<ManualClock> clock = std::make_shared<ManualClock>();
    std::shared_ptr<MemoryFiles> files = std::make_shared<MemoryFiles>(clock);
    FakeYtDlp& ytDlp = *new FakeYtDlp;
    std::shared_ptr<FakeHttp> http = std::make_shared<FakeHttp>([](const HttpRequest&) {
        return FakeHttp::text(200, R"({"data": {"viewer": {"search": {"searchQuery": {"cloudcasts": {"edges": []}}}}}})");
    });
    std::shared_ptr<SettingsStore> settings = makeMemorySettings();
    std::shared_ptr<Lines> console = std::make_shared<Lines>();
    int clients = 0;
    CloudStreamer& cloud;

    World() : cloud(make()) {}
    CloudStreamer& make() {
        files->addFile("/opt/homebrew/bin/yt-dlp", "x");
        files->setExecutable("/opt/homebrew/bin/yt-dlp");
        CloudPlatform p;
        p.clock = clock;
        p.executor = std::shared_ptr<Executor>(&executor, [](Executor*) {});
        p.files = files;
        p.processes = std::shared_ptr<Processes>(&ytDlp, [](Processes*) {});
        p.reachability = std::make_shared<Online>();
        p.settings = settings;
        p.console = console;
        p.makeHttp = [this](const HttpClientOptions&) { ++clients; return http; };
        p.ytDlp = macYtDlpPlaces({});
        p.metadataFolder = kMetadata;
        p.thumbnailFolder = kPictures;
        return *new CloudStreamer(std::move(p));
    }
    SearchOutcome search(SearchSite site, int maxResults, int timeoutSeconds) {
        const auto out = std::make_shared<std::optional<SearchOutcome>>();
        CHECK(cloud.searches.start("řeka", site, SearchClient::Browser, maxResults, timeoutSeconds, [out](const SearchOutcome& o) { *out = o; }) != nullptr);
        CHECK(executor.spinUntil([&] { return out->has_value(); }));
        return out->value_or(SearchOutcome{});
    }
};
}

TEST(searchesBySite) {
    World w;
    w.cloud.start();
    CHECK_EQ(w.clients, 3);                                        // pictures, ranges and Mixcloud, each with settings of its own
    SearchOutcome o = w.search(SearchSite::SoundCloud, 7, 9);
    CHECK(o.error == JLCloudError::None && o.tracks.size() == 1);
    CHECK_EQ(o.tracks.at(0).title, "scsearch7:řeka");
    CHECK_EQ(w.ytDlp.last().program, "/opt/homebrew/bin/yt-dlp");
    CHECK(w.ytDlp.last().timeLimit == std::chrono::seconds(9));
    o = w.search(SearchSite::YouTube, 8, 10);
    CHECK_EQ(o.tracks.at(0).title, "ytsearch8:řeka");
    CHECK(w.ytDlp.last().timeLimit == std::chrono::seconds(10));
    CHECK(w.http->requests().empty());

    const size_t before = w.ytDlp.count();
    o = w.search(SearchSite::Mixcloud, 5, 11);
    CHECK_EQ(w.ytDlp.count(), before);                             // Mixcloud needs no yt-dlp
    CHECK_EQ(w.http->requests().size(), 1);
    const HttpRequest request = w.http->requests().at(0);
    CHECK(request.url == "https://app.mixcloud.com/graphql?query=" + MixcloudParser::buildSearchQuery("řeka", 5));
    CHECK(request.totalTimeout == std::chrono::seconds(11));
    w.cloud.quit();
}

TEST(startAndQuit) {
    World w;
    CHECK(w.settings->getString("foo_jl_cloud_streamer.ytdlp_path", "").empty());
    w.cloud.start();
    CHECK_EQ(w.cloud.config->getYtDlpPath(), "/opt/homebrew/bin/yt-dlp");   // found and kept
    CHECK(w.console->all == std::vector<std::string>{"Component loaded"});   // no debug lines, they are off
    w.cloud.config->setDebugLoggingEnabled(true);
    w.cloud.debug->line("a");
    CHECK(w.console->has("a"));

    TrackInfo info;
    info.title = "Kept";
    w.cloud.metadata->set("soundcloud://dj-one/a", info);
    w.ytDlp.held = true;
    int calls = 0;
    w.cloud.searches.start("a", SearchSite::SoundCloud, SearchClient::Browser, 5, 60, [&](const SearchOutcome&) { ++calls; });
    CHECK(w.executor.spinUntil([&] { return w.ytDlp.searching == 1; }));
    w.cloud.quit();                                                // ends it, or the program would run for ever
    CHECK_EQ(w.console->all.back(), "Component unloading");
    w.executor.spinFor(0.1);
    CHECK_EQ(calls, 0);
    CHECK(!w.cloud.searches.start("a", SearchSite::Mixcloud, SearchClient::Provider, 5, 9, [&](const SearchOutcome&) { ++calls; }));
    CHECK_EQ(w.cloud.resolver.resolve("soundcloud://dj-one/a").errorMessage, "Resolver is shutdown");

    MetadataCache next(w.files, w.cloud.executor, w.clock, w.console, kMetadata);
    next.initialize();
    CHECK(next.get("soundcloud://dj-one/a").has_value() && next.get("soundcloud://dj-one/a")->title == "Kept");
}
