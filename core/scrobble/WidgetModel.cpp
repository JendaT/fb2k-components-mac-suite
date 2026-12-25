#include "scrobble/WidgetModel.h"

#include "common/Url.h"
#include "scrobble/WidgetColour.h"
#include "scrobble/WidgetLinks.h"
#include "scrobble/WidgetSlideshow.h"

#include <algorithm>

JL_COMPONENT_BEGIN(scrobble)

// Last.fm needs a moment before it lists what was just scrobbled
static constexpr Millis kPlaysDelay{15000};
// Seconds that a chart is kept at least while the slideshow is on: it comes back to a chart every few seconds
static constexpr std::int64_t kSlideshowCache = 300;
static constexpr std::int64_t kLongestInterval = 1'000'000'000;         // seconds; more would overflow

/// As the platform's URL type writes it; "" for what it refuses, which then counts as none
static std::string cleaned(const std::string& address) {
    return address.empty() ? address : url::cleanLikeNSURL(address).value_or("");
}
template <class Item> static void cleanLinks(std::vector<Item>& items) {
    for (Item& i : items) {
        i.imageUrl = cleaned(i.imageUrl);
        i.pageUrl = cleaned(i.pageUrl);
    }
}
static WidgetState stateFor(bool empty) { return empty ? WidgetState::Empty : WidgetState::Ready; }

WidgetModel::WidgetModel(Scrobbler& scrobbler, std::shared_ptr<WidgetViewModel> view, Host host)
    : s_(scrobbler), view_(std::move(view)), host_(std::move(host)) {
    const ScrobbleSettings& stored = s_.settings;
    WidgetInfo& info = view_->info;
    view_->setMode(stored.get(Settings::kViewMode) == "tracks" ? WidgetMode::Tracks : WidgetMode::Charts);
    view_->setStyle(styleOfSetting(stored.get(Settings::kDisplayStyle)), {}, false);
    info.trackCount = stored.get(Settings::kRecentTrackCount);
    info.streakEnabled = stored.get(Settings::kStreakDisplay);
    info.slideshowActive = stored.get(Settings::kSlideshow);
    info.slideshowInterval = WidgetSlideshow::sanitizeInterval(stored.get(Settings::kSlideshowInterval));
    info.slideshowScreens = WidgetSlideshow::sanitizeMask(stored.get(Settings::kSlideshowScreens));
    glass_ = stored.get(Settings::kGlassBackground);
    background_ = widgetBackground(stored.get(Settings::kBackgroundColor));

    // Not at once: whoever tells is in the middle of something
    const auto later = [this](auto f) { return [this, f] { s_.executor->postMain(life_.guard(f)); }; };
    account_ = s_.auth.changed.add(later([this] { accountChanged(); }));
    queue_ = s_.accounts.lastFm().changed.add(later([this] { updateQueue(); }));
    scrobbled_ = s_.accounts.lastFm().scrobbled.add([this](const LastFmReply::ScrobbleCounts& counts) {
        s_.executor->postMain(life_.guard([this, accepted = counts.accepted] { scrobbled(accepted); }));
    });
    nowPlaying_ = s_.accounts.nowPlayingChanged.add([this](const Track* track) {
        s_.executor->postMain(life_.guard([this, track = track ? std::optional(*track) : std::nullopt] { nowPlaying(track); }));
    });
    settings_ = s_.settingChanged.add([this](std::string_view key) {
        s_.executor->postMain(life_.guard([this, key = std::string(key)] { settingChanged(key); }));
    });
}

void WidgetModel::show() {
    visible_ = true;
    updateAccount();
    if (user()) {
        refresh();
        startStreak();
    }
    startRefreshTimer();
    updateCountdown();
}

void WidgetModel::hide() {
    visible_ = false;
    refreshTimer_.reset();
    countdown_.reset();
    playsTimer_.reset();
    if (streakRun_) s_.streaks.cancel(*std::exchange(streakRun_, std::nullopt));
}

void WidgetModel::startRefreshTimer() {
    refreshTimer_.reset();
    const std::int64_t seconds = std::min(s_.settings.get(Settings::kRefreshInterval), kLongestInterval);
    if (seconds <= 0) return;
    refreshTimer_ = s_.executor->every(std::chrono::seconds(seconds), Millis(0), [this] {
        if (user()) refresh();
    }, WhileTracking::Wait);
}

// MARK: Events

void WidgetModel::accountChanged() {
    updateAccount();
    if (user()) refresh();
    updateCountdown();
}

void WidgetModel::updateAccount() {
    WidgetInfo& info = view_->info;
    const std::string* const name = user();
    profilePicture_ = name ? s_.auth.picture() : nullptr;
    info.hasProfilePicture = profilePicture_ != nullptr;
    info.username = name ? *name : "";
    if (name) return;
    // The recent tracks stay, behind the text that asks to sign in
    info.state = WidgetState::SignedOut;
    chart_ = std::make_shared<std::vector<ChartItem>>();
    view_->setChart({});
    host_.redraw();
}

void WidgetModel::updateQueue() {
    view_->info.queued = static_cast<std::int64_t>(s_.accounts.lastFm().queuedCount());
    host_.redraw();
}

void WidgetModel::scrobbled(std::int64_t accepted) {
    s_.streak.scrobbledToday = true;                                    // before Last.fm shows it
    view_->info.scrobbledToday += accepted;
    showStreak();
    updateQueue();
    if (view_->mode() != WidgetMode::Tracks || !visible_) return;
    playsTimer_ = s_.executor->after(kPlaysDelay, [this] {
        if (view_->mode() == WidgetMode::Tracks) fetchPlays();
    }, WhileTracking::Wait);
}

void WidgetModel::nowPlaying(const std::optional<Track>& track) {
    if (view_->mode() != WidgetMode::Tracks || !visible_) return;
    std::erase_if(plays_, [](const RecentPlay& p) { return p.isNowPlaying; });
    if (track) plays_.insert(plays_.begin(), nowPlayingLine(*track));
    view_->setRecentPlays(plays_);
    host_.redraw();
}

void WidgetModel::settingChanged(std::string_view key) {
    if (key == Settings::kDisplayStyle.key) {
        host_.changeStyle(styleOfSetting(s_.settings.get(Settings::kDisplayStyle)));
    } else if (key == Settings::kStreakDisplay.key) {
        view_->info.streakEnabled = s_.settings.get(Settings::kStreakDisplay);
        host_.redraw();
    } else if (key == Settings::kGlassBackground.key) {
        glass_ = s_.settings.get(Settings::kGlassBackground);
        host_.changeBackground();
        host_.redraw();
    } else if (key == Settings::kBackgroundColor.key) {
        background_ = widgetBackground(s_.settings.get(Settings::kBackgroundColor));
        host_.changeBackground();
        host_.redraw();
    }
}

const std::string* WidgetModel::user() const {
    return s_.auth.isAuthenticated() ? &s_.auth.session()->username : nullptr;
}

// MARK: What the user does

std::vector<MenuItem> WidgetModel::menuItems(WidgetMenu menu) const {
    WidgetChoices now = view_->choices();
    now.style = styleOfSetting(s_.settings.get(Settings::kDisplayStyle));
    now.stats = s_.settings.get(Settings::kStatsEnabled);
    return itemsOf(menu, now);
}

void WidgetModel::perform(const WidgetAction& action) {
    using Do = WidgetAction::Do;
    WidgetInfo& info = view_->info;
    const auto open = [this](const std::string& page) { if (!page.empty()) host_.openUrl(page); };
    const auto isIn = [&](const auto& list) { return action.value >= 0 && std::cmp_less(action.value, list.size()); };
    switch (action.what) {
        case Do::OpenProfile:
            if (user()) open(libraryUrl(*user(), view_->period(), view_->kind()));
            break;
        case Do::OpenAlbum:
            if (isIn(*chart_)) open(pageOf((*chart_)[static_cast<std::size_t>(action.value)]));
            break;
        case Do::OpenTrack:
            if (!isIn(plays_)) break;
            if (const std::string& page = plays_[static_cast<std::size_t>(action.value)].pageUrl; isWebUrl(page)) open(page);
            break;

        case Do::Refresh:
            if (view_->mode() == WidgetMode::Tracks) showRefreshing();
            refresh(Until::Cleared, true);
            break;
        case Do::RefreshNow:
            refresh(Until::Cleared, true);
            break;
        case Do::ToggleStats:
            s_.settings.set(Settings::kStatsEnabled, !s_.settings.get(Settings::kStatsEnabled));
            refresh();
            break;

        case Do::SelectPeriod: selectPeriod(static_cast<ChartPeriod>(action.value)); restartCountdown(); break;
        case Do::SelectKind: selectKind(static_cast<ChartKind>(action.value)); restartCountdown(); break;
        case Do::SelectMode: chooseMode(static_cast<WidgetMode>(action.value)); break;
        case Do::SelectTrackCount: selectTrackCount(action.value); restartCountdown(); break;
        case Do::PreviousMode:
        case Do::NextMode:                                              // there are two
            chooseMode(view_->mode() == WidgetMode::Charts ? WidgetMode::Tracks : WidgetMode::Charts);
            break;

        case Do::SelectStyle: {
            const auto style = static_cast<DisplayStyle>(action.value);
            s_.settings.set(Settings::kDisplayStyle, settingOf(style));
            host_.changeStyle(style);
            break;
        }

        case Do::ToggleSlideshow:
            info.slideshowActive = !info.slideshowActive;
            s_.settings.set(Settings::kSlideshow, info.slideshowActive);
            startCountdown();
            host_.redraw();
            break;
        case Do::SelectInterval:
            info.slideshowInterval = WidgetSlideshow::sanitizeInterval(action.value);
            s_.settings.set(Settings::kSlideshowInterval, info.slideshowInterval);
            restartCountdown();
            break;
        case Do::ToggleScreen:
            info.slideshowScreens = WidgetSlideshow::toggledMask(info.slideshowScreens, static_cast<int>(action.value));
            s_.settings.set(Settings::kSlideshowScreens, info.slideshowScreens);
            break;

        case Do::ShowMenu:
        case Do::ShowContextMenu:
            break;
    }
}

void WidgetModel::showRefreshing() {
    view_->info.refreshing = true;
    host_.redraw();
}

void WidgetModel::selectPeriod(ChartPeriod period) {
    view_->setPeriod(period);
    showRefreshing();
    refresh(Until::Kept);
}

void WidgetModel::selectKind(ChartKind kind) {
    view_->setKind(kind);
    showRefreshing();
    refresh(Until::Kept);
}

void WidgetModel::selectMode(WidgetMode mode) {
    if (view_->mode() == mode) return;
    view_->setMode(mode);
    showRefreshing();
    refresh(Until::Kept);
}

void WidgetModel::chooseMode(WidgetMode mode) {
    s_.settings.set(Settings::kViewMode, mode == WidgetMode::Tracks ? "tracks" : "charts");
    selectMode(mode);
    restartCountdown();
}

void WidgetModel::selectTrackCount(std::int64_t count) {
    if (view_->info.trackCount == count) return;
    view_->info.trackCount = count;
    s_.settings.set(Settings::kRecentTrackCount, count);
    showRefreshing();
    fetchPlays();
}

// MARK: Charts

void WidgetModel::refresh(Until content, bool evenIfCached) {
    if (view_->mode() == WidgetMode::Tracks) {
        fetchPlays();
        return;
    }
    WidgetInfo& info = view_->info;
    const std::string* const name = user();
    const bool stats = s_.settings.get(Settings::kStatsEnabled);
    if (!stats || !name) {
        info.refreshing = false;
        info.state = stats ? WidgetState::SignedOut : WidgetState::Empty;
        host_.redraw();
        return;
    }
    if (const Entry* const entry = evenIfCached ? nullptr : cached(screen())) {
        info.refreshing = false;
        info.message.reset();
        info.scrobbledToday = entry->scrobbledToday;
        pictures_ = entry->pictures;
        showChart(entry->chart, entry->updated);
        host_.redraw();
        updateQueue();
        return;
    }
    if (content == Until::Cleared) {
        info.state = WidgetState::Loading;
        host_.redraw();
    }
    fetchChart(*name);
    fetchToday(*name);
    updateQueue();
}

void WidgetModel::showChart(ChartPtr chart, WallTime updated) {
    chart_ = std::move(chart);
    loaded_ = screen();
    view_->setChart(*chart_);
    view_->info.updated = updated;
    view_->info.state = stateFor(chart_->empty());
}

void WidgetModel::fetchChart(const std::string& user) {
    const Screen s = screen();
    s_.api.fetchChart(s.kind, user, apiPeriod(s.period), s_.settings.get(Settings::kMaxAlbums),
                      life_.guard([this, s](const ApiReply<std::vector<ChartItem>>& reply) { chartCame(s, reply); }));
}

void WidgetModel::chartCame(const Screen& s, const ApiReply<std::vector<ChartItem>>& reply) {
    const auto chart = std::make_shared<std::vector<ChartItem>>(reply.value);
    cleanLinks(*chart);
    if (!shows(s)) {                                                    // the widget has moved on: for later
        if (!reply.error) keep(s, chart);
        return;
    }
    WidgetInfo& info = view_->info;
    info.refreshing = false;
    if (reply.error) {
        // Over the whole widget only if it has nothing of this chart to show, else in the footer
        if (loaded_ != s) {
            chart_ = std::make_shared<std::vector<ChartItem>>();
            view_->setChart({});
        }
        info.state = chart_->empty() ? WidgetState::Error : WidgetState::Ready;
        info.message = (chart_->empty() ? "" : "Refresh failed: ") + reply.error->message;
        host_.redraw();
        return;
    }
    info.message.reset();
    pictures_.clear();
    showChart(chart, s_.clock->wall());
    keep(s, chart);
    host_.redraw();
}

void WidgetModel::fetchToday(const std::string& user) {
    s_.api.fetchRecentCount(user, unixSeconds(midnight()), life_.guard([this, s = screen()](const ApiReply<std::int64_t>& reply) {
        if (reply.error) return;
        view_->info.scrobbledToday = reply.value;
        host_.redraw();
        if (Entry* const entry = cached(s)) entry->scrobbledToday = reply.value;
    }));
}

WidgetModel::Entry* WidgetModel::cached(const Screen& s) {
    const auto found = cache_.find(s);
    if (found == cache_.end()) return nullptr;
    const std::int64_t stored = s_.settings.get(Settings::kCacheDuration);
    const std::chrono::duration<double> longest(static_cast<double>(view_->info.slideshowActive ? std::max(stored, kSlideshowCache) : stored));
    if (s_.clock->wall() - found->second.updated > longest) {
        cache_.erase(found);
        return nullptr;
    }
    return &found->second;
}

/// For later, and finds its pictures
void WidgetModel::keep(const Screen& s, const ChartPtr& chart) {
    cache_[s] = {chart, s_.clock->wall(), view_->info.scrobbledToday, {}};
    Pictures there;
    for (std::size_t i = 0; i < chart->size(); ++i) {
        // A copy: what is found at once is written into the chart
        const std::string url = (*chart)[i].imageUrl;
        if (!url.empty()) {
            if (const WidgetPicturePtr picture = s_.pictures->cached(url)) there[url] = picture;
            else loadChartPicture(s, url);
        } else if (s.kind == ChartKind::Artists) {
            findArtistPicture(s, chart, i);
        } else if (s.kind == ChartKind::Tracks) {
            findTrackPicture(s, chart, i);
        }
    }
    addChartPictures(s, there);
}

/// Last.fm's charts have no pictures of artists
void WidgetModel::findArtistPicture(const Screen& s, const ChartPtr& chart, std::size_t item) {
    const std::string artist = (*chart)[item].artist;
    if (artist.empty()) return;
    s_.artistImages.find(artist, life_.guard([this, s, chart, item](const ApiReply<ArtistImages::Image>& reply) {
        if (reply.value) foundPicture(s, chart, item, cleaned(*reply.value));
    }));
}

/// Nor of tracks, and they don't name the album
void WidgetModel::findTrackPicture(const Screen& s, const ChartPtr& chart, std::size_t item) {
    const ChartItem track = (*chart)[item];
    if (track.artist.empty() || track.name.empty()) return;
    s_.api.fetchTrackInfo(track.artist, track.name, life_.guard([this, s, chart, item](const ApiReply<LastFmReply::TrackInfo>& reply) {
        const std::string url = cleaned(reply.value.imageUrl);
        if (!url.empty() && reply.value.albumName) (*chart)[item].albumName = reply.value.albumName;
        foundPicture(s, chart, item, url);
    }));
}

/// Doesn't draw: the picture itself will
void WidgetModel::foundPicture(const Screen& s, const ChartPtr& chart, std::size_t item, const std::string& url) {
    if (url.empty()) return;
    (*chart)[item].imageUrl = url;
    if (chart == chart_) view_->setPictureUrl(item, url);
    if (const WidgetPicturePtr picture = s_.pictures->cached(url)) addChartPictures(s, {{url, picture}});
    else loadChartPicture(s, url);
}

void WidgetModel::loadChartPicture(const Screen& s, const std::string& url) {
    s_.pictures->load(url, life_.guard([this, s, url](const WidgetPicturePtr& picture) { addChartPictures(s, {{url, picture}}); }));
}

void WidgetModel::addChartPictures(const Screen& s, const Pictures& more) {
    if (more.empty()) return;
    const auto addTo = [&](Pictures& all) { for (const auto& [url, picture] : more) all.insert_or_assign(url, picture); };
    if (Entry* const entry = cached(s)) addTo(entry->pictures);
    if (!shows(s)) return;
    addTo(pictures_);
    host_.redraw();
}

WidgetPicturePtr WidgetModel::pictureAt(const std::string& url) const {
    const auto found = pictures_.find(url);
    return found == pictures_.end() ? nullptr : found->second;
}

// MARK: Recent tracks

void WidgetModel::fetchPlays() {
    const std::string* const name = user();
    if (!name) {
        view_->info.refreshing = false;
        return;
    }
    const std::int64_t count = view_->info.trackCount;
    s_.api.fetchRecentPlays(*name, count, life_.guard([this, count](const ApiReply<std::vector<RecentPlay>>& reply) {
        if (view_->mode() == WidgetMode::Tracks && view_->info.trackCount == count) playsCame(reply);
    }));
}

void WidgetModel::playsCame(const ApiReply<std::vector<RecentPlay>>& reply) {
    WidgetInfo& info = view_->info;
    info.refreshing = false;
    if (reply.error) {
        info.state = plays_.empty() ? WidgetState::Error : WidgetState::Ready;
        info.message = (plays_.empty() ? "" : "Refresh failed: ") + reply.error->message;
        host_.redraw();
        return;
    }
    plays_ = reply.value;
    cleanLinks(plays_);
    view_->setRecentPlays(plays_);
    info.message.reset();
    info.updated = s_.clock->wall();
    info.state = stateFor(plays_.empty());
    loadPlayPictures();
    host_.redraw();
}

void WidgetModel::loadPlayPictures() {
    for (const RecentPlay& play : plays_) {
        if (play.imageUrl.empty()) continue;
        if (const WidgetPicturePtr picture = s_.pictures->cached(play.imageUrl)) {
            pictures_[play.imageUrl] = picture;
            continue;
        }
        s_.pictures->load(play.imageUrl, life_.guard([this, url = play.imageUrl](const WidgetPicturePtr& picture) {
            if (view_->mode() != WidgetMode::Tracks) return;
            pictures_[url] = picture;
            host_.redraw();
        }));
    }
}

// MARK: Slideshow

bool WidgetModel::slideshowRuns() const { return view_->info.slideshowActive && visible_ && user(); }

void WidgetModel::startCountdown() {
    countdown_.reset();
    if (!slideshowRuns()) return;
    countdown_ = s_.executor->after(std::chrono::seconds(view_->info.slideshowInterval), [this] {
        countdown_.reset();
        if (!slideshowRuns()) return;
        if (host_.isSeen()) nextSlide();
        startCountdown();
    }, WhileTracking::Wait);
}

void WidgetModel::restartCountdown() {
    if (countdown_) startCountdown();
}

void WidgetModel::updateCountdown() {
    if (!slideshowRuns()) countdown_.reset();
    else if (!countdown_) startCountdown();
}

void WidgetModel::nextSlide() {
    const int now = WidgetSlideshow::screenFor(view_->mode() == WidgetMode::Tracks, static_cast<int>(view_->kind()));
    const int next = WidgetSlideshow::nextScreen(now, view_->info.slideshowScreens, s_.settings.get(Settings::kStatsEnabled));
    if (next == now) return;
    if (next == WidgetSlideshow::RecentTracks) {
        selectMode(WidgetMode::Tracks);
        return;
    }
    const auto kind = static_cast<ChartKind>(WidgetSlideshow::chartTypeForScreen(next));
    if (view_->mode() == WidgetMode::Charts) {
        selectKind(kind);
    } else {
        view_->setKind(kind);                                           // first, so that only one chart is asked for
        selectMode(WidgetMode::Charts);
    }
}

// MARK: Streak

WallTime WidgetModel::midnight() const { return s_.calendar->startOfDay(s_.calendar->local(s_.clock->wall()).date); }

bool WidgetModel::streakIsValid() const {
    const std::chrono::duration<double> longest(static_cast<double>(s_.settings.get(Settings::kStreakCacheDuration)));
    // Another time zone ends it only by its midnight, not by its name
    return s_.streak.isValid(longest, s_.clock->wall(), midnight(), s_.streak.timezoneName.value_or(""));
}

void WidgetModel::startStreak() {
    showStreak();
    if (!s_.streak.needsMoreDiscovery() && streakIsValid()) return;
    if (streakRun_) return;
    s_.streak.discoveryInProgress = true;
    streakRun_ = s_.streaks.start(*user(), life_.guard([this](std::int64_t days, bool, std::int64_t checked) {
        s_.streak.streakDays = days;
        s_.streak.lastCheckedDay = checked;
        showStreak();
    }), life_.guard([this](const StreakDiscovery::Outcome& o) {
        streakRun_.reset();
        StreakCache& known = s_.streak;
        known.discoveryInProgress = false;
        if (!o.error) {                                                 // else what progress has told stays
            known.streakDays = o.days;
            known.scrobbledToday = o.scrobbledToday;
            known.isDiscoveryComplete = o.complete;
            known.calculatedAt = o.calculatedAt;
            known.todayMidnight = midnight();
            known.timezoneName = "";
        }
        showStreak();
    }));
}

void WidgetModel::showStreak() {
    const StreakCache& known = s_.streak;
    WidgetInfo& info = view_->info;
    info.streakDays = known.streakDays;
    info.streakNeedsContinuation = !known.scrobbledToday && known.streakDays > 0;
    info.streakDiscoveryInProgress = known.discoveryInProgress;
    host_.redraw();
}

JL_COMPONENT_END
