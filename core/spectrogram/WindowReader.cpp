#include "spectrogram/WindowReader.h"
#include "spectrogram/SpectrogramSettings.h"
#include <algorithm>

JL_COMPONENT_BEGIN(spectrogram)

namespace {
// `n` frames, sum and difference in the source's own precision.
template <class Sample> void mix(const Sample* src, std::size_t channels, std::size_t n, int channel, float* dst) {
    switch (channels >= 2 ? channel : config::ChannelLeft) {
        case config::ChannelLeft:
            for (std::size_t i = 0; i < n; ++i) dst[i] = static_cast<float>(src[i * channels]);
            break;
        case config::ChannelRight:
            for (std::size_t i = 0; i < n; ++i) dst[i] = static_cast<float>(src[i * channels + 1]);
            break;
        case config::ChannelSide:
            for (std::size_t i = 0; i < n; ++i) dst[i] = 0.5f * static_cast<float>(src[i * channels] - src[i * channels + 1]);
            break;
        default:
            for (std::size_t i = 0; i < n; ++i) dst[i] = 0.5f * static_cast<float>(src[i * channels] + src[i * channels + 1]);
            break;
    }
}
}

AudioSource::Got WindowReader::fetch(double start, double length, AudioBlock& block) {
    // Stream time starts at 0 on playback start and seek; clip the part of
    // the window that reaches before it.
    if (start < 0.0) { length += start; start = 0.0; }
    if (length <= 0.0) return AudioSource::Got::NotThere;
    return _source->read(start, length, block);
}

bool WindowReader::read(double time, int count, int channel, std::vector<float>& out) {
    if (count <= 0 || !_source->open()) return false;
    if (_source->streams() != _stream) {
        _stream = _source->streams();
        _lookahead = true;
    }

    using Got = AudioSource::Got;
    AudioBlock block;
    const double length = static_cast<double>(count) / _sampleRate;
    Got got = _lookahead ? fetch(time - 0.5 * length, length, block) : Got::NotThere;
    if (got == Got::NotThere) {
        // Fall back to a window ending at `time` (the display then lags
        // by half a window). Sticky once playback is past its first
        // window, so columns do not alternate between the two alignments.
        got = fetch(time - length, length, block);
        if (got == Got::Audio && _lookahead && time > length) _lookahead = false;
    }
    if (got != Got::Audio || block.channels == 0 || block.frames == 0 || block.rate <= 0) return false;

    if (block.rate != _sampleRate) {
        _sampleRate = block.rate;
        return false;
    }

    // Right-align: the audio ends where the window ends, and may be short
    // by the part clipped at the start of the stream (or a rounding sample).
    const std::size_t wanted = static_cast<std::size_t>(count);
    out.assign(wanted, 0.0f);
    const std::size_t n = std::min(block.frames, wanted);
    std::visit([&](const auto& samples) {
        mix(samples.data() + (block.frames - n) * block.channels, block.channels, n, channel, out.data() + (wanted - n));
    }, block.samples);
    return true;
}

JL_COMPONENT_END
