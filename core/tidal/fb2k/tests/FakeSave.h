#pragma once
//
//  FakeSave.h
//
//  What saving tracks needs around it: a catalogue with streams and covers, an
//  ffmpeg, a disk, playlists, a tag writer and a user who answers. One thread:
//  whoever waits calls step(), which lets the next thing happen or the time
//  pass. For tests on both platforms; include it once in a program.
//
//  What the worker does and what the main thread does are written down apart:
//  between the two the order isn't fixed.
//

#include "FakeSync.h"
#include "common/Codec.h"
#include "common/Files.h"
#include "tidal/ApiClient.h"
#include "tidal/fb2k/TidalConfig.h"

JL_COMPONENT_BEGIN(tidal)
namespace saving {

using player::world;
using syncing::executor;
using syncing::inQuotes;
using syncing::local;

inline double now() { return std::chrono::duration<double>(executor()->clock().awake()).count(); }

// MARK: What happens, as text

inline std::string &workerLines() {
    static std::string &s = *new std::string;
    return s;
}
inline void note(const std::string &s) {
    if (executor()->onMain()) return world().line(s);
    workerLines() += "  " + s + "\n";
}

// MARK: The catalogue

enum class Sound { Flac, Aac, Dash, None };

struct Song {
    std::string id;
    std::string title = "First Light";
    std::string artist = "Ada";
    std::string album = "70";
    int number = 1, disc = 1;
    Sound sound = Sound::Flac;
    std::string more = {};  // JSON members
};
struct Record {
    std::string id = "70";
    std::string title = "Lamps";
    std::string artist = "Ada";
    std::string date = "2021-03-05";
};

struct Asked {
    std::string key;  // without the query
    CancelToken cancel;
    HttpDone done;
};

struct Shop {
    std::map<std::string, Song> songs;
    std::map<std::string, Record> records;
    std::map<std::string, std::optional<syncing::Answer>> instead;  // by key; nothing: no answer ever
    std::map<std::string, std::function<void()>> whenAsked;         // once
    std::deque<Asked> waiting;
    bool isClosed = false;
};
inline Shop &shop() {
    static Shop &s = *new Shop;
    return s;
}

inline std::string cdnUrl(const std::string &id, const std::string &name) { return "https://cdn.example/" + id + "/" + name; }

inline std::string songJson(const Song &s) {
    return "{\"id\":" + s.id + ",\"title\":" + syncing::jsonText(s.title) + (s.artist.empty() ? "" : ",\"artist\":{\"id\":5,\"name\":" + syncing::jsonText(s.artist) + "}") +
           ",\"trackNumber\":" + std::to_string(s.number) + ",\"volumeNumber\":" + std::to_string(s.disc) + ",\"duration\":100" +
           (s.album.empty() ? "" : ",\"album\":{\"id\":" + s.album + ",\"title\":\"Album in the track\",\"cover\":\"c0-" + s.album + "\",\"numberOfTracks\":9}") + s.more + "}";
}
inline std::string recordJson(const Record &r) {
    return "{\"id\":" + r.id + ",\"title\":" + syncing::jsonText(r.title) + (r.artist.empty() ? "" : ",\"artist\":{\"id\":5,\"name\":" + syncing::jsonText(r.artist) + "}") +
           (r.date.empty() ? "" : ",\"releaseDate\":\"" + r.date + "\"") + "}";
}
inline std::string streamJson(const Song &s, const std::string &quality) {
    const bool isLossless = quality == "LOSSLESS" || quality == "HI_RES_LOSSLESS";
    const std::string got = s.sound == Sound::Aac || !isLossless ? "HIGH" : s.sound == Sound::Dash ? quality : "LOSSLESS";
    std::string out = "{\"assetPresentation\":\"FULL\",\"audioQuality\":\"" + got + "\",\"bitDepth\":16,\"sampleRate\":44100,";
    if (s.sound == Sound::Dash) {
        const std::string mpd = R"(<?xml version="1.0"?><MPD><Period><AdaptationSet><Representation codecs="flac"><SegmentTemplate timescale="8" media=")" +
                                cdnUrl(s.id, "$Number$.mp4?token=secret") +
                                R"(" startNumber="1"><SegmentTimeline><S d="16" r="1"/></SegmentTimeline></SegmentTemplate></Representation></AdaptationSet></Period></MPD>)";
        return out + "\"manifestMimeType\":\"application/dash+xml\",\"manifest\":\"" + base64({reinterpret_cast<const std::uint8_t *>(mpd.data()), mpd.size()}) + "\"}";
    }
    const bool isFlac = got == "LOSSLESS";
    return out + "\"codec\":\"" + (isFlac ? "flac" : "mp4a.40.2") + "\",\"url\":\"" + cdnUrl(s.id, isFlac ? "a.flac" : "a.mp4") + "?token=secret\"}";
}

/// "/v1/tracks/1" for TIDAL's own, with the quality that a stream is asked for, else the address.
inline std::string keyOf(const std::string &url) {
    const std::string shown = syncing::shownUrl(url);
    std::string key = player::withoutQuery(shown);
    if (!key.ends_with("/playbackinfopostpaywall")) return key;
    for (const auto &[name, value] : url::parseQuery(shown.substr(shown.find('?') + 1))) {
        if (name == "audioquality") key += " " + value.value_or("");
    }
    return key;
}

inline syncing::Answer usualAnswer(const std::string &key) {
    const std::vector<std::string_view> parts = text::split(key, "/");
    if (key.starts_with("https://cdn.example/")) return {.body = "<" + key.substr(20) + ">"};
    if (key.starts_with("https://resources.tidal.com/")) return {.body = "<" + key.substr(28) + ">"};
    if (parts.size() >= 4 && parts[2] == "tracks") {
        const auto song = shop().songs.find(std::string(parts[3]));
        if (song == shop().songs.end()) return {.status = 404};
        if (parts.size() == 4) return {.body = songJson(song->second)};
        if (song->second.sound == Sound::None) return {.status = 404};
        return {.body = streamJson(song->second, key.substr(key.find(' ') + 1))};
    }
    if (parts.size() == 4 && parts[2] == "albums") {
        const auto record = shop().records.find(std::string(parts[3]));
        if (record != shop().records.end()) return {.body = recordJson(record->second)};
    }
    return {.status = 404};
}

/// The network, for TIDAL, its streams and its pictures.
inline void ask(const std::string &url, CancelToken cancel, HttpDone done) {
    const std::string key = keyOf(url);
    note("get " + key);
    shop().waiting.push_back({key, std::move(cancel), std::move(done)});
    if (const auto found = shop().whenAsked.find(key); found != shop().whenAsked.end()) {
        const auto run = std::move(found->second);
        shop().whenAsked.erase(found);
        run();
    }
}
struct ShopServer final : HttpClient {
    void send(HttpRequest request, CancelToken cancel, HttpDone done) override {
        const std::string key = keyOf(request.url);
        // Segments have limits of their own.
        const bool isDownload = key.ends_with("/a.flac") || key.ends_with("/a.mp4") || key.starts_with("https://resources.tidal.com/");
        if (isDownload && (request.idleTimeout != std::chrono::seconds(60) || request.totalTimeout != std::chrono::seconds(240))) note("!! other time limits");
        ask(request.url, std::move(cancel), std::move(done));
    }
    Result<HttpResponse> sendAndWait(HttpRequest, const std::function<bool()> &) override { return Error{ErrorKind::Failed, 0, "not asked for"}; }
};

/// The next answer that there is.
inline bool answerNext() {
    Shop &s = shop();
    for (auto it = s.waiting.begin(); it != s.waiting.end(); ++it) {
        const bool isCancelled = it->cancel.cancelled() || s.isClosed;
        const auto instead = s.instead.find(it->key);
        if (!isCancelled && instead != s.instead.end() && !instead->second) continue;
        const Asked asked = std::move(*it);
        s.waiting.erase(it);
        Result<HttpResponse> result = Error{ErrorKind::Cancelled, 0, "cancelled"};
        if (isCancelled) {
            note("cancelled " + asked.key);
        } else if (const syncing::Answer answer = instead == s.instead.end() ? usualAnswer(asked.key) : *instead->second; answer.networkError.empty()) {
            result = FakeHttp::text(answer.status, answer.body);
        } else {
            result = Error{ErrorKind::Failed, -1005, answer.networkError};
        }
        executor()->post(Priority::Utility, [result, done = asked.done] { done(result); });
        return true;
    }
    return false;
}

// MARK: ffmpeg

struct Ffmpeg {
    std::vector<std::string> installed = {"/opt/homebrew/bin/ffmpeg"};
    bool failsToStart = false;
    int exitCode = 0;
    std::string errors;
    bool hangs = false;
    bool ignoresStop = false;
    std::function<void()> whileRunning;  // once
};
inline Ffmpeg &ffmpeg() {
    static Ffmpeg &f = *new Ffmpeg;
    return f;
}
struct FfmpegRun {
    std::vector<std::string> arguments;
    std::function<void(int exitCode, bool isSignalled, const std::string &errors)> ended;
    std::optional<double> stoppedAt = {};
    double grace = 1e9;  // until it is killed without a further word
};
inline std::shared_ptr<FfmpegRun> &ffmpegRun() {
    static auto &r = *new std::shared_ptr<FfmpegRun>;
    return r;
}

// MARK: The disk

struct Disk {
    std::shared_ptr<Files> files;
    std::string root;       // there at the start of each scenario, and empty but for "library", "intake" and "picked"
    std::string temporary;  // the same, and empty
};
inline Disk &disk() {
    static Disk &d = *new Disk;
    return d;
}
inline std::string inRoot(const std::string &path) { return path.empty() ? disk().root : path::join(disk().root, path); }
inline std::string contentOf(const std::string &path) {
    const auto read = disk().files->read(path);
    return read ? std::string(read.value().begin(), read.value().end()) : "(nothing)";
}
inline void put(const std::string &path, const std::string &content) {
    (void)disk().files->makeFolder(path::parent(path), true);
    (void)disk().files->write(path, {reinterpret_cast<const std::uint8_t *>(content.data()), content.size()}, {.atomic = false});
}
/// Without what differs from run to run and between the platforms.
inline std::string shown(std::string s) {
    s = text::replaceAll(s, disk().temporary, "TEMP");
    s = text::replaceAll(s, disk().root, "ROOT");
    for (std::size_t at = 0; (at = s.find("jl-tidal-save-", at)) != std::string::npos;) {
        at += 14;
        s.erase(at, 36);
    }
    // Long, and the same every time.
    for (const auto &[from, to] : {std::pair{" | -metadata | ", " | +"}, {"https://resources.tidal.com/images/", "images/"}, {"/playbackinfopostpaywall ", " as "},
                                   {" | -map_metadata | -1 | -vn | -c:a | copy", " | (copy)"}}) {
        s = text::replaceAll(s, from, to);
    }
    return text::replaceAll(s, "\\", "/");
}
inline std::vector<std::string> everythingIn(const std::string &folder) {
    std::vector<std::string> out;
    const auto list = disk().files->list(folder);
    if (!list) return out;
    for (const FolderEntry &e : list.value()) {
        const std::string path = path::join(folder, e.name);
        if (e.info.type != FileInfo::Type::Folder) {
            out.push_back(path + ": " + contentOf(path));
            continue;
        }
        const auto inside = everythingIn(path);
        if (inside.empty()) out.push_back(path + ": empty");
        out.insert(out.end(), inside.begin(), inside.end());
    }
    std::ranges::sort(out);
    return out;
}

/// What the platforms' stand-ins for ffmpeg call.
inline std::shared_ptr<FfmpegRun> startFfmpeg(const std::string &program, std::vector<std::string> arguments, double grace, decltype(FfmpegRun::ended) ended) {
    std::string said = "runs " + program;
    for (const std::string &a : arguments) said += " | " + a;
    note(said);
    ffmpegRun() = std::make_shared<FfmpegRun>(FfmpegRun{.arguments = std::move(arguments), .ended = std::move(ended), .grace = grace});
    return ffmpegRun();
}
inline void endFfmpeg(int exitCode, bool isSignalled) {
    const auto run = std::exchange(ffmpegRun(), nullptr);
    if (!run) return;
    run->ended(exitCode, isSignalled, ffmpeg().errors);
}
inline void killFfmpeg() {
    if (!ffmpegRun()) return;
    note("ffmpeg is killed after " + num::fixed(now() - ffmpegRun()->stoppedAt.value_or(0), 0) + " s");
    endFfmpeg(9, true);
}
inline bool advanceFfmpeg() {
    const auto run = ffmpegRun();
    if (!run) return false;
    if (run->stoppedAt) {
        if (!ffmpeg().ignoresStop) {
            note("ffmpeg is stopped");
            endFfmpeg(15, true);
            return true;
        }
        if (now() - *run->stoppedAt < run->grace - 0.001) return false;
        killFfmpeg();
        return true;
    }
    if (ffmpeg().whileRunning) std::exchange(ffmpeg().whileRunning, nullptr)();
    const std::string input = contentOf(run->arguments[2]);
    const bool isDone = !ffmpeg().hangs && ffmpeg().exitCode == 0;
    put(run->arguments.back(), isDone ? "remuxed " + input : "half of it");
    if (ffmpeg().hangs) return false;
    endFfmpeg(ffmpeg().exitCode, false);
    return true;
}

// MARK: Tags

struct TagWriter {
    enum Way { Works, Refuses, Throws, Never } way = Works;
    double takes = 0;  // seconds
    std::function<void()> meanwhile;  // once
};
inline TagWriter &tagWriter() {
    static TagWriter &t = *new TagWriter;
    return t;
}
inline std::vector<TimerToken> &timers() {
    static auto &t = *new std::vector<TimerToken>;
    return t;
}
inline void writeTags(const std::vector<std::string> &paths, const service_ptr_t<file_info_filter> &filter, t_uint32 flags, const completion_notify_ptr &done) {
    if (!executor()->onMain()) note("!! tags are written off the main thread");
    note("tags of " + text::join(paths, ", ") + ", flags " + std::to_string(flags));
    if (tagWriter().meanwhile) std::exchange(tagWriter().meanwhile, nullptr)();
    if (tagWriter().way == TagWriter::Throws) throw std::runtime_error("no writer");
    if (tagWriter().way == TagWriter::Never) return;
    unsigned status = metadb_io::update_info_errors;
    if (tagWriter().way == TagWriter::Works) {
        file_info_impl info;
        if (const auto known = world().stored.find(paths.front()); known != world().stored.end()) info = known->second;
        const bool isChanged = filter->apply_filter(player::handleOf(paths.front()), filestats_invalid, info);
        if (isChanged) {
            world().stored[paths.front()] = info;
            status = metadb_io::update_info_success;
        }
        std::vector<std::string> tags;
        for (const std::string &tag : player::linesOf(info)) {
            if (!tag.starts_with("length ")) tags.push_back(tag);
        }
        note(isChanged ? "  now " + text::join(tags, ", ") : "  nothing to change");
    }
    timers().push_back(executor()->after(Millis(static_cast<int>(tagWriter().takes * 1000)), [done, status] { done->on_completion(status); }));
}

// MARK: Time

/// Lets the next thing happen, or 100 ms pass.
inline void step() {
    static int count = 0;
    if (++count > 2'000'000) std::abort();  // somebody waits for ever
    executor()->runAll();
    if (!answerNext() && !advanceFfmpeg()) executor()->advance(Millis(100));
    executor()->runAll();
}

inline Song song(const std::string &id) { return {.id = id}; }

}
JL_COMPONENT_END
