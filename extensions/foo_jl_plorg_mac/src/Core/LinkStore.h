//
//  LinkStore.h
//  foo_plorg_mac
//
//  plorg_links.json: the playlist links of one foobar2000 profile. Foundation
//  and POSIX only (no foobar2000 SDK), so Scripts/run_tests.sh compiles it
//  standalone.
//

#pragma once

#include "LinkPlanner.h"

#include <cstdint>
#include <map>
#include <string>
#include <vector>

namespace plorg_link {

struct LinkRecord {
    std::string linkId;
    std::string kind;                           // traktor | tidal
    std::string hubGuid, hubName;
    std::string remoteId, remotePath;
    std::string remoteName;                     // the playlist's own name, the last part of remotePath
    std::string state;                          // ok | createPending | broken
    std::vector<std::string> createFolderPath;  // the folder a createPending playlist goes into
    std::string firstSync;                      // "" | merge | remote | hub
    std::vector<LinkBaseItem> baseHub, baseRemote;
    std::vector<std::string> refused;
    std::vector<std::string> approvedRemovals;  // ids to take off the remote that the user agreed to
    std::string skipped;                        // listsFingerprint() of the lists the user chose to skip
    bool preWriteValid = false;
    bool preWriteDoubtful = false;              // the write may be undone by the next change of the remote
    std::vector<std::string> preWriteRemote;
    std::vector<LinkBaseItem> preWriteBaseHub, preWriteBaseRemote;
    int64_t preWriteTime = 0;
    bool lostWrite = false;                     // it was undone; the user has not looked at it yet
    std::string remoteStamp;
    int64_t lastSync = 0;
};

struct LinkMatch {
    std::string id;
    std::string how;                            // tag | isrc | search | manual
    bool confirmed = false;
};

struct LinkStoreData {
    bool sessionRunning = false;
    std::vector<LinkRecord> links;
    std::map<std::string, LinkMatch> matches;
};

enum class LinkLoad {
    Ok,
    Empty,         // no file yet
    OtherProfile,  // the file belongs to another (copied) profile; left as it is
    Damaged,       // not usable; err says why, and where the file was kept
};

// data is empty unless the result is Ok. A damaged file is moved aside to
// path + ".bad" (".bad2", ... when taken). A file that can't be read at all
// also counts as Damaged, but stays where it is.
LinkLoad loadLinks(const std::string &path, const std::string &profilePath, LinkStoreData &data,
                   std::string &err);

// Replaces the file in one step, or leaves it as it was and returns false.
// Refuses to replace a file that loadLinks() would not load. Fields a newer
// version wrote are kept.
bool saveLinks(const std::string &path, const std::string &profilePath, const LinkStoreData &data,
               std::string &err);

} // namespace plorg_link
