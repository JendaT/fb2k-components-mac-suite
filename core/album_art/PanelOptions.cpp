#include "album_art/PanelOptions.h"

JL_COMPONENT_BEGIN(album_art)

PanelOptions panelOptions(const HostParameters& parameters) {
    PanelOptions o;
    if (const auto type = parameters.find("type"); type != parameters.end()) {
        o.type = parseArtworkType(type->second);
        o.typeGiven = !type->second.empty();
    }
    if (const auto view = parameters.find("view"); view != parameters.end()) o.view = view->second;
    o.square = parameters.contains("square");
    o.zoomable = parameters.contains("zoomable");
    o.slot = hostSlot(parameters);
    return o;
}

JL_COMPONENT_END
