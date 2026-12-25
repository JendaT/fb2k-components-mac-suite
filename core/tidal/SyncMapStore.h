//
//  SyncMapStore.h
//
//  The file of the sync map: when it is read, what happens to one that can't
//  be, and when nothing may be written. Losing it means that the next Push
//  could create every playlist again on TIDAL.
//

#pragma once

#include "common/Files.h"
#include "tidal/SyncMap.h"

JL_COMPONENT_BEGIN(tidal)

/// Where the platform keeps the map, and in which format.
struct SyncMapFile {
    /// Asked before each use.
    std::function<std::string()> path;
    /// Nothing when there is no file. A file with something else in it may give
    /// any value or an error.
    std::function<Result<std::optional<Json>>(const std::string &path)> read;
    /// Readers see the old file or the new one, whole.
    std::function<Status(const std::string &path, const Json &map)> write;
    std::function<Status(const std::string &from, const std::string &to)> rename;
    std::function<CivilTime()> localTime;
};

/// A JSON file, for a platform without a format of its own.
SyncMapFile jsonSyncMapFile(std::string path, std::shared_ptr<Files> files, std::shared_ptr<Clock> clock,
                            std::shared_ptr<LocalCalendar> calendar);

/// The map in the file, or an empty one when there is no file. A file that
/// can't be read is renamed to "<name>.unreadable-<date>" beside it, the log
/// says so, and the empty map has needsPull set and is saved at once: after a
/// restart the missing file would read as a first sync. When it can't be
/// renamed either, the map is never written over it.
SyncMap loadSyncMap(const SyncMapFile &file);

/// A failure is logged.
void saveSyncMap(const SyncMap &map, const SyncMapFile &file);

JL_COMPONENT_END
