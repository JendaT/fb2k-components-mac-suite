#pragma once

#include "album_art/HeroImageSet.h"
#include "album_art/PictureLoader.h"

JL_COMPONENT_BEGIN(album_art)

// The small pictures of a search in the panel's footer: of the first ten results those whose picture has come, in the order
// of the results, which are sorted anew with each source that answers. Those of other albums only if there are no others. Main thread.
class ThumbnailStrip {
public:
    static constexpr std::size_t kMost = 10;

    struct Item { AnyPicture picture; std::size_t result; };          // result: its place in the results
    struct Client {
        virtual ~Client() = default;
        virtual AnyPicture thumbnail(SharedBytes bytes) = 0;          // of a download, or for none or a broken one the sign for that
        virtual void showThumbnails(const std::vector<Item>& items) = 0;   // never empty
    };
    ThumbnailStrip(std::shared_ptr<PictureLoader> loader, Client& client) : loader_(std::move(loader)), client_(client) {}
    ~ThumbnailStrip() { cancel(); }
    ThumbnailStrip(const ThumbnailStrip&) = delete;
    ThumbnailStrip& operator=(const ThumbnailStrip&) = delete;

    void setResults(std::vector<RemoteArtwork> results);           // asks for the pictures that are new
    void cancel();                                                 // what is asked for. The results stay
    void drop();                                                   // as cancel(), but what it ends shows nothing
    void forget();                                                 // the results and pictures. What is asked for comes, for nothing
    std::size_t results() const { return results_.size(); }
    bool showing() const { return !shown_.empty(); }                // some of these results' pictures
    const RemoteArtwork& result(std::size_t i) const { return *results_[i]; }
    std::optional<std::size_t> resultAt(std::ptrdiff_t item) const;   // for a click on what is shown

private:
    using Found = std::shared_ptr<const RemoteArtwork>;
    void fetch(const Found& result);
    void landed(const Found& result, const std::string& key, SharedBytes bytes);
    void show();
    std::optional<std::size_t> placeOf(const Found& result) const;

    const std::shared_ptr<PictureLoader> loader_;
    Client& client_;
    LifeToken life_;
    std::vector<Found> results_, shown_;
    std::size_t most_ = 0;                                         // of the first results, that may be shown
    std::map<std::string, AnyPicture> pictures_;                      // by address: the places change
    std::set<std::string> asked_;
    CancelToken cancel_;                                           // of all that is asked for now
};

JL_COMPONENT_END
