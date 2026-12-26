//
//  PlaylistCheck.h
//  foo_plorg
//
//  Track counts, and the check for damaged playlists. foobar2000 can crash when
//  it is asked for the tracks of a damaged one. So the name is written to a file
//  before that and removed after; if the file is there at the next start, no
//  playlist is asked until the check has read it. All panels share one of these.
//

#pragma once

#include "plorg/Organizer.h"

#include <deque>
#include <functional>
#include <optional>
#include <set>
#include <string>
#include <vector>

JL_COMPONENT_BEGIN(plorg)

struct DamagedPlaylist {
    enum class Problem { Crashed, KnownBad, NoTracks, NoFiles, Empty, Unreadable, BadLines, Orphan } problem = Problem::Orphan;
    std::string name;
    std::string id;  // empty for an orphan
    NodePtr node;    // the orphan: a node without a playlist in foobar2000
};

class PlaylistCheck {
public:
    explicit PlaylistCheck(Organizer &o) : o_(o) {}

    // 0 also if there is no such playlist, or if it isn't safe to ask.
    int64_t trackCount(const std::string &playlist);

    // Searches, tells the user, and removes them if the user says so. removed: the tree has changed. While a question
    // is open the next search waits, so that it doesn't offer what the answer removes.
    void check(bool tellIfFine, std::function<void()> removed);

    // For the repair of volume UUIDs, which can be limited to one playlist.
    struct RepairScope {
        std::string folder;
        std::optional<std::string> name;  // of the playlist; nothing: all of them
        std::string file;                 // its tracks; empty: not found
    };
    std::optional<RepairScope> repairScope(const NodePtr &selected);  // nothing if there are no playlists

private:
    struct Request {
        bool tellIfFine = false;
        std::function<void()> removed;
    };
    void next();
    std::vector<DamagedPlaylist> find();
    void ask(const std::vector<DamagedPlaylist> &damaged, std::function<void()> removed);
    // Their files, with a copy in a folder beside them, and their nodes. foobar2000 has to start again then.
    void remove(const std::vector<DamagedPlaylist> &damaged);
    void answered();

    std::string folder() const { return o_.in(o_.profile, "playlists-v2.0"); }
    std::string marker() const { return o_.in(o_.profile, "plorg_crash_marker.txt"); }
    std::string badList() const { return o_.in(o_.profile, "plorg_bad_playlists.txt"); }

    std::set<std::string> knownBad() const;
    std::set<std::string> knownBadNames() const;
    void addKnownBad(const std::string &id);
    void removeKnownBad(const std::string &id);
    void saveKnownBad(const std::set<std::string> &ids);
    std::optional<DamagedPlaylist::Problem> problem(const std::string &id, const std::string &name) const;
    void findOrphans(const Nodes &nodes, std::vector<DamagedPlaylist> &out) const;
    void removeFile(const std::string &name, const std::string &backup, const std::string &what);
    void removeFromIndex(const std::set<std::string> &ids);

    Organizer &o_;
    std::optional<std::set<std::string>> badNames_;  // as they were at the first count
    std::deque<Request> waiting_;
    bool asking_ = false;
    LifeToken life_;
};

JL_COMPONENT_END
