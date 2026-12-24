//
//  LinkPlanner.h
//  foo_plorg_mac
//
//  Pure logic behind playlist links: merging the foobar2000 playlist (the hub)
//  with a linked playlist elsewhere (the remote), turning a new list into
//  playlist edits, and giving list items their shared ids. C++ standard library
//  only (no foobar2000 SDK), so Scripts/run_tests.sh compiles it standalone.
//

#pragma once

#include <cstddef>
#include <functional>
#include <map>
#include <set>
#include <string>
#include <vector>

namespace plorg_link {

enum class LinkMode { Merge, TakeRemote, TakeHub };
enum class LinkOrder { Auto, Hub, Remote };

// Lists are shared ids in playlist order. The bases are what each side held
// after the last sync.
struct LinkPlanInput {
    std::vector<std::string> hub, remote, baseHub, baseRemote;
    bool firstSync = false;                  // no base: baseHub and baseRemote are ignored
    std::set<std::string> notInRemote;       // ids that can't be placed on the remote now
    std::set<std::string> notInHub;          // ids that can't be placed in the hub now
    LinkMode mode = LinkMode::Merge;
    LinkOrder order = LinkOrder::Auto;       // Merge only; TakeX takes X's order too
    bool remoteDuplicates = true;            // the remote can hold a track more than once
};

struct LinkPlan {
    std::vector<std::string> newHub, newRemote;
    std::vector<std::string> addHub, removeHub, addRemote, removeRemote;  // one entry per copy
    std::vector<std::string> waitingRemote;  // in the hub, can't be placed on the remote
    std::vector<std::string> waitingHub;     // on the remote, can't be placed in the hub
    bool hubChanged = false, remoteChanged = false;
    bool hubReordered = false, remoteReordered = false;  // tracks that stay change their order
    bool orderConflict = false;              // both sides reordered, differently
    bool bigRemovalHub = false, bigRemovalRemote = false;
    bool nothingToDo = false;
    bool paused = false;                     // a list holds an unknown id ("")
    // The bases to store once newHub is in the playlist and newRemote is not
    // written yet. Only right when the playlist took newHub exactly; otherwise
    // see hubBaseAfter().
    std::vector<std::string> baseHubAfterHubHalf, baseRemoteAfterHubHalf;
};

// What both sides should hold. With an unknown id ("") in hub or remote the
// plan is paused: both lists stay as they are and nothingToDo is set.
LinkPlan planLink(const LinkPlanInput &input);

// The hub's base after one half of plan was written, from what each side then
// really holds. An id the plan takes off the remote but the remote still has
// stays in the base: it left the hub, so it must not come back as the remote's
// own addition.
std::vector<std::string> hubBaseAfter(const LinkPlan &plan, const std::vector<std::string> &hub,
                                      const std::vector<std::string> &remote);

// Edits that turn `from` into `to`, in the order the playlist API takes them:
// remove, append at the end, reorder.
struct ListEdit {
    std::vector<size_t> remove;  // indices into `from`, ascending
    std::vector<size_t> append;  // indices into `to`, ascending: appended at the end after the removals
    // order[newPos] = position after removals and appends; empty = already
    // right. The meaning playlist_reorder_items has, so it can be passed as is.
    std::vector<size_t> order;
};

ListEdit editList(const std::vector<std::string> &from, const std::vector<std::string> &to);

// One item of a base: the shared id, and the hub location or the remote's key.
struct LinkBaseItem {
    std::string id, native;
};

// Ids for natives, in order; "" = unknown. A native in base keeps the id it has
// there, the n-th copy the n-th one's; `replaced` maps a new native to the one
// it took the place of, whose id it takes over; anything else is resolved.
//
// The id of an item without a match ("hub:..." or "remote:...") is not kept
// when resolve() knows a better one: a waiting track can find its match later.
std::vector<std::string> assignIds(const std::vector<std::string> &natives,
                                   const std::vector<LinkBaseItem> &base,
                                   const std::map<std::string, std::string> &replaced,
                                   const std::function<std::string(const std::string &)> &resolve);

} // namespace plorg_link
