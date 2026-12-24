//
//  AnalyzerScenarios.h
//  foo_jl_spectrum_mac
//
//  Plays a made-up visualisation stream to a SpectrumAnalyzer and writes down
//  what it shows, as text: for each scenario a hash over every frame, and the
//  levels of a few frames. Include SpectrumAnalyzer.h first.
//

#pragma once

#include <algorithm>
#include <array>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <functional>
#include <limits>
#include <memory>
#include <stdexcept>
#include <string>
#include <vector>

namespace scenarios {

class Hash {
public:
    template <typename T> void add(T v) {
        unsigned char bytes[sizeof v];
        std::memcpy(bytes, &v, sizeof v);
        for (unsigned char b : bytes) { _h ^= b; _h *= 0x100000001b3ull; }
    }
    uint64_t value() const { return _h; }
private:
    uint64_t _h = 0xcbf29ce484222325ull;
};

// What the analyzer may ask of a stream. Samples depend only on their
// position and channel, so reads that overlap agree.
struct FakeStream {
    double rate = 44100.0;
    unsigned channels = 2;
    std::function<double(int64_t, unsigned)> signal;

    bool canOpen = true, openThrows = false;
    bool playing = true;             // there is a playback time
    bool nowThrows = false, readThrows = false, noSamples = false;
    double now = 0.0;                // seconds
    double first = 0.0, last = 1e9;  // the audio that can be read
    bool shortReads = false;         // cut a read at `last` instead of refusing it

    int opened = 0, logged = 0;
    Hash calls;                      // every request, in order
    std::vector<double> samples;     // of the last read
    size_t frames = 0;

    bool open() {
        if (openThrows) throw std::runtime_error("open");
        if (canOpen) ++opened;
        return canOpen;
    }
    void requestHistory(double seconds) { calls.add('h'); calls.add(seconds); }
    bool time(double& t) {
        if (nowThrows) throw std::runtime_error("time");
        t = now;
        return playing;
    }
    bool read(double from, double length) {
        calls.add('r'); calls.add(from); calls.add(length);
        if (readThrows) throw std::runtime_error("read");
        if (from < first || from > last) return false;
        if (from + length > last) {
            if (!shortReads) return false;
            length = last - from;
        }
        const int64_t start = std::llround(from * rate);
        frames = (size_t)std::llround(length * rate);
        samples.resize(frames * channels);
        for (size_t i = 0; i < frames; ++i) {
            for (unsigned c = 0; c < channels; ++c) samples[i * channels + c] = signal(start + (int64_t)i, c);
        }
        return true;
    }
};

inline double noiseAt(int64_t i, unsigned c) {
    uint64_t z = (uint64_t)i * 0x9E3779B97F4A7C15ull + (c + 1) * 0xD1B54A32D192ED03ull;
    z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9ull;
    z = (z ^ (z >> 27)) * 0x94D049BB133111EBull;
    z ^= z >> 31;
    return (double)(z >> 11) / 4503599627370496.0 - 1.0;
}

inline double sineAt(double hz, double rate, int64_t i, double phase = 0.0) {
    return std::sin(2.0 * 3.14159265358979323846 * hz * (double)i / rate + phase);
}

class Run {
public:
    using Settings = SpectrumAnalyzer::Settings;
    using Make = std::function<std::unique_ptr<SpectrumAnalyzer>(FakeStream&)>;

    Run(std::string& out, const std::string& name, const Make& make) : _out(out) {
        _out += "scenario " + name + "\n";
        tones();
        _analyzer = make(stream);
    }
    ~Run() {
        char line[160];
        std::snprintf(line, sizeof line, "hash %016llx %016llx opened %d logged %d\n",
                      (unsigned long long)_hash.value(), (unsigned long long)stream.calls.value(),
                      stream.opened, stream.logged);
        _out += line;
    }

    FakeStream stream;
    Settings settings;

    SpectrumAnalyzer& analyzer() { return *_analyzer; }
    void configure() { _analyzer->configure(settings); }

    // Three tones over quiet noise, the channels unlike enough for a side line.
    void tones() {
        stream.signal = [this](int64_t i, unsigned c) {
            const double r = stream.rate;
            return 0.4 * sineAt(110.0, r, i) + 0.25 * sineAt(1000.0, r, i, 0.7 * c) +
                   0.05 * sineAt(9700.0, r, i, 1.9 * c) + 0.001 * noiseAt(i, c);
        };
    }
    void noise(double level = 0.5) {
        stream.signal = [level](int64_t i, unsigned c) { return level * noiseAt(i, c); };
    }
    void silence() { stream.signal = [](int64_t, unsigned) { return 0.0; }; }

    // `ticks` display frames; playback time runs with them unless it stands still.
    void play(int ticks, double dt = 1.0 / 60.0, bool timeRuns = true) {
        for (int i = 0; i < ticks; ++i) {
            if (timeRuns) stream.now += dt;
            const bool live = _analyzer->tick(dt);
            ++_tick;
            _hash.add(live);
            _hash.add(_analyzer->isActive());
            _hash.add(_analyzer->sampleRate());
            for (const auto* layer : layers()) for (float v : *layer) _hash.add(v);
            _live = live;
        }
    }

    // Write down the levels as they are now.
    void show() {
        char line[96];
        std::snprintf(line, sizeof line, "tick %d live %d active %d rate %.17g bars %zu\n", _tick, (int)_live,
                      (int)_analyzer->isActive(), _analyzer->sampleRate(), _analyzer->bars().size());
        _out += line;
        const char* names[] = {"bars", "shadow", "peaks", "side"};
        for (size_t k = 0; k < 4; ++k) {
            const std::vector<float>& v = *layers()[k];
            if (v.empty()) continue;
            _out += names[k];
            constexpr size_t kShown = 24;
            const size_t n = std::min(v.size(), kShown);
            for (size_t i = 0; i < n; ++i) {
                std::snprintf(line, sizeof line, " %.9g", (double)v[n < 2 ? 0 : i * (v.size() - 1) / (n - 1)]);
                _out += line;
            }
            _out += '\n';
        }
    }
    void playAndShow(int ticks, double dt = 1.0 / 60.0, bool timeRuns = true) {
        play(ticks, dt, timeRuns);
        show();
    }

private:
    std::array<const std::vector<float>*, 4> layers() const {
        return {&_analyzer->bars(), &_analyzer->shadow(), &_analyzer->peaks(), &_analyzer->side()};
    }

    std::string& _out;
    std::unique_ptr<SpectrumAnalyzer> _analyzer;
    Hash _hash;
    int _tick = 0;
    bool _live = false;
};

// The settings a new panel starts with, at a fixed number of points.
inline void likePanel(SpectrumAnalyzer::Settings& s) {
    s.drawMode = 1;
    s.barCount = 400;
    s.fftSize = 2048;
    s.window = 1;
    s.minHz = 20;
    s.maxHz = 20000;
    s.smoothing = 82;
    s.smoothingMode = 1;
    s.rmsMs = 255;
    s.slopeDbPerOct = 1.0f;
    s.freqScale = 2;
    s.rangeDb = 90.0f;
    s.shadowFall = 0.0022f;
    s.peakFall = 0.0022f;
    s.peakHoldSec = 0.92f;
}

inline std::string runAll(const Run::Make& make) {
    std::string out;
    const auto num = [](double v) { char b[32]; std::snprintf(b, sizeof b, "%g", v); return std::string(b); };

    {   Run r(out, "untouched settings", make);
        r.stream.now = 1.0;
        r.playAndShow(1); r.playAndShow(30); r.playAndShow(60);
    }
    {   Run r(out, "panel settings", make);
        likePanel(r.settings); r.configure();
        r.stream.now = 1.0;
        r.playAndShow(1); r.playAndShow(30); r.playAndShow(90);
    }

    // The transform: each size with both windows.
    for (int size : {256, 512, 1024, 2048, 4096, 8192, 16384, 32768}) {
        for (int window : {0, 1}) {
            Run r(out, "fft " + num(size) + " window " + num(window), make);
            r.settings.fftSize = size;
            r.settings.window = window;
            r.settings.stereoMode = 1;
            r.settings.rangeDb = 120.0f;
            r.configure();
            r.stream.now = 2.0;
            r.playAndShow(6);
            r.noise();
            r.playAndShow(6);
        }
    }
    {   Run r(out, "frames longer than the usual history", make);
        r.settings.fftSize = 32768; r.settings.barCount = 24; r.configure();
        r.stream.now = 10.0; r.stream.rate = 8000.0; r.stream.last = 12.0;
        r.playAndShow(3);
        r.stream.rate = 22050.0;
        r.playAndShow(3);
    }
    {   Run r(out, "constant offset", make);
        r.settings.minHz = 10; r.settings.rangeDb = 120.0f; r.configure();
        r.stream.now = 1.0;
        r.stream.signal = [&](int64_t i, unsigned) { return 0.8 + 0.01 * sineAt(440.0, 44100.0, i); };
        r.playAndShow(20);
    }
    {   Run r(out, "silence, then a step up and down", make);
        r.stream.now = 1.0;
        r.silence();
        r.playAndShow(5);
        r.tones();
        r.playAndShow(3); r.playAndShow(40);
        r.silence();
        r.playAndShow(5); r.playAndShow(60); r.playAndShow(400);
    }
    {   Run r(out, "samples that are no audio", make);
        r.settings.stereoMode = 1; r.configure();
        r.stream.now = 1.0;
        r.stream.signal = [&](int64_t i, unsigned c) {
            if (i % 997 == 0) return std::numeric_limits<double>::quiet_NaN();
            if (i % 991 == 0) return std::numeric_limits<double>::infinity();
            if (i % 983 == 0) return c ? -1e9 : 1000.5;
            if (i % 977 == 0) return 999.0;
            return 0.2 * sineAt(500.0, 44100.0, i);
        };
        r.playAndShow(10);
        r.settings.analysis = 1; r.configure();
        r.playAndShow(10);
    }

    // Levels over time.
    for (int mode : {0, 1}) {
        for (int amount : {0, 40, 100}) {
            Run r(out, std::string(mode ? "rms " : "smoothing ") + num(amount), make);
            r.settings.smoothingMode = mode;
            r.settings.smoothing = amount;
            r.settings.rmsMs = amount * 5;
            r.settings.stereoMode = 1;
            r.settings.octaveFraction = mode ? 6 : 0;
            r.configure();
            r.stream.now = 1.0;
            r.playAndShow(4); r.playAndShow(20);
            r.silence();
            r.playAndShow(20);
            r.stream.playing = false;
            r.playAndShow(20); r.playAndShow(600);
            r.stream.playing = true;
            r.tones();
            r.playAndShow(3);
        }
    }
    for (double dt : {0.0, 0.001, 1.0 / 240.0, 1.0 / 144.0, 1.0 / 120.0, 1.0 / 30.0, 0.5}) {
        Run r(out, "frames of " + num(dt * 1000.0) + " ms", make);
        r.settings.peakHoldSec = 0.1f; r.settings.peakFall = 0.01f; r.configure();
        r.stream.now = 1.0;
        r.playAndShow(30, dt);
        r.silence();
        r.playAndShow(40, dt); r.playAndShow(80, dt);
    }
    for (double hold : {0.0, 0.4, 2.0, 9.0}) {
        Run r(out, "peak hold " + num(hold), make);
        r.settings.peakHoldSec = (float)hold; r.settings.peakFall = 0.004f; r.configure();
        r.stream.now = 1.0;
        r.noise();
        r.play(30);
        r.tones();
        r.playAndShow(30); r.playAndShow(100);
    }
    {   Run r(out, "no peak line", make);
        r.settings.peakHold = false; r.configure();
        r.stream.now = 1.0;
        r.playAndShow(10);
        r.settings.peakHold = true; r.configure();
        r.playAndShow(10);
        r.settings.peakHold = false; r.configure();
        r.playAndShow(1);
    }

    // Where the bars lie.
    for (int scale : {0, 1, 2}) {
        for (int bars : {4, 48, 2048}) {
            Run r(out, "scale " + num(scale) + " bars " + num(bars), make);
            r.settings.freqScale = scale; r.settings.barCount = bars; r.settings.smoothing = 0; r.configure();
            r.stream.now = 1.0;
            r.playAndShow(5);
        }
    }
    for (int fraction : {1, 3, 6, 12, 24}) {
        Run r(out, "octave fraction " + num(fraction), make);
        likePanel(r.settings);
        r.settings.octaveFraction = fraction; r.settings.smoothingMode = 0; r.settings.stereoMode = 1; r.configure();
        r.stream.now = 1.0;
        r.playAndShow(10);
        r.stream.playing = false;
        r.playAndShow(10);
    }
    {   Run r(out, "slope, top and range", make);
        r.settings.slopeDbPerOct = 6.0f; r.settings.topDb = -20.0f; r.settings.rangeDb = 60.0f; r.configure();
        r.stream.now = 1.0;
        r.playAndShow(10);
        r.settings.slopeDbPerOct = -3.0f; r.configure();
        r.playAndShow(10);
    }
    {   Run r(out, "settings out of range", make);
        Run::Settings& s = r.settings;
        s.analysis = 7; s.bandFraction = 5; s.barCount = 0; s.fftSize = 3000; s.window = 9; s.minHz = -5; s.maxHz = 3;
        s.smoothing = 900; s.smoothingMode = 4; s.rmsMs = -1; s.stereoMode = 3; s.freqScale = 8; s.shadowFall = 0.0f;
        s.peakFall = -1.0f; s.peakHoldSec = -3.0f; s.rangeDb = 0.0f;
        r.configure();
        r.stream.now = 1.0;
        r.playAndShow(10);
        s.barCount = 1000000; s.fftSize = 1; s.maxHz = 900000; s.smoothing = -4; s.rmsMs = 1000000; s.smoothingMode = 1;
        s.peakHoldSec = 100.0f; s.octaveFraction = -2;
        r.configure();
        r.playAndShow(10);
        s.fftSize = 1000000; s.analysis = 1; s.barCount = -7;
        r.configure();
        r.playAndShow(10);
    }

    // What the stream does, with both ways to measure.
    for (int analysis : {0, 1}) {
        const std::string how = analysis ? "bank: " : "fft: ";
        const auto start = [&](Run& r) {
            r.settings.analysis = analysis;
            r.settings.bandFraction = 3;
            r.settings.barCount = analysis ? 27 : 48;
            r.settings.smoothingMode = 1;
            r.settings.stereoMode = 1;
            r.configure();
        };
        {   Run r(out, how + "start of a track", make);
            start(r);
            r.stream.last = 0.0;
            r.playAndShow(1);
            r.stream.last = 1.0;
            r.playAndShow(1); r.playAndShow(1); r.playAndShow(30);
        }
        {   Run r(out, how + "no history, no audio ahead", make);
            start(r);
            r.stream.now = 5.0; r.stream.first = 5.0;
            for (int i = 0; i < 20; ++i) { r.stream.last = r.stream.now + 1.0 / 60.0; r.play(1); }
            r.show();
            r.stream.last = 1e9;
            r.playAndShow(20);
        }
        {   Run r(out, how + "short reads", make);
            start(r);
            r.stream.now = 1.0; r.stream.shortReads = true;
            for (int i = 0; i < 10; ++i) { r.stream.last = r.stream.now + 0.012; r.play(1); }
            r.show();
            r.stream.last = 1e9;
            r.playAndShow(5);
            for (int i = 0; i < 5; ++i) { r.stream.last = r.stream.now + 0.012; r.play(1); }
            r.show();
        }
        {   Run r(out, how + "seeks", make);
            start(r);
            r.stream.now = 60.0;
            r.play(20);
            r.stream.now = 20.0;
            r.playAndShow(1); r.playAndShow(5);
            r.stream.now = 0.0; r.stream.first = 0.0;
            r.playAndShow(1); r.playAndShow(5);
            r.stream.now = 90.0; r.stream.first = 90.0;
            r.playAndShow(1); r.playAndShow(12);
            r.stream.now -= 0.005;
            r.playAndShow(1, 0.0); r.playAndShow(5);
        }
        {   Run r(out, how + "pause and stop", make);
            start(r);
            r.stream.now = 1.0;
            r.playAndShow(20);
            r.playAndShow(30, 1.0 / 60.0, false);
            r.playAndShow(5);
            r.stream.playing = false;
            r.playAndShow(3); r.playAndShow(500);
            r.stream.playing = true; r.stream.now = 0.0;
            r.playAndShow(8);
        }
        {   Run r(out, how + "stalls", make);
            start(r);
            r.stream.now = 1.0;
            r.play(20);
            for (double gap : {0.05, 0.09, 0.11, 2.0}) { r.stream.now += gap; r.playAndShow(1); r.play(4); }
        }
        {   Run r(out, how + "another rate and other channels", make);
            start(r);
            r.stream.now = 2.0;
            r.play(10);
            for (double rate : {96000.0, 32000.0, 8000.0, 192000.0, 44100.0}) {
                r.stream.rate = rate;
                r.playAndShow(6);
            }
            for (unsigned channels : {1u, 6u, 2u}) { r.stream.channels = channels; r.playAndShow(6); }
            r.stream.channels = 0;
            r.playAndShow(3);
            r.stream.channels = 2; r.stream.rate = 0.0;
            r.playAndShow(3);
        }
        {   Run r(out, how + "a stream that fails", make);
            r.stream.openThrows = true;
            start(r);
            r.stream.now = 1.0;
            r.play(3);
            r.stream.openThrows = false; r.stream.canOpen = false;
            r.playAndShow(3);
            r.stream.canOpen = true;
            r.playAndShow(10);
            r.stream.nowThrows = true;
            r.playAndShow(3);
            r.stream.nowThrows = false;
            r.playAndShow(3);
            r.stream.readThrows = true;
            r.playAndShow(3);
            r.stream.readThrows = false; r.stream.noSamples = true;
            r.playAndShow(3);
            r.stream.noSamples = false;
            r.playAndShow(3);
        }
        {   Run r(out, how + "reset and suspend", make);
            start(r);
            r.analyzer().ensureStream();
            r.analyzer().ensureStream();
            r.stream.now = 1.0;
            r.playAndShow(20);
            r.analyzer().reset();
            r.show();
            r.playAndShow(3);
            r.analyzer().suspend();
            r.show();
            r.playAndShow(3);
        }
    }

    // The filter bank's bands.
    for (int fraction : {1, 3, 6, 12}) {
        for (int curve : {0, 1}) {
            Run r(out, "bank 1/" + num(fraction) + (curve ? " curve" : " bars"), make);
            const int bars[] = {10, 31, 60, 120};
            r.settings.analysis = 1; r.settings.bandFraction = fraction; r.settings.drawMode = curve;
            r.settings.minHz = 20; r.settings.maxHz = 20000;
            r.settings.barCount = curve ? 300 : bars[fraction == 1 ? 0 : fraction == 3 ? 1 : fraction == 6 ? 2 : 3];
            r.settings.slopeDbPerOct = curve ? 1.5f : 0.0f;
            r.settings.freqScale = curve ? 2 : 0;
            r.settings.octaveFraction = 6;   // has no effect on bands
            r.configure();
            r.stream.now = 1.0;
            r.playAndShow(1); r.playAndShow(30);
            r.noise();
            r.playAndShow(30);
            r.stream.rate = 32000.0;
            r.playAndShow(10);
        }
    }
    for (int scale : {0, 1}) {
        Run r(out, "bank curve scale " + num(scale), make);
        r.settings.analysis = 1; r.settings.drawMode = 1; r.settings.barCount = 200; r.settings.freqScale = scale;
        r.configure();
        r.stream.now = 1.0;
        r.playAndShow(30);
    }
    {   Run r(out, "bank with one band", make);
        r.settings.analysis = 1; r.settings.bandFraction = 1; r.settings.barCount = 1;
        r.settings.minHz = 1100; r.settings.maxHz = 1200; r.configure();
        r.stream.now = 1.0;
        r.playAndShow(20);
        r.settings.drawMode = 1; r.settings.barCount = 30; r.configure();
        r.playAndShow(5);
    }

    {   Run r(out, "settings changed while it plays", make);
        r.settings.stereoMode = 1; r.settings.smoothingMode = 1; r.configure();
        r.stream.now = 1.0;
        r.play(20);
        const std::function<void(Run::Settings&)> changes[] = {
            [](auto& s) { s.barCount = 100; },       [](auto& s) { s.barCount = 30; },
            [](auto& s) { s.fftSize = 8192; },       [](auto& s) { s.window = 1; },
            [](auto& s) { s.stereoMode = 0; },       [](auto& s) { s.stereoMode = 1; },
            [](auto& s) { s.smoothingMode = 0; },    [](auto& s) { s.smoothingMode = 1; },
            [](auto& s) { s.analysis = 1; },         [](auto& s) { s.barCount = 26; },
            [](auto& s) { s.bandFraction = 12; },    [](auto& s) { s.minHz = 200; },
            [](auto& s) { s.stereoMode = 0; },       [](auto& s) { s.drawMode = 1; },
            [](auto& s) { s.analysis = 0; },         [](auto& s) { s.maxHz = 5000; },
        };
        for (const auto& change : changes) {
            change(r.settings);
            r.configure();
            r.playAndShow(1);
            r.play(6);
        }
    }
    return out;
}

} // namespace scenarios
