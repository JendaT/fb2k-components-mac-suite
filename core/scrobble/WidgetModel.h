//
//  WidgetModel.h
//  foo_jl_scrobble_mac
//
//  The stats widget: when it asks Last.fm for what, what it does with the
//  replies, and what the user's clicks do. WidgetViewModel has the picture of it.
//  Main thread.
//

#pragma once

#include "scrobble/Scrobbler.h"
#include "scrobble/WidgetViewModel.h"

JL_COMPONENT_BEGIN(scrobble)

class WidgetModel {
public:
    /// Not called before the constructor has returned
    struct Host {
        std::function<void()> redraw;                                   // at once
        std::function<void(DisplayStyle)> changeStyle;                  // WidgetViewModel::setStyle, animated
        std::function<void()> changeBackground;                         // to glassBackground() and background(). redraw() follows.
        std::function<void(const std::string& url)> openUrl;
        std::function<bool()> isSeen;                                   // not behind other windows, minimised or with the display off
    };
    /// With the stored settings. It loads nothing until show(). `view` is the platform view's, too.
    WidgetModel(Scrobbler& scrobbler, std::shared_ptr<WidgetViewModel> view, Host host);
    WidgetModel(const WidgetModel&) = delete;
    WidgetModel& operator=(const WidgetModel&) = delete;

    /// Each time the widget appears, and when it is gone. Hidden, it takes replies but asks for nothing by itself.
    void show();
    void hide();

    /// Everything but ShowMenu and ShowContextMenu, which are the platform's
    void perform(const WidgetAction& action);
    std::vector<MenuItem> menuItems(WidgetMenu menu) const;

    // What is shown, beside the view's
    using Pictures = std::map<std::string, WidgetPicturePtr>;           // by address
    const std::vector<ChartItem>& chart() const { return *chart_; }
    const std::vector<RecentPlay>& plays() const { return plays_; }
    const Pictures& pictures() const { return pictures_; }
    WidgetPicturePtr pictureAt(const std::string& url) const;
    const SharedBytes& profilePicture() const { return profilePicture_; }   // the file; null if there is none
    bool glassBackground() const { return glass_; }
    std::optional<Colour> background() const { return background_; }        // nothing: the system's

private:
    /// Shared between the cache and what is shown: a picture that is found late reaches both
    using ChartPtr = std::shared_ptr<std::vector<ChartItem>>;
    struct Screen {                                                     // one chart
        ChartPeriod period;
        ChartKind kind;
        auto operator<=>(const Screen&) const = default;
    };
    struct Entry {
        ChartPtr chart;
        WallTime updated;
        std::int64_t scrobbledToday = 0;
        Pictures pictures;
    };

    // Events
    void accountChanged();
    void scrobbled(std::int64_t accepted);
    void nowPlaying(const std::optional<Track>& track);
    void settingChanged(std::string_view key);

    const std::string* user() const;                                    // null: signed out
    Screen screen() const { return {view_->period(), view_->kind()}; }
    bool shows(const Screen& s) const { return view_->mode() == WidgetMode::Charts && screen() == s; }
    void updateAccount();
    void updateQueue();

    void selectPeriod(ChartPeriod period);
    void selectKind(ChartKind kind);
    void selectMode(WidgetMode mode);
    void chooseMode(WidgetMode mode);                                   // the user's choice, unlike a slideshow step, is what the next launch shows
    void selectTrackCount(std::int64_t count);
    void showRefreshing();

    enum class Until { Kept, Cleared };                                 // the content, until the reply comes
    void refresh(Until content = Until::Cleared, bool evenIfCached = false);
    void fetchChart(const std::string& user);
    void chartCame(const Screen& s, const ApiReply<std::vector<ChartItem>>& reply);
    void showChart(ChartPtr chart, WallTime updated);
    void fetchToday(const std::string& user);
    void fetchPlays();
    void playsCame(const ApiReply<std::vector<RecentPlay>>& reply);

    Entry* cached(const Screen& s);                                     // null, too, if it is too old
    void keep(const Screen& s, const ChartPtr& chart);
    void findArtistPicture(const Screen& s, const ChartPtr& chart, std::size_t item);
    void findTrackPicture(const Screen& s, const ChartPtr& chart, std::size_t item);
    void foundPicture(const Screen& s, const ChartPtr& chart, std::size_t item, const std::string& url);
    void loadChartPicture(const Screen& s, const std::string& url);
    void addChartPictures(const Screen& s, const Pictures& more);
    void loadPlayPictures();

    void startRefreshTimer();
    bool slideshowRuns() const;
    void startCountdown();
    void restartCountdown();                                            // if one is running
    void updateCountdown();                                             // keeps one that is running
    void nextSlide();

    void startStreak();
    bool streakIsValid() const;
    WallTime midnight() const;
    void showStreak();

    Scrobbler& s_;
    std::shared_ptr<WidgetViewModel> view_;
    Host host_;

    bool visible_ = false;
    ChartPtr chart_ = std::make_shared<std::vector<ChartItem>>();
    std::optional<Screen> loaded_;                                      // whose chart that is
    std::vector<RecentPlay> plays_;
    Pictures pictures_;
    SharedBytes profilePicture_;
    bool glass_ = false;
    std::optional<Colour> background_;
    std::map<Screen, Entry> cache_;

    TimerToken refreshTimer_, countdown_, playsTimer_;
    std::optional<std::uint64_t> streakRun_;

    ObserverList<>::Token account_, queue_;
    ObserverList<const LastFmReply::ScrobbleCounts&>::Token scrobbled_;
    ObserverList<const Track*>::Token nowPlaying_;
    ObserverList<std::string_view>::Token settings_;
    LifeToken life_;
};

JL_COMPONENT_END
