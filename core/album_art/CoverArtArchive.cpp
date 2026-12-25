#include "album_art/CoverArtArchive.h"
#include "common/Text.h"
#include "common/Url.h"

JL_COMPONENT_BEGIN(album_art)

namespace {

bool contains(std::string_view s, std::string_view part) { return text::find(s, part, 0).has_value(); }

// The last type that is known counts. Without any it is a front cover.
void readTypes(const Json& image, RemoteArtwork& out) {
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
        if (!full) continue;
        RemoteArtwork artwork{.sourceId = "caa", .sourceName = "Cover Art Archive",
                              .thumbnailUrl = linkOf(thumbnailOf(image, *full)), .fullUrl = linkOf(*full),
                              .resolution = {}, .imageHash = {}, .variants = {}};
        readTypes(image, artwork);
        if (const auto comment = textIn(image, "comment")) artwork.variants.push_back(*comment);
        out.push_back(std::move(artwork));
    }
    return out;
}

void CoverArtArchive::search(const TrackInfo& track, Done done) {
    renew();
    musicBrainz_->lookup(track, [this, self = shared_from_this(), done = std::move(done)](std::optional<std::string> id, std::optional<SourceError> error) {
        if (cancelled()) return;
        if (error || !id) done({}, error);
        else searchRelease(*id, done);
    });
}

void CoverArtArchive::searchRelease(const std::string& id, Done done) {
    renew();
    if (!isReleaseId(id)) {
        done({}, SourceError{ArtworkError::InvalidMetadata, "Invalid MusicBrainz release ID"});
        return;
    }
    HttpRequest request;
    request.url = "https://coverartarchive.org/release/" + id;
    request.headers = {{"Accept", "application/json"}};
    send(std::move(request), [done = std::move(done)](const SourceReply& reply) {
        if (!reply.error && reply.status == 404) done({}, std::nullopt);   // the release has no pictures
        else finish(reply, "CAA", coverArtArchiveArtwork, done);
    });
}

void CoverArtArchive::cancel() {
    HttpSource::cancel();
    musicBrainz_->cancel();
}

JL_COMPONENT_END
