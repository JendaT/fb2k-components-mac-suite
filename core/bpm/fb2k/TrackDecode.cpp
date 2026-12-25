//
//  TrackDecode.cpp
//  core/bpm/fb2k
//

#include "bpm/fb2k/TrackDecode.h"

#include "bpm/AnalysisRun.h"
#include "bpm/fb2k/Platform.h"

#include <helpers/input_helpers.h>

#include <exception>
#include <memory>
#include <optional>
#include <string>
#include <string_view>

JL_COMPONENT_BEGIN(bpm)

namespace {

std::unique_ptr<NetworkFeed> makeNetworkFeed(double rate) {
    if (!beatNetwork().available()) return nullptr;
    return std::make_unique<NetworkFeed>(
        rate,
        [](const float *input, std::int64_t rows, float *beat, float *downbeat) {
            return beatNetwork().run(input, rows, beat, downbeat);
        },
        makeRateConverter, systemClock());
}

} // namespace

DecodedTrack decodeTrack(const metadb_handle_ptr &handle, abort_callback &abort, std::atomic<double> *share) {
    try {
        TrackFeed feed(handle->get_length(), makeNetworkFeed);
        input_helper decoder;
        decoder.open(nullptr, handle, input_flag_simpledecode, abort);

        audio_chunk_impl_temporary chunk;
        while (decoder.run(chunk, abort)) {
            const bool more = feed.add(chunk.get_data(), chunk.get_sample_count(), chunk.get_channel_count(), chunk.get_sample_rate());
            if (share) *share = feed.share();
            if (!more) break;
        }
        return feed.finish();
    } catch (exception_aborted const &) {
        throw;
    } catch (std::exception const &e) {
        DecodedTrack out;
        out.problem = std::string("Could not decode: ") + e.what();
        return out;
    }
}

BeatGridHints hintsFor(const metadb_handle_ptr &handle) {
    std::optional<std::string_view> bpmTag;
    metadb_info_container::ptr info;
    if (handle->get_info_ref(info)) {
        if (const char *value = info->info().meta_get("BPM", 0)) bpmTag = value;
    }
    const std::shared_ptr<TidalLookup> tidal = tidalLookup();
    return hintsOf(bpmTag, tidal ? tidal->cached(handle) : std::nullopt);
}

JL_COMPONENT_END
