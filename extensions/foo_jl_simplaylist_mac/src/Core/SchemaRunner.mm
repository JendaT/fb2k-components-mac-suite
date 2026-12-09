//
//  SchemaRunner.mm
//  foo_simplaylist_mac
//
//  See SchemaRunner.h.
//

#include "SchemaRunner.h"

#include "ScrollAnchorCodec.h"

#include <unordered_set>

namespace simplaylist {

namespace {

using simplaylist_config::ConfigRead;

// Step 1. For each live playlist with a usable row under its name and none under its GUID, the
// one becomes the other. v1 rows are read and never written, so a downgrade finds them as they
// were. Two names can sanitize alike, and then both playlists inherit one position, clamped when
// it's used. A row with no live playlist stays, since a name says nothing about what's gone.
SchemaOutcome copyAnchorsToGuidKeys(const SchemaIO &io, const std::vector<LivePlaylist> &playlists) {
    for (const LivePlaylist &playlist : playlists) {
        std::string v1Value;
        const ConfigRead v1Read = io.read(v1ScrollAnchorKey(playlist.name.c_str()), v1Value);
        if (v1Read == ConfigRead::Unreadable) return SchemaOutcome::StoppedUnreadable;
        if (v1Read == ConfigRead::Missing) continue;
        const std::optional<ScrollAnchor> anchor = decodeScrollAnchor(v1Value);
        if (!anchor) continue;

        const std::string key = scrollAnchorKey(playlist.ref);
        std::string existing;
        const ConfigRead keyRead = io.read(key, existing);
        if (keyRead == ConfigRead::Unreadable) return SchemaOutcome::StoppedUnreadable;
        if (keyRead == ConfigRead::Value) continue;

        const std::string value = encodeScrollAnchor(*anchor);
        if (!io.write(key, value)) return SchemaOutcome::StoppedWrite;
        std::string readBack;
        const ConfigRead confirm = io.read(key, readBack);
        if (confirm == ConfigRead::Unreadable) return SchemaOutcome::StoppedUnreadable;
        if (confirm != ConfigRead::Value || readBack != value) return SchemaOutcome::StoppedWrite;
    }
    return SchemaOutcome::Migrated;
}

}  // namespace

SchemaOutcome runSchemaSteps(const SchemaIO &io) {
    const int64_t schema = io.readSchema();
    if (schema >= kCurrentSchema) return SchemaOutcome::UpToDate;

    const std::vector<LivePlaylist> playlists = io.playlists();
    if (playlists.empty()) return SchemaOutcome::NoPlaylists;

    if (schema < 1) {
        const SchemaOutcome outcome = copyAnchorsToGuidKeys(io, playlists);
        if (outcome != SchemaOutcome::Migrated) return outcome;
    }

    if (!io.writeSchema(kCurrentSchema) || io.readSchema() != kCurrentSchema) return SchemaOutcome::StoppedWrite;
    return SchemaOutcome::Migrated;
}

AnchorSweepResult sweepScrollAnchors(const std::vector<PlaylistRef> &live, const AnchorSweepIO &io) {
    AnchorSweepResult result;
    if (live.empty()) return result;
    result.ran = true;

    const std::unordered_set<PlaylistRef, PlaylistRefHash> liveSet(live.begin(), live.end());
    const std::vector<std::string> keys = io.listKeys();
    result.listed = keys.size();
    for (const std::string &key : keys) {
        const std::optional<PlaylistRef> ref = refOfScrollAnchorKey(key);
        if (!ref) continue;
        bool gone = liveSet.count(*ref) == 0;
        if (!gone) {
            std::string value;
            gone = io.read(key, value) == ConfigRead::Missing;
        }
        if (gone && io.erase(key)) result.erased++;
    }
    return result;
}

V1CacheSweepResult sweepV1GroupCaches(const V1CacheSweepIO &io) {
    V1CacheSweepResult result;
    const std::optional<std::vector<std::string>> keys = io.listKeys();
    if (!keys) {
        result.listFailed = true;
        return result;
    }
    result.listed = keys->size();

    static const std::string prefix(kV1GroupCachePrefix);
    std::vector<std::string> doomed;
    for (const std::string &key : *keys) {
        if (key.compare(0, prefix.size(), prefix) == 0) doomed.push_back(key);
    }
    result.matched = doomed.size();
    if (doomed.empty()) return result;

    size_t erased = 0;
    io.inTransaction([&] {
        for (const std::string &key : doomed) {
            if (io.erase(key)) erased++;
        }
    });
    result.erased = erased;
    return result;
}

const char *describeSchemaOutcome(SchemaOutcome outcome) {
    switch (outcome) {
        case SchemaOutcome::UpToDate: return "up to date";
        case SchemaOutcome::Migrated: return "scroll positions moved to playlist ids";
        case SchemaOutcome::NoPlaylists: return "no playlists yet, not run";
        case SchemaOutcome::StoppedUnreadable: return "stopped, a read failed; next launch goes again";
        case SchemaOutcome::StoppedWrite: return "stopped, a write failed; next launch goes again";
    }
    return "unknown";
}

}  // namespace simplaylist
