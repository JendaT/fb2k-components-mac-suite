//
//  TidalSources.h
//
//  TIDAL as a search source, on foobar2000's handles: what a resolve gives its
//  host. The services of shared/jl_source_api.h around it are the platform's;
//  the rules live in SourceEngine.h
//

#pragma once

#include <SDK/foobar2000.h>
#include "tidal/SourceEngine.h"
#include "tidal/TidalRelated.h"

JL_COMPONENT_BEGIN(tidal)

void logSourceFailure(const char *what, const std::string &reason) noexcept;

/// Runs `body` and lets no exception out, but logs it. False when it threw.
template <class Body> bool guardedSource(const char *what, Body &&body) noexcept {
    try {
        body();
        return true;
    } catch (const std::exception &e) {
        logSourceFailure(what, e.what());
    } catch (...) {
        logSourceFailure(what, "unknown exception");
    }
    return false;
}

/// Text a host hands over; empty when it isn't UTF-8.
std::string textFromHost(const char *utf8);

/// One resolve between the engine and its host. The tracks' info is stored in
/// the metadb before they are delivered: nothing else reads it for the host,
/// and a handle without info has no title.
class TidalResolve {
public:
    using Deliver = std::function<void(ts_status status, metadb_handle_list_cref tracks, const std::string &message)>;
    /// `deliver` runs once at most, on the main thread.
    explicit TidalResolve(Deliver deliver) : deliver_(std::move(deliver)) {}

    /// For the engine. Doesn't keep the resolve alive: after a cancel the
    /// worker may be the last to let go of this, and what `deliver` holds is
    /// the host's and has to go on the main thread.
    ResolvePrepare prepare();

    // Main thread.
    void done(ts_status status, std::string message);
    void cancel() { delivery_.cancel(); }

private:
    // What the worker makes; main reads it once the worker is done.
    struct Prepared {
        metadb_handle_list handles;  // play order
        metadb_handle_list unread;   // no info stored, and no track known for them
        metadb_hint_list::ptr hints;
        std::size_t hintCount = 0;
        bool hasFailed = false;
    };
    static void prepareTracks(Prepared &out, const ResolvedTracks &tracks, const std::function<bool()> &shouldStop);

    const Deliver deliver_;
    const std::shared_ptr<Prepared> prepared_ = std::make_shared<Prepared>();
    SourceDelivery delivery_;
};

/// What stands beside a track, if it is one of TIDAL's and known: its radio, its
/// album, its artist. Never asks TIDAL.
std::optional<RelatedRef> relatedToTrack(ts_relation relation, const char *location);

JL_COMPONENT_END
