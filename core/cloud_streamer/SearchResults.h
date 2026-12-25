//
//  SearchResults.h
//  cloud_streamer
//
//  What yt-dlp and Mixcloud found, as the search's outcome
//

#pragma once

#include "cloud_streamer/CloudSearchDispatcher.h"
#include "cloud_streamer/MixcloudAPI.h"
#include "cloud_streamer/YtDlpWrapper.h"

JL_COMPONENT_BEGIN(cloud_streamer)

SearchOutcome outcomeOf(const YtDlpSearchResult& result);
SearchOutcome outcomeOf(const MixcloudSearchResult& result);

JL_COMPONENT_END
