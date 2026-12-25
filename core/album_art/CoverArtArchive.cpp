#include "album_art/CoverArtArchive.h"
#include "common/Text.h"
#include "common/Url.h"

#include <algorithm>

JL_COMPONENT_BEGIN(album_art)

namespace {

bool contains(std::string_view s, std::string_view part) { return text::find(s, part, 0).has_value(); }

bool isTrue(const Json& image, std::string_view key) {
    const Json* value = image.find(key);
    return value && value->asBool().value_or(false);
}

// The archive's own flags count first, then the last type that is known.
void readTypes(const Json& image, RemoteArtwork& out) {
    out.type = RemoteType::Other;
    for (const Json& given : arrayIn(image, "types")) {
        const auto name = textOf(given);
        if (!name) continue;
        const std::string type = text::lower(*name);
        if (type == "front") out.type = RemoteType::Front;
        else if (type == "back") out.type = RemoteType::Back;
        else if (type == "medium" || contains(type, "disc") || contains(type, "cd")) out.type = RemoteType::Disc;
        else if (type == "booklet") out.type = RemoteType::Booklet;
        else if (contains(type, "poster") || contains(type, "liner") || contains(type, "obi") || contains(type, "sticker")) out.variants.push_back(*name);
    }
    if (isTrue(image, "front")) out.type = RemoteType::Front;
    else if (isTrue(image, "back")) out.type = RemoteType::Back;
}

// The one of about 500 pixels, else the next that is there. If that isn't text, the picture itself.
std::string thumbnailOf(const Json& image, const std::string& full) {
    const Json* all = image.find("thumbnails");
    if (!all) return full;
    const Json* chosen = nullptr;
    for (const char* size : {"500", "250", "large"}) if (!chosen) chosen = all->find(size);
    return (chosen ? textOf(*chosen) : std::nullopt).value_or(full);
}

// The archive names its pictures with http://, which the Mac doesn't load, and serves them with https:// as well.
std::optional<std::string> linkOf(std::string_view given) {
    std::optional<std::string> link = url::cleanLikeNSURL(given);
    const auto parts = link ? url::splitLikeNSURL(*link) : std::nullopt;
    if (!parts || parts->port || !text::equalsAsciiCase(parts->scheme, "http")) return link;
    const std::string host = "." + text::lowerAscii(parts->host);
    if (host.ends_with(".coverartarchive.org") || host.ends_with(".archive.org")) link->replace(0, 4, "https");
    return link;
}

}  // namespace

std::vector<RemoteArtwork> coverArtArchiveArtwork(std::string_view reply) {
    std::vector<RemoteArtwork> out;
    const Json json = jsonObject(reply);
    for (const Json& image : arrayIn(json, "images")) {
        const auto full = textIn(image, "image");
        if (!full || !isTrue(image, "approved")) continue;
        RemoteArtwork artwork{.sourceId = "caa", .sourceName = "Cover Art Archive",
                              .thumbnailUrl = linkOf(thumbnailOf(image, *full)), .fullUrl = linkOf(*full),
                              .resolution = {}, .imageHash = {}, .variants = {}};
        readTypes(image, artwork);
        if (const auto comment = textIn(image, "comment")) artwork.variants.push_back(*comment);
        out.push_back(std::move(artwork));
    }
    return out;
}

void CoverArtArchive::begin(const TrackInfo& track) {
    const std::optional<std::string> tagged = track.releaseGroupId && isReleaseId(*track.releaseGroupId) ? track.releaseGroupId : std::nullopt;
    waitingFor_ = MusicBrainz::kName;
    musicBrainz_->lookup(track, left(), running(), [this, weak = weak_from_this(), tagged](std::vector<Release> releases, std::optional<SourceError> error) {
        const auto self = weak.lock();
        if (!self) return;
        waitingFor_.clear();
        std::vector<std::string> urls;
        std::optional<std::string> group = tagged;
        for (const Release& release : releases) {
            if (urls.size() == kMostReleases) break;
            const bool grouped = release.groupId && isReleaseId(*release.groupId);
            if (!isReleaseId(release.id) || (tagged && grouped && !text::equalsAsciiCase(*release.groupId, *tagged))) continue;
            urls.push_back("https://coverartarchive.org/release/" + release.id);
            if (!group && grouped) group = release.groupId;
        }
        if (group) urls.push_back("https://coverartarchive.org/release-group/" + *group);
        if (urls.empty() && !error) error = SourceError{ArtworkError::InvalidMetadata, "Invalid MusicBrainz release ID"};
        askNext(std::move(urls), std::move(error));
    });
}

void CoverArtArchive::askNext(std::vector<std::string> urls, std::optional<SourceError> error) {
    if (urls.empty()) {
        end(std::move(error));
        return;
    }
    HttpRequest request;
    request.url = urls.front();
    request.headers = {{"Accept", "application/json"}};
    urls.erase(urls.begin());
    ask(std::move(request), [this, urls = std::move(urls), error = std::move(error)](const SourceReply& reply) {
        const std::optional<SourceError> failure = !reply.error && reply.status == 404 ? std::nullopt : failureOf(reply, "CAA");   // 404: it has no pictures
        if (failure) {
            // Only this release's reply may be broken. If the archive can't be reached or is busy, the next won't do better.
            askNext(failure->code == ArtworkError::ApiError ? urls : std::vector<std::string>(), failure);
            return;
        }
        std::vector<RemoteArtwork> artwork = coverArtArchiveArtwork(reply.text());
        const bool front = std::ranges::any_of(artwork, [](const RemoteArtwork& a) { return a.type == RemoteType::Front; });
        found_.insert(found_.end(), std::make_move_iterator(artwork.begin()), std::make_move_iterator(artwork.end()));
        if (front) end();
        else askNext(urls, error);
    });
}

JL_COMPONENT_END
