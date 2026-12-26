//
//  SearchElementModel.cpp
//  foo_simplaylist_mac
//

#include "SearchElementModel.h"

#include "BrowsingPrefs.h"
#include "HostText.h"
#include "SearchField.h"
#include "SettingsReader.h"
#include "common/Text.h"

#include <utility>

JL_COMPONENT_BEGIN(simplaylist)

using search::HostLine;
using search::HostNavigation;
using search::HostSession;
using search::ShowOutcome;
using Moment = SearchElementView::Moment;
using Turn = SearchElementView::Turn;

namespace {

constexpr Millis kSpinnerDelay{150};  // design 3.2: the spinner shows when a Show's resolve takes longer
constexpr Millis kInstantDelay{kInstantShowDelayMs};

constexpr const char *kNoBrowserPanelText = "Results went to the Browser playlist. This layout has no Browser panel.";
constexpr const char *kShowRefusedText = "The Browser playlist couldn't take the results";

// The same item of a later layout: a row by source, section and slot; another item by type and source.
bool sameItem(const SearchSession::LayoutItem &a, const SearchSession::LayoutItem &b) {
    if (a.type != b.type || a.source != b.source) return false;
    return a.type != SearchSession::ItemType::Row || (a.section == b.section && a.slot == b.slot);
}

// Whether the text has enough characters for a settle.
bool longEnough(const std::string &typed) { return SearchFieldModel::hasCharacters(typed, kInstantMinChars); }

bool browserHasIt(ShowOutcome outcome) { return outcome == ShowOutcome::Shown || outcome == ShowOutcome::Held; }

}  // namespace

SearchElementModel::SearchElementModel(const SearchHostParams &params, SearchElementView &view, SearchElementHost &host,
                                       Executor &executor, SettingsStore &settings)
    : m_params(params), m_view(view), m_host(host), m_executor(executor), m_settings(settings) {}

void SearchElementModel::loaded() {
    m_loaded = true;
    showStyle();
    readSearchSettings();
    refresh();
}

// Nothing once the element is gone.
std::function<void()> SearchElementModel::later(Turn turn, std::function<void()> body) {
    return m_life.guard([this, turn, body = std::move(body)] { m_view.turn(turn, body); });
}

std::shared_ptr<HostSession> SearchElementModel::openSession() {
    return m_host.open(m_life.guard([this] { queueRefresh(); }));
}

HostSession &SearchElementModel::openedSession() {
    if (!m_session) m_session = openSession();
    return *m_session;
}

// --- The settings ---

// The lit icon: the style the Browser's panels show it in, the search view's or, while it holds one, a radio's (S50), Main's
// while that is "Same as Playlists" (KindStyle.h's kindShownStyle). Reads the two keys; writes nothing.
void SearchElementModel::showStyle() {
    if (!m_loaded || m_params.panel.style) return;
    m_view.setLitStyle(kindShownStyle(readKindStyle(m_settings, m_host.browserKind()),
                                      static_cast<int64_t>(readDisplayStyle(m_settings))));
}

void SearchElementModel::settingsChanged() {
    showStyle();
    readSearchSettings();
}

// search_mode and search_split_local as stored (S43; U3-1 P6): the menu's check marks, the mode followed from here on, and
// a session opened with the other split reopened.
void SearchElementModel::readSearchSettings() {
    if (!m_loaded) return;
    const SearchMode mode = readSearchMode(m_settings);
    const bool split = readSearchSplitLocal(m_settings);
    m_view.setStripMenu(searchStripMenu(mode, split));
    const bool modeChanged = mode != m_mode;
    m_mode = mode;
    if (mode == SearchMode::Instant) {
        if (!std::exchange(m_watchingInput, true)) m_view.watchInput(true);
    } else {
        stopWatchingInput();
    }
    if (m_session && m_session->splitLocal() != split) {
        reopenSession();
    } else if (modeChanged) {
        refresh();
    }
}

// Stored as Preferences stores them, so every element follows.
void SearchElementModel::menuChosen(SearchStripCommand command) {
    bool stored = false;
    switch (command) {
        case SearchStripCommand::Preview: stored = storeSearchMode(m_settings, SearchMode::Preview); break;
        case SearchStripCommand::Instant: stored = storeSearchMode(m_settings, SearchMode::Instant); break;
        case SearchStripCommand::SplitLocal: stored = storeSearchSplitLocal(m_settings, !readSearchSplitLocal(m_settings)); break;
        case SearchStripCommand::Preferences: m_view.openPreferences(); break;
        case SearchStripCommand::None: break;
    }
    if (stored) m_host.settingsChanged();
}

// A click stores the style in search_display_style, or radio_display_style while the Browser holds a radio, unless it is the
// one lit (searchStripKeyWrite), so every panel showing that kind folds it and the icons light from the stored value.
void SearchElementModel::styleClicked(int64_t style) {
    const PlaylistKind kind = m_host.browserKind();
    const std::optional<DisplayStyleKeyWrite> write = searchStripKeyWrite(
        kind, style, readKindStyle(m_settings, kind), static_cast<int64_t>(readDisplayStyle(m_settings)));
    if (write) {
        storeDisplayStyleKeyWrite(m_settings, *write);
        m_host.settingsChanged();
    }
    showStyle();
}

// A new session, the split as stored now, given the field's text before the old one closes: the host's sessions never
// reach none in between, so Local's corpus stays (SearchHost.h). The old session's Show, notice and replay go with it, and
// so do its focused row and the selection: the new session's generations start again, so a kept focus could match another
// row. Focus in the rows goes to the field, its text kept, as Up on the first row takes it. The Browser's hold stays, so
// Back still works, to the field (S43). A settle is cancelled with the old session, and the text gets another: the new
// session's sources are others, whatever their numbers.
void SearchElementModel::reopenSession() {
    m_walk.end();
    cancelSettle();
    m_instant = InstantConditions();
    m_instantSource.reset();
    m_settledSource.reset();
    std::shared_ptr<HostSession> next = openSession();
    const std::string typed = m_view.fieldText();
    if (!typed.empty()) next->setText(typed);
    if (m_session) next->takeHold(*m_session);
    m_shownFrom.row.reset();
    m_shownFrom.source.reset();  // the new session's sources are others (S46)
    for (PastShow &past : m_pastShows) {
        past.from.row.reset();
        past.from.source.reset();
    }
    m_session = std::move(next);
    setNotice("");
    m_pending.reset();
    m_showToken++;
    m_spinnerDue = false;
    forgetNavigation();  // it went with the old session
    m_focusedItem.reset();
    m_view.selectRow(-1);
    if (m_view.rowsFocused()) m_view.focusField();
    refresh();
}

// --- What shows ---

// The session's changes, coalesced: one refresh a turn of main, however many came (P2's second hop brings three).
void SearchElementModel::queueRefresh() {
    if (std::exchange(m_refreshQueued, true)) return;
    m_executor.postMain(later(Turn::Other, [this] {
        m_refreshQueued = false;
        refresh();
    }));
}

// Everything the session says, at once: the settle's next step, the results, the cover, the strip's lines, the places.
void SearchElementModel::refresh() {
    if (!m_loaded) return;
    m_view.refreshing([this] {
        const bool downWaits = m_settle.toBrowser();
        followInstant(false);
        refreshResults();
        applyCover();
        refreshStrip();
        // Down waited for a search that failed, so no settle comes: the Browser with its list. Over the ceiling the results
        // cover now, and the field keeps the focus.
        if (downWaits && m_settle.phase() == InstantSettle::Phase::None && !m_covered && m_view.fieldFocused()) {
            focusBrowser(!m_host.browserHasFocusItem());
        }
    });
}

// Focus may have moved: the field's editing began or ended, the rows took or gave up the focus. Where it is, is read a turn
// later, once the move is complete, so a move from the field to the rows doesn't uncover for a frame (U3-1 M3).
void SearchElementModel::focusMoved() {
    if (std::exchange(m_coverQueued, true)) return;
    m_executor.postMain(later(Turn::Cover, [this] {
        m_coverQueued = false;
        if (!m_view.fieldFocused()) m_walk.end();
        const bool instant = m_mode == SearchMode::Instant;
        if (instant) {
            // The focus in a panel showing the Browser is the user's doing while there is a settle or one is owed (S43): the
            // element's own moves there come when none is. A running one's write is dropped, as by a key there.
            if ((m_settle.phase() != InstantSettle::Phase::None || m_settleOwed) && m_view.focusInBrowserPanel()) {
                if (m_browserInput == m_settle.input()) m_browserInput++;
                leaveBrowserToUser();
            }
            followInstant(false);
        }
        applyCover();
        if (instant) refreshStrip();
    }));
}

// The cover rule (SearchElementPolicy.h's resultsShown) as things are now. Not shown while the Browser fills as the user
// types (S43's instantUncovered, by the conditions as followInstant last read them).
void SearchElementModel::applyCover() {
    if (!m_loaded) return;
    const bool focus = m_view.fieldFocused() || m_view.rowsFocused();
    const bool shown = !instantUncovered(m_instant, m_lastHits, m_covered, !m_typing) &&
                       resultsShown(focus, normalizedText(), m_dismissedText, m_session && m_session->hasSomethingToShow());
    if (!shown && m_view.rowsFocused()) m_view.focusField();
    if (shown && !m_covered) m_view.moment(Moment::Covers);
    m_covered = shown;
    m_view.showResults(shown);
}

// The results from the session's layout: each item's row copied for drawing; the focused row kept while it is still usable,
// else focus goes to the field, text kept (D21).
void SearchElementModel::refreshResults() {
    m_layout = m_session && !m_view.fieldText().empty() ? m_session->layout() : std::vector<SearchSession::LayoutItem>();
    std::vector<SearchResultItem> items;
    items.reserve(m_layout.size());
    int64_t focusedAt = -1;
    for (const SearchSession::LayoutItem &layout : m_layout) {
        if (m_focusedItem && sameItem(*m_focusedItem, layout)) focusedAt = static_cast<int64_t>(items.size());
        const bool isRow = layout.type == SearchSession::ItemType::Row;
        items.push_back(searchResultItem(layout, isRow ? m_session->rowAt(layout) : std::nullopt));
    }
    m_view.setItems(std::move(items));
    if (!m_focusedItem) return;
    if (focusedAt >= 0 && m_session && m_session->stillUsable(*m_focusedItem)) {
        m_view.selectRow(focusedAt);
        return;
    }
    m_focusedItem.reset();
    m_view.selectRow(-1);
    if (m_view.rowsFocused()) m_view.focusField();
}

void SearchElementModel::refreshStrip() {
    if (!m_loaded) return;
    std::vector<SearchStripLine> lines;
    if (m_view.fieldText().empty()) {
        const bool fills = m_mode == SearchMode::Instant && m_host.browsingOn() &&
                           (embedsBrowser() || m_view.browserPanelVisible());
        lines.push_back({.text = SearchSession::emptyFieldText(fills), .tag = kNoticeTag});
    } else if (m_session) {
        for (size_t source = 0; source < m_session->sourceCount(); source++) {
            HostLine line = m_session->line(source, instantOverCeiling(m_instant));
            if (!line.visible) continue;
            lines.push_back({.text = std::move(line.text),
                             .action = std::move(line.action),
                             .tag = static_cast<int64_t>(source),
                             .lit = line.marked,
                             .toolTip = m_session->sourceNote(source)});
        }
        if (lines.size() == 1) lines[0].lit = false;  // one source: nothing to tell apart
    }
    if (m_notice) lines.push_back(*m_notice);
    m_view.setStrip(std::move(lines), m_spinnerDue && m_session && m_session->showing());
}

// words: a source's or the element's own; empty or no text at all, and there is no notice.
void SearchElementModel::setNotice(const std::string &words, const char *action, int64_t tag) {
    m_noticeOfNavigation = false;
    m_notice.reset();
    const std::string readable = readHostText(words.c_str()).value_or("");
    if (!readable.empty()) m_notice = SearchStripLine{.text = readable, .action = action, .tag = tag};
}

// Design 3.2 (U2-2): BrowsingPrefs.h's words. The first button stores the mode as Preferences' checkbox does.
void SearchElementModel::showBrowsingPrompt() {
    m_notice = SearchStripLine{.text = kSearchBrowsingPrompt,
                               .action = kTurnOnBrowsingTitle,
                               .tag = kTurnOnTag,
                               .secondAction = kNotNowTitle,
                               .secondTag = kNotNowTag,
                               .prompt = true};
}

// --- The search mode (S43, K2) ---

InstantConditions SearchElementModel::instantConditions() {
    InstantConditions now;
    now.mode = m_mode;
    if (m_mode != SearchMode::Instant) return now;  // Preview asks nothing more
    now.browsingOn = m_host.browsingOn();
    now.elementVisible = m_view.onScreen();
    now.browserVisible = m_view.browserPanelVisible();
    now.rowsFocused = m_view.rowsFocused();
    now.localMarked = m_session && m_session->localMarked();
    if (now.localMarked) now.hits = m_session->markedHits();
    return now;
}

// S43's conditions read again: at each key, delivery, focus change and marked source, and when the mode, the split or
// Browsing changes. While Instant doesn't apply there is no settle. An edit asks for one; so does Instant starting to
// apply, or another source marked, for a text and source whose own hasn't come yet. It is scheduled once no text is being
// composed, and a due one runs as soon as the marked source's count is in.
void SearchElementModel::followInstant(bool edited) {
    const bool applied = instantApplies(m_instant) && m_instantSource.has_value();
    m_instant = instantConditions();
    if (!instantPossible(m_instant)) {
        m_lastHits = InstantHits::Pending;
    } else if (m_instant.hits != InstantHits::Pending) {
        m_lastHits = m_instant.hits;
    }
    if (!instantApplies(m_instant)) {
        m_instantSource.reset();
        cancelSettle();
        return;
    }
    const std::optional<size_t> source = m_session->markedSource();
    const bool moved = !applied || source != m_instantSource;
    m_instantSource = source;
    const bool composing = m_view.composing();
    if (edited || moved) {
        cancelSettle();
        m_settleOwed = !(m_settledSource == source && m_settledEdits == m_edits);
    } else if (composing && m_settle.pending()) {
        cancelSettle();
        m_settleOwed = true;
    }
    if (composing) return;
    if (std::exchange(m_settleOwed, false) && longEnough(m_view.fieldText())) scheduleSettle();
    if (m_settle.phase() == InstantSettle::Phase::Due && m_instant.hits == InstantHits::Under) runSettle();
}

void SearchElementModel::scheduleSettle() {
    const uint64_t token = m_settle.schedule(m_browserInput);
    m_settleTimer = m_executor.after(kInstantDelay, later(Turn::Settle, [this, token] {
        if (m_settle.timer(token)) refresh();
    }));
}

// The Browser filled with the marked source's tracks, the focus where it is. Its write is dropped once the user acted in a
// panel showing the Browser, so a click never meets a list that changed under it: the write comes on main, between events.
void SearchElementModel::runSettle() {
    const uint64_t token = m_settle.run();
    m_view.moment(Moment::SettleStarts);
    auto ask = m_life.guard([this, input = m_settle.input()](bool &wanted) { wanted = m_browserInput == input; });
    m_session->settle(
        [ask]() mutable {
            bool wanted = false;
            ask(wanted);
            return wanted;
        },
        m_life.guard([this, token](ShowOutcome outcome, const std::string &) {
            m_view.turn(Turn::Other, [&] { settleEnded(outcome, token); });
        }));
    m_view.moment(Moment::SettleRuns);
}

// An edit in Instant: results over the ceiling come kInstantShowDelayMs after the last one (instantUncovered).
void SearchElementModel::noteTyping() {
    m_typing = true;
    m_typingTimer = m_executor.after(kInstantDelay, later(Turn::Cover, [this, edit = m_edits] {
        if (m_edits != edit) return;
        m_typing = false;
        applyCover();
    }));
}

// A settle's outcome: no notice, as the source's line says what it found. Down waited for it: the Browser takes the focus
// at its first row, or with its list when nothing was written; not once the user took the focus elsewhere.
void SearchElementModel::settleEnded(ShowOutcome outcome, uint64_t token) {
    const std::optional<bool> toBrowser = m_settle.landed(token);
    if (!toBrowser) return;
    m_view.moment(Moment::SettleLands);
    noteSettled();
    if (browserHasIt(outcome)) noteShownFrom({m_edits, m_session ? m_session->markedSource() : std::nullopt, std::nullopt, ""});
    if (*toBrowser && m_view.fieldFocused()) focusBrowser(outcome == ShowOutcome::Shown || !m_host.browserHasFocusItem());
    refresh();
}

// The text's settle or Show for the marked source came, or the user took the Browser over: only an edit or another source
// asks for the next one.
void SearchElementModel::noteSettled() {
    m_settledEdits = m_edits;
    m_settledSource = m_session ? m_session->markedSource() : std::nullopt;
}

// The settle, pending or running, is over with nothing written. A Return that took a running one over keeps it.
void SearchElementModel::cancelSettle() {
    m_settle.cancel();
    m_settleOwed = false;
    if (m_session) m_session->cancelSettle();
}

// The user acted in a panel showing the Browser: a settle pending, or owed after a composition, is cancelled. A running
// one's write is dropped when it comes (runSettle).
void SearchElementModel::leaveBrowserToUser() {
    if (!m_settle.pending() && !m_settleOwed) return;
    cancelSettle();
    noteSettled();
}

void SearchElementModel::stopWatchingInput() {
    if (!m_watchingInput || m_mode == SearchMode::Instant || m_navigating) return;
    m_watchingInput = false;
    m_view.watchInput(false);
}

// Counted when it goes to a panel showing the Browser: in Instant always, and in either mode while a navigation runs, which
// some of them drop.
void SearchElementModel::inputSeen(const std::function<bool()> &inBrowserPanel) {
    if (m_navigating && !m_navigatingFromBrowser) dropNavigation();
    if (!inBrowserPanel()) return;
    m_browserInput++;
    leaveBrowserToUser();
}

// --- The field ---

void SearchElementModel::textChanged() {
    m_walk.end();
    setNotice("");
    m_pending.reset();
    m_edits++;
    const std::string typed = m_view.fieldText();
    m_dismissedText = dismissedAfterEdit(m_dismissedText, LocalQuery::normalize(typed));
    cancelSettle();
    if (m_session || !typed.empty()) openedSession().setText(typed);
    // The host cancels a Show only when the query changes (a trailing space doesn't); a Show it keeps still reports.
    if (!(m_session && m_session->showing())) {
        m_showToken++;
        m_spinnerDue = false;
        forgetNavigation();
    }
    if (m_mode == SearchMode::Instant) noteTyping();
    followInstant(true);
    refresh();
}

// Down or Up in the field (S49, SourceWalk.h): the mark to the source after or before, or Down on to the tracks. In
// Instant the source stepped to settles after the pause, as with Right and Left.
bool SearchElementModel::step(int delta, SourceKey key) {
    switch (m_walk.key(delta, key, visibleSources(), m_session.get())) {
        case SourceMove::AppKit: return false;
        case SourceMove::Nothing: return true;
        case SourceMove::Stepped: markStepped(); return true;
        case SourceMove::Tracks: downToTracks(); return true;
    }
    return false;
}

// Straight to the marked source's tracks, the walk over and its mark kept.
bool SearchElementModel::tab() {
    m_walk.end();
    return tracksFromField(true);
}

// Down past the last source. Where the results show, the first row of the source marked before the walk, or the first there
// is; the row marks its source as any row does (S46). With none usable yet the field keeps the focus and the walk goes on.
// Otherwise the Browser as it is, and the mark from before
// the walk is back with nothing written for it. In Instant, a source whose settle hasn't come was only passed over: the
// mark goes back first, and the Browser is that one's.
void SearchElementModel::downToTracks() {
    if (!m_walk.walking()) {
        tracksFromField(false);
        return;
    }
    m_typing = false;
    followInstant(false);
    applyCover();
    const bool applies = instantApplies(m_instant);
    if (m_covered) {
        const SourceWalk walk = m_walk;
        SearchSession::Mark last = m_session->mark();
        m_walk.putBack(*m_session);
        if (focusFirstRow()) return;
        m_session->putBackMark(std::move(last));
        m_walk = walk;
        if (!applies) return;
    }
    if (!embedsBrowser()) return;  // nowhere to go: the mark stays
    const bool settled = m_settle.phase() == InstantSettle::Phase::None && !m_settleOwed && m_settledEdits == m_edits &&
                         (!applies || m_settledSource == m_session->markedSource());
    const bool shown = m_mode != SearchMode::Instant || settled;
    if (shown) tracksFromField(false);
    m_walk.putBack(*m_session);
    if (shown && m_mode == SearchMode::Instant) noteSettled();
    markMoved();
    if (!shown) tracksFromField(false);
}

bool SearchElementModel::focusFirstRow() {
    return m_view.selectFirstRow(static_cast<int64_t>(m_session->markedSource().value_or(0))) && m_view.focusRows();
}

// From the field to the tracks: into the first usable row while the results show; with none yet, the field keeps focus.
// While the Browser fills as the user types, the Browser at its first row, once a settle pending or running has landed: a
// pending one runs now (S43). Otherwise, and while the marked source isn't ready, so no settle can land, the embedded Browser as
// before U3 (S34). Whether the focus moved, or moves once a settle has landed. Tab doesn't go to a Browser with no tracks,
// where no key would lead back (S49).
bool SearchElementModel::tracksFromField(bool tab) {
    m_typing = false;  // results that wait for a pause come now
    followInstant(false);
    applyCover();
    if (m_covered) {
        if (focusFirstRow()) return true;
        if (!instantApplies(m_instant)) return false;
    }
    const bool fills = instantApplies(m_instant) && m_session->markedReady();
    if (fills && m_settle.down()) {
        followInstant(false);
        return true;
    }
    if (tab && !m_host.browserHasTracks()) return false;
    return focusBrowser(fills && !m_host.browserHasFocusItem());
}

// The embedded Browser takes the focus; after a Show, at its first item. Whether it did.
bool SearchElementModel::focusBrowser(bool atFirstItem) {
    if (!embedsBrowser()) return false;
    if (atFirstItem) m_host.focusFirstInBrowser();
    return m_view.focusBrowser();
}

// --- The sources ---

// Right and Left in the field at the text's end (S46): the mark to the next source or the one before; false at the ends.
bool SearchElementModel::moveMark(int delta) {
    m_walk.end();
    if (!m_session || !m_session->moveMark(delta)) return false;
    markStepped();
    return true;
}

// The mark moved by a key in the field.
void SearchElementModel::markStepped() {
    markMoved();
    if (m_mode == SearchMode::Instant) applyCover();
    m_view.announceLitLine();
}

// A source marked, by a click or as one of its rows is selected. The results stay as they are: hidden
// here, they would leave the second press of a double-click to the Browser under them, which plays a track. A header's
// source fills the Browser at its settle, which uncovers it; a row's not while the focus is in the rows (instantApplies).
void SearchElementModel::markSource(size_t source, bool chosen) {
    if (!m_session) return;
    m_walk.end();
    m_session->markSource(source, chosen);
    markMoved();
}

void SearchElementModel::markMoved() {
    m_markFromBrowser = false;
    if (m_mode == SearchMode::Instant) followInstant(false);
    refreshStrip();
}

// How many sources have a line for the text; 0 with none.
size_t SearchElementModel::visibleSources() const {
    size_t visible = 0;
    for (size_t source = 0; m_session && source < m_session->sourceCount(); source++) {
        if (m_session->line(source).visible) visible++;
    }
    return visible;
}

// A click on a source's line (S46): that source's results where another's are, or the field with that source marked, so
// Return shows it. In Instant its settle fills the Browser (S43).
void SearchElementModel::sourceClicked(int64_t source) {
    const bool shows = canShowOtherSource();
    if (source >= 0) markSource(static_cast<size_t>(source), true);
    if (m_mode == SearchMode::Instant) applyCover();
    // A settle comes only from kInstantMinChars characters on.
    const bool settles = instantApplies(m_instant) && longEnough(m_view.fieldText());
    if (shows && !settles) {
        returnPressed();
    } else {
        leaveRows();
    }
}

// A click on a source's header in the results: marked, and the field has the focus, so Return shows it (S46). In Instant
// the focus stays, as below.
void SearchElementModel::sourceHeaderClicked(int64_t source) {
    if (source >= 0) markSource(static_cast<size_t>(source), true);
    if (m_mode != SearchMode::Instant) leaveRows();
}

// Whether the Browser shows what a source's Return, Show all or settle put there for the text as it is, uncovered, and
// there is another source to show instead (S46).
bool SearchElementModel::canShowOtherSource() const {
    if (m_covered || !m_shownFrom.source || m_shownFrom.edits != m_edits || !canGoBack()) return false;
    return visibleSources() > 1;
}

// Left and Right in a panel showing the Browser (S46): the source before or after, shown as Return shows it. At the ends the
// key is taken and nothing is done.
bool SearchElementModel::showOtherSource(int delta, bool keepFocus) {
    if (!canShowOtherSource()) return false;
    // From the source shown, wherever the field's mark went since; or on from the last arrow's, which may have had nothing
    // to show.
    if (!m_markFromBrowser) m_session->markSource(*m_shownFrom.source);
    if (m_session->moveMark(delta)) {
        returnPressed();
        m_showKeepsFocus = keepFocus;
    } else {
        refreshStrip();
    }
    m_markFromBrowser = true;
    return true;
}

// --- The results ---

void SearchElementModel::leaveRows() {
    m_focusedItem.reset();
    m_view.selectRow(-1);
    m_view.focusField();
}

// The mark follows the row's source.
void SearchElementModel::rowSelected(int64_t index) {
    if (!validIndex(index)) return;
    m_focusedItem = m_layout[static_cast<size_t>(index)];
    markSource(m_focusedItem->source, false);
}

// A track's or playable mix's row alone: nothing for a container, a stale row or Show all, which can't be dragged (D26).
std::optional<search::HostDragTrack> SearchElementModel::dragTrack(int64_t index) const {
    if (!m_session || !validIndex(index)) return std::nullopt;
    return m_session->dragTrack(m_layout[static_cast<size_t>(index)]);
}

// The id of an item's row; "" for one with none.
std::string SearchElementModel::rowIdOf(const SearchSession::LayoutItem &item) const {
    const std::optional<SearchSession::RowData> row = m_session ? m_session->rowAt(item) : std::nullopt;
    return row ? row->id : std::string();
}

// Where the results show an earlier layout's item now: at its place, usable and with the same row id; -1 otherwise.
int64_t SearchElementModel::usableIndexOf(const SearchSession::LayoutItem &at, const std::string &rowId) const {
    for (size_t i = 0; i < m_layout.size(); i++) {
        if (!sameItem(m_layout[i], at) || !SearchSession::usable(m_layout[i])) continue;
        return rowIdOf(m_layout[i]) == rowId ? static_cast<int64_t>(i) : -1;
    }
    return -1;
}

// --- Return and the verbs ---

void SearchElementModel::returnPressed() {
    m_walk.end();
    const std::string typed = m_view.fieldText();
    if (text::trim(typed).empty()) return;  // an empty Return writes nothing
    if (!m_host.browsingOn()) {
        // Nothing is resolved or written while Browsing is off: the prompt asks first (design 3.2, 4.2).
        m_pending = PendingAction{.text = typed};
        showBrowsingPrompt();
        refreshStrip();
        return;
    }
    setNotice("");
    // This Show is the settle's: a pending one has no more to do, and the session hands a running one over (S43).
    m_settle.cancel();
    m_settleOwed = false;
    m_askedFrom = {m_edits, openedSession().markedSource(), std::nullopt, ""};
    m_showKeepsFocus = false;
    const uint64_t token = beginShow();
    m_session->returnPressed(m_life.guard([this, token](ShowOutcome outcome, const std::string &message) {
        m_view.turn(Turn::Other, [&] { showEnded(outcome, message, token); });
    }));
    armSpinner(token);
    refreshStrip();
}

// The token that the outcome has to bring back.
uint64_t SearchElementModel::beginShow() {
    m_returnText = normalizedText();
    m_editsAtReturn = m_edits;
    m_spinnerDue = false;
    forgetNavigation();
    return ++m_showToken;
}

// The strip's spinner, if the outcome token waits for hasn't come within kSpinnerDelay.
void SearchElementModel::armSpinner(uint64_t token) {
    m_spinnerTimer = m_executor.after(kSpinnerDelay, later(Turn::Other, [this, token] {
        if (m_showToken != token) return;
        m_spinnerDue = true;
        refreshStrip();
    }));
}

// A verb on a usable result item (design 3.3, U3-1 P4): SearchRowVerbs.h's plan through the session. Nothing to do
// beeps; Browsing off shows its prompt, the verb kept for [Turn On Browsing]; Show all is Return in the field for its
// source; the rest the session does.
void SearchElementModel::verb(SearchRowVerbs::Verb verb, int64_t index) {
    if (!m_session || !validIndex(index)) return;
    const SearchSession::LayoutItem item = m_layout[static_cast<size_t>(index)];
    const SearchRowVerbs::Plan plan = m_session->verbPlan(item, verb);
    switch (plan.action) {
        case SearchRowVerbs::Action::None:
            m_view.beep();
            return;
        case SearchRowVerbs::Action::Prompt:
            m_pending = PendingAction{m_view.fieldText(), true, item, rowIdOf(item), verb};
            showBrowsingPrompt();
            refreshStrip();
            return;
        case SearchRowVerbs::Action::ShowAll:
            markSource(item.source, false);
            if (m_mode == SearchMode::Instant) applyCover();
            returnPressed();
            return;
        default:
            break;
    }
    setNotice("");
    const bool shows = SearchRowVerbs::shows(plan.action);
    if (shows) cancelSettle();  // the row's Show is what the user asked for: no settle replaces it
    m_askedFrom = {m_edits, std::nullopt, item, rowIdOf(item)};
    const uint64_t token = beginShow();
    m_session->rowVerb(item, verb, m_life.guard([this, token, shows](ShowOutcome outcome, const std::string &message) {
        m_view.turn(Turn::Other, [&] { verbEnded(outcome, message, token, shows); });
    }));
    armSpinner(token);
    refreshStrip();
}

// A verb's outcome. A Show's is Return's (showEnded): the results uncover and the Browser takes focus at its first item,
// or S34's notice when no panel shows the Browser (D23). Play and Queue leave the focus and the cover as they are; a
// failure, or what was skipped, goes to the notice.
void SearchElementModel::verbEnded(ShowOutcome outcome, const std::string &message, uint64_t token, bool shows) {
    if (token != m_showToken) return;
    if (shows) {
        showEnded(outcome, message, token);
        return;
    }
    m_showToken++;
    m_spinnerDue = false;
    if (outcome == ShowOutcome::Refused) {
        if (m_host.browsingOn()) {
            setNotice(message);
            if (!m_notice) setNotice(kShowRefusedText);
        } else {
            showBrowsingPrompt();
        }
    } else if (outcome != ShowOutcome::Nothing) {
        setNotice(message);  // Played and Queued: empty, or what the source skipped
    }
    refresh();
}

void SearchElementModel::showEnded(ShowOutcome outcome, const std::string &message, uint64_t token) {
    if (token != m_showToken) return;
    m_showToken++;
    m_spinnerDue = false;
    // Every outcome dismisses the Return's results, so the Browser shows what the Show put there, and is uncovered
    // before it takes focus (U3-1 D6); Browsing's prompt, when a refusal turns out to be Browsing off, isn't an outcome.
    if (!(outcome == ShowOutcome::Refused && !m_host.browsingOn())) {
        m_dismissedText = m_returnText;
        m_focusedItem.reset();
        m_view.selectRow(-1);
        applyCover();
        if (m_edits == m_editsAtReturn) noteSettled();
    }
    if (browserHasIt(outcome)) {
        noteShownFrom(m_askedFrom);
        if (embedsBrowser()) {
            // A key typed after the Return (a trailing space keeps the Show) stays in the field: in the Browser, Space
            // would play and Q queue. A Show the Browser held already leaves its focus where it is (S43).
            if (m_edits == m_editsAtReturn) {
                const bool first = outcome == ShowOutcome::Shown || !m_host.browserHasFocusItem();
                if (!m_showKeepsFocus) {
                    focusBrowser(first);
                } else if (first) {
                    m_host.focusFirstInBrowser();
                }
            }
            setNotice(message);  // empty: the strip's own lines again
        } else if (!m_view.browserPanelVisible()) {
            setNotice(kNoBrowserPanelText, kCopyBrowserLineTitle, kCopyLineTag);
        } else {
            setNotice(message);
        }
    } else if (outcome == ShowOutcome::Refused) {
        // Browsing turned off during the resolve, or the router refused: the Browser playlist is locked or missing.
        if (m_host.browsingOn()) {
            setNotice(kShowRefusedText);
        } else {
            showBrowsingPrompt();
        }
    } else if (outcome != ShowOutcome::Nothing) {
        setNotice(message);
    }
    refresh();
}

void SearchElementModel::stripButton(int64_t tag) {
    if (tag == kTurnOnTag) {
        // The Preferences card's own write (design 4.2): the key alone, then the router's hop applies it, which makes the
        // embedded Browser's playlist (D211); browsingApplied() replays what asked then, Return's Show or a row's verb.
        if (!m_pending) m_pending = PendingAction{.text = m_view.fieldText()};
        m_host.turnOnBrowsing();
    } else if (tag == kNotNowTag) {
        setNotice("");
        m_pending.reset();
        refreshStrip();
    } else if (tag == kCopyLineTag) {
        m_view.copyText(roleLayoutLine(PanelRole::Browser));
    } else if (tag >= 0 && m_session) {
        m_session->openSettings(static_cast<size_t>(tag));
    }
}

// Browsing's switch as the router applied it: what a [Turn On Browsing] was for, if the field still holds its text: the
// Return, or the row verb on the item at the same place with the same row id (U3-1 P4). A hop later, so every observer of
// the same event has run first: the embedded Browser's makes its playlist (D211).
void SearchElementModel::browsingApplied() {
    showStyle();  // off, the Browser holds no radio
    if (m_mode == SearchMode::Instant) refresh();
    if (!m_pending || !m_host.browsingOn()) return;
    m_executor.postMain(later(Turn::Other, [this, pending = *std::exchange(m_pending, std::nullopt)] {
        if (m_host.browsingOn() && pending.text == m_view.fieldText()) replay(pending);
    }));
}

void SearchElementModel::replay(const PendingAction &pending) {
    if (!pending.item) {
        returnPressed();
        return;
    }
    if (!m_session) return;
    refreshResults();
    const int64_t index = usableIndexOf(pending.at, pending.rowId);
    if (index >= 0) verb(pending.verb, index);
}

// --- Go to the album or artist (S43, K6) ---

bool SearchElementModel::pageUnanswered() {
    if (m_pageUnanswered && m_view.seen()) m_pageUnanswered = false;
    return m_pageUnanswered;
}

// A container Show by Local's key, in the
// session every other Show goes through; the field's text, its results and their dismissal stay. It is input in the
// Browser, so a settle pending is cancelled and a running one's write dropped, and so is its own write by any input there
// after it. From a panel that doesn't show the Browser any press or key in the app drops it, as it would otherwise change
// the page and take the focus from what the user went on to.
void SearchElementModel::navigate(const BrowserLinks::Navigation &navigation) {
    m_browserInput++;
    cancelSettle();
    if (m_noticeOfNavigation) setNotice("");
    noteSettled();
    const uint64_t token = ++m_showToken;
    m_spinnerDue = false;
    m_navigating = true;
    const bool fromBrowser = m_navigatingFromBrowser = navigation.fromBrowserPanel;
    if (!std::exchange(m_watchingInput, true)) m_view.watchInput(true);

    // One question to the element, false once it is gone.
    const auto asked = [this](std::function<bool()> question) {
        return [ask = m_life.guard([question = std::move(question)](bool &answer) { answer = question(); })]() mutable {
            bool answer = false;
            ask(answer);
            return answer;
        };
    };
    HostNavigation ask;
    ask.kind = navigation.kind == BrowserLinks::LinkKind::Album ? SearchSession::EntityKind::Album
                                                                : SearchSession::EntityKind::Artist;
    ask.key = navigation.target.key;
    ask.tag = navigation.tag;
    ask.label = navigation.target.label;
    ask.location = navigation.location;
    ask.subsong = navigation.subsong;
    ask.provider = navigation.provider;
    ask.relation = navigation.relation;
    const auto noInput = [this, input = m_browserInput] { return m_browserInput == input; };
    if (navigation.provider.empty()) {
        ask.wanted = asked(noInput);
        ask.browserVisible = asked([this, fromBrowser] { return fromBrowser || m_view.browserPanelVisible(); });
    } else {
        // Another source may take seconds (S50): by then something else may have been shown in the Browser, by any panel or
        // component, and the clicked panel may be gone or show another playlist.
        ask.wanted = asked([noInput, unchanged = m_host.browserUnchanged()] { return noInput() && unchanged(); });
        ask.browserVisible = asked([this, fromBrowser] {
            return fromBrowser ? m_view.browserOnScreen() : m_view.browserPanelVisible();
        });
    }
    ask.askForPage = m_life.guard([this] { m_view.askForPage(); });
    openedSession().navigate(std::move(ask), m_life.guard([this, token](ShowOutcome outcome, std::optional<size_t> place,
                                                                       const std::string &message) {
        m_view.turn(Turn::Other, [&] { navigationEnded(outcome, place, message, token); });
    }));
    armSpinner(token);
    refreshStrip();
    m_view.moment(Moment::NavigationRuns);
}

// Dropped in silence: the user went on to something else.
void SearchElementModel::dropNavigation() {
    if (m_session) m_session->cancelNavigation();
    m_showToken++;
    m_spinnerDue = false;
    forgetNavigation();
    refreshStrip();
}

// Over, or its session's Show is another's now. The input is watched a turn longer, as this may run inside inputSeen().
void SearchElementModel::forgetNavigation() {
    if (!std::exchange(m_navigating, false)) return;
    m_executor.postMain(later(Turn::Other, [this] { stopWatchingInput(); }));
}

// A navigation's outcome. The Browser's focus and selection go to the track it came from, or the first; the focus on
// screen to the embedded Browser, but a clicked panel that shows the Browser keeps it. Back goes to the field. Nothing
// found, no panel to show it in and a failure beep; one the user's own input dropped is silent. message, another source's
// (S50), is the strip's notice; after a failure the page that has it is asked for when it isn't on screen.
void SearchElementModel::navigationEnded(ShowOutcome outcome, std::optional<size_t> place, const std::string &message,
                                         uint64_t token) {
    if (token != m_showToken) return;
    const bool fromBrowser = m_navigatingFromBrowser;
    m_showToken++;
    m_spinnerDue = false;
    forgetNavigation();
    if (browserHasIt(outcome)) {
        noteShownFrom({m_edits, std::nullopt, std::nullopt, ""});
        m_host.selectInBrowser(place.value_or(0));
        if (!fromBrowser && embedsBrowser()) m_view.focusBrowser();
    } else if (outcome != ShowOutcome::Nothing) {
        if (outcome == ShowOutcome::NoPanel) m_pageUnanswered = true;
        m_view.beep();
    }
    if (!message.empty()) {
        setNotice(message);
        m_noticeOfNavigation = true;
        if (outcome == ShowOutcome::Failed && !m_view.seen()) m_view.askForPage();
    }
    refresh();
}

// --- Back in the Browser (S52) ---

// The Browser holds a Show of this element's, just written or held already: where it came from.
void SearchElementModel::noteShownFrom(ShowOrigin from) {
    m_shownFrom = std::move(from);
    const uint64_t generation = m_session ? m_session->heldGeneration() : 0;
    if (generation == 0) return;
    std::erase_if(m_pastShows, [&](const PastShow &past) { return past.generation == generation; });
    if (m_pastShows.size() == kBrowserHistoryMax) m_pastShows.erase(m_pastShows.begin());
    m_pastShows.push_back({generation, m_shownFrom});
}

// Clicked or pressed in any panel. It is input in the Browser, as a navigation is, so nothing that runs writes over the
// screen that is back. The session holds an earlier Show of this element's again.
void SearchElementModel::browserWentBack() {
    m_browserInput++;
    cancelSettle();
    noteSettled();
    m_markFromBrowser = false;
    if (m_session) m_session->dropShow();
    if (!(m_session && m_session->showing())) {
        m_showToken++;
        m_spinnerDue = false;
        forgetNavigation();
    }
    if (const uint64_t generation = m_session ? m_session->browserGeneration() : 0; generation != 0) {
        for (const PastShow &past : m_pastShows) {
            if (past.generation != generation) continue;
            m_session->takeBrowserHold();
            m_shownFrom = past.from;
            break;
        }
    }
    refreshStrip();
}

// --- Back to the results (S43) ---

// Backspace in a panel showing the Browser, while it holds this element's Show: the results cover again, the Browser as it
// is, and the focus goes where the Show came from (SearchElementPolicy.h's backTarget). The field takes the focus before
// the cover is read, as the cover needs it there or in the rows, and before a row takes it. An edit since the Show leaves
// the current text's results to cover, not the Show's.
void SearchElementModel::goBack() {
    if (!canGoBack()) return;
    m_deleteRepeats.back();
    if (!std::exchange(m_watchingKeys, true)) m_view.watchKeys(true);
    m_dismissedText.clear();
    m_view.focusField();
    refreshResults();
    applyCover();
    const int64_t row = m_covered && m_shownFrom.row ? usableIndexOf(*m_shownFrom.row, m_shownFrom.rowId) : -1;
    if (backTarget(true, m_shownFrom.row.has_value(), m_edits != m_shownFrom.edits, row >= 0) == BackTarget::Row) {
        m_view.selectRow(row);
        rowSelected(row);
        m_view.focusRows();
    }
    refreshStrip();
}

// The Backspace that went back may still be down, and its repeats would delete in the field: they are swallowed,
// wherever the focus is, until the first key event that isn't one (DeleteRepeats). The keys are watched a turn longer, but
// on if another Back came in between.
bool SearchElementModel::swallowsKey(bool down, bool deleteKey, bool repeat) {
    if (!m_deleteRepeats.swallowing()) return false;
    if (m_deleteRepeats.swallows(down, deleteKey, repeat)) return true;
    m_executor.postMain(later(Turn::Other, [this] {
        if (!m_watchingKeys || m_deleteRepeats.swallowing()) return;
        m_watchingKeys = false;
        m_view.watchKeys(false);
    }));
    return false;
}

JL_COMPONENT_END
