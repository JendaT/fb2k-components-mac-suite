//
//  SearchHostParams.h
//  foo_simplaylist_mac
//
//  The jl_search element's layout parameters (unified-search design 2.2, U2-1), parsed with PanelHostParams' rules:
//  exact keys, keyword values ASCII case-insensitive, unknown keys ignored, no parameters the
//  defaults. The panel keys are PanelHostParams' own parse; jl_search adds one.
//
//    jl_browser  embedded, none    embedded: below the field and strip, a SimPlaylist panel bound to role:browser. none:
//                                  field and strip only, for a layout that has its own Browser panel. Anything else is
//                                  embedded.
//    jl_style    list, rows, grid  passed to the embedded Browser
//    jl_chrome   full, minimal,    the strip's border (shown unless none), and the embedded Browser's jl_chrome at most
//                none              minimal: none becomes minimal there, so its band and the band's texts stay (S18)
//    jl_host, jl_slot              as SimPlaylist reads them, passed to the embedded Browser (jl_host=shell gives it a
//                                  transparent background)
//
//  A jl_bind on a jl_search line is ignored: the embedded Browser is always role:browser.
//
//  No SDK. Tested by tests/SearchHostParamsTests.cpp.
//

#pragma once

#include "PanelHostParams.h"
#include "common/Host.h"

#include <string>
#include <utility>
#include <vector>

JL_COMPONENT_BEGIN(simplaylist)

enum class SearchBrowser { Embedded, None };

struct SearchHostParams {
    PanelHostParams panel;  // jl_host, jl_slot, jl_chrome and jl_style as a panel reads them
    SearchBrowser browser = SearchBrowser::Embedded;
};

// The strip's border: shown unless jl_chrome=none.
bool showsStripBorder(const SearchHostParams &params);

// The embedded Browser's layout parameters, in this order: jl_bind=role:browser, jl_chrome (full, or minimal for minimal
// and none), then jl_style, jl_host=shell and jl_slot when the element has them. Empty for jl_browser=none.
std::vector<std::pair<std::string, std::string>> embeddedPanelParameters(const SearchHostParams &params);

// One line for the probe's notes: "browser=embedded shell=0 slot=- chrome=full style=-", as describe(PanelHostParams)
// writes the panel's fields; style is list, rows, grid or '-'.
std::string describe(const SearchHostParams &params);

SearchHostParams parseSearchHostParams(const HostParameters &parameters);

JL_COMPONENT_END
