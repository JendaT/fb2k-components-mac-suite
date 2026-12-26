#pragma once

#include "cloud_streamer/CloudErrors.h"
#include "cloud_streamer/MetadataCache.h"
#include "cloud_streamer/MixcloudParser.h"
#include "cloud_streamer/StreamCache.h"
#include "cloud_streamer/YtDlpWrapper.h"
#include "common/Executor.h"
#include <set>

JL_COMPONENT_BEGIN(cloud_streamer)

// Result of stream resolution
struct ResolveResult {
    bool success = false;
    JLCloudError error = JLCloudError::None;
    std::string errorMessage;
    std::string streamURL;
    double availableAt = 0.0;  // Unix time the stream URL works from, 0 = already
    std::optional<TrackInfo> trackInfo;
};

// What it asks: YtDlpWrapper and MixcloudAPI. Any thread; they block.
struct StreamLookups {
    std::function<bool(std::atomic<bool>* abort)> available;  // yt-dlp
    std::function<YtDlpResult(const std::string& webURL, std::atomic<bool>* abort)> metadata;
    std::function<MixcloudTracklistResult(const std::string& username, const std::string& slug, std::atomic<bool>* abort)> tracklist;
};

// Stream URL resolver - coordinates caching and yt-dlp extraction. Any thread.
// Never destroyed, since a worker may outlive quit.
class StreamResolver {
public:
    StreamResolver(std::shared_ptr<Executor> executor, std::shared_ptr<StreamCache> streams,
                   std::shared_ptr<MetadataCache> metadata, StreamLookups lookups, std::shared_ptr<Log> log);
    StreamResolver(const StreamResolver&) = delete;
    StreamResolver& operator=(const StreamResolver&) = delete;

    // Resolve stream URL for internal URL (e.g., "mixcloud://user/track")
    // Checks cache first, then falls back to yt-dlp extraction
    // abortFlag can be used to cancel long-running operations
    ResolveResult resolve(const std::string& internalURL, std::atomic<bool>* abortFlag = nullptr);

    // Resolve bypassing cache (for 403 retry)
    ResolveResult resolveBypassCache(const std::string& internalURL, std::atomic<bool>* abortFlag = nullptr);

    // Blocks like the two above, for callers that are told to stop through a
    // function (an abort_callback). The lookup runs on another thread, so an
    // abort is answered at once; yt-dlp is then stopped behind it.
    ResolveResult resolveAbortable(const std::string& internalURL,
                                   bool bypassCache,
                                   const std::function<bool()>& aborting);

    // A new link for a stream whose old one ran out, once it works. "" if there
    // is none, or if told to stop. Blocks.
    std::string freshLink(const std::string& internalURL, const Clock& clock, const std::function<bool()>& aborting);

    // Prefetch stream URL and metadata in background
    // Does not block, results are cached for later use
    // onResolved: on the main thread, only when this call looked it up and it worked
    void prefetch(const std::string& internalURL, std::function<void()> onResolved = nullptr);

    // Check if a URL is currently being resolved
    bool isResolving(const std::string& internalURL);

    void initialize();

    // Nothing is looked up afterwards
    void shutdown();

private:
    ResolveResult doResolve(const std::string& internalURL, bool bypassCache, std::atomic<bool>* abortFlag);
    YtDlpResult lookUp(const std::string& internalURL, const std::string& webURL, std::atomic<bool>* abortFlag);
    void addTracklist(TrackInfo& info, const ParsedCloudURL& address, std::atomic<bool>* abortFlag);
    void debug(const std::string& text) const { m_log->line("StreamResolver" + text); }

    const std::shared_ptr<Executor> m_executor;
    const std::shared_ptr<StreamCache> m_streams;
    const std::shared_ptr<MetadataCache> m_metadata;
    const StreamLookups m_lookups;
    const std::shared_ptr<Log> m_log;
    std::mutex m_mutex;
    std::set<std::string> m_resolvingURLs;
    std::atomic<bool> m_shutdown{false};
    std::atomic<bool> m_initialized{false};
};

JL_COMPONENT_END
