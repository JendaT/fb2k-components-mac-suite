#include "biography/ImageReplies.h"
#include "biography/ApiConstants.h"
#include "biography/MusicBrainzReply.h"
#include "biography/Names.h"
#include "biography/ReplyValues.h"
#include "common/Text.h"
JL_COMPONENT_BEGIN(biography)
namespace {
std::string idIn(const Json& object, std::string_view key) {       // a number or a text of digits
    const std::int64_t id = countIn(object, key).value_or(0);
    return id > 0 ? std::to_string(id) : std::string();
}
}

AudioDbArtist audioDbArtist(const Json& artist) {
    using enum ArtistImageType;
    constexpr std::pair<std::string_view, std::string_view> languages[] = {
        {"EN", "en"}, {"DE", "de"}, {"FR", "fr"}, {"CN", "zh"}, {"IT", "it"}, {"JP", "ja"}, {"RU", "ru"}, {"ES", "es"}, {"PT", "pt"},
        {"SE", "sv"}, {"NL", "nl"}, {"HU", "hu"}, {"NO", "no"}, {"IL", "he"}, {"PL", "pl"}};
    constexpr std::pair<std::string_view, ArtistImageType> kinds[] = {
        {"strArtistFanart", Background}, {"strArtistFanart2", Background}, {"strArtistFanart3", Background}, {"strArtistFanart4", Background},
        {"strArtistThumb", Thumbnail}, {"strArtistLogo", Logo}, {"strArtistWideThumb", Thumbnail}, {"strArtistBanner", Banner},
        {"strArtistCutout", Thumbnail}, {"strArtistClearart", Logo}};
    const std::string id = idIn(artist, "idArtist");
    const Credit credit{.pageUrl = id.empty() ? std::string() : "https://www.theaudiodb.com/artist/" + id};
    AudioDbArtist out;
    if (const std::string* mbid = textIn(artist, "strMusicBrainzID"); mbid && isMusicBrainzId(*mbid)) out.mbid = text::lower(*mbid);
    for (const auto& [suffix, language] : languages) {
        const std::string* said = textIn(artist, "strBiography" + std::string(suffix));
        const std::string_view text = said ? text::trim(*said) : std::string_view();
        if (!text.empty()) out.texts.push_back({.source = BiographySource::AudioDb, .language = std::string(language), .text = std::string(text), .credit = credit});
    }
    for (const auto& [key, type] : kinds) {
        const std::string* address = textIn(artist, key);
        if (!address || address->empty()) continue;
        const auto url = url::cleanLikeNSURL(*address);
        if (!url) continue;
        ArtistImage image{.url = *url, .thumbnailUrl = {}, .type = type, .source = BiographySource::AudioDb, .originalSize = {}, .credit = credit};
        if (type == Background) image.thumbnailUrl = url::cleanLikeNSURL(*address + "/preview");
        out.images.push_back(std::move(image));
    }
    return out;
}

std::vector<ArtistImage> fanartTvImages(const Json& reply, const std::string& mbid) {
    using enum ArtistImageType;
    constexpr std::pair<std::string_view, ArtistImageType> kinds[] = {
        {"artistbackground", Background}, {"artistthumb", Thumbnail}, {"hdmusiclogo", Logo}, {"musiclogo", Logo}, {"musicbanner", Banner}};
    std::vector<ArtistImage> images;
    for (const auto& [key, type] : kinds) {
        const Json::Array* items = arrayIn(reply, key);
        if (!items) continue;
        for (const Json& item : *items) {
            const std::string* address = textIn(item, "url");
            if (!address || address->empty()) continue;
            if (const auto url = url::cleanLikeNSURL(*address))
                images.push_back({.url = *url, .thumbnailUrl = {}, .type = type, .source = BiographySource::FanartTv,
                                  .likes = countIn(item, "likes").value_or(0), .originalSize = {},
                                  .credit = {.pageUrl = "https://fanart.tv/artist/" + mbid + "/"}});
        }
    }
    return images;
}

const Json* deezerNamesake(const Json& results, std::string_view asked) {
    const Json::Array* all = results.asArray();
    if (!all) return nullptr;
    const Json* best = nullptr;
    std::pair<std::int64_t, NameMatch> most;
    for (const Json& one : *all) {
        const std::string* name = textIn(one, "name");
        const std::pair its(countIn(one, "nb_fan").value_or(0), name ? matchNames(*name, asked) : NameMatch::None);
        if (its.second >= NameMatch::Folded && (!best || its > most)) { best = &one; most = its; }
    }
    return best;
}

DeezerArtist deezerArtist(const Json& artist) {
    DeezerArtist out{.id = idIn(artist, "id"), .images = {}};
    const auto orSmaller = [&](std::string_view key, const std::string* smaller) {
        const std::string* address = textIn(artist, key);
        return address && !address->empty() ? address : smaller;
    };
    const std::string* big = orSmaller("picture_big", orSmaller("picture_medium", nullptr));
    const std::string* largest = orSmaller("picture_xl", big);
    if (!largest || text::find(*largest, kDeezerPlaceholderHash, 0)) return out;
    const auto url = url::cleanLikeNSURL(*largest);
    if (!url) return out;
    out.images.push_back({.url = *url, .thumbnailUrl = big ? url::cleanLikeNSURL(*big) : std::nullopt, .type = ArtistImageType::Thumbnail, .source = BiographySource::Deezer,
                          .originalSize = {1000, 1000}, .credit = {.pageUrl = out.id.empty() ? std::string() : "https://www.deezer.com/artist/" + out.id}});
    return out;
}
JL_COMPONENT_END
