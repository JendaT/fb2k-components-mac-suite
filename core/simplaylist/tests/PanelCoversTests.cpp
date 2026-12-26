//
//  PanelCoversTests.cpp
//  foo_simplaylist_mac
//
//  A panel's plan for its covers, what it draws meanwhile and when it draws again, over covers that only write down what
//  they're asked. The component's SimPlaylistRowProviderTests has the same with a whole panel.
//

#include "TestHarness.h"
#include "ArtFakes.h"
#include "common/ShutdownGate.h"
#include "simplaylist/PanelCovers.h"

#include <algorithm>
#include <set>
#include <thread>

using namespace art_fakes;

namespace {

using Lines = std::vector<std::string>;

struct NoJob final : ArtJob {
    std::unique_ptr<ArtTrack> track() const override { return nullptr; }
};

struct Covers final : CoverSource {
    Lines *log = nullptr;
    std::set<std::string> held, sizes, none, confirmed, old, wanted;  // held, old and wanted by key, the others by cover
    uint64_t known = 1;

    uint64_t newPanel() override { return 7; }
    void setWanted(uint64_t panel, std::vector<Want> visible, std::vector<Want> overscan) override {
        std::string line = "ask " + std::to_string(panel) + ":";
        wanted.clear();
        for (const auto *list : {&visible, &overscan}) {
            if (list == &overscan && !overscan.empty()) line += " then";
            for (const Want &want : *list) line += " " + want.key, wanted.insert(want.key);
        }
        log->push_back(line);
    }
    void removePanel(uint64_t panel) override { log->push_back("gone " + std::to_string(panel)); }
    bool isWanted(uint64_t, const std::string &key) const override { return wanted.contains(key); }
    ArtPicturePtr cached(const std::string &key) override { return held.contains(key) ? picture(key, 1) : nullptr; }
    bool isOutOfDate(const std::string &key) const override { return old.contains(key); }
    ArtPicturePtr standIn(const std::string &cover, int) override { return sizes.contains(cover) ? picture(cover, 2) : nullptr; }
    bool hasNoImage(const std::string &cover) const override { return none.contains(cover) || confirmed.contains(cover); }
    bool hasConfirmedNoArt(const std::string &cover) const override { return confirmed.contains(cover); }
    uint64_t generation() const override { return known; }

    static ArtPicturePtr picture(const std::string &name, int way) { return std::make_shared<FakePicture>(name, way, 1); }
};

struct Panel final : CoverView {
    Lines log;
    std::vector<std::string> paths;
    std::optional<size_t> number = 3;
    PlaylistRef ref{};
    bool restoring = false, anyInView = true;
    int size = 64, jobs = 0;
    std::function<void()> onPrepare;
    mutable int asked = 0;

    std::optional<PlaylistRef> onScreen() const override { return ref; }
    bool restorePending() const override { return restoring; }
    std::optional<size_t> playlist() const override { return number; }
    std::optional<CoverTrack> track(size_t playlist, size_t index) const override {
        CHECK_EQ(playlist, 3, "by the panel's number");
        asked++;
        if (index >= paths.size()) return std::nullopt;
        return CoverTrack{paths[index], 0, [this] {
                              const_cast<Panel *>(this)->jobs++;
                              return std::make_shared<NoJob>();
                          }};
    }
    int pixels() const override { return size; }
    void prepare() override {
        log.push_back("prepare");
        if (onPrepare) onPrepare();
    }
    void redraw() override { log.push_back("redraw"); }
    bool redrawCovers() override {
        log.push_back("covers");
        return anyInView;
    }
    void markOutsideView() override { log.push_back("mark"); }
};

std::string pathOf(size_t i) { return "/m/" + std::to_string(i); }
std::string cover(size_t i) { return artStoreKey(pathOf(i).c_str(), 0); }
std::string key(size_t i, int pixels = 64) { return artSizeKey(cover(i), pixels); }

struct Box {
    std::shared_ptr<jl::ManualExecutor> executor = std::make_shared<jl::ManualExecutor>();
    jl::ShutdownGate gate;
    QuitGateOf<jl::ShutdownGate> quit{gate};
    Panel panel;
    Covers source;
    SharedList<int64_t> starts;
    std::unique_ptr<PanelCovers> covers;

    // One track a group.
    explicit Box(size_t groups = 10) {
        std::vector<int64_t> at;
        for (size_t i = 0; i < groups; i++) {
            panel.paths.push_back(pathOf(i));
            at.push_back(static_cast<int64_t>(i));
        }
        starts = SharedList<int64_t>(std::move(at));
        source.log = &panel.log;
        covers = std::make_unique<PanelCovers>(PanelCovers::Host{panel, source, *executor, executor->clock(), quit});
    }
    void draw(IndexRange groups, IndexRange visible, uint64_t layout = 1) { covers->prepare(groups, visible, starts, layout); }
    void draw() { draw({0, 4}, {1, 3}); }
    Lines said() { return std::exchange(panel.log, {}); }
    std::string shown(int64_t i) {
        const PanelCovers::Shown answer = covers->shown(i);
        return answer.placeholder ? "placeholder" : nameOf(answer.picture);
    }
};

std::string asks(std::initializer_list<size_t> inView, std::initializer_list<size_t> nearby = {}, int pixels = 64) {
    std::string line = "ask 7:";
    for (size_t i : inView) line += " " + key(i, pixels);
    if (nearby.size()) line += " then";
    for (size_t i : nearby) line += " " + key(i, pixels);
    return line;
}

void testPlan() {
    Box b;
    b.draw({0, 9}, {3, 5});
    CHECK(b.said() == Lines{asks({3, 4}, {5, 6, 7, 8, 2, 1, 0})}, "in view, below, then above, the nearest first");
    CHECK_EQ(b.panel.jobs, 9, "a job for each");
    b.draw({0, 9}, {3, 5});
    CHECK(b.said().empty(), "it holds");
    const int asked = b.panel.asked;
    b.draw({0, 9}, {3, 5});
    CHECK_EQ(b.panel.asked, asked, "and no track is looked at");

    b.source.held = {key(3), key(4)};
    b.source.old = {key(4)};
    b.source.none = {cover(5)};
    b.source.known++;
    b.draw({0, 9}, {3, 5});
    CHECK(b.said() == Lines{asks({4}, {6, 7, 8, 2, 1, 0})}, "not what is there and up to date, or has none");
    b.draw({0, 9}, {3, 5}, 2);
    CHECK_EQ(b.said().size(), 1, "other rows, another plan");
    b.panel.ref.bytes[0]++;
    b.draw({0, 9}, {3, 5}, 2);
    CHECK_EQ(b.said().size(), 1, "another playlist too");
    b.draw({8, 40}, {8, 40}, 2);
    CHECK(b.said() == Lines{asks({8, 9})}, "no group past the end");

    b.panel.number.reset();
    b.draw();
    CHECK(b.said().empty(), "nothing while the playlist isn't the panel's");
    b.draw({0, 0}, {0, 0});
    CHECK(b.said() == Lines{asks({})}, "but an empty view takes the plan back");
    b.panel.number = 3;
    b.panel.restoring = true;
    b.draw();
    CHECK(b.said().empty(), "nor before the rows are at their place");
    b.panel.restoring = false;
    b.gate.beginShutdown();
    b.draw();
    CHECK(b.said().empty(), "nor at the quit");
}

void testUnaskable() {
    Box b(9);
    const char *remote[] = {"http://h/a", "https://h/a", "ftp://h/a", "cdda://1", "mms://h/a", "rtsp://h/a", "/m/\xff"};
    for (size_t i = 0; i < std::size(remote); i++) b.panel.paths[i] = remote[i];
    b.draw({0, 9}, {0, 9});
    CHECK(b.said() == Lines{asks({7, 8})}, "no stream, disc or path that isn't UTF-8");
    for (int64_t i = 0; i < 7; i++) {
        CHECK(b.shown(i) == "(none)", "and no picture of one");
        CHECK(b.covers->known(i).none && !b.covers->known(i).held, "which is known");
    }
    CHECK(!isRemotePath("httpx://h") && !isRemotePath("file:///m/http://") && !isRemotePath(""), "only those");
}

void testShown() {
    Box b;
    b.draw();
    b.said();
    CHECK(b.shown(1) == "placeholder", "on its way");
    CHECK(!b.covers->known(1).held && !b.covers->known(1).none, "no answer yet");
    b.source.sizes = {cover(1), cover(2)};
    CHECK(b.shown(1) == cover(1) + "@2", "another size meanwhile");
    b.source.held = {key(1)};
    CHECK(b.shown(1) == key(1) + "@1", "its own");
    b.source.old = {key(1)};
    CHECK(b.shown(1) == key(1) + "@1", "also an old one");
    b.source.none = {cover(1), cover(2)};
    CHECK(b.shown(1) == key(1) + "@1" && b.shown(2) == cover(2) + "@2", "what there is while the next try waits");
    b.source.confirmed = {cover(2), cover(3)};
    CHECK(b.shown(2) == "(none)" && b.shown(3) == "(none)", "none where there is none");
    CHECK(b.covers->known(1).held && b.covers->known(2).none, "known so");
    CHECK(b.shown(-1) == "(none)" && b.shown(99) == "(none)", "no track");
    b.panel.number.reset();
    CHECK(b.shown(1) == "(none)", "not the panel's playlist");
    b.executor->runAll();
    CHECK(b.said().empty(), "nothing of this asks");
}

void testLapsed() {
    Box b;
    b.panel.onPrepare = [&] { b.draw(); };
    b.draw();
    b.said();
    b.source.wanted.clear();
    b.shown(1);
    b.shown(2);
    CHECK(b.covers->isPlanStale() && b.said().empty(), "not inside the draw");
    b.executor->runAll();
    CHECK(b.said() == Lines({"prepare", asks({1, 2}, {3, 0})}), "one new plan a turn later");
    CHECK(!b.covers->isPlanStale(), "made");

    b.source.wanted.clear();
    b.panel.restoring = true;
    b.shown(1);
    b.executor->runAll();
    CHECK(b.said().empty() && b.covers->isPlanStale(), "a restore asks by itself when it ends");
    b.panel.restoring = false;
    b.draw();
    CHECK_EQ(b.said().size(), 1, "then the same view is planned anew");

    b.source.wanted.clear();
    b.shown(1);
    b.covers.reset();
    b.executor->runAll();
    CHECK(b.said() == Lines{"gone 7"}, "nothing for a panel that went");
}

void testAnswers() {
    Box b;
    b.draw();
    b.said();
    b.covers->answered(cover(1));
    b.covers->answered(cover(2));
    CHECK(b.said() == Lines({"mark", "mark"}), "each marks what is painted past the view");
    b.executor->advance(jl::Millis(15));
    CHECK(b.said().empty() && b.covers->isRedrawScheduled(), "they are gathered");
    b.executor->advance(jl::Millis(1));
    CHECK(b.said() == Lines{"covers"} && !b.covers->isRedrawScheduled(), "for one redraw");
    b.covers->answered(cover(0));
    b.executor->advance(jl::Millis(50));
    CHECK(b.said() == Lines{"mark"}, "one near the view only marks");
    b.executor->setTracking(true);
    b.covers->answered(std::nullopt);
    b.panel.anyInView = false;
    b.executor->advance(jl::Millis(16));
    CHECK(b.said() == Lines({"mark", "covers", "mark"}), "any may be meant, also while the scroll bar is held; hidden, it's marked again");
    b.covers->withdraw();
    CHECK(b.said() == Lines{asks({})}, "taken back");
    b.covers->answered(cover(1));
    b.executor->advance(jl::Millis(50));
    CHECK(b.said() == Lines{"mark"}, "then no cover is in view");
    b.covers->answered(std::nullopt);
    b.covers.reset();
    b.executor->advance(jl::Millis(50));
    CHECK(b.said() == Lines({"mark", "gone 7"}), "and none is drawn for a panel that went");
}

// Names come as the host's own strings have them.
void testNames() {
    Box b;
    b.panel.paths[1] = "/m/\xA9 1";
    b.draw();
    b.said();
    b.covers->answered(*jl::text::decodeLikeNSString(artStoreKey("/m/\xA9 1", 0)));
    b.executor->advance(jl::Millis(16));
    CHECK(b.said() == Lines({"mark", "covers"}), "a Latin-1 copyright sign");
}

void testSizeHold() {
    Box b;
    b.draw();
    b.said();
    b.panel.size = 100;
    b.draw();
    CHECK(b.said() == Lines{asks({})} && b.covers->isSizeHolding(), "a new size takes the plan back");
    b.shown(1);
    b.executor->advance(jl::Millis(100));
    b.panel.size = 128;
    b.draw();
    b.executor->advance(jl::Millis(149));
    CHECK(b.said().empty(), "nothing until the last one has stood");
    b.executor->advance(jl::Millis(2));  // rounded up, or it would find the size still holding
    CHECK(b.said() == Lines{"redraw"}, "then one redraw");
    b.draw();
    CHECK(b.said() == Lines{asks({1, 2}, {3, 0}, 128)}, "which plans at that size");
    b.panel.size = 64;
    b.draw();
    b.covers.reset();
    b.said();
    b.executor->advance(jl::Millis(500));
    CHECK(b.said().empty(), "none for a panel that went");
}

void testClose() {
    Box b;
    b.covers->close();
    b.draw();
    CHECK(b.said().empty(), "one that never asked has no place to give up, and asks for nothing after");
    Box c;
    c.draw();
    c.covers->close();
    c.covers->close();
    c.source.wanted.clear();
    CHECK(c.shown(1) == "placeholder", "it still draws");
    c.executor->runAll();
    CHECK(c.said() == Lines({asks({1, 2}, {3, 0}), "gone 7"}), "once");

    Box d;
    d.draw();
    d.said();
    std::thread([&] { d.covers.reset(); }).join();
    CHECK(d.said().empty(), "from another thread not there");
    d.executor->runMain();
    CHECK(d.said() == Lines{"gone 7"}, "but on main");
}

}  // namespace

int main() {
    testPlan();
    testUnaskable();
    testShown();
    testLapsed();
    testAnswers();
    testNames();
    testSizeHold();
    testClose();
    TEST_MAIN_END();
}
