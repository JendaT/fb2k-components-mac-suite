//
//  BeatGridService.mm
//  foo_jl_bpm_mac
//
//  The jl_beatgrid provider (shared/jl_beatgrid_api.h) in front of
//  core/bpm/fb2k/GridProvider.h, and the components that listen to it.
//

#include "../fb2k_sdk.h"

#include "BeatGridApi.h"
#include "bpm/fb2k/GridProvider.h"
#include "bpm/fb2k/Platform.h"
#include "../../../../shared/jl_beatgrid_api.h"

#include <mutex>
#include <optional>
#include <vector>

JL_COMPONENT_BEGIN(bpm)

namespace {

static_assert(static_cast<uint32_t>(GridStatus::NotAnalysed) == jl_beatgrid::not_analysed &&
              static_cast<uint32_t>(GridStatus::Queued) == jl_beatgrid::queued &&
              static_cast<uint32_t>(GridStatus::Analysing) == jl_beatgrid::analysing &&
              static_cast<uint32_t>(GridStatus::Ready) == jl_beatgrid::ready &&
              static_cast<uint32_t>(GridStatus::Unavailable) == jl_beatgrid::unavailable);

template <class Api, class Value> void copy(const std::vector<Value> &from, pfc::array_t<Api> &to) {
    to.set_size(from.size());
    for (size_t i = 0; i < from.size(); i++) to[i] = apiOf(from[i]);
}

class BeatGridServiceImpl : public jl_beatgrid {
public:
    status_t get_status(const metadb_handle_ptr &item) override { return static_cast<status_t>(gridStatus(item)); }

    bool get(const metadb_handle_ptr &item, jl_beatgrid_summary &out, pfc::array_t<jl_beat_region> &regions,
             pfc::array_t<jl_bar_stat> &bars) override {
        const std::optional<StoredGrid> stored = loadGrid(item);
        if (!stored || !stored->available) return false;
        out = apiOf(stored->summary);
        copy(stored->regions, regions);
        copy(stored->bars, bars);
        return true;
    }

    bool get_sections(const metadb_handle_ptr &item, pfc::array_t<jl_grid_section> &sections,
                      pfc::array_t<jl_bar_stat> &bars) override {
        const std::optional<StoredGrid> stored = loadGrid(item);
        std::vector<SectionRecord> s;
        std::vector<BarStat> b;
        if (!stored || !sectionsOf(*stored, s, b)) return false;
        copy(s, sections);
        copy(b, bars);
        return true;
    }

    void request(const metadb_handle_ptr &item, bool urgent) override { requestGrid(item, urgent); }

    void add_notify(jl_beatgrid_notify::ptr notify) override {
        std::lock_guard<std::mutex> lock(m_mutex);
        m_notifies.push_back(notify);
    }

    void remove_notify(jl_beatgrid_notify::ptr notify) override {
        std::lock_guard<std::mutex> lock(m_mutex);
        for (auto it = m_notifies.begin(); it != m_notifies.end(); ++it) {
            if (*it == notify) {
                m_notifies.erase(it);
                break;
            }
        }
    }

    void notifyReady(const metadb_handle_ptr &item) {
        std::vector<jl_beatgrid_notify::ptr> snapshot;
        {
            std::lock_guard<std::mutex> lock(m_mutex);
            snapshot = m_notifies;
        }
        for (auto &notify : snapshot) notify->on_ready(item);
    }

private:
    std::mutex m_mutex;
    std::vector<jl_beatgrid_notify::ptr> m_notifies;
};

service_factory_single_t<BeatGridServiceImpl> g_gridService;

} // namespace

void notifyGridReady(const metadb_handle_ptr &item) { g_gridService.get_static_instance().notifyReady(item); }

JL_COMPONENT_END
