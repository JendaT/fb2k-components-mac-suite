//
//  PanelTargets.h
//  foo_simplaylist_mac
//
//  The PlaylistTargets a layout's jl_bind gives a panel (p7-design 3.1, D205): GuidTarget for jl_bind=guid:{...}, the
//  playlist with that GUID whichever one is active; RoleTarget for jl_bind=role:browser and role:nowplaying (W14), the
//  play router's playlist for that role. A panel with no jl_bind, jl_bind=active, or a jl_bind that doesn't parse
//  (Unknown) has no target and shows the active playlist, which is today's code path.
//
//  No SDK: GuidTarget asks the panel's PlaylistHost, so tests/PlaylistViewportSessionTests.cpp drives it on the fake host;
//  RoleTarget asks a function the controller gives it, the router's find (tests/RolePanelPlanTests.cpp gives a fake).
//  Main thread only, as the session that asks them is.
//

#pragma once

#include "PanelHostParams.h"
#include "PlaylistHost.h"
#include "PlaylistRef.h"
#include "PlaylistTarget.h"
#include "RolePanelPlan.h"
#include "common/Base.h"

#include <functional>
#include <memory>
#include <optional>
#include <string>
#include <utility>

JL_COMPONENT_BEGIN(simplaylist)

// The playlist with this GUID while the host has it, otherwise none: a removed playlist doesn't come back, as a recycler
// restore or a duplicate gets a new GUID, so a panel bound to it shows an empty list from then on (D205). Nothing is
// cached: each resolve() asks the host, so a removal is seen at the next open, switch or set change. host is the panel's,
// and outlives this.
class GuidTarget final : public PlaylistTarget {
public:
    GuidTarget(PlaylistHost &host, const PlaylistRef &ref) : m_host(host), m_ref(ref) {}

    std::optional<PlaylistRef> resolve() override {
        if (!m_host.exists(m_ref)) return std::nullopt;
        return m_ref;
    }

    const PlaylistRef &ref() const { return m_ref; }

private:
    PlaylistHost &m_host;
    const PlaylistRef m_ref;
};

// The play router's playlist for one role (D211, D212 as K3 has it, K15): what find gives, the role's resolved owner, in
// mode 1; none in mode 0, with nothing read (D226), and none with no owner found. The router's find reads every playlist's
// role property, and the session asks its target at every open, switch and flush, so the answer is kept until
// invalidate(): the controller calls it on a playlist created, removed or moved (-handlePlaylistSetChanged), on the
// router's "browsing changed" event (K4), and after its own ensure. resolve() only reads: the panel's ensure(PanelOpen)
// comes from the controller one hop after its open, never from here (K17).
class RoleTarget final : public PlaylistTarget {
public:
    // The role's playlist now: the router's find in mode 1 as a ref, none in mode 0 or with none found.
    using Find = std::function<std::optional<PlaylistRef>()>;

    explicit RoleTarget(Find find) : m_find(std::move(find)) {}

    std::optional<PlaylistRef> resolve() override {
        if (!m_known) {
            m_ref = m_find ? m_find() : std::nullopt;
            m_known = true;
        }
        return m_ref;
    }

    // The next resolve() asks find again.
    void invalidate() { m_known = false; }

private:
    const Find m_find;
    bool m_known = false;
    std::optional<PlaylistRef> m_ref;
};

// What a panel's jl_bind gives it. A bound panel registers as one with the callbacks.
struct PanelTarget {
    std::unique_ptr<PlaylistTarget> target;  // null: the active playlist
    RoleTarget *role = nullptr;              // target, for a role panel
    PanelRole panelRole = PanelRole::Browser;
    std::string note;  // for the console: a jl_bind that doesn't parse, cut short, as a layout line is the user's own text
};
// host outlives the target. find: the role's playlist now, RoleTarget::Find's.
PanelTarget panelTarget(const PanelHostParams &params, PlaylistHost &host,
                        std::function<std::optional<PlaylistRef>(PanelRole)> find);

JL_COMPONENT_END
