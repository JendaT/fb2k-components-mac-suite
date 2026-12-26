#include "album_art/CoverArtArchive.h"
#include "common/Text.h"
#include "common/Url.h"

#include <algorithm>
#include <iterator>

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
    const bool byReleaseId = track.releaseId && isReleaseId(*track.releaseId);
    waitingFor_ = MusicBrainz::kName;
    musicBrainz_->lookup(track, left(), running(), [this, weak = weak_from_this(), tagged, byReleaseId, mine = factsOf(track)](std::vector<Release> releases, std::optional<SourceError> error) {
        const auto self = weak.lock();
        if (!self) return;
        waitingFor_.clear();
        struct Candidate { AlbumClaim claim; std::optional<std::string> groupId; MatchLevel level; };
        std::vector<Candidate> candidates;
        for (const Release& release : releases) {
            const std::optional<std::string> groupId = release.groupId && isReleaseId(*release.groupId) ? release.groupId : std::nullopt;
            const bool ofTagged = tagged && groupId && text::equalsAsciiCase(*groupId, *tagged);
            if (!isReleaseId(release.id) || (tagged && groupId && !ofTagged)) continue;
            Candidate c{.claim = {.id = release.id, .artist = release.artist, .album = release.album, .year = release.year, .trackCount = release.trackCount,
                                  .byReleaseId = byReleaseId, .byGroupId = ofTagged}, .groupId = groupId, .level = {}};
            c.level = matchAlbum(mine, c.claim).level;
            candidates.push_back(std::move(c));
        }
        std::ranges::stable_sort(candidates, {}, &Candidate::level);
        if (!candidates.empty() && candidates.front().level != MatchLevel::Wrong) std::erase_if(candidates, [](const Candidate& c) { return c.level == MatchLevel::Wrong; });
        if (candidates.size() > kMostReleases) candidates.resize(kMostReleases);

        std::vector<Place> places;
        for (const Candidate& c : candidates) places.push_back({"https://coverartarchive.org/release/" + c.claim.id, c.claim});
        // The group's picture stands for the release that led to it.
        const auto grouped = std::ranges::find_if(candidates, [](const Candidate& c) { return c.groupId.has_value(); });
        AlbumClaim ofGroup = tagged ? (candidates.empty() ? AlbumClaim() : candidates.front().claim) : grouped != candidates.end() ? grouped->claim : AlbumClaim();
        ofGroup.byReleaseId = false;
        ofGroup.byGroupId = tagged.has_value();
        const std::optional<std::string> group = tagged ? tagged : grouped != candidates.end() ? grouped->groupId : std::nullopt;
        if (group) places.push_back({"https://coverartarchive.org/release-group/" + *group, ofGroup});
        if (places.empty() && !error) error = SourceError{ArtworkError::InvalidMetadata, "Invalid MusicBrainz release ID"};
        askNext(std::move(places), std::move(error));
    });
}

void CoverArtArchive::beginTracks(const std::string& albumId) {
    waitingFor_ = MusicBrainz::kName;
    musicBrainz_->tracks(albumId, left(), running(), [this, weak = weak_from_this()](std::optional<TrackList> tracks, std::optional<SourceError> error) {
        if (const auto self = weak.lock()) endTracks(std::move(tracks), std::move(error));
    });
}

void CoverArtArchive::askNext(std::vector<Place> places, std::optional<SourceError> error) {
    if (places.empty()) {
        end(std::move(error));
        return;
    }
    HttpRequest request;
    request.url = places.front().url;
    request.headers = {{"Accept", "application/json"}};
    const AlbumClaim claim = std::move(places.front().claim);
    places.erase(places.begin());
    ask(std::move(request), [this, claim, places = std::move(places), error = std::move(error)](const SourceReply& reply) {
        const std::optional<SourceError> failure = !reply.error && reply.status == 404 ? std::nullopt : failureOf(reply, "CAA");   // 404: it has no pictures
        if (failure) {
            // Only this release's reply may be broken. If the archive can't be reached or is busy, the next won't do better.
            askNext(failure->code == ArtworkError::ApiError ? places : std::vector<Place>(), failure);
            return;
        }
        std::vector<RemoteArtwork> artwork = coverArtArchiveArtwork(reply.text());
        for (RemoteArtwork& a : artwork) a.claim = claim;
        const bool front = std::ranges::any_of(artwork, [](const RemoteArtwork& a) { return a.type == RemoteType::Front; });
        found_.insert(found_.end(), std::make_move_iterator(artwork.begin()), std::make_move_iterator(artwork.end()));
        if (front) end();
        else askNext(places, error);
    });
}

JL_COMPONENT_END
