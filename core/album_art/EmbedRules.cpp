#include "album_art/EmbedRules.h"

JL_COMPONENT_BEGIN(album_art)

std::optional<ArtworkType> embeddedAs(RemoteType type) {
    switch (type) {
        case RemoteType::Front:   return ArtworkType::Front;
        case RemoteType::Back:    return ArtworkType::Back;
        case RemoteType::Disc:    return ArtworkType::Disc;
        case RemoteType::Icon:    return ArtworkType::Icon;
        case RemoteType::Artist:  return ArtworkType::Artist;
        case RemoteType::Booklet:
        case RemoteType::Other:   return std::nullopt;
    }
    return std::nullopt;
}

JL_COMPONENT_END
