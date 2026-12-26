//
//  SearchOrderWorld.h
//  foo_simplaylist_mac
//
//  For the two tests that hold the search element to fixtures/search-order.txt, SearchElementModelTests.cpp and the Mac
//  component's Tests/JLSearchControllerOrderTests.mm: the record, a stand-in of the element's session, whose calls it writes
//  down, and what the session, the settings and the Browser answer. It defines HostSession's own functions, so one file of a
//  program includes it, and the program has no other SearchHost.
//

#pragma once

#include "simplaylist/ConfigKeys.h"
#include "simplaylist/KindStyle.h"
#include "simplaylist/LocalQuery.h"
#include "simplaylist/SearchElementPolicy.h"
#include "simplaylist/SearchHost.h"
#include "simplaylist/SearchRowVerbs.h"
#include "simplaylist/SearchSession.h"
#include "common/Settings.h"

#include <cstddef>
#include <cstdint>
#include <functional>
#include <memory>
#include <optional>
#include <string>
#include <utility>
#include <vector>

namespace order {

using namespace jl::simplaylist;

inline std::vector<std::string> g_trace;

inline void note(const std::string &line) { g_trace.push_back(line); }
inline void act(const std::string &line) { note("> " + line); }

// What a source's line has beside its text; the record has none of it.
struct LineExtras {
    bool hidden = false;
    std::string action, note;
};

struct World {
    SearchMode mode = SearchMode::Preview;
    bool split = false;
    bool browsing = true;
    bool browserVisible = true;
    size_t browserItems = 5;
    size_t browserFocus = SIZE_MAX;
    // What a session answers.
    std::vector<std::string> sources = {"Library", "Radio Hub"};
    std::vector<LineExtras> extras;  // by source; none for those past its end
    InstantHits hits = InstantHits::Under;
    bool ready = true;
    bool delivered = false;  // results have come for the text
    bool failed = false;     // and there is nothing to show
    bool holdsShow = false;
    uint64_t shows = 0, inBrowser = 0;  // the last Show's generation, and the one the Browser holds
    SearchRowVerbs::Action verbAction = SearchRowVerbs::Action::PlayList;
    int sessions = 0;
    bool elementVisible = true;
    // As elementVisible and browserVisible unless said otherwise.
    std::optional<bool> elementSeen, browserOnScreen;
    PlaylistKind kind = PlaylistKind::Search;  // the Browser's, and the style stored for it
    int64_t kindStyle = -1;
    uint64_t content = 0;                      // changes with what the Browser holds

    bool seen() const { return elementSeen.value_or(elementVisible); }
    bool onScreen() const { return browserOnScreen.value_or(browserVisible); }
    LineExtras extrasOf(size_t source) const { return source < extras.size() ? extras[source] : LineExtras(); }
};
inline World g_world;

}  // namespace order

namespace jl::simplaylist::search {

using order::g_world;
using order::note;
using SearchSession::ItemType;
using SearchSession::LayoutItem;
using SearchSession::Section;

struct HostSession::Impl {
    int number = 0;
    std::function<void()> changed;
    std::string text;
    SearchSession::Mark mark;
    bool holds = false;
    uint64_t held = 0;  // the Show's generation
    bool split = g_world.split;
    // The one Show, verb, settle or navigation that runs.
    std::function<void(ShowOutcome, std::string)> done;
    std::function<void(ShowOutcome, std::optional<size_t>, std::string)> navigated;
    std::function<bool()> mayWrite;
    bool settling = false;
    bool writes = false;  // a Show, a settle or a navigation, not a Play or a Queue
    HostNavigation asked;  // the last navigation, whole: the record has only its label

    std::string name() const { return "session " + std::to_string(number) + ": "; }
};

HostSession::HostSession(std::shared_ptr<Impl> impl) : m_impl(std::move(impl)) {}
HostSession::~HostSession() { note(m_impl->name() + "close"); }

void HostSession::setText(const std::string &typed) {
    note(m_impl->name() + "text \"" + typed + "\"");
    if (LocalQuery::normalize(typed) == LocalQuery::normalize(m_impl->text)) return;
    m_impl->text = typed;
    m_impl->done = nullptr;
    m_impl->navigated = nullptr;
    m_impl->settling = false;
    if (!m_impl->mark.chosen) m_impl->mark.source = 0;
    g_world.delivered = false;
}
void HostSession::returnPressed(std::function<void(ShowOutcome, std::string)> done) {
    note(m_impl->name() + "return, source " + std::to_string(m_impl->mark.source));
    m_impl->writes = true;
    m_impl->done = std::move(done);
    m_impl->navigated = nullptr;
    m_impl->settling = false;
}
bool HostSession::showing() const { return m_impl->done || m_impl->navigated; }
void HostSession::settle(std::function<bool()> mayWrite, std::function<void(ShowOutcome, std::string)> done) {
    note(m_impl->name() + "settle, source " + std::to_string(m_impl->mark.source));
    m_impl->mayWrite = std::move(mayWrite);
    m_impl->done = std::move(done);
    m_impl->settling = m_impl->writes = true;
}
void HostSession::cancelSettle() {
    note(m_impl->name() + "cancel settle");
    if (m_impl->settling) m_impl->done = nullptr;
    m_impl->settling = false;
}
std::optional<size_t> HostSession::markedSource() const {
    return m_impl->text.empty() ? std::nullopt : std::optional<size_t>(m_impl->mark.source);
}
bool HostSession::localMarked() const { return !m_impl->text.empty() && m_impl->mark.source == 0; }
InstantHits HostSession::markedHits() const { return g_world.delivered ? g_world.hits : InstantHits::Pending; }
bool HostSession::markedReady() const { return g_world.ready; }
SearchRowVerbs::Plan HostSession::verbPlan(const LayoutItem &item, SearchRowVerbs::Verb) {
    SearchRowVerbs::Plan plan;
    if (!SearchSession::usable(item)) return plan;
    plan.action = !g_world.browsing                   ? SearchRowVerbs::Action::Prompt
                  : item.type == ItemType::ShowAll    ? SearchRowVerbs::Action::ShowAll
                                                      : g_world.verbAction;
    return plan;
}
void HostSession::rowVerb(const LayoutItem &item, SearchRowVerbs::Verb verb,
                          std::function<void(ShowOutcome, std::string)> done) {
    note(m_impl->name() + "row verb " + std::to_string((int)verb) + ", slot " + std::to_string(item.slot));
    m_impl->writes = SearchRowVerbs::shows(g_world.verbAction);
    m_impl->done = std::move(done);
    m_impl->navigated = nullptr;
    m_impl->settling = false;
}
void HostSession::navigate(HostNavigation navigation,
                           std::function<void(ShowOutcome, std::optional<size_t>, std::string)> done) {
    note(m_impl->name() + "navigate to " + navigation.label);
    m_impl->navigated = std::move(done);
    m_impl->mayWrite = navigation.wanted;
    m_impl->asked = std::move(navigation);
    m_impl->writes = true;
    m_impl->done = nullptr;
    m_impl->settling = false;
}
void HostSession::cancelNavigation() {
    note(m_impl->name() + "cancel navigation");
    m_impl->navigated = nullptr;
}
bool HostSession::browserHoldsShow() { return m_impl->holds && g_world.holdsShow && m_impl->held == g_world.inBrowser; }
uint64_t HostSession::heldGeneration() const { return m_impl->holds ? m_impl->held : 0; }
uint64_t HostSession::browserGeneration() const { return g_world.holdsShow ? g_world.inBrowser : 0; }
void HostSession::takeBrowserHold() {
    note(m_impl->name() + "take the Browser's hold");
    m_impl->holds = g_world.holdsShow;
    m_impl->held = g_world.inBrowser;
}
void HostSession::dropShow() {
    note(m_impl->name() + "drop a Show");
    if (!m_impl->writes) return;
    m_impl->done = nullptr;
    m_impl->navigated = nullptr;
    m_impl->settling = false;
}
void HostSession::takeHold(HostSession &from) {
    note(m_impl->name() + "take the hold of session " + std::to_string(from.m_impl->number));
    m_impl->holds = from.m_impl->holds;
    m_impl->held = from.m_impl->held;
    from.m_impl->holds = false;
}
bool HostSession::moveMark(int delta) {
    const int64_t to = (int64_t)m_impl->mark.source + delta;
    const bool moved = to >= 0 && to < (int64_t)g_world.sources.size();
    note(m_impl->name() + "move the mark by " + std::to_string(delta) + (moved ? "" : ", at the end"));
    if (moved) m_impl->mark = {(size_t)to, true, m_impl->text};
    return moved;
}
void HostSession::markSource(size_t source, bool chosen) {
    note(m_impl->name() + "mark " + std::to_string(source) + (chosen ? ", chosen" : ""));
    m_impl->mark = {source, chosen, m_impl->text};
}
SearchSession::Mark HostSession::mark() const { return m_impl->mark; }
void HostSession::putBackMark(SearchSession::Mark mark) {
    note(m_impl->name() + "put the mark back to " + std::to_string(mark.source));
    m_impl->mark = std::move(mark);
}
void HostSession::openSettings(size_t source) { note(m_impl->name() + "open settings " + std::to_string(source)); }
size_t HostSession::sourceCount() const { return g_world.sources.size(); }
std::string HostSession::sourceNote(size_t source) const { return g_world.extrasOf(source).note; }
bool HostSession::splitLocal() const { return m_impl->split; }
HostLine HostSession::line(size_t source, bool toShow) const {
    HostLine line;
    line.visible = !g_world.extrasOf(source).hidden;
    line.action = g_world.extrasOf(source).action;
    line.marked = source == m_impl->mark.source;
    line.text = g_world.sources[source] + (g_world.delivered ? ": 12" : "") + (line.marked && toShow ? ", to show" : "");
    return line;
}
std::vector<LayoutItem> HostSession::layout() const {
    std::vector<LayoutItem> items;
    if (!g_world.delivered || m_impl->text.empty()) return items;
    for (size_t source = 0; source < g_world.sources.size(); source++) {
        LayoutItem header;
        header.type = ItemType::SourceHeader;
        header.source = source;
        header.text = g_world.sources[source];
        items.push_back(header);
        for (uint32_t slot = 0; slot < 2; slot++) {
            LayoutItem row;
            row.source = source;
            row.section = Section::Tracks;
            row.slot = slot;
            items.push_back(row);
        }
        LayoutItem all;
        all.type = ItemType::ShowAll;
        all.source = source;
        all.text = "Show all";
        items.push_back(all);
    }
    return items;
}
std::optional<SearchSession::RowData> HostSession::rowAt(const LayoutItem &item) const {
    if (item.type != ItemType::Row) return std::nullopt;
    SearchSession::RowData row;
    row.id = std::to_string(item.source) + "." + std::to_string(item.slot);
    row.title = "Track " + row.id;
    return row;
}
bool HostSession::hasSomethingToShow() const { return g_world.delivered && !g_world.failed; }
bool HostSession::stillUsable(const LayoutItem &) const { return g_world.delivered; }
size_t HostSession::heldRows(size_t, SearchSession::EntityKind) const { return 2; }
std::optional<HostDragTrack> HostSession::dragTrack(const LayoutItem &item) const {
    if (!g_world.delivered || item.type != ItemType::Row) return std::nullopt;
    HostDragTrack track;
    track.id = std::to_string(item.source) + "." + std::to_string(item.slot);
    track.location = item.slot == 0 ? "file:///Music/one.flac" : "file:///Music/\xFF.flac";
    track.subsong = item.slot;
    track.kind = "track";
    track.providerGuid = "{a source}";
    return track;
}

}  // namespace jl::simplaylist::search

namespace order {

using search::HostSession;
using search::ShowOutcome;

inline std::weak_ptr<HostSession::Impl> g_session;  // the last one opened
inline std::shared_ptr<HostSession::Impl> session() { return g_session.lock(); }

inline std::shared_ptr<HostSession> openStandIn(std::function<void()> changed) {
    auto impl = std::make_shared<HostSession::Impl>();
    impl->number = ++g_world.sessions;
    impl->changed = std::move(changed);
    g_session = impl;
    note(impl->name() + "open");
    return std::make_shared<HostSession>(impl);
}

inline const char *outcomeName(ShowOutcome outcome) {
    static const char *const names[] = {"Shown", "Held",   "NoMatches", "Failed", "Refused",
                                        "Nothing", "Played", "Queued",    "NoPanel"};
    return names[(int)outcome];
}

inline void shown(HostSession::Impl &by) {
    by.holds = g_world.holdsShow = true;
    by.held = g_world.inBrowser = ++g_world.shows;
}

// Back brings the Show of this generation back; 0 for a screen that no search showed.
inline void bringBack(uint64_t generation) {
    g_world.holdsShow = generation != 0;
    g_world.inBrowser = generation;
}

// What runs ends so: a Show, a verb or a settle, which writes only if it still may.
inline void endShow(ShowOutcome outcome, const char *message) {
    const std::shared_ptr<HostSession::Impl> now = session();
    const auto done = std::exchange(now->done, nullptr);
    if (!done) return act("nothing runs");
    if (std::exchange(now->settling, false) && outcome == ShowOutcome::Shown && !now->mayWrite()) {
        outcome = ShowOutcome::Nothing;
    }
    if (outcome == ShowOutcome::Shown) shown(*now);
    act(std::string("ends: ") + outcomeName(outcome));
    done(outcome, message);
}

inline void endNavigation(ShowOutcome outcome, std::optional<size_t> place, const char *message) {
    const std::shared_ptr<HostSession::Impl> now = session();
    const auto done = std::exchange(now->navigated, nullptr);
    if (!done) return act("no navigation runs");
    if (outcome == ShowOutcome::Shown) shown(*now);
    act(std::string("navigation ends: ") + outcomeName(outcome) + (now->mayWrite() ? "" : ", not wanted any more"));
    done(outcome, place, message);
}

// The store: search_mode, search_split_local and one style for the kinds that have their own. Any other key is at its
// default.
class WorldSettings final : public jl::SettingsStore {
public:
    int64_t getInt(const std::string &key, int64_t fallback) override {
        if (key == simplaylist_config::getFullKey(simplaylist_config::kSearchMode)) return (int64_t)g_world.mode;
        return ownStyle(key) ? g_world.kindStyle : fallback;
    }
    bool getBool(const std::string &key, bool fallback) override {
        return key == simplaylist_config::getFullKey(simplaylist_config::kSearchSplitLocal) ? g_world.split : fallback;
    }
    void setInt(const std::string &key, int64_t value) override {
        if (key == simplaylist_config::getFullKey(simplaylist_config::kSearchMode)) {
            note("store search mode " + std::to_string(value));
            g_world.mode = SearchMode(value);
        } else if (ownStyle(key)) {
            note("store display style");
            g_world.kindStyle = value;
        } else {
            note("store " + key);
        }
    }
    void setBool(const std::string &key, bool value) override {
        if (key != simplaylist_config::getFullKey(simplaylist_config::kSearchSplitLocal)) return note("store " + key);
        note(std::string("store split ") + (value ? "on" : "off"));
        g_world.split = value;
    }

    double getFloat(const std::string &, double fallback) override { return fallback; }
    std::string getString(const std::string &, const std::string &fallback) override { return fallback; }
    jl::Bytes getBlob(const std::string &) override { return {}; }
    void setFloat(const std::string &key, double) override { note("store " + key); }
    void setString(const std::string &key, const std::string &) override { note("store " + key); }
    void setBlob(const std::string &key, jl::ByteView) override { note("store " + key); }
    void erase(const std::string &key) override { note("erase " + key); }
    std::vector<std::string> keys(const std::string &) override { return {}; }
    void transaction(const std::function<void()> &body) override { body(); }
    void flush() override {}
    Presence presence(const std::string &) override { return Presence::Present; }

private:
    static bool ownStyle(const std::string &key) {
        return key == simplaylist_config::getFullKey(simplaylist_config::kSearchDisplayStyle) ||
               key == simplaylist_config::getFullKey(simplaylist_config::kRadioDisplayStyle);
    }
};

}  // namespace order
