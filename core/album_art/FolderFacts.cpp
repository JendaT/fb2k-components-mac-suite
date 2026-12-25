#include "album_art/FolderFacts.h"
#include "common/Numbers.h"
#include "common/Text.h"

#include <algorithm>

JL_COMPONENT_BEGIN(album_art)

FileFact fileFact(const std::function<const char*(const char* field)>& firstValue, const std::string& location, double seconds, std::uint32_t tracks) {
    const auto number = [&](std::initializer_list<const char*> names, int unknown) {
        for (const char* name : names) {
            const char* value = firstValue(name);
            if (!value) continue;
            if (const std::int64_t n = num::leadingInt(value); n > 0 && n < 10000) return static_cast<int>(n);   // of "3/12" the 3
        }
        return unknown;
    };
    FileFact f;
    f.location = location;
    f.tracks = tracks;
    f.readable = true;
    f.info = readTrackInfo(firstValue, location.c_str());
    f.disc = number({"DISCNUMBER"}, 1);
    f.number = number({"TRACKNUMBER"}, 0);
    f.year = number({"DATE", "YEAR"}, 0);
    f.seconds = seconds;
    return f;
}

std::string siblingOf(std::string_view location, std::string_view name, path::Style style) {
    const auto end = location.find_last_of(style == path::Style::Windows ? "/\\" : "/");
    if (end == location.npos) return std::string(name);
    return std::string(location.substr(0, name.empty() ? end : end + 1)) + std::string(name);
}

bool isCueSheet(std::string_view location) { return location.size() > 4 && text::equalsAsciiCase(location.substr(location.size() - 4), ".cue"); }

JL_COMPONENT_END
