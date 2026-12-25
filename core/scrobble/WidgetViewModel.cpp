#include "scrobble/WidgetViewModel.h"

#include "scrobble/WidgetSlideshow.h"

#include <numbers>

JL_COMPONENT_BEGIN(scrobble)

using namespace WidgetLayout;

namespace {

constexpr double kArrowWidth = 32;                  // the strip that is clicked, over the whole height
constexpr double kArrowChevronSize = 16;
constexpr double kArrowShadeRadius = 24;            // reaches the widget's edge: 16 to the content's and 8 of padding
constexpr double kTrackArtSize = 36;
constexpr double kWheelLine = 20;
constexpr double kFooterTextHeight = 14;

constexpr Font kPillFont{FontRole::Body, 11, 500};
constexpr Font kMessageFont{FontRole::Body, 13};
constexpr Font kFooterFont{FontRole::Body, 10};
constexpr Font kRankFont{FontRole::Body, 9, 700};
constexpr Font kTrackFont{FontRole::Body, 12, 500};
constexpr Font kArtistFont{FontRole::Body, 11};

Paint grey(double white, double alpha) { return {Colour{{white, white, white, alpha}}}; }

constexpr Stroke::Cap kRound = Stroke::Cap::Round;

Shape lines(std::initializer_list<std::vector<Point>> parts) {
    Path path;
    for (const std::vector<Point>& points : parts) addLines(path, points);
    return Shape::of(std::move(path));
}

std::optional<std::size_t> firstAt(const std::vector<Rect>& rects, Point at) {
    for (std::size_t i = 0; i < rects.size(); ++i)
        if (rects[i].contains(at)) return i;
    return std::nullopt;
}

Point bottomLeft(const Rect& r) { return {r.x, r.bottom()}; }

/// The middle of a picture, filling the box. Nothing for a picture without a size.
std::optional<Plan::Picture> filling(const std::string& url, Size size, const Rect& box) {
    if (size.w <= 0 || size.h <= 0) return std::nullopt;
    return Plan::Picture{url, box, aspectFillSourceRect(size, {box.w, box.h})};
}

std::optional<Size> sizeOfPicture(const PictureSizes& pictures, const std::string& url) {
    return url.empty() || !pictures ? std::nullopt : pictures(url);
}

} // namespace

double fadedArrows(double from, double to, double seconds) {
    const double left = 1 - std::min(1.0, seconds / kArrowFadeSeconds);
    return from + (to - from) * (1 - left * left);
}

// What is shown

void WidgetViewModel::setMode(WidgetMode mode) {
    if (mode_ != mode) scroll_ = 0;
    mode_ = mode;
}
void WidgetViewModel::setPeriod(ChartPeriod period) {
    if (period_ != period) scroll_ = 0;
    period_ = period;
}
void WidgetViewModel::setKind(ChartKind kind) {
    if (kind_ != kind) scroll_ = 0;
    kind_ = kind;
}
void WidgetViewModel::setChart(std::vector<ChartItem> items) {
    chart_ = std::move(items);
    scroll_ = 0;
}
void WidgetViewModel::setRecentPlays(std::vector<RecentPlay> plays) {
    plays_ = std::move(plays);
    scroll_ = 0;
}
void WidgetViewModel::setPictureUrl(std::size_t chartItem, std::string url) {
    if (chartItem < chart_.size()) chart_[chartItem].imageUrl = std::move(url);
}

std::vector<TileMove> WidgetViewModel::setStyle(DisplayStyle style, Size bounds, bool animated) {
    if (style_ == style) return {};
    style_ = style;
    if (!animated || chart_.empty()) return {};

    const std::vector<Rect> before = places_.tiles;
    layOut(bounds);
    // A tile has corners of its own only on the way
    const auto radius = [](DisplayStyle s, const Rect& r) { return std::min(s == DisplayStyle::Grid ? 4.0 : 1000.0, std::min(r.w, r.h) / 2); };
    const DisplayStyle old = style == DisplayStyle::Grid ? DisplayStyle::Bubbles : DisplayStyle::Grid;
    std::vector<TileMove> moves;
    for (std::size_t i = 0; i < std::min(before.size(), places_.tiles.size()); ++i) {
        const Rect& from = before[i];
        const Rect& to = places_.tiles[i];
        moves.push_back({from, to, radius(old, from), radius(style, to), i < chart_.size() ? chart_[i].imageUrl : std::string()});
    }
    movingTiles_ = !moves.empty();
    return moves;
}

// Where things are

Size WidgetViewModel::sizeOf(std::string_view text, const Font& font) {
    const TextMetrics m = text_->measure(text, font);
    return {m.width, m.height};
}

void WidgetViewModel::layOut(Size bounds) {
    const bool charts = mode_ == WidgetMode::Charts;
    const auto widthOf = [&](std::string_view title) { return sizeOf(title, kPillFont).w; };
    const HeaderGeometry header = headerGeometry(kPadding, bounds.w - kPadding * 2, charts, widthOf(title(mode_)), charts ? widthOf(title(period_)) : 0,
                                                 charts ? widthOf(title(kind_)) : 0, charts ? 0 : widthOf(trackCountTitle()));

    const ContentMode content = !charts ? ContentMode::TrackRows : style_ == DisplayStyle::Bubbles ? ContentMode::Bubbles : ContentMode::Grid;
    ContentGeometry items = contentGeometry(bounds, header.headerEndY, content, static_cast<std::int64_t>(charts ? chart_.size() : plays_.size()), scroll_);
    scroll_ = items.scrollOffset;

    places_ = {.profilePicture = header.profileImageRect, .link = header.linkButtonRect, .reload = header.reloadButtonRect,
               .slideshow = header.slideshowButtonRect, .mode = header.viewModePillRect, .period = header.periodPillRect,
               .kind = header.typePillRect, .trackCount = header.trackCountPillRect, .content = items.contentAreaRect,
               .tiles = {}, .rows = {}, .contentHeight = items.contentTotalHeight};
    (charts ? places_.tiles : places_.rows) = std::move(items.itemRects);
}

// Nothing may stay clickable where nothing is drawn any more. The arrows do, until the mouse moves.
void WidgetViewModel::forgetPlaces() {
    places_ = {};
    Hover left;
    left.leftArrow = hover_.leftArrow;
    left.rightArrow = hover_.rightArrow;
    left.tile = hover_.tile;
    left.row = hover_.row;
    hover_ = left;
}

// The mouse

void WidgetViewModel::leave() {
    inside_ = false;
    hover_ = {};
}

bool WidgetViewModel::hover(Point at) {
    const bool charts = mode_ == WidgetMode::Charts;
    Hover now;
    now.link = places_.link.contains(at);
    now.reload = places_.reload.contains(at);
    now.slideshow = places_.slideshow.contains(at);

    // At narrow widths the pills run under the buttons
    if (!now.link && !now.reload && !now.slideshow) {
        now.mode = places_.mode.contains(at);
        now.period = charts && places_.period.contains(at);
        now.kind = charts && places_.kind.contains(at);
        now.trackCount = !charts && places_.trackCount.contains(at);
    }
    if (info.state == WidgetState::Ready && places_.content.contains(at)) {
        now.leftArrow = at.x - places_.content.x < kArrowWidth;
        now.rightArrow = places_.content.right() - at.x < kArrowWidth;
    }
    (charts ? now.tile : now.row) = firstAt(charts ? places_.tiles : places_.rows, at);

    const bool changed = now != hover_;
    hover_ = now;
    return changed;
}

Rect WidgetViewModel::pillOf(WidgetMenu menu) const {
    switch (menu) {
        case WidgetMenu::Mode: return places_.mode;
        case WidgetMenu::Period: return places_.period;
        case WidgetMenu::Kind: return places_.kind;
        case WidgetMenu::TrackCount: return places_.trackCount;
        case WidgetMenu::Slideshow: return places_.slideshow;
        case WidgetMenu::Context: break;                                // opens where the mouse is
    }
    return {};
}

WidgetAction WidgetViewModel::showMenu(WidgetMenu menu) const { return {WidgetAction::Do::ShowMenu, 0, menu, bottomLeft(pillOf(menu))}; }

WidgetChoices WidgetViewModel::choices() const {
    return {.mode = mode_, .period = period_, .kind = kind_, .trackCount = info.trackCount, .interval = info.slideshowInterval, .screens = info.slideshowScreens};
}

std::optional<WidgetAction> WidgetViewModel::press(Point at, bool asSecondary) const {
    using Do = WidgetAction::Do;
    const bool charts = mode_ == WidgetMode::Charts;
    if (places_.link.contains(at)) return WidgetAction{Do::OpenProfile};
    if (places_.slideshow.contains(at)) return asSecondary ? showMenu(WidgetMenu::Slideshow) : WidgetAction{Do::ToggleSlideshow};
    if (places_.reload.contains(at)) return WidgetAction{Do::Refresh};

    if (hover_.mode) return showMenu(WidgetMenu::Mode);
    if (hover_.period && charts) return showMenu(WidgetMenu::Period);
    if (hover_.kind && charts) return showMenu(WidgetMenu::Kind);
    if (hover_.trackCount && !charts) return showMenu(WidgetMenu::TrackCount);
    if (hover_.leftArrow) return WidgetAction{Do::PreviousMode};
    if (hover_.rightArrow) return WidgetAction{Do::NextMode};

    if (const auto item = firstAt(charts ? places_.tiles : places_.rows, at))
        return WidgetAction{charts ? Do::OpenAlbum : Do::OpenTrack, static_cast<std::int64_t>(*item)};
    return std::nullopt;
}

WidgetAction WidgetViewModel::secondaryPress(Point at) const {
    if (places_.slideshow.contains(at)) return showMenu(WidgetMenu::Slideshow);
    return {WidgetAction::Do::ShowContextMenu, 0, WidgetMenu::Mode, at};
}

WidgetViewModel::Wheel WidgetViewModel::wheel(Point at, const WheelInput& by) {
    if (info.state != WidgetState::Ready || places_.content.empty()) return Wheel::Taken;
    if (!places_.content.contains(at)) return Wheel::PassOn;
    if (places_.contentHeight <= places_.content.h) return Wheel::Taken;
    scroll_ = clampScrollOffset(scroll_ - by.dy * (by.precise ? 1 : kWheelLine), places_.contentHeight, places_.content.h);
    return Wheel::Redraw;
}

// The picture

WidgetPlan WidgetViewModel::draw(Size bounds, const PictureSizes& pictures) {
    WidgetPlan plan;
    switch (info.state) {
        case WidgetState::Loading:
        case WidgetState::SignedOut: {
            forgetPlaces();
            const std::string text = info.state == WidgetState::Loading ? "Loading..." : "Not signed in to Last.fm";
            const Size size = sizeOf(text, kMessageFont);
            plan.push_back(Plan::Text{text, {(bounds.w - size.w) / 2, (bounds.h - size.h) / 2, size.w, size.h}, kMessageFont, {Role::SecondaryText}});
            break;
        }
        case WidgetState::Empty: drawMessage(plan, bounds, "No listening data yet", Role::SecondaryText); break;
        case WidgetState::Error: drawMessage(plan, bounds, info.message.value_or("Error loading data"), Role::Red); break;
        case WidgetState::Ready: drawReady(plan, bounds, pictures); break;
    }
    if (hover_.tile && *hover_.tile < chart_.size() && *hover_.tile < places_.tiles.size()) drawTooltip(plan, bounds, *hover_.tile);
    if (info.refreshing) drawVeil(plan, bounds);
    return plan;
}

// The header stays usable, the message is in the middle of the content below it
void WidgetViewModel::drawMessage(WidgetPlan& plan, Size bounds, std::string text, Role role) {
    const Size size = sizeOf(text, kMessageFont);
    if (info.username.empty()) {
        forgetPlaces();
        plan.push_back(Plan::Text{std::move(text), {(bounds.w - size.w) / 2, (bounds.h - size.h) / 2, size.w, size.h}, kMessageFont, {role}});
        return;
    }
    layOut(bounds);
    places_.tiles.clear();
    places_.rows.clear();
    drawHeader(plan);
    const Point middle = places_.content.centre();
    plan.push_back(Plan::Text{std::move(text), {middle.x - size.w / 2, middle.y - size.h / 2, size.w, size.h}, kMessageFont, {role}});
}

void WidgetViewModel::drawReady(WidgetPlan& plan, Size bounds, const PictureSizes& pictures) {
    layOut(bounds);
    drawHeader(plan);

    plan.push_back(Plan::Clip{Shape::of(places_.content)});
    if (mode_ == WidgetMode::Tracks) drawRows(plan, pictures);
    else if (movingTiles_) {}
    else if (style_ == DisplayStyle::Bubbles) drawBubbles(plan, pictures);
    else drawGrid(plan, pictures);
    plan.push_back(Plan::EndClip{});

    if (inside_ && arrowOpacity > 0.01) {
        const Rect& c = places_.content;
        drawArrow(plan, {c.x, c.y, kArrowWidth, c.h}, true, hover_.leftArrow);
        drawArrow(plan, {c.x + c.w - kArrowWidth, c.y, kArrowWidth, c.h}, false, hover_.rightArrow);
    }
    drawFooter(plan, bounds);
}

void WidgetViewModel::drawHeader(WidgetPlan& plan) {
    if (info.hasProfilePicture) {
        plan.push_back(Plan::Clip{Shape::rounded(places_.profilePicture, places_.profilePicture.w / 2)});
        plan.push_back(Plan::ProfilePicture{places_.profilePicture});
        plan.push_back(Plan::EndClip{});
    } else {
        plan.push_back(Plan::Fill{Shape::ellipse(places_.profilePicture), {Role::TertiaryText}});
    }

    drawPill(plan, title(mode_), places_.mode, hover_.mode);
    if (mode_ == WidgetMode::Charts) {
        drawPill(plan, title(period_), places_.period, hover_.period);
        drawPill(plan, title(kind_), places_.kind, hover_.kind);
    } else {
        drawPill(plan, trackCountTitle(), places_.trackCount, hover_.trackCount);
    }

    // After the pills, which run under the buttons at narrow widths
    const auto button = [](bool hovered) { return Paint{hovered ? Role::Accent : Role::SecondaryText}; };
    const Rect icon = places_.link.inset(5, 5);
    const double x = icon.x, y = icon.y, s = icon.w;
    plan.push_back(Plan::Line{lines({{{x + s * 0.4, y}, {x, y}, {x, y + s}, {x + s, y + s}, {x + s, y + s * 0.6}},      // a box, open at one corner
                                     {{x + s * 0.4, y + s * 0.6}, {x + s, y}},                                           // the arrow out of it
                                     {{x + s * 0.6, y}, {x + s, y}, {x + s, y + s * 0.4}}}),
                              button(hover_.link), {1.5, kRound}});
    plan.push_back(Plan::Symbol{Plan::Symbol::Kind::Reload, places_.reload, {button(hover_.reload)}, "Reload"});
    if (info.slideshowActive)
        plan.push_back(Plan::Symbol{Plan::Symbol::Kind::SlideshowOn, places_.slideshow, {grey(1, 1), {Role::Accent}}, "Stop slideshow"});
    else
        plan.push_back(Plan::Symbol{Plan::Symbol::Kind::Slideshow, places_.slideshow, {button(hover_.slideshow)}, "Start slideshow"});
}

void WidgetViewModel::drawPill(WidgetPlan& plan, std::string title, const Rect& pill, bool hovered) {
    if (pill.empty()) return;
    const double middle = pill.centre().y;
    plan.push_back(Plan::Fill{Shape::rounded(pill, pill.h / 2), grey(0.5, hovered ? 0.2 : 0.12)});

    const Size size = sizeOf(title, kPillFont);
    const double x = pill.x + kPillPadH;
    plan.push_back(Plan::Text{std::move(title), {x, middle - size.h / 2, size.w, size.h}, kPillFont, {Role::Text}});

    constexpr double kChevron = 4;                  // as high, and twice as wide
    const double left = x + size.w + 4;
    plan.push_back(Plan::Line{lines({{{left, middle - kChevron / 2}, {left + kChevron, middle + kChevron / 2}, {left + kChevron * 2, middle - kChevron / 2}}}),
                              {hovered ? Role::Accent : Role::SecondaryText}, {1.2, kRound}});
}

void WidgetViewModel::drawBubbles(WidgetPlan& plan, const PictureSizes& pictures) {
    for (std::size_t i = 0; i < std::min(chart_.size(), places_.tiles.size()); ++i) {
        const ChartItem& item = chart_[i];
        const Rect& box = places_.tiles[i];
        const Shape circle = Shape::ellipse(box);
        if (const auto size = sizeOfPicture(pictures, item.imageUrl)) {
            plan.push_back(Plan::Clip{circle});
            if (auto picture = filling(item.imageUrl, *size, box)) plan.push_back(std::move(*picture));
            plan.push_back(Plan::EndClip{});
        } else {
            plan.push_back(Plan::Fill{circle, {Role::TertiaryText}});
            if (!item.name.empty()) {
                const double r = box.w / 2, inset = r * 0.3;
                const Point middle = box.centre();
                plan.push_back(Plan::Text{item.name, {middle.x - r + inset, middle.y - r * 0.4, box.w - inset * 2, r * 0.8},
                                          {FontRole::Body, std::max(8.0, r * 0.25)}, {Role::SecondaryText}, Plan::Text::Fit::Wrapped, true});
            }
        }
        plan.push_back(Plan::Line{circle, grey(0.5, 0.2), {1}});
    }
}

void WidgetViewModel::drawGrid(WidgetPlan& plan, const PictureSizes& pictures) {
    for (std::size_t i = 0; i < std::min(chart_.size(), places_.tiles.size()); ++i) {
        const ChartItem& item = chart_[i];
        const Rect& box = places_.tiles[i];
        if (const auto size = sizeOfPicture(pictures, item.imageUrl)) {
            if (auto picture = filling(item.imageUrl, *size, box)) plan.push_back(std::move(*picture));
        } else {
            plan.push_back(Plan::Fill{Shape::of(box), {Role::TertiaryText}, std::nullopt, true});
            if (!item.name.empty())                 // below the rank
                plan.push_back(Plan::Text{item.name, {box.x + 4, box.y + 24, box.w - 8, box.w - 28}, {FontRole::Body, 10}, {Role::SecondaryText},
                                          Plan::Text::Fit::Wrapped, true});
        }
        std::string rank = std::to_string(item.rank);
        const Size size = sizeOf(rank, kRankFont);
        plan.push_back(Plan::Fill{Shape::rounded({box.x + 2, box.y + 2, size.w + 6, size.h + 2}, 3), grey(0, 0.6)});
        plan.push_back(Plan::Text{std::move(rank), {box.x + 5, box.y + 3, size.w, size.h}, kRankFont, grey(1, 1)});
    }
}

void WidgetViewModel::drawRows(WidgetPlan& plan, const PictureSizes& pictures) {
    const Rect& content = places_.content;
    const double right = kPadding + content.w;
    if (plays_.empty()) {
        constexpr Font font{FontRole::Body, 12};
        const std::string text = "No recent tracks";
        const Size size = sizeOf(text, font);
        plan.push_back(Plan::Text{text, {kPadding + (content.w - size.w) / 2, content.centre().y - size.h / 2, size.w, size.h}, font, {Role::SecondaryText}});
        return;
    }

    constexpr double kArtPad = 4;
    const WallTime now = clock_->wall();
    for (std::size_t i = 0; i < std::min(plays_.size(), places_.rows.size()); ++i) {
        const RecentPlay& play = plays_[i];
        const Rect& row = places_.rows[i];
        if (row.y + kTrackRowHeight < content.y || row.y > content.bottom()) continue;

        if (hover_.row == i) plan.push_back(Plan::Fill{Shape::rounded(row, 4), grey(0.5, 0.08)});
        if (play.isNowPlaying) plan.push_back(Plan::Fill{Shape::of({kPadding, row.y + kArtPad, 2, kTrackRowHeight - kArtPad * 2}), {Role::Accent}});

        const Rect art{kPadding + (play.isNowPlaying ? 6 : 0) + kArtPad, row.y + (kTrackRowHeight - kTrackArtSize) / 2, kTrackArtSize, kTrackArtSize};
        if (sizeOfPicture(pictures, play.imageUrl)) {
            plan.push_back(Plan::Clip{Shape::rounded(art, 4)});
            plan.push_back(Plan::Picture{play.imageUrl, art});
            plan.push_back(Plan::EndClip{});
        } else {
            plan.push_back(Plan::Fill{Shape::rounded(art, 4), {Role::TertiaryText}});
        }

        const Font timeFont{FontRole::Body, 10, play.isNowPlaying ? 500 : 400};
        std::string time = relativeTimeText(play, now);
        const Size timeSize = sizeOf(time, timeFont);
        const double left = art.right() + 8, width = right - left - timeSize.w - 8;
        const double nameY = row.y + kTrackRowHeight / 2 - 14;
        plan.push_back(Plan::Text{play.name, {left, nameY, width, 16}, kTrackFont, {Role::Text}, Plan::Text::Fit::Cut});
        plan.push_back(Plan::Text{play.artist, {left, nameY + 15, width, 14}, kArtistFont, {Role::SecondaryText}, Plan::Text::Fit::Cut});
        plan.push_back(Plan::Text{std::move(time), {right - timeSize.w, row.y + (kTrackRowHeight - timeSize.h) / 2, timeSize.w, timeSize.h}, timeFont,
                                  {play.isNowPlaying ? Role::Accent : Role::TertiaryText}});

        if (i + 1 < plays_.size()) {
            const double y = row.y + kTrackRowHeight;
            plan.push_back(Plan::Line{lines({{{left, y}, {right, y}}}), {Role::Separator}, {0.5}});
        }
    }
}

void WidgetViewModel::drawArrow(WidgetPlan& plan, const Rect& strip, bool left, bool hovered) {
    const double alpha = arrowOpacity * 0.7;
    const Point middle = strip.centre();

    // Only behind the chevron, though the whole strip can be clicked
    const double dark = alpha * (hovered ? 0.7 : 0.5);
    const auto stop = [](double at, double a) { return std::pair{at, Colour{{0, 0, 0, a}}}; };
    plan.push_back(Plan::Shade{{.radial = true, .from = middle, .to = middle, .radius = kArrowShadeRadius, .stops = {stop(0, dark), stop(0.5, dark * 0.5), stop(1, 0)}}});

    const double tip = left ? -kArrowChevronSize / 3 : kArrowChevronSize / 3;
    plan.push_back(Plan::Line{lines({{{middle.x - tip, middle.y - kArrowChevronSize / 2}, {middle.x + tip, middle.y}, {middle.x - tip, middle.y + kArrowChevronSize / 2}}}),
                              grey(1, alpha * (hovered ? 1.0 : 0.8)), {2.5, kRound}});
}

// "15 day streak | 7 scrobbles today | 2 queued         Updated 14:32"
void WidgetViewModel::drawFooter(WidgetPlan& plan, Size bounds) {
    const double y = bounds.h - kFooterHeight - kPadding, width = bounds.w - kPadding * 2;
    const Rect line{kPadding, y, width, kFooterTextHeight};
    if (info.message && !info.message->empty()) {
        plan.push_back(Plan::Text{WidgetFooterErrorText(*info.message), line, kFooterFont, {Role::Orange}, Plan::Text::Fit::Wrapped});
        return;
    }
    plan.push_back(Plan::Text{WidgetFooterStatusText(info.streakEnabled, info.streakDays, info.streakDiscoveryInProgress, info.streakNeedsContinuation,
                                                     info.scrobbledToday, info.queued),
                              line, kFooterFont, {Role::TertiaryText}, Plan::Text::Fit::Wrapped});
    if (info.updated) {
        std::string text = "Updated " + timeOfDay_->displayDate(*info.updated);
        const double w = sizeOf(text, kFooterFont).w;
        plan.push_back(Plan::Text{std::move(text), {kPadding + width - w, y, w, kFooterTextHeight}, kFooterFont, {Role::TertiaryText}, Plan::Text::Fit::Wrapped});
    }
}

void WidgetViewModel::drawTooltip(WidgetPlan& plan, Size bounds, std::size_t index) {
    const ChartItem& item = chart_[index];
    const Rect& tile = places_.tiles[index];

    struct Part { std::string text; Font font; Paint paint; Size size; };
    // The rank has no place in a bubble
    const std::string rank = style_ == DisplayStyle::Bubbles && item.rank > 0 ? "#" + std::to_string(item.rank) + " - " : "";
    Part parts[] = {{item.name.empty() ? "Unknown Album" : item.name, {FontRole::Body, 11, 600}, grey(1, 1), {}},
                    {item.artist.empty() ? "Unknown Artist" : item.artist, {FontRole::Body, 10}, grey(0.85, 1), {}},
                    {rank + std::to_string(item.playcount) + " plays", {FontRole::Body, 9}, grey(0.7, 1), {}}};
    double width = 0, height = 14;
    for (Part& p : parts) {
        p.size = sizeOf(p.text, p.font);
        width = std::max(width, p.size.w);
        height += p.size.h;
    }
    width = std::max(std::min(width + 16, 250.0), 100.0);

    // Below the tile, or above it if there is no room
    double x = std::max(tile.x + (tile.w - width) / 2, kPadding);
    if (x + width > bounds.w - kPadding) x = bounds.w - kPadding - width;
    double y = tile.bottom() + 4;
    if (y + height > bounds.h - kPadding) y = tile.y - height - 4;

    const Shape box = Shape::rounded({x, y, width, height}, 6);
    plan.push_back(Plan::Fill{box, grey(0.15, 0.95), Shadow{0, -2, 6, Colour{{0, 0, 0, 0.4}}}});
    plan.push_back(Plan::Line{box, grey(0.3, 1), {1}});
    y += 6;
    for (Part& p : parts) {
        plan.push_back(Plan::Text{std::move(p.text), {x + 8, y, width - 16, p.size.h}, p.font, p.paint, Plan::Text::Fit::Wrapped});
        y += p.size.h + 2;
    }
}

void WidgetViewModel::drawVeil(WidgetPlan& plan, Size bounds) {
    plan.push_back(Plan::Fill{Shape::of({0, 0, bounds.w, bounds.h}), grey(0, 0.3)});

    // Dots in a circle, each lighter than the one before
    constexpr int kDots = 8;
    constexpr double kDotRadius = 3, kCircle = 32.0 / 2 - kDotRadius;
    for (int i = 0; i < kDots; ++i) {
        const double part = static_cast<double>(i) / kDots;
        const double angle = part * 2 * std::numbers::pi - std::numbers::pi / 2;
        const double x = bounds.w / 2 + std::cos(angle) * kCircle, y = bounds.h / 2 + std::sin(angle) * kCircle;
        plan.push_back(Plan::Fill{Shape::ellipse({x - kDotRadius, y - kDotRadius, kDotRadius * 2, kDotRadius * 2}), grey(1, 0.3 + 0.7 * part)});
    }
}

JL_COMPONENT_END
