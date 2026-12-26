#pragma once

#include "album_art/HeroLayout.h"
#include "album_art/HeroText.h"
#include "common/Drawing.h"
#include "common/Executor.h"

JL_COMPONENT_BEGIN(album_art)

Font heroFont(const HeroFont& f);

// The Hero view without its drawing: what it shows, where it goes, whether the arrows are there, and when the slideshow
// steps. It is told what changes; the view then draws, lays out or fades by itself. Main thread.
class HeroViewModel {
public:
    // What only the view knows. After a change it calls evaluateSlideshow().
    struct Surroundings {
        bool inWindow = false;
        bool hidden = false;                                       // itself, or what it lies in
        bool windowVisible = false;                                // not covered by others, not minimised
        bool sheetAttached = false;                                // a dialog on the window
    };
    struct Client {
        virtual ~Client() = default;
        virtual Surroundings surroundings() const = 0;
        virtual void slideshowTick() = 0;
    };
    static constexpr double kShortestInterval = 1;                 // seconds

    HeroViewModel(std::shared_ptr<Executor> executor, Client& client) : executor_(std::move(executor)), client_(client) {}
    HeroViewModel(const HeroViewModel&) = delete;
    HeroViewModel& operator=(const HeroViewModel&) = delete;

    // Content.
    bool setText(HeroText text);                                   // false: it is the same
    void setPages(std::vector<std::string> names, std::size_t current);   // a dot for each
    void showArt(bool hasArt, std::optional<double> coverAspect);  // a track. No aspect: it has no picture, and so no pages
    bool showCover(double aspect);                                 // another picture of the track; false: there is no art to show it with
    void showNoTrack();                                            // "Not Playing"
    bool hasArt() const { return hasArt_; }
    bool hasTrack() const { return hasTrack_; }
    const HeroText& text() const { return text_; }
    const std::vector<std::string>& pages() const { return pages_; }
    std::size_t currentPage() const { return currentPage_; }
    std::string spokenCover() const;                               // for a screen reader: which picture is shown, or that there is none. Empty: no track

    // Again after each change of content or size.
    const HeroLayout& layOut(double width, double height, TextMeasurer& measurer);
    const HeroLayout& layout() const { return layout_; }

    // Of the cover as laid out last: the view looks again after each layOut(), since a cover that moves under a resting pointer
    // tells nothing. No cover, or another application in front: not over it. false: nothing new.
    bool setPointerOverCover(bool over);
    bool arrowsShown() const { return hasArt_ && layout_.showArrows && pointerOverCover_; }

    // The slideshow (SlideshowGate.h). It runs while the gate is open, and starts with the full interval each time it opens.
    void setSlideshowOn(bool on);
    void setSlideshowInterval(double seconds);                     // starts it again if it is another one
    void setFooterIdle(bool idle);
    void setMenuOpen(bool open);                                   // the view's own
    void setOtherMenuOpen(bool open);
    bool slideshowOn() const { return slideshowOn_; }
    double slideshowInterval() const { return interval_; }
    bool footerIdle() const { return footerIdle_; }
    bool otherMenuOpen() const { return otherMenuOpen_; }
    bool slideshowMayRun() const;
    void evaluateSlideshow();
    void restartSlideshow();
    void stopSlideshow();                                          // and turns it off

private:
    void startTimer();

    const std::shared_ptr<Executor> executor_;
    Client& client_;

    bool hasArt_ = false, hasTrack_ = false;
    double aspect_ = 1;
    HeroText text_;
    std::vector<std::string> pages_;
    std::size_t currentPage_ = 0;
    HeroLayout layout_;
    bool pointerOverCover_ = false;

    bool slideshowOn_ = false, footerIdle_ = true, menuOpen_ = false, otherMenuOpen_ = false;
    double interval_ = 10;
    TimerToken timer_;
};

JL_COMPONENT_END
