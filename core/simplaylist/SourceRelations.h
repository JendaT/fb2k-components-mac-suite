//
//  SourceRelations.h
//  foo_simplaylist_mac
//
//  What a search source says of one of its own tracks (unified-search design S50, shared/jl_source_api_v2.h): the
//  relations, the entity such a Show's origin has, and the words for it.
//  - The entity is "<guid>/<kind>/<seed>": the provider's GUID text, "radio", "album" or "artist", and the location of the
//    track it was asked for (relationSeed), never the id the provider gave, which holds for its own resolve() alone. A
//    location has slashes of its own, so an entity is read by its first two (entityParts).
//
//  Integration/SourceHost.mm asks the providers and static_asserts Relation against jl_relation.
//
//  Header-only, no SDK and no Foundation. Tested by tests/SourceRelationsTests.cpp; compiled as plain C++ by
//  Scripts/check_sdk_free.sh through BrowserLinks.h.
//

#pragma once

#include "common/Base.h"

#include <cstddef>
#include <cstdint>
#include <optional>
#include <string>
#include <string_view>

JL_COMPONENT_BEGIN(simplaylist)
namespace SourceRelations {

enum class Relation : uint32_t { Radio = 0, Album, Artist };  // jl_relation's values

inline constexpr std::string_view kRadioKind = "radio";

// The middle of the entity; the album's and the artist's are a container row's own (jl_kind_name).
inline std::string_view relationKind(Relation relation) {
    switch (relation) {
        case Relation::Radio: return kRadioKind;
        case Relation::Album: return "album";
        case Relation::Artist: return "artist";
    }
    return {};
}

// The most of a location an entity takes: an origin is 4096 bytes at most as JSON (jl_router::kMaxOriginBytes), its label
// and query beside it.
inline constexpr size_t kMaxSeedBytes = 1024;

// The bytes of the UTF-8 sequence at text's start; 0 when there is none, or a NUL.
inline size_t sequenceBytes(std::string_view text) {
    if (text.empty() || text[0] == '\0') return 0;
    const unsigned char lead = (unsigned char)text[0];
    const size_t length = lead < 0x80 ? 1 : lead >= 0xC2 && lead < 0xE0 ? 2 : (lead & 0xF0) == 0xE0 ? 3
                          : lead >= 0xF0 && lead < 0xF5 ? 4 : 0;
    if (length == 0 || text.size() < length) return 0;
    for (size_t i = 1; i < length; i++) {
        if (((unsigned char)text[i] & 0xC0) != 0x80) return 0;
    }
    const unsigned char second = length > 1 ? (unsigned char)text[1] : 0;
    if ((lead == 0xE0 && second < 0xA0) || (lead == 0xED && second > 0x9F) || (lead == 0xF0 && second < 0x90) ||
        (lead == 0xF4 && second > 0x8F)) {
        return 0;
    }
    return length;
}

// A location as an entity can hold it: whole when it is UTF-8 with no NUL and within kMaxSeedBytes, else what comes before
// the first byte that isn't, or before the character that would pass the limit.
inline std::string relationSeed(std::string_view location) {
    size_t end = 0;
    while (end < location.size()) {
        const size_t length = sequenceBytes(location.substr(end));
        if (length == 0 || end + length > kMaxSeedBytes) break;
        end += length;
    }
    return std::string(location.substr(0, end));
}

struct EntityParts {
    std::string_view guid;
    std::string_view kind;  // empty for a search's, which is the GUID alone
    std::string_view id;    // may hold slashes
};

// An origin's entity taken apart; views into it.
inline EntityParts entityParts(std::string_view entity) {
    EntityParts parts;
    const size_t first = entity.find('/');
    parts.guid = entity.substr(0, first);
    if (first == std::string_view::npos) return parts;
    const std::string_view rest = entity.substr(first + 1);
    const size_t second = rest.find('/');
    if (second == std::string_view::npos) return parts;
    parts.kind = rest.substr(0, second);
    parts.id = rest.substr(second + 1);
    return parts;
}

// Whether an origin's entity is a radio's, of any provider.
inline bool isRadioEntity(std::string_view entity) {
    const EntityParts parts = entityParts(entity);
    return !parts.guid.empty() && parts.kind == kRadioKind;
}

// The track menu's item: "TIDAL Track Radio". Empty for a provider with no name.
inline std::string radioTitle(std::string_view provider) {
    return provider.empty() ? std::string() : std::string(provider) + " Track Radio";
}

// The Browser's label for it; "Radio" for a track with no title.
inline std::string radioLabel(std::string_view title) {
    return title.empty() ? std::string("Radio") : "Radio: " + std::string(title);
}

// A Show that failed with no word of the provider's.
inline std::string failText(Relation relation, std::string_view provider) {
    return std::string(provider) + " couldn't show this " + std::string(relationKind(relation));
}

}  // namespace SourceRelations
JL_COMPONENT_END
