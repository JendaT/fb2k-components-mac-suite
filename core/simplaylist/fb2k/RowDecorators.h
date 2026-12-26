//
//  RowDecorators.h
//  foo_simplaylist_mac
//
//  A panel's row and group decorations from the suite's decorator providers (shared/jl_decorator_api.h). The tracks of the
//  rows that come into view are asked about in batches on a lane, each track once, and the answers kept until its tags or
//  the provider change. Also the providers' commands for a context menu.
//
//  Main thread. Providers answer on the lane, and may say on any thread that their answers changed.
//

#pragma once

#include "common/Executor.h"
#include "simplaylist/DecorationRequests.h"
#include "simplaylist/IndexRuns.h"
#include "simplaylist/PanelDecorations.h"
#include "simplaylist/QuitGate.h"

#include "../../../shared/jl_decorator_api.h"

#include <functional>
#include <memory>
#include <string>
#include <unordered_map>
#include <vector>

JL_COMPONENT_BEGIN(simplaylist)

// Where the answers are kept, for the drawing: a DecorationCache, of what the platform draws with.
class DecorationAnswers {
public:
    virtual ~DecorationAnswers() = default;
    virtual size_t entryCount() const = 0;
    virtual bool hasEntry(uintptr_t handle) const = 0;
    virtual std::optional<uintptr_t> handle(int64_t index) const = 0;
    virtual void bind(int64_t index, uintptr_t handle) = 0;
    virtual void set(uintptr_t handle, const RowDecorationData &row) = 0;
    virtual bool isGroupResolved(int64_t group) const = 0;
    virtual void setGroup(int64_t group, const std::optional<GroupDecorationData> &decoration) = 0;
    virtual void clearBindings() = 0;
    virtual void clearGroups() = 0;
    virtual void invalidate(const uintptr_t *handles, size_t count) = 0;
    virtual void invalidateAll() = 0;
};

// An item of the context menu. The platform puts a separator before the first; a disabled one is shown too.
struct DecoratorAction {
    std::string title;
    size_t provider = 0;
    uint32_t id = 0;
    bool enabled = true;
};

class RowDecorators final : public DecorationAsks {
public:
    // The executor and the gate are never destroyed, as a provider's late call still asks them; the rest outlives this.
    // changed: rows in view should be prepared and drawn again.
    struct Host {
        Executor &executor;
        QuitGate &gate;
        DecorationAnswers &answers;
        std::function<void()> changed;
    };
    // Null with no provider, so that a panel does nothing for decorations then.
    static std::unique_ptr<RowDecorators> make(Host host);
    ~RowDecorators() { shutdown(); }
    RowDecorators(const RowDecorators &) = delete;
    RowDecorators &operator=(const RowDecorators &) = delete;

    // The providers' callbacks go, and nobody is asked from here on. The answers stay, for a window that is still
    // drawn, also where a provider said just before or says later that they changed.
    void shutdown();

    // Rows that come into view, at these places of the playlist. Those asked about already cost nothing.
    void prepareTracks(const std::vector<IndexRange> &places, size_t playlist) override;
    // A group's header as it's shown, and its tracks' places.
    void prepareGroup(int64_t group, const std::string &header, IndexRange places, size_t playlist) override;

    // The playlist's content, order or grouping changed: every answer goes, and a screen is one batch.
    void mappingChanged() override;
    // The groups alone changed: the tracks' answers stay. Those on their way are dropped, and the next draw asks again.
    void groupsChanged() override;
    void tagsChanged(metadb_handle_list_cref tracks);

    // What the providers offer for these tracks, which are kept until one is run or the next menu.
    std::vector<DecoratorAction> actions(metadb_handle_list_cref tracks);
    void run(size_t provider, uint32_t action);

private:
    class Listener;
    using Providers = std::vector<jl_row_decorator_provider::ptr>;

    RowDecorators(Host host, Providers providers);
    void forget(metadb_handle_list_cref tracks);

    const Host m_host;
    const std::shared_ptr<Lane> m_lane;
    Providers m_providers;
    Listener *m_listener;
    // The answers go by a handle's address, so a handle is kept as long as its answer, or another could have the address.
    std::unordered_map<uintptr_t, metadb_handle_ptr> m_kept;
    DecorationRequests m_requests;
    metadb_handle_list m_menuTracks;
    LifeToken m_life;
};

JL_COMPONENT_END
