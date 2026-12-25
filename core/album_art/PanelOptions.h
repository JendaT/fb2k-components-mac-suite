#pragma once

#include "album_art/ArtworkType.h"
#include "common/Host.h"

JL_COMPONENT_BEGIN(album_art)

// What a layout says about one panel, and where it sits. A value that is no text comes as an empty one.
struct PanelOptions {
    ArtworkType type = ArtworkType::Front;                         // type=
    bool typeGiven = false;                                        // and not empty: such a panel is Classic unless view= says otherwise
    std::optional<std::string> view;                               // view=, as it was given; HeroSettings.h reads it
    bool square = false, zoomable = false;                         // the name alone counts
    HostSlot slot = HostSlot::Classic;
};
PanelOptions panelOptions(const HostParameters& parameters);

JL_COMPONENT_END
