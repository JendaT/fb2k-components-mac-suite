#pragma once
#include "common/Codec.h"
#include <algorithm>
#include <cmath>
#include <cstdio>
#include <string>
#include <utility>
#include <vector>

// A foobar2000 that plays an invented signal, and what the tests of the window reader and of a playing panel do with it.
// Everything ends up as text, which is compared with the recorded one (fixtures/reader.txt, fixtures/session.txt).
JL_COMPONENT_BEGIN(spectrogram)

struct FakePlayback {
    bool playing = true, paused = false, hasTime = true;
    double time = 0;                 // of the stream
    double rate = 44100;
    unsigned channels = 2;
    double ahead = 1;                // seconds of audio there are past the time
    double behind = 2;               // and before it
    int frameError = 0;              // frames a chunk has more or fewer than asked for
    bool floats = false;             // samples as float instead of double
    bool noStreams = false;
    bool failNext = false;           // the next chunk asked for
    std::string trace;

    // Multiples of 1/1024, so that every platform computes the same mixes of them.
    static double sample(std::int64_t frame, unsigned channel) {
        return static_cast<double>((frame * (channel * 14 + 17) + channel * 5) % 2048 - 1024) / 1024;
    }
    void note(const std::string& text) { trace += " " + text; }
    void open() { note("stream"); }
    void release() { note("released"); }
    bool now(double& into) {
        if (playing && hasTime) into = time;
        return playing && hasTime;
    }
    bool failsOnce(double from, double length) {
        if (!std::exchange(failNext, false)) return false;
        char text[80];
        std::snprintf(text, sizeof text, "%.7g+%.7g!", from, length);
        note(text);
        return true;
    }
    bool chunk(double from, double length, std::vector<double>& into, std::size_t& frames) {
        char text[80];
        const bool there = playing && from + length <= time + ahead && from >= time - behind;
        std::snprintf(text, sizeof text, "%.7g+%.7g%s", from, length, there ? "" : "?");
        note(text);
        if (!there) return false;
        const auto first = std::llround(from * rate);
        frames = static_cast<std::size_t>(std::max<std::int64_t>(0, std::llround(length * rate) + frameError));
        into.clear();
        for (std::size_t i = 0; i < frames; ++i)
            for (unsigned c = 0; c < channels; ++c) into.push_back(sample(first + static_cast<std::int64_t>(i), c));
        return true;
    }
};

// Reader: read(time, count, channel, out), sampleRate(), suspend().
template <class Reader> std::string readerScript(Reader& reader, FakePlayback& p) {
    std::string out;
    std::vector<float> samples;
    const auto read = [&](double time, int count, int channel) {
        p.trace.clear();
        samples.assign(3, 7.0f);
        const bool ok = reader.read(time, count, channel, samples);
        Fnv1a64 hash;
        double sum = 0;
        for (const float s : samples) { hash.add(static_cast<std::uint64_t>(static_cast<std::int64_t>(s * 2048))); sum += s; }
        char text[160];
        std::snprintf(text, sizeof text, "read %.7g %d %d: %d, %zu samples %016llx sum %.7g, rate %.7g;", time, count, channel, ok,
            ok ? samples.size() : 0, ok ? static_cast<unsigned long long>(hash.state) : 0ull, ok ? sum : 0, reader.sampleRate());
        out += text + p.trace + "\n";
    };
    p.time = 10;
    for (const unsigned channels : {1u, 2u, 6u}) {
        p.channels = channels;
        for (const int channel : {0, 1, 2, 3, 4, -1}) read(9.95, 4096, channel);
    }
    p.channels = 0;
    read(9.95, 1024, 0);
    p.channels = 2;
    for (const int count : {1, 0, -5, 65536}) read(9.5, count, 0);
    for (const int error : {-1, 1, -100, -1024}) {   // short and long chunks end where the window ends
        p.frameError = error;
        read(9.95, 1024, 1);
    }
    p.frameError = 0;
    p.time = 0.01;                                   // the start of a track: before it there is silence
    for (const double t : {-1.0, 0.0, 0.001, 0.04}) read(t, 4096, 1);
    p.time = 10;
    p.rate = 96000;                                  // refused once, then right
    read(9.95, 4096, 0);
    read(9.95, 8192, 0);
    p.rate = 0;
    read(9.95, 4096, 0);
    p.rate = 44100;
    read(9.95, 4096, 0);

    p.ahead = 0;                                     // no audio past the position
    p.time = 0.02;
    read(0.01, 4096, 0);                             // the first window doesn't decide it
    p.time = 10;
    read(9.99, 4096, 0);
    p.ahead = 1;
    read(9.9, 4096, 0);                              // now for good
    reader.suspend();
    read(9.9, 4096, 0);                              // until there is a new stream
    p.playing = false;
    read(9.9, 4096, 0);
    p.playing = true;
    return out;
}

// One failed call past the first window, and what is read after it.
template <class Reader> std::string failureScript(Reader& reader, FakePlayback& p) {
    std::string out;
    std::vector<float> samples;
    p.time = 10;
    for (const bool fails : {false, true, false, false}) {
        p.trace.clear();
        p.failNext = fails;
        out += reader.read(9, 1024, 0, samples) ? "read:" : "refused:";
        out += p.trace + "\n";
    }
    return out;
}
// Refused without another try, and the windows stay centred: 9 less half of 1024 samples at 44100 Hz.
inline constexpr const char* kAfterFailure = "read: stream 8.98839+0.02321995\nrefused: 8.98839+0.02321995!\n"
                                             "read: 8.98839+0.02321995\nread: 8.98839+0.02321995\n";

// Panel: tick(host), leave(), enter(), hide(), freeze(), scrollSpeed(pt/s), fftSize(n), channel(n), picture(rows, columns per point),
// and std::string took(): what the picture was told since the last call.
template <class Panel> std::string sessionScript(Panel& panel, FakePlayback& p) {
    std::string out;
    double host = 1000;
    const auto say = [&](const char* what) { out += std::string("-- ") + what + "\n"; };
    const auto run = [&](int ticks, double streamStep = 1.0 / 60) {
        for (int i = 0; i < ticks; ++i) {
            // The stream's time goes in steps, as foobar2000's does.
            host += 1.0 / 60 + (i % 3 - 1) * 0.0004;
            if (p.playing && !p.paused) p.time += streamStep + (i % 4 == 0 ? 0.003 : -0.001);
            panel.tick(host);
            out += panel.took() + ";" + p.trace + "\n";
            p.trace.clear();
        }
    };
    say("start");             panel.enter(); run(24);
    say("paused");            p.paused = true; run(3); p.paused = false; run(6);
    say("stopped");           p.playing = false; run(3); p.playing = true; p.time = 0; run(6);
    say("seek");              p.time += 30; run(8); p.time -= 12; run(8);
    say("no time");           p.hasTime = false; run(4); p.hasTime = true; run(4);
    say("another rate");      p.rate = 192000; run(8); p.rate = 44100; run(8);
    say("audio late");        p.ahead = 0.04; run(8); p.ahead = -0.2; run(36); p.ahead = 1; run(8);
    say("new stream");        panel.leave(); run(2); panel.enter(); run(8);
    say("hidden");            panel.hide(); run(6);
    say("frozen");            panel.freeze(); run(3); panel.freeze(); run(6);
    say("no room");           panel.picture(0, 2); run(3); panel.picture(300, 2); run(8);
    say("scroll speed");      panel.scrollSpeed(5); run(12); panel.scrollSpeed(9999); run(6); panel.scrollSpeed(60); run(6);
    say("window and channel"); panel.fftSize(16384); run(4); panel.channel(3); run(4);
    return out;
}

JL_COMPONENT_END
