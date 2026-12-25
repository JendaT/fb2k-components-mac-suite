#pragma once

#include "album_art/FooterModel.h"
#include "album_art/HeroText.h"

JL_COMPONENT_BEGIN(album_art)

inline constexpr const char* kNoArtwork = "No Artwork";             // in place of a picture, unless there is the name of its type

// The panel's root view without its drawing: Classic's picture with its two arrows, and the footer under it or under the Hero
// view. y runs down. Main thread.
class ArtViewModel : private FooterModel::Client {
public:
    static constexpr double kArrowZone = 40;                       // at each side
    static constexpr double kPlaceholderSize = 14, kPlaceholderOpacity = 0.5;   // light, in the text's colour, in the middle of the art's place

    struct Client {
        virtual ~Client() = default;
        virtual Size size() const = 0;
        virtual void redrawAll() = 0;
        virtual void redraw(const Rect& part) = 0;
        virtual void artPlaceChanged() = 0;                        // the Hero view goes to artPlace()
        virtual void footerStateChanged() = 0;
        virtual void step(int by) = 0;                             // -1 or 1
        virtual void pickThumbnail(std::size_t which) = 0;
        virtual void cancelSearch() = 0;
    };
    // A shade that is strongest at the view's edge and gone at the zone's other one, and a chevron on it. Black and white.
    struct Arrow {
        int direction = 0;                                         // -1: at the left
        Rect zone;
        double shade = 0, chevronOpacity = 0;
        Point chevron[3];                                          // with round ends and corners
    };
    static constexpr double kChevronWidth = 2.5;

    ArtViewModel(std::shared_ptr<Executor> executor, std::shared_ptr<TextMeasurer> measurer, Client& client)
        : measurer_(std::move(measurer)), client_(client), footer_(std::move(executor), *this) {}
    ArtViewModel(const ArtViewModel&) = delete;
    ArtViewModel& operator=(const ArtViewModel&) = delete;

    FooterModel& footer() { return footer_; }
    const FooterModel& footer() const { return footer_; }

    void setSquare(bool on) { square_ = on; }                      // these two draw nothing again by themselves
    void setTypeName(std::optional<std::string> name) { typeName_ = std::move(name); }
    bool square() const { return square_; }
    const std::optional<std::string>& typeName() const { return typeName_; }
    void setDriveMissing(bool on);
    void setCanStep(int direction, bool can);                      // refused under the Hero view, which has its own arrows
    bool canStep(int direction) const { return direction < 0 ? canStepBack_ : canStepOn_; }
    void setHero(bool on);                                         // only the footer is drawn. Back in Classic the arrows show up when the pointer comes in anew
    bool isHero() const { return hero_; }

    void pointerEntered();
    void pointerLeft();
    void pointerMoved(Point at);
    void press(Point at);                                          // of the main button

    Rect artPlace() const;                                         // the view without the footer; not lower than 0
    Rect pictureRect(Size picture) const;                          // empty: nothing to draw
    std::string placeholder() const { return driveMissing_ ? kDriveNotAvailable : typeName_.value_or(kNoArtwork); }
    std::vector<Arrow> arrows() const;                             // those to draw now
    FooterPlan footerPlan() const { return footer_.plan(client_.size(), *measurer_); }

private:
    void footerStateChanged() override { client_.footerStateChanged(); }
    void footerHeightChanged() override;
    void redrawAll() override { client_.redrawAll(); }
    void redrawFooter() override { client_.redraw(footer_.rect(client_.size())); }
    Rect zone(int direction) const;

    const std::shared_ptr<TextMeasurer> measurer_;
    Client& client_;
    bool square_ = false, hero_ = false, canStepBack_ = false, canStepOn_ = false;
    std::optional<std::string> typeName_;
    bool driveMissing_ = false;
    bool inside_ = false, arrowsShown_ = false;
    bool overBack_ = false, overOn_ = false;
    FooterModel footer_;
};

JL_COMPONENT_END
