//
//  SpectrumSource.cpp
//

#include "spectrum/fb2k/SpectrumSource.h"
#include <type_traits>

JL_COMPONENT_BEGIN(spectrum)

static_assert(std::is_same_v<audio_sample, double>, "SpectrumAudio holds what the SDK's chunks hold");

void SpectrumSource::open() {
    auto vm = visualisation_manager::get();
    if (!vm.is_valid()) return;
    vm->create_stream(_stream, 0);
    if (_stream.is_valid()) _stream->set_channel_mode(visualisation_stream_v2::channel_mode_default);
}

bool SpectrumSource::read(double from, double length, SpectrumAudio& audio) {
    if (!_stream->get_chunk_absolute(_chunk, from, length)) return false;
    audio.samples = _chunk.get_data();
    audio.channels = _chunk.get_channel_count();
    audio.frames = _chunk.get_sample_count();
    audio.rate = _chunk.get_sample_rate();
    return true;
}

void SpectrumSource::noteReady(std::int64_t ms) {
    FB2K_console_formatter() << "[Spectrum] stream ready after " << ms << " ms";
}

JL_COMPONENT_END
