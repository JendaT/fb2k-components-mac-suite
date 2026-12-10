//
//  LinkPolicy.h
//  foo_plorg_mac
//
//  Decisions around a playlist link that need no foobar2000: may a change be
//  written by itself or must the user look at it first, and which bases a link
//  keeps after a sync, half a sync, a lost write or a crash. C++ standard
//  library only, so Scripts/run_tests.sh compiles it standalone.
//

#pragma once

#include "LinkPlanner.h"
#include "LinkStore.h"

#include <cstddef>
#include <cstdint>
#include <map>
#include <set>
#include <string>
#include <utility>
#include <vector>

namespace plorg_link {

typedef std::vector<LinkBaseItem> LinkItems;

// ids and natives run parallel.
LinkItems linkItems(const std::vector<std::string> &ids, const std::vector<std::string> &natives);
std::vector<std::string> idsOf(const LinkItems &items);
std::vector<std::string> nativesOf(const LinkItems &items);

// --- What to do with a link ---------------------------------------------------

struct LinkFacts {
    bool firstSync = false;
    bool remoteIsNew = false;          // the remote's playlist is still to be made
    bool remoteChanged = false;        // the remote holds something else than after the last sync
    bool hubUntrusted = false;         // foobar2000 was not quit properly
    bool lostWrite = false;            // the remote lost what was written last
    std::set<std::string> unconfirmed;           // ids that rest on a search match nobody confirmed
    std::vector<std::string> approvedRemovals;   // ids the user agreed to take off the remote
};

enum class LinkAction {
    Pause,   // something about a track is unknown: leave both sides alone
    Settle,  // both sides are as they should be: keep the new bases
    Write,   // only the hub changed: write the remote
    Review,  // the user decides
};

LinkAction decideLink(const LinkPlan &plan, const LinkFacts &facts);

// True when every removal is among the approved ones, copy for copy.
bool removalsApproved(const std::vector<std::string> &removals, const std::vector<std::string> &approved);

// Two plans with the same outcome for both sides.
bool sameOutcome(const LinkPlan &a, const LinkPlan &b);

// Both sides are as after the last complete sync, judged without reading the
// remote (its stamp is still link.remoteStamp).
bool nothingPending(const LinkRecord &link, const std::vector<std::string> &hubNatives);

// Stands for what both sides hold, to notice a change.
std::string listsFingerprint(const std::vector<std::string> &hubNatives,
                             const std::vector<std::string> &remoteNatives);

// --- Bases ---------------------------------------------------------------------

struct LinkBases {
    LinkItems hub, remote;
};

// The bases once the sides hold these items, after one half of plan, both
// halves, or with nothing to do. oldHub: the base before.
LinkBases basesAfter(const LinkPlan &plan, const LinkItems &hub, const LinkItems &remote,
                     const LinkItems &oldHub);

// For a side that can't be trusted: without the items it does not hold now, so
// that nothing missing there counts as removed.
LinkItems trimmedBase(const LinkItems &base, const std::vector<std::string> &natives);

// The hub may have come back with an older list: foobar2000 was not quit properly.
void distrustHub(LinkRecord &link, const std::vector<std::string> &hubNatives);

// Items replaced in place: each (old native, new native) is one item.
typedef std::vector<std::pair<std::string, std::string>> Replacements;
void replaceItems(LinkItems &base, const Replacements &replaced);
void replaceHubItems(LinkRecord &link, const Replacements &replaced);

// Before the remote is written: what it holds now, and the bases.
void rememberWrite(LinkRecord &link, const std::vector<std::string> &remoteNatives, int64_t now);

// The remote reads as if link's last write had never happened.
bool writeWasLost(const LinkRecord &link, const std::vector<std::string> &remoteNatives);
// Back to the bases from before that write.
void revertWrite(LinkRecord &link);
// The remote changed since: that write is history.
void forgetWrite(LinkRecord &link);
// If the remote's playlist is gone, that is because the write that made it was
// undone.
bool creationWasLost(const LinkRecord &link);

// A track that left the base while one of the same file name came that has no
// match: probably the same track, moved to a place the link knows nothing
// about. Taking the old one off the other side would be wrong. other: the ids
// on the other side.
bool looksMoved(const LinkItems &now, const LinkItems &base, const std::vector<std::string> &other);

// --- Review ----------------------------------------------------------------------

struct LinkRow {
    enum class Kind { Added, Removed, Moved, Waiting } kind = Kind::Added;
    bool onHub = false;
    std::string id;  // "" for Moved: the order of the whole list
};

// Hub first; within a side added, removed, order, waiting.
std::vector<LinkRow> reviewRows(const LinkPlan &plan);

} // namespace plorg_link
