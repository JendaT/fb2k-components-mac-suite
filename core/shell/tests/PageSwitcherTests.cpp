//
//  PageSwitcherTests.cpp
//  foo_jl_shell
//
//  Sequences of what the view is told, as one line of text.
//

#include "common/tests/Check.h"
#include "shell/PageSwitcher.h"

#include <memory>

using namespace jl;
using namespace jl::shell;

namespace {

struct Fixture : PageSwitcher::Host, Log {
    std::string calls;
    std::vector<bool> hidden;  // per page; true until shown
    bool overlayHidden = true;
    std::function<void()> onDismiss, onLoad;
    std::shared_ptr<SettingsStore> store = makeMemorySettings();
    ShellConfig config{store};
    std::unique_ptr<PageSwitcher> pages;

    explicit Fixture(std::vector<std::string> elements, std::string slot = "page", bool lazy = false, bool diagnostics = false) {
        std::vector<std::string> titles;
        for (const std::string& e : elements) titles.push_back("T" + e);
        pages = std::make_unique<PageSwitcher>(*this, config, *this,
                                               PageSwitcher::Setup{std::move(elements), std::move(titles), std::move(slot), lazy, diagnostics});
    }
    std::string take() { return std::exchange(calls, {}); }
    void add(const std::string& text) { calls += (calls.empty() ? "" : " ") + text; }
    static std::string n(std::size_t i) { return std::to_string(i); }

    void createPage(const std::string& element) override { add("create:" + element); hidden.push_back(true); }
    void loadPage(std::size_t i, bool below) override { add("load" + n(i) + (below ? "below" : "")); if (onLoad) onLoad(); }
    void setPageHidden(std::size_t i, bool h) override { hidden[i] = h; add((h ? "hide" : "show") + n(i)); }
    void tearDownPage(std::size_t i) override { add("tear" + n(i)); }
    void pinOverlay() override { add("pin"); }
    void setOverlayHidden(bool h) override { overlayHidden = h; add(h ? "overlay-" : "overlay+"); }
    void dismissOverlay() override { add("dismiss"); if (onDismiss) onDismiss(); }
    void showSegment(int i) override { add("seg" + std::to_string(i)); }
    void startCpuSampling() override { add("cpu"); }
    void pageSelected(const std::string& element) override { add("selected:" + element); }
    void line(std::string_view text) override { add("[" + std::string(text) + "]"); }
};

}  // namespace

TEST(eagerPagesLoadAtTheStart) {
    Fixture f({"a", "b"});
    CHECK_EQ(f.pages->selected(), -1);
    CHECK(!f.pages->showPage(0));
    f.pages->click(1);
    f.pages->setActive(true);
    CHECK_EQ(f.take(), "");
    f.pages->start();
    CHECK_EQ(f.take(), "create:a load0 create:b load1 show0 hide1 seg0 [page: Ta] selected:a");
    CHECK(f.pages->showPage(1));
    CHECK_EQ(f.take(), "hide0 show1 seg1 [page: Tb] selected:b");
    CHECK(f.pages->showPage(1));
    CHECK(!f.pages->showPage(2) && !f.pages->showPage(-1));
    CHECK_EQ(f.take(), "");
    f.pages->tearDown();
    CHECK_EQ(f.take(), "tear0 tear1");
}

TEST(lazyPagesLoadOnceActiveAndSelected) {
    Fixture f({"a", "b", "c"}, "drawer", true);
    f.pages->start();
    CHECK_EQ(f.take(), "create:a create:b create:c seg0 [drawer: Ta] selected:a");
    f.pages->click(1);
    CHECK_EQ(f.take(), "seg1 [drawer: Tb] selected:b");
    f.pages->setActive(true);
    CHECK_EQ(f.take(), "load1 show1");
    f.pages->setActive(true);
    f.pages->setActive(false);
    CHECK_EQ(f.take(), "");
    f.pages->click(2);  // not active: nothing to load
    CHECK_EQ(f.take(), "hide1 seg2 [drawer: Tc] selected:c");
    f.pages->setActive(true);
    CHECK_EQ(f.take(), "load2 show2");
    f.pages->click(0);
    CHECK_EQ(f.take(), "load0 show0 hide1 hide2 seg0 [drawer: Ta] selected:a");
}

TEST(activeBeforeTheStartLoadsTheFirstSelection) {
    Fixture f({"a", "b"}, "drawer", true);
    f.pages->setActive(true);
    f.pages->start();
    CHECK_EQ(f.take(), "create:a create:b load0 show0 seg0 [drawer: Ta] selected:a");
}

TEST(aSinglePageLogsOnlyInTheContentColumn) {
    Fixture side({"a"}, "sidebar"), content({"a"});
    side.pages->start();
    CHECK_EQ(side.take(), "create:a load0 show0 selected:a");
    content.pages->start();
    CHECK_EQ(content.take(), "create:a load0 show0 [page: Ta] selected:a");
}

TEST(noPages) {
    Fixture f({});
    f.pages->start();
    CHECK_EQ(f.take(), "");
    CHECK_EQ(f.pages->selected(), -1);
    CHECK_EQ(f.pages->selectedElement(), "");
    f.pages->setOverlayShown(true);
    f.pages->setOverlay("o");
    CHECK_EQ(f.take(), "pin overlay+ [page: o over the pages]");
    f.pages->setOverlayShown(false);
    CHECK_EQ(f.take(), "overlay-");
}

TEST(onlyAClickIsRemembered) {
    Fixture f({"a", "b"}, "drawer");
    f.pages->setSelectionKey("side_tab");
    f.pages->start();
    f.pages->showPage(1);
    CHECK_EQ(f.config.loadString("side_tab", "none"), "none");
    f.pages->click(1);  // the page that shows already
    CHECK_EQ(f.config.loadString("side_tab", "none"), "b");
    f.pages->showPage(0);
    f.pages->click(9);  // no such page: the one that shows is stored
    CHECK_EQ(f.config.loadString("side_tab", "none"), "a");
}

TEST(theRememberedPageIsFirst) {
    for (const auto& [stored, expected] : std::vector<std::pair<std::string, int>>{{"b", 1}, {"gone", 0}, {"", 0}}) {
        Fixture f({"a", "b"}, "drawer");
        f.config.saveString("side_tab", stored);
        f.pages->setSelectionKey("side_tab");
        f.pages->start();
        CHECK_EQ(f.pages->selected(), expected);
    }
    Fixture noKey({"a", "b"});
    noKey.config.saveString("", "b");
    noKey.pages->start();
    CHECK_EQ(noKey.pages->selected(), 0);
}

TEST(theOverlayCoversTheSelectedPage) {
    Fixture f({"a", "b"});
    f.pages->setOverlay("o");
    f.pages->setOverlayShown(true);
    CHECK(!f.pages->overlayCovers());
    f.pages->start();
    CHECK_EQ(f.take(), "create:a load0 create:b load1 show0 hide1 seg0 [page: Ta] selected:a pin overlay+ hide0 seg-1 [page: o over the pages]");
    f.pages->showPage(1);  // the owner doesn't uncover: still covered
    CHECK_EQ(f.take(), "dismiss hide0 hide1 seg-1 [page: Tb] selected:b");
    f.pages->setOverlayShown(false);
    CHECK_EQ(f.take(), "overlay- show1 seg1 [page: Tb]");
    f.pages->setOverlayShown(false);
    CHECK_EQ(f.take(), "overlay- show1 seg1");
}

TEST(aClickOnTheCoveredPageUncoversIt) {
    Fixture f({"a", "b"});
    f.onDismiss = [&] { f.pages->setOverlayShown(false); };
    f.pages->start();
    f.pages->setOverlay("o");
    f.pages->setOverlayShown(true);
    f.take();
    f.pages->click(0);
    CHECK_EQ(f.take(), "dismiss overlay- show0 seg0 [page: Ta]");
    CHECK(!f.hidden[0] && f.overlayHidden);
}

TEST(aRemovedOverlayShowsThePageWithoutALine) {
    Fixture f({"a", "b"});
    f.pages->start();
    f.pages->setOverlay("o");
    f.pages->setOverlayShown(true);
    f.take();
    f.pages->setOverlay(std::nullopt);
    CHECK_EQ(f.take(), "show0 seg0");
    CHECK(f.pages->overlayShown());
    f.pages->setOverlay("p");  // still wanted
    CHECK_EQ(f.take(), "pin overlay+ hide0 seg-1 [page: p over the pages]");
}

TEST(aLazyPageUnderTheOverlayLoadsBelowItHidden) {
    Fixture f({"a", "b"}, "drawer", true);
    f.pages->start();
    f.pages->setOverlay("o");
    f.pages->setOverlayShown(true);
    f.take();
    f.pages->setActive(true);
    CHECK_EQ(f.take(), "load0below hide0");
}

TEST(anElementThatComesBackWhileLoadingLoadsOnce) {
    Fixture f({"a", "b"}, "drawer", true);
    f.pages->start();
    f.take();
    f.onLoad = [&] { f.pages->setActive(false); f.pages->setActive(true); };
    f.pages->setActive(true);
    CHECK_EQ(f.take(), "load0 show0 show0");
}

TEST(diagnosticsSampleAfterEachSwitch) {
    Fixture f({"a", "b"}, "page", false, true);
    f.pages->start();
    f.take();
    f.pages->showPage(1);
    CHECK_EQ(f.take(), "hide0 show1 seg1 [page: Tb] cpu selected:b");
}

TEST(cpuSamples) {
    PageCpuSampler s;
    s.start(10, 100);
    CHECK_EQ(s.sample(10.5, 105, "Playlist", true), "cpu on page Playlist: 10.0% of one core over 5.0 s (playing)");
    CHECK_EQ(s.sample(10.5, 105, "Playlist", false), "cpu on page Playlist: 0.0% of one core over 0.0 s (stopped)");
    CHECK(!s.finished());
    CHECK_EQ(s.sample(18, 110, "Queue", false), "cpu on page Queue: 150.0% of one core over 5.0 s (stopped)");
    CHECK(s.finished());
    s.start(18, 110);
    CHECK(!s.finished());
}
