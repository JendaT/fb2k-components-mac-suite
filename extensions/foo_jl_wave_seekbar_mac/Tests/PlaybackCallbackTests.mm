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
#import "../src/UI/WaveformSeekbarController.h"
#import "../src/Core/SdkNames.h"

#include <future>
#include <memory>

namespace {
std::vector<std::string> g_heard;
std::string g_now;                      // what happened outside the seekbars
void (^g_during)(void) = nil;           // run inside the next event
}  // namespace

#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wincomplete-implementation"
#pragma clang diagnostic ignored "-Wprotocol"
@implementation WaveformSeekbarController
- (void)heard:(NSString *)what {
    g_heard.push_back(std::string(self.title.UTF8String ?: "") + " " + what.UTF8String);
    if (g_during) {
        void (^during)(void) = g_during;
        g_during = nil;
        during();
    }
}
- (void)handleNewTrack:(metadb_handle_ptr)track duration:(double)duration bpm:(double)bpm {
    [self heard:[NSString stringWithFormat:@"track %s %.1f s %.2f bpm", track.is_valid() ? track->get_path() : "none", duration, bpm]];
}
- (void)handlePlaybackStop { [self heard:@"stop"]; }
- (void)handleSeekToTime:(double)time { [self heard:[NSString stringWithFormat:@"seek %.2f", time]]; }
- (void)handlePlaybackPause:(BOOL)paused { [self heard:paused ? @"paused" : @"goes on"]; }
@end
#pragma clang diagnostic pop

void jl::wave_seekbar::afterStart() { g_now += "dependency;"; }

// The service says only what it is asked
namespace {
template <class T> T &unused() { alignas(T) static char room[sizeof(T)]; return *reinterpret_cast<T *>(room); }
}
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
#include "../src/Integration/PlaybackCallback.mm"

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

    WaveformSeekbarController *one = [[WaveformSeekbarController alloc] init], *two = [[WaveformSeekbarController alloc] init];
    one.title = @"one";
    two.title = @"two";
    registerForPlayback(one);
    registerForPlayback(two);
    registerForPlayback(one);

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

    TEST_CASE("who hears");
    unregisterFromPlayback(one);
    events.on_playback_seek(1.0);
    CHECK(heard() == (Lines{ "two seek 1.00" }), "one that left");
    registerForPlayback(one);
    events.on_playback_seek(2.0);
    unregisterFromPlayback(two);
    CHECK(heard() == (Lines{ "one seek 2.00" }), "who is there at the turn, not at the event");
    @autoreleasepool {
        WaveformSeekbarController *gone = [[WaveformSeekbarController alloc] init];
        gone.title = @"gone";
        registerForPlayback(gone);
    }
    events.on_playback_seek(3.0);
    CHECK(heard() == (Lines{ "one seek 3.00" }), "one that died");

    // The list stays locked while the seekbars are told: another thread's
    // change waits. So would one from inside an event, for ever.
    auto joined = std::make_shared<std::future<void>>();
    __block bool waited = false;
    g_during = ^{
        *joined = std::async(std::launch::async, [&] { registerForPlayback(two); });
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
    g_now.clear();
    life.on_quit();
    CHECK(g_now == "loop off;service off;", "the DSP lets go first");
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
