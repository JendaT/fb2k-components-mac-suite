//
//  TidalSourceProvider.mm
//  foo_jl_tidal_mac
//
//  Converts between jl_source_api_v2.h's types and tidal::SourceEngine's, and
//  stores track info in the metadb before a resolve delivers: nothing else
//  reads it for the host, and a handle without info has no title.
//

#include "../fb2k_sdk.h"
#include "../../../../shared/jl_source_api_v2.h"
#include "TidalSourceProvider.h"
#include "TidalInputDecoder.h"
#import "../API/SharedRateLimiter.h"
#include "../Core/TidalNamespace.h"
#include "tidal/TidalLog.h"
#include "tidal/TidalQuit.h"
#include "tidal/TidalRelated.h"
#include "tidal/fb2k/TidalPrefsGuid.h"
#include "tidal/fb2k/TidalSourceGuid.h"
#include "tidal/URLUtils.h"
#import "../Services/TidalAuthService.h"
#import "../Services/TidalSourceEngine.h"
#import "../Services/TidalStreamResolver.h"
#include <memory>
#include <string>
#include <unordered_set>
#include <vector>

namespace tidal {
namespace {

// The engine's enums are copies, so that it builds without the SDK.
static_assert((uint32_t)ts_kind_track == jl_kind_track && (uint32_t)ts_kind_album == jl_kind_album &&
              (uint32_t)ts_kind_artist == jl_kind_artist && (uint32_t)ts_kind_playlist == jl_kind_playlist &&
              (uint32_t)ts_kind_mix == jl_kind_mix && (uint32_t)ts_kind_query == jl_kind_query);
static_assert((uint32_t)ts_state_ready == jl_state_ready && (uint32_t)ts_state_signed_out == jl_state_signed_out &&
              (uint32_t)ts_state_offline == jl_state_offline &&
              (uint32_t)ts_state_needs_setup == jl_state_needs_setup &&
              (uint32_t)ts_state_loading == jl_state_loading);
static_assert((uint32_t)ts_status_ok == jl_source_ok && (uint32_t)ts_status_cancelled == jl_source_cancelled &&
              (uint32_t)ts_status_failed == jl_source_failed &&
              (uint32_t)ts_status_query_error == jl_source_query_error &&
              (uint32_t)ts_status_signed_out == jl_source_signed_out &&
              (uint32_t)ts_status_offline == jl_source_offline &&
              (uint32_t)ts_status_rate_limited == jl_source_rate_limited &&
              (uint32_t)ts_status_timeout == jl_source_timeout);
static_assert((uint32_t)ts_relation_radio == jl_relation_radio && (uint32_t)ts_relation_album == jl_relation_album &&
              (uint32_t)ts_relation_artist == jl_relation_artist);
static_assert(ts_total_unknown == jl_total_unknown && jl_total_unknown == UINT32_MAX);

// Runs `body`, letting neither a C++ nor an Objective-C exception out. False
// when it threw.
template <class Body>
bool guarded(const char *what, Body &&body) noexcept {
    @autoreleasepool {
        std::string reason;
        try {
            @try {
                body();
                return true;
            } @catch (NSException *exception) {
                reason = exception.reason.UTF8String ?: "Objective-C exception";
            }
        } catch (const std::exception &e) {
            reason = e.what();
        } catch (...) {
            reason = "unknown exception";
        }
        logError((std::string("TIDAL source: ") + what + " failed: " + reason).c_str());
        return false;
    }
}

NSString *stringFrom(const char *utf8) {
    return (utf8 ? [NSString stringWithUTF8String:utf8] : nil) ?: @"";
}

TidalRefresh lastRefresh() {
    JLTidalAuthService *auth = [JLTidalAuthService shared];
    if (auth.lastRefreshWasTerminal) return TidalRefresh::rejected;
    return auth.lastRefreshError ? TidalRefresh::failed : TidalRefresh::ok;
}

// Main thread. Never destroyed: a static destructor would run after
// foobar2000's services are gone.
SourceEngine *g_engine = nullptr;

SourceEngine &engine() {
    if (!g_engine) {
        SourceEngineDeps deps;
        // Both on the source's own request gate (TidalSharedServices.mm).
        deps.search = [JLTidalSearchService sharedForSource];
        deps.resolve = [JLTidalResolveService shared];
        deps.hasSession = [] { return (bool)[JLTidalAuthService shared].hasSession; };
        deps.lastRefresh = lastRefresh;
        deps.rateLimitDelay = tidal::rateLimitDelay;
        g_engine = new SourceEngine(std::move(deps));
    }
    return *g_engine;
}

class TidalSourceTask : public jl_source_task {
public:
    // `cancelDelivery` marks the host's delivery cancelled (cancelOf).
    TidalSourceTask(std::shared_ptr<SourceTask> task, std::function<void()> cancelDelivery)
        : m_task(std::move(task)), m_cancelDelivery(std::move(cancelDelivery)) {}

    void cancel() override {
        guarded("cancel", [&] {
            // The delivery first: a completion already on its way to main, the
            // engine's or failLater's, then says cancelled. Without an engine
            // task (the call threw) that is all a cancel can do.
            if (m_cancelDelivery) m_cancelDelivery();
            if (m_task) m_task->cancel();
        });
    }

private:
    std::shared_ptr<SourceTask> m_task;  // null when the call failed before it had one
    std::function<void()> m_cancelDelivery;
};

// Marks a delivery cancelled while it exists. Weak: a task the host keeps
// doesn't keep the host's sink alive after the completion.
template <class Delivery>
std::function<void()> cancelOf(const std::shared_ptr<Delivery> &delivery) {
    std::weak_ptr<Delivery> weak = delivery;
    return [weak] {
        if (auto alive = weak.lock()) alive->state.cancel();
    };
}

// The host's sink behind SourceDelivery's rules, so that a call that fails
// halfway can't complete twice and a cancel ends as cancelled even when the
// engine never had the task. Main thread.
struct SearchDelivery {
    jl_search_sink::ptr sink;
    SourceDelivery state;

    void page(ts_kind kind, const std::vector<TidalEntityView> &rows, uint32_t total) {
        if (!state.mayPage()) return;
        std::vector<jl_entity_view> views;
        views.reserve(rows.size());
        for (const TidalEntityView &row : rows) {
            jl_entity_view view = {};
            view.kind = (jl_entity_kind)row.kind;
            view.flags = (row.isExplicit ? jl_entity_explicit : 0) | (row.isUnavailable ? jl_entity_unavailable : 0);
            view.id = row.id.c_str();
            view.location = row.location.c_str();
            view.subsong = row.subsong;
            view.title = row.title.c_str();
            view.subtitle = row.subtitle.c_str();
            view.detail = row.detail.c_str();
            view.duration = row.duration;
            view.isrc = row.isrc.c_str();
            view.badge = row.badge.c_str();
            view.badge_note = row.badgeNote.c_str();
            view.artwork = row.artwork.c_str();
            view.handle = nullptr;
            views.push_back(view);
        }
        sink->on_page((jl_entity_kind)kind, views.data(), views.size(), total);
    }

    void done(ts_status status, std::string message) {
        if (!state.complete(status, message)) return;
        sink->on_done((jl_source_status)status, message.c_str());
    }
};

// What the worker makes of a resolve; main reads it once the worker is done.
struct Prepared {
    metadb_handle_list handles;     // play order
    metadb_handle_list unread;      // no info stored, and no track known for them
    metadb_hint_list::ptr hints;
    size_t hintCount = 0;
    bool failed = false;
};

// Worker thread. Info for the handles that have none: stored info may come
// from the richer per-track request, so it is never replaced.
void prepareTracks(Prepared &prepared, const ResolvedTracks &tracks, const std::function<bool()> &shouldStop) {
    if (shouldStop()) return;
    auto db = metadb::get();
    prepared.hints = metadb_io_v2::get()->create_hint_list();
    // As TidalInfoReader::get_file_stats reports.
    t_filestats stats;
    stats.m_size = filesize_invalid;
    stats.m_timestamp = filetimestamp_invalid;
    std::unordered_set<metadb_handle *> seen;
    for (NSString *location in tracks.locations) {
        if (shouldStop()) return;
        @autoreleasepool {
            const std::string path(location.UTF8String ?: "");
            metadb_handle_ptr handle;
            db->handle_create(handle, make_playable_location(path.c_str(), 0));
            prepared.handles.add_item(handle);
            if (!seen.insert(handle.get_ptr()).second) continue;
            metadb_info_container::ptr stored;
            if (handle->get_info_ref(stored)) continue;

            JLTidalTrack *track = tracks.tracksByLocation[location];
            if (!track) {
                const auto parsed = parseUrl(path);
                if (parsed) track = [[JLTidalStreamResolver shared] cachedTrackForID:stringFrom(parsed->id.c_str())];
            }
            if (!track) {
                prepared.unread.add_item(handle);
                continue;
            }
            file_info_impl info;
            fillTidalTrackInfo(info, track);
            // Fresh: this is what reading the track would give.
            prepared.hints->add_hint(handle, info, stats, true);
            ++prepared.hintCount;
        }
    }
}

struct ResolveDelivery {
    jl_resolve_notify::ptr notify;
    std::shared_ptr<Prepared> prepared = std::make_shared<Prepared>();
    SourceDelivery state;

    void done(ts_status status, std::string message) {
        if (!state.complete(status, message)) return;
        if (status == ts_status_ok && prepared->failed) status = ts_status_failed;
        if (status != ts_status_ok) {
            // The worker may still be in it after a cancel.
            notify->on_resolved((jl_source_status)status, metadb_handle_list(), message.c_str());
            return;
        }
        if (prepared->hintCount > 0) {
            guarded("storing track info", [&] { prepared->hints->on_done(); });
        }
        notify->on_resolved(jl_source_ok, prepared->handles, message.c_str());
        if (prepared->unread.get_count() > 0 && !isQuitting()) {
            // Tracks nothing is known about: foobar2000 reads them after the
            // delivery, so the host doesn't wait on the network.
            metadb_io_v2::get()->load_info_async(
                prepared->unread, metadb_io::load_info_default, core_api::get_main_window(),
                metadb_io_v2::op_flag_silent | metadb_io_v2::op_flag_no_errors | metadb_io_v2::op_flag_background,
                nullptr);
        }
    }
};

// Completes a task whose call threw, a hop later as every completion: failed,
// or cancelled when the host cancelled in between.
template <class Delivery>
void failLater(std::shared_ptr<Delivery> delivery) {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (isQuitting()) return;
        guarded("completion", [&] { delivery->done(ts_status_failed, std::string()); });
    });
}

class TidalSourceProvider : public jl_source_provider_v2 {
public:
    GUID get_guid() override { return kTidalSourceGuid; }
    void get_name(pfc::string_base &out) override { out = "TIDAL"; }
    uint32_t get_capabilities() override { return jl_cap_resolve | jl_cap_settings; }
    uint32_t get_kinds() override {
        return jl_kind_bit(jl_kind_track) | jl_kind_bit(jl_kind_album) | jl_kind_bit(jl_kind_artist) |
               jl_kind_bit(jl_kind_playlist);
    }
    jl_context natural_context(jl_entity_kind) override { return jl_context_list; }
    uint32_t debounce_ms() override { return 400; }
    uint32_t search_deadline_ms() override { return 0; }
    uint32_t resolve_deadline_ms() override { return 0; }

    jl_source_state get_state(pfc::string_base &reason) override {
        jl_source_state state = jl_state_ready;
        guarded("get_state", [&] {
            reason = "";  // the host has words for each state
            state = (jl_source_state)engine().state();
        });
        return state;
    }

    void open_settings() override {
        guarded("open_settings", [] { ui_control::get()->show_preferences(kTidalPrefsGuid); });
    }

    jl_source_task::ptr search(const jl_search_query &query, jl_search_sink::ptr sink) override {
        auto delivery = std::make_shared<SearchDelivery>();
        delivery->sink = sink;
        std::shared_ptr<SourceTask> task;
        const bool started = guarded("search", [&] {
            SourceSearchSink out;
            out.page = [delivery](ts_kind kind, const std::vector<TidalEntityView> &rows, uint32_t total) {
                guarded("on_page", [&] { delivery->page(kind, rows, total); });
            };
            out.done = [delivery](ts_status status, const std::string &message) {
                guarded("on_done", [&] { delivery->done(status, message); });
            };
            task = engine().search(stringFrom(query.text), query.kinds, query.limit, std::move(out));
        });
        if (!started) failLater(delivery);
        return fb2k::service_new<TidalSourceTask>(task, cancelOf(delivery));
    }

    jl_source_task::ptr resolve(const jl_entity_ref *refs, size_t count, jl_resolve_notify::ptr notify) override {
        auto delivery = std::make_shared<ResolveDelivery>();
        delivery->notify = notify;
        std::shared_ptr<SourceTask> task;
        const bool started = guarded("resolve", [&] {
            // A track needs only its id, which gives back its row's location.
            NSMutableArray<JLTidalResolveRef *> *wanted = [NSMutableArray arrayWithCapacity:count];
            for (size_t i = 0; i < count; ++i) {
                [wanted addObject:[JLTidalResolveRef refWithKind:(ts_kind)refs[i].kind
                                                      identifier:stringFrom(refs[i].id)]];
            }
            const std::shared_ptr<Prepared> prepared = delivery->prepared;
            task = engine().resolve(wanted,
                [prepared](const ResolvedTracks &tracks, const std::function<bool()> &shouldStop) {
                    if (!guarded("preparing tracks", [&] { prepareTracks(*prepared, tracks, shouldStop); })) {
                        prepared->failed = true;
                    }
                },
                [delivery](ts_status status, const std::string &message) {
                    guarded("on_resolved", [&] { delivery->done(status, message); });
                });
        });
        if (!started) failLater(delivery);
        return fb2k::service_new<TidalSourceTask>(task, cancelOf(delivery));
    }

    // A TIDAL track has one subsong.
    bool related(const char *location, uint32_t, jl_relation relation, jl_entity_kind &kind,
                 pfc::string_base &id) override {
        bool found = false;
        guarded("related", [&] {
            const auto ref = relatedRef((ts_relation)relation, location ? location : "", [](const std::string &trackId) {
                JLTidalTrack *known = [[JLTidalStreamResolver shared] cachedTrackForID:jl::ns(trackId)];
                return known ? known.core : Shared<Track>();
            });
            if (!ref) return;
            id = ref->id.c_str();
            kind = (jl_entity_kind)ref->kind;
            found = true;
        });
        return found;
    }
};

FB2K_SERVICE_FACTORY(TidalSourceProvider);

} // namespace

void shutdownSourceProvider() {
    if (g_engine) g_engine->shutdown();
}

} // namespace tidal
