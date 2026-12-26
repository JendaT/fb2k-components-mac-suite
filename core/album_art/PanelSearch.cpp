#include "album_art/PanelSearch.h"
#include "common/Numbers.h"

JL_COMPONENT_BEGIN(album_art)

PanelSearch::PanelSearch(const MakeSearch& make, std::shared_ptr<PictureLoader> loader, PanelFooter& footer, std::shared_ptr<Client> client, std::shared_ptr<AlbumReader> album)
    : footer_(footer), client_(std::move(client)), album_(std::move(album)), strip_(std::move(loader), *this),
      search_(make({.started = life_.guard([this] { footer_.searchStarted(); }),
                    .progress = life_.guard([this](const std::string& text) { if (!strip_.showing()) footer_.searching(text); }),
                    .found = life_.guard([this](const std::vector<RemoteArtwork>& artwork) { strip_.setResults(artwork); }),
                    .failed = life_.guard([this](const SourceError& error) {
                        if (strip_.results() == 0) footer_.showPassingError(error.message);
                        else footer_.setNote(error.message);       // some small pictures may still be on their way
                    })})) {}

void PanelSearch::start(const std::optional<TrackInfo>& track) {
    if (!track) return;
    if (!track->searchable()) {
        footer_.showError(kFooterNoTags);
        return;
    }
    forgetResults();
    track_ = *track;
    search_->search(track_);
    album_->read(track_, life_.guard([this, id = id_](std::optional<AlbumFacts> album) { if (id == id_) search_->setAlbum(std::move(album)); }));
}

void PanelSearch::cancel() { close(id_, false); }

void PanelSearch::close(Id id, bool forget) {
    if (id != id_) return;
    search_->cancel();
    album_->stop();
    strip_.drop();                                                 // a late one would open the footer again
    if (forget) strip_.forget();
    footer_.hide();
}

void PanelSearch::clear() {
    search_->cancel();
    album_->stop();
    strip_.cancel();
    forgetResults();
    footer_.hide();
}

void PanelSearch::forgetResults() {
    strip_.forget();
    ++id_;
}

std::vector<RemoteArtwork> PanelSearch::results() const {
    std::vector<RemoteArtwork> all;
    for (std::size_t i = 0; i < strip_.results(); ++i) all.push_back(strip_.result(i));
    return all;
}

AnyPicture PanelSearch::thumbnail(SharedBytes bytes) { return std::make_shared<const FooterThumbnail>(client_->thumbnail(std::move(bytes))); }

void PanelSearch::showThumbnails(const std::vector<ThumbnailStrip::Item>& items) {
    std::vector<FooterThumbnail> thumbnails;
    for (const ThumbnailStrip::Item& item : items) {
        FooterThumbnail t = *static_cast<const FooterThumbnail*>(item.picture.get());
        const RemoteArtwork& result = strip_.result(item.result);
        t.label = remoteTypeName(result.type);
        t.spoken = result.typeText() + ", " + result.sourceName;
        if (result.resolution.w > 0 && result.resolution.h > 0) t.spoken += ", " + num::fixed(result.resolution.w, 0) + " by " + num::fixed(result.resolution.h, 0);
        thumbnails.push_back(std::move(t));
    }
    footer_.showThumbnails(std::move(thumbnails));
}

JL_COMPONENT_END
