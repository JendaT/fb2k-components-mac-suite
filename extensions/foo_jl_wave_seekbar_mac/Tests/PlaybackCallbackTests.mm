//
//  PlaybackCallbackTests.mm
//  foo_wave_seekbar_mac
//
//  foobar2000's playback events on their way to the seekbars: what is said
//  at once and what on the main queue's next turn, in which order, to whom,
//  and the tempo read from the tags.
//
// TEST_SDK: yes
// TEST_DEPS: ../../core/fb2k/SdkServices.cpp ../../shared/mac/MacClock.cpp ../../shared/mac/MacExecutor.mm
//

#include "FakeHost.h"
#include "FakeServices.h"
#include "TestSupport.h"
#import "../src/Core/SdkNames.h"

#import <Foundation/Foundation.h>
#include <functional>
#include <future>
#include <memory>

namespace {
std::vector<std::string> g_heard;
std::string g_now;                      // what happened outside the seekbars
std::function<void()> g_during;         // run inside the next event
}  // namespace

void jl::wave_seekbar::afterStart() { g_now += "dependency;"; }

// The service says only what it is asked
namespace {
template <class T> T &unused() { alignas(T) static char room[sizeof(T)]; return *reinterpret_cast<T *>(room); }
}
jl::wave_seekbar::WaveformScanner::WaveformScanner() = default;
jl::wave_seekbar::WaveformScanner::~WaveformScanner() {}
WaveformService::WaveformService() : m_scanner(unused<jl::wave_seekbar::WaveformScanner>()), m_cache(unused<WaveformStore>()) {}
WaveformService::~WaveformService() {}
WaveformService &jl::wave_seekbar::getWaveformService() {
    static WaveformService service;
    return service;
}
void WaveformService::initialize() { g_now += "service on;"; }
void WaveformService::shutdown() { g_now += "service off;"; }
void WaveformService::cancelAllRequests() { g_now += "cancel;"; }
void jl::wave_seekbar::beatloop::shutdown() { g_now += "loop off;"; }

#include "wave_seekbar/fb2k/PlaybackEvents.cpp"

using jl::wave_seekbar::PlaybackEvents;
using jl::wave_seekbar::PlaybackListener;
using jl::wave_seekbar::waveform_init;
using jl::wave_seekbar::waveform_play_callback;

namespace {

class TaggedTrack : public fakehost::Track {
public:
    TaggedTrack(const char *path, std::vector<std::pair<const char *, const char *>> tags) : Track(path, 0, 1, 1), _tags(std::move(tags)) {}
    bool get_info_async(file_info &out) const override {
        out.set_length(61.5);
        for (const auto &[name, value] : _tags) out.meta_set(name, value);
        return true;
    }

private:
    std::vector<std::pair<const char *, const char *>> _tags;
};

// A seekbar: hears until it goes
class Seekbar {
public:
    explicit Seekbar(std::string name) : _name(std::move(name)) {}
    ~Seekbar() { leave(); }
    void join() { PlaybackEvents::instance().add(this, std::make_shared<Ears>(_name)); }
    void leave() { PlaybackEvents::instance().remove(this); }

private:
    struct Ears final : PlaybackListener {
        explicit Ears(std::string n) : name(std::move(n)) {}
        void heard(const char *format, auto... values) {
            char what[200];
            std::snprintf(what, sizeof what, format, values...);
            g_heard.push_back(name + " " + what);
            if (const auto during = std::exchange(g_during, nullptr)) during();
        }
        void onNewTrack(const metadb_handle_ptr &track, double duration, double bpm) override {
            heard("track %s %.1f s %.2f bpm", track.is_valid() ? track->get_path() : "none", duration, bpm);
        }
        void onStop(bool startingAnother) override { heard("%s", startingAnother ? "stop, another starts" : "stop"); }
        void onQuit() override { g_now += name + " quits;"; }
        void onSeek(double time) override { heard("seek %.2f", time); }
        void onPause(bool paused) override { heard("%s", paused ? "paused" : "goes on"); }
        const std::string name;
    };
    const std::string _name;
};

void turn() { CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.02, false); }

std::vector<std::string> heard() {
    turn();
    std::vector<std::string> out;
    out.swap(g_heard);
    return out;
}
using Lines = std::vector<std::string>;

void testTempo() {
    TEST_CASE("tempo");
    const auto tempo = [](std::vector<std::pair<const char *, const char *>> tags) {
        file_info_impl info;
        for (const auto &[name, value] : tags) info.meta_set(name, value);
        return extractBpmFromInfo(info);
    };
    CHECK(tempo({}) == 0.0, "no tag");
    CHECK(tempo({ { "BPM", "174" } }) == 174.0, "BPM");
    CHECK(tempo({ { "bpm", "87.5" } }) == 87.5, "in small letters");
    CHECK(tempo({ { "TBPM", "120.25 bpm" } }) == 120.25, "TBPM, with text after it");
    CHECK(tempo({ { "TEMPO", "99" } }) == 99.0, "TEMPO");
    CHECK(tempo({ { "TEMPO", "99" }, { "TBPM", "98" }, { "BPM", "97" } }) == 97.0, "BPM before the others");
    CHECK(tempo({ { "TEMPO", "99" }, { "TBPM", "98" } }) == 98.0, "TBPM before TEMPO");
    // An unreadable tag hides a good one after it
    CHECK(tempo({ { "BPM", "fast" }, { "TBPM", "98" } }) == 0.0, "the first tag counts");
}

void testEvents() {
    TEST_CASE("events");
    service_impl_single_t<waveform_play_callback> events;
    CHECK(events.get_flags() == (play_callback::flag_on_playback_new_track | play_callback::flag_on_playback_stop |
                                 play_callback::flag_on_playback_seek | play_callback::flag_on_playback_pause), "what it wants to hear");

    Seekbar one("one"), two("two");
    one.join();
    two.join();
    one.join();

    metadb_handle_ptr track = new service_impl_t<TaggedTrack>("file:///Example/One.flac", std::vector<std::pair<const char *, const char *>>{ { "TBPM", "128" } });
    events.on_playback_new_track(track);
    CHECK(g_heard.empty(), "nothing before the main queue's turn");
    CHECK(heard() == (Lines{ "one track file:///Example/One.flac 61.5 s 128.00 bpm", "two track file:///Example/One.flac 61.5 s 128.00 bpm" }),
          "a new track, each seekbar once");
    events.on_playback_new_track(fakehost::track("file:///Example/Two.flac", 0, 1, 1));
    CHECK(heard().front() == "one track file:///Example/Two.flac 0.0 s 0.00 bpm", "without info");
    events.on_playback_new_track(nullptr);
    CHECK(heard().front() == "one track none 0.0 s 0.00 bpm", "no track");

    events.on_playback_seek(12.25);
    events.on_playback_pause(true);
    events.on_playback_pause(false);
    events.on_playback_time(13.0);
    CHECK(g_now.empty(), "no scan cancelled so far");
    events.on_playback_stop(play_control::stop_reason_user);
    CHECK(g_now == "cancel;" && g_heard.empty(), "a stop cancels the scan at once, the seekbars hear of it later");
    CHECK(heard() == (Lines{ "one seek 12.25", "two seek 12.25", "one paused", "two paused", "one goes on", "two goes on", "one stop", "two stop" }),
          "in the order it happened");

    events.on_playback_stop(play_control::stop_reason_starting_another);
    CHECK(heard() == (Lines{ "one stop, another starts", "two stop, another starts" }), "the next track is being opened");
    events.on_playback_stop(play_control::stop_reason_eof);
    CHECK(heard() == (Lines{ "one stop", "two stop" }), "the last one ended");

    TEST_CASE("who hears");
    one.leave();
    events.on_playback_seek(1.0);
    CHECK(heard() == (Lines{ "two seek 1.00" }), "one that left");
    one.join();
    events.on_playback_seek(2.0);
    two.leave();
    CHECK(heard() == (Lines{ "one seek 2.00" }), "who is there at the turn, not at the event");
    {
        Seekbar gone("gone");
        gone.join();
    }
    events.on_playback_seek(3.0);
    CHECK(heard() == (Lines{ "one seek 3.00" }), "one that died");

    // The list stays locked while the seekbars are told: another thread's
    // change waits. So would one from inside an event, for ever.
    auto joined = std::make_shared<std::future<void>>();
    bool waited = false;
    g_during = [&] {
        *joined = std::async(std::launch::async, [&] { two.join(); });
        waited = joined->wait_for(std::chrono::milliseconds(100)) == std::future_status::timeout;
    };
    events.on_playback_seek(4.0);
    CHECK(heard() == (Lines{ "one seek 4.00" }), "told while another joins");
    CHECK(waited, "the joining one waits");
    joined->get();
    events.on_playback_seek(5.0);
    CHECK(heard() == (Lines{ "one seek 5.00", "two seek 5.00" }), "and is there afterwards");
}

void testLifetime() {
    TEST_CASE("start and quit");
    g_now.clear();
    service_impl_single_t<waveform_init> life;
    life.on_init();
    CHECK(g_now == "service on;dependency;", "start");
    CHECK(fakehost::consoleLines.lines == (Lines{ "[WaveSeek] Waveform Seekbar initialized" }), "says so");
    Seekbar one("one");
    one.join();
    g_now.clear();
    life.on_quit();
    CHECK(g_now == "loop off;one quits;service off;", "the DSP lets go first, then the seekbars, at once");
}

}  // namespace

int main() {
    @autoreleasepool {
        fakehost::start();
        testTempo();
        testEvents();
        testLifetime();
    }
    return testsupport::summarize("PlaybackCallbackTests");
}
