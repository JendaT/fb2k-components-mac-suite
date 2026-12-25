//
//  TrackDecode.mm
//  foo_jl_bpm_mac
//

#include "TrackDecode.h"

#include "BeatThisModel.h"
#include "MacRateConverter.h"
#include "Services.h"
#include "bpm/BpmValue.h"
#include "../../../../shared/jl_tidal_api.h"

#include <helpers/input_helpers.h>

#include <exception>
#include <memory>
#include <string>

namespace bpm JL_HIDDEN {

namespace {

std::unique_ptr<NetworkFeed> makeNetworkFeed(double rate) {
    if (!beatNetwork().available()) return nullptr;
    static const std::shared_ptr<const jl::Clock> clock = jl::makeClock();
    return std::make_unique<NetworkFeed>(
        rate,
        [](const float *input, std::int64_t rows, float *beat, float *downbeat) {
            return beatNetwork().run(input, rows, beat, downbeat);
        },
        makeMacRateConverter, clock);
}

} // namespace

DecodedTrack decodeTrack(const metadb_handle_ptr &handle, abort_callback &abort, std::atomic<double> *progress) {
    try {
        TrackFeed feed(handle->get_length(), makeNetworkFeed);
        input_helper decoder;
        decoder.open(nullptr, handle, input_flag_simpledecode, abort);

        audio_chunk_impl_temporary chunk;
        while (decoder.run(chunk, abort)) {
            const bool more = feed.add(chunk.get_data(), chunk.get_sample_count(), chunk.get_channel_count(), chunk.get_sample_rate());
            if (progress) *progress = feed.share();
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
    BeatGridHints hints;
    metadb_info_container::ptr info;
    if (handle->get_info_ref(info)) {
        if (const char *value = info->info().meta_get("BPM", 0)) {
            if (const auto bpm = parseBpm(value)) hints.tagBpm = *bpm;
        }
    }
    jl_tidal_lookup::ptr tidal;
    jl_tidal_track_facts facts;
    if (fb2k::std_api_try_get(tidal) && tidal->get_cached(handle, facts) && facts.status == jl_tidal_status_found &&
        (facts.match == jl_tidal_match_track_id || facts.match == jl_tidal_match_isrc) && facts.bpm > 0.0f) {
        hints.tidalBpm = facts.bpm;
    }
    return hints;
}

} // namespace bpm
