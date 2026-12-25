#define _CRT_SECURE_NO_WARNINGS   // getenv in Recorded.h
//
//  WindowReaderTests.cpp
//
//  What a panel reads from the stream, and when, against the recorded text
//  (fixtures/reader.txt), with an invented playback.
//

#include "spectrogram/SpectrogramSettings.h"
#include "spectrogram/tests/FakeSource.h"
#include "spectrogram/tests/Recorded.h"

using namespace jl::spectrogram;

TEST(readsAreTheRecordedOnes) {
    FakePlayback playback;
    WindowReader reader(std::make_unique<FakeSource>(playback));
    checkRecorded(JL_FIXTURES "/reader.txt", readerScript(reader, playback));
}

// foobar2000's samples are double or float, by the system. These lose nothing as float.
TEST(floatSamplesGiveTheSame) {
    FakePlayback playback;
    playback.floats = true;
    WindowReader reader(std::make_unique<FakeSource>(playback));
    checkRecorded(JL_FIXTURES "/reader.txt", readerScript(reader, playback));
}

TEST(theDifferenceIsTakenBeforeItBecomesFloat) {
    struct Source final : AudioSource {
        const double samples[2] = {1.0 + 1e-12, 1.0};
        bool playing() override { return true; }
        bool open() override { return true; }
        void close() override {}
        unsigned streams() const override { return 1; }
        std::optional<double> now() override { return 5.0; }
        Got read(double, double, AudioBlock& into) override {
            into = {.samples = std::span<const double>(samples), .channels = 2, .frames = 1, .rate = 44100};
            return Got::Audio;
        }
    };
    WindowReader reader(std::make_unique<Source>());
    std::vector<float> out;
    CHECK(reader.read(5.0, 1, config::ChannelSide, out));
    CHECK_NEAR(out.at(0), 0.5e-12, 1e-15);
}

TEST(aFailedCallDoesntMoveTheWindows) {
    FakePlayback playback;
    WindowReader reader(std::make_unique<FakeSource>(playback));
    CHECK_EQ(failureScript(reader, playback), kAfterFailure);
}

TEST(withoutAStreamThereIsNoAudio) {
    FakePlayback playback;
    playback.time = 5;
    playback.noStreams = true;
    WindowReader reader(std::make_unique<FakeSource>(playback));
    std::vector<float> out;
    CHECK(!reader.read(5.0, 1024, 0, out));
    CHECK_EQ(playback.trace, "");
    playback.noStreams = false;            // asked again each time
    CHECK(reader.read(5.0, 1024, 0, out));
}
