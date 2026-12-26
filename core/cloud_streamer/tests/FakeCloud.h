#pragma once
#include "CacheTestSupport.h"
#include "cloud_streamer/CloudStreamer.h"

// The component's parts on stand-ins for one thread, for the panel and the preferences page. Nothing happens until
// executor gets its turn. yt-dlp and Mixcloud answer at once then.
struct FakeCloud {
    struct YtDlp final : jl::Processes {
        struct Ended final : jl::RunningProcess {
            jl::ProcessId id() const override { return {}; }
            void terminateTree() override {}
        };
        jl::Result<std::shared_ptr<jl::RunningProcess>> start(jl::ProcessSpec spec, std::function<void(jl::ProcessResult)> done) override {
            { std::lock_guard lock(mutex); specs.push_back(spec); }
            if (spec.arguments.back() == "--version") done({.output = version});
            else if (!failure.empty()) done({.exitCode = 1, .errors = failure});
            else done({.output = answer});
            return std::shared_ptr<jl::RunningProcess>(std::make_shared<Ended>());
        }
        bool isAlive(jl::ProcessId) override { return false; }
        std::optional<std::string> findProgram(std::string_view) override { return std::nullopt; }
        // What was searched for, versions left out: "scsearch50:query"
        std::vector<std::string> searches() {
            std::lock_guard lock(mutex);
            std::vector<std::string> out;
            for (const auto& s : specs) if (s.arguments.back() != "--version") out.push_back(s.arguments.back());
            return out;
        }
        std::mutex mutex;
        std::vector<jl::ProcessSpec> specs;
        std::string version = "2026.12.01\n", answer = R"({"entries": []})", failure;   // failure: said in place of an answer
    };
    struct Online final : jl::Reachability {
        bool online() const override { return true; }
        jl::TimerToken onChange(jl::Task) override { return {}; }
    };

    static constexpr const char* kProgram = "/opt/homebrew/bin/yt-dlp";
    static constexpr const char* kPictures = jl::path::kNative == jl::path::Style::Windows ? "C:\\pictures" : "/pictures";
    static constexpr const char* kMetadata = jl::path::kNative == jl::path::Style::Windows ? "C:\\metadata" : "/metadata";
    // Two rows: Alpha by DJ One, 3:45, with a picture, and Beta by nobody, of unknown length
    static constexpr const char* kTwoTracks = R"({"entries": [
        {"id": "1", "title": "Alpha", "uploader": "DJ One", "url": "https://soundcloud.com/dj-one/alpha", "duration": 225, "thumbnails": [{"id": "large", "url": "https://img.example/alpha.png"}]},
        {"id": "2", "title": "Beta", "url": "https://soundcloud.com/dj-two/beta"}]})";

    std::shared_ptr<jl::ManualClock> clock = std::make_shared<jl::ManualClock>();
    std::shared_ptr<jl::ManualExecutor> executor = std::make_shared<jl::ManualExecutor>(clock);
    std::shared_ptr<jl::MemoryFiles> files = std::make_shared<jl::MemoryFiles>(clock);
    YtDlp& ytDlp = *new YtDlp;
    std::shared_ptr<jl::FakeHttp> http = std::make_shared<jl::FakeHttp>([](const jl::HttpRequest& r) {
        if (r.url.starts_with("https://img.example/")) return jl::FakeHttp::text(200, "picture");
        return jl::FakeHttp::text(200, R"({"data": {"viewer": {"search": {"searchQuery": {"cloudcasts": {"edges": []}}}}}})");
    });
    std::shared_ptr<jl::SettingsStore> settings = jl::makeMemorySettings();
    std::shared_ptr<Lines> console = std::make_shared<Lines>();
    jl::cloud_streamer::CloudStreamer& cloud;

    FakeCloud() : cloud(make()) { cloud.start(); }

private:
    jl::cloud_streamer::CloudStreamer& make() {
        files->addFile(kProgram, "x");
        files->setExecutable(kProgram);
        jl::cloud_streamer::CloudPlatform p;
        p.clock = clock;
        p.executor = executor;
        p.files = files;
        p.processes = std::shared_ptr<jl::Processes>(&ytDlp, [](jl::Processes*) {});
        p.reachability = std::make_shared<Online>();
        p.settings = settings;
        p.console = console;
        p.makeHttp = [this](const jl::HttpClientOptions&) { return http; };
        p.ytDlp = jl::cloud_streamer::macYtDlpPlaces({});
        p.metadataFolder = kMetadata;
        p.thumbnailFolder = kPictures;
        return *new jl::cloud_streamer::CloudStreamer(std::move(p));
    }
};
