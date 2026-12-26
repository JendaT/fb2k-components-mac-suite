//
//  WidgetViewModel.h
//  foo_jl_scrobble_mac
//
//  The stats widget apart from its window: what it shows, where things are,
//  and what the mouse does there. Main thread.
//

#pragma once

#include "common/DateTime.h"
#include "scrobble/RecentPlay.h"
#include "scrobble/WidgetLayoutMath.h"
#include "scrobble/WidgetMenus.h"
#include "scrobble/WidgetPlan.h"

JL_COMPONENT_BEGIN(scrobble)

/// What changes nothing but the picture. The rest has functions in the model.
struct WidgetInfo {
    WidgetState state = WidgetState::Loading;
    std::optional<std::string> message;             // Error: in place of the usual text. Ready: in the footer
    bool refreshing = false;                        // the content stays, under a veil

    std::string username;
    bool hasProfilePicture = false;

    std::int64_t trackCount = 10;                   // chosen for the recent tracks: 10, 30 or 50

    std::int64_t scrobbledToday = 0;
    std::int64_t queued = 0;
    std::optional<WallTime> updated;

    bool streakEnabled = false;
    std::int64_t streakDays = 0;
    bool streakNeedsContinuation = false;           // nothing scrobbled today
    bool streakDiscoveryInProgress = false;

    bool slideshowActive = false;
    std::int64_t slideshowInterval = 30;            // seconds
    int slideshowScreens = 0xF;                     // a bit for each
};

/// The size of a chart's or track's picture, nothing as long as there is none
using PictureSizes = std::function<std::optional<Size>(const std::string& url)>;

/// Where a tile goes when the display style changes. The corners' radius goes with it.
struct TileMove {
    Rect from, to;
    double fromRadius, toRadius;
    std::string url;
};
inline constexpr double kStyleChangeSeconds = 0.4;  // eased in and out

/// The arrows appear and go when the pointer does
inline constexpr double kArrowFadeSeconds = 0.15;
double fadedArrows(double from, double to, double seconds);

class WidgetViewModel {
public:
    /// timeOfDay: its displayDate gives the time only, as short as the system has it
    WidgetViewModel(std::shared_ptr<TextMeasurer> text, std::shared_ptr<Clock> clock, std::shared_ptr<LocalCalendar> timeOfDay)
        : text_(std::move(text)), clock_(std::move(clock)), timeOfDay_(std::move(timeOfDay)) {}

    WidgetInfo info;

    // Something else to show: from the top again
    void setMode(WidgetMode mode);
    void setPeriod(ChartPeriod period);
    void setKind(ChartKind kind);
    void setChart(std::vector<ChartItem> items);
    void setRecentPlays(std::vector<RecentPlay> plays);
    /// Pictures of artists and tracks are found after the chart is shown
    void setPictureUrl(std::size_t chartItem, std::string url);
    WidgetMode mode() const { return mode_; }
    ChartPeriod period() const { return period_; }
    ChartKind kind() const { return kind_; }
    DisplayStyle style() const { return style_; }

    /// Animated: the tiles aren't drawn until styleChangeEnded(), the platform moves pictures of them there.
    /// No moves: just draw again.
    std::vector<TileMove> setStyle(DisplayStyle style, Size bounds, bool animated);
    void styleChangeEnded() { movingTiles_ = false; }

    /// The mouse finds things where they were drawn last
    WidgetPlan draw(Size bounds, const PictureSizes& pictures);

    double arrowOpacity = 0;
    void enter() { inside_ = true; }
    void leave();                                   // then draw again
    bool hover(Point at);                           // whether to draw again
    /// Only the buttons and items go by the point. Pills and arrows go by the last hover().
    /// `asSecondary`: with the key held that makes a click a right-click, which only the slideshow's button heeds.
    std::optional<WidgetAction> press(Point at, bool asSecondary = false) const;
    WidgetAction secondaryPress(Point at) const;
    enum class Wheel { Taken, Redraw, PassOn };
    Wheel wheel(Point at, const WheelInput& by);

    WidgetChoices choices() const;                  // style and stats: only the settings know

private:
    struct Places {                                 // of everything that can be clicked, as drawn
        Rect profilePicture, link, reload, slideshow, mode, period, kind, trackCount, content;
        std::vector<Rect> tiles, rows;
        double contentHeight = 0;                   // to scroll through
    };
    struct Hover {
        bool link = false, reload = false, slideshow = false;
        bool mode = false, period = false, kind = false, trackCount = false;
        bool leftArrow = false, rightArrow = false;
        std::optional<std::size_t> tile, row;
        bool operator==(const Hover&) const = default;
    };

    void layOut(Size bounds);
    void forgetPlaces();
    std::string trackCountTitle() const { return "Show: " + std::to_string(info.trackCount); }
    Rect pillOf(WidgetMenu menu) const;
    WidgetAction showMenu(WidgetMenu menu) const;

    void drawMessage(WidgetPlan& plan, Size bounds, std::string text, Role role);
    void drawReady(WidgetPlan& plan, Size bounds, const PictureSizes& pictures);
    void drawHeader(WidgetPlan& plan);
    void drawPill(WidgetPlan& plan, std::string title, const Rect& pill, bool hovered);
    void drawGrid(WidgetPlan& plan, const PictureSizes& pictures);
    void drawBubbles(WidgetPlan& plan, const PictureSizes& pictures);
    void drawRows(WidgetPlan& plan, const PictureSizes& pictures);
    void drawArrow(WidgetPlan& plan, const Rect& strip, bool left, bool hovered);
    void drawFooter(WidgetPlan& plan, Size bounds);
    void drawTooltip(WidgetPlan& plan, Size bounds, std::size_t item);
    void drawVeil(WidgetPlan& plan, Size bounds);
    Size sizeOf(std::string_view text, const Font& font);

    std::shared_ptr<TextMeasurer> text_;
    std::shared_ptr<Clock> clock_;
    std::shared_ptr<LocalCalendar> timeOfDay_;

    WidgetMode mode_ = WidgetMode::Charts;
    ChartPeriod period_ = ChartPeriod::Weekly;
    ChartKind kind_ = ChartKind::Albums;
    DisplayStyle style_ = DisplayStyle::Grid;
    std::vector<ChartItem> chart_;
    std::vector<RecentPlay> plays_;

    Places places_;
    Hover hover_;
    bool inside_ = false;
    bool movingTiles_ = false;
    double scroll_ = 0;                             // 0 is the top
};

JL_COMPONENT_END
