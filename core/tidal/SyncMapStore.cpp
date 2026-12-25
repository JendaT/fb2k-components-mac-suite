//
//  SyncMapStore.cpp
//

#include "tidal/SyncMapStore.h"

#include "common/Path.h"
#include "tidal/TidalLog.h"

JL_COMPONENT_BEGIN(tidal)

SyncMapFile jsonSyncMapFile(std::string path, std::shared_ptr<Files> files, std::shared_ptr<Clock> clock,
                            std::shared_ptr<LocalCalendar> calendar) {
    return {.path = [path = std::move(path)] { return path; },
            .read = [files](const std::string &from) -> Result<std::optional<Json>> {
                const auto data = files->read(from);
                if (!data) {
                    if (data.error().kind == ErrorKind::NotFound) return std::optional<Json>();
                    return data.error();
                }
                const auto map = parseJson(std::string(data.value().begin(), data.value().end()));
                if (!map) return map.error();
                return std::optional(map.value());
            },
            .write =
                [files](const std::string &to, const Json &map) {
                    const std::string text = writeJson(map);
                    return files->write(to, ByteView(reinterpret_cast<const std::uint8_t *>(text.data()), text.size()));
                },
            .rename = [files](const std::string &from, const std::string &to) { return files->rename(from, to, false); },
            .localTime = [clock, calendar] { return calendar->local(clock->wall()); }};
}

SyncMap loadSyncMap(const SyncMapFile &file) {
    const std::string path = file.path();
    const auto stored = file.read(path);
    if (stored) {
        if (!stored.value()) return {};
        if (auto map = SyncMap::fromStored(*stored.value())) return *std::move(map);
    }

    const std::string name(path::fileName(path)), aside = unreadableFileName(name, file.localTime());
    const Status moved = file.rename(path, path::join(path::parent(path), aside));
    logError(("PlaylistSync: " + unreadableFileMessage(name, stored ? "" : stored.error().message, aside,
                                                       moved ? std::nullopt : std::optional(moved.error().message)))
                 .c_str());
    SyncMap map = SyncMap::ofUnreadableFile(!moved);
    saveSyncMap(map, file);
    return map;
}

void saveSyncMap(const SyncMap &map, const SyncMapFile &file) {
    const std::string path = file.path();
    const Status written = map.keepsFile() ? Status(Error{ErrorKind::Failed, 0, std::string(kSyncMapNotWritten)}) : file.write(path, map.stored());
    if (!written) logError(("PlaylistSync: failed to write mappings: " + written.error().message).c_str());
}

JL_COMPONENT_END
