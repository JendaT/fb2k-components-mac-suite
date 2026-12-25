#pragma once

#include "album_art/ArtworkSearch.h"
#include "album_art/FooterModel.h"
#include "album_art/ThumbnailStrip.h"

JL_COMPONENT_BEGIN(album_art)

// A panel's online search: from the sources to the small pictures in its footer. Main thread.
class PanelSearch final : private ThumbnailStrip::Client {
public:
    struct Client {
        virtual ~Client() = default;
        virtual FooterThumbnail thumbnail(SharedBytes bytes) = 0;     // of a download, or for none or a broken one the sign for that. Without a label
    };
    using MakeSearch = std::function<std::shared_ptr<OnlineSearch>(SearchEvents events)>;
    PanelSearch(const MakeSearch& make, std::shared_ptr<HttpClient> http, std::shared_ptr<Executor> executor, PanelFooter& footer, std::shared_ptr<Client> client);
    PanelSearch(const PanelSearch&) = delete;
    PanelSearch& operator=(const PanelSearch&) = delete;

    void start(const std::optional<TrackInfo>& track);             // none: nothing happens. What was found before stays if the track can't be searched for
    void cancel();                                                 // by the user. The results stay, and the downloads it ends show them once more
    void stop();                                                   // the search alone: a save has begun. What it has found stays
    void clear();                                                  // another track
    void forgetResults();                                          // a search that is under way brings new ones

    std::vector<RemoteArtwork> results() const;
    const TrackInfo& track() const { return track_; }                // the one that the results are for, whatever the panel shows by now
    std::optional<std::size_t> resultAt(std::ptrdiff_t thumbnail) const { return strip_.resultAt(thumbnail); }

private:
    AnyPicture thumbnail(SharedBytes bytes) override;
    void showThumbnails(const std::vector<ThumbnailStrip::Item>& items) override;

    PanelFooter& footer_;
    const std::shared_ptr<Client> client_;
    ThumbnailStrip strip_;
    TrackInfo track_;
    LifeToken life_;
    const std::shared_ptr<OnlineSearch> search_;
};

JL_COMPONENT_END
