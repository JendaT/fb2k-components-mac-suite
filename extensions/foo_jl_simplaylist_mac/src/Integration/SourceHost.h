//
//  SourceHost.h
//  foo_simplaylist_mac
//
//  SimPlaylist's host for search sources (unified-search design 5.5, U1-3): the jl_source_provider services of
//  shared/jl_source_api.h, searched as the jl_search element types, with Core/SearchSession.h deciding when, and what
//  each source's line says.
//
//  - Discovery: the providers are enumerated on main when the first session opens (components can't appear later), and
//    kept by GUID. Local first, the others by name.
//  - Guarding: every provider call is in a catch (...), which here catches an Objective-C exception too. One that
//    throws hides that source for the process, logged once.
//  - One task per source: a keystroke cancels the running search; a delivery for any other generation is dropped.
//  - Enter: the marked source's resolve of a query ref for the text, the first SearchSession::kShowCap handles shown
//    through PlayRouterService::showFound. The next keystroke cancels it.
//  - Deadlines: SearchSession's for searches; a resolve's is its provider's resolve_deadline_ms (default 60 s).
//  - When the last session closes, Local's corpus goes (LocalSearch.h). At quit every task is cancelled and no sink
//    does anything from then on.
//
//  SimPlaylist's own types only in its signatures (D218). Main thread throughout.
//

#pragma once

#include <cstddef>
#include <functional>
#include <memory>
#include <string>

namespace simplaylist::search {

struct HostLine {
    bool visible = false;
    std::string text;    // the marked source's ends in " ↵"
    std::string action;  // a button after the text ("Sign In…", "Set Up…"), which openSettings answers; empty for none
    bool marked = false;
};

enum class ShowOutcome {
    Shown,      // the Browser holds the result; the text says if it was capped
    NoMatches,  // nothing found: nothing was written; the text is "No matches in <source>"
    Failed,     // the source failed or timed out; the text says so
    Refused,    // Browsing is off, or the router refused the Show
    Nothing,    // no text, or no source to show from
};

class HostSession {
public:
    // A jl_search element's session. changed runs on main when a line may read differently on its own (a delivery, a
    // timer), never inside a call to this session: after its own calls the element reads the lines itself.
    static std::shared_ptr<HostSession> open(std::function<void()> changed);
    ~HostSession();
    HostSession(const HostSession &) = delete;
    HostSession &operator=(const HostSession &) = delete;

    // The field's text as typed.
    void setText(const std::string &typed);
    // Return in the field: enter-only sources start, and the marked source's full result is shown. done runs once on
    // main, always a hop later, unless the next keystroke (a resolve's Show), the session's end or the quit comes
    // first.
    void returnPressed(std::function<void(ShowOutcome, std::string)> done);
    // Whether a Show's resolve is running (the strip's spinner after 150 ms).
    bool showing() const;
    void moveMark(int delta);
    // A line's button: the provider's open_settings.
    void openSettings(size_t source);

    size_t sourceCount() const;
    HostLine line(size_t source) const;

    struct Impl;

private:
    explicit HostSession(std::shared_ptr<Impl> impl);
    std::shared_ptr<Impl> m_impl;
};

// on_quit, right after the shutdown gate closes: every session's tasks cancelled, then Local's (LocalSearch.h). Main.
void stopSearchForQuit();

#if SIMPLAYLIST_PROBE
// The probe's # search_idle line: whether the providers were enumerated, and how many. Main.
bool providersEnumerated();
size_t providerCount();
#endif

}  // namespace simplaylist::search
