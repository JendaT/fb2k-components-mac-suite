//
//  ScrollAnchorCodec.mm
//  foo_simplaylist_mac
//
//  See ScrollAnchorCodec.h.
//

#include "ScrollAnchorCodec.h"

#include "common/Json.h"
#include "common/Text.h"

#include <cmath>
#include <cstring>

namespace simplaylist {

namespace {

const char kNewPrefix[] = "scroll_anchor.g.";

// Past this, a number in a stored row is damage. Well inside what a double holds exactly.
const double kMaxIndex = 9007199254740992.0;  // 2^53
const double kMaxOffset = 1e9;

// The stored row's JSON object. Rows are written as UTF-8, but UTF-16 has always been read too.
std::optional<jl::Json> readAnchorJson(const std::string &json) {
    const auto byte = [&](size_t i) { return static_cast<unsigned char>(json[i]); };
    std::string text = json;
    if (json.size() >= 2) {
        const bool littleMark = byte(0) == 0xFF && byte(1) == 0xFE;
        const bool bigMark = byte(0) == 0xFE && byte(1) == 0xFF;
        if (littleMark || bigMark || byte(0) == 0 || byte(1) == 0) {
            const bool big = bigMark || (!littleMark && byte(0) == 0);
            std::u16string units;
            for (size_t i = littleMark || bigMark ? 2 : 0; i + 1 < json.size(); i += 2) {
                units += static_cast<char16_t>(big ? byte(i) << 8 | byte(i + 1) : byte(i + 1) << 8 | byte(i));
            }
            text = jl::text::fromUtf16(units);
        }
    }
    const jl::Result<jl::Json> root = jl::parseJson(text);
    if (!root) return std::nullopt;
    return root.value();
}

}  // namespace

std::string encodeScrollAnchor(const ScrollAnchor &anchor) {
    const double offset = std::isfinite(anchor.offset) ? anchor.offset : 0;
    const long long tenths = std::llround(std::fabs(offset) * 10);
    std::string text = "{\"index\":" + std::to_string(anchor.index) + ",\"offset\":";
    if (offset < 0 && tenths != 0) text += '-';
    return text + std::to_string(tenths / 10) + '.' + std::to_string(tenths % 10) + '}';
}

std::optional<ScrollAnchor> decodeScrollAnchor(const std::string &json) {
    const std::optional<jl::Json> root = readAnchorJson(json);
    if (!root) return std::nullopt;

    const jl::Json *index = root->find("index");
    const std::optional<double> indexValue = index ? index->asDouble() : std::nullopt;
    if (!indexValue || !(*indexValue >= 0 && *indexValue < kMaxIndex) || *indexValue != std::floor(*indexValue)) {
        return std::nullopt;
    }

    ScrollAnchor anchor;
    anchor.index = (size_t)*indexValue;
    const jl::Json *offset = root->find("offset");
    const std::optional<double> offsetValue = offset ? offset->asDouble() : std::nullopt;
    if (offsetValue && std::fabs(*offsetValue) < kMaxOffset) anchor.offset = *offsetValue;
    return anchor;
}

std::string scrollAnchorKey(const PlaylistRef &ref) {
    return kNewPrefix + ref.toString();
}

std::optional<PlaylistRef> refOfScrollAnchorKey(const std::string &key) {
    const size_t prefix = std::strlen(kNewPrefix);
    if (key.compare(0, prefix, kNewPrefix) != 0) return std::nullopt;
    return PlaylistRef::parse(key.substr(prefix));
}

std::string v1PlaylistKeyPart(const char *playlistName) {
    std::string part;
    if (!playlistName) return part;
    part.reserve(64);
    for (const char *p = playlistName; *p && part.size() < 64; p++) {
        const char c = *p;
        const bool keep = (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c == '_' || c == '-';
        part += keep ? c : '_';
    }
    return part;
}

std::string v1ScrollAnchorKey(const char *playlistName) {
    return "scroll_anchor." + v1PlaylistKeyPart(playlistName);
}

}  // namespace simplaylist
