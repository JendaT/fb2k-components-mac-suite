#include "simplaylist/FileInfoPanel.h"
#include "common/tests/Check.h"
#include "common/tests/Fakes.h"
using namespace jl;
using namespace jl::simplaylist;
using namespace jl::simplaylist::fileinfo;

namespace {
struct Tracks final : FileInfoTracks {
    std::vector<std::string> selection; std::string playingTrack, shown, focus; bool quit = false; int reads = 0, guards = 0;
    std::string trackOf(const ShownTrack& t) const { return t.source == ShownSource::Selection ? selection[t.index] : t.source == ShownSource::Playing ? playingTrack : ""; }
    bool readable() const override { return !quit; }
    size_t selected() const override { return selection.size(); }
    std::optional<size_t> focusIndex() override {
        CHECK(selection.size() > 1);
        const auto at = std::find(selection.begin(), selection.end(), focus);
        return at == selection.end() ? std::nullopt : std::optional<size_t>(at - selection.begin());
    }
    bool playing() override { CHECK(selection.empty()); return !playingTrack.empty(); }
    bool isShown(const ShownTrack& t) override { return trackOf(t) == shown; }
    std::optional<TrackFacts> read(const ShownTrack& t) override {
        ++reads;
        shown = trackOf(t);
        if (shown.empty()) return std::nullopt;
        TrackFacts f;
        f.infoLoaded = true;
        f.metas = {{"TITLE", {shown}}};
        f.path = f.nativePath = "/m/" + shown;
        return f;
    }
    void guarded(const std::function<void()>& pass) override { ++guards; pass(); }
};
struct Screen final : FileInfoScreen {
    bool visible = true; std::vector<std::string> log;
    bool showing() override { return visible; }
    void show(const FileInfoView& v) override { log.push_back("show " + (v.emptyText.empty() ? v.caption + ": " + v.sections[0].rows[0].values[0] : v.emptyText)); }
    void setCaption(const std::string& c) override { log.push_back("caption " + c); }
};
struct Bench {
    Tracks tracks; Screen screen; ManualExecutor executor;
    std::optional<FileInfoPanel> panel{std::in_place, tracks, screen, executor, [](int64_t) { return std::string("date"); }, path::Style::Posix};
    std::vector<std::string> run() { executor.runMain(); return std::exchange(screen.log, {}); }
    std::vector<std::string> select(std::vector<std::string> s) { tracks.selection = std::move(s); panel->selectionChanged(); return run(); }
};
using Log = std::vector<std::string>;
}

TEST(whichTrackShows) {
    Bench b;
    CHECK(b.select({}) == Log{"show No track selected or playing"});
    b.tracks.playingTrack = "p";
    b.panel->playbackChanged();
    CHECK(b.run() == Log{"show Playing: p"});
    CHECK(b.select({"a"}) == Log{"show Selected: a"});
    b.tracks.focus = "c";
    CHECK((b.select({"a", "b", "c"}) == Log{"show Selected: 3 of 3: c"}));
    b.tracks.focus = "elsewhere";
    b.panel->focusChanged();
    CHECK(b.run() == Log{"show Selected: 1 of 3: a"});
    CHECK(b.select({}) == Log{"show Playing: p"});
    CHECK_EQ(b.panel->copyAllText(), copyText(b.panel->view()));
    CHECK_EQ(b.panel->view().finderPath, "/m/p");
}
TEST(copyingWhatIsNotUtf8) {
    Bench b;
    b.select({"a"});
    CHECK_EQ(b.panel->copyAllText(), copyText(b.panel->view()));
    CHECK_EQ(b.panel->copyPathText(), "/m/a");
    b.select({"b\xFFz"});                                          // one bad value: Copy All copies nothing at all
    CHECK(!copyText(b.panel->view()).empty() && b.panel->copyAllText().empty() && b.panel->copyPathText().empty());
    b.select({"\xA9 1999"});                                       // the Latin-1 copyright sign is read, as in HostText.h
    CHECK_EQ(b.panel->copyPathText(), "/m/\uFFFD 1999");
}
TEST(theSameTrackSetsTheCaptionOnly) {
    Bench b;
    b.select({"a"});
    CHECK((b.select({"a", "b"}) == Log{"caption Selected: 1 of 2"}));
    CHECK_EQ(b.panel->view().caption, "Selected: 1 of 2");
    CHECK_EQ(b.tracks.reads, 1);
    b.panel->infoChanged();
    CHECK(b.run() == Log{"show Selected: 1 of 2: a"});
    b.panel->lookChanged();
    CHECK(b.run() == Log{"show Selected: 1 of 2: a"});
    // The same track by another source is shown anew.
    b.tracks.playingTrack = "a";
    CHECK(b.select({}) == Log{"show Playing: a"});
    b.panel->playbackChanged();
    CHECK(b.run() == Log{"caption Playing"});
}
TEST(eventsThatChangeNothing) {
    Bench b;
    b.select({"a"});
    b.panel->focusChanged();
    b.panel->playbackChanged();
    CHECK(b.run().empty());
    CHECK_EQ(b.panel->state().events, 1u);
}
TEST(onePassForAllBeforeIt) {
    Bench b;
    b.tracks.selection = {"a", "b"};
    b.panel->selectionChanged();
    b.panel->focusChanged();
    b.panel->infoChanged();
    CHECK(b.panel->state().queued && b.panel->state().events == 3);
    CHECK_EQ(b.run().size(), 1u);
    const auto& s = b.panel->state();
    CHECK(!s.queued && s.passes == 1 && s.renders == 1 && s.selected == 2 && s.metas == 1 && s.infos == 0 && s.infoLoaded && b.tracks.guards == 1);
}
TEST(hidden) {
    Bench b;
    b.screen.visible = false;
    CHECK(b.select({"a"}).empty());
    CHECK(b.panel->state().waitsForShow && b.panel->state().passes == 0);
    b.panel->shown();                                              // told, but still hidden
    CHECK(b.run().empty() && b.panel->state().events == 1);
    b.screen.visible = true;
    b.panel->shown();
    CHECK(b.run() == Log{"show Selected: a"});
    b.panel->shown();
    CHECK(b.run().empty() && !b.panel->state().waitsForShow);
}
TEST(afterQuitAndAfterThePanel) {
    Bench b;
    b.tracks.quit = true;
    CHECK(b.select({"a"}).empty());
    CHECK(!b.panel->state().queued && !b.panel->state().waitsForShow && b.tracks.guards == 0);
    b.tracks.quit = false;
    b.panel->selectionChanged();
    b.panel.reset();
    CHECK(b.run().empty());
}
