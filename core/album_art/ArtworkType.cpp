#include "album_art/ArtworkType.h"
#include "common/Text.h"

JL_COMPONENT_BEGIN(album_art)

const char* artworkTypeName(ArtworkType type) {
    switch (type) {
        case ArtworkType::Front:  return "Front Cover";
        case ArtworkType::Back:   return "Back Cover";
        case ArtworkType::Disc:   return "Disc";
        case ArtworkType::Icon:   return "Icon";
        case ArtworkType::Artist: return "Artist";
        default:                  return "Unknown";
    }
}

ArtworkType parseArtworkType(std::string_view s) {
    constexpr std::pair<std::string_view, ArtworkType> kNames[] = {
        {"front", ArtworkType::Front}, {"front_cover", ArtworkType::Front}, {"cover_front", ArtworkType::Front},
        {"back", ArtworkType::Back},   {"back_cover", ArtworkType::Back},   {"cover_back", ArtworkType::Back},
        {"disc", ArtworkType::Disc},   {"cd", ArtworkType::Disc},           {"media", ArtworkType::Disc},
        {"icon", ArtworkType::Icon},   {"album_icon", ArtworkType::Icon},
        {"artist", ArtworkType::Artist}, {"artist_picture", ArtworkType::Artist},
    };
    for (const auto& [name, type] : kNames) {
        if (text::equalsAsciiCase(s, name)) return type;
    }
    return ArtworkType::Front;
}

JL_COMPONENT_END
