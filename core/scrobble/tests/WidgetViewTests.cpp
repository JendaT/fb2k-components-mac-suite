//
//  WidgetViewTests.cpp
//  foo_jl_scrobble_mac
//
//  fixtures/widget_view.txt with the model alone, and what that file can't show.
//  Tests/WidgetViewTests.mm runs the same file with the real view.
//

#include "scrobble/WidgetColour.h"
#include "scrobble/WidgetSlideshow.h"
#include "scrobble/WidgetViewModel.h"

#include "common/tests/Fakes.h"
#include "WidgetScript.h"

using namespace jl;
using namespace jl::scrobble;
using widget::shown;

namespace {

struct ScriptMeasurer final : TextMeasurer {
    std::vector<std::pair<std::string, Font>> asked;
    TextMetrics measure(std::string_view text, const Font& font) override {
        asked.emplace_back(text, font);
        const Size s = widget::textSize(text, font.size);
        return {.width = s.w, .height = s.h};
    }
    TextSpan span(std::string_view, const Font&, std::size_t, std::size_t) override { return {}; }
    std::string truncated(std::string_view text, const Font&, double) override { return std::string(text); }
    double wrappedHeight(std::string_view, const Font&, double, int) override { return 0; }
};

struct ScriptCalendar final : LocalCalendar {
    CivilTime local(WallTime t) const override { return FixedCalendar().local(t); }
    WallTime startOfDay(Date d) const override { return FixedCalendar().startOfDay(d); }
    std::string displayDate(WallTime) const override { return widget::kTimeOfDay; }
};

std::string shownPaint(const Paint& p) {
    if (const Role* role = std::get_if<Role>(&p.source)) {
        switch (*role) {
            case Role::Text: return "text";
            case Role::SecondaryText: return "secondary";
            case Role::TertiaryText: return "tertiary";
            case Role::Accent: return "accent";
            case Role::Separator: return "separator";
            case Role::Red: return "red";
            case Role::Orange: return "orange";
            default: return "another role";
        }
    }
    const Rgba c = std::get<Colour>(p.source).value;
    return c.r == c.g && c.g == c.b ? widget::grey(c.r, c.a * p.alpha) : "not grey";
}

Rect boundsOf(const Shape& s) {
    if (const Rect& r = s.rect; s.kind != Shape::Kind::Path)     // AppKit turns negative sides round
        return {std::min(r.x, r.right()), std::min(r.y, r.bottom()), std::abs(r.w), std::abs(r.h)};
    double left = 1e9, top = 1e9, right = -1e9, bottom = -1e9;
    for (const PathSegment& p : s.path) {
        left = std::min(left, p.a.x), right = std::max(right, p.a.x);
        top = std::min(top, p.a.y), bottom = std::max(bottom, p.a.y);
    }
    return {left, top, right - left, bottom - top};
}

// As the file has them. A plain rectangle is filled by a function there, which it doesn't see.
struct Describer {
    std::vector<std::string>& notes;
    void operator()(const Plan::Clip& s) const { notes.push_back("clip " + shown(boundsOf(s.shape))); }
    void operator()(const Plan::EndClip&) const {}
    void operator()(const Plan::Fill& s) const {
        if (s.shape.kind == Shape::Kind::Rect) return;
        if (s.shadow) notes.push_back("shadow " + shown(s.shadow->dx) + "," + shown(s.shadow->dy) + " " + shown(s.shadow->blur) + " " + shownPaint({s.shadow->colour}));
        notes.push_back("fill " + shown(boundsOf(s.shape)) + " " + shownPaint(s.paint));
    }
    void operator()(const Plan::Line& s) const {
        notes.push_back("line " + shown(boundsOf(s.shape)) + " " + shown(s.stroke.width) + (s.stroke.cap == Stroke::Cap::Round ? " round " : " ") + shownPaint(s.paint));
    }
    void operator()(const Plan::Text& s) const {
        const int w = s.font.weight;
        notes.push_back("text " + (s.fit == Plan::Text::Fit::Free ? shown(Point{s.box.x, s.box.y}) : shown(s.box)) + " " + shown(s.font.size) +
                        (w == 700 ? " bold" : w == 600 ? " semibold" : w == 500 ? " medium" : "") + (s.centred ? " centred" : "") +
                        (s.fit == Plan::Text::Fit::Cut ? " cut" : "") + " " + shownPaint(s.paint) + ": " + s.text);
    }
    void operator()(const Plan::Picture& s) const { notes.push_back("image " + shown(s.box) + " of " + shown(s.part.value_or(Rect{}))); }
    void operator()(const Plan::ProfilePicture& s) const { notes.push_back("image " + shown(s.box) + " of 0,0 0x0"); }
    void operator()(const Plan::Symbol& s) const { notes.push_back(std::string("symbol ") + s.spokenName); }
    void operator()(const Plan::Shade& s) const {
        std::string line = "shade " + shown(s.gradient.from) + " " + shown(s.gradient.radius);
        for (const auto& [at, colour] : s.gradient.stops) line += " " + shown(at) + " " + shownPaint({colour});
        notes.push_back(line);
    }
};

struct Bench {
    std::shared_ptr<ManualClock> clock = std::make_shared<ManualClock>();
    std::shared_ptr<ScriptMeasurer> measurer = std::make_shared<ScriptMeasurer>();
    WidgetViewModel model{measurer, clock, std::make_shared<ScriptCalendar>()};
    Size size{200, 300};

    void setAlbums(int count) {
        std::vector<ChartItem> items;
        for (const widget::Album& a : widget::albums(count)) {
            ChartItem& item = items.emplace_back();
            item.name = a.name, item.artist = a.artist, item.imageUrl = a.imageUrl;
            item.playcount = a.plays, item.rank = a.rank;
        }
        model.setChart(std::move(items));
    }
    void setPlays(int count, bool now) {
        std::vector<RecentPlay> plays;
        for (const widget::Play& p : widget::plays(count, now)) {
            RecentPlay& play = plays.emplace_back();
            play.name = p.name, play.artist = p.artist, play.imageUrl = p.imageUrl;
            play.playedAt = clock->wall() - std::chrono::seconds(p.secondsAgo);
            play.isNowPlaying = p.now;
        }
        model.setRecentPlays(std::move(plays));
    }
    WidgetPlan draw() { return model.draw(size, widget::pictureSize); }
};

class ModelRig final : public widget::Rig {
public:
    void set(const std::string& what, const widget::Arguments& a) override {
        using namespace widget;
        WidgetInfo& info = model.info;
        const auto on = [&](std::size_t i) { return whole(a.at(i)) != 0; };
        if (what == "size") bench.size = {number(a.at(0)), number(a.at(1))};
        else if (what == "state") {
            static const std::vector<std::string> states{"loading", "signed-out", "empty", "ready", "error"};
            info.state = static_cast<WidgetState>(std::ranges::find(states, a.at(0)) - states.begin());
        } else if (what == "user") info.username = a.empty() ? "" : a[0];
        else if (what == "picture") info.hasProfilePicture = on(0);
        else if (what == "mode") model.setMode(static_cast<WidgetMode>(whole(a.at(0))));
        else if (what == "period") model.setPeriod(static_cast<ChartPeriod>(whole(a.at(0))));
        else if (what == "type") model.setKind(static_cast<ChartKind>(whole(a.at(0))));
        else if (what == "style") model.setStyle(styleNamed(a.at(0)), bench.size, false);
        else if (what == "albums") bench.setAlbums(whole(a.at(0)));
        else if (what == "late-picture") model.setPictureUrl(static_cast<std::size_t>(whole(a.at(0))), picture(0));
        else if (what == "plays") bench.setPlays(whole(a.at(0)), a.size() > 1);
        else if (what == "count") info.trackCount = whole(a.at(0));
        else if (what == "today") info.scrobbledToday = whole(a.at(0));
        else if (what == "queued") info.queued = whole(a.at(0));
        else if (what == "updated") info.updated = on(0) ? std::optional(bench.clock->wall()) : std::nullopt;
        else if (what == "streak") {
            info.streakEnabled = true;
            info.streakDays = whole(a.at(0));
            info.streakNeedsContinuation = on(1);
            info.streakDiscoveryInProgress = on(2);
        } else if (what == "message") info.message = a.empty() ? std::nullopt : std::optional(joined(a, " "));
        else if (what == "refreshing") info.refreshing = on(0);
        else if (what == "slideshow") {
            info.slideshowActive = on(0);
            info.slideshowInterval = whole(a.at(1));
            info.slideshowScreens = whole(a.at(2));
        } else if (what == "arrows") model.arrowOpacity = number(a.at(0));
        else note("unknown: " + what);
    }
    void draw() override {
        for (const Plan::Step& step : bench.draw()) std::visit(Describer{notes}, step);
    }
    void enter() override { model.enter(); }
    void leave() override { model.leave(); }
    void move(Point at) override { if (model.hover(at)) note("redraw"); }
    void press(Point at) override { if (const auto action = model.press(at)) perform(*action); }
    void rightPress(Point at) override { perform(model.secondaryPress(at)); }
    void wheel(Point at, double dy, bool precise) override {
        const auto came = model.wheel(at, {.dy = dy, .precise = precise});
        if (came == WidgetViewModel::Wheel::Redraw) note("redraw");
        if (came == WidgetViewModel::Wheel::PassOn) note("passed on");
    }
    void choose(int item) override {
        const MenuItem& chosen = items.at(static_cast<std::size_t>(item));
        if (!chosen.enabled) note("disabled");
        else perform(actionFor(menu, chosen.id));
    }
    void animate(const std::string& style) override {
        for (const TileMove& m : model.setStyle(styleNamed(style), bench.size, true))
            note(shown(m.from) + " round " + shown(m.fromRadius) + " to " + shown(m.to) + " round " + shown(m.toRadius) + (widget::pictureSize(m.url) ? " picture" : ""));
    }
    void animationEnds() override { model.styleChangeEnded(); }

private:
    Bench bench;
    WidgetViewModel& model = bench.model;
    WidgetMenu menu{};
    std::vector<MenuItem> items;

    static DisplayStyle styleNamed(const std::string& name) { return name == "bubbles" ? DisplayStyle::Bubbles : DisplayStyle::Grid; }
    void perform(const WidgetAction& a) {
        using Do = WidgetAction::Do;
        const std::string value = std::to_string(a.value);
        switch (a.what) {
            case Do::OpenProfile: note("open profile"); break;
            case Do::Refresh: note("refresh"); break;
            case Do::ToggleSlideshow: note("toggle slideshow"); break;
            case Do::PreviousMode: note("previous mode"); break;
            case Do::NextMode: note("next mode"); break;
            case Do::OpenAlbum: note("album " + value); break;
            case Do::OpenTrack: note("track " + value); break;
            case Do::ShowContextMenu: note("context menu " + shown(a.at)); break;
            case Do::SelectMode: note("mode " + value); break;
            case Do::SelectPeriod: note("period " + value); break;
            case Do::SelectKind: note("type " + value); break;
            case Do::SelectTrackCount: note("count " + value); break;
            case Do::SelectInterval: note("interval " + value); break;
            case Do::ToggleScreen: note("screen " + value); break;
            case Do::ShowMenu: {
                menu = a.menu;
                items = model.menuItems(menu);
                std::string line = "menu " + shown(a.at) + ":";
                for (const MenuItem& i : items)
                    line += i.kind == MenuItem::Kind::Separator ? " ---" : std::string(" ") + (i.checked ? "*" : "") + (i.enabled ? "[" + i.title + "]" : "(" + i.title + ")");
                note(line);
            }
        }
    }
};

template <class T> std::vector<T> all(const WidgetPlan& plan) {
    std::vector<T> found;
    for (const Plan::Step& step : plan) if (const T* one = std::get_if<T>(&step)) found.push_back(*one);
    return found;
}
std::vector<Plan::Fill> plainFills(const WidgetPlan& plan) {
    std::vector<Plan::Fill> found = all<Plan::Fill>(plan);
    std::erase_if(found, [](const Plan::Fill& f) { return f.shape.kind != Shape::Kind::Rect; });
    return found;
}

/// The points of a path, "/" between its parts. The file has only the box around them.
std::string pointsOf(const Shape& s, Point origin, double unit = 1) {
    std::string out;
    for (const PathSegment& p : s.path) {
        if (!out.empty()) out += p.kind == PathSegment::Kind::Move ? " / " : " ";
        out += shown(Point{(p.a.x - origin.x) / unit, (p.a.y - origin.y) / unit});
    }
    return out;
}

} // namespace

TEST(widget_view) {
    widget::runAll([] { return std::make_unique<ModelRig>(); });
}

// A tile without a picture replaces what is behind it, a veil goes over it
TEST(plain_rectangles) {
    Bench bench;
    bench.size = {420, 360};
    bench.model.info.state = WidgetState::Ready;
    bench.setAlbums(3);
    std::vector<Plan::Fill> fills = plainFills(bench.draw());
    CHECK_EQ(fills.size(), 1u);
    CHECK_EQ(shown(fills.at(0).shape.rect), std::string("144.67,42 130.67x130.67"));
    CHECK_EQ(shownPaint(fills[0].paint), std::string("tertiary"));
    CHECK(fills[0].replaces);

    bench.model.info.refreshing = true;
    fills = plainFills(bench.draw());
    CHECK_EQ(fills.size(), 2u);
    CHECK_EQ(shown(fills.at(1).shape.rect), std::string("0,0 420x360"));
    CHECK_EQ(shownPaint(fills[1].paint), widget::grey(0, 0.3));
    CHECK(!fills[1].replaces);

    bench.model.info.refreshing = false;
    bench.model.setMode(WidgetMode::Tracks);
    bench.setPlays(3, true);
    fills = plainFills(bench.draw());
    CHECK_EQ(fills.size(), 1u);
    CHECK_EQ(shown(fills.at(0).shape.rect), std::string("8,46 2x36"));
    CHECK_EQ(shownPaint(fills[0].paint), std::string("accent"));
}

TEST(corners) {
    Bench bench;
    bench.size = {420, 360};
    bench.model.info.state = WidgetState::Ready;
    bench.setAlbums(1);
    bench.draw();
    bench.model.hover({60, 100});
    std::vector<double> radii;
    for (const Plan::Fill& f : all<Plan::Fill>(bench.draw())) if (f.shape.kind == Shape::Kind::Rounded) radii.push_back(f.shape.radius);
    CHECK(radii == (std::vector<double>{10, 10, 10, 3, 6}));       // pills, rank, tooltip
}

TEST(symbols) {
    Bench bench;
    bench.size = {420, 360};
    bench.model.info.state = WidgetState::Ready;
    std::vector<Plan::Symbol> symbols = all<Plan::Symbol>(bench.draw());
    CHECK_EQ(symbols.size(), 2u);
    CHECK(symbols.at(0).kind == Plan::Symbol::Kind::Reload);
    CHECK(symbols.at(1).kind == Plan::Symbol::Kind::Slideshow);
    CHECK_EQ(shownPaint(symbols[1].layers.at(0)), std::string("secondary"));

    bench.model.hover(symbols[1].box.centre());
    CHECK_EQ(shownPaint(all<Plan::Symbol>(bench.draw()).at(1).layers.at(0)), std::string("accent"));
    CHECK_EQ(shownPaint(all<Plan::Symbol>(bench.draw()).at(0).layers.at(0)), std::string("secondary"));

    bench.model.info.slideshowActive = true;
    symbols = all<Plan::Symbol>(bench.draw());
    CHECK(symbols.at(1).kind == Plan::Symbol::Kind::SlideshowOn);
    CHECK_EQ(symbols[1].layers.size(), 2u);
    CHECK_EQ(shownPaint(symbols[1].layers.at(0)), widget::grey(1, 1));
    CHECK_EQ(shownPaint(symbols[1].layers.at(1)), std::string("accent"));
}

TEST(points_of_the_icons) {
    Bench bench;
    bench.size = {420, 360};
    bench.model.info.state = WidgetState::Ready;
    bench.model.enter();
    bench.model.arrowOpacity = 1;
    const WidgetPlan plan = bench.draw();
    const std::vector<Plan::Line> lines = all<Plan::Line>(plan);        // three pills, the link, two arrows
    CHECK_EQ(lines.size(), 6u);

    const std::vector<Plan::Text> titles = all<Plan::Text>(plan);
    for (std::size_t i = 0; i < 3; ++i) {
        const Rect& title = titles.at(i).box;
        CHECK_EQ(pointsOf(lines.at(i).shape, {title.right() + 4, title.centre().y}), std::string("0,-2 4,2 8,-2"));      // down
    }

    const Rect link = boundsOf(lines.at(3).shape);
    CHECK_EQ(pointsOf(lines[3].shape, {link.x, link.y}, link.w), std::string("0.4,0 0,0 0,1 1,1 1,0.6 / 0.4,0.6 1,0 / 0.6,0 1,0 1,0.4"));

    const std::vector<Plan::Shade> shades = all<Plan::Shade>(plan);
    CHECK_EQ(shades.size(), 2u);
    for (const Plan::Shade& s : shades) CHECK(s.gradient.radial);
    CHECK_EQ(pointsOf(lines.at(4).shape, shades.at(0).gradient.from), std::string("5.33,-8 -5.33,0 5.33,8"));
    CHECK_EQ(pointsOf(lines.at(5).shape, shades.at(1).gradient.from), std::string("-5.33,-8 5.33,0 -5.33,8"));
    CHECK(shades[0].gradient.from.x < shades[1].gradient.from.x);
}

TEST(arrows_that_can_hardly_be_seen) {
    Bench bench;
    bench.size = {420, 360};
    bench.model.info.state = WidgetState::Ready;
    const auto arrowsAt = [&](double opacity) {
        bench.model.arrowOpacity = opacity;
        return all<Plan::Shade>(bench.draw()).size();
    };
    CHECK_EQ(arrowsAt(1), 0u);                                      // the pointer isn't here
    bench.model.enter();
    CHECK_EQ(arrowsAt(0.01), 0u);
    CHECK_EQ(arrowsAt(0.02), 2u);
}

TEST(round_shapes) {
    Bench bench;
    bench.size = {420, 360};
    bench.model.info.state = WidgetState::Ready;
    bench.setAlbums(2);                                             // the second has no picture
    bench.model.setStyle(DisplayStyle::Bubbles, bench.size, false);
    WidgetPlan plan = bench.draw();
    const auto isEllipse = [](const auto& step) { return step.shape.kind == Shape::Kind::Ellipse; };
    CHECK_EQ(std::ranges::count_if(all<Plan::Clip>(plan), isEllipse), 1);
    CHECK_EQ(std::ranges::count_if(all<Plan::Line>(plan), isEllipse), 2);
    CHECK_EQ(std::ranges::count_if(all<Plan::Fill>(plan), isEllipse), 2);      // the bubble, and in place of the profile picture

    bench.model.info.hasProfilePicture = true;
    bench.model.info.refreshing = true;
    plan = bench.draw();
    CHECK_EQ(std::ranges::count_if(all<Plan::Fill>(plan), isEllipse), 9);      // the bubble and eight dots
    const Shape profile = all<Plan::Clip>(plan).at(0).shape;
    CHECK(profile.kind == Shape::Kind::Rounded);
    CHECK_EQ(profile.radius, profile.rect.w / 2);
}

TEST(corners_of_a_row) {
    Bench bench;
    bench.size = {420, 360};
    bench.model.info.state = WidgetState::Ready;
    bench.model.setMode(WidgetMode::Tracks);
    bench.setPlays(2, false);                                       // the second has no picture
    const Rect art = all<Plan::Picture>(bench.draw()).at(0).box;
    bench.model.hover(art.centre());
    const WidgetPlan plan = bench.draw();
    std::vector<double> radii;
    for (const Plan::Fill& f : all<Plan::Fill>(plan)) if (f.shape.kind == Shape::Kind::Rounded) radii.push_back(f.shape.radius);
    CHECK(radii == (std::vector<double>{10, 10, 4, 4}));            // pills, the row under the mouse, no picture
    const Shape clip = all<Plan::Clip>(plan).at(1).shape;           // within that of the content
    CHECK(clip.kind == Shape::Kind::Rounded);
    CHECK_EQ(clip.radius, 4.0);
}

// Each item has its own picture. The second and the fourth have none yet.
TEST(addresses_of_pictures) {
    const std::vector<std::string> expected{widget::picture(0), widget::picture(2), widget::picture(4)};
    const auto drawn = [](Bench& bench) {
        std::vector<std::string> urls;
        for (const Plan::Picture& p : all<Plan::Picture>(bench.draw())) urls.push_back(p.url);
        return urls;
    };
    Bench bench;
    bench.size = {420, 600};
    bench.model.info.state = WidgetState::Ready;
    bench.setAlbums(5);
    bench.setPlays(5, true);
    CHECK(drawn(bench) == expected);
    const std::vector<TileMove> moves = bench.model.setStyle(DisplayStyle::Bubbles, bench.size, true);
    CHECK_EQ(moves.size(), 5u);
    for (std::size_t i = 0; i < moves.size(); ++i) CHECK_EQ(moves[i].url, widget::picture(static_cast<int>(i)));
    bench.model.styleChangeEnded();
    CHECK(drawn(bench) == expected);
    bench.model.setMode(WidgetMode::Tracks);
    CHECK(drawn(bench) == expected);
}

// The widths in the file don't depend on the weight, real ones do
TEST(measured_as_drawn) {
    int compared = 0;
    const auto compare = [&](Bench& bench) {
        bench.measurer->asked.clear();
        const std::vector<Plan::Text> texts = all<Plan::Text>(bench.draw());
        for (const auto& [text, font] : bench.measurer->asked) {
            const auto sameText = [&](const Plan::Text& t) { return t.text == text; };
            CHECK(std::ranges::any_of(texts, sameText));
            for (const Plan::Text& t : texts) {
                if (!sameText(t)) continue;
                ++compared;
                CHECK(t.font.role == FontRole::Body && font.role == FontRole::Body);
                CHECK_EQ(font.size, t.font.size);
                CHECK_EQ(font.weight, t.font.weight);
            }
        }
    };
    for (const WidgetState state : {WidgetState::Loading, WidgetState::SignedOut, WidgetState::Empty, WidgetState::Error, WidgetState::Ready}) {
        for (const WidgetMode mode : kWidgetModes) {
            for (const bool items : {false, true}) {
                Bench bench;
                bench.size = {420, 360};
                bench.model.info.state = state;
                bench.model.info.username = "someone";
                bench.model.info.updated = bench.clock->wall();
                bench.model.setMode(mode);
                bench.setAlbums(items ? 1 : 0);
                bench.setPlays(items ? 2 : 0, true);
                compare(bench);
                bench.model.hover({60, 100});                       // the tooltip
                compare(bench);
            }
        }
    }
    CHECK(compared > 100);
}

// Where the mouse was counts until it moves, though nothing is drawn there any more
TEST(arrows_outlive_the_content) {
    for (const bool left : {true, false}) {
        Bench bench;
        bench.size = {420, 360};
        bench.model.info.state = WidgetState::Ready;
        bench.draw();
        const Point at{left ? 20.0 : 400.0, 200};
        bench.model.hover(at);
        bench.model.info.state = WidgetState::Loading;
        bench.draw();
        CHECK(bench.model.press(at) == WidgetAction{left ? WidgetAction::Do::PreviousMode : WidgetAction::Do::NextMode});
        bench.model.hover(at);
        CHECK(!bench.model.press(at));
    }
}

// At narrow widths the pills run under the buttons
TEST(button_over_a_pill) {
    Bench bench;
    bench.size = {260, 300};
    bench.model.info.state = WidgetState::Ready;
    const Rect button = all<Plan::Symbol>(bench.draw()).at(1).box;
    int over = 0;
    for (const Plan::Fill& f : all<Plan::Fill>(bench.draw())) over += f.shape.kind == Shape::Kind::Rounded && f.shape.rect.contains(button.centre());
    CHECK_EQ(over, 1);
    bench.model.hover(button.centre());
    for (const Plan::Fill& f : all<Plan::Fill>(bench.draw()))
        if (f.shape.kind == Shape::Kind::Rounded) CHECK_EQ(shownPaint(f.paint), widget::grey(0.5, 0.12));
}

// Something else to show starts at the top
TEST(back_to_the_top) {
    const auto toTheTop = [](WidgetMode mode, void (*change)(Bench&)) {
        Bench bench;
        bench.size = {200, 220};
        bench.model.info.state = WidgetState::Ready;
        bench.model.setMode(mode);
        bench.setAlbums(20);
        bench.setPlays(30, false);
        const auto firstText = [&] {                                // the rank of the first tile, or the first row's name
            for (const Plan::Text& t : all<Plan::Text>(bench.draw()))
                if (t.font.size == (mode == WidgetMode::Charts ? 9 : 12)) return t.box.y;
            return -1.0;
        };
        const double top = firstText();
        CHECK(bench.model.wheel({100, 100}, {.dy = -10, .precise = true}) == WidgetViewModel::Wheel::Redraw);
        CHECK_NEAR(firstText(), top - 10, 1e-9);
        change(bench);
        CHECK_NEAR(firstText(), top, 1e-9);
    };
    toTheTop(WidgetMode::Charts, [](Bench& b) { b.setAlbums(20); });
    toTheTop(WidgetMode::Tracks, [](Bench& b) { b.setPlays(30, false); });
    toTheTop(WidgetMode::Charts, [](Bench& b) { b.model.setPeriod(ChartPeriod::Monthly); });
    toTheTop(WidgetMode::Charts, [](Bench& b) { b.model.setKind(ChartKind::Artists); });
    toTheTop(WidgetMode::Tracks, [](Bench& b) { b.model.setMode(WidgetMode::Charts); b.model.setMode(WidgetMode::Tracks); });
}

TEST(rank_in_a_bubbles_tooltip) {
    for (const std::int64_t rank : {0, 4}) {
        Bench bench;
        bench.size = {420, 360};
        bench.model.info.state = WidgetState::Ready;
        ChartItem item;
        item.playcount = 12, item.rank = rank;
        bench.model.setChart({item});
        bench.model.setStyle(DisplayStyle::Bubbles, bench.size, false);
        bench.model.hover(all<Plan::Line>(bench.draw()).back().shape.rect.centre());
        CHECK_EQ(all<Plan::Text>(bench.draw()).back().text, std::string(rank ? "#4 - 12 plays" : "12 plays"));
    }
}

TEST(empty_message) {
    Bench bench;
    bench.size = {420, 360};
    bench.model.info.state = WidgetState::Ready;
    const std::string status = all<Plan::Text>(bench.draw()).back().text;
    CHECK(!status.empty());
    bench.model.info.message = "";
    CHECK_EQ(all<Plan::Text>(bench.draw()).back().text, status);     // in the footer it counts as none
    bench.model.info.state = WidgetState::Error;
    CHECK_EQ(all<Plan::Text>(bench.draw()).back().text, std::string());
}

TEST(picture_without_a_size) {
    Bench bench;
    bench.size = {420, 360};
    bench.model.info.state = WidgetState::Ready;
    bench.setAlbums(1);
    const WidgetPlan plan = bench.model.draw(bench.size, [](const std::string&) { return std::optional(Size{}); });
    CHECK(all<Plan::Picture>(plan).empty());
    CHECK(plainFills(plan).empty());
}

// Every clip ends, or the footer would be cut
TEST(clips_end) {
    for (const DisplayStyle style : {DisplayStyle::Grid, DisplayStyle::Bubbles}) {
        for (const WidgetMode mode : kWidgetModes) {
            Bench bench;
            bench.size = {420, 360};
            bench.model.info.state = WidgetState::Ready;
            bench.model.info.hasProfilePicture = true;
            bench.model.setStyle(style, bench.size, false);
            bench.model.setMode(mode);
            bench.setAlbums(10);
            bench.setPlays(10, true);
            int open = 0;
            for (const Plan::Step& step : bench.draw()) {
                open += std::holds_alternative<Plan::Clip>(step);
                open -= std::holds_alternative<Plan::EndClip>(step);
                CHECK(open >= 0);
            }
            CHECK_EQ(open, 0);
        }
    }
}

TEST(arrow_fade) {
    CHECK_EQ(fadedArrows(0, 1, 0), 0.0);
    CHECK_NEAR(fadedArrows(0, 1, 0.075), 0.75, 1e-9);
    CHECK_EQ(fadedArrows(0, 1, 0.15), 1.0);
    CHECK_NEAR(fadedArrows(0.8, 0, 0.075), 0.2, 1e-9);
    CHECK_EQ(fadedArrows(0.8, 0, 9), 0.0);
}

TEST(names) {
    CHECK_EQ(std::string(apiPeriod(ChartPeriod::Weekly)), std::string("7day"));
    CHECK_EQ(std::string(apiPeriod(ChartPeriod::Monthly)), std::string("1month"));
    CHECK_EQ(std::string(apiPeriod(ChartPeriod::Overall)), std::string("overall"));
}

// The screens' ids and the intervals share a menu
TEST(slideshow_menu) {
    for (const MenuItem& item : itemsOf(WidgetMenu::Slideshow, {})) {
        if (!item.enabled || item.kind != MenuItem::Kind::Command) continue;
        const WidgetAction action = actionFor(WidgetMenu::Slideshow, item.id);
        if (action.what == WidgetAction::Do::ToggleScreen) CHECK(action.value >= 0 && action.value < WidgetSlideshow::Count);
        else CHECK_EQ(WidgetSlideshow::intervalLabel(static_cast<int>(action.value)), item.title);
    }
}

TEST(background_colour) {
    CHECK(!widgetBackground(0));
    CHECK(!pickedBackground(0));
    CHECK(widgetBackground(0x00123456).has_value());                // the widget takes a colour that can't be seen, the preferences don't
    CHECK(!pickedBackground(0x00123456));
    CHECK(widgetBackground(0x1'00000000).has_value());              // cut to 32 bits after it is compared with 0
    CHECK_EQ(widgetBackground(0x1'00000000)->value.a, 0.0);
    CHECK_EQ(settingOfColour(widgetBackground(0xFF336699)->value), 0xFF336699u);
    CHECK_EQ(settingOfColour({0.999, 0.5, 2, 1}), 0xFFFE7FFFu);     // cut, not rounded
    CHECK_EQ(settingOfColour({-1, 0, 0, 0.5}), 0x7F000000u);
}
