//
//  BrowsingVerbs.h
//  foo_simplaylist_mac
//
//  What SimPlaylist does with the play router (common/PlayRouterCore.h): the verbs of its panels and of its search, what a
//  role panel's band and the echo read, and the mode as the router last applied it. With Browsing off each of them does
//  nothing and reads nothing. The router itself, with its lock, its notify and its hops, is the platform's: BrowsingRouter.
//
//  Main thread, unless said otherwise.
//

#pragma once

#include "ProfileLayouts.h"
#include "common/DateTime.h"
#include "common/PlayRouterCore.h"
#include "simplaylist/BrowserHistory.h"
#include "simplaylist/FoundShow.h"
#include "simplaylist/PlaylistEditHost.h"
#include "simplaylist/RoleListMemo.h"
#include "simplaylist/RolePanelPlan.h"
#include "simplaylist/ShowHold.h"

#include <SDK/foobar2000.h>

#include <atomic>
#include <memory>
#include <optional>
#include <string>
#include <vector>

JL_COMPONENT_BEGIN(simplaylist)

// The component's one router: Router<Host>'s calls on foobar2000's playlists. Its host reads and writes the suite's keys
// through ConfigStore.h's shared ones, tells BrowsingVerbs::originWritten of every origin it writes, right after the write,
// and BrowsingVerbs::applied each time it has applied the mode.
class BrowsingRouter {
public:
    virtual ~BrowsingRouter() = default;
    // One hop later it applies the mode for the first time: every on_init has run by then.
    virtual void start() = 0;
    // The lock comes off the Browser and nothing more runs.
    virtual void stop() = 0;
    // The mode may have changed: applied one hop later. Any thread.
    virtual void browsingChanged() = 0;

    virtual std::optional<size_t> find(router::Role role) = 0;
    virtual std::optional<size_t> ensure(router::Role role, router::CreateWhy why) = 0;
    virtual router::Role roleOf(size_t playlist) = 0;
    virtual std::optional<router::Origin> origin(size_t playlist) = 0;
    virtual router::Result show(const metadb_handle_list &tracks, const router::Origin &origin) = 0;
    virtual router::Result restore(const metadb_handle_list &tracks, const router::Origin &origin) = 0;
    virtual router::Result play(const metadb_handle_list &tracks, size_t start, const router::Origin &origin,
                                router::Context context) = 0;
    virtual router::Result forkFromBrowser(const metadb_handle_list &tracks, size_t item, const router::Origin &origin) = 0;
    virtual router::Result addToQueue(const metadb_handle_list &tracks) = 0;
    virtual std::optional<size_t> save(size_t playlist, const std::string &name) = 0;
};

// What the verbs did, for the Mac's probe.
class BrowsingTrace {
public:
    virtual ~BrowsingTrace() = default;
    // found: a search result's, not one of a playlist's rows.
    virtual void playBegins(size_t item, bool found) = 0;
    virtual void playEnded(router::Result result, size_t item, bool found) = 0;
    virtual void showBegins(bool found) = 0;
    virtual void showEnded(router::Result result, bool found) = 0;
    virtual void foundQueued(router::Result result) = 0;
    // A list read track by track, for a band's label or a search's hold.
    virtual void hashBegins(bool band) = 0;
    virtual void hashEnded(size_t tracks, bool band) = 0;
    virtual void ownerRead() = 0;
};

// The tracks' count and order-free hash (ShowHold.h), by the router's trackKey. Any thread.
TrackSet trackSetOf(metadb_handle_list_cref tracks);
// What a Show and Back's history hash on main at most: 10,000 tracks take about 1.4 ms (estimated from the order hash's time).
inline constexpr size_t kInlineSetTracks = 10000;

// Tells whether anything was shown, added or removed in the Browser between two reads: its origin's generation and its set
// mark (ProfileLayouts). Neither for no Browser, nor for one just made and empty, so its making is no change.
struct BrowserContent {
    std::optional<uint64_t> generation;
    uint64_t setMark = 0;

    bool operator==(const BrowserContent &other) const = default;
};

// The playlist property the router keeps an origin in. A BrowsingRouter writes it under this GUID, as originWritten and
// browserHoldsRadio read it without the router. {DD853FBA-303E-46A6-86E4-6E6BD2010B53}
inline constexpr GUID kRouterOriginProperty = {0xDD853FBA, 0x303E, 0x46A6, {0x86, 0xE4, 0x6E, 0x6B, 0xD2, 0x01, 0x0B, 0x53}};

class BrowsingVerbs {
public:
    // All of it outlives this.
    struct Host {
        BrowsingRouter &router;
        ProfileLayouts &layouts;
        std::string componentFile;                         // the source of the origins it writes
        // The switch as it counts: effectiveBrowsingMode(none, kBrowsingOffered, storedMode) of simplaylist/BrowsingPrefs.h
        // and BrowsingOffered.h. The router's reads of router::kModeKey have to go through the same.
        std::function<int64_t()> readMode;
        std::function<void(const PlaylistRef &saved, std::string_view kind)> markSavedRadio;
        BrowsingTrace &trace;
        std::shared_ptr<const Clock> clock;
        std::function<void()> wentBack;                    // posts Notice::Kind::BrowserBack
    };
    explicit BrowsingVerbs(Host host) : m_host(std::move(host)) {}
    BrowsingVerbs(const BrowsingVerbs &) = delete;
    BrowsingVerbs &operator=(const BrowsingVerbs &) = delete;

    void start() { m_host.router.start(); }
    // First in on_quit. Every verb refuses from here on, and the history lets go of its tracks.
    void stop();

    // From the router: the mode it has just applied.
    void applied(bool on);
    // From the router: it has just written this playlist's origin, right after its own add of that origin's list, whose item
    // events are marked by then. The playlist holds that list until an event marks it again, so a band needn't hash it.
    void originWritten(size_t playlist);

    // --- The mode ---

    // As the router last applied it: false until its start hop. Any thread.
    bool browsingOn() const { return m_on.load(std::memory_order_relaxed); }
    // Whether it has applied the mode at least once. Any thread.
    bool routerApplied() const { return m_applied.load(std::memory_order_relaxed); }
    // browsingOn, or before the start hop what that will find.
    bool browsingOnNow() const { return routerApplied() ? browsingOn() : m_host.readMode() == 1; }
    static int64_t storedMode();
    // Writes the switch, reads it back, and tells the router whatever the read says. True when it reads back as mode. Makes no
    // playlist call itself.
    bool storeMode(int64_t mode);
    void browsingChanged() { m_host.router.browsingChanged(); }

    // --- The role playlists ---

    // The role this playlist has as its role's resolved owner, never by its tag alone.
    router::Role roleOf(size_t playlist);
    std::optional<router::Origin> originOf(size_t playlist);
    // The router's find: it reads every playlist's role, and may write the owner record.
    std::optional<size_t> find(PanelRole role);
    // The playlist, made at the end if there is none and the reason allows it. Never from inside a playlist callback or a
    // panel's open.
    std::optional<size_t> ensure(PanelRole role, RoleEnsure why);
    // A role playlist was made once and is recorded.
    bool ownerRecorded(PanelRole role);
    // The recorded one, whatever the mode; there may be no such playlist now.
    std::optional<PlaylistRef> owner(PanelRole role) const;

    // --- The verbs ---

    // SimPlaylist's own Play from the Browser: the fork at once, not through the Browser's lock, so that playback has begun
    // before a double click's queue replay. False when the playlist isn't the Browser, for a place past its end, and when
    // the router refuses.
    bool playFromBrowser(size_t browser, size_t item);
    // The tracks at these places, in the order given; those past the end are left out. False with none left.
    bool queueTracks(size_t playlist, const std::vector<size_t> &positions);
    // The same tracks into the Browser, which is never made active; the playlist's name is their label. False for the Browser
    // itself, which the router would clear before adding its own tracks back.
    bool showTracks(size_t playlist, const std::vector<size_t> &positions);

    // set: the tracks' set, hashed off main by whoever resolved them; null, they are hashed here, unless there are too many
    // for main, and the hold then ends at the first set change. hold gets what the Show left in the Browser, none when its
    // count isn't the tracks'. Left as it was when nothing was shown. by: Typing for Instant's settle, which the history may
    // pass over.
    bool showFound(metadb_handle_list_cref tracks, const FoundShow &show, const TrackSet *set, ShowBy by,
                   std::optional<ShowHold> &hold);
    // Whether the Browser still holds that Show; the hold takes the mark it was answered for.
    bool holds(ShowHold &hold);
    // Whatever the mode.
    BrowserContent browserContent();
    // Into Now Playing, played from start; single takes the track at start alone.
    bool playFound(metadb_handle_list_cref tracks, size_t start, const FoundShow &show, bool single);
    bool queueFound(metadb_handle_list_cref tracks);

    // A role playlist's tracks in a new playlist at the end, with no role and not made active. One that holds a source's
    // radio is marked as such. None for a playlist without a role, an empty name, or when the host makes none.
    std::optional<size_t> save(size_t playlist, const std::string &name);

    // --- Back in the Browser (S52, simplaylist/BrowserHistory.h) ---

    // Every Show above keeps the screen it replaces, the tracks' handles with their origin and focused place, in the
    // process's one history: until foobar2000 quits or Browsing is turned off, up to kBrowserHistoryMax screens.

    // Whether there is a screen to go back to. No playlist is read.
    bool canGoBack() const { return browsingOn() && !m_history.empty(); }
    // The screen before, written into the Browser by the router's restore (one undo point), its track selected and focused,
    // then Host::wentBack. Nothing is asked of a source, played or queued. False, with nothing changed, with Browsing off,
    // with no entry, with no Browser playlist or with one locked against adds or removes. Never from inside a playlist
    // callback.
    bool goBack();
    // What the Browser holds of the Show that last filled it, or of the one goBack brought back; none when that one had
    // been edited before it was left. A copy: its holder checks it with holds.
    std::optional<ShowHold> browserHold() const { return m_browserHold; }

    // --- What a panel reads of them (RoleReads.h) ---

    // The label of the list this playlist was filled with, while it still holds it.
    std::string heldLabel(size_t playlist);
    // Whether the Browser holds a source's radio. The Browser by its recorded owner and the origin by its property, not
    // through the router, so a panel opened before the router's start hop has the answer too. The caller has found Browsing on.
    bool browserHoldsRadio();
    // The row a panel showing this playlist marks while Now Playing plays what came from it.
    std::optional<size_t> browserEcho(size_t playlist);

private:
    struct RoleReads;
    struct RadioReads;
    struct HoldReads;
    class Screen;

    router::Origin foundOrigin(const FoundShow &show) const;
    metadb_handle_list tracksAt(size_t playlist, const std::vector<size_t> &positions);
    // Every Show: the tracks into the Browser through the router, the screen they replace into the history and the Show's
    // hold into m_browserHold. setHash: the tracks', none when there are too many. When the router refuses, both stay.
    router::Result writeShow(const metadb_handle_list &tracks, const router::Origin &origin, std::optional<uint64_t> setHash,
                             ShowBy by);
    void noteHold(uint64_t given, std::optional<uint64_t> setHash);
    uint64_t nowMs() const { return (uint64_t)std::chrono::duration_cast<Millis>(m_host.clock->awake()).count(); }
    void clearHistory();

    const Host m_host;
    std::atomic<bool> m_on{false};
    std::atomic<bool> m_applied{false};
    // The lists the role playlists are known to hold, as of the store's mark sequence; and their radios as of the playlist's
    // set mark, which a sort leaves as it is, so a radio that was only sorted is still known.
    RoleListMemo m_heldLists;
    RoleListMemo m_radios;
    BrowserHistory<metadb_handle_list> m_history;
    std::optional<ShowHold> m_browserHold;   // what the Browser holds of its last Show, whoever asked for it
};

JL_COMPONENT_END
