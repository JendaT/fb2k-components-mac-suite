//
//  TraktorPathMap.h
//  foo_plorg_mac
//
//  Translates between Traktor's file locations (volume name + "/:" path) and
//  the POSIX paths foobar2000 uses, by the user's folder rules. Pure: touches
//  no disk. Foundation/CoreFoundation only (no foobar2000 SDK).
//

#pragma once

#include "TraktorNml.h"

#include <cstddef>
#include <map>
#include <set>
#include <string>
#include <vector>

namespace plorg_link {

// Files on a Traktor volume, below `prefix`, are foobar2000's `folder`.
struct FolderRule {
    std::string volume;      // Traktor's name for it, e.g. "Disk"
    std::string prefix;      // POSIX below the volume, "" = all
    std::string folder;      // absolute, foobar2000's
    std::string volumeUUID;  // "" = known by name only
    bool newTracks = false;  // tracks Traktor does not know yet go here
};

// Paths below `from` (the target of a link) are written as below `to` (the
// link folder), the way foobar2000 stores them.
struct FolderAlias {
    std::string from, to;
};

// NFC + case fold: two paths with the same result are the same track.
std::string foldPath(const std::string &posix);

class TraktorPathMap {
public:
    TraktorPathMap(std::vector<FolderRule> rules, std::vector<FolderAlias> aliases);

    // foobar2000's path for a Traktor location; the rule with the longest
    // prefix wins. false = no rule for it.
    bool toHub(const NmlLocation &loc, std::string &posix) const;

    std::string hubPath(const std::string &posix) const;  // aliases applied

    struct Target {
        NmlLocation loc;
        std::string volumeUUID;  // "" = the rule names no volume UUID
        std::string relPath;     // below the volume's mount point, no leading "/"
    };
    // Where Traktor should find foobar2000's file, by the newTracks rules. The
    // volume's name comes from volumeNameByUUID, else from the rule, so a
    // disconnected volume still gives a location. Nothing here says that the
    // file exists.
    bool toTraktor(const std::string &posix, const std::map<std::string, std::string> &volumeNameByUUID,
                   Target &out) const;

private:
    struct Rule {
        FolderRule rule;
        std::string volume;               // NFC
        std::vector<std::string> prefix;  // names, NFC
        std::vector<std::string> prefixFolded, folderFolded;
    };
    std::vector<Rule> _rules;
    std::vector<FolderAlias> _aliases;
};

// How many tracks the collection has per volume and top folder. prefix is
// "/Volumes/<name>" where Traktor recorded a mount point as folders, else "".
struct FolderStat {
    std::string volume, prefix;
    std::string topFolder;  // "" = directly in the root
    size_t entries = 0;
};
std::vector<FolderStat> folderStats(const NmlDocument &doc);  // most tracks first

// A rule to shareFolder for every volume that holds at least minEntries tracks
// in folders the share has too. A guess for the user to edit: newTracks stays off.
std::vector<FolderRule> suggestRules(const std::vector<FolderStat> &stats, const std::string &shareFolder,
                                     const std::set<std::string> &shareTopFolders, size_t minEntries = 20);

} // namespace plorg_link
