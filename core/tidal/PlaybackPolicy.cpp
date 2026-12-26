//
//  PlaybackPolicy.cpp
//

#include "tidal/PlaybackPolicy.h"

#include "common/Numbers.h"
#include "tidal/URLUtils.h"

#include <algorithm>
#include <cstddef>

JL_COMPONENT_BEGIN(tidal)

std::string withoutQuery(std::string_view address) { return std::string(address.substr(0, address.find_first_of("?#"))); }

std::string withoutSignatures(std::string_view message) {
    const auto endsAddress = [](char c) { return (c >= 0 && c <= ' ') || std::string_view("\"<>`").find(c) != std::string_view::npos; };
    std::string out;
    std::size_t word = 0;  // where in `out` the one begins that is being read
    for (std::size_t i = 0; i < message.size(); ++i) {
        if (message[i] == '?' && out.size() > word) {
            const auto end = static_cast<std::size_t>(std::find_if(message.begin() + static_cast<std::ptrdiff_t>(i), message.end(), endsAddress) - message.begin());
            const std::string_view query = message.substr(i, end - i);
            if (query.find('=') != std::string_view::npos || (query.size() > 1 && out.find("://", word) != std::string::npos)) {
                i = end - 1;
                continue;
            }
        }
        out += message[i];
        if (endsAddress(message[i])) word = out.size();
    }
    return out;
}

DecoderHints decoderHints(std::string_view address, const OptionalText &codec) {
    DecoderHints out;
    std::string name = withoutQuery(address);
    if (const auto slash = name.find_last_of('/'); slash != std::string::npos) name.erase(0, slash + 1);
    if (const auto dot = name.find_last_of('.'); dot != std::string::npos && dot + 1 < name.size()) out.fileName = "track" + name.substr(dot);

    if (codec == "FLAC" || codec == "MQA") out.contentType = "audio/flac";  // MQA is encoded in a FLAC container
    else if (codec == "AAC" || codec == "MP4A") out.contentType = "audio/mp4";
    else if (codec == "EAC3") out.contentType = "audio/eac3";

    out.otherFileNames = {"track.m4a", "track.mp4", "track.flac"};
    return out;
}

bool isInSegments(const PlaybackInfo &info, bool isDashEnabled) {
    return isDashEnabled && info.dashSegmentCount > 0 && !info.dashMediaTemplate.value_or("").empty();
}

OptionalText logicalAddress(const PlaybackInfo &info, bool isInSegments) {
    if (info.streamUrl || !isInSegments) return info.streamUrl;
    constexpr std::string_view number = "$Number$";
    std::string out = *info.dashMediaTemplate;
    for (std::size_t at = 0; (at = out.find(number, at)) != std::string::npos; ++at) out.replace(at, number.size(), "0");
    return out;
}

bool canStartEarly(const PlaybackInfo &info) { return info.codec == "FLAC"; }

const char *assembledContentType(const OptionalText &codec) {
    if (codec == "FLAC") return "audio/x-flac";
    if (codec == "EAC3") return "audio/eac3";
    return "audio/mp4";
}

bool isPreviewSize(std::uint64_t bytes) { return bytes > 0 && bytes < 500 * 1024; }

bool isCutOff(double declaredSeconds, double playedSeconds) { return declaredSeconds > 30.0 && playedSeconds < declaredSeconds - 5.0; }

bool isExpiredLink(std::string_view error) { return error.find("403") != std::string_view::npos || error.find("Forbidden") != std::string_view::npos; }

std::string streamLine(const std::string &trackId, const PlaybackInfo &info) {
    // Host and file name only: the full address has secrets.
    const std::string address = info.streamUrl.value_or("");
    return "Stream open: track=" + trackId + " codec=" + info.codec.value_or("(nil)") + " quality=" + info.qualityDescription() +
           " host=" + (info.streamUrl ? loggedHost(address) : "?") + " file=" + (info.streamUrl ? loggedFileName(address) : "") +
           " urlLen=" + std::to_string(address.size());
}

std::string sizeLine(std::uint64_t bytes) {
    return "Stream file size: " + std::to_string(bytes) + " bytes (~" + num::fixed(static_cast<double>(bytes) / 1024.0, 1) + " kB)";
}

std::string assembledLine(const PlaybackInfo &info, std::size_t bytes) {
    return "DASH ready: " + std::to_string(info.dashSegmentCount) + " segments → " + std::to_string(bytes) + " bytes (~" +
           num::fixed(static_cast<double>(bytes) / (1024.0 * 1024.0), 1) + " MB)";
}

std::string cutOffLine(double playedSeconds, double declaredSeconds) {
    return "Premature EOF: played " + num::fixed(playedSeconds, 1) + "s of " + num::fixed(declaredSeconds, 0) +
           "s declared — track was truncated (preview clip or stream cut off)";
}

JL_COMPONENT_END
