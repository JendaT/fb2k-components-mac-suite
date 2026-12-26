#include "album_art/PanelModel.h"
#include "album_art/HeroImageSizes.h"
#include "common/tests/Check.h"
#include "common/tests/Fakes.h"

using namespace jl;
using namespace jl::album_art;

// The Mac's AlbumArtControllerTests play whole sessions. These are the rules, and what only a hand-driven executor can order.
namespace {

enum { Front, Back, Disc };

SharedBytes bytes(std::string_view s) { return std::make_shared<const Bytes>(s.begin(), s.end()); }
std::string shown(const AnyPicture& p) { return p ? *static_cast<const std::string*>(p.get()) : "none"; }
AnyPicture picture(std::string s) { return std::make_shared<const std::string>(std::move(s)); }

struct World;

struct FakeFetch final : PanelFetch {
    FakeFetch(World& w, PanelTrack t) : world(w), track(std::move(t)) {}
    bool over() const override;
    std::vector<int> types() override;
    SharedBytes picture(ArtworkType type) override;
    void hero(ArtworkType start, int keepType, const OnHeroImage& onImage) override;
    World& world;
    PanelTrack track;
    bool stopped = false;
};

struct World {
    World() { settings->setString("foo_jl_album_art.view.layout", "hero"); }
    ~World() { panel = nullptr; executor->runAll(); }
    void open(const HostParameters& parameters = {});
    void tell(std::string line) { log += std::move(line) + "; "; }
    std::string told() { return std::exchange(log, {}); }
    PanelTrack track(std::string name) { return std::make_shared<const std::string>(std::move(name)); }
    void play(PanelTrack t) {
        playing = std::move(t);
        panel->trackSourceChanged();
    }
    void choose(std::string_view title) {
        for (const MenuItem& i : panel->menu(true, true)) {
            if (i.title == title) return panel->choose(i.id);
            for (const MenuItem& c : i.children) if (c.title == title) return panel->choose(c.id);
        }
        CHECK(false);
    }

    std::shared_ptr<ManualExecutor> executor = std::make_shared<ManualExecutor>();
    std::shared_ptr<SettingsStore> settings = makeMemorySettings();
    ShutdownGate gate;
    ObserverList<> settingsChanged;
    PanelTrack playing, selected;
    std::vector<int> types = {Front, Back, Disc};
    std::string broken;                                            // bytes that don't decode
    bool showable = true, mayStep = true, showsTrack = false;
    int fetches = 0;
    std::vector<std::weak_ptr<FakeFetch>> out;
    std::string log;
    std::shared_ptr<PanelModel> panel;
};

bool FakeFetch::over() const { return stopped || world.gate.isShuttingDown(); }
std::vector<int> FakeFetch::types() {
    world.tell("types of " + shown(track));
    return world.types;
}
SharedBytes FakeFetch::picture(ArtworkType type) { return bytes(shown(track) + std::to_string(static_cast<int>(type))); }
void FakeFetch::hero(ArtworkType start, int keepType, const OnHeroImage& onImage) {
    world.tell("pictures of " + shown(track) + (keepType >= 0 ? " from " + std::to_string(keepType) : ""));
    HeroReport<SharedBytes, const OnHeroImage&> report(onImage);
    heroFetchInOrder<SharedBytes>(5, static_cast<int>(start), keepType, true, [&](int type) { return std::ranges::find(world.types, type) != world.types.end(); },
                                  [&](int type) { return picture(static_cast<ArtworkType>(type)); }, report);
}

struct FakeHost final : PanelHost {
    explicit FakeHost(World& w) : world(w) {}
    PanelTrack trackFor(TrackSource source) override {
        const bool playingFirst = source == TrackSource::PlayingFirst;
        const PanelTrack &first = playingFirst ? world.playing : world.selected, &second = playingFirst ? world.selected : world.playing;
        return first ? first : second;
    }
    HeroText text(const PanelTrack& track) override { return {shown(track), "", ""}; }
    std::shared_ptr<PanelFetch> fetch(const PanelTrack& track) override {
        if (world.gate.isShuttingDown()) return nullptr;
        ++world.fetches;
        auto fetch = std::make_shared<FakeFetch>(world, track);
        world.out.push_back(fetch);
        return fetch;
    }
    void stop(std::shared_ptr<PanelFetch> fetch) override { static_cast<FakeFetch&>(*fetch).stopped = true; }
    void run(Task task) override { world.executor->post(Priority::UserInitiated, std::move(task)); }
    World& world;
};

struct FakePictures final : PanelPictures {
    explicit FakePictures(World& w) : world(w) {}
    AnyPicture whole(SharedBytes b) override { return picture(std::string(b->begin(), b->end())); }
    AnyPicture decode(SharedBytes b, int most) override {
        CHECK(!world.executor->onMain());
        const std::string s(b->begin(), b->end());
        if (s == world.broken) return nullptr;
        return picture(s + (most == kHeroThumbPixels ? "small" : ""));
    }
    AnyPicture art(const AnyPicture& sample) override { return picture("art of " + shown(sample)); }
    World& world;
};

struct FakeView final : PanelView {
    explicit FakeView(World& w) : world(w) {}
    void installHero(Slideshow s) override { world.tell("hero " + std::to_string(s.on ? s.seconds : 0)); world.showsTrack = false; }
    void removeHero() override { world.tell("no hero"); }
    void clearSearch() override { world.tell("clear"); }
    void fetchMissing() override { world.tell("fetch missing"); }
    void resetSaveOptions() override { world.tell("reset save"); }
    void setSlideshow(Slideshow s) override { world.tell("slideshow " + std::to_string(s.on ? s.seconds : 0)); }
    void restartSlideshow() override {}
    void stopSlideshow() override { world.tell("stop slideshow"); }
    bool slideshowMayStep() const override { return world.mayStep; }
    bool heroShowable() const override { return world.showable; }
    bool heroShowsTrack() const override { return world.showsTrack; }
    void setHeroText(const HeroText& t) override { world.tell("text " + t.title); }
    void setHeroPages(const std::vector<std::string>& names, std::size_t current) override { world.tell("page " + std::to_string(current + 1) + "/" + std::to_string(names.size())); }
    void showHeroArt(const AnyPicture& art, const AnyPicture& cover, HeroTransition t) override {
        world.showsTrack = true;
        world.tell((cover ? shown(cover) + " with " + shown(art) : "placeholder") + (t == HeroTransition::None ? " at once" : ""));
    }
    void showHeroCover(const AnyPicture& cover, HeroTransition) override { world.tell(shown(cover)); }
    void showNoTrack(HeroTransition) override { world.showsTrack = false; world.tell("no track"); }
    void showImage(const AnyPicture& p) override { world.tell("image " + shown(p)); }
    void setTypeName(const char* name) override { world.tell(name); }
    void setArrows(bool on) override { world.tell(on ? "arrows" : "no arrows"); }
    void redraw() override { world.tell("redraw"); }
    World& world;
};

void World::open(const HostParameters& parameters) {
    panel = PanelModel::create({std::make_shared<FakeHost>(*this), std::make_shared<FakePictures>(*this), std::make_shared<FakeView>(*this), executor, settings, gate, settingsChanged},
                               panelOptions(parameters));
    panel->viewMade();
    panel->showFirstTrack();
}

}  // namespace

TEST(heroShowsATrack) {
    World w;
    w.playing = w.track("a");
    w.open();
    CHECK_EQ(w.told(), "Front Cover; hero 10; clear; text a; placeholder at once; ");
    w.executor->runWorkers();
    CHECK(!w.panel->showsTrackArt());
    w.executor->runAll();
    CHECK_EQ(w.told(), "pictures of a; text a; page 1/3; a0 with art of a0small; ");
    CHECK(w.panel->showsTrackArt());
    w.panel->trackSourceChanged();                                 // the same one
    w.executor->runAll();
    CHECK_EQ(w.told(), "");
    w.panel->step(1);
    w.executor->runAll();
    CHECK_EQ(w.told(), "page 2/3; a1; ");
    w.panel->playingTrackInfoChanged();
    CHECK_EQ(w.told(), "text a; ");
}

TEST(theDecodeOfAnOldTrackNeverLands) {
    World w;
    w.playing = w.track("a");
    w.open();
    w.executor->runWorkers();
    w.executor->runLane("albumart.decode");
    w.executor->runMain();                                         // a is shown; its next one is asked for
    w.play(w.track("b"));
    w.executor->runWorkers();
    w.told();
    w.panel->step(1);                                              // in a's pictures; the decode asked for before is gone, and nobody asks again
    w.executor->runAll();
    CHECK_EQ(w.told(), "text b; page 1/3; b0 with art of b0small; ");
    CHECK_EQ(w.panel->menu(true, false)[3].checked, true);
}

TEST(aDecodeLandsOnlyInItsOwnPictures) {
    World w;
    w.playing = w.track("a");
    w.open();
    w.executor->runAll();
    w.types = {Front, Disc};                                       // of b: its next one has the type of a's last
    w.play(w.track("b"));
    w.executor->runWorkers();
    w.panel->step(2);                                              // a2's decode comes behind b's start image in the lane
    w.told();
    w.executor->runLane("albumart.decode");
    w.executor->runMain();
    w.panel->step(1);
    CHECK_EQ(w.told(), "text b; page 1/2; b0 with art of b0small; ");   // a2 isn't taken for b2
    w.executor->runAll();
    CHECK_EQ(w.told(), "page 2/2; b2; ");
}

TEST(aNewerFetchStopsTheOlder) {
    World w;
    w.playing = w.track("a");
    w.open();
    const auto a = w.out[0].lock();
    w.play(w.track("b"));
    CHECK(a->stopped && !w.out[1].lock()->stopped);
    w.told();
    w.executor->runAll();
    CHECK_EQ(w.told(), "pictures of b; text b; page 1/3; b0 with art of b0small; ");
    CHECK(w.out[1].expired());                                     // its place in the gate went with the task
}

TEST(theFetchIsGoneBeforeItsResultsLand) {
    World w;
    w.playing = w.track("a");
    w.open();
    w.executor->runWorkers();
    CHECK(w.out[0].expired());
    w.panel = nullptr;
    w.told();
    w.executor->runAll();                                          // nor do they need the panel
    CHECK_EQ(w.told(), "");
}

TEST(closingThePanelStopsItsFetch) {
    World w;
    w.playing = w.track("a");
    w.open();
    const auto fetch = w.out[0].lock();
    w.panel = nullptr;
    CHECK(fetch->stopped);
}

TEST(refreshKeepsThePictureAndTheColoursOfTheStart) {
    World w;
    w.playing = w.track("a");
    w.open();
    w.executor->runAll();
    w.panel->step(1);
    w.executor->runAll();
    w.told();
    w.panel->refresh();
    w.executor->runAll();
    CHECK_EQ(w.told(), "pictures of a from 1; text a; page 2/3; a1 with art of a0small; ");
}

TEST(theSampleFallsBackToTheCover) {
    World w;
    w.playing = w.track("a");
    w.open();
    w.executor->runAll();
    w.panel->step(1);
    w.executor->runAll();
    w.told();
    w.broken = "a0";
    w.panel->refresh();
    w.executor->runAll();
    CHECK_EQ(w.told(), "pictures of a from 1; text a; page 2/3; a1 with art of a1small; ");
}

TEST(noPictures) {
    World w;
    w.types.clear();
    w.playing = w.track("a");
    w.open();
    w.told();
    w.executor->runAll();
    CHECK_EQ(w.told(), "pictures of a; text a; placeholder; ");
    CHECK(w.panel->showsTrackArt());                               // its text still follows the tags
}

// The view empties its dots by itself, and writes "Not Playing".
TEST(noPagesAreSentWithoutAPicture) {
    World w;
    w.playing = w.track("a");
    w.open();
    w.executor->runAll();
    w.told();
    w.broken = "b0";
    w.play(w.track("b"));
    w.executor->runAll();
    CHECK_EQ(w.told(), "clear; pictures of b; text b; placeholder; ");
    w.play(nullptr);
    CHECK_EQ(w.told(), "clear; no track; ");
}

TEST(hiddenItWaits) {
    World w;
    w.showable = false;
    w.playing = w.track("a");
    w.open();
    w.executor->runAll();
    CHECK_EQ(w.fetches, 0);
    w.play(w.track("b"));
    w.panel->visibilityChanged();
    CHECK_EQ(w.fetches, 0);
    w.showable = true;
    w.panel->visibilityChanged();
    w.panel->visibilityChanged();
    CHECK_EQ(w.fetches, 1);
    w.executor->runAll();
    w.panel->step(1);
    w.executor->runAll();
    w.showable = false;
    w.panel->refresh();
    w.told();
    w.showable = true;
    w.panel->visibilityChanged();
    w.executor->runAll();
    CHECK_EQ(w.told(), "pictures of b from 1; text b; page 2/3; b1 with art of b0small; ");
}

TEST(classic) {
    World w;
    w.settings->setString("foo_jl_album_art.view.layout", "classic");
    w.types = {Front, Disc};
    w.playing = w.track("a");
    w.open();
    CHECK_EQ(w.told(), "Front Cover; clear; ");
    w.executor->runAll();
    CHECK_EQ(w.told(), "types of a; arrows; image a0; Front Cover; ");
    w.panel->stepType(-1);
    CHECK_EQ(w.told(), "Disc; arrows; ");
    w.executor->runAll();
    CHECK_EQ(w.told(), "types of a; arrows; image a2; Disc; ");
    w.panel->trackSourceChanged();                                 // unlike Hero it fetches again
    w.executor->runWorkers();
    w.play(nullptr);
    CHECK_EQ(w.told(), "types of a; clear; image none; no arrows; redraw; ");
    w.executor->runAll();
    CHECK_EQ(w.told(), "");
    w.panel->refresh();
    CHECK_EQ(w.told(), "image none; ");
    w.choose("Refresh");
    w.panel->stepType(1);
    CHECK_EQ(w.told(), "");
}

TEST(theViewChangesATurnLater) {
    World w;
    w.open();
    w.told();
    w.choose("Classic View");
    CHECK_EQ(w.told(), "slideshow 10; ");
    CHECK(w.panel->isHero());
    w.executor->runMain();
    CHECK_EQ(w.told(), "no hero; clear; image none; no arrows; redraw; ");
    CHECK_EQ(w.settings->getString("foo_jl_album_art.view.layout", ""), "classic");
}

TEST(theLayoutsViewIsNotStoredOver) {
    World w;
    w.open({{"type", "back"}});
    CHECK(!w.panel->isHero());
    w.choose("Hero View");
    w.executor->runMain();
    CHECK(w.panel->isHero());
    CHECK_EQ(w.settings->getString("foo_jl_album_art.view.layout", ""), "hero");
    w.settings->setString("foo_jl_album_art.view.layout", "classic");
    w.settingsChanged.notify();
    w.executor->runMain();
    CHECK(w.panel->isHero());
}

TEST(theShellsPageFollowsPlayback) {
    World w;
    w.playing = w.track("p");
    w.selected = w.track("s");
    w.open({{"jl_host", "shell"}, {"jl_slot", "page"}});
    CHECK(w.panel->track() == w.playing);
    w.choose("Classic View");
    w.executor->runAll();
    CHECK(w.panel->track() == w.selected);
}

TEST(menuCommands) {
    World w;
    w.open();
    w.told();
    w.choose("Slideshow");
    w.choose("30 Seconds");
    w.choose("Slideshow");
    w.choose("Fetch Missing...");
    w.choose("Reset Artwork Save Options");
    CHECK_EQ(w.told(), "slideshow 0; slideshow 0; slideshow 30; fetch missing; reset save; ");
}

TEST(quit) {
    World w;
    w.playing = w.track("a");
    w.open();
    w.executor->runWorkers();
    w.told();
    w.gate.beginShutdown();
    w.panel->releaseTracks();
    CHECK_EQ(w.told(), "stop slideshow; ");
    CHECK(!w.panel->track());
    w.executor->runAll();
    const std::weak_ptr<const void> track = w.playing;
    w.panel->trackSourceChanged();
    w.panel->refresh();
    w.panel->visibilityChanged();
    w.playing = nullptr;
    CHECK(track.expired());
    CHECK_EQ(w.told(), "");
    CHECK_EQ(w.fetches, 1);
}
