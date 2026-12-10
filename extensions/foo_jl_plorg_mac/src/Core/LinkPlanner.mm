//
//  LinkPlanner.mm
//  foo_plorg_mac
//
//  Pure logic behind playlist links. See LinkPlanner.h.
//

#include "LinkPlanner.h"

#include <algorithm>
#include <cstdint>
#include <string_view>
#include <unordered_map>

namespace plorg_link {

namespace {

typedef std::vector<std::string> StringList;
typedef std::vector<size_t> Numbers;

const size_t kNone = SIZE_MAX;

const size_t kBigRemovalCount = 10;  // more than this, or
const size_t kBigRemovalMin = 3;     // at least this and more than a fifth of the side

// Ids as small numbers, the same in every list of a plan.
class IdTable {
public:
    Numbers add(const StringList &list) {
        Numbers out;
        out.reserve(list.size());
        for (const std::string &id : list) {
            auto found = numbers_.emplace(id, names_.size());
            if (found.second) names_.push_back(&found.first->first);
            out.push_back(found.first->second);
        }
        return out;
    }
    size_t count() const { return names_.size(); }
    const std::string &name(size_t id) const { return *names_[id]; }

private:
    std::unordered_map<std::string, size_t> numbers_;
    std::vector<const std::string *> names_;  // keys of numbers_, which never move
};

// How often each id is in list.
Numbers copyCounts(const Numbers &list, size_t idCount) {
    Numbers counts(idCount, 0);
    for (size_t id : list) counts[id]++;
    return counts;
}

// The n-th copy of an id is an element of its own. Numbers for all of them.
class Elements {
public:
    explicit Elements(const Numbers &mostCopies) {
        for (size_t id = 0; id < mostCopies.size(); id++) {
            first_.push_back(ids_.size());
            for (size_t copy = 1; copy <= mostCopies[id]; copy++) {
                ids_.push_back(id);
                copies_.push_back(copy);
            }
        }
    }
    size_t count() const { return ids_.size(); }
    size_t idCount() const { return first_.size(); }
    size_t id(size_t element) const { return ids_[element]; }
    size_t copy(size_t element) const { return copies_[element]; }  // from 1

    Numbers of(const Numbers &list) const {
        Numbers seen(first_.size(), 0), out;
        out.reserve(list.size());
        for (size_t id : list) out.push_back(first_[id] + seen[id]++);
        return out;
    }

    // The elements whose copy number is at most limit[id], in order.
    Numbers within(const Numbers &elements, const Numbers &limit) const {
        Numbers out;
        for (size_t e : elements) {
            if (copies_[e] <= limit[ids_[e]]) out.push_back(e);
        }
        return out;
    }

    StringList names(const Numbers &elements, const IdTable &ids) const {
        StringList out;
        out.reserve(elements.size());
        for (size_t e : elements) out.push_back(ids.name(ids_[e]));
        return out;
    }

private:
    Numbers first_;          // by id: its first copy's element
    Numbers ids_, copies_;   // by element
};

// Position of each element in list, kNone for those not in it.
Numbers positions(const Numbers &list, size_t elementCount) {
    Numbers at(elementCount, kNone);
    for (size_t i = 0; i < list.size(); i++) at[list[i]] = i;
    return at;
}

// True when the elements in both lists, and also in alsoIn if given, come in a
// different order.
bool ordersDiffer(const Numbers &a, const Numbers &b, size_t elementCount,
                  const Numbers *alsoInPositions = nullptr) {
    Numbers at = positions(b, elementCount);
    size_t last = 0;
    for (size_t e : a) {
        if (at[e] == kNone || (alsoInPositions && (*alsoInPositions)[e] == kNone)) continue;
        if (at[e] < last) return true;
        last = at[e];
    }
    return false;
}

// Both lists in one: primary's order, with the elements only in other put right
// after the nearest element before them that both have, or right before the
// first one both have, or at the end.
//
// sharedCopies: how many copies of each id end up on both sides. A copy that
// stays on one side never goes in front of those, or the same plan made again
// would take it for one of them and move things around.
Numbers weave(const Numbers &primary, const Numbers &other, const Elements &elements,
              const Numbers &sharedCopies) {
    const Numbers inPrimary = positions(primary, elements.count());
    Numbers lastCommon(elements.idCount(), kNone);  // by id: position in primary
    for (size_t e : other) {
        size_t at = inPrimary[e];
        if (at == kNone) continue;
        size_t &last = lastCommon[elements.id(e)];
        if (last == kNone || at > last) last = at;
    }

    std::vector<Numbers> behind(primary.size());
    Numbers leading;
    size_t firstCommon = kNone, before = kNone;
    for (size_t e : other) {
        if (inPrimary[e] != kNone) {
            before = inPrimary[e];
            if (firstCommon == kNone) firstCommon = before;
            continue;
        }
        if (before == kNone) {
            leading.push_back(e);
            continue;
        }
        size_t place = before;
        size_t id = elements.id(e);
        bool oneSided = elements.copy(e) > sharedCopies[id];
        if (oneSided && lastCommon[id] != kNone && lastCommon[id] > place) place = lastCommon[id];
        behind[place].push_back(e);
    }

    Numbers out;
    out.reserve(primary.size() + other.size());
    for (size_t i = 0; i < primary.size(); i++) {
        if (i == firstCommon) out.insert(out.end(), leading.begin(), leading.end());
        out.push_back(primary[i]);
        out.insert(out.end(), behind[i].begin(), behind[i].end());
    }
    if (firstCommon == kNone) out.insert(out.end(), leading.begin(), leading.end());
    return out;
}

// One id's copies on each side and in the bases, and where it can be placed.
struct IdState {
    size_t hub = 0, remote = 0, baseHub = 0, baseRemote = 0;
    bool canPlaceInHub = true, canPlaceOnRemote = true;
};

struct CopiesAfter {
    size_t hub = 0, remote = 0;
};

CopiesAfter copiesAfter(const IdState &s, LinkMode mode, bool remoteDuplicates) {
    size_t hub = s.hub, remote = s.remote, baseHub = s.baseHub, baseRemote = s.baseRemote;
    if (!remoteDuplicates) {
        // All copies on a side are one element.
        hub = std::min<size_t>(hub, 1);
        remote = std::min<size_t>(remote, 1);
        baseHub = std::min<size_t>(baseHub, 1);
        baseRemote = std::min<size_t>(baseRemote, 1);
    }

    CopiesAfter after;
    for (size_t n = 1; n <= std::max(hub, remote); n++) {
        bool inHub = n <= hub, inRemote = n <= remote;
        bool inBaseHub = n <= baseHub, inBaseRemote = n <= baseRemote;
        bool gone = false;
        switch (mode) {
            case LinkMode::Merge: {
                bool removedInHub = inBaseHub && !inHub;
                bool removedOnRemote = inBaseRemote && !inRemote;
                bool addedInHub = inHub && !inBaseHub;
                bool addedOnRemote = inRemote && !inBaseRemote;
                gone = (removedInHub && !addedOnRemote) || (removedOnRemote && !addedInHub);
                break;
            }
            case LinkMode::TakeHub:
                gone = !inHub && s.canPlaceInHub;
                break;
            case LinkMode::TakeRemote:
                gone = !inRemote && s.canPlaceOnRemote;
                break;
        }
        if (gone) continue;
        if (inHub || s.canPlaceInHub) after.hub++;
        if (inRemote || s.canPlaceOnRemote) after.remote++;
    }

    if (!remoteDuplicates) {
        // They stay or go together.
        if (after.hub > 0 && s.hub > 0) after.hub = s.hub;
        if (after.remote > 0 && s.remote > 0) after.remote = s.remote;
    }
    return after;
}

bool isBigRemoval(size_t removed, size_t sizeBefore, size_t sizeAfter) {
    if (removed > kBigRemovalCount) return true;
    if (removed >= kBigRemovalMin && removed * 5 > sizeBefore) return true;
    return sizeBefore > 0 && sizeAfter == 0;
}

bool hasUnknownId(const StringList &list) {
    for (const std::string &id : list) {
        if (id.empty()) return true;
    }
    return false;
}

// An id given to an item that has no match on the other side.
bool isUnmatchedId(const std::string &id) {
    return id.compare(0, 4, "hub:") == 0 || id.compare(0, 7, "remote:") == 0;
}

} // namespace

LinkPlan planLink(const LinkPlanInput &input) {
    LinkPlan plan;
    if (hasUnknownId(input.hub) || hasUnknownId(input.remote)) {
        plan.newHub = input.hub;
        plan.newRemote = input.remote;
        plan.baseHubAfterHubHalf = input.baseHub;
        plan.baseRemoteAfterHubHalf = input.baseRemote;
        plan.nothingToDo = true;
        plan.paused = true;
        return plan;
    }

    IdTable ids;
    const Numbers hubIds = ids.add(input.hub);
    const Numbers remoteIds = ids.add(input.remote);
    const Numbers baseHubIds = input.firstSync ? Numbers() : ids.add(input.baseHub);
    const Numbers baseRemoteIds = input.firstSync ? Numbers() : ids.add(input.baseRemote);
    const size_t idCount = ids.count();

    // Membership: how many copies of each id stay on, or get to, each side.
    const Numbers inHub = copyCounts(hubIds, idCount);
    const Numbers inRemote = copyCounts(remoteIds, idCount);
    const Numbers inBaseHub = copyCounts(baseHubIds, idCount);
    const Numbers inBaseRemote = copyCounts(baseRemoteIds, idCount);
    Numbers mostCopies(idCount), toHub(idCount), toRemote(idCount), shared(idCount);
    for (size_t id = 0; id < idCount; id++) {
        IdState s;
        s.hub = inHub[id];
        s.remote = inRemote[id];
        s.baseHub = inBaseHub[id];
        s.baseRemote = inBaseRemote[id];
        s.canPlaceInHub = input.notInHub.count(ids.name(id)) == 0;
        s.canPlaceOnRemote = input.notInRemote.count(ids.name(id)) == 0;
        CopiesAfter after = copiesAfter(s, input.mode, input.remoteDuplicates);
        toHub[id] = after.hub;
        toRemote[id] = after.remote;
        shared[id] = std::min(after.hub, after.remote);
        mostCopies[id] = std::max(std::max(s.hub, s.remote), std::max(s.baseHub, s.baseRemote));
    }

    // Order.
    const Elements elements(mostCopies);
    const size_t elementCount = elements.count();
    const Numbers hub = elements.of(hubIds);
    const Numbers remote = elements.of(remoteIds);
    bool remoteOrder = false;
    if (input.mode == LinkMode::Merge) {
        const Numbers atHub = positions(hub, elementCount);
        const Numbers atRemote = positions(remote, elementCount);
        bool hubMoved = ordersDiffer(elements.of(baseHubIds), hub, elementCount, &atRemote);
        bool remoteMoved = ordersDiffer(elements.of(baseRemoteIds), remote, elementCount, &atHub);
        plan.orderConflict = hubMoved && remoteMoved && ordersDiffer(hub, remote, elementCount);
        if (input.order != LinkOrder::Auto) {
            remoteOrder = input.order == LinkOrder::Remote;
        } else {
            remoteOrder = input.firstSync || plan.orderConflict || (remoteMoved && !hubMoved);
        }
    } else {
        remoteOrder = input.mode == LinkMode::TakeRemote;
    }

    const Numbers hubKept = elements.within(hub, toHub);
    const Numbers remoteKept = elements.within(remote, toRemote);
    const Numbers merged = remoteOrder ? weave(remoteKept, hubKept, elements, shared)
                                       : weave(hubKept, remoteKept, elements, shared);
    plan.newHub = elements.names(elements.within(merged, toHub), ids);

    // The remote's list comes from the new hub list, not from `merged`: so it
    // is the same when it is planned again later, with the hub already changed.
    const Numbers newHub = elements.of(ids.add(plan.newHub));
    const Numbers newRemote = weave(elements.within(newHub, toRemote), remoteKept, elements, shared);
    plan.newRemote = elements.names(newRemote, ids);

    for (size_t e : merged) {
        if (!input.remoteDuplicates && elements.copy(e) > 1) continue;
        size_t id = elements.id(e);
        if (elements.copy(e) > toRemote[id]) plan.waitingRemote.push_back(ids.name(id));
        if (elements.copy(e) > toHub[id]) plan.waitingHub.push_back(ids.name(id));
    }

    auto difference = [&](const Numbers &list, const Numbers &without) {
        Numbers out;
        const Numbers at = positions(without, elementCount);
        for (size_t e : list) {
            if (at[e] == kNone) out.push_back(e);
        }
        return elements.names(out, ids);
    };
    const Numbers newRemoteAsList = elements.of(ids.add(plan.newRemote));
    plan.addHub = difference(newHub, hub);
    plan.removeHub = difference(hub, newHub);
    plan.addRemote = difference(newRemoteAsList, remote);
    plan.removeRemote = difference(remote, newRemoteAsList);

    plan.hubChanged = plan.newHub != input.hub;
    plan.remoteChanged = plan.newRemote != input.remote;
    plan.nothingToDo = !plan.hubChanged && !plan.remoteChanged;
    plan.hubReordered = ordersDiffer(hub, newHub, elementCount);
    plan.remoteReordered = ordersDiffer(remote, newRemoteAsList, elementCount);
    plan.bigRemovalHub = isBigRemoval(plan.removeHub.size(), input.hub.size(), plan.newHub.size());
    plan.bigRemovalRemote =
        isBigRemoval(plan.removeRemote.size(), input.remote.size(), plan.newRemote.size());

    plan.baseHubAfterHubHalf = hubBaseAfter(plan, plan.newHub, input.remote);
    plan.baseRemoteAfterHubHalf = input.remote;
    return plan;
}

std::vector<std::string> hubBaseAfter(const LinkPlan &plan, const std::vector<std::string> &hub,
                                      const std::vector<std::string> &remote) {
    IdTable ids;
    const Numbers hubIds = ids.add(hub);
    const Numbers remoteIds = ids.add(remote);
    const Numbers plannedIds = ids.add(plan.newRemote);
    const Numbers removedIds = ids.add(plan.removeRemote);
    const size_t idCount = ids.count();
    const Numbers inHub = copyCounts(hubIds, idCount);
    const Numbers inRemote = copyCounts(remoteIds, idCount);
    const Numbers planned = copyCounts(plannedIds, idCount);
    const Numbers removed = copyCounts(removedIds, idCount);

    // The copies both sides have, and the ones still to be taken off, both in
    // the remote's order.
    Numbers both, leaving, seen(idCount, 0);
    for (size_t id : remoteIds) {
        size_t copy = ++seen[id];
        if (copy <= inHub[id]) both.push_back(id);
        if (copy > planned[id] && removed[id] > 0) leaving.push_back(id);
    }

    // The hub's list, with the copies both sides have in the remote's order, so
    // that an order not written to the remote yet still counts as the hub's.
    StringList out;
    out.reserve(hubIds.size() + leaving.size());
    size_t next = 0;
    std::fill(seen.begin(), seen.end(), 0);
    for (size_t id : hubIds) {
        bool inBoth = ++seen[id] <= inRemote[id];
        out.push_back(ids.name(inBoth ? both[next++] : id));
    }
    for (size_t id : leaving) out.push_back(ids.name(id));
    return out;
}

ListEdit editList(const std::vector<std::string> &from, const std::vector<std::string> &to) {
    // The n-th copy of an id in `from` becomes the n-th one in `to`.
    struct Wanted {
        Numbers places;   // in `to`
        size_t taken = 0;
    };
    std::unordered_map<std::string_view, Wanted> wanted;
    for (size_t i = 0; i < to.size(); i++) wanted[to[i]].places.push_back(i);

    ListEdit edit;
    Numbers current(to.size(), kNone);  // by place in `to`: position after removals and appends
    size_t length = 0;
    for (size_t i = 0; i < from.size(); i++) {
        auto found = wanted.find(from[i]);
        if (found == wanted.end() || found->second.taken == found->second.places.size()) {
            edit.remove.push_back(i);
            continue;
        }
        current[found->second.places[found->second.taken++]] = length++;
    }
    for (size_t i = 0; i < to.size(); i++) {
        if (current[i] != kNone) continue;
        edit.append.push_back(i);
        current[i] = length++;
    }
    for (size_t i = 0; i < to.size(); i++) {
        if (current[i] == i) continue;
        edit.order = std::move(current);
        break;
    }
    return edit;
}

std::vector<std::string> assignIds(const std::vector<std::string> &natives,
                                   const std::vector<LinkBaseItem> &base,
                                   const std::map<std::string, std::string> &replaced,
                                   const std::function<std::string(const std::string &)> &resolve) {
    struct Known {
        Numbers items;   // in base
        size_t taken = 0;
    };
    std::unordered_map<std::string_view, Known> known;
    for (size_t i = 0; i < base.size(); i++) known[base[i].native].items.push_back(i);

    auto keep = [&](size_t item, const std::string &native) -> std::string {
        const std::string &id = base[item].id;
        if (!isUnmatchedId(id)) return id;
        std::string better = resolve(native);
        return better.empty() ? id : better;
    };

    StringList ids(natives.size());
    Numbers left;  // in natives: not in base, or more copies than there
    for (size_t i = 0; i < natives.size(); i++) {
        auto found = known.find(natives[i]);
        if (found == known.end() || found->second.taken == found->second.items.size()) {
            left.push_back(i);
            continue;
        }
        ids[i] = keep(found->second.items[found->second.taken++], natives[i]);
    }

    for (size_t i : left) {
        // Took the place of an item that is in base and not in the list anymore?
        Known *source = nullptr;
        auto step = replaced.find(natives[i]);
        for (size_t hops = 0; step != replaced.end() && hops < replaced.size(); hops++) {
            auto found = known.find(step->second);
            if (found != known.end() && found->second.taken < found->second.items.size()) {
                source = &found->second;
                break;
            }
            step = replaced.find(step->second);
        }
        if (source) {
            ids[i] = keep(source->items[source->taken++], natives[i]);
            continue;
        }
        auto found = known.find(natives[i]);
        ids[i] = found != known.end() ? keep(found->second.items.back(), natives[i])
                                      : resolve(natives[i]);
    }
    return ids;
}

} // namespace plorg_link
