//
//  MeterSource.cpp
//  core/levelmeter
//

#include "levelmeter/fb2k/MeterSource.h"

JL_COMPONENT_BEGIN(levelmeter)

bool MeterSource::pull(std::vector<float> &lr, double &sampleRate, int &channels) {
    lr.clear();
    try {
        audio_chunk_impl chunk;
        if (_stream.next(chunk) != fb2kx::VisStreamPull::Pulled::Audio) return false;
        lr = fb2kx::stereo(chunk);
        channels = chunk.get_channel_count() == 1 ? 1 : 2;
        sampleRate = chunk.get_sample_rate();
        return !lr.empty();
    } catch (...) {   // no memory
        lr.clear();
        return false;
    }
}

JL_COMPONENT_END
