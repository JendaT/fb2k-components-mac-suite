//
//  SearchElementModel.h
//  foo_simplaylist_mac
//
//  The jl_search element without its windows (unified-search design 2.3, 3.2, 3.3; U2-1): a search field, a strip with one
//  line per source, and below them an embedded SimPlaylist panel bound to the Browser (jl_browser=embedded, the default).
//
//  - Typing reads: each change goes to the element's source-host session (SearchHost.h), opened at the first character
//    typed, and the strip shows the lines the host words. In Preview, the default search mode, it only reads.
//  - Instant (S43, K2; search_mode 1): the Browser fills as the user types. It applies while Browsing is on, a Browser
//    panel is visible, the marked source is Local's and its exact track total is at most 15,000
//    (SearchElementPolicy.h's instantApplies); otherwise the element is as in Preview, and over that ceiling the
//    marked line ends in "↵ to show" and the results come once the typing pauses. While the focus is in the result rows
//    it waits, as a row selected marks its source. While it applies the results never cover the Browser. A settle comes 300 ms after
//    the last edit, from 2 characters: the marked source's tracks shown by Return's key and hold (a held key writes
//    nothing), the focus left in the field, no notice. None while an input method composes; the commit asks for it.
//    Down and Return run a pending one now and wait for a running one; Down's focus goes to the Browser as it lands only
//    while the field still has it, and at once while the source isn't ready. The user acting in a panel showing the
//    Browser (a click, a key, the focus moved there) cancels a pending settle and drops a running one's write.
//    A text whose settle or Show came is not shown again without an edit or another source marked.
//  - Return with text: while Browsing is off the strip shows Browsing's prompt (design 3.2, U2-2) and nothing is resolved
//    or written; its [Turn On Browsing] stores Browsing's switch alone, as Preferences' checkbox does, and once the
//    router has applied it the same Return goes on, if the field still holds its text; [Not Now] clears the prompt.
//    Otherwise the host resolves the marked source's full result and shows it in the Browser, every match (no cap since
//    W18b, D455), and focus moves to the embedded Browser at its first row. No
//    matches or a failure are said on the strip. Return on an empty field does nothing. While the Browser still holds that
//    Show (S43), Return, Show all or the same row's Show again writes nothing: the results are dismissed and the Browser
//    takes focus where its focus is, or at its first row when it has none.
//  - Back to the results (S43): Backspace in the embedded Browser, or in another Browser panel of the window, while the
//    Browser holds this element's Show. The results cover again, the Browser untouched, and the focus goes to the row the
//    Show came from, or to the field, the caret at its end: after Return or Show all, after an edit, or with the row gone.
//    The key's repeats are swallowed until it is let go.
//  - Back in the Browser (S52, BrowserHistory.h), in any panel: a running Show, settle or navigation is dropped, a Play or a
//    Queue goes on. When the screen that is back is an earlier Show of this element's, Backspace, Left and Right go by
//    where it came from.
//  - Go to the album or artist (S43, K6): a link or a Go to item in any panel shows that album's or artist's tracks in the
//    Browser through one element (BrowserLinks.h's pickElement), as a container row's Show
//    over all of Local whatever the split, with the Browser's focus on the track it came from and the focus on screen in
//    the embedded Browser, or left in a clicked panel that shows the Browser. The field, its text and its results stay;
//    Back goes to the field. With no Browser panel on screen the shell is asked for the element's page before anything is
//    written. Nothing found beeps.
//  - Esc clears the text; on an empty field it focuses the embedded Browser.
//  - The results (U3-1 P3, SearchResultsModel.h): while the field holds text whose results weren't dismissed, the focus
//    is in the field or the rows and there is something to show (SearchElementPolicy.h's resultsShown; never while
//    Instant fills the Browser), they
//    cover the embedded Browser. With jl_browser=none they show under the
//    strip. Every Return outcome dismisses its text (D6; Browsing's prompt isn't one); an edit that changes the text
//    brings them back. Focus moves are learned from the field and the rows and read again a hop later (M3). The
//    session's changes are coalesced into one refresh a turn of main.
//  - Down in the field: into the first usable row while the results show (none yet: the field keeps focus), else the
//    embedded Browser. In the rows, Up on the first and Esc go back to the field, text kept; selecting a row marks its
//    source, as does a click on a source's line in the strip or its header in the results.
//  - The rows' verbs (U3-1 P4, SearchRowVerbs.h, through the session's verbPlan and rowVerb): Return, Shift+Return
//    and a double-click on a track play its section's loaded rows from it into Now Playing, Option+Return shows them in
//    the Browser, Q queues the track; on an album or artist Return and Option+Return show its tracks in the Browser, Q
//    queues them; Show all is Return in the field for its source. A Show ends as Return's does (focus to the Browser at
//    its first row, the results uncovered, or the notice when no panel shows the Browser); Play and Queue leave focus
//    and the cover as they are. Nothing to do beeps. With Browsing off any verb shows the prompt, and [Turn On Browsing]
//    replays it once Browsing is on, if the text and the row are the same.
//  - jl_browser=none: no embedded panel. A Show with no visible Browser panel in the process says so, with
//    [Copy Browser Panel Line].
//  - The strip's List, Rows and Grid icons (display-profiles design A.5, H6) light the search view's style and a click
//    stores another in search_display_style, or in radio_display_style while the Browser holds a radio (S50). Not when the
//    layout pins jl_style. Also with
//    jl_browser=none: the style is the search view's wherever it shows.
//  - The strip's right-click menu (S43, K5; U3-1 P6, D17): the search mode, "Preview while typing" or
//    "Fill the Browser as you type", and "Split Local Results (Test)", checked while search_split_local is 1, a test
//    setting off by default. Preferences has the same two. On a change of the split the element opens a new session with the
//    value and gives it the
//    field's text before the old one closes, so Local's corpus stays; Local then lists as Library and Elsewhere, or as
//    Local again.
//
//  Calls to the view and the host are made at once and in an order that counts: moving the focus tells the element of it
//  before the call returns, and what follows reads where the focus is then.
//
//  Main thread only. Tested by tests/SearchElementModelTests.cpp and the component's Tests/JLSearchControllerOrderTests.mm,
//  which hold every call's place in the order to one record.
//

#pragma once

#include "BrowserLinks.h"
#include "KindStyle.h"
#include "LocalQuery.h"
#include "SearchElementPolicy.h"
#include "SearchHost.h"
#include "SearchHostParams.h"
#include "SearchResultsModel.h"
#include "SearchRowVerbs.h"
#include "SearchStrip.h"
#include "SourceWalk.h"
#include "common/Executor.h"
#include "common/Settings.h"

#include <cstddef>
#include <cstdint>
#include <functional>
#include <memory>
#include <optional>
#include <string>
#include <vector>

JL_COMPONENT_BEGIN(simplaylist)

// The strip's tags that aren't a source's.
inline constexpr int64_t kNoticeTag = -1;    // a notice with no button
inline constexpr int64_t kCopyLineTag = -2;  // [Copy Browser Panel Line]
inline constexpr int64_t kTurnOnTag = -3;    // the prompt's [Turn On Browsing]
inline constexpr int64_t kNotNowTag = -4;    // its [Not Now]

// The element's windows, and what it asks of the window system.
class SearchElementView {
public:
    virtual ~SearchElementView() = default;

    // The field. Its text as typed, what an input method composes included.
    virtual std::string fieldText() = 0;
    virtual bool composing() = 0;
    virtual bool fieldFocused() = 0;
    virtual void focusField() = 0;                                    // its text kept, the caret at its end

    // The results. selectFirstRow: the source's first usable row, or the first there is; it tells rowSelected. selectRow
    // tells nothing; -1 for none.
    virtual bool rowsFocused() = 0;
    virtual bool focusRows() = 0;
    virtual void setItems(std::vector<SearchResultItem> items) = 0;
    virtual void selectRow(int64_t index) = 0;
    virtual bool selectFirstRow(int64_t source) = 0;
    // The results shown, over the embedded Browser if there is one. That stays a visible panel for everything that asks,
    // the status pill for one (D8), but not for a screen reader.
    virtual void showResults(bool shown) = 0;

    // The strip. setStrip puts the parts where they belong then (SearchElementLayout.h).
    virtual void setStrip(std::vector<SearchStripLine> lines, bool spinning) = 0;
    virtual void setStripMenu(std::vector<SearchStripMenuItem> items) = 0;
    virtual void setLitStyle(int64_t style) = 0;
    virtual void announceLitLine() = 0;                               // to a screen reader

    // The embedded Browser takes the focus; whether it did. Only asked of an element with one.
    virtual bool focusBrowser() = 0;

    virtual bool onScreen() = 0;             // the element's window shows, and neither it nor what it is in is hidden
    virtual bool seen() = 0;                 // that, and some of it isn't cut away
    virtual bool browserPanelVisible() = 0;  // a panel that shows the Browser, which the user can see
    virtual bool browserOnScreen() = 0;      // the Browser in any panel that the user can see, whatever that is bound to
    virtual bool focusInBrowserPanel() = 0;

    virtual void beep() = 0;
    virtual void askForPage() = 0;           // ask the shell to show the element's page (shared/jl_search_page.h)
    virtual void openPreferences() = 0;
    virtual void copyText(const std::string &line) = 0;

    // The app's mouse-downs and key-downs from now on, to inputSeen(); and its key events, to swallowsKey(). Neither is
    // turned off from inside those.
    virtual void watchInput(bool on) = 0;
    virtual void watchKeys(bool on) = 0;

    // Something the element put off. body runs in it once at most, and the element has to outlive that.
    enum class Turn { Cover, Settle, Other };
    virtual void turn(Turn, const std::function<void()> &body) { body(); }

    // For a record of what happens.
    enum class Moment { Covers, SettleStarts, SettleRuns, SettleLands, NavigationRuns };
    virtual void moment(Moment) {}
    virtual void refreshing(const std::function<void()> &body) { body(); }
};

// What the element reads and does in the host.
class SearchElementHost {
public:
    virtual ~SearchElementHost() = default;
    virtual std::shared_ptr<search::HostSession> open(std::function<void()> changed) = 0;   // SearchHost::open's
    virtual void settingsChanged() = 0;                    // the element stored one: tell everybody, itself too
    virtual bool browsingOn() = 0;                         // as the router last applied it
    virtual void turnOnBrowsing() = 0;                     // stores the switch; browsingApplied() comes later
    virtual PlaylistKind browserKind() = 0;                // Search, or Radio while the Browser holds one
    virtual std::function<bool()> browserUnchanged() = 0;  // whether the Browser still holds what it holds now

    // The Browser playlist (fb2k/BrowserPlaylist.h).
    virtual bool browserHasFocusItem() = 0;
    virtual bool browserHasTracks() = 0;
    virtual void focusFirstInBrowser() = 0;
    virtual void selectInBrowser(size_t place) = 0;        // its focus and its whole selection
};

class SearchElementModel {
public:
    SearchElementModel(const SearchHostParams &params, SearchElementView &view, SearchElementHost &host, Executor &executor,
                       SettingsStore &settings);
    SearchElementModel(const SearchElementModel &) = delete;
    SearchElementModel &operator=(const SearchElementModel &) = delete;

    // The view is there. Before that nothing below does anything to it.
    void loaded();

    // --- What happens to it ---

    void settingsChanged();
    void browserKindChanged() { showStyle(); }
    void browserWentBack();              // S52, in any panel: Notice::Kind::BrowserBack
    void browsingApplied();              // by the router, however the switch was stored
    void shownAgain() { m_pageUnanswered = false; }   // it or what it is in was hidden
    void focusMoved();                   // the field or the rows may have got or lost it
    void inputSeen(const std::function<bool()> &inBrowserPanel);   // where it goes to
    bool swallowsKey(bool down, bool deleteKey, bool repeat);      // before anything takes it

    // The field.
    void textChanged();
    void composingChanged() { followInstant(false); }
    void returnPressed();
    void escapeWhenEmpty() { focusBrowser(false); }
    bool step(int delta, SourceKey key);  // Down (+1), Up (-1); false: the key isn't the element's, here and below
    bool tab();
    bool moveMark(int delta);             // Right (+1), Left (-1) at the text's end

    // The strip.
    void stripButton(int64_t tag);
    void sourceClicked(int64_t source);
    void styleClicked(int64_t style);
    void menuChosen(SearchStripCommand command);

    // The results. An index is an item's, of those last set.
    void leaveRows();                     // Up on the first row, or Esc
    void rowSelected(int64_t index);      // by a key or a click
    void sourceHeaderClicked(int64_t source);
    void verb(SearchRowVerbs::Verb verb, int64_t index);
    std::optional<search::HostDragTrack> dragTrack(int64_t index) const;

    // A panel that shows the Browser.
    bool canGoBack() const { return m_session && m_session->browserHoldsShow(); }
    void goBack();
    bool showOtherSource(int delta, bool keepFocus);   // Right (+1), Left (-1); keepFocus: another panel than the embedded one

    // A link or a Go to item in any panel.
    void navigate(const BrowserLinks::Navigation &navigation);
    // Its page was asked for and no Browser panel came up, and the user hasn't seen it since (K6).
    bool pageUnanswered();

    // --- As it is now ---

    bool covered() const { return m_covered; }
    bool navigating() const { return m_navigating; }
    const search::HostSession *session() const { return m_session.get(); }
    const std::vector<SearchSession::LayoutItem> &items() const { return m_layout; }
    const InstantSettle &settle() const { return m_settle; }
    bool settleOwed() const { return m_settleOwed; }
    uint64_t browserInputs() const { return m_browserInput; }

private:
    // What a [Turn On Browsing] replays once Browsing is on (U2-2's Return, U3-1 P4's row verbs): the field's text when it
    // asked, and for a result item its place, its row's id and the verb. Replayed only while the text is the same, and for
    // an item, while the same place holds a usable item with that id.
    struct PendingAction {
        std::string text;
        bool item = false;  // a verb on a result item; else Return in the field
        SearchSession::LayoutItem at;
        std::string rowId;  // the row's; "" for Show all
        SearchRowVerbs::Verb verb = SearchRowVerbs::Verb::Return;
    };

    // Where a Show was asked from (S43): where Back goes while the Browser holds it. The row's place and id for a result
    // row's Show; none for Return and Show all.
    struct ShowOrigin {
        uint64_t edits = 0;  // the text changes before it
        std::optional<size_t> source;  // whose whole result it is, Return's, Show all's or a settle's: Left and Right in the
                                       // Browser go from it (S46)
        std::optional<SearchSession::LayoutItem> row;
        std::string rowId;
    };

    // S52: a Show of this element's, by its generation, so that Backspace works for one that Back in the Browser brings back.
    struct PastShow {
        uint64_t generation = 0;
        ShowOrigin from;
    };

    bool embedsBrowser() const { return m_params.browser == SearchBrowser::Embedded; }
    std::string normalizedText() { return LocalQuery::normalize(m_view.fieldText()); }
    search::HostSession &openedSession();
    std::shared_ptr<search::HostSession> openSession();
    std::function<void()> later(SearchElementView::Turn turn, std::function<void()> body);

    void showStyle();
    void readSearchSettings();
    void reopenSession();

    void queueRefresh();
    void refresh();
    void applyCover();
    void refreshResults();
    void refreshStrip();
    void setNotice(const std::string &words, const char *action = "", int64_t tag = kNoticeTag);
    void showBrowsingPrompt();

    void showEnded(search::ShowOutcome outcome, const std::string &message, uint64_t token);
    void verbEnded(search::ShowOutcome outcome, const std::string &message, uint64_t token, bool shows);
    uint64_t beginShow();
    void armSpinner(uint64_t token);
    void replay(const PendingAction &pending);
    std::string rowIdOf(const SearchSession::LayoutItem &item) const;
    int64_t usableIndexOf(const SearchSession::LayoutItem &at, const std::string &rowId) const;
    bool validIndex(int64_t index) const { return index >= 0 && static_cast<uint64_t>(index) < m_layout.size(); }
    bool focusBrowser(bool atFirstItem);

    InstantConditions instantConditions();
    void followInstant(bool edited);
    void scheduleSettle();
    void runSettle();
    void settleEnded(search::ShowOutcome outcome, uint64_t token);
    void noteSettled();
    void cancelSettle();
    void leaveBrowserToUser();
    void noteTyping();
    void stopWatchingInput();

    size_t visibleSources() const;
    void downToTracks();
    bool focusFirstRow();
    bool tracksFromField(bool tab);
    void markSource(size_t source, bool chosen);
    void markMoved();
    void markStepped();
    bool canShowOtherSource() const;

    void dropNavigation();
    void forgetNavigation();
    void noteShownFrom(ShowOrigin from);
    void navigationEnded(search::ShowOutcome outcome, std::optional<size_t> place, const std::string &message, uint64_t token);

    const SearchHostParams m_params;
    SearchElementView &m_view;
    SearchElementHost &m_host;
    Executor &m_executor;
    SettingsStore &m_settings;
    bool m_loaded = false;

    std::shared_ptr<search::HostSession> m_session;  // opened at the first character typed
    std::optional<SearchStripLine> m_notice;  // what the last Return came to, or the prompt; cleared by the next change
    bool m_noticeOfNavigation = false;        // it is another source's word on a navigation (S50): the next one clears it
    std::optional<PendingAction> m_pending;   // what a [Turn On Browsing] replays; none when nothing waits
    uint64_t m_showToken = 0;                 // the Return whose outcome is awaited; any change moves it on
    uint64_t m_edits = 0;                     // text changes so far; a Show moves the focus only if none came after its Return
    uint64_t m_editsAtReturn = 0;
    bool m_spinnerDue = false;

    // Back to the results (S43).
    ShowOrigin m_askedFrom;           // the Show whose outcome is awaited
    ShowOrigin m_shownFrom;           // the Show the session's hold is for
    std::vector<PastShow> m_pastShows;  // it and those before, newest last, as many as Back can bring back (S52)
    bool m_showKeepsFocus = false;    // the Show awaited came from a Browser panel's arrow, which keeps the focus (S46)
    bool m_markFromBrowser = false;   // the mark was last moved by such an arrow, so the next goes on from it
    SourceWalk m_walk;                // Down through the sources in the field (S49)
    DeleteRepeats m_deleteRepeats;    // the held Backspace's repeats after a Back
    bool m_watchingKeys = false;      // while they may come

    // The search mode (S43, K2).
    SearchMode m_mode = SearchMode::Preview;  // search_mode as last read
    InstantConditions m_instant;              // as last read (followInstant); Preview's read nothing
    InstantHits m_lastHits = InstantHits::Pending;  // the last count that came, while the next one is awaited
    std::optional<size_t> m_instantSource;    // the marked source, as last read
    InstantSettle m_settle;
    bool m_settleOwed = false;                // a settle is asked for and waits for a composition to end
    bool m_typing = false;                    // an edit came less than kInstantShowDelayMs ago, with no Down since
    uint64_t m_settledEdits = 0;              // the text (m_edits) and the source whose settle or Show came last
    std::optional<size_t> m_settledSource;    // none before one
    uint64_t m_browserInput = 0;              // mouse-downs and key-downs in a panel showing the Browser so far, and navigations
    bool m_watchingInput = false;             // in Instant, and while a navigation runs

    // Go to the album or artist (S43, K6).
    bool m_navigating = false;                // a navigation's outcome is awaited
    bool m_navigatingFromBrowser = false;     // it came from a panel showing the Browser
    bool m_pageUnanswered = false;            // pageUnanswered()'s, until the element is next seen

    // The results and their cover (U3-1 P3).
    std::vector<SearchSession::LayoutItem> m_layout;          // what the results show, item for item
    std::optional<SearchSession::LayoutItem> m_focusedItem;  // the selected row's, while it is
    std::string m_dismissedText;   // normalized: the text whose results a Return dismissed (SearchElementPolicy.h)
    std::string m_returnText;      // normalized: the text of the Return whose outcome is awaited
    bool m_covered = false;        // the results show, as last applied
    bool m_refreshQueued = false;  // a refresh is due this turn
    bool m_coverQueued = false;    // the cover is read again this turn

    // Each waits for its latest only: an earlier one would find its token or its text old.
    TimerToken m_settleTimer, m_typingTimer, m_spinnerTimer;
    LifeToken m_life;  // last, so that nothing still out reaches a model on its way out
};

JL_COMPONENT_END
