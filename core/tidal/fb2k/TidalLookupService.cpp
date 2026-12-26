//
//  TidalLookupService.cpp
//

#include "tidal/fb2k/TidalLookupService.h"

#include "common/Text.h"
#include "tidal/fb2k/TidalHost.h"

JL_COMPONENT_BEGIN(tidal)

LookupEngine &lookupEngine() {
    // Never destroyed: a static destructor would run after foobar2000's
    // services are gone.
    static auto *const engine = [] {
        const TidalPlatform &platform = component().platform;
        return new LookupEngine({.api = platform.api,
                                 .executor = platform.executor,
                                 .clock = platform.clock,
                                 .file = platform.lookupCacheFile,
                                 .isAuthenticated = platform.isAuthenticated});
    }();
    return *engine;
}

namespace {

/// Empty if there is none or it is no UTF-8: TIDAL isn't searched for a damaged
/// name.
std::string tagText(const char *s) { return s ? text::decodeLikeNSString(s).value_or("") : ""; }

LookupItem itemOf(const metadb_handle_ptr &handle) {
    LookupItem item{.path = handle->get_path()};
    metadb_info_container::ptr info;
    if (!handle->get_info_ref(info)) return item;
    const file_info &tags = info->info();
    item.hasInfo = true;
    item.isrc = tagText(tags.meta_get("ISRC", 0));
    const t_size artists = tags.meta_get_count_by_name("ARTIST");
    for (t_size i = 0; i < artists; ++i) item.artists.push_back(tagText(tags.meta_get("ARTIST", i)));
    item.title = tagText(tags.meta_get("TITLE", 0));
    item.length = tags.get_length();
    return item;
}

jl_tidal_track_facts sdkFacts(const TrackFacts &facts) {
    jl_tidal_track_facts out;
    out.status = static_cast<jl_tidal_lookup_status>(facts.status);
    out.match = static_cast<jl_tidal_match>(facts.match);
    out.bpm = facts.bpm;
    out.key = facts.key.c_str();
    out.tidal_track_id = facts.trackId.c_str();
    return out;
}

class LookupService : public jl_tidal_lookup {
public:
    explicit LookupService(std::function<LookupEngine &()> engine) : engine_(std::move(engine)) {}

    bool get_cached(const metadb_handle_ptr &item, jl_tidal_track_facts &out) override {
        if (item.is_empty()) return false;
        const auto facts = engine_().cached(itemOf(item));
        if (facts) out = sdkFacts(*facts);
        return facts.has_value();
    }

    void lookup(metadb_handle_list_cref items, jl_tidal_lookup_notify::ptr notify) override {
        // Off-contract caller: marshal rather than race the queue.
        if (!core_api::is_main_thread()) {
            fb2k::inMainThread([engine = engine_, items = metadb_handle_list(items), notify] { ask(engine(), items, notify); });
            return;
        }
        ask(engine_(), items, notify);
    }

private:
    static void ask(LookupEngine &engine, metadb_handle_list_cref items, const jl_tidal_lookup_notify::ptr &notify) {
        if (notify.is_empty()) return;
        const auto handles = std::make_shared<const metadb_handle_list>(items);
        engine.lookup({.count = handles->get_count(),
                       .item = [handles](std::size_t i) { return itemOf((*handles)[i]); },
                       .answer = [handles, notify](std::size_t i, const TrackFacts &facts) { notify->on_item((*handles)[i], sdkFacts(facts)); },
                       .finish = [notify] { notify->on_done(); },
                       .isCancelled = [notify] { return notify->is_cancelled(); }});
    }

    const std::function<LookupEngine &()> engine_;
};

class tidal_lookup_impl : public LookupService {
public:
    tidal_lookup_impl() : LookupService(lookupEngine) {}
};

FB2K_SERVICE_FACTORY(tidal_lookup_impl);

}

jl_tidal_lookup::ptr makeLookupService(LookupEngine &engine) {
    return new service_impl_t<LookupService>([&engine]() -> LookupEngine & { return engine; });
}

JL_COMPONENT_END
