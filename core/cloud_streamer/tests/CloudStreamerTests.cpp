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

// yt-dlp: gives its version, one search result named after its last argument, or one track's data. While held, it runs until
// it is ended.
struct FakeYtDlp final : Processes {
    struct Started final : RunningProcess {
        ProcessId id() const override { return {}; }
        void terminateTree() override { ended = true; }
        std::atomic<bool> ended{false};
    };
    Result<std::shared_ptr<RunningProcess>> start(ProcessSpec spec, std::function<void(ProcessResult)> done) override {
        const auto process = std::make_shared<Started>();
        { std::lock_guard lock(mutex); specs.push_back(spec); processes.push_back(process); }
        std::thread([this, spec, done = std::move(done), process] {
            if (spec.arguments.back() == "--version") return done({.output = "2026.12.01\n"});
            ++searching;
            while (held && !process->ended) std::this_thread::sleep_for(Millis(1));
            if (process->ended) return done({.exitCode = 15, .signalled = true});
            if (spec.arguments.front() == "-j") return done({.output = R"({"title": "Track", "url": "https://cdn.example/a"})"});
            done({.output = R"({"entries": [{"id": "1", "title": ")" + spec.arguments.back() + R"(", "url": "https://soundcloud.com/dj-one/a", "duration": 60}]})"});
        }).detach();
        return std::shared_ptr<RunningProcess>(process);
    }
    bool isAlive(ProcessId) override { return false; }
    std::optional<std::string> findProgram(std::string_view) override { return std::nullopt; }
    ProcessSpec last() { std::lock_guard lock(mutex); return specs.back(); }
    bool lastEnded() { std::lock_guard lock(mutex); return processes.back()->ended; }
    size_t count() { std::lock_guard lock(mutex); return specs.size(); }
    std::mutex mutex;
    std::vector<ProcessSpec> specs;
    std::vector<std::shared_ptr<Started>> processes;
    std::atomic<bool> held{false};
    std::atomic<int> searching{0};
};
struct Online final : Reachability {
    bool online() const override { return true; }
    TimerToken onChange(Task) override { return {}; }
};

// Settings in memory whose writes can be made to fail.
struct Failing final : SettingsStore {
    std::int64_t getInt(const std::string& k, std::int64_t f) override { return in->getInt(k, f); }
    double getFloat(const std::string& k, double f) override { return in->getFloat(k, f); }
    bool getBool(const std::string& k, bool f) override { return in->getBool(k, f); }
    std::string getString(const std::string& k, const std::string& f) override { return in->getString(k, f); }
    Bytes getBlob(const std::string& k) override { return in->getBlob(k); }
    void setInt(const std::string& k, std::int64_t v) override { if (!lost(k)) in->setInt(k, v); }
    void setFloat(const std::string& k, double v) override { if (!lost(k)) in->setFloat(k, v); }
    void setBool(const std::string& k, bool v) override { if (!lost(k)) in->setBool(k, v); }
    void setString(const std::string& k, const std::string& v) override { if (!lost(k)) in->setString(k, v); }
    void setBlob(const std::string& k, ByteView v) override { if (!lost(k)) in->setBlob(k, v); }
    void erase(const std::string& k) override { in->erase(k); }
    std::vector<std::string> keys(const std::string& p) override { return in->keys(p); }
    void transaction(const std::function<void()>& body) override { body(); }
    void flush() override {}
    Presence presence(const std::string& k) override { return in->presence(k); }
    void onFailedWrite(FailedWrite f) override { failed = std::move(f); }
    bool lost(const std::string& k) { if (fails && failed) failed(k, "why"); return fails; }
    std::unique_ptr<SettingsStore> in = makeMemorySettings();
    FailedWrite failed;
    bool fails = false;
};

struct World {
    ThreadExecutor& executor = *new ThreadExecutor;                // a worker may still end after the test
    std::shared_ptr<ManualClock> clock = std::make_shared<ManualClock>();
    std::shared_ptr<MemoryFiles> files = std::make_shared<MemoryFiles>(clock);
    FakeYtDlp& ytDlp = *new FakeYtDlp;
    struct Client { HttpClientOptions options; std::shared_ptr<FakeHttp> http; };
    std::vector<Client> clients;
    std::shared_ptr<Failing> settings = std::make_shared<Failing>();
    std::shared_ptr<Lines> console = std::make_shared<Lines>();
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
        p.makeHttp = [this](const HttpClientOptions& options) {
            clients.push_back({options, std::make_shared<FakeHttp>([](const HttpRequest&) {
                return FakeHttp::text(200, R"({"data": {"viewer": {"search": {"searchQuery": {"cloudcasts": {"edges": []}}}}}})");
            })});
            return clients.back().http;
        };
        p.ytDlp = macYtDlpPlaces({});
        p.metadataFolder = kMetadata;
        p.thumbnailFolder = kPictures;
        return *new CloudStreamer(std::move(p));
    }
    // The one client that was asked for this address.
    Client asked(const std::string& address) {
        Client found;
        for (const Client& c : clients) {
            for (const HttpRequest& r : c.http->requests()) {
                if (!r.url.starts_with(address)) continue;
                CHECK(!found.http || found.http == c.http);
                found = c;
            }
        }
        CHECK(found.http != nullptr);
        return found.http ? found : clients.at(0);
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
    CHECK_EQ(w.clients.size(), 3);                                        // pictures, ranges and Mixcloud, each with settings of its own
    SearchOutcome o = w.search(SearchSite::SoundCloud, 7, 9);
    CHECK(o.error == JLCloudError::None && o.tracks.size() == 1);
    CHECK_EQ(o.tracks.at(0).title, "scsearch7:řeka");
    CHECK_EQ(w.ytDlp.last().program, "/opt/homebrew/bin/yt-dlp");
    CHECK(w.ytDlp.last().timeLimit == std::chrono::seconds(9));
    o = w.search(SearchSite::YouTube, 8, 10);
    CHECK_EQ(o.tracks.at(0).title, "ytsearch8:řeka");
    CHECK(w.ytDlp.last().timeLimit == std::chrono::seconds(10));
    for (const auto& client : w.clients) CHECK(client.http->requests().empty());

    const size_t before = w.ytDlp.count();
    o = w.search(SearchSite::Mixcloud, 5, 11);
    CHECK_EQ(w.ytDlp.count(), before);                             // Mixcloud needs no yt-dlp
    const auto http = w.asked("https://app.mixcloud.com/").http;
    CHECK_EQ(http->requests().size(), 1);
    const HttpRequest request = http->requests().at(0);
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
    // Nobody aborts this lookup, so it ends only if quit ends yt-dlp.
    std::thread lookup([&] { w.cloud.ytDlp.extractMetadata("soundcloud://dj-one/b"); });
    CHECK(w.executor.spinUntil([&] { return w.ytDlp.searching == 2; }));
    w.cloud.streams->set("soundcloud://dj-one/a", "https://cdn.example/a", CloudService::SoundCloud);
    CHECK_EQ(w.cloud.streams->size(), 1);
    w.cloud.quit();
    CHECK(w.executor.spinUntil([&] { return w.ytDlp.lastEnded(); }));
    w.ytDlp.held = false;                                          // so that the thread ends in any case
    lookup.join();
    CHECK_EQ(w.cloud.streams->size(), 0);
    std::string refused;
    w.cloud.thumbnails->fetch("https://img.example/a.png", [&](const ThumbnailResult& r) { refused = r.errorMessage; });
    CHECK_EQ(refused, "Cache not initialized or invalid URL");
    CHECK_EQ(w.console->all.back(), "Component unloading");
    w.executor.spinFor(0.1);
    CHECK_EQ(calls, 0);
    CHECK(!w.cloud.searches.start("a", SearchSite::Mixcloud, SearchClient::Provider, 5, 9, [&](const SearchOutcome&) { ++calls; }));
    CHECK_EQ(w.cloud.resolver.resolve("soundcloud://dj-one/a").errorMessage, "Resolver is shutdown");

    MetadataCache next(w.files, w.cloud.executor, w.clock, w.console, kMetadata);
    next.initialize();
    CHECK(next.get("soundcloud://dj-one/a").has_value() && next.get("soundcloud://dj-one/a")->title == "Kept");
}

TEST(eachClientHasItsOwnUse) {
    World w;
    w.cloud.start();
    std::optional<ThumbnailResult> picture;
    const std::string address = "https://img.example/a.png";
    w.cloud.thumbnails->fetch(address, [&](const ThumbnailResult& r) { picture = r; });
    const auto waiting = [&] { return std::any_of(w.clients.begin(), w.clients.end(), [](const auto& c) { return c.http->waiting() > 0; }); };
    CHECK(w.executor.spinUntil(waiting));
    const auto pictures = w.asked(address);
    CHECK(pictures.options.cookies && pictures.options.diskCache);
    pictures.http->deliverAll();
    CHECK(w.executor.spinUntil([&] { return picture.has_value(); }));
    CHECK(picture->success);
    CHECK_EQ(picture->filePath, path::join(kPictures, ThumbnailCache::fileNameFor(address)));
    CHECK(w.files->exists(picture->filePath));

    w.cloud.fetchRange("https://cdn.example/a", 0, 10, [](const RangeResponse&) {});
    const auto ranges = w.asked("https://cdn.example/a");
    CHECK(!ranges.options.cookies && !ranges.options.diskCache);
    w.search(SearchSite::Mixcloud, 5, 11);
    const auto mixcloud = w.asked("https://app.mixcloud.com/");
    CHECK(mixcloud.options.cookies && mixcloud.options.diskCache);
    CHECK(mixcloud.http != pictures.http && mixcloud.http != ranges.http);
    w.cloud.quit();
}

TEST(lookups) {
    World w;
    w.cloud.start();
    const ResolveResult r = w.cloud.resolver.resolve("mixcloud://dj-one/mix-a");
    CHECK(r.success && r.streamURL == "https://cdn.example/a");
    CHECK_EQ(w.ytDlp.last().arguments.back(), "https://www.mixcloud.com/dj-one/mix-a/");
    const Bytes body = w.asked("https://app.mixcloud.com/graphql").http->requests().back().body;
    CHECK_EQ(std::string(body.begin(), body.end()), MixcloudParser::buildTracklistQuery("dj-one", "mix-a"));

    w.ytDlp.held = true;
    const int before = w.ytDlp.searching;
    const ResolveResult stopped = w.cloud.resolver.resolveAbortable("soundcloud://dj-one/a", true, [&] { return w.ytDlp.searching > before; });
    CHECK(stopped.error == JLCloudError::Cancelled);
    CHECK(w.executor.spinUntil([&] { return w.ytDlp.lastEnded(); }));   // yt-dlp is ended behind it
    w.cloud.quit();
}

TEST(settingThatIsNotSaved) {
    World w;
    w.cloud.config->setCacheEnabled(false);
    CHECK(w.console->all.empty());
    w.settings->fails = true;
    w.cloud.config->setCacheEnabled(true);
    w.cloud.config->setStreamCacheTTL(true, 5);
    w.cloud.config->setYtDlpPath("/x");
    CHECK(w.console->all == std::vector<std::string>(3, "Failed to save config value"));
    CHECK(!w.cloud.config->isCacheEnabled());
}
