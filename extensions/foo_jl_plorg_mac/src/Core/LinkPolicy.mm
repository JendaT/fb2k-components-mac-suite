//
//  LinkPolicy.mm
//  foo_plorg_mac
//
//  Decisions around a playlist link. See LinkPolicy.h.
//

#include "LinkPolicy.h"

#include <algorithm>
#include <cstdint>
#include <cstdio>
#include <unordered_map>
#include <unordered_set>

namespace plorg_link {

namespace {

typedef std::vector<std::string> StringList;
typedef std::unordered_map<std::string, size_t> Counts;

Counts countsOf(const StringList &list) {
    Counts counts;
    for (const std::string &s : list) counts[s]++;
    return counts;
}

bool contains(const std::set<std::string> &set, const StringList &list) {
    return std::any_of(list.begin(), list.end(), [&](const std::string &s) { return set.count(s) > 0; });
}

// An id that says the item has no match on the other side, see assignIds().
bool isUnmatchedId(const std::string &id) {
    return id.compare(0, 4, "hub:") == 0 || id.compare(0, 7, "remote:") == 0;
}

// The last name in a path, with Traktor's "/:" as a separator too.
std::string fileName(const std::string &native) {
    size_t slash = native.rfind('/');
    if (slash == std::string::npos) return native;
    size_t from = slash + 1;
    if (from < native.size() && native[from] == ':') from++;
    return native.substr(from);
}

} // namespace

LinkItems linkItems(const StringList &ids, const StringList &natives) {
    LinkItems items;
    items.reserve(ids.size());
    for (size_t i = 0; i < ids.size(); i++) {
        items.push_back({ids[i], i < natives.size() ? natives[i] : std::string()});
    }
    return items;
}

StringList idsOf(const LinkItems &items) {
    StringList out;
    out.reserve(items.size());
    for (const LinkBaseItem &item : items) out.push_back(item.id);
    return out;
}

StringList nativesOf(const LinkItems &items) {
    StringList out;
    out.reserve(items.size());
    for (const LinkBaseItem &item : items) out.push_back(item.native);
    return out;
}

// --- What to do with a link ---------------------------------------------------

LinkAction decideLink(const LinkPlan &plan, const LinkFacts &facts) {
    if (plan.paused) return LinkAction::Pause;
    if (plan.nothingToDo && !facts.remoteIsNew) return LinkAction::Settle;
    bool look = facts.firstSync || facts.remoteChanged || facts.hubUntrusted || facts.lostWrite ||
                plan.hubChanged || plan.orderConflict || contains(facts.unconfirmed, plan.addRemote) ||
                (plan.bigRemovalRemote && !removalsApproved(plan.removeRemote, facts.approvedRemovals));
    return look ? LinkAction::Review : LinkAction::Write;
}

bool removalsApproved(const StringList &removals, const StringList &approved) {
    Counts left = countsOf(approved);
    for (const std::string &id : removals) {
        auto found = left.find(id);
        if (found == left.end() || found->second == 0) return false;
        found->second--;
    }
    return true;
}

bool sameOutcome(const LinkPlan &a, const LinkPlan &b) {
    return a.paused == b.paused && a.newHub == b.newHub && a.newRemote == b.newRemote &&
           a.addHub == b.addHub && a.removeHub == b.removeHub && a.addRemote == b.addRemote &&
           a.removeRemote == b.removeRemote;
}

bool nothingPending(const LinkRecord &link, const StringList &hubNatives) {
    if (link.state != "ok" || !link.firstSync.empty() || link.lostWrite || link.preWriteDoubtful) return false;
    if (link.baseHub.size() != hubNatives.size() || link.baseHub.size() != link.baseRemote.size()) return false;
    for (size_t i = 0; i < hubNatives.size(); i++) {
        if (link.baseHub[i].native != hubNatives[i] || link.baseHub[i].id != link.baseRemote[i].id) return false;
    }
    return true;
}

std::string listsFingerprint(const StringList &hubNatives, const StringList &remoteNatives) {
    uint64_t h = 14695981039346656037ULL;  // FNV-1a
    auto add = [&](unsigned char c) {
        h ^= c;
        h *= 1099511628211ULL;
    };
    for (const StringList *list : {&hubNatives, &remoteNatives}) {
        for (const std::string &s : *list) {
            for (char c : s) add((unsigned char)c);
            add('\0');
        }
        add(1);
    }
    char text[24];
    snprintf(text, sizeof(text), "%016llx", (unsigned long long)h);
    return text;
}

// --- Bases ---------------------------------------------------------------------

LinkBases basesAfter(const LinkPlan &plan, const LinkItems &hub, const LinkItems &remote,
                     const LinkItems &oldHub) {
    std::unordered_map<std::string, StringList> natives, oldNatives;
    for (const LinkBaseItem &item : hub) natives[item.id].push_back(item.native);
    for (const LinkBaseItem &item : oldHub) oldNatives[item.id].push_back(item.native);

    LinkBases bases;
    Counts seen;
    for (const std::string &id : hubBaseAfter(plan, idsOf(hub), idsOf(remote))) {
        size_t copy = seen[id]++;
        const StringList &here = natives[id];
        std::string native;
        if (copy < here.size()) {
            native = here[copy];
        } else {
            // Not in the hub any more, but not off the remote yet.
            const StringList &before = oldNatives[id];
            if (!before.empty()) native = before.back();
        }
        bases.hub.push_back({id, native});
    }
    bases.remote = remote;
    return bases;
}

LinkItems trimmedBase(const LinkItems &base, const StringList &natives) {
    Counts left = countsOf(natives);
    LinkItems out;
    out.reserve(base.size());
    for (const LinkBaseItem &item : base) {
        auto found = left.find(item.native);
        if (found == left.end() || found->second == 0) continue;
        found->second--;
        out.push_back(item);
    }
    return out;
}

void distrustHub(LinkRecord &link, const StringList &hubNatives) {
    link.baseHub = trimmedBase(link.baseHub, hubNatives);
    link.preWriteBaseHub = trimmedBase(link.preWriteBaseHub, hubNatives);
}

void replaceItems(LinkItems &base, const Replacements &replaced) {
    if (base.empty() || replaced.empty()) return;
    std::unordered_map<std::string, std::vector<size_t>> places;  // native -> in base, last first
    for (size_t i = base.size(); i-- > 0;) places[base[i].native].push_back(i);
    for (const auto &change : replaced) {
        if (change.first == change.second) continue;
        auto found = places.find(change.first);
        if (found == places.end() || found->second.empty()) continue;
        size_t at = found->second.back();
        found->second.pop_back();
        base[at].native = change.second;
        places[change.second].push_back(at);
    }
}

void replaceHubItems(LinkRecord &link, const Replacements &replaced) {
    replaceItems(link.baseHub, replaced);
    replaceItems(link.preWriteBaseHub, replaced);
}

void rememberWrite(LinkRecord &link, const StringList &remoteNatives, int64_t now) {
    link.preWriteValid = true;
    link.preWriteDoubtful = false;
    link.preWriteRemote = remoteNatives;
    link.preWriteBaseHub = link.baseHub;
    link.preWriteBaseRemote = link.baseRemote;
    link.preWriteTime = now;
}

bool writeWasLost(const LinkRecord &link, const StringList &remoteNatives) {
    if (!link.preWriteValid || remoteNatives == nativesOf(link.baseRemote)) return false;
    return link.preWriteDoubtful || remoteNatives == link.preWriteRemote;
}

void revertWrite(LinkRecord &link) {
    link.baseHub = link.preWriteBaseHub;
    link.baseRemote = link.preWriteBaseRemote;
    link.lostWrite = true;
    forgetWrite(link);
}

void forgetWrite(LinkRecord &link) {
    link.preWriteValid = false;
    link.preWriteDoubtful = false;
    link.preWriteRemote.clear();
    link.preWriteBaseHub.clear();
    link.preWriteBaseRemote.clear();
}

bool creationWasLost(const LinkRecord &link) {
    return link.preWriteValid && link.preWriteRemote.empty() && link.preWriteBaseRemote.empty() &&
           !link.remoteName.empty();
}

bool looksMoved(const LinkItems &now, const LinkItems &base, const StringList &other) {
    std::unordered_set<std::string> came;  // file names
    {
        std::unordered_set<std::string> known;
        for (const LinkBaseItem &item : base) known.insert(item.native);
        for (const LinkBaseItem &item : now) {
            if (isUnmatchedId(item.id) && !known.count(item.native)) came.insert(fileName(item.native));
        }
    }
    if (came.empty()) return false;

    std::unordered_set<std::string> here, there(other.begin(), other.end());
    for (const LinkBaseItem &item : now) here.insert(item.id);
    return std::any_of(base.begin(), base.end(), [&](const LinkBaseItem &item) {
        return !here.count(item.id) && there.count(item.id) && came.count(fileName(item.native));
    });
}

// --- Review ----------------------------------------------------------------------

std::vector<LinkRow> reviewRows(const LinkPlan &plan) {
    std::vector<LinkRow> rows;
    auto add = [&](bool onHub, LinkRow::Kind kind, const StringList &ids) {
        for (const std::string &id : ids) {
            LinkRow row;
            row.kind = kind;
            row.onHub = onHub;
            row.id = id;
            rows.push_back(std::move(row));
        }
    };
    for (bool onHub : {true, false}) {
        add(onHub, LinkRow::Kind::Added, onHub ? plan.addHub : plan.addRemote);
        add(onHub, LinkRow::Kind::Removed, onHub ? plan.removeHub : plan.removeRemote);
        if (onHub ? plan.hubReordered : plan.remoteReordered) add(onHub, LinkRow::Kind::Moved, {""});
        add(onHub, LinkRow::Kind::Waiting, onHub ? plan.waitingHub : plan.waitingRemote);
    }
    return rows;
}

} // namespace plorg_link
