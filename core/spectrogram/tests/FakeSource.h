#pragma once
#include "spectrogram/WindowReader.h"
#include "spectrogram/tests/PlaybackScript.h"

JL_COMPONENT_BEGIN(spectrogram)

// A panel's stream of an invented playback.
class FakeSource final : public AudioSource {
public:
    explicit FakeSource(FakePlayback& playback) : _playback(playback) {}
    bool playing() override { return _playback.playing && !_playback.paused; }
    bool open() override {
        if (_playback.noStreams) return false;
        if (!_open) { ++_streams; _playback.open(); }
        return _open = true;
    }
    void close() override {
        if (_open) _playback.release();
        _open = false;
    }
    unsigned streams() const override { return _streams; }
    std::optional<double> now() override {
        double time = 0;
        return open() && _playback.now(time) ? std::optional(time) : std::nullopt;
    }
    Got read(double from, double length, AudioBlock& into) override {
        std::size_t frames = 0;
        if (_playback.failsOnce(from, length)) return Got::Failed;
        if (!open() || !_playback.chunk(from, length, _samples, frames)) return Got::NotThere;
        into.channels = _playback.channels;
        into.frames = frames;
        into.rate = _playback.rate;
        into.samples = std::span<const double>(_samples);
        if (_playback.floats) {
            _floats.assign(_samples.begin(), _samples.end());
            into.samples = std::span<const float>(_floats);
        }
        return Got::Audio;
    }

private:
    FakePlayback& _playback;
    std::vector<double> _samples;
    std::vector<float> _floats;
    bool _open = false;
    unsigned _streams = 0;
};

JL_COMPONENT_END
