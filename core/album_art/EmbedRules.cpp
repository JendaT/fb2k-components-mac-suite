#include "album_art/EmbedRules.h"
#include "common/Text.h"

#include <algorithm>

JL_COMPONENT_BEGIN(album_art)

bool formatTakesArtwork(const std::optional<std::string>& file, path::Style style) {
    if (!file) return false;
    constexpr std::string_view kWithout[] = {"wav", "aiff", "aif", "pcm", "raw"};
    const std::string extension = text::lowerAscii(path::extension(*file, style));
    return std::find(std::begin(kWithout), std::end(kWithout), extension) == std::end(kWithout);
}

std::optional<EmbedReport> embedRefusal(const std::optional<std::string>& file, path::Style style) {
    if (!file) return EmbedReport{EmbedOutcome::FileNotWritable, "No file URL available"};
    if (formatTakesArtwork(file, style)) return std::nullopt;
    return EmbedReport{EmbedOutcome::FormatNotSupported,
                       text::upper(path::extension(*file, style)) + " files do not support embedded artwork"};
}

EmbedReport embedNotEncoded() { return {EmbedOutcome::EncodeFailed, "Failed to encode image as JPEG"}; }

ArtworkType embeddedAs(RemoteType type) {
    switch (type) {
        case RemoteType::Front:   return ArtworkType::Front;
        case RemoteType::Back:    return ArtworkType::Back;
        case RemoteType::Disc:    return ArtworkType::Disc;
        case RemoteType::Icon:    return ArtworkType::Icon;
        case RemoteType::Artist:  return ArtworkType::Artist;
        case RemoteType::Booklet:
        case RemoteType::Other:   return ArtworkType::Front;
    }
    return ArtworkType::Front;
}

JL_COMPONENT_END
