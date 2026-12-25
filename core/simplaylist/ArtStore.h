//
//  ArtStore.h
//  foo_simplaylist_mac
//
//  Covers on the local disk, so that one seen before reaches the screen with nothing touching the
//  network: one file per cover in a flat directory given to it. A disposable cache: anything wrong
//  with a file is a miss, and a miss costs a fetch. See docs/ART_STORE.md.
//
//  Every method of ArtStore runs on one thread at a time, the art cache's store lane. Writes, flags,
//  sweeps and clears hold a place in the gate, and do nothing once it has closed. A write cut off at
//  quit leaves a temp file, which the next sweep removes. There's no fsync: the hash in a file's
//  header catches a torn one.
//
//  The layout cache's sweep leaves this directory alone: its name isn't a GUID.
//
//  No SDK.
//

#pragma once

#include "common/Executor.h"
#include "common/Files.h"
#include "common/Log.h"
#include "ArtNegatives.h"
#include "QuitGate.h"

#include <cstdint>
#include <functional>
#include <memory>
#include <optional>
#include <string>

JL_COMPONENT_BEGIN(simplaylist)
namespace art {

enum class ArtKind : uint8_t { NoArt = 0, Jpeg = 1, Png = 2 };

struct ArtEntry {
    ArtKind kind = ArtKind::NoArt;
    bool noArtSeen = false;     // The host said no art for this image, in the launch that set this.
    uint64_t sourceHash = 0;    // artSourceHash of the host's bytes. 0 for NoArt.
    SharedBytes payload;        // The encoded image. None for NoArt.
};

// Which cover: the track's path without the volume's UUID, and its subsong. The host hands out
// several UUIDs for one share, so with the UUID a remount would look like a new library. Raw bytes
// with nothing normalized, so NFD names stay as they are. It's what a file is named by, and what
// memory holds a cover under.
//   mac-volume://<uuid>/<rest>  v:<rest>#<subsong>
//   file://<rest>               f:<rest>#<subsong>
//   anything else               o:<path>#<subsong>
std::string artStoreKey(const char *path, uint32_t subsong);

// The first 8 bytes of a SHA-256. Compares what the host hands out, whatever form the art comes in.
uint64_t artSourceHash(const void *bytes, size_t length);

class ArtStore {
public:
    struct Limits {
        uint64_t maxBytes = 1ull << 30;
        uint64_t floorBytes = 128ull << 20;
        uint64_t minFreeBytes = 2ull << 30;  // Under this much free on the disk, nothing is written.
        size_t maxEntries = 100000;
    };

    struct Platform {
        std::shared_ptr<Files> files;
        std::shared_ptr<Executor> executor;
        std::shared_ptr<Clock> clock;
        // Gets at most one line per launch, when the disk refuses a write. It's called on the lane. After that the
        // panel goes on in memory. May be null.
        std::shared_ptr<Log> log;
        // This process's, in the name of what a clear leaves behind.
        uint64_t processId = 0;
        // The directory was just made: on the Mac it's to stay out of backups. May be empty.
        std::function<void(const std::string &directory)> directoryMade;
    };

    ArtStore(std::string directory, Limits limits, QuitGate &gate, Platform platform);
    ArtStore(const ArtStore &) = delete;
    ArtStore &operator=(const ArtStore &) = delete;

    // A hit counts as a use, once a day at most, for which to evict first. A file that isn't sound is
    // removed and is a miss, and corrupt says so if given.
    std::optional<ArtEntry> read(const std::string &key, bool *corrupt = nullptr);

    // Just the header, for what a decision needs: payload not read or checked. An unsound header
    // reads as nothing there.
    struct Header {
        ArtKind kind = ArtKind::NoArt;
        bool noArtSeen = false;
        uint64_t sourceHash = 0;
    };
    std::optional<Header> header(const std::string &key);

    // False if it wasn't written: no room, the gate closed, or a disk that refuses.
    bool write(const std::string &key, const ArtEntry &entry);

    // A write for an answer that says what's there is wrong. If it can't be written, what's there goes, so
    // a read finds nothing and fetches, rather than finding what this was to replace and calling it
    // up to date. A directory that refuses that too keeps it. With the gate closed, nothing happens.
    bool replace(const std::string &key, const ArtEntry &entry);

    // The one byte, outside both hashes. Does nothing for a file that isn't there.
    void setNoArtSeen(const std::string &key, bool seen);

    void remove(const std::string &key);

    // Removes temp files and what a clear left behind, then the oldest entries down to 90% of the
    // cap, if over it, and to maxEntries. Sizes go by blocks of 4 KiB, as disks have them. Evicts nothing if the disk
    // can't say what's free. Stops if the gate closes. What's left behind and what's evicted are
    // deleted off this thread, so the readers on it don't wait, and those may still be going when this returns.
    void sweep();

    // Empties the directory now, by renaming it, and deletes the old one off this thread. A delete
    // that the quit cuts short leaves something for the next sweep.
    void clear();

    uint64_t bytesOnDisk();

    void waitForBackgroundForTesting();
    std::string pathForTesting(const std::string &key) const { return pathFor(key); }

private:
    std::string pathFor(const std::string &key) const;
    void prepareDirectory();
    void logOnce(const std::string &line);

    const std::string m_directory;
    const Limits m_limits;
    QuitGate &m_gate;
    const Platform m_platform;
    const std::shared_ptr<Lane> m_deletes;
    uint32_t m_trashCounter = 0;
    bool m_logged = false;
};

// Min(1 GiB, 10% of the disk's free space and what the store itself holds), and at least the floor.
uint64_t artStoreCap(uint64_t freeBytes, uint64_t storeBytes, const ArtStore::Limits &limits);

// What's in the store for a cover, for a decision.
struct ArtStored {
    bool present = false;
    ArtKind kind = ArtKind::NoArt;
    bool noArtSeen = false;
    uint64_t sourceHash = 0;
};

struct ArtDecision {
    enum Write { None, WriteImage, WriteNoArt, SetSeen, ClearSeen } write = None;
    enum Show { Keep, Image, Negative, RetryLater } show = Keep;
};

// What an answer from the host does to the store and to what's on screen. A false "no art" is the
// risk that matters, so an image goes only after a not-found in two launches, and never on a not-found
// from a track that can't be reached. seenThisSession: noArtSeen was set in this launch.
// docs/ART_STORE.md has this as a table.
ArtDecision decideArtAction(ArtAnswer answer, bool reachable, const ArtStored &stored, uint64_t newHash,
                            bool seenThisSession);

}  // namespace art
JL_COMPONENT_END
