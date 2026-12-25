//
//  WidgetLinks.h
//  foo_jl_scrobble_mac
//
//  The pages at last.fm that open from the widget
//

#pragma once

#include "scrobble/WidgetTypes.h"

JL_COMPONENT_BEGIN(scrobble)

/// http or https
bool isWebUrl(std::string_view url);

/// The user's library: what the widget's chart shows, too
std::string libraryUrl(std::string_view user, ChartPeriod period, ChartKind kind);

/// The item's own page, or the one its names lead to; "" without names
std::string pageOf(const ChartItem& item);

JL_COMPONENT_END
