#include "spectrogram/fb2k/SpectrogramSource.h"
#include <SDK/foobar2000.h>

JL_COMPONENT_BEGIN(spectrogram)

namespace {
// Audio kept behind the playback position: the longest analysis window
// (65536 samples, ~1.5 s at 44.1 kHz) plus room to catch up after a
// dropped frame.
constexpr double kBacklog = 2.0;

// Not fb2kx::VisStreamPull: its read() gives the same answer for a call that
// throws and for audio that isn't there, and WindowReader needs to know which.
class VisSource final : public AudioSource {
public:
    bool playing() override {
        try {
            const auto control = playback_control::get();
            return control->is_playing() && !control->is_paused();
        } catch (...) {
            return false;
        }
    }
    bool open() override {
        if (_stream.is_valid()) return true;
        try {
            const auto manager = visualisation_manager::get();
            if (!manager.is_valid()) return false;
            manager->create_stream(_stream, 0);
            if (!_stream.is_valid()) return false;
            ++_streams;
            _stream->set_channel_mode(visualisation_stream_v2::channel_mode_default);
            _stream->request_backlog(kBacklog);
            return true;
        } catch (...) {
            return false;
        }
    }
    void close() override { _stream.release(); }
    unsigned streams() const override { return _streams; }
    std::optional<double> now() override {
        double time = 0;
        try {
            if (open() && _stream->get_absolute_time(time)) return time;
        } catch (...) {
        }
        return std::nullopt;
    }
    Got read(double from, double length, AudioBlock& into) override {
        try {
            if (!open()) return Got::Failed;
            if (!_stream->get_chunk_absolute(_chunk, from, length)) return Got::NotThere;
        } catch (...) {
            return Got::Failed;
        }
        const audio_sample* data = _chunk.get_data();
        into.channels = _chunk.get_channel_count();
        into.frames = data ? _chunk.get_sample_count() : 0;
        into.rate = _chunk.get_sample_rate();
        into.samples = std::span<const audio_sample>(data, into.frames * into.channels);
        return Got::Audio;
    }

private:
    service_ptr_t<visualisation_stream_v2> _stream;
    unsigned _streams = 0;
    audio_chunk_impl _chunk;
};
}

std::unique_ptr<AudioSource> makeAudioSource() { return std::make_unique<VisSource>(); }

JL_COMPONENT_END
