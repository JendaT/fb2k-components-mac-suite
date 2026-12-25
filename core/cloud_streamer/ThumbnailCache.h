#pragma once

#include "common/Files.h"
#include "common/Http.h"
#include "common/Log.h"
#include "common/Path.h"
#include <map>

JL_COMPONENT_BEGIN(cloud_streamer)

// Result of thumbnail fetch
struct ThumbnailResult {
    bool success = false;
    std::string filePath;      // Path to cached file on disk
    SharedBytes imageData;     // Image data (may be null if only path needed)
    std::string mimeType;      // image/jpeg, image/png, etc.; empty for a file that was there
    std::string errorMessage;
};

// Callback for async thumbnail fetch
using ThumbnailCallback = std::function<void(const ThumbnailResult&)>;

// Thread-safe disk cache for thumbnail images
// Downloads images asynchronously and caches to disk
class ThumbnailCache : public std::enable_shared_from_this<ThumbnailCache> {
public:
    // Hold it in a shared_ptr. The folder is made when needed.
    ThumbnailCache(std::shared_ptr<Files> files, std::shared_ptr<HttpClient> http, std::shared_ptr<Executor> executor,
                   std::shared_ptr<Clock> clock, std::shared_ptr<Log> log, std::string folder,
                   path::Style style = path::kNative);
    ~ThumbnailCache();
    ThumbnailCache(const ThumbnailCache&) = delete;
    ThumbnailCache& operator=(const ThumbnailCache&) = delete;

    // The client it wants
    static HttpClientOptions httpOptions();

    // Maximum cache size in bytes (100 MB default)
    static constexpr uint64_t kMaxCacheSize = 100 * 1024 * 1024;

    // Maximum age for cached thumbnails (30 days)
    static constexpr int kMaxAgeDays = 30;

    static constexpr const char* kLaneName = "com.jl.cloudstreamer.thumbnailcache";

    // SHA-256 of the address and an extension
    static std::string fileNameFor(const std::string& thumbnailURL);

    // Get cached thumbnail path for URL (synchronous, returns immediately)
    // Returns nullopt if not cached
    std::optional<std::string> getCachedPath(const std::string& thumbnailURL);

    // Fetch thumbnail (async, uses cache if available)
    // Callback is called on main thread after a download, else before this returns
    void fetch(const std::string& thumbnailURL, ThumbnailCallback callback);

    // Fetch thumbnail and return raw data (async)
    void fetchData(const std::string& thumbnailURL, ThumbnailCallback callback);

    // Remove cached thumbnail
    void remove(const std::string& thumbnailURL);

    // Clear all cached thumbnails
    void clear();

    // Prune old/excess cache entries
    void prune();

    // Statistics
    size_t entryCount();
    uint64_t diskUsage();

    // Initialize cache
    void initialize();

    // Shutdown: ends the downloads, whose callbacks aren't called any more
    void shutdown();

private:
    struct Waiting {
        ThumbnailCallback callback;
        bool wantsData = false;
    };

    std::string folder();
    std::string pathFor(const std::string& thumbnailURL);
    std::vector<FolderEntry> entries();
    bool refuse(const std::string& thumbnailURL, const ThumbnailCallback& callback) const;
    void download(const std::string& thumbnailURL, Waiting waiting);

    // On the lane
    void start(const std::string& thumbnailURL, Waiting waiting);
    void finish(const std::string& thumbnailURL, const ThumbnailResult& result);
    ThumbnailResult keep(const std::string& thumbnailURL, Result<HttpResponse> answer);

    const std::shared_ptr<Files> m_files;
    const std::shared_ptr<HttpClient> m_http;
    const std::shared_ptr<Executor> m_executor;
    const std::shared_ptr<Clock> m_clock;
    const std::shared_ptr<Log> m_log;
    const std::string m_folder;
    const path::Style m_style;
    const std::shared_ptr<Lane> m_lane;
    const CancelToken m_cancel;
    std::map<std::string, std::vector<Waiting>> m_pending;  // on the lane
    std::atomic<bool> m_shutdown{false};
    std::atomic<bool> m_initialized{false};
};

JL_COMPONENT_END
