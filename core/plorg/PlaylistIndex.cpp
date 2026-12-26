//
//  PlaylistIndex.cpp
//  foo_plorg
//

#include "plorg/PlaylistIndex.h"

#include "common/Codec.h"
#include "plorg/PlainSearch.h"

JL_COMPONENT_BEGIN(plorg)

bool isPlaylistId(std::string_view s) {
    return s.size() == 36 && Uuid::parse(s);
}

std::optional<IndexLine> parsedIndexLine(std::string_view line) {
    const auto colon = findIn(line, ":");
    if (!colon || !isPlaylistId(line.substr(0, *colon))) return std::nullopt;
    return IndexLine{line.substr(0, *colon), line.substr(*colon + 1)};
}

std::string tracksFile(std::string_view id) {
    return "playlist-" + std::string(id) + ".fplite";
}

std::string propertiesFile(std::string_view id) {
    return "playlist-" + std::string(id) + "-props.sqlite";
}

std::string_view withoutMark(std::string_view text) {
    return text.starts_with("\uFEFF") ? text.substr(3) : text;
}

JL_COMPONENT_END
