#include "spectrogram/fb2k/SpectrogramSource.h"
#include "fb2k/SdkServices.h"

JL_COMPONENT_BEGIN(spectrogram)

namespace {
// Audio kept behind the playback position: the longest analysis window
// (65536 samples, ~1.5 s at 44.1 kHz) plus room to catch up after a
// dropped frame.
constexpr double kBacklog = 2.0;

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
        if (!_stream.hasStream()) _stream.now();   // makes one
        return _stream.hasStream();
    }
    void close() override { _stream.release(); }
    unsigned streams() const override { return _stream.streams(); }
    std::optional<double> now() override { return _stream.now(); }
    bool read(double from, double length, AudioBlock& into) override {
        if (!_stream.read(_chunk, from, length)) return false;
        const audio_sample* data = _chunk.get_data();
        into.channels = _chunk.get_channel_count();
        into.frames = data ? _chunk.get_sample_count() : 0;
        into.rate = _chunk.get_sample_rate();
        into.samples = std::span<const audio_sample>(data, into.frames * into.channels);
        return true;
    }

private:
    fb2kx::VisStreamPull _stream{{.backlog = kBacklog, .releaseWhenHidden = false}};
    audio_chunk_impl _chunk;
};
}

std::unique_ptr<AudioSource> makeAudioSource() { return std::make_unique<VisSource>(); }

JL_COMPONENT_END
