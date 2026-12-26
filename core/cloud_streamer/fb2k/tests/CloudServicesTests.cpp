#include "fb2k/tests/FakeHost.h"
#include "cloud_streamer/fb2k/CloudAlbumArt.h"
#include "cloud_streamer/fb2k/CloudHost.h"
#include "cloud_streamer/fb2k/CloudInputDecoder.h"
#include "cloud_streamer/fb2k/CloudLinkResolver.h"
#include "cloud_streamer/fb2k/CloudSources.h"
#include "cloud_streamer/tests/ThreadExecutor.h"
#include "common/tests/Check.h"
#include "common/tests/Fakes.h"
#include <algorithm>

// What foobar2000 calls, on a made-up yt-dlp and a made-up network. No decoder of foobar2000's is here, so nothing plays.
using namespace jl;
using namespace jl::cloud_streamer;

namespace {
ThreadExecutor& executor = *new ThreadExecutor;
std::atomic<int> lookups{0}, downloads{0};
std::atomic<bool> found{true}, held{false}, namesAddress{false};

// yt-dlp: answers at once, or never while held.
struct FakeYtDlp final : Processes {
    struct Started final : RunningProcess {
        ProcessId id() const override { return {}; }
        void terminateTree() override { stop = true; }
        std::atomic<bool> stop{false};
    };
    Result<std::shared_ptr<RunningProcess>> start(ProcessSpec spec, std::function<void(ProcessResult)> done) override {
        const auto process = std::make_shared<Started>();
        std::thread([spec, done = std::move(done), process] {
            if (spec.arguments.at(0) == "--version") return done({.output = "2026.12.01\n"});
            ++lookups;
            while (held && !process->stop) std::this_thread::sleep_for(Millis(1));
            if (!found) return done({.exitCode = 1, .errors = namesAddress ? "HTTP Error 403: https://cdn.example/a.mp3?Signature=SECRET" : "no such track"});
            done({.output = R"({"title": "T", "uploader": "U", "duration": 60, "url": "https://cdn.example/a.mp3?Policy=SECRET&Signature=SECRET", "thumbnail": "https://img.example/a.jpg"})"});
        }).detach();
        return std::shared_ptr<RunningProcess>(process);
    }
    bool isAlive(ProcessId) override { return false; }
    std::optional<std::string> findProgram(std::string_view) override { return std::nullopt; }
};
struct FakeNetwork final : HttpClient {
    void send(HttpRequest request, CancelToken, HttpDone done) override {
        ++downloads;
        const bool there = request.url == "https://img.example/a.jpg";
        std::thread([there, done = std::move(done)] { done(FakeHttp::text(there ? 200 : 404, "picture")); }).detach();
    }
    Result<HttpResponse> sendAndWait(HttpRequest, const std::function<bool()>&) override { return Error{ErrorKind::Failed, 0, ""}; }
};
struct Online final : Reachability {
    bool online() const override { return true; }
    TimerToken onChange(Task) override { return {}; }
};
struct ToConsole final : Log {
    void line(std::string_view text) override { console::print(("[Cloud Streamer] " + std::string(text)).c_str()); }
};

struct Abort final : abort_callback {
    std::atomic<bool> on{false};
    bool is_aborting() const override { return on; }
    abort_callback_event get_abort_event() const override { return infiniteWait(); }
};

// A library that knows no track.
struct EmptyLibrary : metadb {
    inline static std::vector<std::string> asked;
    void database_lock() override {}
    void database_unlock() override {}
    void handle_create(metadb_handle_ptr&, const playable_location& at) override {
        asked.emplace_back(at.get_path());
        throw std::runtime_error("no library");
    }
};
void addLibrary() {
    static const bool added = [] { host().services.emplace_back(metadb::class_guid, new service_impl_t<EmptyLibrary>()); return true; }();
    (void)added;
}

// A decoder of foobar2000's that names what it was given.
const std::string kNamed = "Can't read https://cdn.example/a.mp3?Policy=SECRET&Signature=SECRET: HTTP 500";
std::atomic<bool> opens{true};
struct BrokenDecoder : CloudInputDecoder {
    void initialize(t_uint32, unsigned, abort_callback&) override {}
    bool run(audio_chunk&, abort_callback&) override { pfc::throw_exception_with_message<exception_io_data>(kNamed.c_str()); }
    void seek(double, abort_callback&) override { throw std::runtime_error(kNamed); }
    t_filestats get_file_stats(abort_callback&) override { pfc::throw_exception_with_message<exception_io_not_found>(kNamed.c_str()); }
};
struct BrokenInput : CloudInputEntry {
    bool is_our_path(const char* path, const char*) override { return std::string_view(path).starts_with("https://cdn.example/"); }
    void open_for_decoding(service_ptr_t<input_decoder>& out, service_ptr_t<file>, const char*, abort_callback&) override {
        if (!opens) pfc::throw_exception_with_message<exception_io_unsupported_format>(kNamed.c_str());
        out = new service_impl_t<BrokenDecoder>();
    }
};

template <class F> std::string thrown(F body) {
    try { body(); } catch (const std::exception& e) { return e.what(); }
    return "(nothing)";
}
bool said(const std::string& line, const std::string& mark = "") {
    return std::find(FakeConsole::lines.begin(), FakeConsole::lines.end(), mark + "[Cloud Streamer] " + line) != FakeConsole::lines.end();
}
}

JL_COMPONENT_BEGIN(cloud_streamer)
CloudPlatform cloudPlatform() {
    const auto clock = std::make_shared<ManualClock>();
    const auto files = std::make_shared<MemoryFiles>(clock);
    files->addFile("/opt/homebrew/bin/yt-dlp", "x");
    files->setExecutable("/opt/homebrew/bin/yt-dlp");
    CloudPlatform p;
    p.clock = clock;
    p.executor = std::shared_ptr<Executor>(&::executor, [](Executor*) {});
    p.files = files;
    p.processes = std::make_shared<FakeYtDlp>();
    p.reachability = std::make_shared<Online>();
    p.settings = makeMemorySettings();
    p.console = std::make_shared<ToConsole>();
    p.makeHttp = [](const HttpClientOptions&) { return std::make_shared<FakeNetwork>(); };
    p.ytDlp = macYtDlpPlaces({});
    p.metadataFolder = "C:\\metadata";
    p.thumbnailFolder = "C:\\pictures";
    return p;
}
JL_COMPONENT_END

TEST(start) {
    host();
    cloud().start();
    CHECK(said("Component loaded"));
    CHECK_EQ(cloud().config->getYtDlpPath(), "/opt/homebrew/bin/yt-dlp");
    CHECK(sourceState(CloudService::SoundCloud).state == sourceState(CloudService::Mixcloud).state);
}

TEST(inputPaths) {
    service_impl_t<CloudInputEntry> entry;
    for (const char* path : {"soundcloud://dj-one/a", "mixcloud://dj-one/a", "youtube://-bC_dE3fGh4", "https://soundcloud.com/dj-one/a",
                             "https://www.mixcloud.com/dj-one/a/", "https://www.youtube.com/watch?v=-bC_dE3fGh4"}) CHECK(entry.is_our_path(path, ""));
    for (const char* path : {"", "https://soundcloud.com/dj-one", "https://soundcloud.com/dj-one/sets/a", "https://example.com/a", "/music/a.mp3"}) CHECK(!entry.is_our_path(path, "mp3"));
    CHECK(!entry.is_our_path(nullptr, ""));
    CHECK(!entry.is_our_content_type("audio/mp4"));
    CHECK_EQ(std::string(entry.get_name()), "Cloud Streamer (Mixcloud/SoundCloud/YouTube)");
    CHECK(entry.get_guid() == service_impl_t<CloudAlbumArtExtractor>().get_guid());
    CHECK(entry.get_preferences_guid() == pfc::guid_null);
    CHECK_EQ(entry.get_flags(), 0);
    CHECK(!entry.is_low_merit());
}

TEST(info) {
    host();
    Abort abort;
    service_impl_t<CloudInputEntry> entry;
    const auto lengthAndTitle = [&](const char* path) {
        service_ptr_t<input_info_reader> reader;
        entry.open_for_info_read(reader, nullptr, path, abort);
        CHECK(reader->get_subsong_count() == 1 && reader->get_subsong(0) == 0);
        CHECK(reader->get_file_stats(abort).m_size == filesize_invalid);
        file_info_impl info;
        reader->get_info(0, info, abort);
        const char* const title = info.meta_get("title", 0);
        return std::pair<double, std::string>(info.get_length(), title ? title : "");
    };
    CHECK_EQ(lengthAndTitle("soundcloud://dj-one/info-one").first, 0.0);   // from the address alone
    CHECK_EQ(lookups, 0);
    TrackInfo known;
    known.title = "Known";
    known.duration = 61;
    cloud().metadata->set("soundcloud://dj-one/info-one", known);
    CHECK(lengthAndTitle("soundcloud://dj-one/info-one") == std::pair<double, std::string>(61, "Known"));
    CHECK(lengthAndTitle("https://soundcloud.com/dj-one/info-one") == std::pair<double, std::string>(61, "Known"));
    service_ptr_t<input_info_writer> writer;
    CHECK_EQ(thrown([&] { entry.open_for_info_write(writer, nullptr, "soundcloud://dj-one/a", abort); }), "Cloud streams are read-only");
}

TEST(notOpened) {
    host();
    Abort abort;
    service_impl_t<CloudInputEntry> entry;
    const auto why = [&](const char* path) {
        service_ptr_t<input_decoder> decoder;
        return thrown([&] { entry.open_for_decoding(decoder, nullptr, path, abort); });
    };
    CHECK_EQ(why("https://example.com/a"), "Unsupported URL format");
    CHECK(said("Unsupported URL format: https://example.com/a", "Error: "));
    found = false;
    CHECK_EQ(why("soundcloud://dj-one/gone"), "Failed to resolve stream: no such track");
    CHECK(said("Failed to resolve stream: no such track", "Error: "));
    found = true;
    held = true;
    abort.on = true;
    CHECK_EQ(why("soundcloud://dj-one/slow"), exception_aborted().what());
    held = false;
}

// Whoever has the query of a stream's address has the file.
TEST(signedAddressesAreNotTold) {
    host().services.emplace_back(input_entry::class_guid, new service_impl_t<BrokenInput>());
    Abort abort;
    service_impl_t<CloudInputEntry> entry;
    service_ptr_t<input_decoder> decoder;
    const auto open = [&] { entry.open_for_decoding(decoder, nullptr, "soundcloud://dj-one/signed", abort); };
    const std::string told = "Can't read https://cdn.example/a.mp3 HTTP 500";
    opens = false;
    bool kept = false;
    try { open(); } catch (const exception_io_unsupported_format& e) { kept = e.what() == told; } catch (const std::exception&) {}
    CHECK(kept);                                                   // foobar2000 tells the kinds apart
    opens = true;
    CHECK_EQ(thrown(open), "(nothing)");
    if (decoder.is_empty()) return;
    decoder->initialize(0, 0, abort);
    audio_chunk_impl chunk;
    CHECK_EQ(thrown([&] { decoder->run(chunk, abort); }), told);
    CHECK_EQ(thrown([&] { decoder->seek(1, abort); }), told);
    CHECK_EQ(thrown([&] { decoder->get_file_stats(abort); }), told);
    CHECK(said("Got a stream address at cdn.example"));
    found = false;
    namesAddress = true;
    CHECK_EQ(thrown([&] { entry.open_for_decoding(decoder, nullptr, "soundcloud://dj-one/refused", abort); }), "Failed to resolve stream: HTTP Error 403: https://cdn.example/a.mp3");
    found = true;
    namesAddress = false;
    for (const std::string& line : FakeConsole::lines) CHECK(line.find("SECRET") == std::string::npos);
}

TEST(links) {
    host();
    addLibrary();
    Abort abort;
    service_impl_t<CloudLinkResolver> links;
    CHECK(links.is_our_path("https://soundcloud.com/dj-one/link", "") && links.is_our_path("youtube://-bC_dE3fGh4", ""));
    for (const char* path : {"", "https://soundcloud.com/dj-one", "https://soundcloud.com/dj-one/sets/a", "https://example.com/a"}) CHECK(!links.is_our_path(path, ""));
    const auto resolved = [&](const char* path) {
        pfc::string8 out;
        links.resolve(nullptr, path, out, abort);
        return std::string(out.c_str());
    };
    const int before = lookups;
    CHECK_EQ(resolved("https://soundcloud.com/dj-one/link"), "soundcloud://dj-one/link");
    CHECK(executor.spinUntil([&] { return cloud().streams->get("soundcloud://dj-one/link").has_value(); }));   // looked up beforehand
    CHECK_EQ(lookups, before + 1);
    CHECK_EQ(resolved("soundcloud://dj-one/link"), "soundcloud://dj-one/link");
    CHECK_EQ(resolved("https://www.youtube.com/watch?v=-bC_dE3fGh4"), "youtube://-bC_dE3fGh4");
    // Its info is read again then.
    CHECK(executor.spinUntil([] { return said("Could not read the info of an added link", "Error: "); }));
    CHECK(EmptyLibrary::asked == std::vector<std::string>{"youtube://-bC_dE3fGh4"});
    CHECK_EQ(thrown([&] { resolved(""); }), "Empty URL");
    CHECK_EQ(thrown([&] { resolved("https://example.com/a"); }), "Unsupported URL");
}

TEST(albumArt) {
    host();
    Abort abort;
    service_impl_t<CloudAlbumArtExtractor> extractor;
    CHECK(extractor.is_our_path("soundcloud://dj-one/art", "") && !extractor.is_our_path("https://soundcloud.com/dj-one/art", "") && !extractor.is_our_path(nullptr, ""));
    // On a thread of its own, as in foobar2000: a download ends on the main one.
    const auto query = [&](const char* path, const GUID& what) {
        std::string out;
        std::atomic<bool> there{false};
        std::thread worker([&] {
            out = thrown([&] {
                const album_art_data_ptr data = extractor.open(nullptr, path, abort)->query(what, abort);
                out.assign(static_cast<const char*>(data->get_ptr()), data->get_size());
                throw std::runtime_error("data: " + out);
            });
            there = true;
        });
        CHECK(executor.spinUntil([&] { return there.load(); }));
        worker.join();
        return out;
    };
    const std::string none = exception_album_art_not_found().what();
    CHECK_EQ(query("soundcloud://dj-one/art", album_art_ids::cover_back), none);
    CHECK_EQ(downloads, 0);
    CHECK_EQ(query("soundcloud://dj-one/art", album_art_ids::cover_front), "data: picture");
    CHECK_EQ(query("soundcloud://dj-one/art", album_art_ids::cover_front), "data: picture");
    CHECK_EQ(downloads, 1);                                        // the second time from the disk
    TrackInfo known;
    known.title = "T";
    known.thumbnailURL = "https://img.example/gone.jpg";
    cloud().metadata->set("soundcloud://dj-one/art-gone", known);
    CHECK_EQ(query("soundcloud://dj-one/art-gone", album_art_ids::cover_front), none);
    CHECK(said("AlbumArt: fetch failed: The server answered 404", "Warning: "));
    CHECK_EQ(thrown([&] { extractor.open(nullptr, "https://soundcloud.com/dj-one/art", abort); }), exception_io_unsupported_format().what());
}

struct Told final : ResolveSink {
    void onResolved(jl_source_status, const TrackHandles& tracks, const std::string& text) override { ++calls; count = tracks.size(); message = text; }
    int calls = 0;
    size_t count = 0;
    std::string message;
};

TEST(sourcesUntilQuit) {
    host();
    addLibrary();
    const jl_entity_ref ref = {jl_kind_track, "1", "soundcloud://dj-one/a", 0};
    const auto told = std::make_shared<Told>();
    engineFor(CloudService::SoundCloud).resolve(&ref, 1, told);
    CHECK(executor.spinUntil([&] { return told->calls == 1; }));
    CHECK(told->count == 0 && told->message == "1 track couldn't be found");   // no handle

    const auto late = std::make_shared<Told>();
    engineFor(CloudService::SoundCloud).resolve(&ref, 1, late);
    shutdownCloudSources();
    cloud().quit();
    executor.spinFor(0.05);
    CHECK_EQ(late->calls, 0);
    CHECK(!cloud().searches.start("a", SearchSite::SoundCloud, SearchClient::Browser, 50, 30, [](const SearchOutcome&) {}));
    CHECK_EQ(cloud().resolver.resolve("soundcloud://dj-one/a").errorMessage, "Resolver is shutdown");
    CHECK(said("Component unloading"));
}
