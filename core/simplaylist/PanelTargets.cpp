//
//  PanelTargets.cpp
//  foo_simplaylist_mac
//

#include "PanelTargets.h"

#include <algorithm>

JL_COMPONENT_BEGIN(simplaylist)

namespace {

constexpr size_t kLongestNoted = 64;

// Cut at a character's start.
std::string cutShort(const std::string &typed) {
    size_t cut = std::min(typed.size(), kLongestNoted);
    while (cut > 0 && cut < typed.size() && (static_cast<unsigned char>(typed[cut]) & 0xC0) == 0x80) cut--;
    return typed.substr(0, cut);
}

}  // namespace

PanelTarget panelTarget(const PanelHostParams &params, PlaylistHost &host,
                        std::function<std::optional<PlaylistRef>(PanelRole)> find) {
    PanelTarget made;
    switch (params.bind) {
        case PanelBindKind::Active: break;
        case PanelBindKind::Guid:
            if (params.bindRef) made.target = std::make_unique<GuidTarget>(host, *params.bindRef);
            break;
        case PanelBindKind::Browser:
        case PanelBindKind::NowPlaying: {
            made.panelRole = params.bind == PanelBindKind::Browser ? PanelRole::Browser : PanelRole::NowPlaying;
            auto target = std::make_unique<RoleTarget>([find = std::move(find), role = made.panelRole] { return find(role); });
            made.role = target.get();
            made.target = std::move(target);
            break;
        }
        case PanelBindKind::Unknown:
            made.note = "[SimPlaylist] jl_bind=" + cutShort(params.bindText) +
                        " isn't guid:{8-4-4-4-12 hex}; the panel shows the active playlist";
            break;
    }
    return made;
}

JL_COMPONENT_END
