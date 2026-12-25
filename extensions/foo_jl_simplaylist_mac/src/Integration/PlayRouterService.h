//
//  PlayRouterService.h
//  foo_simplaylist_mac
//
//  SimPlaylist's play router (p7-design 3.7, D210, D230): the component's one jl_router::Instance
//  (shared/JLPlayRouter.h), started a main-queue hop after on_init and stopped first in on_quit. Its config goes through
//  simplaylist_config's shared keys (ConfigHelper.h), so the probe's overlay and pin reach it. In mode 0 the router
//  registers one configStore notify and reads the mode, and does nothing else (3.12). W15's Play and Q in the role
//  playlists and W16's Show in Browser go through the verbs below, as do W17's echo and the band's [Save].
//
//  D250 (p9-design P9-1) hid Browsing in 2.0: browsingModeRead answered a probe's value or 0. Since U2-2 it is offered
//  (core/simplaylist/BrowsingOffered.h): the switch is read from the store, and Preferences' "Browsing and Search" card and jl_search's
//  prompt write it through storeBrowsingMode. With it at 0 every verb below does nothing.
//
//  In a probe build the router's start hook is a recorder, "# router_start playlist=<role|other> item=", so the sandbox
//  never starts playback through it (D230, K2). The lock's install and every property write mark router_lock and
//  router_prop, and the fork's hop the router_fork span (K11, OpenPathTimers.h).
//

#pragma once

#include "../../../../shared/JLPlayRouterCore.h"
#include "simplaylist/PlaylistEditHost.h"
#include "simplaylist/RolePanelPlan.h"
#include "simplaylist/ShowHold.h"
#include "../Core/CoreNames.h"

#include <cstddef>
#include <cstdint>
#include <optional>
#include <string>
#include <vector>

#if SIMPLAYLIST_PROBE
#include "../../../../shared/JLPlayRouter.h"
#endif

namespace simplaylist {

// From SimPlaylistCallbackManager::initCallbacks, main: the router's work is one hop later (D230).
void startPlayRouter();

// First in SimPlaylistCallbackManager::shutdownCallbacks, main: the lock comes off, nothing more runs (K8).
void stopPlayRouter();

// The mode as the router last applied it: false until its start hop, and in mode 0. Any thread; set on main.
bool browsingOn();

// Whether the router has applied the mode at least once: its start hop has run (D230). Until then a role panel doesn't
// know the mode and waits (core/simplaylist/RolePanelPlan.h). Any thread; set on main.
bool routerApplied();

// The mode may have changed (K4): the router applies it one hop later. The configStore notify calls this; in a probe
// build, so does a trial that pins the mode; and storeBrowsingMode after its write.
void browsingChanged();

// The one writer of the switch in this component (U2-2, design 4.2; p8-design 3.2's L2 path, restored): Preferences'
// "Browsing and Search" checkbox and jl_search's [Turn On Browsing] store the mode here. It writes mode to
// jl.browsing.enabled through simplaylist_config's shared write (the probe's overlay and pin included), reads it back,
// then calls browsingChanged(), whatever the read says. True when the key reads back as mode. Makes no playlist call
// itself: the router's hop, one later, may (D211, K4, K17). Main.
bool storeBrowsingMode(int64_t mode);

// The switch as the router reads it (P9-D2, N11): in a probe build the probe's value for jl_router::kModeKey when it has one
// (its pin, or a value its overlay holds, spl_probe::configOverlayReadInt); then core/simplaylist/BrowsingPrefs.h's
// effectiveBrowsingMode, with offered kBrowsingOffered, or in a probe build also the plan's browsing_offered
// (spl_probe::browsingOfferedByPlan), and the stored value read through simplaylist_config's shared read only while
// offered. Since U2-2 Browsing is offered, so a normal build reads the store. The router's readInt hook answers this for kModeKey, and
// the probe's lines log it. Any thread.
int64_t browsingModeRead();

// The role playlist p is (K15: the role's resolved owner, never the bare tag), None in mode 0 with nothing read. Main.
jl_router::Role roleOfIndex(size_t playlist);

// p's origin when it has one that reads back; none in mode 0, with nothing read. Main.
std::optional<jl_router::Origin> originOfIndex(size_t playlist);

// roleOfIndex as the Core's PlaylistRole (core/simplaylist/PlaylistEditHost.h), for SdkPlaylistHost and the queue column. Main.
PlaylistRole playlistRoleOfIndex(size_t playlist);

// W15's verbs, for SdkPlaylistHost (p7-design 3.8). Each does nothing in mode 0, and nothing after on_quit (K8: the mode
// reads off from stopPlayRouter on).

// SimPlaylist's own Play from the Browser (D213, D214): the router's fork, made directly and synchronously, not through the
// Browser's lock, so its start in Now Playing comes before the double click's queue replay, as the default action's did.
// The Browser's tracks and origin as they are now, played from item. False in mode 0, when the playlist isn't the Browser
// (K15: the resolved owner), for a place past its end, or when the router refuses (no Now Playing, or one locked against
// adds or removes). The router_fork span times it on main, as it does the lock's hop (OpenPathTimers.h). Main.
bool playFromBrowserAt(size_t browser, size_t item);

// The tracks at these places in the playlist queued by handle, in the order given (D223, the router's addToQueue). Places
// past the end are left out. False in mode 0 or with none left. Main.
bool queueTracksAt(size_t playlist, const std::vector<size_t> &positions);

// W16's Show in Browser (K12, K18): the tracks at these places in the playlist, in the order given, into the router's
// Browser, which the router makes at the end if there is none, after one undo point there; the origin names SimPlaylist,
// kind "playlist", and the playlist's name as its label. The Browser is never made active. Places past the end are left
// out. False in mode 0, for the Browser itself (K15: the resolved owner), with no place left, or when the router refuses
// (a Browser locked against adds or removes). Main.
bool showTracksAt(size_t playlist, const std::vector<size_t> &positions);

// The jl_search element's Show (unified-search design 3.2, 5.5, U1-3; U3 adds the row verbs). The origin's text comes
// in SimPlaylist's own type (D218, as below) and becomes the router's through Core/SearchOrigin.h's searchOrigin:
// source the component's file name, kind "search", the query left out when the origin would pass 4 KiB.
struct FoundShow {
    std::string label;   // the text as typed, trimmed and collapsed; a container row's title for its Show (U3-1 P4)
    std::string query;   // the query the source ran
    std::string entity;  // the provider's GUID text
    // A container row's Show or queue (U3-1 P4): its kind's name ("album", "artist") and id, which the origin's entity
    // appends as "<guid>/<kind>/<id>"; empty for none.
    std::string containerKind;
    std::string containerId;
};

// Enter's Show, and a result row's (U3-1 P4): the tracks, in order, into the router's Browser after one undo point there,
// as showTracksAt does. All of them: the 50k cap is gone since W18b (D455). False in mode 0, with no track, or when the
// router refuses. Main.
// set: the tracks' set (trackSetOf), hashed off main by whoever resolved them; null, they are hashed here, unless there are
// too many for main (kInlineSetTracks), and the hold then ends at the first set change. hold gets what the Show left in the
// Browser (S43, core/simplaylist/ShowHold.h), the generation read in this same call; none when the Browser's count isn't the tracks'.
// Left as it was when nothing was shown.
bool showFound(metadb_handle_list_cref tracks, const FoundShow &show, const TrackSet *set,
               std::optional<ShowHold> &hold);

// The tracks' count and order-free hash (core/simplaylist/ShowHold.h), by the router's trackKey. Any thread.
TrackSet trackSetOf(metadb_handle_list_cref tracks);
// What showFound hashes on main at most: 10,000 tracks take about 1.4 ms (estimated from D545's order hash).
inline constexpr size_t kInlineSetTracks = 10000;

// Whether the Browser still holds that Show (core/simplaylist/ShowHold.h's holdsShow, which takes the mark it was answered for): two
// property reads' worth, and after a set change that left the count equal a hash over the Browser, once. False in mode 0
// with nothing read. Main.
bool browserHoldsShow(ShowHold &hold);

// Tells whether anything was shown, added or removed in the Browser between two reads (S50): its origin's generation and
// its set mark (LayoutCache.h). Neither for no Browser, nor for one just made and empty, so its making is no change.
struct BrowserContent {
    std::optional<uint64_t> generation;
    uint64_t setMark = 0;

    bool operator==(const BrowserContent &other) const {
        return generation == other.generation && setMark == other.setMark;
    }
};
BrowserContent browserContent();

// A track row's Return (U3-1 P4, design 3.3): the tracks, in order, into Now Playing, played from start, through the
// router's play (an undo point there, Now Playing made if missing); single puts only the track at start in (the
// provider's natural context). The origin as showFound's. The router_fork span and the probe's fork counts time it, as
// they do playFromBrowserAt. False in mode 0, for a start past the end, or when the router refuses (Now Playing locked
// against adds or removes). Main.
bool playFound(metadb_handle_list_cref tracks, size_t start, const FoundShow &show, bool single);

// A result row's Q (U3-1 P4): the tracks queued by handle, in order (D223, the router's addToQueue). False in mode 0 or
// with no track. Main.
bool queueFound(metadb_handle_list_cref tracks);

// W14's role panels take SimPlaylist's own types here, never the router's: a parameter of a jl_router type would put the
// router's namespace into an exported symbol's mangled name, which D218's nm gate holds to none.

// The role's playlist now, the router's find (W14's role panels, through core/simplaylist/PanelTargets.h's RoleTarget): none in
// mode 0, with nothing read; in mode 1 it reads every playlist's role property, and may write the owner record (a K3
// re-link, a copy met), as the router's own refresh would. Main.
std::optional<size_t> findRole(PanelRole role);

// The router's ensure: the role's playlist, made at the end if none is found and the reason allows it (D211,
// jl_router::mayCreate: PanelOpen only while no owner was ever recorded; UserAsked always). None in mode 0, with nothing
// read or made. Main, never from inside a playlist_manager call or a session's open (K17).
std::optional<size_t> ensureRole(PanelRole role, RoleEnsure why);

// Whether the role's owner key holds a GUID: a role playlist was made once and is recorded (D211). False in mode 0, with
// nothing read. Main.
bool roleOwnerRecorded(PanelRole role);

// The label a role panel's band shows for the playlist: its origin's, while the playlist still holds the list that origin
// was written with (K18, jl_router::holdsList: its count, then, only when that matches, its order hash over every track);
// empty with no origin, one that records no list, or another list held. Empty in mode 0, with nothing read. Main. The rule
// is Core/RoleReads.h's heldLabel, from W17, with tests. From W18b the order hash is skipped while the playlist is known to
// hold that list (core/simplaylist/RoleListMemo.h): SimPlaylist's router has just written it, or a hash found it held, and no item
// event has marked the playlist since. Another component's router's Show isn't heard, so its first check hashes.
std::string heldOriginLabel(size_t playlist);

// Whether the Browser playlist holds a source's radio (S50, Core/RoleReads.h's heldRadio): its origin's entity, then as
// heldOriginLabel checks the list, or that check passed before and no track was added or removed since: a sort alone keeps it.
// The Browser by its owner key and the origin by its property, not through the router, so a panel opened before the
// router's start hop has the answer too. The caller has found Browsing on. Main.
bool browserHoldsRadio();

// W17's. The Browser row a panel showing this playlist marks while Now Playing plays (the echo, D225, Core/RoleReads.h):
// Now Playing's playing item, while Now Playing came from the Browser's current Show and holds the same track there. None
// in mode 0 with nothing read but the mode, and with nothing playing nothing more read than where. Main.
std::optional<size_t> browserEchoAt(size_t playlist);

// The band's [Save] (W17, D224): the role playlist's tracks into a new playlist at the end named name, untagged and not
// activated (the router's save). One saved from a radio the playlist still holds, sorted or not, is marked as such (S50,
// R12: SearchOrigin.h's savedRadioKind), read before the save. Its number; none in mode 0 with nothing read, for a
// playlist that isn't a role's resolved owner (K15), for an empty name, or when the host makes none. Main, never from
// inside a playlist_manager call.
std::optional<size_t> saveRolePlaylistAt(size_t playlist, const std::string &name);

#if SIMPLAYLIST_PROBE
// What the probe's router trial reads of the router (docs/OPEN_PATH_PROBE.md, "Router"). Main thread.
struct RouterProbeCounts {
    unsigned starts = 0;                // the start hook's calls: the recorder's lines
    size_t lastStartPlaylist = SIZE_MAX;
    size_t lastStartItem = SIZE_MAX;
    unsigned lockReached = 0;           // the lock's execute_default_action
    unsigned lockForked = 0;            // of those, how many fork
    unsigned forks = 0;                 // the forks that ran: the lock's hops and SimPlaylist's own Plays (W15)
    unsigned directPlays = 0;           // of those, SimPlaylist's own Plays from the Browser (playFromBrowserAt)
    unsigned foundPlays = 0;            // of those, a result row's Plays (playFound, U3-1 P4)
    unsigned foundQueues = 0;           // a result row's queues that reached the router (queueFound, U3-1 P4)
    int lastForkResult = -1;            // jl_router::Result
    uint64_t lastForkNs = 0;            // that fork's forkFromBrowser, on main
    unsigned events = 0;                // Hooks::changed: the start hop and every browsingChanged (K4)
    bool lastEventOn = false;
    unsigned lockInstalls = 0;          // router_lock with a = 1 (installed), whether or not the manager took it
    unsigned propertyWrites = 0;        // router_prop
    unsigned shows = 0;                 // W16: SimPlaylist's own Shows that reached the router (showTracksAt, showFound)
    int lastShowResult = -1;            // that Show's jl_router::Result
    uint64_t lastShowAtNs = 0;          // S43: the last found tracks' Show (showFound), when the router was asked
    uint64_t lastShowNs = 0;            // and how long it took, on main
    unsigned bandHashes = 0;            // W18b: a band's label checked over every track (heldOriginLabel's order hash)
    unsigned holdHashes = 0;            // S43: a hold checked over every track of the Browser (browserHoldsShow)
};
RouterProbeCounts routerProbeCounts();

// The one Instance, for the trial's calls into the router and its lock.
jl_router::Instance &routerProbeInstance();
#endif

}  // namespace simplaylist
