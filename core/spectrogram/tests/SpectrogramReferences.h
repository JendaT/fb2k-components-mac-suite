#pragma once

//
// The recorded columns (fixtures/columns.txt): which cases there are, what
// they listen to, and the file's format. One line per case, its name and
// then eight hex digits, the bits of a float, for each row.
//

#include "spectrogram/SpectrogramEngine.h"
#include <bit>
#include <cmath>
#include <cstddef>
#include <cstdint>
#include <fstream>
#include <map>
#include <numbers>
#include <string>
#include <vector>

namespace references {

using jl::spectrogram::SpectrogramEngine;

enum class Signal { Mix, Noise, Click, Sweep, Silence };

struct Case {
    std::string name;
    SpectrogramEngine::Settings settings;
    double sampleRate = 44100.0;
    int    rows = 160;
    Signal signal = Signal::Mix;
};

// The same numbers with every library: the generator is spelled out.
class Noise {
public:
    double next() {   // -1..1
        state_ = state_ * 6364136223846793005ull + 1442695040888963407ull;
        return static_cast<double>(state_ >> 40) / 8388608.0 - 1.0;
    }
private:
    std::uint64_t state_ = 20260113;
};

inline std::vector<float> samplesOf(const Case& c, int count) {
    std::vector<float> x(static_cast<std::size_t>(count));
    Noise noise;
    const double w = 2.0 * std::numbers::pi / c.sampleRate;
    const double middle = count / 2;
    for (int n = 0; n < count; ++n) {
        double v = 0.0;
        switch (c.signal) {
            case Signal::Mix:
                v = 0.4 * std::sin(w * 55.0 * n) + 0.2 * std::sin(w * 440.5 * n) + 0.1 * std::sin(w * 3000.0 * n)
                  + 0.05 * std::sin(w * 9876.5 * n) + 0.002 * noise.next();
                break;
            case Signal::Noise:
                v = 0.5 * noise.next();
                break;
            case Signal::Click:
                v = n == count / 2 + 37 ? 1.0 : 0.0;
                break;
            case Signal::Sweep: {   // passes 1 kHz in the middle, 8 octaves per second
                const double octaves = 8.0 * (n - middle) / c.sampleRate;
                v = 0.8 * std::sin(2.0 * std::numbers::pi * 1000.0 * std::exp2(octaves) / (8.0 * std::numbers::ln2));
                break;
            }
            case Signal::Silence:
                break;
        }
        x[static_cast<std::size_t>(n)] = static_cast<float>(v);
    }
    return x;
}

inline std::vector<Case> cases() {
    std::vector<Case> all;
    const char* const modes[] = {"standard", "multi", "reassigned"};
    const char* const scales[] = {"log", "mel", "linear"};
    for (int mode = 0; mode < 3; ++mode) {
        Case base;
        base.settings.mode = mode;
        const std::string m = modes[mode];
        auto add = [&](const std::string& name, auto change) {
            Case c = base;
            c.name = m + "-" + name;
            change(c);
            all.push_back(c);
        };
        for (int window = 0; window < 2; ++window) {
            for (int scale = 0; scale < 3; ++scale) {
                add(std::string(window ? "bh-" : "hann-") + scales[scale], [&](Case& c) {
                    c.settings.window = window;
                    c.settings.scale = scale;
                });
            }
        }
        for (int rate : {22050, 48000, 96000, 192000}) {
            add("rate" + std::to_string(rate), [&](Case& c) { c.sampleRate = rate; });
        }
        for (int size : {256, 1024, 2048, 8192, 32768}) {
            add("fft" + std::to_string(size), [&](Case& c) { c.settings.fftSize = size; });
        }
        add("levels", [](Case& c) {
            c.settings.topDb = -12.0f;
            c.settings.rangeDb = 60.0f;
            c.settings.slopeDb = 4.5f;
        });
        add("narrow", [](Case& c) {
            c.settings.minHz = 300.0;
            c.settings.maxHz = 1200.0;
        });
        add("past-nyquist", [](Case& c) { c.settings.maxHz = 40000.0; });
        add("rows37", [](Case& c) { c.rows = 37; });
        add("rows900", [](Case& c) { c.rows = 900; });
        add("noise", [](Case& c) { c.signal = Signal::Noise; });
        add("click", [](Case& c) { c.signal = Signal::Click; });
        add("sweep", [](Case& c) { c.signal = Signal::Sweep; });
        add("silence", [](Case& c) { c.signal = Signal::Silence; });
    }
    return all;
}

inline std::vector<float> render(SpectrogramEngine& engine, const Case& c) {
    engine.configure(c.settings);
    engine.setSampleRate(c.sampleRate);
    engine.setRows(c.rows);
    std::vector<float> column(static_cast<std::size_t>(c.rows), -1.0f);
    engine.renderColumn(samplesOf(c, engine.windowLength()).data(), column.data());
    return column;
}

inline std::string lineOf(const Case& c, const std::vector<float>& column) {
    std::string line = c.name + " ";
    for (float v : column) {
        const std::uint32_t bits = std::bit_cast<std::uint32_t>(v);
        for (int shift = 28; shift >= 0; shift -= 4) line += "0123456789abcdef"[(bits >> shift) & 15];
    }
    return line;
}

// Name to column; empty if the file can't be read.
inline std::map<std::string, std::vector<float>> read(const std::string& path) {
    std::map<std::string, std::vector<float>> columns;
    std::ifstream file(path, std::ios::binary);
    std::string name, digits;
    while (file >> name >> digits) {
        std::vector<float>& column = columns[name];
        for (std::size_t i = 0; i + 8 <= digits.size(); i += 8) {
            std::uint32_t bits = 0;
            for (std::size_t k = i; k < i + 8; ++k) {
                const char d = digits[k];
                bits = bits << 4 | static_cast<std::uint32_t>(d <= '9' ? d - '0' : d - 'a' + 10);
            }
            column.push_back(std::bit_cast<float>(bits));
        }
    }
    return columns;
}

} // namespace references
