//
//  DeadbeefPlaylists.cpp
//  foo_plorg
//

#include "plorg/DeadbeefPlaylists.h"

#include "common/Numbers.h"
#include "common/Text.h"
#include "plorg/PlainSearch.h"

#include <cstddef>

JL_COMPONENT_BEGIN(plorg)

std::map<int64_t, std::string> deadbeefNames(std::string_view config) {
    static constexpr std::string_view kKey = "playlist.tab.";
    std::map<int64_t, std::string> out;
    for (const std::string_view line : splitLines(config)) {
        if (!line.starts_with(kKey)) continue;
        const auto space = findIn(line, " ");
        if (!space) continue;
        out[num::leadingInt(line.substr(kKey.size(), *space - kKey.size()))] = line.substr(*space + 1);
    }
    return out;
}

// The rest of the format isn't read: a track's location is found by its key,
// ":URI" with its length before it, and two bytes of length and the value after.
std::vector<std::string> deadbeefTracks(ByteView dbpl, const std::string &path, path::Style style, Log &log) {
    static constexpr std::string_view kKey{"\x04\0:URI", 6};
    std::vector<std::string> out;
    if (dbpl.size() < 12) return out;
    const std::string_view data(reinterpret_cast<const char *>(dbpl.data()), dbpl.size());
    if (!data.starts_with("DBPL")) {
        log.line("Invalid DBPL magic in file: " + path);
        return out;
    }
    const auto number = [&](size_t at, size_t bytes) {
        uint32_t n = 0;
        while (bytes-- > 0) n = (n << 8) | dbpl[at + bytes];
        return n;
    };
    const std::string expected = std::to_string(number(6, 4));
    log.line("DBPL header says " + expected + " tracks");

    bool malformed = false;
    for (size_t at = 10; at + 8 < data.size(); at++) {
        if (!data.substr(at).starts_with(kKey)) continue;
        const size_t length = number(at + kKey.size(), 2), start = at + kKey.size() + 2;
        if (length == 0 || length >= 4096 || start + length > data.size()) {
            if (!malformed) log.line("Skipped malformed :URI entries in DBPL file: " + path);
            malformed = true;
            continue;
        }
        const std::string_view value = data.substr(start, length);
        if (auto track = path::isAbsolute(value, style) ? text::decodeLikeNSString(value) : std::nullopt) out.push_back(*std::move(track));
        at = start + length - 1;
    }
    log.line("Parsed " + std::to_string(out.size()) + " paths from DBPL (expected " + expected + ")");
    return out;
}

JL_COMPONENT_END
