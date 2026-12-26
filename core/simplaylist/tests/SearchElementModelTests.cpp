//
//  SearchElementModelTests.cpp
//  foo_simplaylist_mac
//
//  SearchElementModel over views that only write down what they are asked, held to the record of the Mac component's
//  element, whose real views and controller go through the same cases (its Tests/JLSearchControllerOrderTests.mm, which
//  says how to read fixtures/search-order.txt): the same calls in the same order. Its last two cases are the Mac's own, a
//  drag and the views' frames; here come the ones that the record can't hold.
//

#define _CRT_SECURE_NO_WARNINGS  // getenv
#include "simplaylist/SearchElementModel.h"

#include "TestHarness.h"
#include "common/tests/Fakes.h"
#include "simplaylist/BrowsingPrefs.h"
#include "simplaylist/tests/FixtureFile.h"
#include "simplaylist/tests/SearchOrderWorld.h"

#include <algorithm>
#include <functional>
#include <memory>
#include <optional>
#include <string>
#include <utility>
#include <vector>

using namespace jl::simplaylist;
using namespace order;
using SearchRowVerbs::Verb;
using jl::Millis;

namespace {

enum class Focus { None, Field, Rows, Browser };

// The element's windows and its host. The focus is told to the model at once, as the window system does.
class Element final : public SearchElementView, public SearchElementHost {
public:
    explicit Element(SearchHostParams with) : params(std::move(with)) {
        note("results: hide");
        model = std::make_unique<SearchElementModel>(params, *this, *this, executor, settings);
        model->loaded();
        settle();
    }

    SearchHostParams params;
    jl::ManualExecutor executor;
    WorldSettings settings;
    std::string typed;
    bool marked = false;
    Focus focused = Focus::None;
    std::vector<SearchResultItem> items;
    int64_t selected = -1;
    std::string copied;
    std::vector<SearchStripLine> strip;
    bool spinning = false;
    bool watchesInput = false, watchesKeys = false;
    std::unique_ptr<SearchElementModel> model;

    void settle() { executor.runMain(); }

    // Told of when it moves; a field that has it already ends its editing and begins again.
    void focus(Focus to) {
        if (to == Focus::Rows) note("focus: the rows");
        if (to == Focus::Browser) note("focus: the Browser");
        const auto own = [](Focus at) { return at == Focus::Field || at == Focus::Rows; };
        const bool tells = to == Focus::Field || (focused != to && (own(focused) || own(to)));
        focused = to;
        if (tells) model->focusMoved();
    }
    void compose() {
        marked = true;
        model->composingChanged();
        model->focusMoved();
    }
    void commit(const char *whole) {
        marked = false;
        typed = whole;
        model->textChanged();
    }

    std::string fieldText() override { return typed; }
    bool composing() override { return marked; }
    bool fieldFocused() override { return focused == Focus::Field; }
    void focusField() override {
        note("field: focus, text kept");
        focus(Focus::Field);
    }
    bool rowsFocused() override { return focused == Focus::Rows; }
    bool focusRows() override {
        focus(Focus::Rows);
        return true;
    }
    void setItems(std::vector<SearchResultItem> now) override {
        std::string line = "results: items";
        for (size_t i = 0; i < now.size(); i++) line += (i ? ", " : " ") + now[i].title + (now[i].usable ? "*" : "");
        note(line);
        items = std::move(now);
    }
    void selectRow(int64_t index) override {
        note("results: select " + std::to_string(index));
        selected = index;
    }
    bool selectFirstRow(int64_t source) override {
        int64_t first = -1;
        for (size_t i = items.size(); i-- > 0;) {
            if (items[i].usable && items[i].source == source) first = static_cast<int64_t>(i);
        }
        for (size_t i = 0; first < 0 && i < items.size(); i++) {
            if (items[i].usable) first = static_cast<int64_t>(i);
        }
        if (first < 0) return false;
        selected = first;
        model->rowSelected(first);
        return true;
    }
    void showResults(bool shown) override {
        note(shown ? "results: show" : "results: hide");
        if (params.browser == SearchBrowser::Embedded) note(shown ? "browser: covered" : "browser: uncovered");
    }
    void setStrip(std::vector<SearchStripLine> lines, bool spins) override {
        std::string line = "strip:";
        for (const SearchStripLine &each : lines) {
            line += std::string(" [") + (each.lit ? "*" : "") + each.text + (each.action.empty() ? "" : " | " + each.action) + "]";
        }
        note(line);
        strip = std::move(lines);
        if (std::exchange(spinning, spins) != spins) note(spins ? "strip: spinner on" : "strip: spinner off");
    }
    void setStripMenu(std::vector<SearchStripMenuItem> menu) override {
        std::string on;
        for (const SearchStripMenuItem &item : menu) on += item.command == SearchStripCommand::None ? "" : item.checked ? "x" : "-";
        note("strip: menu " + on);
    }
    void setLitStyle(int64_t style) override { note("strip: lit style " + std::to_string(style)); }
    void announceLitLine() override { note("strip: announce"); }
    bool focusBrowser() override {
        focus(Focus::Browser);
        return true;
    }
    bool onScreen() override { return g_world.elementVisible; }
    bool seen() override { return g_world.seen(); }
    bool browserPanelVisible() override { return g_world.browserVisible; }
    bool browserOnScreen() override { return g_world.onScreen(); }
    bool focusInBrowserPanel() override { return focused == Focus::Browser; }
    void beep() override { note("beep"); }
    void askForPage() override { note("ask the shell for the page"); }
    void openPreferences() override { note("open Preferences"); }
    void copyText(const std::string &line) override { copied = line; }
    void watchInput(bool on) override {
        CHECK(on != watchesInput, "the input is watched once");
        watchesInput = on;
    }
    void watchKeys(bool on) override {
        CHECK(on != watchesKeys, "the keys are watched once");
        watchesKeys = on;
    }

    std::shared_ptr<HostSession> open(std::function<void()> changed) override { return openStandIn(std::move(changed)); }
    void settingsChanged() override { model->settingsChanged(); }
    bool browsingOn() override { return g_world.browsing; }
    void turnOnBrowsing() override { note("store Browsing 1"); }
    PlaylistKind browserKind() override { return g_world.kind; }
    std::function<bool()> browserUnchanged() override {
        return [before = g_world.content] { return g_world.content == before; };
    }
    bool browserHasFocusItem() override { return g_world.browserFocus != SIZE_MAX; }
    bool browserHasTracks() override { return g_world.browserItems > 0; }
    void focusFirstInBrowser() override {
        if (g_world.browserItems > 0) focusItem(0);
    }
    void selectInBrowser(size_t place) override {
        if (place >= g_world.browserItems) return;
        note("forget the pushed focus");
        note("host selection " + std::to_string(place));
        focusItem(place);
    }

private:
    static void focusItem(size_t item) {
        g_world.browserFocus = item;
        note("host focus item " + std::to_string(item));
    }
};

void focusFieldAsKeys(Element &element) {
    note("field: focus, text selected");
    element.focus(Focus::Field);
}

void type(Element &element, const char *whole) {
    act(std::string("type \"") + whole + "\"");
    element.typed = whole;
    element.model->textChanged();
    element.settle();
}

void deliver(Element &element, int times = 1) {
    act("results come" + (times > 1 ? " " + std::to_string(times) + " times in one turn" : std::string()));
    g_world.delivered = true;
    for (int i = 0; i < times; i++) session()->changed();
    element.settle();
}

void finish(Element &element, ShowOutcome outcome, const char *message = "") {
    endShow(outcome, message);
    element.settle();
}

void finishNavigation(Element &element, ShowOutcome outcome, std::optional<size_t> place, const char *message = "") {
    endNavigation(outcome, place, message);
    element.settle();
}

void pressReturn(Element &element) {
    act("Return in the field");
    element.model->returnPressed();
    element.settle();
}

void step(Element &element, int delta) {
    act(delta > 0 ? "Down in the field" : "Up in the field");
    if (!element.model->step(delta, SourceKey())) note("(the key is AppKit's)");
    element.settle();
}

void clickRow(Element &element, int64_t index) {
    act("select row " + std::to_string(index));
    element.focus(Focus::Rows);
    element.selectRow(index);
    element.model->rowSelected(index);
    element.settle();
}

void verb(Element &element, Verb verb, int64_t index) {
    act("verb " + std::to_string((int)verb) + " on row " + std::to_string(index));
    element.model->verb(verb, index);
    element.settle();
}

void advance(Element &element, int ms) {
    act("+" + std::to_string(ms) + " ms");
    element.executor.advance(Millis(ms));
}

void browsingChanges(Element &element, bool on) {
    act(on ? "Browsing goes on" : "Browsing goes off");
    g_world.browsing = on;
    element.model->browsingApplied();
    element.settle();
}

void settingsChange(Element &element) {
    element.model->settingsChanged();
    element.settle();
}

void navigate(Element &element, const char *label, bool fromBrowser, const char *provider = "") {
    act(std::string("go to ") + label + (fromBrowser ? ", from the Browser" : ", from another panel"));
    BrowserLinks::Navigation navigation;
    navigation.kind = BrowserLinks::LinkKind::Album;
    navigation.target = {"key", label};
    navigation.location = "file:///Music/one.flac";
    navigation.provider = provider;
    navigation.fromBrowserPanel = fromBrowser;
    element.model->navigate(navigation);
    element.settle();
}

void outcomeOf(Element &element, const char *what, const std::function<void()> &body) {
    act(what);
    body();
    element.settle();
}

// Back in the Browser, from any panel: the Show of this generation is back.
void wentBack(Element &element, uint64_t generation) {
    act("the Browser goes back to " + (generation ? "Show " + std::to_string(generation) : "something else"));
    bringBack(generation);
    element.model->browserWentBack();
    element.settle();
}

// A key on its way to its window, past what watches the app's events.
void sendKey(Element &element, bool down, bool deleteKey, bool repeat) {
    act(std::string(down ? "a key down" : "a key up") + (repeat ? ", repeated" : ""));
    if (down && element.watchesInput) element.model->inputSeen([&] { return element.focused == Focus::Browser; });
    const bool swallowed = element.watchesKeys && element.model->swallowsKey(down, deleteKey, repeat);
    if (down && !swallowed) note("(the key goes on)");
    element.settle();
}

void run(const char *name, World world, const std::function<void(Element &)> &body, SearchHostParams params = {}) {
    g_context = name;
    note(std::string("== ") + name);
    g_world = std::move(world);
    act("open");
    {
        Element element(std::move(params));
        act("focus the field");
        focusFieldAsKeys(element);
        element.settle();
        body(element);
        element.settle();
        act("done");
        element.model.reset();
        // What the element still had out does nothing without it.
        element.executor.advance(Millis(1000));
    }
    CHECK(session() == nullptr, "the session closes with the element");
}

World instantWorld() {
    World world;
    world.mode = SearchMode::Instant;
    return world;
}

void recordedCases() {
    SearchHostParams noneWithStyle;
    noneWithStyle.browser = SearchBrowser::None;
    noneWithStyle.panel.style = DisplayStyle(2);

    run("Preview: type, results, Return, Back", World(), [](Element &element) {
        type(element, "ab");
        deliver(element, 3);
        pressReturn(element);
        finish(element, ShowOutcome::Shown);
        CHECK(element.focused == Focus::Browser, "the Browser has the focus");
        act("Back");
        element.model->goBack();
        element.settle();
        CHECK(element.model->covered(), "the results cover again");
        type(element, "abc");
        type(element, "");
    });

    run("Preview: a row's Show and Back to the row", World(), [](Element &element) {
        type(element, "ab");
        deliver(element);
        step(element, 1);
        step(element, 1);
        clickRow(element, 2);
        g_world.verbAction = SearchRowVerbs::Action::ShowTracks;
        verb(element, Verb::Show, 2);
        finish(element, ShowOutcome::Shown);
        act("Back");
        element.model->goBack();
        element.settle();
        CHECK(element.focused == Focus::Rows, "the row has the focus");
        act("Up on the first row");
        element.model->leaveRows();
        element.settle();
    });

    run("Preview: the focus leaves the element", World(), [](Element &element) {
        type(element, "ab");
        deliver(element);
        act("the focus goes to the Browser");
        element.focus(Focus::Browser);
        element.settle();
        CHECK(!element.model->covered(), "the results hide");
        act("focus the field");
        focusFieldAsKeys(element);
        element.settle();
    });

    run("Preview: the results go while a row has the focus", World(), [](Element &element) {
        type(element, "ab");
        deliver(element);
        clickRow(element, 1);
        act("the results go");
        g_world.delivered = false;
        session()->changed();
        element.settle();
        CHECK(element.fieldFocused(), "the field has the focus");
    });

    run("Preview: verbs that play, queue and fail", World(), [](Element &element) {
        type(element, "ab");
        deliver(element);
        clickRow(element, 1);
        verb(element, Verb::Return, 1);
        finish(element, ShowOutcome::Played);
        g_world.verbAction = SearchRowVerbs::Action::Queue;
        verb(element, Verb::Queue, 2);
        finish(element, ShowOutcome::Queued, "1 track skipped");
        verb(element, Verb::Queue, 0);
        verb(element, Verb::Queue, 1);
        finish(element, ShowOutcome::Refused);
        verb(element, Verb::Return, 7);  // Show all of the second source
        finish(element, ShowOutcome::NoMatches, "No matches in Radio Hub");
    });

    run("Preview: an edit during a Show, and a space", World(), [](Element &element) {
        type(element, "ab");
        deliver(element);
        pressReturn(element);
        advance(element, 150);
        type(element, "ab ");
        finish(element, ShowOutcome::Shown);
        CHECK(element.fieldFocused(), "the field keeps the focus");
        pressReturn(element);
        type(element, "abc");
        finish(element, ShowOutcome::Shown);
        pressReturn(element);
        finish(element, ShowOutcome::Refused);
    });

    World off;
    off.browsing = false;
    run("Browsing off: the prompt and its replay", off, [](Element &element) {
        type(element, "ab");
        deliver(element);
        pressReturn(element);
        act("Not Now");
        element.model->stripButton(kNotNowTag);
        pressReturn(element);
        act("Turn On Browsing");
        element.model->stripButton(kTurnOnTag);
        browsingChanges(element, true);
        finish(element, ShowOutcome::Shown);
        browsingChanges(element, false);
        act("focus the field");
        focusFieldAsKeys(element);
        type(element, "abc");
        deliver(element);
        clickRow(element, 1);
        verb(element, Verb::Return, 1);
        act("Turn On Browsing");
        element.model->stripButton(kTurnOnTag);
        browsingChanges(element, true);
        finish(element, ShowOutcome::Played);
    });

    run("The sources: keys, clicks and the Browser's arrows", World(), [](Element &element) {
        type(element, "ab");
        deliver(element);
        step(element, 1);
        step(element, -1);
        act("Right in the field");
        element.model->moveMark(1);
        act("Right in the field");
        element.model->moveMark(1);
        element.settle();
        act("click the first source's line");
        element.model->sourceClicked(0);
        element.settle();
        act("click the second source's header");
        element.model->sourceHeaderClicked(1);
        element.settle();
        pressReturn(element);
        finish(element, ShowOutcome::Shown);
        act("Left in the Browser");
        element.model->showOtherSource(-1, false);
        element.settle();
        finish(element, ShowOutcome::Shown);
        act("Left in the Browser");
        element.model->showOtherSource(-1, false);
        element.settle();
        act("Right in another Browser panel");
        element.model->showOtherSource(1, true);
        element.settle();
        finish(element, ShowOutcome::Shown);
        act("Up in the Browser");
        element.focusField();
        element.settle();
    });

    run("Instant: a settle", instantWorld(), [](Element &element) {
        type(element, "a");
        deliver(element);
        type(element, "ab");
        advance(element, 200);
        type(element, "abc");
        advance(element, 300);
        deliver(element);
        finish(element, ShowOutcome::Shown);
        CHECK(element.fieldFocused(), "the field keeps the focus");
        CHECK(!element.model->covered(), "the results don't cover");
    });

    run("Instant: results before the pause, Down waits", instantWorld(), [](Element &element) {
        g_world.sources = {"Library"};
        type(element, "ab");
        deliver(element);
        step(element, 1);
        finish(element, ShowOutcome::Shown);
        CHECK(element.focused == Focus::Browser, "the Browser has the focus");
    });

    run("Instant: Return takes a running settle over", instantWorld(), [](Element &element) {
        type(element, "ab");
        advance(element, 300);
        deliver(element);
        pressReturn(element);
        finish(element, ShowOutcome::Shown);
    });

    run("Instant: over the ceiling", instantWorld(), [](Element &element) {
        g_world.hits = InstantHits::Over;
        type(element, "ab");
        deliver(element);
        CHECK(!element.model->covered(), "not while typing");
        advance(element, 300);
        CHECK(element.model->covered(), "after the pause");
        type(element, "abc");
        g_world.hits = InstantHits::Under;
        deliver(element);
        advance(element, 300);
        finish(element, ShowOutcome::Shown);
    });

    run("Instant: Tab, and Down past the last source", instantWorld(), [](Element &element) {
        type(element, "ab");
        advance(element, 300);
        deliver(element);
        finish(element, ShowOutcome::Shown);
        step(element, 1);
        step(element, 1);
        act("focus the field");
        focusFieldAsKeys(element);
        element.settle();
        act("Tab in the field");
        element.model->tab();
        element.settle();
    });

    run("Instant: the user acts in the Browser", instantWorld(), [](Element &element) {
        type(element, "ab");
        advance(element, 300);
        deliver(element);
        act("the focus goes to the Browser");
        element.focus(Focus::Browser);
        element.settle();
        finish(element, ShowOutcome::Shown);
        act("focus the field");
        focusFieldAsKeys(element);
        element.settle();
        type(element, "abc");
        act("a key in the Browser");
        element.focus(Focus::Browser);
        element.model->inputSeen([] { return true; });
        element.settle();
        advance(element, 300);
    });

    run("Instant: an input method composes", instantWorld(), [](Element &element) {
        type(element, "ab");
        act("marked text");
        element.compose();
        element.settle();
        advance(element, 300);
        act("the commit");
        element.commit("abc");
        element.settle();
        advance(element, 300);
    });

    run("The mode and the split change", World(), [](Element &element) {
        type(element, "ab");
        deliver(element);
        clickRow(element, 1);
        g_world.verbAction = SearchRowVerbs::Action::ShowTracks;
        verb(element, Verb::Show, 1);
        finish(element, ShowOutcome::Shown);
        act("Back");
        element.model->goBack();
        element.settle();
        act("the menu: split");
        element.model->menuChosen(SearchStripCommand::SplitLocal);
        element.settle();
        CHECK(element.fieldFocused(), "the field has the focus");
        deliver(element);
        act("the menu: Instant");
        element.model->menuChosen(SearchStripCommand::Instant);
        element.settle();
        advance(element, 300);
        finish(element, ShowOutcome::Shown);
        act("the menu: Preview");
        element.model->menuChosen(SearchStripCommand::Preview);
        element.settle();
        act("the menu: Preferences");
        element.model->menuChosen(SearchStripCommand::Preferences);
    });

    run("Navigation: from the Browser, from elsewhere, dropped", World(), [](Element &element) {
        type(element, "ab");
        deliver(element);
        navigate(element, "First Album", true);
        finishNavigation(element, ShowOutcome::Shown, 2);
        navigate(element, "Second Album", false);
        advance(element, 150);
        finishNavigation(element, ShowOutcome::Shown, std::nullopt);
        navigate(element, "Third Album", false);
        navigate(element, "Fourth Album", false);
        act("a click somewhere");
        element.model->inputSeen([] { return true; });
        element.settle();
        finishNavigation(element, ShowOutcome::Shown, 0);
        navigate(element, "Fifth Album", false);
        finishNavigation(element, ShowOutcome::NoPanel, std::nullopt);
        CHECK(!element.model->pageUnanswered(), "the element is seen, so its page answered");
        navigate(element, "A Radio", false, "11111111-2222-3333-4444-555555555555");
        finishNavigation(element, ShowOutcome::Failed, std::nullopt, "Radio Hub is offline");
        navigate(element, "Sixth Album", false);
        finishNavigation(element, ShowOutcome::Nothing, std::nullopt);
    });

    World none;
    none.browserItems = 0;
    run("An empty Browser: Tab and Escape", none, [](Element &element) {
        act("Escape in the empty field");
        element.model->escapeWhenEmpty();
        element.settle();
        act("focus the field");
        focusFieldAsKeys(element);
        element.settle();
        act("Tab in the field");
        if (!element.model->tab()) note("(the key is AppKit's)");
        element.settle();
        pressReturn(element);
    });

    run("Preview: how a Return ends", World(), [](Element &element) {
        type(element, "ab");
        deliver(element);
        pressReturn(element);
        finish(element, ShowOutcome::NoMatches, "No matches in Library");
        advance(element, 150);
        pressReturn(element);
        finish(element, ShowOutcome::Failed, "Library failed");
        pressReturn(element);
        finish(element, ShowOutcome::Nothing);
        g_world.browserFocus = 3;
        pressReturn(element);
        finish(element, ShowOutcome::Shown, "2 tracks left out");
        g_world.browserFocus = 3;
        pressReturn(element);
        finish(element, ShowOutcome::Held);
        CHECK_EQ(g_world.browserFocus, 3, "a Show the Browser held leaves its focus");
        g_world.browserFocus = SIZE_MAX;
        pressReturn(element);
        finish(element, ShowOutcome::Held);
        pressReturn(element);
        g_world.browsing = false;
        finish(element, ShowOutcome::Refused);
        type(element, "abc");
        deliver(element);
        g_world.browsing = true;
        verb(element, Verb::Queue, 1);
        g_world.browsing = false;
        finish(element, ShowOutcome::Refused);
        g_world.browsing = true;
        verb(element, Verb::Queue, 1);
        finish(element, ShowOutcome::Failed, "Library failed");
        verb(element, Verb::Queue, 1);
        finish(element, ShowOutcome::Refused, "The queue is full");
        verb(element, Verb::Queue, 1);
        finish(element, ShowOutcome::Nothing);
        verb(element, Verb::Return, 99);
    });

    run("Preview: a verb, then another, then an edit", World(), [](Element &element) {
        type(element, "ab");
        deliver(element);
        verb(element, Verb::Return, 1);
        advance(element, 100);
        verb(element, Verb::Queue, 2);
        advance(element, 50);
        advance(element, 100);
        finish(element, ShowOutcome::Queued);
        g_world.verbAction = SearchRowVerbs::Action::ShowTracks;
        verb(element, Verb::Show, 5);
        type(element, "ab ");
        finish(element, ShowOutcome::Shown);
        CHECK(element.fieldFocused(), "the field keeps the focus");
    });

    run("Preview: Tab, and rows that can't be used", World(), [](Element &element) {
        type(element, "ab");
        outcomeOf(element, "Tab in the field", [&] { CHECK(element.model->tab(), "to the Browser"); });
        outcomeOf(element, "focus the field", [&] { focusFieldAsKeys(element); });
        deliver(element);
        outcomeOf(element, "Tab in the field", [&] { CHECK(element.model->tab(), "to the rows"); });
        CHECK(element.focused == Focus::Rows, "the first row");
        outcomeOf(element, "Up on the first row", [&] { element.model->leaveRows(); });
        outcomeOf(element, "Right in the field", [&] { element.model->moveMark(1); });
        outcomeOf(element, "Tab in the field", [&] { element.model->tab(); });
        CHECK_EQ(element.selected, 5, "the marked source's first row");
    });

    run("No Browser of its own", World(), [](Element &element) {
        g_world.browserVisible = false;
        CHECK(element.params.browser == SearchBrowser::None, "none");
        type(element, "ab");
        deliver(element);
        CHECK(element.model->covered(), "the results show under the strip");
        step(element, 1);
        step(element, 1);
        outcomeOf(element, "Up on the first row", [&] { element.model->leaveRows(); });
        pressReturn(element);
        finish(element, ShowOutcome::Shown, "2 tracks left out");
        step(element, 1);
        step(element, 1);
        outcomeOf(element, "Tab in the field", [&] { if (!element.model->tab()) note("(the key is AppKit's)"); });
        g_world.browserVisible = true;
        pressReturn(element);
        finish(element, ShowOutcome::Held, "2 tracks left out");
        type(element, "");
        outcomeOf(element, "Escape in the empty field", [&] { element.model->escapeWhenEmpty(); });
    }, {.browser = SearchBrowser::None});

    run("No Browser of its own, Instant", instantWorld(), [](Element &element) {
        type(element, "ab");
        deliver(element);
        advance(element, 300);
        finish(element, ShowOutcome::Shown);
        type(element, "");
        g_world.browserVisible = false;
        type(element, "ab");
        deliver(element);
        CHECK(element.model->covered(), "with no Browser on screen the results show");
        type(element, "");
    }, noneWithStyle);

    run("The strip's buttons and icons", World(), [](Element &element) {
        type(element, "ab");
        outcomeOf(element, "the second source's button", [&] { element.model->stripButton(1); });
        outcomeOf(element, "click Grid", [&] { element.model->styleClicked(2); });
        outcomeOf(element, "click Grid, which is lit", [&] { element.model->styleClicked(2); });
        outcomeOf(element, "the Browser holds a radio", [&] {
            g_world.kind = PlaylistKind::Radio;
            g_world.kindStyle = 1;
            element.model->browserKindChanged();
        });
        outcomeOf(element, "Turn On Browsing, with no prompt", [&] { element.model->stripButton(kTurnOnTag); });
        browsingChanges(element, true);
        finish(element, ShowOutcome::Shown);
    });

    run("A click on a source's line", World(), [](Element &element) {
        type(element, "ab");
        deliver(element);
        pressReturn(element);
        finish(element, ShowOutcome::Shown);
        outcomeOf(element, "click the second source's line", [&] { element.model->sourceClicked(1); });
        finish(element, ShowOutcome::NoMatches, "No matches in Radio Hub");
        outcomeOf(element, "click the first source's line", [&] { element.model->sourceClicked(0); });
        finish(element, ShowOutcome::Held);
        type(element, "abc");
        outcomeOf(element, "click the second source's line", [&] { element.model->sourceClicked(1); });
    });

    run("Instant: clicks on lines, headers and rows", instantWorld(), [](Element &element) {
        type(element, "ab");
        deliver(element);
        advance(element, 300);
        finish(element, ShowOutcome::Shown);
        outcomeOf(element, "click the second source's line", [&] { element.model->sourceClicked(1); });
        finish(element, ShowOutcome::Shown);
        outcomeOf(element, "click the first source's line", [&] { element.model->sourceClicked(0); });
        advance(element, 300);
        finish(element, ShowOutcome::Held);
        outcomeOf(element, "Right in the field", [&] { element.model->moveMark(1); });
        clickRow(element, 1);
        outcomeOf(element, "click the first source's header", [&] { element.model->sourceHeaderClicked(0); });
        outcomeOf(element, "Up on the first row", [&] { element.model->leaveRows(); });
        advance(element, 300);
        finish(element, ShowOutcome::Nothing);
    });

    run("Instant: Down waits for a search that fails", instantWorld(), [](Element &element) {
        g_world.sources = {"Library"};
        type(element, "ab");
        step(element, 1);
        CHECK(element.fieldFocused(), "not yet");
        g_world.hits = InstantHits::Over;
        g_world.failed = true;
        deliver(element);
        CHECK(element.focused == Focus::Browser, "the Browser with its list");
    });

    run("Instant: Down, and a Show the Browser held", instantWorld(), [](Element &element) {
        g_world.sources = {"Library"};
        g_world.browserFocus = 2;
        type(element, "ab");
        advance(element, 300);
        deliver(element);
        step(element, 1);
        step(element, 1);
        finish(element, ShowOutcome::Held);
        CHECK_EQ(g_world.browserFocus, 2, "its focus stays");
        CHECK(element.focused == Focus::Browser, "the Browser has the focus");
    });

    run("Instant: Down through sources that haven't settled", instantWorld(), [](Element &element) {
        type(element, "ab");
        step(element, 1);
        step(element, 1);
        advance(element, 300);
        deliver(element);
        finish(element, ShowOutcome::Shown);
    });

    run("Instant: a source that isn't ready", instantWorld(), [](Element &element) {
        g_world.ready = false;
        g_world.sources = {"Library"};
        type(element, "ab");
        step(element, 1);
        CHECK(element.focused == Focus::Browser, "the Browser at once");
    });

    run("Instant: Browsing, the element and the panels come and go", instantWorld(), [](Element &element) {
        type(element, "ab");
        g_world.elementVisible = false;
        advance(element, 300);
        deliver(element);
        g_world.elementVisible = true;
        deliver(element);
        browsingChanges(element, false);
        browsingChanges(element, true);
        advance(element, 300);
        finish(element, ShowOutcome::Shown);
        type(element, "");
        browsingChanges(element, false);
    });

    run("Browsing off: what isn't replayed", off, [](Element &element) {
        type(element, "ab");
        deliver(element);
        pressReturn(element);
        outcomeOf(element, "Turn On Browsing", [&] { element.model->stripButton(kTurnOnTag); });
        g_world.browsing = true;
        type(element, "abc");
        browsingChanges(element, true);
        browsingChanges(element, false);
        deliver(element);
        verb(element, Verb::Return, 2);
        outcomeOf(element, "Turn On Browsing", [&] { element.model->stripButton(kTurnOnTag); });
        outcomeOf(element, "the results go", [&] { g_world.delivered = false; });
        browsingChanges(element, true);
        browsingChanges(element, false);
        deliver(element);
        verb(element, Verb::Return, 3);
        outcomeOf(element, "Turn On Browsing", [&] { element.model->stripButton(kTurnOnTag); });
        browsingChanges(element, true);
        finish(element, ShowOutcome::Shown);
    });

    run("Navigation: on a hidden page", World(), [](Element &element) {
        g_world.elementVisible = false;
        navigate(element, "First Album", false);
        finishNavigation(element, ShowOutcome::NoPanel, std::nullopt);
        CHECK(element.model->pageUnanswered(), "its page didn't come");
        navigate(element, "A Radio", false, "11111111-2222-3333-4444-555555555555");
        finishNavigation(element, ShowOutcome::Failed, std::nullopt, "Radio Hub is offline");
        navigate(element, "A Radio", true, "11111111-2222-3333-4444-555555555555");
        finishNavigation(element, ShowOutcome::Shown, 9, "3 tracks left out");
        CHECK(element.model->pageUnanswered(), "still not seen");
        g_world.elementVisible = true;
        CHECK(!element.model->pageUnanswered(), "seen");
        g_world.elementVisible = false;
        navigate(element, "Second Album", true);
        finishNavigation(element, ShowOutcome::NoPanel, std::nullopt);
        element.focus(Focus::None);  // hiding the field takes it
        element.model->shownAgain();
        CHECK(!element.model->pageUnanswered(), "shown again");
    });

    run("Navigation: what ends it, and what it ends", instantWorld(), [](Element &element) {
        type(element, "ab");
        navigate(element, "First Album", true);
        advance(element, 300);
        sendKey(element, false, false, false);
        finishNavigation(element, ShowOutcome::Shown, 0);
        outcomeOf(element, "Back", [&] { element.model->goBack(); });
        navigate(element, "A Radio", true, "11111111-2222-3333-4444-555555555555");
        g_world.content++;
        finishNavigation(element, ShowOutcome::Nothing, std::nullopt);
        navigate(element, "Second Album", true);
        type(element, "abc");
        finishNavigation(element, ShowOutcome::Shown, 0);
        navigate(element, "Third Album", true);
        pressReturn(element);
        finishNavigation(element, ShowOutcome::Shown, 0);
        finish(element, ShowOutcome::Shown);
        navigate(element, "Fourth Album", false);
        outcomeOf(element, "the menu: Preview and split", [&] {
            g_world.mode = SearchMode::Preview;
            g_world.split = true;
        });
        settingsChange(element);
        finishNavigation(element, ShowOutcome::Shown, 0);
        navigate(element, "Fifth Album", false);
        sendKey(element, true, false, false);
        finishNavigation(element, ShowOutcome::Shown, 0);
        navigate(element, "Sixth Album", true);
        sendKey(element, true, false, false);
        finishNavigation(element, ShowOutcome::Shown, 0);
    });

    run("Back: after an edit, with the row gone, and its repeats", World(), [](Element &element) {
        outcomeOf(element, "Back, with nothing shown", [&] { element.model->goBack(); });
        type(element, "ab");
        deliver(element);
        g_world.verbAction = SearchRowVerbs::Action::ShowTracks;
        verb(element, Verb::Show, 2);
        finish(element, ShowOutcome::Shown);
        type(element, "abc");
        deliver(element);
        outcomeOf(element, "Back", [&] { element.model->goBack(); });
        CHECK(element.fieldFocused(), "an edit came since");
        verb(element, Verb::Show, 2);
        finish(element, ShowOutcome::Shown);
        g_world.delivered = false;
        outcomeOf(element, "Back", [&] { element.model->goBack(); });
        CHECK(element.fieldFocused(), "the row is gone");
        sendKey(element, true, true, true);
        sendKey(element, true, true, true);
        sendKey(element, false, true, false);
        sendKey(element, true, true, true);
        pressReturn(element);
        finish(element, ShowOutcome::Shown);
        outcomeOf(element, "Back", [&] { element.model->goBack(); });
        sendKey(element, true, false, true);
        sendKey(element, true, true, true);
    });

    run("Back in the Browser", World(), [](Element &element) {
        type(element, "ab");
        deliver(element);
        g_world.verbAction = SearchRowVerbs::Action::ShowTracks;
        verb(element, Verb::Show, 2);
        finish(element, ShowOutcome::Shown);
        type(element, "abc");
        deliver(element);
        pressReturn(element);
        finish(element, ShowOutcome::Shown);
        wentBack(element, 0);
        CHECK(!element.model->canGoBack(), "a screen that isn't the element's");
        wentBack(element, 2);
        CHECK(element.model->canGoBack(), "Return's Show is back");
        outcomeOf(element, "Back", [&] { element.model->goBack(); });
        CHECK(element.fieldFocused(), "to the field");
        pressReturn(element);
        advance(element, 150);
        wentBack(element, 1);
        finish(element, ShowOutcome::Shown);
        CHECK(element.model->canGoBack(), "the row's Show is back, and stays");
        navigate(element, "An Album", false);
        wentBack(element, 2);
        finishNavigation(element, ShowOutcome::Shown, 0);
        g_world.verbAction = SearchRowVerbs::Action::Queue;
        verb(element, Verb::Queue, 1);
        wentBack(element, 1);
        finish(element, ShowOutcome::Queued);
    });

    run("Back in the Browser, Instant", instantWorld(), [](Element &element) {
        type(element, "ab");
        deliver(element);
        advance(element, 300);
        finish(element, ShowOutcome::Shown);
        type(element, "abc");
        wentBack(element, 1);
        advance(element, 300);
        deliver(element);
        type(element, "abcd");
        advance(element, 300);
        deliver(element);
        wentBack(element, 0);
        finish(element, ShowOutcome::Shown);
    });
}

// The record without the Mac's own cases.
void compare() {
    std::vector<std::string> recorded = fixture::readLines("search-order.txt");
    const auto macs = std::find(recorded.begin(), recorded.end(), "== A row's drag");
    CHECK(macs != recorded.end(), "the Mac's own cases come last");
    recorded.erase(macs, recorded.end());
    for (size_t n = 0; n < std::max(recorded.size(), g_trace.size()); n++) {
        const std::string then = n < recorded.size() ? recorded[n] : "(end)";
        const std::string now = n < g_trace.size() ? g_trace[n] : "(end)";
        g_checks++;
        if (then == now) continue;
        FAIL_AT("search-order.txt", (int)n + 1, "\n  recorded %s\n  now      %s", then.c_str(), now.c_str());
        return;  // every later line would be shifted
    }
}

// How many lines of the trace, from one on, have this in them.
size_t traced(const std::string &what, size_t from = 0) {
    size_t found = 0;
    for (size_t i = from; i < g_trace.size(); i++) found += g_trace[i].find(what) != std::string::npos ? 1 : 0;
    return found;
}

void testCopyLine() {
    run("the layout's line", World(), [](Element &element) {
        g_world.browserVisible = false;
        type(element, "ab");
        deliver(element);
        pressReturn(element);
        finish(element, ShowOutcome::Shown);
        element.model->stripButton(kCopyLineTag);
        CHECK(element.copied.find("jl_bind=role:browser") != std::string::npos, "the Browser panel's line");
    }, {.browser = SearchBrowser::None});
}

void testDragTrack() {
    run("a row's drag", World(), [](Element &element) {
        CHECK(!element.model->dragTrack(0), "no session");
        type(element, "ab");
        deliver(element);
        const auto track = element.model->dragTrack(1);
        CHECK(track && track->id == "0.0", "a row's track");
        CHECK(!element.model->dragTrack(3), "Show all has none");
        CHECK(!element.model->dragTrack(-1) && !element.model->dragTrack(8), "no item");
    });
}

// The app's events are watched only while they count.
void testWatching() {
    run("what is watched", World(), [](Element &element) {
        CHECK(!element.watchesInput && !element.watchesKeys, "nothing in Preview");
        type(element, "ab");
        deliver(element);
        navigate(element, "An Album", true);
        CHECK(element.watchesInput, "while a navigation runs");
        finishNavigation(element, ShowOutcome::Shown, 0);
        CHECK(!element.watchesInput, "not after it");
        element.model->goBack();
        CHECK(element.watchesKeys, "after a Back");
        sendKey(element, true, true, true);
        CHECK(element.watchesKeys, "while the key is held");
        sendKey(element, false, true, false);
        CHECK(!element.watchesKeys, "not once it is let go");
        element.model->menuChosen(SearchStripCommand::Instant);
        CHECK(element.watchesInput, "in Instant");
        navigate(element, "An Album", true);
        finishNavigation(element, ShowOutcome::Shown, 0);
        CHECK(element.watchesInput, "still, after a navigation");
        element.model->menuChosen(SearchStripCommand::Preview);
        CHECK(!element.watchesInput, "not in Preview");
    });
}

// The Browser still holds the Show, but the row it came from was the old session's.
void testBackAfterTheSplit() {
    run("Back after the split changed", World(), [](Element &element) {
        type(element, "ab");
        deliver(element);
        g_world.verbAction = SearchRowVerbs::Action::ShowTracks;
        verb(element, Verb::Show, 1);
        finish(element, ShowOutcome::Shown);
        element.model->menuChosen(SearchStripCommand::SplitLocal);
        element.settle();
        deliver(element);
        CHECK(element.model->canGoBack(), "the new session has the hold");
        element.model->goBack();
        element.settle();
        CHECK(element.model->covered() && element.fieldFocused(), "the results, and the field");
    });
}

// Back finds the Shows of the sessions before the split changed too, without their rows and sources; as many as it can bring
// back, and no older ones.
void testPastShows() {
    run("the Shows the Browser goes back to", World(), [](Element &element) {
        type(element, "ab");
        deliver(element);
        g_world.verbAction = SearchRowVerbs::Action::ShowTracks;
        verb(element, Verb::Show, 1);
        finish(element, ShowOutcome::Shown);
        verb(element, Verb::Show, 2);
        finish(element, ShowOutcome::Shown);
        wentBack(element, 1);
        element.model->goBack();
        element.settle();
        CHECK(element.focused == Focus::Rows && element.selected == 1, "to its own row");
        pressReturn(element);
        finish(element, ShowOutcome::Shown);
        verb(element, Verb::Show, 1);
        finish(element, ShowOutcome::Shown);
        wentBack(element, 3);
        size_t from = g_trace.size();
        element.model->showOtherSource(1, false);
        CHECK_EQ(traced(": return, source 1", from), 1, "Right goes from the Show's source");
        finish(element, ShowOutcome::NoMatches);
        element.model->menuChosen(SearchStripCommand::SplitLocal);
        element.settle();
        deliver(element);
        wentBack(element, 1);
        CHECK(element.model->canGoBack(), "the new session takes the hold");
        CHECK(!element.model->showOtherSource(1, false), "no source to go from");
        element.model->goBack();
        element.settle();
        CHECK(element.model->covered() && element.fieldFocused(), "no row either");
        for (size_t i = 0; i < kBrowserHistoryMax; i++) {
            verb(element, Verb::Show, 1);
            finish(element, ShowOutcome::Shown);
        }
        wentBack(element, 5);
        CHECK(element.model->canGoBack(), "the oldest of those kept");
        wentBack(element, 4);
        CHECK(!element.model->canGoBack(), "none before them");
    });
}

// A view that isn't there yet is asked for nothing.
void testBeforeTheView() {
    g_world = World();
    g_trace.clear();
    Element element{SearchHostParams()};
    element.settle();
    g_trace.clear();
    SearchElementModel early(element.params, element, element, element.executor, element.settings);
    early.settingsChanged();
    early.browserKindChanged();
    early.browsingApplied();
    early.browserWentBack();
    CHECK(!early.canGoBack(), "nothing to go back to");
    early.goBack();
    element.settle();
    CHECK(g_trace.empty(), "no call");
}

// All that the session is asked for, by either kind of link.
void testNavigationAsked() {
    run("what a navigation asks for", World(), [](Element &element) {
        BrowserLinks::Navigation local;
        local.kind = BrowserLinks::LinkKind::Album;
        local.target = {"album key", "An Album"};
        local.tag = TagValues::Ref{TagValues::Kind::Genre, "ambient"};
        local.location = "file:///Music/two.flac";
        local.subsong = 3;
        element.model->navigate(local);
        const search::HostNavigation album = session()->asked;
        CHECK(album.kind == SearchSession::EntityKind::Album, "an album");
        CHECK(album.key == "album key" && album.label == "An Album", "its key and name");
        CHECK(album.tag && album.tag->kind == TagValues::Kind::Genre && album.tag->key == "ambient", "its tag");
        CHECK(album.location == "file:///Music/two.flac" && album.subsong == 3, "the track");
        CHECK(album.provider.empty(), "from Local");
        CHECK(album.wanted(), "wanted");
        g_world.content++;
        CHECK(album.wanted(), "whatever the Browser holds by then");

        BrowserLinks::Navigation other;
        other.kind = BrowserLinks::LinkKind::Artist;
        other.target = {"artist key", "An Artist"};
        other.location = "radio://track/1";
        other.subsong = 1;
        other.provider = "11111111-2222-3333-4444-555555555555";
        other.relation = SourceRelations::Relation::Artist;
        element.model->navigate(other);
        const search::HostNavigation artist = session()->asked;
        CHECK(!album.wanted(), "the next one drops it");
        CHECK(artist.kind == SearchSession::EntityKind::Artist, "an artist");
        CHECK(artist.key == "artist key" && artist.label == "An Artist" && !artist.tag, "its key and name, no tag");
        CHECK(artist.location == "radio://track/1" && artist.subsong == 1, "the track");
        CHECK(artist.provider == "11111111-2222-3333-4444-555555555555", "the source");
        CHECK(artist.relation == SourceRelations::Relation::Artist, "what of the track's");
        CHECK(artist.wanted(), "wanted");
        g_world.content++;
        CHECK(!artist.wanted(), "not once the Browser holds something else");

        const size_t before = traced("ask the shell for the page");
        artist.askForPage();
        CHECK_EQ(traced("ask the shell for the page"), before + 1, "the page is asked for");
        element.model.reset();
        artist.askForPage();
        CHECK_EQ(traced("ask the shell for the page"), before + 1, "not once the element is gone");
        CHECK(!artist.browserVisible() && !album.browserVisible(), "nor is a Browser seen");
    });
}

// Local's shows at once, so the clicked panel is there. Another source's may come once it is gone.
void testBrowserVisibleOfNavigation() {
    run("whether a navigation's Browser is seen", World(), [](Element &element) {
        const auto seen = [&](bool fromBrowser, const char *provider, bool panel, bool onScreen) {
            navigate(element, "An Album", fromBrowser, provider);
            g_world.browserVisible = panel;
            g_world.browserOnScreen = onScreen;
            return session()->asked.browserVisible();
        };
        const char *const radio = "11111111-2222-3333-4444-555555555555";
        CHECK(seen(true, "", false, false), "Local's, from the Browser");
        CHECK(seen(false, "", true, false), "Local's, a panel shows it");
        CHECK(!seen(false, "", false, true), "Local's, no panel does");
        CHECK(seen(true, radio, false, true), "a source's, from the Browser on screen");
        CHECK(!seen(true, radio, true, false), "a source's, from a Browser that is gone");
        CHECK(seen(false, radio, true, false), "a source's, a panel shows it");
        CHECK(!seen(false, radio, false, true), "a source's, no panel does");
    });
}

void checkLine(const SearchStripLine &line, const SearchStripLine &want) {
    CHECK(line.text == want.text, "its text");
    CHECK(line.action == want.action && line.tag == want.tag, "its button");
    CHECK(line.secondAction == want.secondAction && line.secondTag == want.secondTag, "its second button");
    CHECK(line.prompt == want.prompt && line.lit == want.lit, "how it looks");
    CHECK(line.toolTip == want.toolTip, "its tooltip");
}

void testStripLines() {
    World world;
    world.sources = {"Library", "Broken", "Radio Hub"};
    world.extras = {{.note = "Files on this Mac"}, {.hidden = true}, {.action = "Set Up\u2026"}};
    run("the strip's lines, whole", world, [](Element &element) {
        type(element, "ab");
        CHECK_EQ(element.strip.size(), 2, "none for a source without a line");
        if (element.strip.size() != 2) return;
        checkLine(element.strip[0], {.text = "Library", .tag = 0, .lit = true, .toolTip = "Files on this Mac"});
        checkLine(element.strip[1], {.text = "Radio Hub", .action = "Set Up\u2026", .tag = 2});
        element.model->stripButton(element.strip[1].tag);
        CHECK_EQ(traced("open settings 2"), 1, "the button is its source's");
    });
}

void testPromptLine() {
    World world;
    world.browsing = false;
    run("Browsing's prompt, whole", world, [](Element &element) {
        type(element, "ab");
        pressReturn(element);
        CHECK_EQ(element.strip.size(), 3, "after the sources");
        if (element.strip.size() != 3) return;
        checkLine(element.strip[2], {.text = kSearchBrowsingPrompt,
                                     .action = "Turn On Browsing",
                                     .tag = kTurnOnTag,
                                     .secondAction = "Not Now",
                                     .secondTag = kNotNowTag,
                                     .prompt = true});
        element.model->stripButton(kNotNowTag);
        CHECK_EQ(element.strip.size(), 2, "gone with Not Now");
    });
}

// The text is the asked one again, but the user went on typing in between.
void testPendingEndsWithAnEdit() {
    World world;
    world.browsing = false;
    run("an edit ends what [Turn On Browsing] was for", world, [](Element &element) {
        type(element, "ab");
        pressReturn(element);
        element.model->stripButton(kTurnOnTag);
        type(element, "abc");
        type(element, "ab");
        const size_t from = g_trace.size();
        browsingChanges(element, true);
        CHECK_EQ(traced(": return", from), 0, "nothing is replayed");
    });
}

void testReturnWithSpacesAlone() {
    run("Return with spaces alone", World(), [](Element &element) {
        type(element, "  ");
        const size_t from = g_trace.size();
        pressReturn(element);
        CHECK_EQ(traced(": return", from), 0, "nothing is shown");
        g_world.browsing = false;
        pressReturn(element);
        CHECK_EQ(traced(kSearchBrowsingPrompt, from), 0, "and nothing asked");
    });
}

// One character gets no settle, so the click shows the source itself.
void testClickWithOneCharacter() {
    for (const bool two : {false, true}) {
        run("Instant: a click on another source", instantWorld(), [two](Element &element) {
            g_world.sources = {"Library", "Elsewhere"};
            type(element, two ? "ab" : "a");
            deliver(element);
            element.model->sourceClicked(1);
            pressReturn(element);
            finish(element, ShowOutcome::Shown);
            CHECK(!element.model->covered(), "the Browser shows it");
            const size_t from = g_trace.size();
            element.model->sourceClicked(0);
            element.settle();
            CHECK_EQ(traced(": return, source 0", from), two ? 0 : 1, "shown by the click, or left to the settle");
            advance(element, 300);
            CHECK_EQ(traced(": settle, source 0", from), two ? 1 : 0, "which comes from two characters on");
        });
    }
}

// An element cut away wholly is on screen, but not seen.
void testSeen() {
    run("a page that is on screen but not seen", instantWorld(), [](Element &element) {
        g_world.elementSeen = false;
        navigate(element, "An Album", false);
        finishNavigation(element, ShowOutcome::NoPanel, std::nullopt);
        CHECK(element.model->pageUnanswered(), "its page didn't come");
        const size_t from = g_trace.size();
        navigate(element, "A Radio", false, "11111111-2222-3333-4444-555555555555");
        finishNavigation(element, ShowOutcome::Failed, std::nullopt, "Radio Hub is offline");
        CHECK_EQ(traced("ask the shell for the page", from), 1, "the notice's page is asked for");
        type(element, "ab");
        advance(element, 300);
        deliver(element);
        CHECK_EQ(traced(": settle, source 0", from), 1, "Instant needs it on screen only");
        g_world.elementSeen = true;
        CHECK(!element.model->pageUnanswered(), "seen");
    });
}

// A settle runs in the session as a Show does, and has no spinner of its own.
void testSpinnerEndsWithItsVerb() {
    World world = instantWorld();
    world.hits = InstantHits::Over;
    run("a verb's spinner and the next settle", world, [](Element &element) {
        type(element, "ab");
        deliver(element);
        advance(element, 300);
        CHECK(element.model->covered(), "over the ceiling the results show");
        clickRow(element, 1);
        g_world.verbAction = SearchRowVerbs::Action::Queue;
        verb(element, Verb::Queue, 1);
        advance(element, 150);
        CHECK(element.spinning, "the verb takes long");
        finish(element, ShowOutcome::Queued);
        CHECK(!element.spinning, "it ended");
        g_world.hits = InstantHits::Under;
        element.model->leaveRows();
        element.settle();
        const size_t from = g_trace.size();
        advance(element, 300);
        deliver(element);
        CHECK_EQ(traced(": settle, source 0", from), 1, "a settle runs");
        CHECK(session()->done && !element.spinning, "without a spinner");
    });
}

}  // namespace

int main() {
    recordedCases();
    compare();
    testCopyLine();
    testDragTrack();
    testWatching();
    testBackAfterTheSplit();
    testPastShows();
    testBeforeTheView();
    testNavigationAsked();
    testBrowserVisibleOfNavigation();
    testStripLines();
    testPromptLine();
    testPendingEndsWithAnEdit();
    testReturnWithSpacesAlone();
    testClickWithOneCharacter();
    testSeen();
    testSpinnerEndsWithItsVerb();
    TEST_MAIN_END();
}
