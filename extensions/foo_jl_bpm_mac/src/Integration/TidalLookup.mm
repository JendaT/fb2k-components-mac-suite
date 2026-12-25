//
//  TidalLookup.mm
//  foo_jl_bpm_mac
//
//  The catalogue lookup of foo_jl_tidal (shared/jl_tidal_api.h) as
//  core/bpm/fb2k/Platform.h has it.
//

#include "../fb2k_sdk.h"

#include "bpm/fb2k/Platform.h"
#include "../../../../shared/jl_tidal_api.h"

JL_COMPONENT_BEGIN(bpm)

namespace {

TidalAnswer answerOf(const jl_tidal_track_facts &facts) {
    using Status = TidalAnswer::Status;
    return { facts.status == jl_tidal_status_found         ? Status::Found
             : facts.status == jl_tidal_status_unavailable ? Status::Unavailable
                                                           : Status::NotFound,
             facts.match == jl_tidal_match_track_id || facts.match == jl_tidal_match_isrc, facts.bpm };
}

class LookupNotify : public jl_tidal_lookup_notify {
public:
    explicit LookupNotify(std::shared_ptr<TidalReceiver> receiver) : m_receiver(std::move(receiver)) {}

    void on_item(const metadb_handle_ptr &item, const jl_tidal_track_facts &facts) override { m_receiver->answer(item, answerOf(facts)); }
    void on_done() override { m_receiver->done(); }
    bool is_cancelled() override { return m_receiver->cancelled(); }

private:
    std::shared_ptr<TidalReceiver> m_receiver;
};

class Lookup final : public TidalLookup {
public:
    explicit Lookup(jl_tidal_lookup::ptr service) : m_service(std::move(service)) {}

    std::optional<TidalAnswer> cached(const metadb_handle_ptr &item) override {
        jl_tidal_track_facts facts;
        if (!m_service->get_cached(item, facts)) return std::nullopt;
        return answerOf(facts);
    }
    void lookup(metadb_handle_list_cref items, std::shared_ptr<TidalReceiver> receiver) override {
        m_service->lookup(items, fb2k::service_new<LookupNotify>(std::move(receiver)));
    }

private:
    jl_tidal_lookup::ptr m_service;
};

} // namespace

std::shared_ptr<TidalLookup> tidalLookup() {
    jl_tidal_lookup::ptr service;
    if (!fb2k::std_api_try_get(service)) return nullptr;
    return std::make_shared<Lookup>(std::move(service));
}

JL_COMPONENT_END
