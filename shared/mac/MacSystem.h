#pragma once
#import <CoreServices/CoreServices.h>
#import <Network/Network.h>
#include <sys/mount.h>
#include "common/Files.h"
// What the adapters make of the system's flags. Apart from them, because a test can't bring about most of these.
JL_BEGIN
std::optional<FolderChange> folderChange(std::string path, FSEventStreamEventFlags flags, FSEventStreamEventId sequence);   // nothing for the end of a replay
bool isNetwork(const struct statfs& mount);
bool isHidden(const struct statfs& mount);
bool isOnline(nw_path_status_t status);
JL_END
