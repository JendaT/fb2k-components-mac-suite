//
//  FoldStateTests.cpp
//  foo_jl_shell
//
//  Sequences of what the view is told, as one line of text. The view here
//  honours what it is asked for unless a test changes its heights.
//

#include "common/tests/Check.h"
#include "common/tests/Fakes.h"
#include "shell/FoldState.h"

#include <memory>

using namespace jl;
using namespace jl::shell;

namespace {

struct Fixture : FoldState::Host, Log {
    std::string calls;
    double laidOut = 600, column = 600, bottom = 0;
    bool folded = true, animated = false;
    PaneMinimums minimums;
    std::function<void()> onDidChange;
    std::shared_ptr<int> life = std::make_shared<int>(0);
    std::shared_ptr<SettingsStore> store = makeMemorySettings();
    ShellConfig config{store};
    ManualExecutor executor;
    std::unique_ptr<FoldState> state;

    void make() { state = std::make_unique<FoldState>(*this, config, *this, executor, FoldState::Setup{keys::kPaneOpen, keys::kPaneHeight, "pane"}); }
    /// With a bottom that was sized, folded unless `open`.
    void ready(bool open = false) {
        config.saveInt(keys::kPaneOpen, open);
        make();
        state->addBottom();
        state->prepare();
        take();
    }
    std::string take() { return std::exchange(calls, {}); }
    void add(const std::string& text) { calls += (calls.empty() ? "" : " ") + text; }
    static std::string n(double v) { return std::to_string(static_cast<int>(v)); }
    std::int64_t storedOpen() { return config.loadInt(keys::kPaneOpen, -1); }
    std::int64_t storedHeight() { return config.loadInt(keys::kPaneHeight, -1); }
    /// A step of a divider drag.
    void drag(double height) { bottom = height; state->resized(true); }

    void insertBottom() override { add("insert"); }
    void removeBottom() override { add("remove"); }
    double layOutColumn() override { return laidOut; }
    double columnHeight() override { return column; }
    double bottomHeight() override { return bottom; }
    bool bottomFolded() override { return folded; }
    void setMinimums(const PaneMinimums& m) override { minimums = m; add("min" + n(m.pages) + "/" + n(m.pane)); }
    void setBottomHeight(double h) override { bottom = h; add("height" + n(h)); }
    void unfold(std::optional<double> h) override { folded = false; if (h) bottom = *h; add("unfold" + (h ? n(*h) : std::string())); }
    void fold() override { folded = true; add("fold"); }
    bool animates() override { return animated; }
    void animateUnfold(unsigned flip) override { folded = false; add("unfold~" + std::to_string(flip)); }
    void animateFold() override { folded = true; add("fold~"); }
    void syncToggle() override { add(state->isOpen() ? "on" : "off"); }
    void willOpen() override { add("will"); }
    void didChange() override { add("did"); if (onDidChange) onDidChange(); }
    void didFirstFold() override { add("first"); }
    std::optional<std::string> detail() override { return "spectrum"; }
    std::shared_ptr<void> keepAlive() override { return life; }
    void line(std::string_view text) override { add("[" + std::string(text) + "]"); }
};

}  // namespace

TEST(theNumbers) {
    CHECK_EQ(kFoldAnimation, 0.2);
    CHECK_EQ(kFoldToggleWidth, 28.0);
    CHECK_EQ(kFoldToggleHeight, 24.0);
    CHECK_EQ(kFoldToggleSymbolSize, 15.0);
}

TEST(leftFolded) {
    Fixture f;
    f.make();
    CHECK(!f.state->isOpen() && !f.state->hasBottom());
    f.state->addBottom();
    CHECK(f.state->hasBottom());
    CHECK_EQ(f.take(), "insert did");
    f.state->addBottom();
    CHECK_EQ(f.take(), "");
    f.state->prepare();
    CHECK_EQ(f.take(), "min160/120 unfold296 fold off [pane: folded, opens at 296 pt of a 600 pt column (spectrum)] first did");
    f.state->prepare();
    CHECK_EQ(f.take(), "");
    CHECK_EQ(f.storedOpen(), -1);
}

TEST(leftOpen) {
    Fixture f;
    f.config.saveInt(keys::kPaneOpen, 1);
    f.config.saveInt(keys::kPaneHeight, 200);
    f.make();
    CHECK(f.state->isOpen());
    f.state->prepare();  // nothing to size yet
    CHECK_EQ(f.take(), "");
    f.state->addBottom();
    CHECK_EQ(f.take(), "insert will min160/120 unfold200 on [pane: open at 200 pt of a 600 pt column (spectrum)] did did");
    f.state->removeBottom();
    CHECK_EQ(f.take(), "remove did");
    f.state->removeBottom();
    CHECK_EQ(f.take(), "");
    CHECK(f.state->isOpen());
    // The first fold is told once, not per bottom.
    f.state->addBottom();
    f.state->toggle();
    f.take();
    f.state->removeBottom();
    f.state->addBottom();
    CHECK_EQ(f.take(), "remove did insert min160/120 unfold200 fold off [pane: folded, opens at 200 pt of a 600 pt column (spectrum)] did did");
}

TEST(sizedOnceTheColumnHasAHeight) {
    Fixture f;
    f.laidOut = 0;
    f.make();
    f.state->addBottom();
    f.state->laidOut(600);  // before the window point
    f.executor.runMain();
    CHECK_EQ(f.take(), "insert did");
    f.state->prepare();
    f.state->laidOut(0);
    f.executor.runMain();
    CHECK_EQ(f.take(), "");
    f.state->laidOut(500);
    f.state->laidOut(600);
    CHECK_EQ(f.take(), "");  // never from inside the layout
    f.executor.runMain();
    CHECK_EQ(f.take(), "");  // still no height: the next layout tries again
    f.laidOut = 600;
    f.state->laidOut(600);
    f.executor.runMain();
    CHECK_EQ(f.take(), "min160/120 unfold296 fold off [pane: folded, opens at 296 pt of a 600 pt column (spectrum)] first did");
    f.state->laidOut(700);
    f.executor.runMain();
    CHECK_EQ(f.take(), "");
}

TEST(aPageBeforeTheFirstSizingOnlyChangesWhatIsWanted) {
    Fixture f;
    f.make();
    f.state->addBottom();
    f.take();
    f.state->setOpen(false, "page a");
    CHECK_EQ(f.take(), "");
    f.state->setOpen(true, "page a");
    CHECK_EQ(f.take(), "will on [pane: open (page a)] did");
    f.state->setOpen(false, std::nullopt);
    CHECK_EQ(f.take(), "off [pane: folded (set)] did");
    f.state->setOpen(true, "page b");
    f.take();
    f.state->prepare();
    CHECK_EQ(f.take(), "will min160/120 unfold296 on [pane: open at 296 pt of a 600 pt column (spectrum)] did");
    CHECK_EQ(f.storedOpen(), -1);
}

TEST(aToggleBeforeTheFirstSizingSizesFirst) {
    Fixture f;
    f.make();
    f.state->addBottom();
    f.take();
    f.state->toggle();
    CHECK_EQ(f.take(), "min160/120 unfold296 fold off [pane: folded, opens at 296 pt of a 600 pt column (spectrum)] first did "
                       "will on min160/120 unfold296 [pane: open] did");
    CHECK_EQ(f.storedOpen(), 1);
}

TEST(togglesWithoutAnimation) {
    Fixture f;
    f.ready();
    f.state->toggle();
    CHECK_EQ(f.take(), "will on min160/120 unfold296 [pane: open] did");
    CHECK_EQ(f.storedOpen(), 1);
    f.state->toggle();
    CHECK_EQ(f.take(), "off fold [pane: folded] did");
    CHECK_EQ(f.storedOpen(), 0);
    f.state->setOpen(true, "page a");
    CHECK_EQ(f.take(), "will on min160/120 unfold296 [pane: open (page a)] did");
    CHECK_EQ(f.storedOpen(), 0);
}

TEST(withoutABottomTheStateStillFlips) {
    Fixture f;
    f.make();
    f.state->prepare();
    f.state->toggle();
    CHECK_EQ(f.take(), "will on [pane: open] did");
    CHECK_EQ(f.storedOpen(), 1);
    f.state->setOpen(false, "page a");
    CHECK_EQ(f.take(), "off [pane: folded (page a)] did");
    CHECK_EQ(f.storedOpen(), 1);
    f.state->fitOpen(200, false);
    f.state->resized(true);
    f.state->animationEnded(false);
    CHECK_EQ(f.take(), "");
}

TEST(stateIsStoredWhenDidChangeRuns) {
    Fixture f;
    f.ready();
    std::int64_t seen = -1;
    f.onDidChange = [&] { seen = f.storedOpen(); };
    f.state->toggle();
    CHECK_EQ(seen, 1);
}

TEST(anAnimatedOpen) {
    Fixture f;
    f.ready();
    f.animated = true;
    f.state->toggle();
    CHECK_EQ(f.take(), "will on min160/120 unfold296 fold unfold~1 [pane: open] did");
    CHECK(f.state->isLatest(1) && !f.state->isLatest(0));
    f.state->animationEnded(true);
    CHECK_EQ(f.take(), "");
    // The column changed meanwhile: half of 500.
    f.column = 500;
    f.state->animationEnded(true);
    CHECK_EQ(f.take(), "height246");
    f.bottom = 247;  // up to a point off stays
    f.state->animationEnded(true);
    CHECK_EQ(f.take(), "");
}

TEST(togglesDuringAnAnimation) {
    Fixture f;
    f.ready();
    f.column = 270;
    f.animated = true;
    f.state->toggle();
    f.state->toggle();
    CHECK_EQ(f.take(), "will on min131/120 [pane: a 270 pt column is short for both minimums; pages 131, pane 120 while open] "
                       "unfold131 fold unfold~1 [pane: open] did off fold~ [pane: folded] did");
    CHECK(!f.state->isLatest(1));  // so the view leaves the late end of the first alone
    f.state->toggle();
    f.take();
    f.state->animationEnded(false);  // the fold's end, but it is open again
    CHECK_EQ(f.take(), "");
    CHECK(f.state->isLatest(3));
    f.state->animationEnded(true);
    f.state->toggle();
    f.take();
    f.state->animationEnded(false);
    CHECK_EQ(f.take(), "min160/120");  // back to the usual ones only now
}

TEST(openedAgainWhileItFolds) {
    Fixture f;
    f.ready(true);
    f.animated = true;
    f.state->toggle();
    f.state->toggle();
    // The state is right; the Mac's view stays hidden after these calls when
    // the fold still runs.
    CHECK_EQ(f.take(), "off fold~ [pane: folded] did will on min160/120 unfold296 fold unfold~2 [pane: open] did");
    f.state->animationEnded(false);
    CHECK_EQ(f.take(), "");
    CHECK(f.state->isOpen() && f.state->isLatest(2));
    CHECK_EQ(f.storedOpen(), 1);
}

TEST(aBottomTakenOutDuringItsAnimation) {
    Fixture f;
    f.ready();
    f.animated = true;
    f.state->toggle();
    f.state->removeBottom();
    f.take();
    f.state->animationEnded(true);
    CHECK_EQ(f.take(), "");
}

TEST(aShortColumn) {
    Fixture f;
    f.column = f.laidOut = 250;
    f.make();
    f.state->addBottom();
    f.take();
    f.state->prepare();
    CHECK_EQ(f.take(), "min121/120 [pane: a 250 pt column is short for both minimums; pages 121, pane 120 while open] unfold121 "
                       "fold min160/120 off [pane: folded, opens at 121 pt of a 250 pt column (spectrum)] first did");
    f.state->toggle();
    f.take();
    f.column = 287;
    f.state->resized(false);
    f.executor.runMain();
    CHECK_EQ(f.take(), "");
    f.column = 288;
    f.state->resized(false);
    f.state->resized(false);
    CHECK_EQ(f.take(), "");  // never from inside the layout
    f.executor.runMain();
    CHECK_EQ(f.take(), "min160/120");
    f.state->resized(false);
    f.executor.runMain();
    CHECK_EQ(f.take(), "");
}

TEST(shorterAgainBeforeTheMinimumsComeBack) {
    Fixture f;
    f.column = f.laidOut = 250;
    f.ready(true);
    f.column = 300;
    f.state->resized(false);
    f.column = 260;
    f.executor.runMain();
    CHECK_EQ(f.take(), "");
    f.column = 300;
    f.state->resized(false);
    f.state->toggle();  // folding restores them at once
    CHECK_EQ(f.take(), "off fold min160/120 first [pane: folded] did");
    f.executor.runMain();
    CHECK_EQ(f.take(), "");
}

TEST(withoutALayoutItUnfoldsPlainly) {
    Fixture f;
    f.ready();
    f.column = 0;
    f.state->toggle();
    CHECK_EQ(f.take(), "will on unfold height0 [pane: open] did");
}

TEST(fittingBeforeTheColumnChanges) {
    Fixture f;
    f.ready();
    f.state->fitOpen(250, false);  // folded: nothing to fit
    CHECK_EQ(f.take(), "");
    f.state->toggle();
    f.take();
    f.state->fitOpen(600, false);
    CHECK_EQ(f.take(), "min160/120");
    f.state->fitOpen(350, true);  // 266 without the footer's 84
    CHECK_EQ(f.take(), "min129/120 [pane: a 266 pt column is short for both minimums; pages 129, pane 120 while open]");
    f.state->fitOpen(84, true);
    f.state->fitOpen(0, false);
    CHECK_EQ(f.take(), "");
    f.folded = true;  // at the start of an animated open's fit, say
    f.state->fitOpen(250, false);
    CHECK_EQ(f.take(), "");
}

TEST(onlyADragIsRemembered) {
    Fixture f;
    f.ready(true);
    f.bottom = 250;
    f.state->resized(false);
    f.executor.advance(Millis(1000));
    CHECK_EQ(f.storedHeight(), -1);
    f.drag(250.4);  // a side's divider: the height is as it was
    f.executor.advance(Millis(1000));
    CHECK_EQ(f.storedHeight(), -1);
    f.drag(220);
    f.executor.advance(Millis(200));
    f.drag(210.5);
    f.executor.advance(Millis(299));
    CHECK_EQ(f.storedHeight(), -1);
    f.executor.advance(Millis(1));
    CHECK_EQ(f.storedHeight(), 211);
    CHECK_EQ(f.take(), "[pane height remembered: 211]");
    f.drag(211.2);  // rounds to what is stored
    f.executor.advance(Millis(300));
    CHECK_EQ(f.take(), "");
}

TEST(theHeightWaitsForTheEndOfTheDrag) {
    Fixture f;
    f.ready(true);
    f.executor.setTracking(true);
    f.drag(200);
    f.executor.advance(Millis(5000));
    CHECK_EQ(f.storedHeight(), -1);
    f.executor.setTracking(false);
    f.executor.advance(Millis(0));
    CHECK_EQ(f.storedHeight(), 200);
}

TEST(aHeightIsNotSavedOnceFoldedOrGone) {
    Fixture f;
    f.ready(true);
    f.drag(200);
    f.state->toggle();
    f.executor.advance(Millis(300));
    CHECK_EQ(f.storedHeight(), -1);
    f.state->toggle();
    f.drag(200);
    f.state->removeBottom();
    f.executor.advance(Millis(300));
    CHECK_EQ(f.storedHeight(), -1);
}

TEST(leftOpenItsHeightIsKnownBeforeTheFirstDrag) {
    Fixture f;
    f.ready(true);
    f.drag(f.bottom);  // a side's divider
    f.executor.advance(Millis(300));
    CHECK_EQ(f.storedHeight(), -1);
    CHECK_EQ(f.take(), "");
}

TEST(aNewBottomDoesNotGetTheOldOnesSave) {
    Fixture f;
    f.ready(true);
    f.drag(200);
    f.state->removeBottom();
    f.executor.advance(Millis(100));
    f.state->addBottom();
    CHECK(!f.folded);
    f.executor.advance(Millis(300));
    CHECK_EQ(f.storedHeight(), -1);
}

TEST(aPendingSaveKeepsTheView) {
    Fixture f;
    f.ready(true);
    CHECK_EQ(f.life.use_count(), 1);
    f.drag(200);
    f.drag(190);
    CHECK_EQ(f.life.use_count(), 2);
    f.executor.advance(Millis(300));
    CHECK_EQ(f.life.use_count(), 1);
}

TEST(nothingRunsAfterItIsGone) {
    Fixture f;
    f.column = f.laidOut = 250;
    f.ready(true);
    f.column = 300;
    f.state->resized(false);
    f.state.reset();
    f.executor.runMain();
    Fixture g;
    g.laidOut = 0;
    g.make();
    g.state->addBottom();
    g.state->prepare();
    g.state->laidOut(600);
    g.state.reset();
    g.executor.runMain();
    CHECK_EQ(f.take(), "");
    CHECK_EQ(g.take(), "insert did");
}
