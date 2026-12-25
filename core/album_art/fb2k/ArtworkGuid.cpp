#include "album_art/fb2k/ArtworkGuid.h"

JL_COMPONENT_BEGIN(album_art)

GUID artworkGuid(ArtworkType type) {
    switch (type) {
        case ArtworkType::Back:   return album_art_ids::cover_back;
        case ArtworkType::Disc:   return album_art_ids::disc;
        case ArtworkType::Icon:   return album_art_ids::icon;
        case ArtworkType::Artist: return album_art_ids::artist;
        default:                  return album_art_ids::cover_front;
    }
}

ArtworkType artworkTypeOf(const GUID& guid) {
    for (int i = 0; i < static_cast<int>(ArtworkType::Count); ++i) {
        const auto type = static_cast<ArtworkType>(i);
        if (guid == artworkGuid(type)) return type;
    }
    return ArtworkType::Front;
}

JL_COMPONENT_END
