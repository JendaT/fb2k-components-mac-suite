#pragma once
//
//  PlayerScenarios.h
//
//  What foobar2000 does with a TIDAL track: opening, playing, seeking, reading
//  its info and its cover, and the start of the track before it. Each scenario
//  writes down what the component asked for, said and gave back; the text is
//  compared with ../../tests/fixtures/player_scenarios.txt, recorded from the
//  Mac code before it came to core.
//
//  A TIDAL track is remembered once it is known, so every scenario has ids of
//  its own.
//

#include "FakePlayer.h"
#include "common/Codec.h"
#include "tidal/Models.h"
#include "tidal/fb2k/TidalConfig.h"
#include "tidal/tests/Fmp4Flac.h"

JL_COMPONENT_BEGIN(tidal)
namespace player {

// MARK: TIDAL

struct NetAnswer {
    int status = 200;
    std::string body;
    bool isHeld = false;  // until it is replaced or let go
};

/// TIDAL's servers. A request goes by its path without the query, one for a stream by the quality, too, and one to
/// another host by the whole address without the query. Unknown ones get a 404. Any thread.
class Net {
public:
    static std::string keyOf(const std::string &url) {
        constexpr std::string_view api = "https://api.tidal.com";
        std::string key = withoutQuery(url);
        if (key.starts_with(api)) key.erase(0, api.size());
        if (const auto at = url.find("audioquality="); at != std::string::npos) key += " " + url.substr(at + 13, url.find('&', at) - at - 13);
        return key;
    }
    void set(const std::string &key, NetAnswer answer) {
        const std::lock_guard lock(mutex_);
        answers_[key] = std::move(answer);
    }
    void hold(const std::string &key, bool isHeld) {
        const std::lock_guard lock(mutex_);
        answers_[key].isHeld = isHeld;
    }
    void letGo() {
        const std::lock_guard lock(mutex_);
        for (auto &[key, answer] : answers_) answer.isHeld = false;
    }
    void arrived(const std::string &key) {
        const std::lock_guard lock(mutex_);
        asked_.push_back(key);
        ++everAsked_[key];
    }
    /// Nothing while it is held.
    std::optional<NetAnswer> answer(const std::string &key) const {
        const std::lock_guard lock(mutex_);
        const auto found = answers_.find(key);
        if (found == answers_.end()) return NetAnswer{404, "", false};
        return found->second.isHeld ? std::nullopt : std::optional(found->second);
    }
    bool wasAsked(const std::string &key, int times = 1) const {
        const std::lock_guard lock(mutex_);
        const auto found = everAsked_.find(key);
        return found != everAsked_.end() && found->second >= times;
    }
    /// Since the last call, sorted: several requests run at once.
    std::vector<std::string> takeAsked() {
        const std::lock_guard lock(mutex_);
        std::ranges::sort(asked_);
        return std::exchange(asked_, {});
    }

private:
    mutable std::mutex mutex_;
    std::map<std::string, NetAnswer> answers_;
    std::vector<std::string> asked_;
    std::map<std::string, int> everAsked_;
};

/// What each platform's test gives.
struct Rig {
    virtual ~Rig() = default;
    Net net;
    virtual foobar2000_client &component() = 0;
    /// How long one look of a wait takes: 100 ms unless a limit is to be reached.
    virtual void setTick(Millis tick) = 0;
    virtual bool isDownloaded(const std::string &trackId, Quality quality) = 0;
    /// Its metadata has come.
    virtual bool isKnown(const std::string &trackId) = 0;
    /// Takes ReplayGain from what the library has stored. The count of tracks.
    virtual std::size_t stripReplayGain() = 0;
};

template <class F> bool waitFor(F done) {
    for (int i = 0; i < 30000; ++i) {
        if (done()) return true;
        std::this_thread::sleep_for(std::chrono::milliseconds(1));
    }
    return false;
}

// MARK: What foobar2000 does

class Host {
public:
    explicit Host(Rig &r) : rig(r) {
        World &w = world();
        w.written.clear();
        w.files.clear();
        w.rejecting.clear();
        w.failing.clear();
        w.seekRefusal = w.oddFailure = w.innerAlbumArtist = w.playlistFailure = w.hintFailure = "";
        w.canSeek = true;
        w.infoFails = false;
        w.innerGain = replaygain_info_invalid;
        w.onOpen = nullptr;
        w.onHints = nullptr;
        w.stored.clear();
        w.playlists.clear();
        w.queue.clear();
        w.playing = SIZE_MAX;
        w.playingAt.reset();
        TidalConfig::setPreferredQuality(Quality::HiResLossless);
        TidalConfig::setDASHEnabled(true);
        TidalConfig::setReplayGainEnabled(true);
        rig.setTick(Millis(100));
    }
    ~Host() {
        rig.net.letGo();
        rig.setTick(Millis(100));
    }
    Host(const Host &) = delete;
    Host &operator=(const Host &) = delete;

    Rig &rig;
    World &w = world();

    void say(const std::string &s) { w.written += "> " + s + "\n"; }

    // MARK: TIDAL's side

    static std::string trackPath(const std::string &id) { return "/v1/tracks/" + id; }
    static std::string streamPath(const std::string &id, std::string_view quality) {
        return trackPath(id) + "/playbackinfopostpaywall " + std::string(quality);
    }
    static std::string segmentUrl(const std::string &id, int number) { return "https://cdn.example/dash/" + id + "/" + std::to_string(number) + ".mp4"; }

    void answer(const std::string &key, std::string body, int status = 200) { rig.net.set(key, {status, std::move(body), false}); }

    static std::string everyField(const std::string &id) {
        return R"("title":"First Light","version":"Long Mix","trackNumber":3,"volumeNumber":2,"explicit":true,"isrc":"QZAB12400001",)"
               R"("bpm":123.5,"copyright":"(P) Invented Records","replayGain":-7.25,"peak":0.91,"artist":{"id":5,"name":"Ada"},)"
               R"("artists":[{"id":5,"name":"Ada"},{"id":6,"name":"Béla"}],"album":{"id":7)" + id +
               R"(,"title":"Lamps","cover":"ab12-cd34-)" + id + R"(","numberOfTracks":9,"releaseDate":"2024-02-29"})";
    }
    static std::string onAlbum(const std::string &id) {
        return R"("title":"T )" + id + R"(","album":{"id":7)" + id + R"(,"title":"A","cover":"ab12-cd34-)" + id + R"("})";
    }
    void track(const std::string &id, int seconds, const std::string &fields = "") {
        answer(trackPath(id), R"({"id":)" + id + R"(,"duration":)" + std::to_string(seconds) + "," +
                                  (fields.empty() ? R"("title":"T )" + id + "\"" : fields) + "}");
    }

    /// A stream with an address of its own, which has a signature.
    std::string direct(const std::string &id, const std::string &quality, const std::string &codec, const std::string &content, const std::string &more = "",
                       const std::string &name = "a.mp4") {
        const std::string url = "https://cdn.example/" + id + "/" + name;
        answer(streamPath(id, quality), R"({"assetPresentation":"FULL","audioQuality":")" + quality + R"(","bitDepth":16,"sampleRate":44100,)" +
                                            (codec.empty() ? "" : R"("codec":")" + codec + R"(",)") + more + R"("url":")" + url + R"(?token=secret"})");
        w.files[url].content = content;
        return url;
    }
    /// A stream in segments, the first without sound.
    void dash(const std::string &id, const std::string &quality, const std::string &codec, const std::vector<std::string> &segments, const std::string &more = "") {
        const std::string mpd = R"(<?xml version="1.0"?><MPD><Period><AdaptationSet><Representation codecs=")" + codec +
                                R"("><SegmentTemplate timescale="8" media="https://cdn.example/dash/)" + id +
                                R"(/$Number$.mp4?token=secret" startNumber="1"><SegmentTimeline><S d="16" r=")" + std::to_string(segments.size() - 2) +
                                R"("/></SegmentTimeline></SegmentTemplate></Representation></AdaptationSet></Period></MPD>)";
        answer(streamPath(id, quality), R"({"assetPresentation":"FULL","audioQuality":")" + quality + R"(","bitDepth":24,"sampleRate":96000,)" + more +
                                            R"("manifestMimeType":"application/dash+xml","manifest":")" + base64(bytesOf(mpd)) + R"("})");
        for (std::size_t i = 0; i < segments.size(); ++i) answer(segmentUrl(id, static_cast<int>(i)), segments[i]);
    }
    void flacDash(const std::string &id, const std::string &quality, const std::vector<std::string> &sound, const std::string &more = "") {
        std::vector<std::string> segments{flacFirstSegment()};
        for (const std::string &s : sound) segments.push_back(flacSegment(s));
        dash(id, quality, "flac", segments, more);
    }
    static ByteView bytesOf(const std::string &s) { return {reinterpret_cast<const std::uint8_t *>(s.data()), s.size()}; }

    /// A segment once: one of a download that is given up for another may or may not have been sent before.
    void asked() {
        std::string last;
        for (const std::string &key : rig.net.takeAsked()) {
            if (key != last || key.find("/dash/") == std::string::npos) w.line("asked " + key);
            last = key;
        }
        std::vector<std::string> lines = w.takeElsewhere();
        std::ranges::sort(lines);
        for (const std::string &line : lines) w.line(line);
    }
    /// For downloads that are given up: some of their requests may not get as far as the network.
    void forgetAsked() { rig.net.takeAsked(); }
    void awaitAsked(const std::string &key, int times = 1) {
        if (!waitFor([&] { return rig.net.wasAsked(key, times); })) w.line("never asked " + key);
    }

    // MARK: Errors

    static std::string shown(const std::exception &e) {
        const std::string why = e.what() ? e.what() : "";
        if (dynamic_cast<const exception_aborted *>(&e)) return "aborted";
        if (dynamic_cast<const exception_album_art_not_found *>(&e)) return "no art";
        if (dynamic_cast<const exception_io_unsupported_format *>(&e)) return "unsupported format: " + why;
        if (dynamic_cast<const exception_io_data *>(&e)) return "bad data: " + why;
        if (dynamic_cast<const exception_io *>(&e)) return "i/o: " + why;
        if (dynamic_cast<const pfc::exception_not_implemented *>(&e)) return "not implemented";
        return "other: " + why;
    }
    template <class F> bool attempt(F body) {
        try {
            body();
            return true;
        } catch (const std::exception &e) {
            w.line("! " + shown(e));
            return false;
        }
    }

    // MARK: Aborting

    /// Aborts once TIDAL has been asked this.
    struct AbortWhenAsked {
        AbortWhenAsked(Net &net, abort_callback_impl &abort, std::string key)
            : thread([&net, &abort, key = std::move(key)] {
                  waitFor([&] { return net.wasAsked(key); });
                  abort.abort();
              }) {}
        ~AbortWhenAsked() { thread.join(); }
        std::thread thread;
    };

    /// Lets time fly once TIDAL has been asked this, and not before: what is
    /// answered on the way there may take its time on a busy machine.
    struct HurryWhenAsked {
        HurryWhenAsked(Rig &rig, std::string key)
            : thread([&rig, key = std::move(key)] {
                  waitFor([&] { return rig.net.wasAsked(key); });
                  rig.setTick(Millis(1));
              }) {
            rig.setTick(Millis(100));
        }
        ~HurryWhenAsked() { thread.join(); }
        std::thread thread;
    };

    /// Never aborts, but counts how often it is asked. Limits of time are
    /// limits of looks; what goes before the wait and after it adds a few.
    struct CountingAbort : abort_callback_dummy {
        mutable std::atomic<int> looks{0};
        bool is_aborting() const override {
            ++looks;
            return false;
        }
    };
    void expectLimit(const CountingAbort &abort, int limit) {
        const int looks = abort.looks;
        if (looks <= limit || looks > limit + limit / 2) w.line("gave up after " + std::to_string(looks) + " looks, not " + std::to_string(limit));
    }

    // MARK: Decoding

    service_ptr_t<input_entry> entry() {
        for (const auto &own : registered<input_entry>(rig.component())) return own;
        return {};
    }
    service_ptr_t<input_decoder> open(const std::string &path) {
        abort_callback_impl abort;
        return open(path, abort);
    }
    service_ptr_t<input_decoder> open(const std::string &path, abort_callback &abort) {
        say("open " + path);
        service_ptr_t<input_decoder> out;
        if (attempt([&] { entry()->open_for_decoding(out, nullptr, path.c_str(), abort); })) w.line("opened");
        else out.release();
        return out;
    }
    service_ptr_t<input_decoder> openAbortedAt(const std::string &path, const std::string &key) {
        rig.net.hold(key, true);
        abort_callback_impl abort;
        const AbortWhenAsked watcher(rig.net, abort, key);
        return open(path, abort);
    }
    void start(const service_ptr_t<input_decoder> &d, unsigned flags = input_flag_playback) {
        say("start");
        abort_callback_dummy abort;
        attempt([&] { d->initialize(0, flags, abort); });
    }
    /// So many seconds, or to the end.
    void play(const service_ptr_t<input_decoder> &d, int seconds = 1000) {
        abort_callback_dummy abort;
        play(d, seconds, abort);
    }
    void play(const service_ptr_t<input_decoder> &d, int seconds, abort_callback &abort) {
        say(seconds == 1000 ? "play to the end" : "play " + std::to_string(seconds) + " s");
        std::string heard;
        const auto flush = [&] {
            if (!heard.empty()) w.line("heard \"" + std::exchange(heard, {}) + "\"");
        };
        attempt([&] {
            audio_chunk_impl chunk;
            for (int i = 0; i < seconds; ++i) {
                const std::size_t before = w.written.size();
                bool more = false;
                try {
                    more = d->run(chunk, abort);
                } catch (...) {
                    std::string said = w.written.substr(before);
                    w.written.resize(before);
                    flush();
                    w.written += said;
                    throw;
                }
                if (w.written.size() > before) {
                    std::string said = w.written.substr(before);
                    w.written.resize(before);
                    flush();
                    w.written += said;
                }
                if (!more) {
                    flush();
                    w.line("the end");
                    return;
                }
                for (std::size_t n = 0; n < chunk.get_sample_count(); ++n) heard += static_cast<char>(std::lround(chunk.get_data()[n]));
            }
        });
        flush();
    }
    void seek(const service_ptr_t<input_decoder> &d, double to) {
        abort_callback_impl abort;
        seek(d, to, abort);
    }
    void seek(const service_ptr_t<input_decoder> &d, double to, abort_callback &abort) {
        say("seek to " + num::fixed(to, 2));
        if (attempt([&] { d->seek(to, abort); })) w.line("there");
    }
    template <class Reader> void info(const service_ptr_t<Reader> &d) {
        say("info");
        abort_callback_dummy abort;
        file_info_impl out;
        if (attempt([&] { d->get_info(0, out, abort); })) show(out);
    }
    void show(const file_info &info) {
        for (const std::string &line : linesOf(info)) w.line(line);
    }
    void openPlayInfo(const std::string &path) {
        const auto d = open(path);
        if (d.is_empty()) return asked();
        start(d);
        play(d);
        info(d);
        asked();
    }

    // MARK: Info, covers, the next track

    service_ptr_t<input_info_reader> readInfo(const std::string &path) {
        abort_callback_impl abort;
        return readInfo(path, abort);
    }
    service_ptr_t<input_info_reader> readInfo(const std::string &path, abort_callback &abort) {
        say("read info of " + path);
        service_ptr_t<input_info_reader> out;
        if (!attempt([&] { entry()->open_for_info_read(out, nullptr, path.c_str(), abort); })) return {};
        file_info_impl got;
        if (attempt([&] { out->get_info(0, got, abort); })) show(got);
        return out;
    }
    void store(const std::string &path, const std::string &title, const std::string &albumArtist = "") {
        file_info_impl info;
        info.meta_set("TITLE", title.c_str());
        if (!albumArtist.empty()) info.meta_set("ALBUM ARTIST", albumArtist.c_str());
        w.stored[path] = info;
    }

    service_ptr_t<album_art_extractor> extractor() {
        for (const auto &own : registered<album_art_extractor>(rig.component())) return own;
        return {};
    }
    void art(const std::string &path) {
        abort_callback_impl abort;
        art(path, abort);
    }
    void art(const std::string &path, abort_callback &abort, const std::string &surelyAsked = "") {
        say("cover of " + path);
        attempt([&] {
            const auto found = extractor()->open(nullptr, path.c_str(), abort);
            const auto front = found->query(album_art_ids::cover_front, abort);
            w.line("cover \"" + std::string(static_cast<const char *>(front->data()), front->size()) + "\"");
            attempt([&] { (void)found->query(album_art_ids::artist, abort); });
        });
        if (!surelyAsked.empty()) awaitAsked(surelyAsked);
        asked();
    }

    void started(const std::string &path) {
        say("started " + path);
        for (const auto &callback : registered<play_callback_static>(rig.component())) callback->on_playback_new_track(handleOf(path));
    }
    /// The next track's requests are sent after the call.
    void awaitPrefetch(const std::string &id, Quality quality) {
        if (!waitFor([&] { return rig.isDownloaded(id, quality); })) w.line("never downloaded " + id);
    }
    void awaitKnown(const std::string &id) {
        if (!waitFor([&] { return rig.isKnown(id); })) w.line("never known " + id);
    }
    void awaitElsewhere(const std::string &start) {
        std::vector<std::string> seen;
        if (!waitFor([&] {
                for (std::string &line : w.takeElsewhere()) seen.push_back(std::move(line));
                return std::ranges::any_of(seen, [&](const std::string &line) { return line.find(start) != std::string::npos; });
            })) w.line("never said " + start);
        for (std::string &line : seen) w.fromElsewhere(std::move(line));
    }
};

struct Scenario {
    const char *name;
    void (*run)(Host &);
};

// MARK: The recorded text

/// The scenarios with the name of this one and more, which only one platform's test has, start with it.
inline constexpr std::string_view kSource = "source: ";

/// Runs a scenario; what differs from the recorded lines, or nothing.
inline std::string difference(Rig &rig, const Scenario &scenario, const std::vector<std::string> &recorded) {
    {
        Host host(rig);
        scenario.run(host);
        host.asked();
    }
    return firstDifference(scenario.name, world().written, recorded);
}

// MARK: The scenarios

inline const std::vector<Scenario> &scenarios() {
    static const std::vector<Scenario> all = {
        {"the input itself",
         [](Host &h) {
             const auto e = h.entry();
             input_entry_v2::ptr v2;
             h.w.line(std::string("v2 ") + (e->service_query_t(v2) ? "yes" : "no"));
             h.w.line(std::string("name ") + v2->get_name() + ", id " + pfc::print_guid(v2->get_guid()).c_str() + ", preferences " +
                      pfc::print_guid(v2->get_preferences_guid()).c_str() + ", low merit " + (v2->is_low_merit() ? "yes" : "no"));
             h.w.line("flags " + std::to_string(e->get_flags()) + ", takes audio/flac " + (e->is_our_content_type("audio/flac") ? "yes" : "no"));
             const auto art = h.extractor();
             album_art_extractor_v2::ptr artV2;
             h.w.line(std::string("covers for ") + (art->service_query_t(artV2) ? pfc::print_guid(artV2->get_guid()).c_str() : "none"));
             std::vector<link_resolver::ptr> links = registered<link_resolver>(h.rig.component());
             abort_callback_dummy abort;
             for (const char *path : {"", "tidal://track/1000", "tidal://track/1000?q=LOSSLESS", "tidal://album/12", "tidal://playlist/ab-1", "tidal://artist/4",
                                      "https://tidal.com/browse/track/1000", "https://listen.tidal.com/track/1000", "https://tidal.com/browse/album/12",
                                      "https://example.com/track/1", "/music/a.flac"}) {
                 h.say(std::string("whose is ") + path);
                 h.w.line(std::string("input ") + (e->is_our_path(path, "") ? "yes" : "no"));
                 h.w.line(std::string("covers ") + (art->is_our_path(path, "") ? "yes" : "no"));
                 h.w.line(std::string("links ") + (links.at(0)->is_our_path(path, "") ? "yes" : "no"));
                 h.attempt([&] {
                     pfc::string8 to;
                     links.at(0)->resolve(nullptr, path, to, abort);
                     h.w.line(std::string("leads to ") + to.c_str());
                 });
             }
             h.say("no path");
             h.w.line(std::string("input ") + (e->is_our_path(nullptr, "") ? "yes" : "no") + ", covers " + (art->is_our_path(nullptr, "") ? "yes" : "no") +
                      ", links " + (links.at(0)->is_our_path(nullptr, "") ? "yes" : "no"));
             h.say("write");
             service_ptr_t<input_info_writer> writer;
             h.attempt([&] { e->open_for_info_write(writer, nullptr, "tidal://track/1000", abort); });
             for (const auto &callback : registered<play_callback_static>(h.rig.component())) h.w.line("play callback flags " + std::to_string(callback->get_flags()));
             for (const char *path : {"nonsense", "tidal://album/12", "https://example.com/track/1"}) h.open(path);
         }},
        {"a stream with an address: played to the end",
         [](Host &h) {
             h.track("1001", 4, Host::everyField("1001"));
             h.direct("1001", "HI_RES_LOSSLESS", "AAC", "the sound of a direct stream....");
             const auto d = h.open("tidal://track/1001");
             h.asked();
             h.w.line("subsongs " + std::to_string(d->get_subsong_count()) + ", the first " + std::to_string(d->get_subsong(0)) + ", can seek " +
                      (d->can_seek() ? "yes" : "no"));
             h.info(d);
             h.start(d, input_flag_playback | input_flag_no_looping);
             h.play(d, 2);
             abort_callback_dummy abort;
             file_info_impl moving;
             double delta = 0;
             h.say("dynamic info");
             const bool moves = d->get_dynamic_info(moving, delta);
             h.w.line((moves ? "yes " : "no ") + num::fixed(delta, 2));
             const bool movesTrack = d->get_dynamic_info_track(moving, delta);
             h.w.line((movesTrack ? "yes " : "no ") + num::fixed(delta, 2));
             h.show(moving);
             d->on_idle(abort);
             const t_filestats stats = d->get_file_stats(abort);
             h.w.line("size " + std::to_string(stats.m_size) + ", time " + std::to_string(stats.m_timestamp));
             h.seek(d, 1.5);
             h.play(d);
             input_decoder_v2::ptr v2;
             h.say("raw");
             if (d->service_query_t(v2)) {
                 audio_chunk_impl chunk;
                 mem_block_container_impl raw;
                 v2->set_logger(nullptr);
                 h.attempt([&] { v2->run_raw(chunk, raw, abort); });
             }
             h.asked();
         }},
        {"a stream with an address: opened again without a question",
         [](Host &h) {
             h.track("1002", 1);
             h.direct("1002", "HI_RES_LOSSLESS", "AAC", "one time");
             h.openPlayInfo("tidal://track/1002");
             h.openPlayInfo("tidal://track/1002");
         }},
        {"the quality on the entry, the web's form of the address",
         [](Host &h) {
             h.track("1003", 1);
             h.direct("1003", "HI_RES_LOSSLESS", "AAC", "the best");
             h.direct("1003", "LOW", "AAC", "the least", "", "low.m4a");
             h.openPlayInfo("tidal://track/1003?q=LOW");
             h.openPlayInfo("https://tidal.com/browse/track/1003");
             TidalConfig::setPreferredQuality(Quality::Low);
             h.openPlayInfo("https://listen.tidal.com/track/1003");
             h.openPlayInfo("tidal://track/1003?q=nonsense");
         }},
        {"which decoder: by the address and the codec",
         [](Host &h) {
             int n = 1010;
             for (const auto &[codec, name] : std::vector<std::pair<std::string, std::string>>{
                      {"FLAC", "a.flac"}, {"MQA", "a.bin"}, {"AAC", "a"}, {"MP4A", "a.flac"}, {"EAC3", "a.mp4"}, {"EAC3", "b.c/d"}, {"", "a.x"}, {"flac", "a."}}) {
                 const std::string id = std::to_string(n++);
                 h.track(id, 1);
                 h.direct(id, "HI_RES_LOSSLESS", codec, "fLaC" + flacHeader(1) + "sound", "", name);
                 for (const char *input : {"MP4 Demuxer", "MP4 Stream Demuxer", "FLAC Decoder", "FLAC by type", "EAC3 Decoder"}) h.w.rejecting[input] = std::string("not for ") + input;
                 h.open("tidal://track/" + id);
                 h.asked();
             }
         }},
        {"a decoder that rejects the stream",
         [](Host &h) {
             h.track("1020", 1);
             h.direct("1020", "HI_RES_LOSSLESS", "AAC", "taken by the second");
             h.w.rejecting["MP4 Demuxer"] = "the first says no";
             h.openPlayInfo("tidal://track/1020");
         }},
        {"tags, times and ReplayGain",
         [](Host &h) {
             h.track("1030", 9, Host::everyField("1030"));
             h.direct("1030", "HI_RES_LOSSLESS", "AAC", "12345678", R"("trackReplayGain":-6.5,"trackPeakAmplitude":0.97,"albumReplayGain":-5.5,"albumPeakAmplitude":0.99,)");
             const auto d = h.open("tidal://track/1030");
             h.info(d);
             h.w.innerGain.m_track_gain = 1;
             h.w.innerGain.m_album_gain = 2;
             h.w.innerAlbumArtist = "Inner";
             h.info(d);
             TidalConfig::setReplayGainEnabled(false);
             h.info(d);
             TidalConfig::setReplayGainEnabled(true);
             h.w.infoFails = true;
             h.info(d);

             // The catalogue's alone, over the file's.
             h.w.infoFails = false;
             h.track("1031", 9, R"("title":"T","replayGain":-3.5,"artist":{"name":"Solo"},"streamStartDate":"2020-12-31T23:59:59.000+0000")");
             h.direct("1031", "HI_RES_LOSSLESS", "AAC", "12345678");
             h.info(h.open("tidal://track/1031"));
             // The stream's album value alone, and a peak of nothing.
             h.track("1032", 9, R"("title":"","replayGain":0,"peak":0,"bpm":0.4,"artists":[],"album":{"id":71032,"title":"","artist":{"name":"Various"},"releaseDate":"1582-10-04"})");
             h.direct("1032", "HI_RES_LOSSLESS", "AAC", "12345678", R"("albumReplayGain":-1.25,"albumPeakAmplitude":0,)");
             h.info(h.open("tidal://track/1032"));
             h.asked();
         }},
        {"tags: an album artist from the library",
         [](Host &h) {
             h.track("1040", 1, Host::onAlbum("1040"));
             h.direct("1040", "HI_RES_LOSSLESS", "AAC", "12345678");
             h.store("tidal://track/1040?q=HI_RES_LOSSLESS", "Old", "Kept");
             const auto d = h.open("tidal://track/1040?q=HI_RES_LOSSLESS");
             h.info(d);
             h.info(h.open("tidal://track/1040"));
             h.w.innerAlbumArtist = "Inner";
             h.info(d);
         }},
        {"no metadata: the file's own tags",
         [](Host &h) {
             h.direct("1050", "HI_RES_LOSSLESS", "AAC", "12345678");
             h.openPlayInfo("tidal://track/1050");
         }},
        {"no stream",
         [](Host &h) {
             h.track("1060", 1);
             h.open("tidal://track/1060");
             h.asked();
             h.answer(Host::streamPath("1061", "LOW"), R"({"assetPresentation":"FULL","audioQuality":"LOW"})");
             h.open("tidal://track/1061?q=LOW");
             h.asked();
             h.answer(Host::streamPath("1062", "LOW"), R"({"assetPresentation":"PREVIEW","audioQuality":"LOW","url":"https://cdn.example/1062"})");
             h.open("tidal://track/1062?q=LOW");
             h.asked();
         }},
        {"the stream's address refuses",
         [](Host &h) {
             h.track("1070", 1);
             const std::string url = h.direct("1070", "HI_RES_LOSSLESS", "AAC", "");
             h.w.files[url].refusal = "HTTP 403 Forbidden";
             h.open("tidal://track/1070");
             h.w.files.clear();
             h.open("tidal://track/1070");
         }},
        {"small files, empty files and files without a size",
         [](Host &h) {
             h.track("1080", 1);
             const std::string url = h.direct("1080", "HI_RES_LOSSLESS", "AAC", "12345678");
             for (const std::uint64_t size : {std::uint64_t{0}, std::uint64_t{1}, std::uint64_t{511999}, std::uint64_t{512000}, static_cast<std::uint64_t>(filesize_invalid)}) {
                 h.w.files[url].shownSize = size;
                 h.open("tidal://track/1080");
             }
         }},
        {"aborted while a stream is looked for",
         [](Host &h) {
             h.track("1090", 1);
             h.direct("1090", "HI_RES_LOSSLESS", "AAC", "12345678");
             h.openAbortedAt("tidal://track/1090", Host::streamPath("1090", "HI_RES_LOSSLESS"));
         }},
        {"aborted while the metadata is on its way",
         [](Host &h) {
             h.track("1091", 1);
             h.direct("1091", "HI_RES_LOSSLESS", "AAC", "12345678");
             h.openAbortedAt("tidal://track/1091", Host::trackPath("1091"));
         }},
        {"aborted while the file is opened",
         [](Host &h) {
             h.track("1092", 1);
             const std::string url = h.direct("1092", "HI_RES_LOSSLESS", "AAC", "12345678");
             abort_callback_impl one, two;
             h.w.onOpen = [&one] { one.abort(); };
             h.open("tidal://track/1092", one);
             h.w.files[url].abortsOnOpen = true;
             h.w.onOpen = [&two] { two.abort(); };
             h.open("tidal://track/1092", two);
         }},
        {"an answer that never comes",
         [](Host &h) {
             h.rig.setTick(Millis(1));
             h.track("1100", 1);
             h.direct("1100", "HI_RES_LOSSLESS", "AAC", "12345678");
             h.rig.net.hold(Host::streamPath("1100", "HI_RES_LOSSLESS"), true);
             Host::CountingAbort forStream, forTrack;
             h.open("tidal://track/1100", forStream);
             h.expectLimit(forStream, 450);
             h.track("1101", 1);
             h.direct("1101", "HI_RES_LOSSLESS", "AAC", "12345678");
             h.rig.net.hold(Host::trackPath("1101"), true);
             {
                 const Host::HurryWhenAsked watcher(h.rig, Host::trackPath("1101"));
                 h.info(h.open("tidal://track/1101", forTrack));
             }
             h.expectLimit(forTrack, 80);
             h.awaitAsked(Host::streamPath("1100", "HI_RES_LOSSLESS"));
             h.awaitAsked(Host::trackPath("1101"));
         }},
        {"a link that has run out: goes on where it was",
         [](Host &h) {
             h.track("1110", 6);
             const std::string old = h.direct("1110", "HI_RES_LOSSLESS", "AAC", "one two three four five six seven eight nine ten");
             h.w.files[old].failsAt = 24;
             h.w.files[old].failure = "HTTP 403";
             const auto d = h.open("tidal://track/1110");
             h.start(d);
             h.play(d, 2);
             h.asked();
             h.direct("1110", "HI_RES_LOSSLESS", "AAC", "one two three four five six seven eight nine ten", "", "new.mp4");
             h.play(d);
             h.asked();
         }},
        {"a link that has run out: only once",
         [](Host &h) {
             h.track("1111", 6);
             const std::string old = h.direct("1111", "LOW", "AAC", "one two three four five six seven eight nine ten");
             h.w.files[old].failsAt = 8;
             h.w.files[old].failure = "Forbidden";
             const auto d = h.open("tidal://track/1111?q=LOW");
             h.start(d);
             const std::string next = h.direct("1111", "LOW", "AAC", "one two three four five six seven eight nine ten", "", "new.mp4");
             h.w.files[next].failsAt = 24;
             h.w.files[next].failure = "Forbidden";
             h.play(d);
             h.asked();
             h.play(d);
         }},
        {"a link that has run out: no new one",
         [](Host &h) {
             const auto opened = [&h](const std::string &id) {
                 h.track(id, 6);
                 const std::string old = h.direct(id, "LOW", "AAC", "one two three four five six seven eight nine ten");
                 h.w.files[old].failsAt = 16;
                 h.w.files[old].failure = "status 403";
                 const auto d = h.open("tidal://track/" + id + "?q=LOW");
                 h.start(d);
                 return d;
             };
             auto d = opened("1112");
             h.answer(Host::streamPath("1112", "LOW"), "", 404);  // TIDAL has none any more
             h.play(d);
             d = opened("1113");
             h.answer(Host::streamPath("1113", "LOW"), "", 404);
             h.flacDash("1113", "LOW", {"in segments now"});
             h.play(d);
             d = opened("1114");
             h.w.files["https://cdn.example/1114/new.mp4"].refusal = "";
             h.direct("1114", "LOW", "AAC", "x", "", "new.mp4");
             h.w.files["https://cdn.example/1114/new.mp4"].refusal = "HTTP 500";
             h.play(d);
             d = opened("1115");
             h.direct("1115", "LOW", "AAC", "x", "", "new.mp4");
             h.w.rejecting["MP4 Demuxer"] = h.w.rejecting["MP4 Stream Demuxer"] = h.w.rejecting["FLAC Decoder"] = "no";
             h.play(d);
             h.w.rejecting.clear();
             d = opened("1116");
             h.direct("1116", "LOW", "AAC", "one two three four", "", "new.mp4");
             h.w.canSeek = false;
             h.play(d);
             h.w.canSeek = true;
             h.asked();
         }},
        {"a link that has run out: the new one never comes",
         [](Host &h) {
             h.track("1117", 6);
             const std::string old = h.direct("1117", "LOW", "AAC", "one two three four");
             h.w.files[old].failsAt = 8;
             h.w.files[old].failure = "403";
             const auto d = h.open("tidal://track/1117?q=LOW");
             h.start(d);
             h.rig.setTick(Millis(1));
             h.rig.net.hold(Host::streamPath("1117", "LOW"), true);
             Host::CountingAbort abort;
             h.play(d, 1000, abort);
             h.expectLimit(abort, 100);
             h.awaitAsked(Host::streamPath("1117", "LOW"), 2);
         }},
        {"a link that has run out: noticed by a seek",
         [](Host &h) {
             h.track("1120", 6);
             h.direct("1120", "LOW", "AAC", "one two three four five six seven eight nine ten");
             const auto d = h.open("tidal://track/1120?q=LOW");
             h.start(d);
             h.play(d, 1);
             h.w.seekRefusal = "HTTP 403 Forbidden";
             h.direct("1120", "LOW", "AAC", "one two three four five six seven eight nine ten", "", "new.mp4");
             h.seek(d, 4);
             h.play(d);
             h.w.seekRefusal = "HTTP 403 Forbidden";
             h.seek(d, 1);
             h.w.seekRefusal = "no such place";
             h.seek(d, 1);
             h.w.seekRefusal = "abort";
             h.seek(d, 1);
             h.asked();
         }},
        {"other errors while playing",
         [](Host &h) {
             h.track("1130", 3);
             const std::string url = h.direct("1130", "LOW", "AAC", "one two three four five");
             h.w.files[url].failsAt = 8;
             h.w.files[url].failure = "the connection broke";
             const auto d = h.open("tidal://track/1130?q=LOW");
             h.start(d);
             h.play(d);
             h.w.oddFailure = "something else, 403";
             h.play(d);
             h.say("aborted run");
             abort_callback_impl abort;
             abort.abort();
             audio_chunk_impl chunk;
             h.attempt([&] { d->run(chunk, abort); });
             h.asked();
         }},
        {"an end that comes too early",
         [](Host &h) {
             int n = 1140;
             for (const int seconds : {30, 31, 33, 34, 40}) {  // 28 s of sound
                 const std::string id = std::to_string(n++);
                 h.track(id, seconds);
                 h.direct(id, "LOW", "AAC", std::string(28 * kBytesPerSecond, 'a'));
                 const auto d = h.open("tidal://track/" + id + "?q=LOW");
                 h.start(d);
                 h.play(d);
             }
             // After a seek only what came since counts.
             const auto d = h.open("tidal://track/1141?q=LOW");
             h.start(d);
             h.play(d, 1);
             h.seek(d, 20);
             h.play(d);
             h.asked();
         }},
        {"segments: plays while they download",
         [](Host &h) {
             h.track("1200", 6);
             h.flacDash("1200", "LOSSLESS", {"frame 1,", "frame 2,", "frame 3"}, R"("trackReplayGain":-4.5,)");
             h.rig.net.hold(Host::segmentUrl("1200", 2), true);
             h.rig.net.hold(Host::segmentUrl("1200", 3), true);
             const auto d = h.open("tidal://track/1200?q=LOSSLESS");
             h.start(d);
             h.play(d, 1);
             h.awaitAsked(Host::segmentUrl("1200", 3));
             h.asked();
             h.info(d);
             abort_callback_dummy abort;
             h.w.line(std::string("can seek ") + (d->can_seek() ? "yes" : "no") + (d->get_file_stats(abort).m_size == filesize_invalid ? ", no size" : ", a size"));
             h.rig.net.letGo();
             h.play(d);
             // Once it is all here, the next one gets it at once.
             h.awaitPrefetch("1200", Quality::Lossless);
             h.openPlayInfo("tidal://track/1200?q=LOSSLESS");
         }},
        {"segments: an early seek waits for the rest",
         [](Host &h) {
             h.track("1210", 6);
             h.flacDash("1210", "LOSSLESS", {"frame 1,", "frame 2,", "frame 3,", "frame 4"});
             h.rig.net.hold(Host::segmentUrl("1210", 2), true);
             const auto d = h.open("tidal://track/1210?q=LOSSLESS");
             h.start(d);
             h.play(d, 1);
             std::thread rest([&h] {
                 h.awaitAsked(Host::segmentUrl("1210", 4));
                 h.rig.net.letGo();
             });
             h.seek(d, 2.5);
             rest.join();
             h.play(d, 1);
             h.seek(d, 0);  // the decoder's own from now on
             h.play(d);
             h.asked();
         }},
        {"segments: an early seek that is aborted",
         [](Host &h) {
             h.track("1211", 6);
             h.flacDash("1211", "LOSSLESS", {"frame 1,", "frame 2,", "frame 3,"});
             h.rig.net.hold(Host::segmentUrl("1211", 2), true);
             const auto d = h.open("tidal://track/1211?q=LOSSLESS");
             h.start(d);
             h.awaitAsked(Host::segmentUrl("1211", 2));
             abort_callback_impl abort;
             {
                 const Host::AbortWhenAsked watcher(h.rig.net, abort, Host::segmentUrl("1211", 3));
                 h.seek(d, 2, abort);
             }
             h.rig.net.letGo();
             h.play(d);  // from where it was
             h.asked();
         }},
        {"segments: a download that breaks",
         [](Host &h) {
             h.track("1212", 6);
             h.flacDash("1212", "LOSSLESS", {"frame 1,", "frame 2,", "frame 3,"});
             h.rig.net.hold(Host::segmentUrl("1212", 2), true);
             const auto d = h.open("tidal://track/1212?q=LOSSLESS");
             h.start(d);
             h.play(d, 1);
             h.awaitAsked(Host::segmentUrl("1212", 3));
             h.answer(Host::segmentUrl("1212", 2), "", 404);
             h.seek(d, 2);
             h.play(d);
             // Nothing of it is there from the start.
             h.track("1213", 6);
             h.flacDash("1213", "LOSSLESS", {"frame 1,", "frame 2,"});
             h.answer(Host::segmentUrl("1213", 0), "", 404);
             h.open("tidal://track/1213?q=LOSSLESS");
             h.forgetAsked();
         }},
        {"segments: no decoder starts early",
         [](Host &h) {
             h.track("1220", 6);
             h.flacDash("1220", "LOSSLESS", {"frame 1,", "frame 2"});
             h.w.rejecting["FLAC Decoder"] = "not a file";
             h.w.rejecting["FLAC by type"] = "not a file either";
             h.openPlayInfo("tidal://track/1220?q=LOSSLESS");
             h.w.rejecting.erase("FLAC by type");
             h.track("1221", 6);
             h.flacDash("1221", "LOSSLESS", {"frame 1,", "frame 2"});
             h.openPlayInfo("tidal://track/1221?q=LOSSLESS");
         }},
        {"segments: other codecs wait for all of them",
         [](Host &h) {
             h.track("1230", 2);
             h.dash("1230", "HIGH", "mp4a.40.2", {"init.", "aac one,", "aac two"});
             h.openPlayInfo("tidal://track/1230?q=HIGH");
             h.track("1231", 2);
             h.dash("1231", "HIGH", "ec-3", {"init.", "eac one,", "eac two"});
             h.openPlayInfo("tidal://track/1231?q=HIGH");
             h.track("1232", 2);
             h.dash("1232", "HIGH", "mp4a.40.2", {"init.", "aac one,", "aac two"});
             h.answer(Host::segmentUrl("1232", 1), "", 404);
             h.open("tidal://track/1232?q=HIGH");
             h.forgetAsked();
         }},
        {"segments: aborted",
         [](Host &h) {
             h.track("1240", 2);
             h.dash("1240", "HIGH", "mp4a.40.2", {"init.", "aac one,", "aac two"});
             h.openAbortedAt("tidal://track/1240?q=HIGH", Host::segmentUrl("1240", 1));
             h.track("1241", 2);
             h.flacDash("1241", "LOSSLESS", {"frame 1,", "frame 2,"});
             h.openAbortedAt("tidal://track/1241?q=LOSSLESS", Host::segmentUrl("1241", 0));
             h.forgetAsked();
         }},
        {"segments: switched off",
         [](Host &h) {
             TidalConfig::setDASHEnabled(false);
             h.track("1250", 2);
             h.flacDash("1250", "LOSSLESS", {"frame 1,", "frame 2,"});
             h.open("tidal://track/1250?q=LOSSLESS");
             h.asked();
             h.started("tidal://track/1250");
             h.asked();
         }},
        {"one track after another without a gap",
         [](Host &h) {
             h.track("1300", 2);
             h.flacDash("1300", "HI_RES_LOSSLESS", {"the firs", "t track "});
             h.track("1301", 2);
             h.flacDash("1301", "LOSSLESS", {"runs int", "o the next"});
             h.w.playlists = {{"tidal://track/1300", "tidal://track/1301?q=LOSSLESS"}};
             h.w.playing = 0;
             h.w.playingAt = {0, 0};
             const auto first = h.open("tidal://track/1300");
             h.start(first);
             h.started("tidal://track/1300");
             h.awaitPrefetch("1301", Quality::Lossless);
             h.awaitKnown("1301");
             h.awaitPrefetch("1300", Quality::HiResLossless);
             h.asked();
             h.play(first);
             const auto second = h.open("tidal://track/1301?q=LOSSLESS");
             h.start(second);
             h.play(second);
             h.info(second);
             h.seek(second, 1);
             h.play(second);
             h.asked();
         }},
        {"which track comes next",
         [](Host &h) {
             for (const char *id : {"1310", "1311", "1312"}) {
                 h.track(id, 2);
                 h.flacDash(id, "LOW", {"aaaaaaaa", "bbbbbbbb"});
             }
             TidalConfig::setPreferredQuality(Quality::Low);
             const auto next = [&h](const std::string &id) {
                 h.started("tidal://track/1310");
                 h.awaitPrefetch(id, Quality::Low);
                 h.awaitKnown(id);
                 h.asked();
             };
             h.w.playlists = {{"/music/a.flac"}, {"tidal://track/1310", "tidal://track/1311", "tidal://track/1312"}};
             h.w.queue = {"tidal://track/1312", "tidal://track/1311"};
             next("1312");
             h.w.queue.clear();
             h.w.playing = 1;
             next("1311");  // the playing item has left its place: looked for in the list
         }},
        {"no next track",
         [](Host &h) {
             const auto now = [&h](const std::string &what) {
                 h.say(what);
                 h.started("tidal://track/1320");
                 h.asked();
             };
             now("nothing plays");
             h.w.playing = 3;
             now("a playlist that is gone");
             h.w.playlists = {{"tidal://track/1321"}};
             h.w.playing = 0;
             now("not in the playlist");
             h.w.playlists = {{"tidal://track/1321", "tidal://track/1320"}};
             now("the last one");
             h.w.playlists = {{"tidal://track/1320", "/music/a.flac"}};
             now("a file");
             h.w.playlists = {{"tidal://track/1320", "tidal://album/4"}};
             now("an album");
             h.w.playlistFailure = "no playlists now";
             now("foobar2000 refuses");
         }},
        {"a next track that can't be fetched ahead",
         [](Host &h) {
             h.w.playing = 0;
             h.w.playlists = {{"tidal://track/1330", "tidal://track/1331?q=LOW"}};
             h.started("tidal://track/1330");
             h.awaitElsewhere("Prefetch of next track");
             h.asked();
             h.track("1332", 1);
             h.direct("1332", "LOW", "AAC", "12345678");
             h.w.playlists = {{"tidal://track/1330", "tidal://track/1332?q=LOW"}};
             h.started("tidal://track/1330");
             h.awaitKnown("1332");
             h.asked();
         }},
        {"a jump past the next track gives up its download",
         [](Host &h) {
             h.w.playing = 0;
             h.w.playlists = {{"tidal://track/1340", "tidal://track/1341?q=LOSSLESS"}};
             h.track("1341", 2);
             h.flacDash("1341", "LOSSLESS", {"aaaaaaaa", "bbbbbbbb"});
             h.rig.net.hold(Host::segmentUrl("1341", 1), true);
             h.started("tidal://track/1340");
             h.awaitAsked(Host::segmentUrl("1341", 2));
             h.awaitKnown("1341");
             h.asked();
             h.track("1342", 2);
             h.flacDash("1342", "LOSSLESS", {"cccccccc", "dddddddd"});
             h.openPlayInfo("tidal://track/1342?q=LOSSLESS");
             h.rig.net.letGo();
             h.openPlayInfo("tidal://track/1341?q=LOSSLESS");  // from the start
         }},
        {"info of an entry",
         [](Host &h) {
             h.track("1400", 245, Host::everyField("1400"));
             const auto r = h.readInfo("tidal://track/1400");
             abort_callback_dummy abort;
             const t_filestats stats = r->get_file_stats(abort);
             h.w.line("subsongs " + std::to_string(r->get_subsong_count()) + ", the first " + std::to_string(r->get_subsong(0)) +
                      (stats.m_size == filesize_invalid && stats.m_timestamp == filetimestamp_invalid ? ", no size or time" : ", a size or time"));
             h.asked();
             h.readInfo("https://tidal.com/browse/track/1400");
             h.asked();
             h.track("1401", 0, R"("title":"Only","artist":{"name":"One"},"replayGain":-2)");
             TidalConfig::setReplayGainEnabled(false);
             h.readInfo("tidal://track/1401");
             h.readInfo("tidal://album/4");
             h.readInfo("nonsense");
             h.asked();
         }},
        {"info of an entry: none to be had",
         [](Host &h) {
             h.readInfo("tidal://track/1410");
             h.answer(Host::trackPath("1411"), "{}");
             h.readInfo("tidal://track/1411");
             h.asked();
             h.track("1412", 1);
             h.rig.net.hold(Host::trackPath("1412"), true);
             abort_callback_impl abort;
             {
                 const Host::AbortWhenAsked watcher(h.rig.net, abort, Host::trackPath("1412"));
                 h.readInfo("tidal://track/1412", abort);
             }
             h.rig.setTick(Millis(1));
             h.track("1413", 1);
             h.rig.net.hold(Host::trackPath("1413"), true);
             Host::CountingAbort counting;
             h.readInfo("tidal://track/1413", counting);
             h.expectLimit(counting, 50);
             h.awaitAsked(Host::trackPath("1413"));
             h.asked();
         }},
        {"info read again: the album is asked for its artist",
         [](Host &h) {
             h.track("1420", 1, Host::onAlbum("1420"));
             h.store("tidal://track/1420", "Old");
             h.answer("/v1/albums/71420", R"({"id":71420,"title":"Lamps","artist":{"id":9,"name":"The Lamplighters"}})");
             h.readInfo("tidal://track/1420");
             h.asked();
             h.readInfo("tidal://track/1420");
             h.asked();
             h.track("1421", 1, Host::onAlbum("1421"));
             h.store("tidal://track/1421", "Old", "Stored");
             h.readInfo("tidal://track/1421");  // no such album: the stored one stays
             h.asked();
             h.track("1422", 1, R"("title":"T","album":{"id":71422,"title":"A","artist":{"name":"Named"}})");
             h.store("tidal://track/1422", "Old", "Stored");
             h.readInfo("tidal://track/1422");
             h.track("1423", 1, R"("title":"T")");
             h.store("tidal://track/1423", "Old", "Stored");
             h.readInfo("tidal://track/1423");
             h.asked();
         }},
        {"info read again: the album's answer is late",
         [](Host &h) {
             h.track("1430", 1, Host::onAlbum("1430"));
             h.store("tidal://track/1430", "Old");
             h.rig.net.hold("/v1/albums/71430", true);
             abort_callback_impl abort;
             {
                 const Host::AbortWhenAsked watcher(h.rig.net, abort, "/v1/albums/71430");
                 h.readInfo("tidal://track/1430", abort);
             }
             h.rig.setTick(Millis(1));
             Host::CountingAbort counting;
             h.readInfo("tidal://track/1430", counting);
             h.expectLimit(counting, 50);
             h.asked();
         }},
        {"covers",
         [](Host &h) {
             h.track("1500", 1, Host::onAlbum("1500"));
             h.answer("https://resources.tidal.com/images/ab12/cd34/1500/640x640.jpg", "a picture");
             h.art("tidal://track/1500");
             h.art("tidal://track/1500?q=LOW");  // the same cover
             h.art("tidal://album/4");
             h.art("nonsense");
             h.art("tidal://track/1501");
             h.answer(Host::trackPath("1502"), "{}");
             h.art("tidal://track/1502");
             h.track("1503", 1, R"("title":"T")");
             h.art("tidal://track/1503");
             h.track("1504", 1, Host::onAlbum("1504"));
             h.art("tidal://track/1504");
             h.answer("https://resources.tidal.com/images/ab12/cd34/1504/640x640.jpg", "");
             h.art("tidal://track/1504");
             h.answer("https://resources.tidal.com/images/ab12/cd34/1504/640x640.jpg", "part", 206);
             h.art("tidal://track/1504");
             h.answer("https://resources.tidal.com/images/ab12/cd34/1504/640x640.jpg", "at last");
             h.art("tidal://track/1504");
         }},
        {"covers: aborted, or never there",
         [](Host &h) {
             const std::string cover = "https://resources.tidal.com/images/ab12/cd34/1510/640x640.jpg";
             h.track("1510", 1, Host::onAlbum("1510"));
             h.answer(cover, "a picture");
             h.rig.net.hold(cover, true);
             abort_callback_impl one, two;
             {
                 const Host::AbortWhenAsked watcher(h.rig.net, one, cover);
                 h.art("tidal://track/1510", one);
             }
             h.track("1511", 1, Host::onAlbum("1511"));
             h.rig.net.hold(Host::trackPath("1511"), true);
             {
                 const Host::AbortWhenAsked watcher(h.rig.net, two, Host::trackPath("1511"));
                 h.art("tidal://track/1511", two);
             }
             abort_callback_impl never;
             const std::string late = "https://resources.tidal.com/images/ab12/cd34/1512/640x640.jpg";
             h.track("1512", 1, Host::onAlbum("1512"));
             h.rig.net.hold(late, true);
             {
                 const Host::HurryWhenAsked watcher(h.rig, late);
                 h.art("tidal://track/1512", never, late);
             }
             h.rig.net.hold(Host::trackPath("1513"), true);
             h.art("tidal://track/1513", never, Host::trackPath("1513"));
         }},
        {"ReplayGain taken from the library",
         [](Host &h) {
             file_info_impl loud, plain;
             loud.meta_set("TITLE", "Loud");
             replaygain_info gain = replaygain_info_invalid;
             gain.m_album_peak = 0.5f;
             loud.set_replaygain(gain);
             plain.meta_set("TITLE", "Plain");
             h.w.stored = {{"tidal://track/1600", loud}, {"tidal://track/1601", plain}, {"/music/a.flac", loud}, {"tidal://track/1603", loud}};
             h.w.playlists = {{"tidal://track/1600", "/music/a.flac"}, {"tidal://track/1601", "tidal://track/1600", "tidal://track/1602"}};
             h.w.line("changed " + std::to_string(h.rig.stripReplayGain()));
             h.w.line("changed " + std::to_string(h.rig.stripReplayGain()));
         }},
    };
    return all;
}

/// foobar2000's own messages may hold the address it was given, whose query is the right to the file. What is logged and
/// shown when each step fails with such a message, without the lines of the network, which has to get the query.
inline std::string saidOfSignedAddresses(Rig &rig) {
    Host h(rig);
    const std::string failure = "HTTP 403: https://cdn.example/a.mp4?token=hidden&e=1 refused";
    const auto playable = [&](const std::string &id) {
        h.track(id, 9);
        const std::string url = h.direct(id, "HI_RES_LOSSLESS", "AAC", "one two three four five");
        return &h.w.files[url];
    };
    playable("1950")->refusal = failure;
    h.open("tidal://track/1950");

    playable("1951");
    for (const char *input : {"MP4 Demuxer", "MP4 Stream Demuxer", "FLAC Decoder", "FLAC by type", "EAC3 Decoder"}) h.w.rejecting[input] = failure;
    h.open("tidal://track/1951");
    h.w.rejecting.clear();

    NetFile *const broken = playable("1952");
    broken->failsAt = 8;   // the new address leads to the same file, which breaks again
    broken->failure = failure;
    const auto first = h.open("tidal://track/1952");
    h.start(first);
    h.play(first);

    playable("1953");
    const auto second = h.open("tidal://track/1953");
    h.start(second);
    h.w.oddFailure = failure;
    h.play(second, 1);
    h.w.seekRefusal = "no such place in https://cdn.example/a.mp4?token=hidden";
    h.seek(second, 1);
    abort_callback_dummy never;
    file_info_impl moving;
    double delta = 0;
    const auto fails = [&](const char *call, const std::function<void()> &body) {
        h.w.failing[call] = std::string(call) + ", " + failure;
        h.attempt(body);
    };
    fails("seek", [&] { second->seek(1, never); });
    fails("dynamic info", [&] { second->get_dynamic_info(moving, delta); });
    fails("dynamic track info", [&] { second->get_dynamic_info_track(moving, delta); });
    fails("idle", [&] { second->on_idle(never); });
    fails("stats", [&] { second->get_file_stats(never); });

    playable("1955")->sizeFailure = failure;
    const auto unsized = h.open("tidal://track/1955");
    fails("initialize", [&] { unsized->initialize(0, input_flag_playback, never); });

    NetFile *const marked = playable("1954");
    marked->failsAt = 8;
    marked->failure = "gone: https://cdn.example/a.mp4?token=hidden:403";
    const auto third = h.open("tidal://track/1954");
    h.start(third);
    h.play(third);

    std::string out;
    std::size_t at = 0;
    while (at < h.w.written.size()) {
        const std::size_t end = h.w.written.find('\n', at) + 1;
        const std::string line = h.w.written.substr(at, end - at);
        at = end;
        const bool isSaid = line.starts_with("  ! ") || line.find("refused") != std::string::npos || line.find("such place") != std::string::npos ||
                            line.find("gone") != std::string::npos ||
                            line.find("403 retry") != std::string::npos || line.find("hidden") != std::string::npos;
        if (isSaid) out += line;
    }
    h.asked();
    return out;
}
inline constexpr const char *kSaidOfSignedAddresses =
    "  log E Failed to open stream file: HTTP 403: https://cdn.example/a.mp4 refused\n"
    "  ! bad data: Failed to open stream: HTTP 403: https://cdn.example/a.mp4 refused\n"
    "  log Decoder MP4 Demuxer rejected the stream: HTTP 403: https://cdn.example/a.mp4 refused \xE2\x80\x94 trying next\n"
    "  log Decoder MP4 Stream Demuxer rejected the stream: HTTP 403: https://cdn.example/a.mp4 refused \xE2\x80\x94 trying next\n"
    "  log Decoder FLAC Decoder rejected the stream: HTTP 403: https://cdn.example/a.mp4 refused \xE2\x80\x94 trying next\n"
    "  log E No decoder accepted the stream: HTTP 403: https://cdn.example/a.mp4 refused\n"
    "  ! unsupported format: HTTP 403: https://cdn.example/a.mp4 refused\n"
    "  log E Decoder run() exception_io for track 1952: HTTP 403: https://cdn.example/a.mp4 refused\n"
    "  log Trying to re-resolve stream (403 retry)\n"
    "  log 403 retry succeeded, resuming playback\n"
    "  ! i/o: HTTP 403: https://cdn.example/a.mp4 refused\n"
    "  log E Decoder run() std::exception for track 1953: HTTP 403: https://cdn.example/a.mp4 refused\n"
    "  ! other: HTTP 403: https://cdn.example/a.mp4 refused\n"
    "  log E Seek failed for track 1953: no such place in https://cdn.example/a.mp4\n"
    "  ! i/o: no such place in https://cdn.example/a.mp4\n"
    "  ! other: seek, HTTP 403: https://cdn.example/a.mp4 refused\n"
    "  ! other: dynamic info, HTTP 403: https://cdn.example/a.mp4 refused\n"
    "  ! other: dynamic track info, HTTP 403: https://cdn.example/a.mp4 refused\n"
    "  ! other: idle, HTTP 403: https://cdn.example/a.mp4 refused\n"
    "  ! other: stats, HTTP 403: https://cdn.example/a.mp4 refused\n"
    "  log E get_size failed: HTTP 403: https://cdn.example/a.mp4 refused\n"
    "  ! other: initialize, HTTP 403: https://cdn.example/a.mp4 refused\n"
    // The only mark of a link that has run out may be in what is left out.
    "  log E Decoder run() exception_io for track 1954: gone: https://cdn.example/a.mp4\n"
    "  log Trying to re-resolve stream (403 retry)\n"
    "  log 403 retry succeeded, resuming playback\n"
    "  ! i/o: gone: https://cdn.example/a.mp4\n";

}
JL_COMPONENT_END
