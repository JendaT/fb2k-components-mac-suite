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
inline constexpr const char* kFooterNothingFound = "No artwork found";
inline constexpr const char* kFooterNoTags = "Insufficient metadata for search";
inline constexpr const char* kFooterCancel = "Cancel";

struct FooterThumbnail {
    AnyPicture picture;
    Size size;                                                     // of the picture, in any unit
    std::optional<std::string> label;                              // what it shows
};

// What a search and a save say in the panel.
struct PanelFooter {
    virtual ~PanelFooter() = default;
    virtual void searchStarted() = 0;                              // an error that was to go away by itself no longer does
    virtual void searching(std::optional<std::string> message) = 0;   // without the dots. Takes the small pictures away
    virtual void searchCompleted(std::size_t results) = 0;         // an error if there are none, also over the search's own
    virtual void showThumbnails(std::vector<FooterThumbnail> thumbnails) = 0;
    virtual void showError(std::optional<std::string> message) = 0;   // stays, unless an earlier one is about to go away: that takes it along
    virtual void showPassingError(std::optional<std::string> message) = 0;   // goes away after a while
    virtual void hide() = 0;
};

// One line of text, centred across its box and from its top down. A label's box is lower than some fonts' lines are high.
struct FooterText {
    std::string text;
    Rect box;
    double size = 0;                                               // of the regular font
    Role role = Role::Text;
    double opacity = 1;                                            // in place of the colour's own, unless it is 1
    bool underlined = false;
};
struct FooterPlan {
    struct Thumbnail {
        AnyPicture picture;
        Rect box, fitted;                                          // fitted: the picture; empty if it has no size
        bool lit = false;                                          // under the pointer
        std::optional<FooterText> label;
    };
    Rect rect, line;                                               // line: along the top, in the text's colour with kLineOpacity
    std::vector<FooterText> texts;
    std::vector<Thumbnail> thumbnails;
};

// The strip under the picture, in both views: a search with its moving dots and "Cancel", the small pictures it has found, or
// an error. It is there unless it is idle. Main thread.
class FooterModel final : public PanelFooter {
public:
    static constexpr double kHeight = 80;
    static constexpr Millis kDotsPause{400}, kErrorStays{3000};
    static constexpr double kShade = 0.05, kLineOpacity = 0.1;     // the ground: the view's own, with so much black mixed in
    static constexpr double kThumbnailShade = 0.1;                 // black behind a small picture
    static constexpr double kLitOpacity = 0.3, kLitBorder = 2, kLitInset = 0.5;   // in the system's blue, over the picture; the border's middle lies kLitInset inside

    struct Client {
        virtual ~Client() = default;
        virtual void footerStateChanged() = 0;
        virtual void footerHeightChanged() = 0;                    // draws all, places the Hero view
        virtual void redrawAll() = 0;
        virtual void redrawFooter() = 0;                           // the picture above is large and slow to draw
    };
    FooterModel(std::shared_ptr<Executor> executor, Client& client) : executor_(std::move(executor)), client_(client) {}
    FooterModel(const FooterModel&) = delete;
    FooterModel& operator=(const FooterModel&) = delete;

    void searchStarted() override;
    void searching(std::optional<std::string> message) override;
    void searchCompleted(std::size_t results) override;
    void showThumbnails(std::vector<FooterThumbnail> thumbnails) override;
    void showError(std::optional<std::string> message) override;
    void showPassingError(std::optional<std::string> message) override;
    void hide() override;
    void stopDots();                                               // the view is off its window. The next word of a search starts them again

    FooterState state() const { return state_; }
    double height() const { return visible_ ? kHeight : 0; }
    const std::optional<std::string>& message() const { return message_; }
    const std::vector<FooterThumbnail>& thumbnails() const { return thumbnails_; }

    // In a view of this size, whose y runs down. What is under the pointer stays so when it leaves the view.
    void pointerMoved(Point at, Size view, TextMeasurer& measurer);
    bool cancelAt(Point at, Size view, TextMeasurer& measurer) const;
    std::optional<std::size_t> thumbnailAt(Point at, Size view) const;
    Rect rect(Size view) const;                                    // empty if it isn't there
    FooterPlan plan(Size view, TextMeasurer& measurer) const;

private:
    void set(FooterState state, std::optional<std::string> message, std::vector<FooterThumbnail> thumbnails = {});
    void setVisible(bool visible);
    Rect thumbnailBox(std::size_t i, const Rect& footer) const;

    const std::shared_ptr<Executor> executor_;
    Client& client_;
    FooterState state_ = FooterState::Idle;
    std::optional<std::string> message_;
    std::vector<FooterThumbnail> thumbnails_;
    bool visible_ = false;
    std::optional<std::size_t> lit_;
    bool overCancel_ = false;
    std::size_t dots_ = 0;
    TimerToken dotsTimer_, errorTimer_;
};

JL_COMPONENT_END
