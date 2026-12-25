#pragma once
#include "common/Path.h"
JL_COMPONENT_BEGIN(cloud_streamer)
// Where yt-dlp may be on a system, and what it needs to find its own helpers.
struct YtDlpPlaces {
    std::vector<std::string> programs;                             // looked for in this order while no path is set
    std::vector<std::string> allowedFolders;                       // each with its last separator: a path has to begin with one
    std::vector<std::string> toolFolders;                          // added to PATH
    std::string defaultPath;                                       // for an empty PATH
    char separator = ':';
    std::function<std::string()> inheritedPath;                    // PATH as foobar2000 has it now
    path::Style style = path::kNative;
};
YtDlpPlaces macYtDlpPlaces(std::function<std::string()> inheritedPath);

// PATH for the program. yt-dlp looks there for its JavaScript runtime (deno), which YouTube needs, and an app opened from
// the Finder has no package manager's folder in it. The folders come last, so they never hide a system tool.
std::string searchPathFor(const YtDlpPlaces& places, const std::string& program);
JL_COMPONENT_END
