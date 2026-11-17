//
//  FakeRouterHost.h
//  foo_simplaylist_mac
//
//  A host for shared/JLPlayRouterCore.h's Router with no SDK: playlists with GUIDs that are never reused, their tracks,
//  their two properties (role and origin), a lock mask, undo and redo stacks and a focus; the queue; the active
//  playlist; configStore's ints, GUIDs and strings; and a random source a test scripts. A track is a number, its path
//  "/t/<number>" with subsong 0, so its trackKey is stable.
//
//  Every write the Router makes goes into calls, in order, as text a test compares exactly ("undoBackup(2)",
//  "add(2,3)", "setProperty(2,origin)", "start(2,1)", ...), and every config write into configWrites. Reads aren't
//  logged, but counted: reads counts every host read except the mode's (modeReads), so a test can hold mode 0 to "one
//  read of the mode, nothing else". A lock refuses the writes its mask names, as the host's does, and logs the refusal.
//
//  The helpers below the host's methods are the test's own edits (another component's, or the user's): not logged.
//  duplicate copies both properties, as a duplicate made with side info copies the tag (measured), and names the copy
//  "<name> (copy)"; restore puts a removed playlist back at the end with a new GUID, its name and its properties, as a
//  recycler restore does; rename renames.
//
//  No "Tests" suffix in the name, so run_tests.sh doesn't make a binary of it.
//

#pragma once

#include "../../../shared/JLPlayRouterCore.h"

#include <cstddef>
#include <cstdint>
#include <map>
#include <optional>
#include <string>
#include <string_view>
#include <vector>

namespace jl_router_test {

using jl_router::Id;
using jl_router::Prop;
using jl_router::QueueEntry;
using jl_router::Role;

struct FakeList {
    Id id{};
    std::string name;
    std::vector<uint64_t> items;
    std::optional<std::string> role;    // the role property's bytes
    std::optional<std::string> origin;  // the origin property's bytes
    uint32_t lockMask = 0;
    std::optional<size_t> focus;
    std::vector<std::vector<uint64_t>> undo, redo;
};

class FakeRouterHost {
public:
    using Items = std::vector<uint64_t>;

    // State a test sets and reads.
    std::vector<FakeList> lists;
    std::optional<size_t> active;
    std::vector<QueueEntry> queue;  // a track's number is its handle and its identity
    std::map<std::string, int64_t> ints;
    std::map<std::string, Id> guids;
    std::map<std::string, std::string> strings;
    std::vector<uint64_t> randoms;  // random64 hands these out in order, then 1000, 1001, ...
    bool createFails = false;

    // What the Router did.
    std::vector<std::string> calls;
    std::vector<std::string> configWrites;
    size_t reads = 0;
    size_t modeReads = 0;
    size_t propertyReads = 0;
    size_t nameReads = 0;

    // ---- The host, as JLPlayRouterCore.h's header lists it

    size_t playlistCount() {
        reads++;
        return lists.size();
    }
    Id guidAt(size_t playlist) {
        reads++;
        return lists.at(playlist).id;
    }
    std::string nameAt(size_t playlist) {
        reads++;
        nameReads++;
        return lists.at(playlist).name;
    }
    std::optional<std::string> getProperty(size_t playlist, Prop which) {
        reads++;
        propertyReads++;
        const FakeList &list = lists.at(playlist);
        return which == Prop::Role ? list.role : list.origin;
    }
    void setProperty(size_t playlist, Prop which, std::string_view bytes) {
        FakeList &list = lists.at(playlist);
        if (which == Prop::Role) {
            calls.push_back("setProperty(" + std::to_string(playlist) + ",role," + std::string(bytes) + ")");
            list.role = std::string(bytes);
        } else {
            calls.push_back("setProperty(" + std::to_string(playlist) + ",origin)");
            list.origin = std::string(bytes);
        }
    }
    std::optional<size_t> createAtEnd(std::string_view name) {
        calls.push_back("createAtEnd(" + std::string(name) + ")");
        if (createFails) return std::nullopt;
        FakeList list;
        list.id = newId();
        list.name = std::string(name);
        lists.push_back(std::move(list));
        return lists.size() - 1;
    }
    Items snapshot(size_t playlist) {
        reads++;
        return lists.at(playlist).items;
    }
    size_t size(const Items &items) { return items.size(); }
    Items single(const Items &items, size_t item) { return Items{items.at(item)}; }
    bool sameItems(size_t playlist, const Items &items) {
        reads++;
        return lists.at(playlist).items == items;
    }
    uint64_t trackKey(const Items &items, size_t item) { return jl_router::trackKey(pathOf(items.at(item)), 0); }
    void undoBackup(size_t playlist) {
        calls.push_back("undoBackup(" + std::to_string(playlist) + ")");
        FakeList &list = lists.at(playlist);
        list.undo.push_back(list.items);
        list.redo.clear();
    }
    void clear(size_t playlist) {
        FakeList &list = lists.at(playlist);
        if (list.lockMask & jl_router::kFilterRemove) {
            calls.push_back("clear(" + std::to_string(playlist) + ") refused");
            return;
        }
        calls.push_back("clear(" + std::to_string(playlist) + ")");
        list.items.clear();
        list.focus.reset();
    }
    void add(size_t playlist, const Items &items) {
        FakeList &list = lists.at(playlist);
        if (list.lockMask & jl_router::kFilterAdd) {
            calls.push_back("add(" + std::to_string(playlist) + "," + std::to_string(items.size()) + ") refused");
            return;
        }
        calls.push_back("add(" + std::to_string(playlist) + "," + std::to_string(items.size()) + ")");
        list.items.insert(list.items.end(), items.begin(), items.end());
    }
    void setFocus(size_t playlist, size_t item) {
        calls.push_back("setFocus(" + std::to_string(playlist) + "," + std::to_string(item) + ")");
        lists.at(playlist).focus = item;
    }
    uint32_t lockMask(size_t playlist) {
        reads++;
        return lists.at(playlist).lockMask;
    }
    std::optional<size_t> activePlaylist() {
        reads++;
        return active;
    }
    std::vector<QueueEntry> queueContents(Items &handles) {
        reads++;
        handles.clear();
        for (const QueueEntry &entry : queue) handles.push_back(entry.handle);
        return queue;
    }
    std::optional<uint64_t> itemIdentity(size_t playlist, size_t item) {
        reads++;
        if (playlist >= lists.size() || item >= lists[playlist].items.size()) return std::nullopt;
        return lists[playlist].items[item];
    }
    void queueFlush() {
        calls.push_back("queueFlush");
        queue.clear();
    }
    void queueAddHandle(const Items &items, size_t item) {
        calls.push_back("queueAddHandle(" + std::to_string(items.at(item)) + ")");
        queue.push_back(QueueEntry{true, SIZE_MAX, SIZE_MAX, items.at(item)});
    }
    void queueAddPosition(size_t playlist, size_t item) {
        calls.push_back("queueAddPosition(" + std::to_string(playlist) + "," + std::to_string(item) + ")");
        queue.push_back(QueueEntry{false, playlist, item, lists.at(playlist).items.at(item)});
    }
    void start(size_t playlist, size_t item) {
        calls.push_back("start(" + std::to_string(playlist) + "," + std::to_string(item) + ")");
    }
    int64_t readInt(const char *key, int64_t fallback) {
        if (std::string_view(key) == jl_router::kModeKey) {
            modeReads++;
        } else {
            reads++;
        }
        const auto found = ints.find(key);
        return found == ints.end() ? fallback : found->second;
    }
    std::optional<Id> readGuid(const char *key) {
        reads++;
        const auto found = guids.find(key);
        if (found == guids.end()) return std::nullopt;
        return found->second;
    }
    void writeGuid(const char *key, const Id &id) {
        configWrites.push_back("writeGuid(" + std::string(key) + ")");
        guids[key] = id;
    }
    std::string readString(const char *key) {
        reads++;
        const auto found = strings.find(key);
        return found == strings.end() ? std::string() : found->second;
    }
    void writeString(const char *key, std::string_view value) {
        configWrites.push_back("writeString(" + std::string(key) + ")");
        strings[key] = std::string(value);
    }
    uint64_t random64() {
        if (m_randomAt < randoms.size()) return randoms[m_randomAt++];
        return m_nextRandom++;
    }

    // ---- The test's own edits: not logged, not counted

    static std::string pathOf(uint64_t track) { return "/t/" + std::to_string(track); }

    // A playlist at the end; tagged with role when it isn't None, as a router would have left it.
    size_t addList(std::string name, Items items, Role role = Role::None) {
        FakeList list;
        list.id = newId();
        list.name = std::move(name);
        list.items = std::move(items);
        if (role != Role::None) list.role = std::string(jl_router::roleTag(role));
        lists.push_back(std::move(list));
        return lists.size() - 1;
    }
    // A duplicate made with side info: a new GUID, the tracks and both properties copied, at the end.
    size_t duplicate(size_t playlist) {
        FakeList copy = lists.at(playlist);
        copy.id = newId();
        copy.name += " (copy)";
        copy.lockMask = 0;  // locks don't travel
        copy.undo.clear();
        copy.redo.clear();
        lists.push_back(std::move(copy));
        return lists.size() - 1;
    }
    // Removed, and handed back for restore. Its lock goes with it.
    FakeList remove(size_t playlist) {
        FakeList removed = lists.at(playlist);
        lists.erase(lists.begin() + (std::ptrdiff_t)playlist);
        if (active) {
            if (*active == playlist) {
                active.reset();
            } else if (*active > playlist) {
                *active -= 1;
            }
        }
        return removed;
    }
    // A recycler restore: at the end, a new GUID, tracks and properties kept, no lock.
    size_t restore(FakeList list) {
        list.id = newId();
        list.lockMask = 0;
        lists.push_back(std::move(list));
        return lists.size() - 1;
    }
    void rename(size_t playlist, std::string name) { lists.at(playlist).name = std::move(name); }
    // Cmd+Z on the playlist: back to its last undo point.
    void undoRestore(size_t playlist) {
        FakeList &list = lists.at(playlist);
        if (list.undo.empty()) return;
        list.redo.push_back(list.items);
        list.items = list.undo.back();
        list.undo.pop_back();
    }
    void setMode(int64_t mode) { ints[jl_router::kModeKey] = mode; }
    void forgetLogs() {
        calls.clear();
        configWrites.clear();
        reads = modeReads = propertyReads = nameReads = 0;
    }

private:
    uint32_t m_nextId = 1;
    size_t m_randomAt = 0;
    uint64_t m_nextRandom = 1000;

    // Never reused, so a restore or a duplicate never meets an old GUID.
    Id newId() {
        Id id{};
        id[0] = 0xF0;
        id[12] = (uint8_t)(m_nextId >> 24);
        id[13] = (uint8_t)(m_nextId >> 16);
        id[14] = (uint8_t)(m_nextId >> 8);
        id[15] = (uint8_t)m_nextId;
        m_nextId++;
        return id;
    }
};

}  // namespace jl_router_test
