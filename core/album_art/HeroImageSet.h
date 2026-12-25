#pragma once

#include "album_art/HeroArtSet.h"

#include <map>
#include <memory>
#include <optional>
#include <set>
#include <span>
#include <string>

JL_COMPONENT_BEGIN(album_art)

// A decoded picture, or what else the platform draws. Core only hands it on.
using AnyPicture = std::shared_ptr<const void>;

// How the Hero view changes to another picture.
enum class HeroTransition { None, Track, Step, Slideshow };

// The Hero view's pictures of one track, on the main thread: what the fetch has delivered, which picture is shown, which are
// decoded (HeroArtSet.h says how many), and the one that a step waits for.
//
// The start image comes through the decoding, so the bytes of the others usually arrive first; they wait here, and the start
// image takes them over. Until then the previous track's pictures stay and can be stepped through.
class HeroImageSet {
public:
    struct Client {
        virtual ~Client() = default;
        virtual void decode(int type, SharedBytes bytes) = 0;      // answers with decoded(), later, as long as artSet() is the same
        virtual void typesChanged() = 0;                           // one was missing or broken
        virtual void showPages() = 0;                              // pageNames() at currentPage()
        virtual void showCover(const AnyPicture& picture, HeroTransition transition) = 0;
        virtual void restartSlideshow() = 0;
        virtual bool slideshowMayStep() const = 0;                 // asked when a picture that the slideshow waited for is there
    };
    explicit HeroImageSet(Client& client) : client_(client) {}

    void clear();                                                  // nothing is shown, and no fetch is known
    void clearShown();                                             // nothing is shown, but the fetch goes on

    // A fetch and its deliveries, in this order.
    void beginFetch();
    void received(const std::vector<int>& available, int type, SharedBytes bytes);   // any but the first; no bytes: the track hasn't got it
    void noArt();                                                  // the first: no picture, or a broken one
    void start(const std::vector<int>& available, int type, SharedBytes bytes, AnyPicture picture);   // the first. decodeAhead() once it is shown
    bool startKnown() const { return fetch_ && fetch_->started; }

    void decodeAhead();
    void decoded(int type, AnyPicture picture);                       // none: the bytes are broken

    void step(int by);                                             // quick ones add up
    void showPage(std::size_t page);
    void showType(int type);
    void slideshowTick();

    bool hasArt() const { return hasArt_; }
    const std::vector<int>& types() const { return types_; }       // in the order of the enum
    int shownType() const { return shown_; }                       // -1: none
    std::vector<std::string> pageNames() const;
    std::size_t currentPage() const { return indexOf(shown_); }
    std::uint64_t artSet() const { return artSet_; }               // another one with each start image and each clear()

private:
    using BytesByType = std::map<int, SharedBytes>;
    struct Fetch {
        std::shared_ptr<BytesByType> bytes = std::make_shared<BytesByType>();
        std::set<int> missing;
        std::optional<std::vector<int>> available;                 // the list that came last
        bool started = false;
    };
    bool has(int type) const;
    std::size_t indexOf(int type) const;                           // 0 if it isn't there
    int nextType() const;                                          // in the slideshow's order; -1 with fewer than two
    void drop(int type);
    void requestDecode(int type);
    void prune();
    void goTo(int type, bool bySlideshow);
    void show(int type, const AnyPicture& picture, bool bySlideshow);

    Client& client_;
    std::optional<Fetch> fetch_;
    bool hasArt_ = false;
    std::vector<int> types_;
    std::shared_ptr<BytesByType> bytes_;                           // the fetch's own while it is the latest
    std::map<int, AnyPicture> decoded_;
    std::set<int> decoding_;
    int shown_ = -1;
    int wanted_ = -1;                                              // a step waits for its decode
    bool wantedBySlideshow_ = false;
    std::uint64_t artSet_ = 0;
};

JL_COMPONENT_END
