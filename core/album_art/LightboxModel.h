#pragma once

#include "album_art/HeroImageSet.h"
#include "album_art/PictureLoader.h"
#include "common/Collections.h"
#include "common/Input.h"

JL_COMPONENT_BEGIN(album_art)

struct ChosenPicture { RemoteArtwork artwork; Picture picture; AnyPicture shown; };   // shown: the same, decoded

// The window over the panel that shows what a search has found in full size, one at a time, and lets the user tick one of each
// type to save. The window, its controls and the pictures are the platform's. Main thread.
//
// The type it opens with starts ticked, and its tick follows the picture on screen until the user ticks or unticks that type by
// hand. Only pictures that have come can be ticked by hand, counted and saved.
//
// Results of other albums are left out until showOthers(), unless there are no others or it opens with one.
//
// It lives as long as a download is under way, also when the window has gone.
class LightboxModel final : public std::enable_shared_from_this<LightboxModel> {
public:
    // From the top: the filters, the picture between the arrows, the line about it, why it fits the album, the tick, and the
    // bar with the two buttons, between them the one for the other albums.
    static constexpr Size kSize{700, 600}, kSmallest{480, 420};      // it can be resized
    static constexpr double kFiltersTop = 12, kFiltersHeight = 24, kFiltersGap = 8;
    static constexpr double kPictureTop = 12, kPictureSide = 50, kPictureBottom = 8;   // under the filters, over the line
    static constexpr double kPictureShade = 0.05;                  // behind it, in the text's colour
    static constexpr double kArrowSide = 8, kArrowSize = 36;
    static constexpr double kInfoSide = 20, kInfoHeight = 18, kInfoSize = 12;
    static constexpr double kReasonHeight = 16, kReasonBottom = 4, kReasonSize = 11;   // right under the line, as wide
    static constexpr double kErrorUp = 12, kErrorNarrower = 40, kErrorSize = 13, kRetryTop = 8;   // the error over the picture's middle, "Retry" under it
    static constexpr double kTickBottom = 8;
    static constexpr double kBarHeight = 50, kBarSide = 20;
    static constexpr const char *kTitle = "Select Artwork", *kTick = "Include this image", *kCancel = "Cancel", *kRetry = "Retry", *kConfirm = "Save Selected";
    // Escape is Cancel, and Return is Save Selected, while it is on. The platform's buttons see to both, key() doesn't know them.

    static constexpr std::size_t kMostPictures = 10, kMostBytes = 96 * 1024 * 1024;   // kept, files and decoded ones, so that going back doesn't load them again

    struct Decoded { AnyPicture picture; std::size_t bytes = 0; };   // null if it is broken
    struct Client {                                                // at the end: one of cancelled and chosen, once
        virtual ~Client() = default;
        virtual Decoded decode(SharedBytes bytes) = 0;             // a JPEG or a PNG. Of the kind of PanelPictures::whole: Classic shows it after a save
        virtual void changed() = 0;                                // view()
        virtual void filtersChanged() = 0;                         // filters()
        virtual void close() = 0;
        virtual void cancelled() = 0;
        virtual void chosen(std::vector<ChosenPicture> pictures) = 0;   // in the order of the types, never empty
    };
    struct View {
        AnyPicture picture;
        bool loading = false;
        std::optional<std::string> error;                          // with "Retry"
        std::string info;
        std::string reason;                                        // why it fits the album, or doesn't. Maybe empty
        std::string others;                                        // the title of the button for showOthers(), or empty: no button
        bool canStep = false;
        bool ticked = false, canTick = false;
        std::string confirm = kConfirm;
        bool canConfirm = false;
    };
    struct Filter { std::optional<RemoteType> type; std::string label; bool selected = false; };   // no type: all

    // results isn't empty.
    static std::shared_ptr<LightboxModel> create(std::vector<RemoteArtwork> results, std::size_t first, std::shared_ptr<PictureLoader> loader,
                                                 std::shared_ptr<Client> client);
    void start();                                                  // once, when the controls are there

    const View& view() const { return view_; }
    std::vector<Filter> filters() const;

    void step(int by);
    void showFilter(std::size_t which);                            // of filters()
    void showOthers();                                             // stays at the picture
    void setTicked(bool on);                                       // nothing without a picture
    void retry() { load(); }
    bool key(const KeyInput& key);                                 // false: not one of its own
    void cancel();
    void confirm();
    void windowClosed();                                           // by its title bar, or because of close()

private:
    struct Loaded { Picture file; AnyPicture shown; };

    LightboxModel(std::vector<RemoteArtwork> results, std::size_t first, std::shared_ptr<PictureLoader> loader, std::shared_ptr<Client> client);

    bool listed(const RemoteArtwork& a) const { return withOthers_ || a.match.level != MatchLevel::Wrong; }
    const RemoteArtwork& shown() const { return results_[shown_[at_]]; }
    void list();
    void show();
    void load();
    void stopDownload();
    void landed(const std::shared_ptr<CancelToken>& download, const Result<Picture>& picture);
    void take(Loaded picture);
    void fail(const char* message);
    bool shownIsTicked() const;
    void updateInfo();
    void updateTick();
    void updateConfirm();

    const std::vector<RemoteArtwork> results_;
    const std::shared_ptr<PictureLoader> loader_;
    const std::shared_ptr<Client> client_;

    std::optional<RemoteType> filter_;
    bool withOthers_;                                              // results of other albums are shown too
    std::vector<std::size_t> shown_;                               // places in results_
    std::size_t at_ = 0;                                           // in shown_
    std::map<RemoteType, std::size_t> ticked_;                     // places in results_
    std::map<RemoteType, Loaded> pictures_;                        // of the ticked, those that have come: what is saved
    std::optional<RemoteType> following_;                          // the type whose tick follows the screen
    BoundedCache<std::string, Loaded> cache_{kMostPictures, kMostBytes};   // by the first address of the result
    std::shared_ptr<CancelToken> download_;                        // under way for what is shown, or none
    std::optional<Loaded> loaded_;                                 // what is shown
    View view_;
    bool told_ = false;                                            // the client knows how it ended
};

JL_COMPONENT_END
