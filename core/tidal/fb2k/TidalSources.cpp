//
//  TidalSources.cpp
//

#include "tidal/fb2k/TidalSources.h"

#include "tidal/TextRules.h"
#include "tidal/TidalLog.h"
#include "tidal/TidalQuit.h"
#include "tidal/URLUtils.h"
#include "tidal/fb2k/TidalHost.h"
#include "tidal/fb2k/TidalTrackInfo.h"
#include <unordered_set>

JL_COMPONENT_BEGIN(tidal)

void logSourceFailure(const char *what, const std::string &reason) noexcept {
    logError((std::string("TIDAL source: ") + what + " failed: " + reason).c_str());
}

std::string textFromHost(const char *utf8) {
    return utf8 && text::isValidUtf8(utf8) ? std::string(withoutByteOrderMark(utf8)) : "";
}

ResolvePrepare TidalResolve::prepare() {
    return [prepared = prepared_](const ResolvedTracks &tracks, const std::function<bool()> &shouldStop) {
        if (!guardedSource("preparing tracks", [&] { prepareTracks(*prepared, tracks, shouldStop); })) prepared->hasFailed = true;
    };
}

// Info for the handles that have none: stored info may come from the richer
// request for the track, so it is never replaced.
void TidalResolve::prepareTracks(Prepared &out, const ResolvedTracks &tracks, const std::function<bool()> &shouldStop) {
    if (shouldStop()) return;
    const auto db = metadb::get();
    out.hints = metadb_io_v2::get()->create_hint_list();
    const t_filestats stats = unknownStats();  // as TidalInfoReader's
    std::unordered_set<metadb_handle *> seen;
    for (const std::string &path : tracks.locations) {
        if (shouldStop()) return;
        metadb_handle_ptr handle;
        db->handle_create(handle, make_playable_location(path.c_str(), 0));
        out.handles.add_item(handle);
        if (!seen.insert(handle.get_ptr()).second) continue;
        metadb_info_container::ptr stored;
        if (handle->get_info_ref(stored)) continue;

        const auto found = tracks.tracksByLocation.find(path);
        Shared<Track> track = found == tracks.tracksByLocation.end() ? nullptr : found->second;
        if (!track) {
            if (const auto parsed = parseUrl(path)) track = component().platform.services.streams.cachedTrack(parsed->id);
        }
        if (!track) {
            out.unread.add_item(handle);
            continue;
        }
        file_info_impl info;
        fillTrackInfo(info, *track);
        // Fresh: this is what reading the track would give.
        out.hints->add_hint(handle, info, stats, true);
        ++out.hintCount;
    }
}

void TidalResolve::done(ts_status status, std::string message) {
    if (!delivery_.complete(status, message)) return;
    if (status == ts_status_ok && prepared_->hasFailed) status = ts_status_failed;
    if (status != ts_status_ok) return deliver_(status, metadb_handle_list(), message);  // after a cancel the worker may still be busy

    if (prepared_->hintCount > 0) guardedSource("storing track info", [&] { prepared_->hints->on_done(); });
    deliver_(ts_status_ok, prepared_->handles, message);
    if (prepared_->unread.get_count() == 0 || isQuitting()) return;
    // Tracks nothing is known about: foobar2000 reads them after the delivery,
    // so the host doesn't wait for TIDAL.
    metadb_io_v2::get()->load_info_async(prepared_->unread, metadb_io::load_info_default, core_api::get_main_window(),
                                         metadb_io_v2::op_flag_silent | metadb_io_v2::op_flag_no_errors | metadb_io_v2::op_flag_background,
                                         nullptr);
}

std::optional<RelatedRef> relatedToTrack(ts_relation relation, const char *location) {
    return relatedRef(relation, location ? location : "",
                      [](const std::string &trackId) { return component().platform.services.streams.cachedTrack(trackId); });
}

JL_COMPONENT_END
