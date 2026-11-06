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

#include "ConfigRead.h"
#include "PlaylistRef.h"

#include <cstddef>
#include <cstdint>
#include <functional>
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

}  // namespace simplaylist
