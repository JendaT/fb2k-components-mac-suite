#import "StreamResolver.h"
#import "YtDlpWrapper.h"
#import "MixcloudAPI.h"
#import "../Core/CloudConfig.h"
#include "cloud_streamer/URLUtils.h"
#include "../Core/CoreNamespace.h"
#import "../Core/StreamCache.h"
#import "../Core/MetadataCache.h"

namespace cloud_streamer {

StreamResolver& StreamResolver::shared() {
    static StreamResolver instance;
    return instance;
}

StreamResolver::StreamResolver()
    : m_queue(dispatch_queue_create("com.jl.cloudstreamer.resolver", DISPATCH_QUEUE_SERIAL))
    , m_resolvingURLs([[NSMutableSet alloc] init])
    , m_shutdown(false)
    , m_initialized(false) {
}

StreamResolver::~StreamResolver() {
    shutdown();
}

void StreamResolver::initialize() {
    if (m_initialized) return;
    m_initialized = true;
    logDebug("StreamResolver initialized");
}

void StreamResolver::shutdown() {
    if (m_shutdown) return;
    m_shutdown = true;

    dispatch_sync(m_queue, ^{
        [m_resolvingURLs removeAllObjects];
    });

    logDebug("StreamResolver shutdown complete");
}

std::string StreamResolver::internalToWebURL(const std::string& internalURL) {
    ParsedCloudURL parsed = URLUtils::parseURL(internalURL);
    return URLUtils::internalSchemeToWebURL(internalURL);
}

bool StreamResolver::isResolving(const std::string& internalURL) {
    if (m_shutdown || internalURL.empty()) return false;

    __block bool result = false;
    NSString* key = [NSString stringWithUTF8String:internalURL.c_str()];

    dispatch_sync(m_queue, ^{
        result = [m_resolvingURLs containsObject:key];
    });

    return result;
}

ResolveResult StreamResolver::resolve(const std::string& internalURL,
                                      std::atomic<bool>* abortFlag) {
    return doResolve(internalURL, false, abortFlag);
}

ResolveResult StreamResolver::resolveBypassCache(const std::string& internalURL,
                                                  std::atomic<bool>* abortFlag) {
    return doResolve(internalURL, true, abortFlag);
}

ResolveResult StreamResolver::resolveAbortable(const std::string& internalURL,
                                               bool bypassCache,
                                               const std::function<bool()>& aborting) {
    struct Lookup {
        std::string address;  // its own copy: the lookup may outlive this call
        std::atomic<bool> abort{false};
        ResolveResult result;
        dispatch_semaphore_t done = dispatch_semaphore_create(0);
    };
    auto lookup = std::make_shared<Lookup>();
    lookup->address = internalURL;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        lookup->result = doResolve(lookup->address, bypassCache, &lookup->abort);
        dispatch_semaphore_signal(lookup->done);
    });
    while (dispatch_semaphore_wait(lookup->done, dispatch_time(DISPATCH_TIME_NOW, 50 * NSEC_PER_MSEC)) != 0) {
        if (aborting()) {
            lookup->abort = true;
            ResolveResult cancelled;
            cancelled.success = false;
            cancelled.error = JLCloudError::Cancelled;
            cancelled.errorMessage = "Operation cancelled";
            return cancelled;
        }
    }
    return lookup->result;
}

ResolveResult StreamResolver::doResolve(const std::string& internalURL,
                                        bool bypassCache,
                                        std::atomic<bool>* abortFlag) {
    ResolveResult result;
    result.success = false;
    result.error = JLCloudError::None;

    if (m_shutdown) {
        result.error = JLCloudError::Cancelled;
        result.errorMessage = "Resolver is shutdown";
        return result;
    }

    if (internalURL.empty()) {
        result.error = JLCloudError::InvalidURL;
        result.errorMessage = "Empty URL";
        return result;
    }

    // Check abort flag
    if (abortFlag && abortFlag->load()) {
        result.error = JLCloudError::Cancelled;
        result.errorMessage = "Operation cancelled";
        return result;
    }

    // Check stream cache first (unless bypassing)
    if (!bypassCache) {
        auto cached = StreamCache::shared().get(internalURL);
        if (cached.has_value()) {
            result.success = true;
            result.streamURL = cached->streamURL;
            result.availableAt = cached->availableAt;

            // Also get metadata from cache
            result.trackInfo = MetadataCache::shared().get(internalURL);

            logDebug("StreamResolver: cache hit for " + internalURL);
            return result;
        }
    }

    // Mark as resolving
    NSString* urlKey = [NSString stringWithUTF8String:internalURL.c_str()];
    dispatch_sync(m_queue, ^{
        [m_resolvingURLs addObject:urlKey];
    });

    // Convert to web URL for yt-dlp
    std::string webURL = internalToWebURL(internalURL);
    if (webURL.empty()) {
        result.error = JLCloudError::InvalidURL;
        result.errorMessage = "Failed to convert internal URL to web URL";
        dispatch_sync(m_queue, ^{
            [m_resolvingURLs removeObject:urlKey];
        });
        return result;
    }

    logDebug("StreamResolver: extracting stream for " + webURL);

    // Extract stream URL using yt-dlp
    YtDlpWrapper& ytdlp = YtDlpWrapper::shared();

    // Validate yt-dlp binary first (an aborted check is reported as an abort below)
    bool ytdlpAvailable = ytdlp.isAvailable(abortFlag);
    if (!ytdlpAvailable && !(abortFlag && abortFlag->load())) {
        result.error = JLCloudError::YtDlpNotFound;
        result.errorMessage = "yt-dlp binary not configured or invalid";
        dispatch_sync(m_queue, ^{
            [m_resolvingURLs removeObject:urlKey];
        });
        return result;
    }

    // Check abort again
    if (abortFlag && abortFlag->load()) {
        result.error = JLCloudError::Cancelled;
        result.errorMessage = "Operation cancelled";
        dispatch_sync(m_queue, ^{
            [m_resolvingURLs removeObject:urlKey];
        });
        return result;
    }

    // Extract stream URL with metadata
    auto extractResult = ytdlp.extractMetadata(webURL, abortFlag);

    // Remove from resolving set
    dispatch_sync(m_queue, ^{
        [m_resolvingURLs removeObject:urlKey];
    });

    if (!extractResult.success) {
        result.error = extractResult.error;
        result.errorMessage = extractResult.errorMessage;
        if (result.error == JLCloudError::FormatNotFound &&
            URLUtils::getService(internalURL) == CloudService::YouTube) {
            result.errorMessage = "This YouTube video has no audio that can be played (live streams aren't supported)";
        }
        return result;
    }

    if (extractResult.streamURL.empty()) {
        result.error = JLCloudError::YtDlpFailed;
        result.errorMessage = "No stream URL extracted";
        return result;
    }

    // Success - cache the results
    result.success = true;
    result.streamURL = extractResult.streamURL;
    result.trackInfo = extractResult.trackInfo;
    if (result.trackInfo.has_value()) result.availableAt = result.trackInfo->streamAvailableAt;

    // Determine service from URL
    ParsedCloudURL parsed = URLUtils::parseURL(internalURL);
    CloudService service = parsed.service;

    // For Mixcloud tracks, fetch tracklist from API and populate chapters
    if (service == CloudService::Mixcloud && result.trackInfo.has_value()) {
        // yt-dlp doesn't extract Mixcloud tracklist, fetch it directly
        logDebug("StreamResolver: fetching Mixcloud tracklist for " + parsed.username + "/" + parsed.slug);

        auto tracklistResult = MixcloudAPI::shared().fetchTracklist(
            parsed.username, parsed.slug, abortFlag);

        if (tracklistResult.success && !tracklistResult.sections.empty()) {
            TrackInfo& info = result.trackInfo.value();

            // Use uploader name as artist (not tracklist artists)
            if (!tracklistResult.uploaderName.empty()) {
                info.artist = tracklistResult.uploaderName;
                info.uploader = tracklistResult.uploaderName;
            }

            // Convert Mixcloud sections to chapters
            info.chapters.clear();
            for (size_t i = 0; i < tracklistResult.sections.size(); ++i) {
                const auto& section = tracklistResult.sections[i];

                Chapter chapter;
                chapter.title = section.songName;
                chapter.artist = section.artistName;
                chapter.startTime = section.startSeconds;

                // End time is the start of the next section, or 0 (until end)
                if (i + 1 < tracklistResult.sections.size()) {
                    chapter.endTime = tracklistResult.sections[i + 1].startSeconds;
                } else {
                    chapter.endTime = info.duration;  // Use track duration as end
                }

                info.chapters.push_back(std::move(chapter));
            }

            logDebug("StreamResolver: added " + std::to_string(info.chapters.size()) +
                     " chapters from Mixcloud tracklist");
        } else {
            logDebug("StreamResolver: no tracklist available for this Mixcloud track");
        }
    }

    // Cache stream URL
    StreamCache::shared().set(internalURL, result.streamURL, service, result.availableAt);

    // Cache metadata if available
    if (result.trackInfo.has_value()) {
        TrackInfo info = result.trackInfo.value();
        info.internalURL = internalURL;
        info.webURL = webURL;
        info.service = service;
        MetadataCache::shared().set(internalURL, info);
    }

    logDebug("StreamResolver: resolved " + internalURL + " -> stream URL obtained");
    return result;
}

void StreamResolver::resolveAsync(const std::string& internalURL,
                                  ResolveCallback callback,
                                  std::atomic<bool>* abortFlag) {
    if (m_shutdown || internalURL.empty()) {
        ResolveResult result;
        result.success = false;
        result.error = m_shutdown ? JLCloudError::Cancelled : JLCloudError::InvalidURL;
        result.errorMessage = m_shutdown ? "Resolver is shutdown" : "Empty URL";
        dispatch_async(dispatch_get_main_queue(), ^{
            callback(result);
        });
        return;
    }

    // Capture variables for block
    std::string urlCopy = internalURL;

    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        ResolveResult result = resolve(urlCopy, abortFlag);
        dispatch_async(dispatch_get_main_queue(), ^{
            callback(result);
        });
    });
}

void StreamResolver::prefetch(const std::string& internalURL, std::function<void()> onResolved) {
    if (m_shutdown || internalURL.empty()) return;

    // Check if already cached
    auto cached = StreamCache::shared().get(internalURL);
    if (cached.has_value()) {
        logDebug("StreamResolver: prefetch skipped (already cached) for " + internalURL);
        return;
    }

    // Check if already resolving
    if (isResolving(internalURL)) {
        logDebug("StreamResolver: prefetch skipped (already resolving) for " + internalURL);
        return;
    }

    logDebug("StreamResolver: prefetching " + internalURL);

    // Resolve in background with no abort flag
    std::string urlCopy = internalURL;
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_LOW, 0), ^{
        if (!m_shutdown && resolve(urlCopy, nullptr).success && onResolved) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (!m_shutdown) onResolved();
            });
        }
    });
}

void StreamResolver::cancelPrefetch() {
    // Currently prefetch operations use nullptr for abortFlag,
    // so we can't individually cancel them. This clears the
    // resolving set which will cause new operations to start fresh.
    dispatch_sync(m_queue, ^{
        [m_resolvingURLs removeAllObjects];
    });

    logDebug("StreamResolver: prefetch operations cancelled");
}

std::optional<TrackInfo> StreamResolver::getMetadata(const std::string& internalURL,
                                                     std::atomic<bool>* abortFlag) {
    if (m_shutdown || internalURL.empty()) {
        return std::nullopt;
    }

    // Check metadata cache first
    auto cached = MetadataCache::shared().get(internalURL);
    if (cached.has_value()) {
        return cached;
    }

    // Not cached - resolve to get metadata
    auto result = resolve(internalURL, abortFlag);
    if (result.success) {
        return result.trackInfo;
    }

    return std::nullopt;
}

} // namespace cloud_streamer
