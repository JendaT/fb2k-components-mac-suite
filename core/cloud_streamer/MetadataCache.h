#pragma once

#include "cloud_streamer/TrackInfo.h"
#include "common/Executor.h"
#include "common/Files.h"
#include "common/Json.h"
#include "common/Log.h"
#include "common/Path.h"
#include <map>

JL_COMPONENT_BEGIN(cloud_streamer)

// Thread-safe persistent cache for track metadata, a JSON file. Entries stay
// as they were read, with keys that this version doesn't know.
// set and setIfAbsent throw if a tag isn't UTF-8, get if a value in the file
// is of the wrong type.
class MetadataCache {
public:
    // The file is metadata_cache.json in this folder, which is made when needed.
    MetadataCache(std::shared_ptr<Files> files, const std::shared_ptr<Executor>& executor, std::shared_ptr<Clock> clock,
                  std::shared_ptr<Log> log, std::string folder,
                  path::Style style = path::kNative);
    ~MetadataCache();  // not on the cache's own lane
    MetadataCache(const MetadataCache&) = delete;
    MetadataCache& operator=(const MetadataCache&) = delete;

    // Current cache format version (increment on schema changes)
    static constexpr int kCacheVersion = 1;

    // Maximum entries before pruning old entries
    static constexpr size_t kMaxEntries = 5000;

    static constexpr const char* kLaneName = "com.jl.cloudstreamer.metadatacache";

    // Get cached metadata for internal URL
    std::optional<TrackInfo> get(const std::string& internalURL);

    // Store metadata
    void set(const std::string& internalURL, const TrackInfo& info);

    // Store metadata unless there is an entry, which is then only marked as
    // used, so pruning keeps it. Returns at once, unlike get()
    void setIfAbsent(const std::string& internalURL, const TrackInfo& info);

    // Remove specific entry
    void remove(const std::string& internalURL);

    // Clear all entries
    void clear();

    // Statistics
    size_t size();

    // Disk usage in bytes
    uint64_t diskUsage();

    // Force save to disk (normally done automatically)
    void flush();

    // Initialize cache (loads from disk)
    void initialize();

    // Shutdown - saves to disk
    void shutdown();

private:
    using Entries = std::map<std::string, Json>;

    std::string filePath();
    Json entryFor(const TrackInfo& info) const;
    void store(const std::string& internalURL, const TrackInfo& info, bool keepExisting);

    // On the lane
    void loadFromDisk();
    void saveToDisk();
    void scheduleSave();  // coalesces multiple writes
    void touch(Json& entry);
    void pruneIfNeeded();

    const std::shared_ptr<Files> m_files;
    const std::shared_ptr<Clock> m_clock;
    const std::shared_ptr<Log> m_log;
    const std::string m_folder;
    const path::Style m_style;
    const std::shared_ptr<Lane> m_lane;
    Entries m_cache;      // these four on the lane
    bool m_dirty = false;
    bool m_saveScheduled = false;
    TimerToken m_save;
    std::atomic<bool> m_shutdown{false};
    std::atomic<bool> m_initialized{false};
};

JL_COMPONENT_END
