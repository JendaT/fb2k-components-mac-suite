#include "CacheTestSupport.h"
#include "cloud_streamer/YtDlpWrapper.h"

using namespace jl;
using namespace jl::cloud_streamer;
using End = YtDlpProcessResult::End;
using Arguments = std::vector<std::string>;

namespace {
struct Call { std::string path; Arguments arguments; double timeout; };
std::vector<Call> calls;
YtDlpProcessResult version, answer;
const std::string kProgram = "/opt/homebrew/bin/yt-dlp";

YtDlpProcessResult exited(int status, std::string output, std::string errorOutput = "") {
    return {End::Exited, status, std::move(output), std::move(errorOutput), ""};
}

struct World {
    std::shared_ptr<MemoryFiles> files = std::make_shared<MemoryFiles>(nullptr, path::Style::Posix);
    std::shared_ptr<Lines> log = std::make_shared<Lines>();
    std::shared_ptr<CloudConfig> config = std::make_shared<CloudConfig>(makeMemorySettings(), files, YtDlpPlaces{});
    YtDlpWrapper wrapper{[](const std::string& path, const Arguments& arguments, std::atomic<bool>*, double timeout) {
                             calls.push_back({path, arguments, timeout});
                             return arguments == Arguments{"--version"} ? version : answer;
                         },
                         config, files, log, macYtDlpPlaces({})};
    World() {
        for (const char* path : {"/opt/homebrew/bin/yt-dlp", "/usr/bin/true", "/etc/hosts"}) files->addFile(path, "x");
        for (const char* path : {"/opt/homebrew/bin/yt-dlp", "/usr/bin/true"}) files->setExecutable(path);
    }
};
std::unique_ptr<World> world;

YtDlpWrapper& start(YtDlpProcessResult next) {
    calls.clear();
    version = exited(0, "2026.12.01\n");
    answer = std::move(next);
    world = std::make_unique<World>();
    world->config->setYtDlpPath(kProgram);
    return world->wrapper;
}
}

TEST(allowedPaths) {
    World w;
    const auto refused = [&](const std::string& path, const std::string& why) {
        CHECK(!w.wrapper.isValidBinary(path));
        CHECK_EQ(w.log->all.back(), why);
    };
    CHECK(w.wrapper.isValidBinary(kProgram));
    CHECK(w.wrapper.isValidBinary("/usr/local/bin/../../bin/true"));   // a defect: the rule looks only at how the path begins
    refused("", "yt-dlp path is not absolute");
    refused("yt-dlp", "yt-dlp path is not absolute");
    refused("/usr/bin/true", "yt-dlp path not in allowed directory");
    refused("/opt/homebrew/binary", "yt-dlp path not in allowed directory");
    refused("/opt/homebrew/bin/no-such-program", "yt-dlp path does not exist");
    refused("/opt/homebrew/bin/", "yt-dlp path does not exist");   // a folder
    refused("/opt/homebrew/bin/../../../etc/hosts", "yt-dlp is not executable");
}

TEST(allowedPathsOnWindows) {
    YtDlpPlaces places;
    places.style = path::Style::Windows;
    places.allowedFolders = {"C:\\Tools\\", "\\\\nas\\Řeka\\bin\\"};
    for (const char* path : {"C:\\Tools\\yt-dlp.exe", "c:\\Tools\\yt-dlp.exe", "C:\\tools\\yt-dlp.exe", "C:/Tools/yt-dlp.exe",
                             "C:\\Tools\\sub\\yt-dlp.exe", "//NAS/řEKA/Bin/yt-dlp.exe"}) CHECK(isAllowedPlace(places, path));
    for (const char* path : {"C:\\Tools2\\yt-dlp.exe", "D:\\Tools\\yt-dlp.exe", "C:\\Tools\\..\\yt-dlp.exe", "C:\\yt-dlp.exe"}) CHECK(!isAllowedPlace(places, path));

    // The path of the user's choice, for a system that sets no folders.
    const auto files = std::make_shared<MemoryFiles>(nullptr, path::Style::Windows);
    files->addFile("D:\\My programs\\yt-dlp.exe", "x");
    const auto log = std::make_shared<Lines>();
    const auto accepts = [&](const std::string& path) {
        return YtDlpWrapper({}, std::make_shared<CloudConfig>(makeMemorySettings(), files, places), files, log, places).isValidBinary(path);
    };
    CHECK(!accepts("D:\\My programs\\yt-dlp.exe"));
    CHECK_EQ(log->all.back(), "yt-dlp path not in allowed directory");
    places.anyFolder = true;
    CHECK(accepts("D:\\My programs\\yt-dlp.exe"));
    CHECK(!accepts("My programs\\yt-dlp.exe"));
    CHECK_EQ(log->all.back(), "yt-dlp path is not absolute");
    CHECK(!accepts("D:\\My programs\\other.exe"));
    CHECK_EQ(log->all.back(), "yt-dlp path does not exist");
    CHECK(!macYtDlpPlaces({}).anyFolder);
}

TEST(versionCheck) {
    const auto accepts = [](YtDlpProcessResult result) {
        YtDlpWrapper& w = start({});
        version = std::move(result);
        const bool ok = w.isAvailable();
        CHECK_EQ(calls.size(), 1);
        CHECK(calls[0].path == kProgram && calls[0].timeout == 5.0);
        return ok;
    };
    CHECK(accepts(exited(0, "2026.12.01\n")));
    CHECK(accepts(exited(0, "2026.12.01.123456")));
    CHECK(accepts(exited(0, "2026.12.01-nightly")));
    CHECK(!accepts(exited(0, "")));
    CHECK(!accepts(exited(0, "v2026.12.01")));
    CHECK(!accepts(exited(0, " 2026.12.01")));
    CHECK(!accepts(exited(0, "warning\n2026.12.01")));
    CHECK(!accepts(exited(0, "2026.1.01")));
    CHECK(!accepts(exited(0, "2026-12-01")));
    CHECK(!accepts(exited(1, "2026.12.01")));
    CHECK(!accepts({End::TimedOut, -1, "2026.12.01", "", ""}));
    CHECK(!accepts({End::Aborted, -1, "2026.12.01", "", ""}));
    CHECK(!accepts({End::LaunchFailed, -1, "", "", "why"}));
}

TEST(versionIsCheckedOnceAPath) {
    YtDlpWrapper& w = start({});
    CHECK(w.isAvailable() && w.isAvailable());
    CHECK_EQ(calls.size(), 1);
    world->config->setYtDlpPath(kProgram + "-not-there");
    CHECK(!w.isAvailable());
    world->config->setYtDlpPath("");
    CHECK(!w.isAvailable());
    CHECK_EQ(calls.size(), 1);
    world->config->setYtDlpPath(kProgram);
    CHECK(w.isAvailable());
    CHECK_EQ(calls.size(), 2);
}

TEST(metadataArguments) {
    YtDlpWrapper& w = start(exited(0, R"({"title": "T", "url": "https://cdn.example/a"})" "\r\n\n"));
    const YtDlpResult r = w.extractMetadata("soundcloud://dj-one/ř");
    CHECK(r.success && r.streamURL == "https://cdn.example/a" && r.trackInfo->title == "T");
    CHECK_EQ(r.trackInfo->internalURL, "soundcloud://dj-one/ř");
    CHECK(calls.back().arguments == Arguments{"-j", "--no-playlist", "--no-download", "--no-warnings", "https://soundcloud.com/dj-one/ř"});
    CHECK_EQ(calls.back().timeout, 60.0);

    w.extractMetadata("https://www.youtube.com/watch?v=-bC_dE3fGh4", nullptr, 9);
    CHECK(calls.back().arguments == Arguments{"-j", "--no-playlist", "--no-download", "--no-warnings", "-f",
        "bestaudio[ext=webm][acodec=opus][audio_channels<=?2][protocol=https]"
        "/bestaudio[ext=m4a][acodec^=mp4a.40.2][audio_channels<=?2][protocol=https]"
        "/bestaudio[ext=m4a][acodec^=mp4a][audio_channels<=?2][protocol=https]",
        "https://www.youtube.com/watch?v=-bC_dE3fGh4"});
    CHECK_EQ(calls.back().timeout, 9.0);
    w.extractMetadata("https://example.com/x");
    CHECK_EQ(calls.back().arguments.back(), "https://example.com/x");
    CHECK_EQ(calls.size(), 4);                                     // the version once

    answer = exited(0, "not json");
    const YtDlpResult bad = w.extractMetadata("soundcloud://dj-one/a");
    CHECK(bad.success && bad.streamURL.empty() && !bad.trackInfo.has_value());
}

TEST(streamArguments) {
    YtDlpWrapper& w = start(exited(0, "https://cdn.example/a\n"));
    const YtDlpResult r = w.extractStreamURL("mixcloud://dj-one/a", "http");
    CHECK(r.success && r.streamURL == "https://cdn.example/a");
    CHECK(calls.back().arguments == Arguments{"-g", "--no-playlist", "--no-warnings", "-f", "http", "https://www.mixcloud.com/dj-one/a/"});
    CHECK_EQ(calls.back().timeout, 30.0);
    w.extractStreamURL("mixcloud://dj-one/a", "");
    CHECK(calls.back().arguments == Arguments{"-g", "--no-playlist", "--no-warnings", "https://www.mixcloud.com/dj-one/a/"});
}

TEST(searchArguments) {
    YtDlpWrapper& w = start(exited(0, R"({"entries": [{"id": "1", "title": "T", "url": "https://soundcloud.com/dj-one/a"}]})"));
    const YtDlpSearchResult r = w.search(CloudService::SoundCloud, "řeka \"x\" -y");
    CHECK(r.success && r.entries.size() == 1 && r.error == JLCloudError::None);
    CHECK(calls.back().arguments == Arguments{"--flat-playlist", "-J", "--no-warnings", "scsearch50:řeka \"x\" -y"});
    CHECK_EQ(calls.back().timeout, 30.0);
    w.search(CloudService::YouTube, "q", 7);
    CHECK_EQ(calls.back().arguments.back(), "ytsearch7:q");
    w.search(CloudService::Mixcloud, "q", 0);
    CHECK_EQ(calls.back().arguments.back(), "scsearch1:q");
    w.search(CloudService::SoundCloud, "q", 99);
    CHECK_EQ(calls.back().arguments.back(), "scsearch50:q");

    const size_t before = calls.size();
    const YtDlpSearchResult empty = w.search(CloudService::SoundCloud, "");
    CHECK(!empty.success && empty.error == JLCloudError::SearchNoResults && empty.errorMessage == "Empty search query");
    CHECK_EQ(calls.size(), before);
    answer = exited(0, R"({"entries": []})");
    const YtDlpSearchResult none = w.search(CloudService::SoundCloud, "q");
    CHECK(!none.success && none.error == JLCloudError::SearchNoResults && none.errorMessage == "No results found");
}

TEST(errors) {
    const auto check = [](YtDlpProcessResult result, JLCloudError error, const std::string& message, JLCloudError inSearch) {
        YtDlpWrapper& w = start(std::move(result));
        const YtDlpResult r = w.extractMetadata("soundcloud://dj-one/a");
        CHECK(!r.success);
        CHECK_EQ(r.error, error);
        CHECK_EQ(r.errorMessage, message);
        const YtDlpSearchResult s = w.search(CloudService::SoundCloud, "q");
        CHECK(!s.success);
        CHECK_EQ(s.error, inSearch);
        CHECK_EQ(s.errorMessage, message);
    };
    check({End::LaunchFailed, -1, "", "", "why"}, JLCloudError::YtDlpFailed, "Failed to launch yt-dlp: why", JLCloudError::YtDlpFailed);
    check({End::Aborted, -1, "", "", ""}, JLCloudError::Cancelled, "Operation cancelled", JLCloudError::SearchCancelled);
    check({End::TimedOut, -1, "", "", ""}, JLCloudError::Timeout, "yt-dlp timed out", JLCloudError::SearchTimeout);
    check(exited(1, "out"), JLCloudError::YtDlpFailed, "yt-dlp failed", JLCloudError::YtDlpFailed);
    check(exited(1, "", "ERROR: HTTP Error 429\n"), JLCloudError::RateLimited, "ERROR: HTTP Error 429\n", JLCloudError::RateLimited);
    check(exited(1, "", "ERROR: HTTP Error 403"), JLCloudError::StreamExpired, "ERROR: HTTP Error 403", JLCloudError::StreamExpired);

    YtDlpWrapper& w = start(exited(0, "x"));
    std::atomic<bool> abort{true};
    CHECK_EQ(w.extractMetadata("soundcloud://dj-one/a", &abort).error, JLCloudError::Cancelled);
    world->config->setYtDlpPath("");
    const YtDlpResult r = w.extractMetadata("soundcloud://dj-one/a");
    CHECK(r.error == JLCloudError::YtDlpNotFound && r.errorMessage == "yt-dlp not available");
}
