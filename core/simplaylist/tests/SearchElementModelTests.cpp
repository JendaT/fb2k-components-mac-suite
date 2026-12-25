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
    void setStrip(std::vector<SearchStripLine> lines, bool spinning) override {
        std::string line = "strip:";
        for (const SearchStripLine &each : lines) {
            line += std::string(" [") + (each.lit ? "*" : "") + each.text + (each.action.empty() ? "" : " | " + each.action) + "]";
        }
        note(line);
        if (std::exchange(m_spinning, spinning) != spinning) note(spinning ? "strip: spinner on" : "strip: spinner off");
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
    bool seen() override { return g_world.elementVisible; }
    bool browserPanelVisible() override { return g_world.browserVisible; }
    bool browserOnScreen() override { return g_world.browserVisible; }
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

    bool m_spinning = false;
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
    CHECK(!early.canGoBack(), "nothing to go back to");
    early.goBack();
    element.settle();
    CHECK(g_trace.empty(), "no call");
}

}  // namespace

int main() {
    recordedCases();
    compare();
    testCopyLine();
    testDragTrack();
    testWatching();
    testBackAfterTheSplit();
    testBeforeTheView();
    TEST_MAIN_END();
}
