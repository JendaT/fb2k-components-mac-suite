//
//  PanelTargets.h
//  foo_simplaylist_mac
//
//  The PlaylistTargets a layout's jl_bind gives a panel (p7-design 3.1, D205): GuidTarget for jl_bind=guid:{...}, the
//  playlist with that GUID whichever one is active. A role bind's RoleTarget comes with the router (W14). A panel with no
//  jl_bind, jl_bind=active, a role bind until then, or a jl_bind that doesn't parse (Unknown) has no target and shows the
//  active playlist, which is today's code path.
//
//  No SDK: GuidTarget asks the panel's PlaylistHost, so Tests/PlaylistViewportSessionTests.mm drives it on the fake host.
//  Main thread only, as the session that asks it is.
//

#pragma once

#include "../Core/PlaylistHost.h"
#include "../Core/PlaylistRef.h"
#include "../Core/PlaylistTarget.h"

#include <optional>

namespace simplaylist {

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

}  // namespace simplaylist
