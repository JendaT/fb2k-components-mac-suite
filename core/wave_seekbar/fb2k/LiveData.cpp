//
//  LiveData.cpp
//  foo_wave_seekbar_mac
//

#include "wave_seekbar/fb2k/LiveData.h"
#include "wave_seekbar/LiveSpectrum.h"
#include <SDK/foobar2000.h>
#include <algorithm>

JL_COMPONENT_BEGIN(wave_seekbar)

struct LiveData::State {
    service_ptr_t<visualisation_stream_v2> stream;
    audio_chunk_impl chunk;
    LiveSpectrum spectrum;
    double rate = 44100;        // of the last chunk; the frame length depends on it
    double backlog = 0;
    bool closed = false;

    bool open() {
        if (stream.is_valid()) return true;
        if (closed || core_api::is_shutting_down()) return false;
        visualisation_manager::get()->create_stream(stream, 0);
        if (stream.is_empty()) return false;
        stream->set_channel_mode(visualisation_stream_v2::channel_mode_default);
        backlog = 0;
        return true;
    }

    // Around t; without enough look-ahead what came before it, and right after
    // a start or seek what comes next.
    bool chunkAt(double t, double length) {
        const double wanted = std::max(1.0, length + 0.1);
        if (wanted > backlog) {
            stream->request_backlog(wanted);
            backlog = wanted;
        }
        return stream->get_chunk_absolute(chunk, t - length * 0.5, length) ||
               stream->get_chunk_absolute(chunk, t - length, length) ||
               stream->get_chunk_absolute(chunk, t, length);
    }
};

LiveData::LiveData() : _state(std::make_unique<State>()) {}
LiveData::~LiveData() = default;

bool LiveData::read(float* bands, float* stereo) {
    State& s = *_state;
    try {
        double now = 0;
        if (!s.open() || !s.stream->get_absolute_time(now)) return false;
        for (int attempt = 0; attempt < 2; ++attempt) {
            if (!s.chunkAt(now, (double)LiveSpectrum::frameCount(s.rate) / s.rate)) return false;
            const double rate = s.chunk.get_sample_rate();
            if (!(rate > 0)) return false;
            if (rate == s.rate) break;
            s.rate = rate;              // changed: once more with the right length
        }
        return s.spectrum.compute(s.chunk.get_data(), s.chunk.get_sample_count(), s.chunk.get_channel_count(), s.rate, bands, stereo);
    } catch (...) {
        return false;
    }
}

void LiveData::release() {
    _state->stream.release();
}

void LiveData::shutdown() {
    _state->closed = true;
    release();
}

JL_COMPONENT_END
