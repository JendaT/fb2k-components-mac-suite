//
//  SpectrogramSourceTests.mm
//  foo_jl_spectrogram_mac
//
//  foobar2000's stream behind the window reader, with invented services: the
//  recorded reads (core/spectrogram/tests/fixtures/reader.txt), how the stream
//  is set up, and calls that throw.
//

// TEST_DEPS: ../../core/spectrogram/fb2k/SpectrogramSource.cpp

#include <SDK/foobar2000.h>
#include "spectrogram/fb2k/SpectrogramSource.h"
#include "spectrogram/tests/PlaybackScript.h"
#include "spectrogram/tests/Recorded.h"
#include <stdexcept>

using namespace jl::spectrogram;

namespace {
FakePlayback playback;
std::string setUp;
bool backlogThrows = false, timeThrows = false;

struct Stream final : visualisation_stream_v2 {
    bool get_absolute_time(double& time) override {
        if (timeThrows) throw std::runtime_error("time");
        return playback.now(time);
    }
    bool get_chunk_absolute(audio_chunk& chunk, double from, double length) override {
        if (playback.failsOnce(from, length)) throw std::runtime_error("chunk");
        std::vector<double> samples;
        std::size_t frames = 0;
        if (!playback.chunk(from, length, samples, frames)) return false;
        chunk.set_data(std::move(samples), frames, playback.channels, playback.rate);
        return true;
    }
    void request_backlog(double seconds) override {
        if (backlogThrows) throw std::runtime_error("backlog");
        setUp += " backlog " + std::to_string(seconds);
    }
    void set_channel_mode(unsigned mode) override { setUp += " mode " + std::to_string(mode); }
    void released() override { playback.release(); }
} stream;

struct Manager final : visualisation_manager {
    void create_stream(service_ptr_t<visualisation_stream_v2>& out, unsigned flags) override {
        if (playback.noStreams) throw std::runtime_error("stream");
        setUp += "flags " + std::to_string(flags);
        playback.open();
        out = &stream;
    }
} manager;

struct Control final : playback_control {
    bool is_playing() override { return playback.playing; }
    bool is_paused() override { return playback.paused; }
} control;

WindowReader start() {
    playback = {};
    playback.time = 10;
    setUp.clear();
    backlogThrows = timeThrows = false;
    visualisation_manager::current = &manager;
    playback_control::current = &control;
    return WindowReader(makeAudioSource());
}
}

TEST(readsAreTheRecordedOnes) {
    WindowReader reader = start();
    checkRecorded(__FILE__, "/../../../core/spectrogram/tests/fixtures/reader.txt", readerScript(reader, playback));
}

TEST(theStreamKeepsTwoSeconds) {
    WindowReader reader = start();
    CHECK(reader.source().open() && reader.source().open());
    CHECK_EQ(setUp, "flags 0 mode 0 backlog 2.000000");
    CHECK_EQ(reader.source().streams(), 1u);
    reader.suspend();
    reader.suspend();
    CHECK_EQ(playback.trace, " stream released");
    CHECK(reader.source().now() == 10.0);
    CHECK_EQ(reader.source().streams(), 2u);
}

TEST(aCallThatThrowsDoesntMoveTheWindows) {
    WindowReader reader = start();
    CHECK_EQ(failureScript(reader, playback), kAfterFailure);
}

TEST(withoutServicesThereIsNoAudio) {
    WindowReader reader = start();
    std::vector<float> samples;
    visualisation_manager::current = nullptr;
    CHECK(!reader.read(9, 1024, 0, samples) && !reader.source().now());
    visualisation_manager::current = &manager;
    playback.noStreams = true;
    CHECK(!reader.read(9, 1024, 0, samples) && !reader.source().now());
    playback.noStreams = false;
    backlogThrows = true;                  // this time; the stream it made is kept
    CHECK(!reader.read(9, 1024, 0, samples));
    CHECK(reader.read(9, 1024, 0, samples));
    timeThrows = true;
    CHECK(!reader.source().now());
    CHECK_EQ(reader.source().streams(), 1u);
}

TEST(playingOrNot) {
    WindowReader reader = start();
    CHECK(reader.source().playing());
    playback.paused = true;
    CHECK(!reader.source().playing());
    playback.paused = false;
    playback.playing = false;
    CHECK(!reader.source().playing());
}
