#pragma once

#include "album_art/HeroImageSet.h"
#include "common/Drawing.h"
#include "common/Executor.h"

JL_COMPONENT_BEGIN(album_art)

enum class FooterState { Idle, Searching, Thumbnails, Error };

// What the footer says besides what it is given.
inline constexpr const char* kFooterStarting = "Starting search...";
inline constexpr const char* kFooterSearching = "Searching";        // a search that says nothing
inline constexpr const char* kFooterFailed = "Search failed";       // an error that says nothing
inline constexpr const char* kFooterNoTags = "Insufficient metadata for search";
inline constexpr const char* kFooterCancel = "Cancel";
inline constexpr const char* kFooterClose = "Close";                // the button's name, which it doesn't show

struct FooterThumbnail {
    AnyPicture picture;
    Size size;                                                     // of the picture, in any unit
    std::optional<std::string> label;                              // what it shows
    std::string spoken;                                            // the same with source and size, for a screen reader and as a tooltip
};

// What a search and a save say in the panel.
struct PanelFooter {
    virtual ~PanelFooter() = default;
    virtual void searchStarted() = 0;                              // an error that was to go away by itself no longer does
    virtual void searching(std::optional<std::string> message) = 0;   // without the dots. Takes the small pictures away
    virtual void setNote(std::string note) = 0;                    // beside the count of the small pictures, until the next search
    virtual void showThumbnails(std::vector<FooterThumbnail> thumbnails) = 0;
    virtual void showError(std::optional<std::string> message) = 0;   // stays, unless an earlier one is about to go away: that takes it along
    virtual void showPassingError(std::optional<std::string> message) = 0;   // goes away after a while
    virtual void hide() = 0;
};

// Centred across its box, from its top down; wraps at the box's width.
struct FooterText {
    std::string text;
    Rect box;
    double size = 0;                                               // of the regular font
    Role role = Role::SecondaryText;
    int most = 1;                                                  // lines; what is longer is cut
};
// The bar, as wide as it was asked for; y runs down from its top. An empty rectangle: not there.
struct FooterPlan {
    struct Thumbnail {                                             // a button
        AnyPicture picture;
        Rect box, fitted;                                          // in the row. fitted: the picture; empty if it has no size
        std::optional<FooterText> label;
        std::string spoken;
    };
    double height = 0;                                             // 0: no bar
    std::optional<FooterText> message;
    Rect cancel, close;                                            // buttons
    Rect strip;                                                    // the row of small pictures scrolls sideways in it
    double row = 0;                                                // how wide the row is; never narrower than the strip
    std::vector<Thumbnail> thumbnails;
};

// The bar under the picture, in both views: a search with its moving dots and "Cancel", the small pictures it has found, or an
// error. Each can be closed. It is there unless it is idle. Main thread.
class FooterModel final : public PanelFooter {
public:
    static constexpr double kHeight = 80;                         // at least; a message of several lines needs more
    static constexpr Millis kDotsPause{400}, kErrorStays{3000};
    static constexpr double kShade = 0.05, kLineOpacity = 0.1;     // the ground: the view's own, with so much black mixed in. On its top edge a line of one point in the text's colour
    static constexpr double kThumbnailShade = 0.1;                 // black behind a small picture
    static constexpr double kLitOpacity = 0.3, kLitBorder = 2, kLitInset = 0.5;   // under the pointer: in the system's blue, over the picture; the border's middle lies kLitInset inside

    struct Client {
        virtual ~Client() = default;
        virtual void footerStateChanged() = 0;
        virtual void footerChanged() = 0;                          // anything of plan(), its height too
    };
    FooterModel(std::shared_ptr<Executor> executor, Client& client) : executor_(std::move(executor)), client_(client) {}
    FooterModel(const FooterModel&) = delete;
    FooterModel& operator=(const FooterModel&) = delete;

    void searchStarted() override;
    void searching(std::optional<std::string> message) override;
    void setNote(std::string note) override;
    void showThumbnails(std::vector<FooterThumbnail> thumbnails) override;
    void showError(std::optional<std::string> message) override;
    void showPassingError(std::optional<std::string> message) override;
    void hide() override;
    void stopDots();                                               // the view is off its window. The next word of a search starts them again

    FooterState state() const { return state_; }
    const std::optional<std::string>& message() const { return message_; }
    const std::vector<FooterThumbnail>& thumbnails() const { return thumbnails_; }

    double height(double width, TextMeasurer& measurer) const { return plan(width, measurer).height; }
    FooterPlan plan(double width, TextMeasurer& measurer) const;

private:
    void set(FooterState state, std::optional<std::string> message, std::vector<FooterThumbnail> thumbnails = {});

    const std::shared_ptr<Executor> executor_;
    Client& client_;
    FooterState state_ = FooterState::Idle;
    std::optional<std::string> message_;
    std::vector<FooterThumbnail> thumbnails_;
    std::string note_;
    std::size_t dots_ = 0;
    TimerToken dotsTimer_, errorTimer_;
};

JL_COMPONENT_END
