//
//  SchemaRunner.h
//  foo_simplaylist_mac
//
//  What a profile's stored data has been brought up to, and the steps that bring it up. One
//  integer in config, foo_simplaylist_mac.schema. Steps run in order, once each, and the number
//  moves only when all of them are confirmed.
//
//  Runs before the first open rather than at on_init (D19): on_init's order isn't something to
//  rely on, and nothing reads these rows before a panel opens a playlist.
//
//  A failed read says nothing about what's stored, so nothing is decided on one. Any stop leaves
//  the number where it was, and the next launch goes again. That's safe because every step only
//  fills in what's missing.
//
//  Pure: reads, writes and the host's answers come in as parameters, so each failure has a row in
//  Tests/SchemaRunnerTests.mm.
//

#pragma once

#include "simplaylist/ConfigRead.h"
#include "simplaylist/PlaylistRef.h"
#include "CoreNames.h"

#include <cstddef>
#include <cstdint>
#include <functional>
#include <optional>
#include <string>
#include <vector>

namespace simplaylist {

// 1: scroll anchors copied from name keys to GUID keys.
constexpr int64_t kCurrentSchema = 1;

struct LivePlaylist {
    PlaylistRef ref;
    std::string name;
};

struct SchemaIO {
    std::function<int64_t()> readSchema;
    std::function<bool(int64_t)> writeSchema;
    // Value fills out. A store that can't answer says Unreadable, never Missing.
    std::function<simplaylist_config::ConfigRead(const std::string &key, std::string &out)> read;
    // False if it knows the write failed. True isn't taken on trust: it's read back.
    std::function<bool(const std::string &key, const std::string &value)> write;
    std::function<std::vector<LivePlaylist>()> playlists;
};

enum class SchemaOutcome {
    UpToDate,           // Nothing to run.
    Migrated,           // All steps confirmed, and the number moved.
    NoPlaylists,        // The host lists none, which may only mean not loaded yet. Nothing recorded.
    StoppedUnreadable,  // A read failed. What's written so far stays. Next launch goes again.
    StoppedWrite,       // A write failed or didn't read back. Likewise.
};

SchemaOutcome runSchemaSteps(const SchemaIO &io);

// For the console.
const char *describeSchemaOutcome(SchemaOutcome outcome);

// What a deleted playlist leaves behind. The domain to list, and only keys of the form
// scroll_anchor.g.<GUID> are ever touched: a v1 row is left alone whatever its name looks like, and
// so is anything else that turns up. A row whose GUID isn't live goes, and so does a stored empty
// value, which nothing writes and which would otherwise read as no position.
//
// A key can't be taken for gone when the host lists no playlists at all: that can mean it hasn't
// loaded them yet, and it would cost everyone's positions. So nothing runs then.
constexpr char kScrollAnchorDomain[] = "scroll_anchor.g";

struct AnchorSweepIO {
    std::function<std::vector<std::string>()> listKeys;
    std::function<simplaylist_config::ConfigRead(const std::string &key, std::string &out)> read;
    std::function<bool(const std::string &key)> erase;
};

struct AnchorSweepResult {
    bool ran = false;
    size_t listed = 0;
    size_t erased = 0;
};

AnchorSweepResult sweepScrollAnchors(const std::vector<PlaylistRef> &live, const AnchorSweepIO &io);

// 1.6.x's group caches, group_cache.<sanitized name>: one JSON row per playlist name, read and written by nothing since
// layouts moved to files (D4). Every one goes, whatever playlists the host lists, so this runs with none listed too. The
// domain to list; of what the list gives, only keys that begin with exactly kV1GroupCachePrefix are touched, so
// group_presets, its .corrupt copy and anything else that turns up stay, whatever the list holds.
//
// A list that fails deletes nothing, and so does an empty one. The deletes go in one transaction (io.inTransaction), so
// they're saved together or not at all; if none can be opened, nothing goes this session. A delete that fails isn't
// counted, and comes round again next session, as a row a reinstalled 1.6.x writes again does.
constexpr char kV1GroupCacheDomain[] = "group_cache";
constexpr char kV1GroupCachePrefix[] = "group_cache.";

struct V1CacheSweepIO {
    // The keys under kV1GroupCacheDomain, as listConfigKeys gives them. nullopt when the store couldn't answer.
    std::function<std::optional<std::vector<std::string>>()> listKeys;
    // Runs body inside one configStore transaction and says true, or says false without running it when none opens.
    std::function<bool(const std::function<void()> &body)> inTransaction;
    std::function<bool(const std::string &key)> erase;
};

struct V1CacheSweepResult {
    bool listFailed = false;
    size_t listed = 0;   // what the list gave, any shape
    size_t matched = 0;  // of those, the keys under kV1GroupCachePrefix
    size_t erased = 0;   // of those, the deletes the store took
};

V1CacheSweepResult sweepV1GroupCaches(const V1CacheSweepIO &io);

}  // namespace simplaylist
