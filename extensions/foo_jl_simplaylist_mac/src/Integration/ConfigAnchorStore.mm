//
//  ConfigAnchorStore.mm
//  foo_simplaylist_mac
//
//  See ConfigAnchorStore.h.
//

#include "ConfigAnchorStore.h"

#include "../fb2k_sdk.h"
#include "../Core/ConfigHelper.h"
#include "../Core/OpenPathTimers.h"
#include "simplaylist/SchemaRunner.h"
#include "../Core/CoreNames.h"
#include "SDKGuard.h"

namespace simplaylist {

namespace {

const char kSchemaKey[] = "schema";

SchemaIO liveSchemaIO() {
    SchemaIO io;
    io.readSchema = [] { return simplaylist_config::getConfigInt(kSchemaKey, 0); };
    io.writeSchema = [](int64_t schema) {
        simplaylist_config::setConfigInt(kSchemaKey, schema);
        return true;  // read back by the runner
    };
    io.read = [](const std::string &key, std::string &out) {
        return simplaylist_config::readConfigString(key.c_str(), out);
    };
    io.write = [](const std::string &key, const std::string &value) {
        return simplaylist_config::setConfigStringChecked(key.c_str(), value.c_str());
    };
    io.playlists = [] {
        std::vector<LivePlaylist> playlists;
        playlist_manager_v5::ptr manager;
        if (!playlist_manager_v5::tryGet(manager)) return playlists;
        const t_size count = manager->get_playlist_count();
        playlists.reserve(count);
        for (t_size i = 0; i < count; i++) {
            pfc::string8 name;
            manager->playlist_get_name(i, name);
            playlists.push_back({PlaylistRef::fromGuid(manager->playlist_get_guid(i)), name.c_str()});
        }
        return playlists;
    };
    return io;
}

}  // namespace

std::optional<ScrollAnchor> ConfigAnchorStore::load(const PlaylistRef &ref) {
    const std::string json = simplaylist_config::getConfigString(scrollAnchorKey(ref).c_str(), "");
    if (json.empty()) return std::nullopt;
    return decodeScrollAnchor(json);
}

void ConfigAnchorStore::save(const PlaylistRef &ref, const ScrollAnchor &anchor) {
    simplaylist_config::setConfigString(scrollAnchorKey(ref).c_str(), encodeScrollAnchor(anchor).c_str());
}

void ensureSchemaCurrent() {
    static bool settled = false;
    if (settled) return;
    runGuarded("Stored data update", ^{
        const SchemaOutcome outcome = runSchemaSteps(liveSchemaIO());
        SPL_MARK(schema_run, (int32_t)outcome);
        if (outcome == SchemaOutcome::NoPlaylists) return;  // again at the next open
        settled = true;
        if (outcome != SchemaOutcome::UpToDate) {
            FB2K_console_formatter() << "[SimPlaylist] Stored data: " << describeSchemaOutcome(outcome);
        }
    });
}

}  // namespace simplaylist
