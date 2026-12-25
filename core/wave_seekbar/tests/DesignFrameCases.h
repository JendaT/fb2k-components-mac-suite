//
//  DesignFrameCases.h
//  foo_wave_seekbar_mac
//
//  A track of made-up tables and a run of frames on it: most ordinary ones,
//  some with values that are no numbers or far outside. What version 2.3.0 gave
//  the shaders for them is in fixtures/design-frames.txt.
//

#pragma once

#include <cstddef>
#include <cstdint>
#include <limits>

namespace designframes {

class Dice {
public:
    uint32_t next(uint32_t below) {
        _state = _state * 6364136223846793005u + 1442695040888963407u;
        return static_cast<uint32_t>((_state >> 33) % below);
    }
    double part(double most) { return next(4096) / 4096.0 * most; }

private:
    uint64_t _state = 99;
};

constexpr int kFrames = 260;
constexpr size_t kWidth = 640, kHeight = 96;

// The frames up to `restart` are followed by a cleared state
constexpr bool restarts(int frame) { return frame == 0 || frame == 150; }

template <class Features> void fill(Features &f) {
    Dice dice;
    f.duration = 200.5;
    f.fineRate = 60.0;
    f.fineCount = 12030;
    f.bpm = 127.9;
    f.beatOffset = 0.31;
    f.segmentCount = 5;
    f.track.resize(8 * 4096 * 4);
    f.spec.resize(128 * 4096);
    f.chroma.resize(12 * 4096);
    f.ssm.resize(512 * 512);
    f.fineFeat.resize(f.fineCount * 4);
    f.fineSpec.resize(f.fineCount * 64);
    f.segments.resize(64 * 4);
    for (float &v : f.track) v = static_cast<float>(dice.part(1));
    for (float &v : f.fineFeat) v = static_cast<float>(dice.part(1));
}

template <class Input> class Frames {
public:
    const Input &next(int frame) {
        constexpr double kNan = std::numeric_limits<double>::quiet_NaN(), kInf = std::numeric_limits<double>::infinity();
        Dice &d = _dice;
        _in.position += _in.dt;
        _in.dt = d.next(20) ? 1.0 / 60.0 : d.part(0.3) - 0.05;
        _in.sinceSeek += _in.dt;
        if (frame > 30) {
            switch (d.next(24)) {
                case 0: _in.position = d.part(220) - 10; _in.sinceSeek = 0; _in.seekFrom = d.part(1.2) - 0.1; break;
                case 1: _in.playing = !_in.playing; break;
                case 2: _in.duration = d.next(2) ? 190 + d.part(20) : 0; break;
                case 3: _in.mouseX = static_cast<float>(d.part(640)); _in.mouseY = static_cast<float>(d.part(96)); _in.hover = static_cast<float>(d.part(1.2)); break;
                case 4: _in.bpm = d.next(3) ? d.part(1200) : 0; _in.beatAnchor = d.part(300) - 50; break;
                case 5: _in.beatAnchor = d.next(2) ? 1e9 : -4e5; break;
                default: break;
            }
        }
        if (frame > 60 && d.next(30) == 0) _in.params[d.next(8)] = static_cast<float>(d.part(6) - 1);
        if (frame > 60 && d.next(60) == 0) _in.accent[d.next(3)] = static_cast<float>(d.part(1));
        if (frame > 60 && d.next(60) == 0) _in.dark = !_in.dark;
        if (frame > 60 && d.next(80) == 0) _in.scale = static_cast<float>(d.next(4));
        _given = _in;
        if (frame > 200) {
            const double odd = d.next(2) ? kNan : kInf;
            switch (d.next(10)) {
                case 0: _given.position = odd; break;
                case 1: _given.dt = odd; break;
                case 2: _given.duration = odd; break;
                case 3: _given.sinceSeek = odd; break;
                case 4: _given.bpm = odd; break;
                case 5: _given.beatAnchor = odd; break;
                case 6: _given.seekFrom = odd; break;
                case 7: _given.params[0] = static_cast<float>(odd); break;
                default: break;
            }
        }
        return _given;
    }

private:
    Dice _dice;
    Input _in{}, _given{};
};

}  // namespace designframes
