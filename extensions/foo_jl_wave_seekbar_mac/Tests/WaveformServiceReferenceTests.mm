//
//  WaveformServiceReferenceTests.mm
//  foo_wave_seekbar_mac
//
//  A track from the request to the listeners: the cache in front, the decode
//  behind a fake input, several requests at once, cancelling, the errors and
//  the fine detail. The order of all that happens is compared line by line
//  with Tests/fixtures/reference/service.txt as it was recorded, and what the
//  GPU designs need to know about a track with features.txt.
//
//  WAVESEEK_RECORD=1 build/tests/WaveformServiceReferenceTests records anew.
//
// TEST_SDK: yes
// TEST_DEPS: ../../core/fb2k/SdkServices.cpp ../../shared/mac/MacClock.cpp ../../shared/mac/MacExecutor.mm
// TEST_DEPS: ../../core/wave_seekbar/fb2k/WaveformService.cpp ../../core/wave_seekbar/fb2k/WaveformScanner.cpp
// TEST_LIBS: -framework Accelerate -lz
//

#include "FakeHost.h"
#include "FakeServices.h"
#include "ReferenceLines.h"
#include "TestSupport.h"
#include "../src/Core/SdkNames.h"
#include "wave_seekbar/TrackFeatures.h"

#import <Foundation/Foundation.h>
#include <array>
#include <atomic>
#include <cmath>
#include <condition_variable>
#include <future>
#include <map>
#include <set>
#include <thread>

namespace {

std::mutex g_logMutex;
std::string g_log;
size_t g_consoleRead = 0;

// "in 0.12 s" is the computer's, and so is "sections, 0.12 s"
std::string withoutTime(std::string text) {
    const size_t sections = text.find(" sections, "), end = sections == std::string::npos ? sections : text.find(" s (", sections);
    if (end != std::string::npos) text.replace(sections + 11, end - sections - 9, "in time");
    const size_t in = text.find(" in "), after = in == std::string::npos ? in : text.find(" s (", in);
    if (after != std::string::npos) text.replace(in, after - in + 2, " in time");
    return text;
}

void line(const std::string &text) {
    std::lock_guard<std::mutex> lock(g_logMutex);
    g_log += text + "\n";
}
// What the background did goes after what the main thread logged meanwhile
std::vector<std::string> g_background;
void lineBackground(const std::string &text) {
    if (NSThread.isMainThread) return line(text);
    std::lock_guard<std::mutex> lock(g_logMutex);
    g_background.push_back(text);
}
void lineConsole() {
    std::vector<std::string> background;
    {
        std::lock_guard<std::mutex> lock(g_logMutex);
        background.swap(g_background);
    }
    for (const std::string &text : background) line(text);
    for (; g_consoleRead < fakehost::consoleLines.lines.size(); ++g_consoleRead) {
        line("  console: " + withoutTime(fakehost::consoleLines.lines[g_consoleRead]));
    }
}

void turn(double seconds = 0.02) { CFRunLoopRunInMode(kCFRunLoopDefaultMode, seconds, false); }
template <class Done> bool until(Done done) {
    for (int i = 0; i < 3000 && !done(); ++i) turn();
    return done();
}

// The sum of a channel's values: what is drawn, whatever way it is packed
template <class Channels> std::string sums(const Channels &channels) {
    std::string text;
    for (const auto &channel : channels) {
        double sum = 0.0;
        for (const auto value : channel) sum += (double)value;
        char part[48];
        snprintf(part, sizeof part, " %.2f", sum);
        text += part;
    }
    return text;
}
std::string describe(const WaveformData &w) {
    if (!w.isValid()) return "nothing";
    char text[160];
    snprintf(text, sizeof text, "%u ch, %.2f s, I %.2f, LRA %.2f, TP %.2f, %u clips", w.channelCount, w.duration,
             w.summary.integrated, w.summary.range, w.summary.truePeak, (unsigned)w.summary.clipRuns);
    return text;
}

using Features = std::shared_ptr<const jl::wave_seekbar::TrackFeatures>;
std::string describe(const Features &f) {
    if (!f) return "none";
    char text[160];
    snprintf(text, sizeof text, "%s, %.2f s, %.2f BPM from %.3f, %zu at %g a second, %zu sections", f->isValid() ? "whole" : "incomplete", f->duration,
             f->bpm, f->beatOffset, f->fineCount, f->fineRate, f->segmentCount);
    return text + std::string(", sums") + sums(std::array{ f->track, f->spec, f->chroma, f->ssm, f->fineFeat, f->segments });
}

// These steady tones have no onsets but rounding, which the analysis then
// scales up to 1. It was Accelerate's when the file was recorded: the sums may
// differ by a thousandth, and the beat by a frame of the fine tables.
bool sameFeatures(NSString *now, NSString *recorded) {
    NSArray<NSString *> *a = [now componentsSeparatedByString:@" "], *b = [recorded componentsSeparatedByString:@" "];
    if (![now hasPrefix:@"  features of "] || a.count != b.count) return false;
    const NSUInteger sums = [b indexOfObject:@"sums"], beat = [b indexOfObject:@"from"];
    if (sums == NSNotFound || beat == NSNotFound) return false;
    for (NSUInteger i = 0; i < b.count; ++i) {
        if ([a[i] isEqualToString:b[i]]) continue;
        const double off = std::fabs(a[i].doubleValue - b[i].doubleValue);
        if (i > sums ? off > 1e-3 * b[i].doubleValue : i != beat + 1 || off > 0.017) return false;
    }
    return true;
}

// MARK: - The cache

std::mutex g_cacheMutex;
std::map<std::string, WaveformData> g_waveforms;
std::map<std::string, WaveformDetail> g_details;
std::map<std::string, Features> g_features;
std::atomic<bool> g_cacheBusy{ false };         // refuses whoever doesn't wait
std::atomic<int> g_featuresStored{ 0 };
std::atomic<bool> g_cacheOpens{ true };
std::atomic<int> g_limits{ 0 };
int g_missesLeft = 0;      // looks at the cache that find nothing, whatever is there

std::string nameOf(const metadb_handle_ptr &track) {
    if (!track.is_valid()) return "no track";
    const std::string path = track->get_path();
    return path.substr(path.rfind('/') + 1) + (track->get_subsong_index() ? ":" + std::to_string(track->get_subsong_index()) : "");
}

bool cacheOpen() { line("  cache: open"); return g_cacheOpens; }
void cacheClose() { line("  cache: close"); }
std::optional<WaveformData> cachedWaveform(const metadb_handle_ptr &track) {
    std::lock_guard<std::mutex> lock(g_cacheMutex);
    if (g_missesLeft > 0) {
        g_missesLeft--;
        return std::nullopt;
    }
    const auto found = g_waveforms.find(nameOf(track));
    line("  cache: asked for " + nameOf(track) + (found == g_waveforms.end() ? ", none" : ", there"));
    if (found == g_waveforms.end()) return std::nullopt;
    return found->second;
}
bool cacheWaveform(const metadb_handle_ptr &track, const WaveformData &w, bool wait) {
    std::lock_guard<std::mutex> lock(g_cacheMutex);
    if (g_cacheBusy && !wait) {
        line("  cache: busy");
        return false;
    }
    g_waveforms[nameOf(track)] = w;
    lineBackground("  cache: waveform of " + nameOf(track));
    return true;
}
Features cachedFeatures(const metadb_handle_ptr &track) {
    std::lock_guard<std::mutex> lock(g_cacheMutex);
    const auto found = g_features.find(nameOf(track));
    lineBackground("  cache: asked for features of " + nameOf(track) + (found == g_features.end() ? ", none" : ", there"));
    return found == g_features.end() ? nullptr : std::make_shared<const jl::wave_seekbar::TrackFeatures>(*found->second);
}
bool cacheFeatures(const metadb_handle_ptr &track, const jl::wave_seekbar::TrackFeatures &f) {
    std::lock_guard<std::mutex> lock(g_cacheMutex);
    g_features[nameOf(track)] = std::make_shared<const jl::wave_seekbar::TrackFeatures>(f);
    lineBackground("  cache: features of " + nameOf(track));
    g_featuresStored++;
    return true;
}
std::optional<WaveformDetail> cachedDetail(const metadb_handle_ptr &track) {
    std::lock_guard<std::mutex> lock(g_cacheMutex);
    const auto found = g_details.find(nameOf(track));
    line("  cache: asked for detail of " + nameOf(track) + (found == g_details.end() ? ", none" : ", there"));
    if (found == g_details.end()) return std::nullopt;
    return found->second;
}
bool cacheDetail(const metadb_handle_ptr &track, const WaveformDetail &d) {
    std::lock_guard<std::mutex> lock(g_cacheMutex);
    g_details[nameOf(track)] = d;
    lineBackground("  cache: detail of " + nameOf(track));
    return true;
}
size_t cachePrune(int days) { lineBackground("  cache: older than " + std::to_string(days) + " days go"); return 0; }
size_t cacheLimit(size_t mb, const metadb_handle_ptr &keep) {
    lineBackground("  cache: at most " + std::to_string(mb) + " MB" + (keep.is_valid() ? ", but " + nameOf(keep) + " stays" : ""));
    g_limits++;
    return 0;
}
void cacheUpgrade() { lineBackground("  cache: indexes"); }

class FakeStore : public WaveformStore {
public:
    bool initialize() override { return cacheOpen(); }
    void close() override { cacheClose(); }
    std::optional<WaveformData> getWaveform(const metadb_handle_ptr &track) const override { return cachedWaveform(track); }
    bool storeWaveform(const metadb_handle_ptr &track, const WaveformData &w, bool wait) override { return cacheWaveform(track, w, wait); }
    std::optional<WaveformDetail> getDetail(const metadb_handle_ptr &track) const override { return cachedDetail(track); }
    bool storeDetail(const metadb_handle_ptr &track, const WaveformDetail &d) override { return cacheDetail(track, d); }
    Features getFeatures(const metadb_handle_ptr &track) const override { return cachedFeatures(track); }
    bool storeFeatures(const metadb_handle_ptr &track, const jl::wave_seekbar::TrackFeatures &f) override { return cacheFeatures(track, f); }
    void upgradeIndexes() override { cacheUpgrade(); }
    bool clearCache() override { line("  cache: cleared"); return true; }
    MissingFilesResult removeMissingFiles() override { return { 3, 4000 }; }
    size_t pruneOldEntries(int days) override { return cachePrune(days); }
    size_t enforceSizeLimit(size_t mb, const metadb_handle_ptr &keep) override { return cacheLimit(mb, keep); }
    CacheStats getStats() const override { return { 5, 6000, 2, 7.5 }; }
};

}  // namespace

WaveformStore &jl::wave_seekbar::waveformStore() {
    static FakeStore store;
    return store;
}

namespace {

// MARK: - The host's input

// While closed, decoders wait before their first chunk
std::mutex g_gateMutex;
std::condition_variable g_gate;
bool g_gateClosed = false;
std::atomic<int> g_waiting{ 0 };
void closeGate() { std::lock_guard<std::mutex> lock(g_gateMutex); g_gateClosed = true; }
void openGate() {
    { std::lock_guard<std::mutex> lock(g_gateMutex); g_gateClosed = false; }
    g_gate.notify_all();
}

struct Sound {
    double seconds = 0.0;          // 0: no info
    unsigned rate = 8000, channels = 2, declaredChannels = 2;
    bool seeks = true, held = false;
    double breaksAt = -1.0;        // where reading fails
    unsigned config = 0;           // the default of the channel count
};
const std::map<std::string, Sound> &sounds() {
    static const std::map<std::string, Sound> all = {
        { "Short.flac", { .seconds = 10.0 } },
        { "Long.flac", { .seconds = 80.0 } },
        { "Mono.flac", { .seconds = 5.0, .channels = 1, .declaredChannels = 1 } },
        { "Surround.flac", { .seconds = 5.0, .channels = 6, .declaredChannels = 6, .config = audio_chunk::channel_config_5point1 } },
        { "Stream.flac", { .seconds = 70.0, .seeks = false } },
        { "Held.flac", { .seconds = 5.0, .held = true } },
        { "HeldToo.flac", { .seconds = 5.0, .held = true } },
        { "Broken.flac", { .seconds = 5.0, .breaksAt = 2.0 } },
        // A segment fails, one pass doesn't get there either
        { "BrokenLong.flac", { .seconds = 80.0, .breaksAt = 70.0 } },
        { "NoInfo.flac", {} },
    };
    return all;
}

class Decoder : public input_decoder {
public:
    explicit Decoder(const Sound &sound) : _sound(sound) {}
    t_uint32 get_subsong_count() override { return 1; }
    t_uint32 get_subsong(t_uint32) override { return 0; }
    void get_info(t_uint32, file_info &, abort_callback &) override {}
    t_filestats get_file_stats(abort_callback &) override { return {}; }
    void initialize(t_uint32, unsigned, abort_callback &) override { _frame = 0; }
    bool run(audio_chunk &chunk, abort_callback &abort) override {
        if (_sound.held) {
            std::unique_lock<std::mutex> lock(g_gateMutex);
            g_waiting++;
            g_gate.wait(lock, [] { return !g_gateClosed; });
            g_waiting--;
        }
        abort.check();
        const int64_t total = std::llround(_sound.seconds * _sound.rate);
        const int64_t count = std::min<int64_t>(1000, total - _frame);
        if (count <= 0) return false;
        if (_sound.breaksAt >= 0.0 && _frame >= _sound.breaksAt * _sound.rate) throw exception_io_data();
        std::vector<audio_sample> samples((size_t)count * _sound.channels);
        for (int64_t i = 0; i < count; ++i) {
            const int64_t frame = _frame + i;
            // Loud and quiet halves of 4 s, a clipped place every 10 s
            const double level = (frame / (4 * _sound.rate)) % 2 ? 0.1 : 0.6;
            for (unsigned c = 0; c < _sound.channels; ++c) {
                const double phase = 2.0 * 3.14159265358979 * (300.0 + 170.0 * c) * (double)(frame % _sound.rate) / _sound.rate;
                double value = level * std::sin(phase);
                if (frame % (10 * _sound.rate) < 20) value = 1.0;
                samples[(size_t)i * _sound.channels + c] = (audio_sample)value;
            }
        }
        chunk.set_data(samples.data(), (size_t)count, _sound.channels, _sound.rate,
                       _sound.config ? _sound.config : audio_chunk::g_guess_channel_config(_sound.channels));
        _frame += count;
        return true;
    }
    void seek(double seconds, abort_callback &) override { _frame = std::llround(seconds * _sound.rate); }
    bool can_seek() override { return _sound.seeks; }
    bool get_dynamic_info(file_info &, double &) override { return false; }
    bool get_dynamic_info_track(file_info &, double &) override { return false; }
    void on_idle(abort_callback &) override {}

private:
    const Sound _sound;
    int64_t _frame = 0;
};

class Inputs : public input_manager_v2 {
public:
    service_ptr open(const GUID &, file::ptr, const char *path, bool, abort_callback &, GUID *) override {
        const std::string text = path;
        const auto found = sounds().find(text.substr(text.rfind('/') + 1));
        if (found == sounds().end()) throw exception_io_not_found();
        return new service_impl_t<Decoder>(found->second);
    }
    service_ptr open_v2(const GUID &what, file::ptr hint, const char *path, bool redirect, event_logger::ptr,
                        abort_callback &abort, GUID *used) override { return open(what, hint, path, redirect, abort, used); }
};
service_impl_single_t<Inputs> g_inputs;

class InfoTrack : public fakehost::Track {
public:
    explicit InfoTrack(const playable_location &at) : Track(at.get_path(), at.get_subsong(), 1000, 1) {}
    bool get_info_async(file_info &out) const override {
        const std::string path = get_location().get_path();
        const auto found = sounds().find(path.substr(path.rfind('/') + 1));
        if (found == sounds().end() || found->second.seconds <= 0.0) return false;
        out.set_length(found->second.seconds);
        out.info_set_int("channels", found->second.declaredChannels);
        out.info_set_int("samplerate", found->second.rate);
        return true;
    }
};

class Metadb : public metadb {
public:
    void database_lock() override {}
    void database_unlock() override {}
    void handle_create(metadb_handle_ptr &out, const playable_location &at) override {
        if (strstr(at.get_path(), "Refused")) throw std::runtime_error("Invented refusal");
        out = new service_impl_t<InfoTrack>(at);
    }
};
service_impl_single_t<Metadb> g_metadb;

class MetadbIo : public metadb_io {
public:
    bool is_busy() override { return false; }
    bool is_updating_disabled() override { return false; }
    bool is_file_updating_blocked() override { return false; }
    void highlight_running_process() override {}
    t_load_info_state load_info_multi(metadb_handle_list_cref, t_load_info_type, fb2k::hwnd_t, bool) override { return load_info_success; }
    t_update_info_state update_info_multi(metadb_handle_list_cref, const pfc::list_base_const_t<file_info *> &, fb2k::hwnd_t, bool) override { return update_info_success; }
    t_update_info_state rewrite_info_multi(metadb_handle_list_cref, fb2k::hwnd_t, bool) override { return update_info_success; }
    t_update_info_state remove_info_multi(metadb_handle_list_cref, fb2k::hwnd_t, bool) override { return update_info_success; }
    void hint_multi(metadb_handle_list_cref, const pfc::list_base_const_t<const file_info *> &, const pfc::list_base_const_t<t_filestats> &, const bit_array &) override {}
    void hint_multi_async(metadb_handle_list_cref, const pfc::list_base_const_t<const file_info *> &, const pfc::list_base_const_t<t_filestats> &, const bit_array &) override {}
    void hint_reader(service_ptr_t<input_info_reader>, const char *, abort_callback &) override {}
    void path_to_handles_simple(const char *, metadb_handle_list_ref) override {}
    void dispatch_refresh(metadb_handle_list_cref) override {}
};
service_impl_single_t<MetadbIo> g_metadbIo;

class Threads : public fb2k::cpuThreadPool {
public:
    void runSingle(fb2k::threadEntry::ptr entry) override { std::thread([entry] { entry->run(); }).detach(); }
    void runMulti(fb2k::threadEntry::ptr entry, size_t runs, bool) override {
        std::vector<std::thread> threads;
        for (size_t i = 0; i < runs; ++i) threads.emplace_back([entry] { entry->run(); });
        for (std::thread &t : threads) t.join();
    }
    size_t numRunsSanity(size_t suggested) override { return suggested; }
};
service_impl_single_t<Threads> g_threads;

// Only says that the paths are local files
class LocalFiles : public filesystem {
public:
    bool get_canonical_path(const char *path, pfc::string_base &out) override { out = path; return true; }
    bool is_our_path(const char *path) override { return strncmp(path, "file://", 7) == 0; }
    bool get_display_path(const char *path, pfc::string_base &out) override { out = path; return true; }
    void open(service_ptr_t<file> &, const char *, t_open_mode, abort_callback &) override { throw exception_io_not_found(); }
    void remove(const char *, abort_callback &) override {}
    void move(const char *, const char *, abort_callback &) override {}
    bool is_remote(const char *) override { return false; }
    void get_stats(const char *, t_filestats &, bool &, abort_callback &) override {}
    void create_directory(const char *, abort_callback &) override {}
    void list_directory(const char *, directory_callback &, abort_callback &) override {}
    bool supports_content_types() override { return false; }
};
service_impl_single_t<LocalFiles> g_files;

metadb_handle_ptr track(const char *name, t_uint32 subsong = 0) {
    return new service_impl_t<InfoTrack>(make_playable_location((std::string("file:///Example/") + name).c_str(), subsong));
}

// MARK: - Scenarios

int g_heard = 0, g_details_heard = 0;
WaveformReadyCallback told(const char *who) {
    return [who](const metadb_handle_ptr &t, const WaveformData &w) {
        line(std::string("  ") + who + " gets " + nameOf(t) + ": " + describe(w));
    };
}
void listen(const char *who) {
    getWaveformService().addListener([who](const metadb_handle_ptr &t, const WaveformData *w) {
        g_heard++;
        line(std::string("  ") + who + " hears of " + nameOf(t) + ": " + (w ? describe(*w) : "failed"));
        if (w) line("    sums" + sums(w->blockMin) + "," + sums(w->blockMax) + "," + sums(w->blockRms));
    });
}

// Asks, and waits for the answer that every listener gets, and for what the background does then
void ask(const char *what, const metadb_handle_ptr &t, WaveformReadyCallback callback = nullptr,
         std::function<bool()> done = nullptr) {
    line(std::string("ask for ") + what);
    const int before = g_heard;
    getWaveformService().requestWaveform(t, std::move(callback));
    CHECK(until([&] { return g_heard > before && (!done || done()); }), what);
    lineConsole();
}
void setting(const char *key, int64_t value) { fakehost::store.setConfigInt((std::string("foo_wave_seekbar.") + key).c_str(), value); }

void scenario() {
    WaveformService &service = getWaveformService();
    line("# start");
    service.initialize();
    service.initialize();
    CHECK(until([] { return g_limits == 1; }), "cleaned in the background");
    lineConsole();

    line("# one track after the other, then from the cache");
    listen("first");
    ask("a short one", track("Short.flac"), told("caller"));
    ask("it again", track("Short.flac"), told("caller"));
    ask("its second part", track("Short.flac", 2));
    ask("a long one, in segments", track("Long.flac"));
    ask("a mono one", track("Mono.flac"));
    ask("six channels", track("Surround.flac"));
    ask("one that can't seek", track("Stream.flac"));

    line("# failures");
    ask("a damaged one", track("Broken.flac"), told("caller"));
    ask("a long damaged one", track("BrokenLong.flac"));
    ask("one without info", track("NoInfo.flac"));
    ask("one the library refuses", track("Refused.flac"));
    line("ask for no track");
    service.requestWaveform(nullptr, told("caller"));
    service.requestWaveform(nullptr, nullptr);
    turn();
    lineConsole();

    line("# requests while one is decoded");
    closeGate();
    service.requestWaveform(track("Held.flac"), nullptr);
    CHECK(until([] { return g_waiting == 1; }), "the decoder waits");
    const auto scanning = [&](const char *name) { return std::string(service.isScanning(track(name)) ? "scanning " : "not scanning ") + name; };
    line(scanning("Held.flac") + ", " + scanning("HeldToo.flac"));
    line("the same again, without a caller");
    service.requestWaveform(track("Held.flac"), nullptr);
    line("another");
    service.requestWaveform(track("HeldToo.flac"), nullptr);
    CHECK(until([] { return g_waiting == 2; }), "both wait");
    line(scanning("Held.flac") + ", " + scanning("HeldToo.flac"));
    int before = g_heard;
    openGate();
    CHECK(until([&] { return g_heard > before; }), "the later one arrives");
    turn(0.1);
    lineConsole();
    line(scanning("Held.flac") + ", " + scanning("HeldToo.flac"));

    line("# cancelled");
    closeGate();
    before = g_heard;
    service.requestWaveform(track("Held.flac"), told("caller"));
    CHECK(until([] { return g_waiting == 1; }), "the decoder waits");
    service.cancelRequest(track("Mono.flac"));
    line("another's: " + scanning("Held.flac"));
    service.cancelRequest(track("Held.flac"));
    line("its own: " + scanning("Held.flac"));
    openGate();
    CHECK(until([] { return g_waiting == 0; }), "it ends");
    turn(0.2);
    closeGate();
    service.requestWaveform(track("Held.flac"), told("caller"));
    CHECK(until([] { return g_waiting == 1; }), "the decoder waits");
    service.cancelAllRequests();
    line("all: " + scanning("Held.flac"));
    openGate();
    CHECK(until([] { return g_waiting == 0; }), "it ends");
    turn(0.2);
    CHECK(g_heard == before, "nobody hears of it");
    lineConsole();

    line("# fine detail");
    const ListenerId detail = service.addDetailListener([](const metadb_handle_ptr &t, std::shared_ptr<const WaveformDetail> d) {
        g_details_heard++;
        line("  detail of " + nameOf(t) + ": " + std::to_string(d->blockCount()) + " blocks, sums" + sums(d->blockMin) + "," + sums(d->blockMax));
    });
    service.requestDetail(track("Mono.flac"));
    turn(0.1);
    line("off by default: heard " + std::to_string(g_details_heard));
    setting("zoom_detail", 1);
    setting("zoom_enabled", 0);
    line(std::string("without zoom ") + (WaveformService::detailEnabled() ? "on" : "off"));
    setting("zoom_enabled", 1);
    line(std::string("with it ") + (WaveformService::detailEnabled() ? "on" : "off"));
    setting("cache_size_mb", 64);
    service.requestDetail(nullptr);
    const auto askDetail = [&](const char *name) {
        line(std::string("ask for detail of ") + name);
        const int heard = g_details_heard;
        service.requestDetail(track(name));
        CHECK(until([&] { return g_details_heard > heard; }), name);
    };
    askDetail("Mono.flac");
    CHECK(until([] { return g_limits == 2; }), "the limit after the first");
    lineConsole();
    askDetail("Mono.flac");
    setting("cache_size_mb", 0);
    ask("one with its detail", track("Held.flac"), nullptr,
        [] { std::lock_guard<std::mutex> lock(g_cacheMutex); return g_details.count("Held.flac") == 1; });
    setting("cache_size_mb", 64);
    ask("a long one with its detail", track("Long.flac", 1), nullptr, [] { return g_limits == 3; });
    line("while another is decoded");
    closeGate();
    service.requestWaveform(track("HeldToo.flac", 1), nullptr);
    CHECK(until([] { return g_waiting == 1; }), "the decoder waits");
    const int heardBefore = g_details_heard;
    service.requestDetail(track("Short.flac"));
    turn(0.2);
    line("heard " + std::to_string(g_details_heard - heardBefore));
    service.cancelAllRequests();
    openGate();
    CHECK(until([] { return g_waiting == 0; }), "it ends");
    turn(0.1);
    lineConsole();
    service.removeDetailListener(detail);
    setting("zoom_detail", 0);

    line("# listeners");
    const ListenerId second = service.addListener([](const metadb_handle_ptr &, const WaveformData *) { line("  second hears"); });
    // One that goes while it is told: the others still hear of it
    ListenerId once = 0;
    once = service.addListener([&](const metadb_handle_ptr &, const WaveformData *) {
        line("  once hears");
        getWaveformService().removeListener(once);
    });
    ask("a cached one", track("Mono.flac"));
    ask("and again", track("Mono.flac"));
    service.removeListener(second);
    service.removeListener(InvalidListenerId);
    ask("without the second", track("Mono.flac"));
    service.removeAllListeners();
    before = g_heard;
    service.requestWaveform(track("Mono.flac"), told("caller"));
    CHECK(g_heard == before, "none left");

    line("# the cache's own");
    setting("cache_retention_days", 0);
    service.pruneCache();
    CHECK(until([] { return g_limits == 4; }), "cleaned in the background");
    lineConsole();
    service.clearCache();
    const auto missing = service.removeMissingFiles();
    const auto stats = service.getCacheStats();
    char text[160];
    snprintf(text, sizeof text, "removed %zu, %zu bytes; %zu entries, %zu bytes, %zu with detail, %.1f days", missing.entriesRemoved,
             missing.bytesRemoved, stats.entryCount, stats.totalSizeBytes, stats.detailCount, stats.oldestAccessDays);
    line(text);
    line(std::string("asked directly: ") + (service.getCachedWaveform(track("Mono.flac")) ? "there" : "none"));

    line("# quitting");
    service.shutdown();
    service.shutdown();
    g_cacheOpens = false;
    service.initialize();
    CHECK(until([] { return g_limits == 5; }), "cleaned in the background");
    service.shutdown();
    lineConsole();
}

// What the GPU designs need to know
void featuresScenario() {
    WaveformService &service = getWaveformService();
    g_cacheOpens = true;
    setting("cache_retention_days", 0);
    setting("cache_size_mb", 0);
    setting("zoom_detail", 0);
    service.initialize();
    turn(0.1);
    { std::lock_guard<std::mutex> lock(g_logMutex); g_background.clear(); }
    g_log.clear();
    { std::lock_guard<std::mutex> lock(g_cacheMutex); g_waveforms.clear(); g_details.clear(); }
    static int heard;
    static Features held;
    listen("first");
    const ListenerId id = service.addFeaturesListener([](const metadb_handle_ptr &t, Features f) {
        heard++;
        held = f;
        line("  features of " + nameOf(t) + ": " + describe(f));
    });
    const auto askFeatures = [&](const char *what, const metadb_handle_ptr &t, bool stores = false) {
        line(std::string("ask for features of ") + what);
        const int before = heard, stored = g_featuresStored;
        service.requestFeatures(t);
        service.requestFeatures(t);
        CHECK(until([&] { return heard > before && (!stores || g_featuresStored > stored); }), what);
        turn(0.05);
        lineConsole();
    };

    line("# not wanted");
    service.requestFeatures(track("Short.flac"));
    ask("a short one", track("Short.flac"));
    line("# wanted");
    WaveformService::featuresWanted(true);
    service.requestFeatures(nullptr);
    askFeatures("the short one", track("Short.flac"), true);
    askFeatures("it again, while it is held", track("Short.flac"));
    held.reset();
    askFeatures("it again, from the cache", track("Short.flac"));
    askFeatures("a long one", track("Long.flac"), true);
    askFeatures("a mono one", track("Mono.flac"), true);
    askFeatures("six channels", track("Surround.flac"), true);
    askFeatures("one that can't seek", track("Stream.flac"), true);
    askFeatures("a damaged one", track("Broken.flac"));
    askFeatures("one without info", track("NoInfo.flac"));

    line("# with the waveform");
    const auto askStored = [&](const char *what, const metadb_handle_ptr &t, auto more) {
        const int stored = g_featuresStored;
        ask(what, t, nullptr, [&] { return g_featuresStored > stored && more(); });
    };
    const auto nothingMore = [] { return true; };
    askStored("one", track("Short.flac", 1), nothingMore);
    askStored("a long one", track("Long.flac", 1), nothingMore);
    ask("a damaged one", track("Broken.flac"));
    setting("zoom_detail", 1);
    askStored("one with its detail", track("Mono.flac", 1),
              [] { std::lock_guard<std::mutex> lock(g_cacheMutex); return g_details.contains("Mono.flac:1"); });
    setting("zoom_detail", 0);
    line("the cache is busy");
    g_cacheBusy = true;
    askStored("one", track("Short.flac", 2), nothingMore);
    g_cacheBusy = false;

    line("# while one is decoded");
    const auto hold = [&](int waiting) { CHECK(until([&] { return g_waiting == waiting; }), "the decoder waits"); };
    const auto release = [&](int stores) {
        const int stored = g_featuresStored;
        openGate();
        CHECK(until([&] { return g_waiting == 0 && g_featuresStored >= stored + stores; }), "it ends");
        turn(0.3);
        lineConsole();
    };
    closeGate();
    service.requestWaveform(track("Held.flac"), nullptr);
    hold(1);
    service.requestFeatures(track("Held.flac"));
    turn(0.1);
    line("the same track's come with its waveform");
    release(1);
    WaveformService::featuresWanted(false);
    closeGate();
    service.requestWaveform(track("Held.flac", 1), nullptr);
    hold(1);
    WaveformService::featuresWanted(true);
    service.requestFeatures(track("Held.flac", 1));
    turn(0.1);
    line("its scan began without them");
    release(1);
    closeGate();
    service.requestFeatures(track("Held.flac", 2));
    hold(1);
    line("another track is asked for");
    service.requestFeatures(track("HeldToo.flac", 2));
    hold(2);
    release(1);
    closeGate();
    service.requestFeatures(track("Held.flac", 3));
    hold(1);
    line("a waveform takes over");
    service.requestWaveform(track("HeldToo.flac", 3), nullptr);
    hold(2);
    release(1);
    const auto dropped = [&](const char *what, t_uint32 subsong, auto how) {
        closeGate();
        const int before = heard;
        service.requestFeatures(track("Held.flac", subsong));
        hold(1);
        line(what);
        how(track("Held.flac", subsong));
        release(0);
        CHECK(heard == before, "nobody hears of it");
    };
    dropped("cancelled", 4, [&](const metadb_handle_ptr &t) { service.cancelRequest(t); });
    dropped("all cancelled", 5, [&](const metadb_handle_ptr &) { service.cancelAllRequests(); });
    dropped("not wanted any more", 6, [&](const metadb_handle_ptr &) { WaveformService::featuresWanted(false); });
    WaveformService::featuresWanted(true);
    service.removeFeaturesListener(id);
    dropped("nobody listens, and it quits", 7, [&](const metadb_handle_ptr &) { service.shutdown(); });
    held.reset();
}

// A waveform stored between the two looks at the cache is told with the lock
// of the pending track held: whoever asks about a scan meanwhile waits, and
// a listener that asked from inside would for ever.
void toldUnderTheLock() {
    TEST_CASE("found at the second look");
    WaveformService &service = getWaveformService();
    service.initialize();
    { std::lock_guard<std::mutex> lock(g_cacheMutex); g_waveforms["Late.flac"] = WaveformData(); }
    g_missesLeft = 1;
    std::future<bool> scanning;
    bool waited = false;
    service.requestWaveform(track("Late.flac"), [&](const metadb_handle_ptr &, const WaveformData &) {
        scanning = std::async(std::launch::async, [&] { return service.isScanning(track("Late.flac")); });
        waited = scanning.wait_for(std::chrono::milliseconds(100)) == std::future_status::timeout;
    });
    CHECK(waited, "asking waits for the listener");
    CHECK(scanning.valid() && !scanning.get(), "nothing is scanned");
}

}  // namespace

int main() {
    @autoreleasepool {
        fakehost::services = {
            { input_manager_v2::class_guid, &g_inputs },
            { input_manager::class_guid, &g_inputs },
            { metadb::class_guid, &g_metadb },
            { metadb_io::class_guid, &g_metadbIo },
            { fb2k::cpuThreadPool::class_guid, &g_threads },
            { filesystem::class_guid, &g_files },
        };
        fakehost::start();
        TEST_CASE("scenario");
        scenario();
        referencelines::compare("service.txt", g_log);
        featuresScenario();
        referencelines::compare("features.txt", g_log, sameFeatures);
        toldUnderTheLock();
    }
    return testsupport::summarize("WaveformServiceReferenceTests");
}
