//
//  ScrollAnchorCodec.mm
//  foo_simplaylist_mac
//
//  See ScrollAnchorCodec.h.
//

#include "ScrollAnchorCodec.h"

#import <Foundation/Foundation.h>

#include <cmath>
#include <cstdio>
#include <cstring>

namespace simplaylist {

namespace {

const char kNewPrefix[] = "scroll_anchor.g.";

// Past this, a number in a stored row is damage. Well inside what a double holds exactly.
const double kMaxIndex = 9007199254740992.0;  // 2^53
const double kMaxOffset = 1e9;

bool isBool(NSNumber *number) {
    return CFGetTypeID((__bridge CFTypeRef)number) == CFBooleanGetTypeID();
}

}  // namespace

std::string encodeScrollAnchor(const ScrollAnchor &anchor) {
    const double offset = std::isfinite(anchor.offset) ? anchor.offset : 0;
    const long long tenths = std::llround(std::fabs(offset) * 10);
    char text[96];
    std::snprintf(text, sizeof(text), "{\"index\":%zu,\"offset\":%s%lld.%lld}", anchor.index,
                  (offset < 0 && tenths != 0) ? "-" : "", tenths / 10, tenths % 10);
    return text;
}

std::optional<ScrollAnchor> decodeScrollAnchor(const std::string &json) {
    @autoreleasepool {
        NSData *data = [NSData dataWithBytes:json.data() length:json.size()];
        id root = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
        if (![root isKindOfClass:[NSDictionary class]]) return std::nullopt;

        NSNumber *index = ((NSDictionary *)root)[@"index"];
        if (![index isKindOfClass:[NSNumber class]] || isBool(index)) return std::nullopt;
        const double indexValue = index.doubleValue;
        if (!(indexValue >= 0 && indexValue < kMaxIndex) || indexValue != std::floor(indexValue)) return std::nullopt;

        ScrollAnchor anchor;
        anchor.index = (size_t)indexValue;
        NSNumber *offset = ((NSDictionary *)root)[@"offset"];
        if ([offset isKindOfClass:[NSNumber class]] && !isBool(offset) && std::fabs(offset.doubleValue) < kMaxOffset) {
            anchor.offset = offset.doubleValue;
        }
        return anchor;
    }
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
