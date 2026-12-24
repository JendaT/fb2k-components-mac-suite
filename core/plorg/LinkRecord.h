//
//  LinkRecord.h
//  foo_plorg
//
//  What is remembered of the playlist links of one foobar2000 profile.
//

#pragma once

#include "plorg/LinkPlanner.h"

#include <cstdint>
#include <map>
#include <string>
#include <vector>

JL_COMPONENT_BEGIN(plorg)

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

JL_COMPONENT_END
