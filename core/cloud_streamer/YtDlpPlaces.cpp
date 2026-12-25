#include "cloud_streamer/YtDlpPlaces.h"
#include "common/Text.h"
#include <algorithm>
JL_COMPONENT_BEGIN(cloud_streamer)

YtDlpPlaces macYtDlpPlaces(std::function<std::string()> inheritedPath) {
    return {
        .programs = {"/opt/homebrew/bin/yt-dlp", "/usr/local/bin/yt-dlp"},                          // Homebrew on Apple Silicon, on Intel
        .allowedFolders = {"/opt/homebrew/bin/", "/usr/local/bin/", "/opt/local/bin/"},             // the last is MacPorts
        .toolFolders = {"/opt/homebrew/bin", "/usr/local/bin", "/opt/local/bin"},
        .defaultPath = "/usr/bin:/bin:/usr/sbin:/sbin",
        .separator = ':',
        .inheritedPath = std::move(inheritedPath),
        .style = path::Style::Posix,
    };
}

bool isAllowedPlace(const YtDlpPlaces& places, const std::string& program) {
    if (places.anyFolder) return true;
    return std::any_of(places.allowedFolders.begin(), places.allowedFolders.end(), [&](const std::string& folder) {
        if (places.style == path::Style::Posix) return program.starts_with(folder);
        // Windows takes "/" for "\\", and names that differ in case alone for the same.
        return path::isWithin(text::lower(program), text::lower(folder), places.style);
    });
}

std::string searchPathFor(const YtDlpPlaces& places, const std::string& program) {
    std::string inherited = places.inheritedPath ? places.inheritedPath() : std::string();
    if (inherited.empty()) inherited = places.defaultPath;
    std::vector<std::string> folders;
    const auto add = [&](std::string folder) {
        if (std::find(folders.begin(), folders.end(), folder) == folders.end()) folders.push_back(std::move(folder));
    };
    for (const std::string_view folder : text::split(inherited, std::string(1, places.separator))) add(std::string(folder));
    add(path::parent(program, places.style));
    for (const std::string& folder : places.toolFolders) add(folder);
    std::string out;
    for (size_t i = 0; i < folders.size(); ++i) out += (i ? std::string(1, places.separator) : std::string()) + folders[i];
    return out;
}

JL_COMPONENT_END
