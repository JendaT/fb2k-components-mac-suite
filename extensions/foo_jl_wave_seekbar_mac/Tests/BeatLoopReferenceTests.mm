//
//  BeatLoopReferenceTests.mm
//  foo_wave_seekbar_mac
//
//  The "Beat loop" DSP as foobar2000 runs it: blocks in, chunks out, seeks,
//  requests from two seekbars and the status they read, the output buffer
//  and the low-latency hint, line by line against Tests/fixtures/reference/
//  beatloop.txt as it was recorded. The clock moves only when the test says.
//
//  WAVESEEK_RECORD=1 build/tests/BeatLoopReferenceTests records anew.
//
// TEST_SDK: yes
// TEST_DEPS: ../../core/fb2k/SdkServices.cpp ../../shared/mac/MacClock.cpp ../../shared/mac/MacExecutor.mm
//

#include "FakeHost.h"
#include "FakeServices.h"
#include "ReferenceLines.h"
#include "TestSupport.h"

#import <Foundation/Foundation.h>
#include <chrono>
#include <cmath>
#include <thread>

#include "wave_seekbar/fb2k/BeatLoop.cpp"
#include "../src/Core/SdkNames.h"

using jl::wave_seekbar::dsp_beat_loop;

static jl::MonoTime g_now = std::chrono::hours(2);
static int g_clockReads = 0;
struct StandingClock final : jl::Clock {
    jl::WallTime wall() const override { return {}; }
    jl::MonoTime awake() const override { return {}; }      // would give an arm no age
    jl::MonoTime continuous() const override {
        g_clockReads++;
        return g_now;
    }
};

namespace {

std::string g_log;
size_t g_consoleRead = 0;

void line(const char *format, ...) __attribute__((format(printf, 1, 2)));
void line(const char *format, ...) {
    char text[600];
    va_list args;
    va_start(args, format);
    vsnprintf(text, sizeof text, format, args);
    va_end(args);
    g_log += std::string(text) + "\n";
    // What went to the console meanwhile
    for (; g_consoleRead < fakehost::consoleLines.lines.size(); ++g_consoleRead) {
        g_log += "  console: " + fakehost::consoleLines.lines[g_consoleRead] + "\n";
    }
}

void wait(double seconds) { g_now += std::chrono::nanoseconds(std::llround(seconds * 1e9)); }

// MARK: - foobar2000's side

int g_liveEdits = 0;
class LiveEdit : public service_base {
public:
    LiveEdit() { g_liveEdits++; }
    ~LiveEdit() { g_liveEdits--; }
};

class DspManager : public dsp_config_manager_v3 {
public:
    dsp_chain_config_impl chain;
    void get_core_settings(dsp_chain_config &out) override { out.copy(chain); }
    void set_core_settings(const dsp_chain_config &in) override { chain.copy(in); }
    size_t get_preset_count() override { return 0; }
    void get_preset_name(size_t, pfc::string_base &) override {}
    void get_preset_data(size_t, dsp_chain_config &) override {}
    void select_preset(size_t) override {}
    size_t get_selected_preset() override { return 0; }
    service_ptr acquire_live_edit_scope() override { return new service_impl_t<LiveEdit>(); }
    bool test_live_edit_scope() override { return g_liveEdits > 0; }
};
service_impl_single_t<DspManager> g_dsps;

class OutputManager : public output_manager_v2 {
public:
    outputCoreConfig_t config{};
    int changes = 0;
    output::ptr instantiateCoreDefault(double) override { return nullptr; }
    void getCoreConfig(void *out, size_t size) override { memcpy(out, &config, std::min(size, sizeof config)); }
    void setCoreConfig(const void *in, size_t size, bool) override {
        memcpy(&config, in, std::min(size, sizeof config));
        changes++;
    }
    void setCoreConfigDevice(const GUID &, const GUID &) override {}
    void listDevices(output_device_list_callback &) override {}
    void addCallback(output_config_change_callback *) override {}
    void removeCallback(output_config_change_callback *) override {}
};
service_impl_single_t<OutputManager> g_output;

double g_played = -1.0;     // below 0: not playing
int g_streams = 0;
class Stream : public visualisation_stream {
public:
    Stream() { g_streams++; }
    ~Stream() { g_streams--; }
    bool get_absolute_time(double &out) override { out = g_played; return g_played >= 0.0; }
    bool get_chunk_absolute(audio_chunk &, double, double) override { return false; }
    bool get_spectrum_absolute(audio_chunk &, double, unsigned) override { return false; }
    void make_fake_chunk_absolute(audio_chunk &, double, double) override {}
    void make_fake_spectrum_absolute(audio_chunk &, double, unsigned) override {}
};
class Visualisations : public visualisation_manager {
public:
    void create_stream(service_ptr_t<visualisation_stream> &out, unsigned) override { out = new service_impl_t<Stream>(); }
};
service_impl_single_t<Visualisations> g_visualisations;

// MARK: - The playback thread

constexpr unsigned kRate = 1000;
service_ptr_t<dsp_v2> g_dsp;
metadb_handle_ptr g_file;
int64_t g_frame = 0;        // the decoder's next one

void logStatus() {
    const beatloop::Status s = beatloop::status();
    line("  epoch %llu synced %d start %.3f pristine %d live %d looping %d rate %u loop %.3f-%.3f held %.3f-%.3f out %.3f "
         "ahead %.3f block %.4f taken %llu after %.1f arm %llu action %llu rejected %llu preroll %.1f latency %.3f",
         s.epoch, s.synced, s.startTime, s.pristine, s.live, s.looping, s.rate, s.loopStart, s.loopEnd, s.bufferedFrom,
         s.bufferedTo, s.outSeconds, s.ahead, s.blockSeconds, s.lastTakenId, s.lastTakenMs, s.boundArmId, s.lastActionId,
         s.rejectedId, s.prerollMs, g_dsp->get_latency());
    std::string timeline;
    for (const waveseek::LoopSegment &t : s.timeline) {
        char text[96];
        snprintf(text, sizeof text, " [%.3f: %.3f loop %.3f+%.3f]", t.first, t.from, t.loop, t.offset);
        timeline += text;
    }
    line("  timeline%s", timeline.c_str());
}

void logChunks(const dsp_chunk_list_impl &list, const char *what) {
    std::string text;
    for (size_t i = 0; i < list.get_count(); ++i) {
        const audio_chunk *c = list.get_item(i);
        double sum = 0.0;
        for (size_t k = 0; k < c->get_used_size(); ++k) sum += c->get_data()[k];
        char part[120];
        snprintf(part, sizeof part, " %zux%u@%u from %.2f to %.2f sum %.1f", (size_t)c->get_sample_count(), c->get_channel_count(),
                 c->get_sample_rate(), c->get_data()[0], c->get_data()[c->get_used_size() - 1], sum);
        text += part;
    }
    line("%s:%s", what, text.empty() ? " nothing out" : text.c_str());
}

// `count` blocks of `frames` frames; a sample is its frame's number, the
// second channel's half a frame later
void play(int count, unsigned frames = 100, unsigned rate = kRate) {
    for (int b = 0; b < count; ++b) {
        dsp_chunk_list_impl list;
        std::vector<audio_sample> samples(frames * 2);
        for (unsigned i = 0; i < frames; ++i) {
            samples[2 * i] = (audio_sample)(g_frame + i);
            samples[2 * i + 1] = (audio_sample)(g_frame + i) + 0.5;
        }
        list.add_item()->set_data(samples.data(), frames, 2, rate, audio_chunk::channel_config_stereo);
        g_frame += frames;
        g_dsp->run_v2(&list, g_file, 0, fb2k::noAbort);
        wait(0.01);
        logChunks(list, "block");
    }
    logStatus();
}

void seekTo(double seconds) {
    line("flush, decoder at %.3f", seconds);
    g_frame = std::llround(seconds * kRate);
    g_dsp->flush();
    logStatus();
}

void endPlayback() {
    dsp_chunk_list_impl list;
    g_dsp->run_v2(&list, g_file, dsp::END_OF_TRACK | dsp::FLUSH, fb2k::noAbort);
    logChunks(list, "end of playback");
    logStatus();
}

waveseek::LoopAction loopOf(double start, double end) {
    waveseek::LoopAction a;
    a.kind = waveseek::LoopAction::Loop;
    a.start = start;
    a.end = end;
    return a;
}
waveseek::LoopAction jumpTo(double to) {
    waveseek::LoopAction a;
    a.kind = waveseek::LoopAction::Jump;
    a.to = to;
    return a;
}

// MARK: - Scenarios

void testRequests() {
    line("# before any DSP: running %d", beatloop::running());
    const beatloop::Status none = beatloop::status();
    line("epoch %llu synced %d live %d", none.epoch, none.synced, none.live);
    g_dsp = new service_impl_t<dsp_beat_loop>();
    line("running %d, mark %d", beatloop::running(), g_dsp->need_track_change_mark());

    line("# not synced: passed through, a loop turned down; the measurement of another seek does nothing");
    g_file = fakehost::track("file:///Example/One.flac", 0, 1, 1);
    play(2);
    line("loop is %llu", beatloop::act(loopOf(0.05, 0.15)));
    play(1);
    beatloop::sync(beatloop::status().epoch + 100, 5.0);
    play(1);
    beatloop::sync(beatloop::status().epoch, 0.0);
    play(1);

    line("# a loop, moved, left again");
    line("loop is %llu", beatloop::act(loopOf(0.2, 0.4)));
    wait(0.25);
    play(6);
    waveseek::LoopAction move = loopOf(0.3, 0.5);
    move.kind = waveseek::LoopAction::Move;
    line("move is %llu", beatloop::act(move));
    line("and another %llu", beatloop::act(move));
    play(2);
    waveseek::LoopAction leave;
    leave.kind = waveseek::LoopAction::Exit;
    line("exit is %llu", beatloop::act(leave));
    play(6);

    line("# a seek of the view's own, with a loop after it; what was asked before it is dropped");
    line("dropped %llu", beatloop::act(jumpTo(0.1)));
    const waveseek::LoopAction then = loopOf(20.0, 20.2);
    line("arm is %llu", beatloop::armSeek(20.0, &then));
    wait(1.9);
    seekTo(20.0);
    play(5);
    line("# an arm nobody took in time, then the next seek without one");
    line("arm is %llu", beatloop::armSeek(30.0, nullptr));
    wait(2.1);
    seekTo(30.0);
    play(1);
    seekTo(31.0);
    play(1);
    line("# just in time");
    line("arm is %llu", beatloop::armSeek(40.0, nullptr));
    wait(2.0);
    seekTo(40.0);
    play(1);

    line("# a pre-roll: silent until its place");
    line("arm is %llu", beatloop::armSeek(50.0, nullptr, 50.35));
    seekTo(50.0);
    play(5);
    line("back is %llu", beatloop::act(jumpTo(50.1)));
    play(2);
    line("a start before the target is none: %llu", beatloop::armSeek(60.0, nullptr, 59.0));
    seekTo(60.0);
    play(2);

    line("# the next track, first live, then behind a loop");
    g_file = fakehost::track("file:///Example/Two.flac", 0, 1, 1);
    g_frame = 0;
    play(3);
    line("loop is %llu", beatloop::act(loopOf(0.1, 0.2)));
    play(2);
    g_file = fakehost::track("file:///Example/Three.flac", 0, 1, 1);
    g_frame = 0;
    play(2);
    line("# another rate, other blocks");
    play(2, 400, 2000);
    play(3, 37);
    endPlayback();
}

void testOwners() {
    const int one = 1, two = 2;
    line("# reserve and low latency of two seekbars");
    g_file = fakehost::track("file:///Example/Four.flac", 0, 1, 1);
    beatloop::armSeek(0.0, nullptr);
    seekTo(0.0);
    beatloop::setReserve(&one, 3.0, INFINITY);
    play(3, 500);
    beatloop::clearReserve(&two);
    line("another's clear leaves it");
    play(3, 500);
    beatloop::setReserve(&two, 1.0, 0.5);
    line("the other owns it");
    beatloop::clearReserve(&one);
    play(2, 500);
    beatloop::clearReserve(&two);
    line("cleared");
    play(2, 500);
    beatloop::setReserve(&one, 3.0, INFINITY);
    wait(1.1);
    line("lapsed");
    play(2, 500);

    line("live edits %d", g_liveEdits);
    beatloop::setLowLatency(&one, true);
    beatloop::setLowLatency(&two, true);
    line("both: live edits %d", g_liveEdits);
    play(3, 500);
    beatloop::setLowLatency(&one, false);
    line("one left: live edits %d", g_liveEdits);
    play(1, 500);
    beatloop::setLowLatency(&two, false);
    line("none: live edits %d", g_liveEdits);
    play(1, 500);
    beatloop::setLowLatency(&one, true);
    wait(1.1);
    line("on, then silent for longer than allowed");
    play(1, 500);
    line("still held: live edits %d", g_liveEdits);
    // The look twice a second, in real time
    CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.75, false);
    line("after the look: live edits %d", g_liveEdits);
    beatloop::setLowLatency(&one, true);
    CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.75, false);
    line("on and fresh, after the look: live edits %d", g_liveEdits);
}

// Runs the main thread until the next look at who still wants the hint, which
// reads the clock; false if none comes
bool nextLook() {
    const int before = g_clockReads;
    const auto limit = std::chrono::steady_clock::now() + std::chrono::seconds(10);
    while (g_clockReads == before && std::chrono::steady_clock::now() < limit) {
        CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.05, true);
    }
    return g_clockReads != before;
}

// Not in the recorded lines: the looks go on for as long as the hint is held,
// and the next hold starts them again
void testLooksRepeat() {
    TEST_CASE("low-latency hint");
    const int owner = 1;
    for (int round = 0; round < 2; ++round) {
        for (int renewed = 0; renewed < 2; ++renewed) {
            beatloop::setLowLatency(&owner, true);
            wait(0.6);
            CHECK(nextLook(), "a look while the seekbar renews it");
            CHECK(g_liveEdits == 1, "held while it's renewed");
        }
        // Silent from here, 0.6 s after the last renewal
        wait(0.3);
        CHECK(nextLook(), "a look after the last renewal");
        CHECK(g_liveEdits == 1, "held until it lapses");
        wait(0.3);
        CHECK(nextLook(), "a look after it lapsed");
        CHECK(g_liveEdits == 0, "a later look lets it go");
    }
}

void logBuffer(const char *what) {
    line("%s: %.4f s, %d changes, saved %lld, asked %d ms", what, g_output.config.m_buffer_length, g_output.changes,
         fakehost::store.getConfigInt("foo_wave_seekbar.mixer_saved_output_buffer_ms", 0), beatloop::outputBufferMs());
}

void testHostSettings() {
    line("# foobar2000's output buffer");
    g_output.config.m_buffer_length = 0.5;
    logBuffer("the user's own");
    beatloop::applyMixerBuffer(false, 100);
    logBuffer("mixer off");
    beatloop::applyMixerBuffer(true, 0);
    logBuffer("on, unchanged");
    beatloop::applyMixerBuffer(true, 100);
    logBuffer("on, 100");
    beatloop::applyMixerBuffer(true, 100);
    logBuffer("again");
    beatloop::applyMixerBuffer(true, 200);
    logBuffer("on, 200");
    beatloop::applyMixerBuffer(true, 0);
    logBuffer("on, unchanged after all");
    beatloop::applyMixerBuffer(true, 50);
    g_output.config.m_buffer_length = 0.5;      // the user put it back
    beatloop::applyMixerBuffer(false, 50);
    logBuffer("off, already the user's");
    g_output.config.m_buffer_length = 0.10049;
    beatloop::applyMixerBuffer(true, 100);
    logBuffer("on, as good as there");
    g_output.config.m_buffer_length = 0.3335;
    beatloop::applyMixerBuffer(true, 100);
    logBuffer("an odd one");
    beatloop::applyMixerBuffer(false, 100);
    logBuffer("comes back rounded");

    line("# the playback chain");
    dsp_preset_impl other;
    const GUID otherId = { 1, 2, 3, { 4, 5, 6, 7, 8, 9, 10, 11 } };
    other.set_owner(otherId);
    g_dsps.chain.add_item(other);
    auto chain = [&](const char *what) {
        std::string text;
        for (size_t i = 0; i < g_dsps.chain.get_count(); ++i) {
            text += " " + std::string(pfc::print_guid(g_dsps.chain.get_item(i).get_owner()).c_str()) + " size " +
                    std::to_string(g_dsps.chain.get_item(i).get_data_size());
        }
        line("%s:%s", what, text.c_str());
    };
    beatloop::setInChain(false);
    chain("not there");
    beatloop::setInChain(true);
    chain("first");
    beatloop::setInChain(true);
    chain("once");
    beatloop::setInChain(false);
    chain("removed");

    line("# seconds since the seek");
    line("%.3f, streams %d", beatloop::playedSinceSeek(), g_streams);
    g_played = 12.5;
    line("%.3f, streams %d", beatloop::playedSinceSeek(), g_streams);
    beatloop::releaseClock();
    line("streams %d", g_streams);
    line("%.3f, streams %d", beatloop::playedSinceSeek(), g_streams);

    line("# quitting");
    line("live edits %d", g_liveEdits);
    beatloop::shutdown();
    line("live edits %d, streams %d", g_liveEdits, g_streams);
    const int one = 1;
    beatloop::setLowLatency(&one, true);
    line("%.3f, live edits %d, streams %d", beatloop::playedSinceSeek(), g_liveEdits, g_streams);
    g_dsp.release();
    line("running %d", beatloop::running());
}

}  // namespace

// foobar2000 may still play while exit() runs. Registered before the desk's first use, so it runs after what exit() destroys
// of it; a destroyed mutex throws.
static void playOnAtExit() {
    std::thread([] {
        try {
            beatloop::status();
        } catch (const std::exception &e) {
            printf("FAIL the DSP's desk is gone at exit: %s\n", e.what());
            fflush(stdout);
            _Exit(1);
        }
    }).join();
}

int main() {
    atexit(playOnAtExit);
    @autoreleasepool {
        fakehost::services = {
            { dsp_config_manager::class_guid, &g_dsps },
            { output_manager::class_guid, &g_output },
            { visualisation_manager::class_guid, &g_visualisations },
        };
        fakehost::start();
        fakeservices::clock = std::make_shared<StandingClock>();
        testLooksRepeat();
        testRequests();
        testOwners();
        testHostSettings();

        referencelines::compare("beatloop.txt", g_log);
    }
    return testsupport::summarize("BeatLoopReferenceTests");
}
