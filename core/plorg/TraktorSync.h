//
//  TraktorSync.h
//  foo_plorg_mac
//
//  The logic between a playlist link and Traktor's collection: which track is
//  which on both sides, where a track of one side can go on the other, and the
//  collection edit that writes a playlist. Foundation only (no foobar2000 SDK);
//  everything about disks and the Media Library is passed in.
//

#pragma once

#include "PlorgCore.h"
#include "plorg/LinkPlanner.h"
#include "plorg/TraktorNml.h"
#include "plorg/TraktorPathMap.h"

#include <cstddef>
#include <cstdint>
#include <functional>
#include <map>
#include <set>
#include <string>
#include <vector>

// Hidden, here and around the definitions: a bundle must not export a function
// that has a type of core in its name.
namespace plorg_link JL_HIDDEN {

// --- foobar2000 locations ---------------------------------------------------

// What identifies an item of a foobar2000 playlist: its location, and the
// subsong when it is not the first.
std::string hubNative(const std::string &location, uint32_t subsong);

struct HubLocation {
    enum class Kind {
        File,    // path = POSIX path
        Volume,  // mac-volume://: volumeUUID, path = below the volume
        Tidal,   // tidalId
        Other,   // streams, archive members, further subsongs
    } kind = Kind::Other;
    std::string path, volumeUUID, tidalId;
};
HubLocation parseHubNative(const std::string &native);

// --- One link's playlist ----------------------------------------------------

struct HubTrack {
    std::string native;
    std::string path;     // POSIX path of the file it stands for; "" = none
    std::string problem;  // with path "": why, as shown in the review
};

struct TrackTags {
    std::string artist, title, album;
};

struct TraktorLink {
    // Set by the caller.
    std::string uuid;     // the Traktor playlist
    bool create = false;  // it may not exist yet
    std::vector<HubTrack> hub;
    std::vector<LinkBaseItem> baseHub, baseRemote;

    // Set by TraktorSync::readPlaylist().
    enum class State { Ok, New, Gone, NotUsable } state = State::Gone;
    std::string problem;                  // NotUsable: why
    std::vector<std::string> folderPath;  // Ok: where it is now
    std::string name;
    std::vector<std::string> keys;        // Traktor's, in playlist order

    // Set by assignLinkIds().
    std::vector<std::string> hubIds, remoteIds;  // parallel to hub and keys

    // Set by placeTracks(). An id in notIn... can't be placed there; the text
    // is the reason.
    std::map<std::string, std::string> notInRemote, notInHub;
    std::map<std::string, std::string> hubLocations;   // id -> location for a new item of the playlist
    std::map<std::string, std::string> labels;         // id -> "Artist - Title", of tracks only one side has
    std::map<std::string, std::string> newKeys;        // id -> key for a new entry of the Traktor playlist
    std::map<std::string, NmlNewEntry> newEntries;     // id -> the track Traktor has to learn first
};

enum class FileState { Exists, Missing, NotConnected, Unknown };

// What placeTracks() asks about the world outside.
struct TraktorPlaces {
    std::map<std::string, std::string> volumeNameByUUID;  // connected disks
    std::function<FileState(const TraktorPathMap::Target &, uint64_t &sizeKB)> traktorFile;
    std::function<FileState(const std::string &posix)> hubFile;
    // The Media Library's locations for these ids, as far as it has them.
    std::function<std::map<std::string, std::string>(const std::set<std::string> &ids)> libraryLocations;
    std::function<TrackTags(const std::string &hubNative)> hubTags;
    std::string importDate;  // 2026/12/10
};

struct TraktorWrite {
    const TraktorLink *link = nullptr;
    std::vector<std::string> ids;         // what the playlist shall hold
    std::vector<std::string> folderPath;  // State::New: where it goes; missing folders are made
    std::string name;
};

class TraktorSync {
public:
    // Both must outlive this object.
    TraktorSync(const NmlDocument &doc, const TraktorPathMap &map) : _doc(doc), _map(map) {}

    void readPlaylist(TraktorLink &link) const;

    // From what the bases say, else from the folder rules.
    void assignLinkIds(TraktorLink &link) const;

    // For all links at once: it goes through the whole collection.
    void placeTracks(const std::vector<TraktorLink *> &links, const TraktorPlaces &places) const;

    // Why this one can't be written, as a sentence; "" = it can.
    std::string writeProblem(const TraktorWrite &write) const;

    // One edit for all of them. Only for writes without a problem: one bad
    // playlist would keep all the others from being written.
    NmlEdit buildEdit(const std::vector<TraktorWrite> &writes) const;

    std::string idOfPath(const std::string &posix) const;

private:
    const NmlDocument &_doc;
    const TraktorPathMap &_map;
};

// Why Traktor can't have a playlist or folder of this name; "" = it can.
std::string traktorNameProblem(const std::string &name);

// --- Folder rules -------------------------------------------------------------

// false = not what rulesToJSON() writes.
bool rulesFromJSON(const std::string &json, std::vector<FolderRule> &rules);
std::string rulesToJSON(const std::vector<FolderRule> &rules);

// The names of the folders right below folder that hold any of these files.
std::set<std::string> topFoldersBelow(const std::string &folder, const std::vector<std::string> &paths);

struct RuleHints {
    std::string bootVolume;                  // its name
    std::string shareFolder;                 // "" = none
    std::set<std::string> shareTopFolders;
    std::string ssdUUID, ssdName;            // "" = no mirror SSD
    std::string ssdSubfolder;                // where the settings say its copy of the share is
    bool ssdConnected = false;
    std::set<std::string> ssdTopFolders, ssdSubfolderFolders;  // folders in its root, and in ssdSubfolder
};

// Rules know a disk by the name it had. With the names connected disks have now
// as well, tracks Traktor knows under a new name are found too.
std::vector<FolderRule> withPresentNames(const std::vector<FolderRule> &rules,
                                         const std::map<std::string, std::string> &volumeNameByUUID);

// The rules to use until the user saves some.
std::vector<FolderRule> defaultRules(const NmlDocument &doc, const RuleHints &hints);

// --- Processes ------------------------------------------------------------------

// The executable of a Traktor application.
bool isTraktorExecutable(const std::string &path);

} // namespace plorg_link
