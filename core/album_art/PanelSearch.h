#pragma once

#include "album_art/ArtworkSearch.h"
#include "album_art/FooterModel.h"
#include "album_art/ThumbnailStrip.h"

JL_COMPONENT_BEGIN(album_art)

// Finds out from the folder of a track which album it is of. Main thread.
struct AlbumReader {
    virtual ~AlbumReader() = default;
    // Ends the one before. done: later, once, unless it is stopped; none: it isn't one album, or its folder can't be read.
    virtual void read(const TrackInfo& track, std::function<void(std::optional<AlbumFacts>)> done) = 0;
    virtual void stop() = 0;
};

// A panel's online search: from the sources to the small pictures in its footer. Main thread.
class PanelSearch final : private ThumbnailStrip::Client {
public:
    struct Client {
        virtual ~Client() = default;
        virtual FooterThumbnail thumbnail(SharedBytes bytes) = 0;     // of a download, or for none or a broken one the sign for that. Without a label
    };
    using MakeSearch = std::function<std::shared_ptr<OnlineSearch>(SearchEvents events)>;
    PanelSearch(const MakeSearch& make, std::shared_ptr<PictureLoader> loader, PanelFooter& footer, std::shared_ptr<Client> client, std::shared_ptr<AlbumReader> album);
    ~PanelSearch() { album_->stop(); }
    PanelSearch(const PanelSearch&) = delete;
    PanelSearch& operator=(const PanelSearch&) = delete;

    void start(const std::optional<TrackInfo>& track);             // none: nothing happens. What was found before stays if the track can't be searched for
    void cancel();                                                 // by the user, or what was found is closed: nothing comes back until the next search
    void clear();                                                  // another track

    // Which search the results are from. A save that began with them closes only that one, as another may have come since.
    using Id = std::uint64_t;
    Id id() const { return id_; }
    void close(Id id, bool forget);                                // ends it and hides the footer. The results stay, unless they are to be forgotten

    std::vector<RemoteArtwork> results() const;
    const TrackInfo& track() const { return track_; }                // the one that the results are for, whatever the panel shows by now
    std::optional<std::size_t> resultAt(std::ptrdiff_t thumbnail) const { return strip_.resultAt(thumbnail); }

private:
    AnyPicture thumbnail(SharedBytes bytes) override;
    void showThumbnails(const std::vector<ThumbnailStrip::Item>& items) override;
    void forgetResults();

    PanelFooter& footer_;
    const std::shared_ptr<Client> client_;
    const std::shared_ptr<AlbumReader> album_;
    ThumbnailStrip strip_;
    TrackInfo track_;
    Id id_ = 0;
    LifeToken life_;
    const std::shared_ptr<OnlineSearch> search_;
};

JL_COMPONENT_END
