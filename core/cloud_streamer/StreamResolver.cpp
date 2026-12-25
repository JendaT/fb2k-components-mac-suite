#include "cloud_streamer/StreamResolver.h"
#include "cloud_streamer/Arrival.h"
#include "cloud_streamer/URLUtils.h"
#include "cloud_streamer/YouTubeLink.h"
#include <algorithm>

JL_COMPONENT_BEGIN(cloud_streamer)

namespace {

ResolveResult failed(JLCloudError error, std::string message) {
    ResolveResult result;
    result.error = error;
    result.errorMessage = std::move(message);
    return result;
}

YtDlpResult notLookedUp(JLCloudError error, std::string message) {
    YtDlpResult result;
    result.success = false;
    result.error = error;
    result.errorMessage = std::move(message);
    return result;
}

bool isSet(const std::atomic<bool>* flag) { return flag && flag->load(); }

} // anonymous namespace

StreamResolver::StreamResolver(std::shared_ptr<Executor> executor, std::shared_ptr<StreamCache> streams,
                               std::shared_ptr<MetadataCache> metadata, StreamLookups lookups, std::shared_ptr<Log> log)
    : m_executor(std::move(executor)), m_streams(std::move(streams)), m_metadata(std::move(metadata)),
      m_lookups(std::move(lookups)), m_log(std::move(log)) {}

void StreamResolver::initialize() {
    if (!m_initialized.exchange(true)) debug(" initialized");
}

void StreamResolver::shutdown() {
    if (m_shutdown.exchange(true)) return;
    {
        const std::lock_guard lock(m_mutex);
        m_resolvingURLs.clear();
    }
    debug(" shutdown complete");
}

bool StreamResolver::isResolving(const std::string& internalURL) {
    if (m_shutdown || internalURL.empty()) return false;
    const std::lock_guard lock(m_mutex);
    return m_resolvingURLs.count(internalURL) != 0;
}

ResolveResult StreamResolver::resolve(const std::string& internalURL, std::atomic<bool>* abortFlag) {
    return doResolve(internalURL, false, abortFlag);
}

ResolveResult StreamResolver::resolveBypassCache(const std::string& internalURL, std::atomic<bool>* abortFlag) {
    return doResolve(internalURL, true, abortFlag);
}

ResolveResult StreamResolver::resolveAbortable(const std::string& internalURL,
                                               bool bypassCache,
                                               const std::function<bool()>& aborting) {
    // It may outlive this call.
    struct Lookup {
        std::atomic<bool> abort{false};
        Arrival<ResolveResult> result;
    };
    const auto lookup = std::make_shared<Lookup>();
    m_executor->post(Priority::UserInitiated, [this, lookup, address = internalURL, bypassCache] {
        lookup->result.bring(doResolve(address, bypassCache, &lookup->abort));
    });
    while (!lookup->result.wait(Millis(50))) {
        if (aborting()) {
            lookup->abort = true;
            return failed(JLCloudError::Cancelled, "Operation cancelled");
        }
    }
    return lookup->result.take();
}

YtDlpResult StreamResolver::lookUp(const std::string& internalURL, const std::string& webURL,
                                   std::atomic<bool>* abortFlag) {
    if (webURL.empty()) return notLookedUp(JLCloudError::InvalidURL, "Failed to convert internal URL to web URL");

    debug(": extracting stream for " + webURL);

    // Validate yt-dlp binary first (an aborted check is reported as an abort)
    const bool available = m_lookups.available(abortFlag);
    if (isSet(abortFlag)) return notLookedUp(JLCloudError::Cancelled, "Operation cancelled");
    if (!available) return notLookedUp(JLCloudError::YtDlpNotFound, "yt-dlp binary not configured or invalid");

    YtDlpResult found = m_lookups.metadata(webURL, abortFlag);
    if (!found.success && found.error == JLCloudError::FormatNotFound &&
        URLUtils::getService(internalURL) == CloudService::YouTube) {
        found.errorMessage = "This YouTube video has no audio that can be played (live streams aren't supported)";
    }
    return found;
}

// yt-dlp doesn't extract Mixcloud's tracklist
void StreamResolver::addTracklist(TrackInfo& info, const ParsedCloudURL& address, std::atomic<bool>* abortFlag) {
    debug(": fetching Mixcloud tracklist for " + address.username + "/" + address.slug);

    const MixcloudTracklistResult found = m_lookups.tracklist(address.username, address.slug, abortFlag);
    if (!found.success || found.sections.empty()) {
        debug(": no tracklist available for this Mixcloud track");
        return;
    }

    // Use uploader name as artist (not tracklist artists)
    if (!found.uploaderName.empty()) {
        info.artist = found.uploaderName;
        info.uploader = found.uploaderName;
    }

    info.chapters.clear();
    for (size_t i = 0; i < found.sections.size(); ++i) {
        const auto& section = found.sections[i];
        Chapter chapter;
        chapter.title = section.songName;
        chapter.artist = section.artistName;
        chapter.startTime = section.startSeconds;
        // Ends where the next one starts, the last one with the track
        chapter.endTime = i + 1 < found.sections.size() ? found.sections[i + 1].startSeconds : info.duration;
        info.chapters.push_back(std::move(chapter));
    }
    debug(": added " + std::to_string(info.chapters.size()) + " chapters from Mixcloud tracklist");
}

ResolveResult StreamResolver::doResolve(const std::string& internalURL, bool bypassCache, std::atomic<bool>* abortFlag) {
    if (m_shutdown) return failed(JLCloudError::Cancelled, "Resolver is shutdown");
    if (internalURL.empty()) return failed(JLCloudError::InvalidURL, "Empty URL");
    if (isSet(abortFlag)) return failed(JLCloudError::Cancelled, "Operation cancelled");

    ResolveResult result;
    if (!bypassCache) {
        if (const auto cached = m_streams->get(internalURL)) {
            result.success = true;
            result.streamURL = cached->streamURL;
            result.availableAt = cached->availableAt;
            result.trackInfo = m_metadata->get(internalURL);
            debug(": cache hit for " + internalURL);
            return result;
        }
    }

    {
        const std::lock_guard lock(m_mutex);
        m_resolvingURLs.insert(internalURL);
    }
    const std::string webURL = URLUtils::internalSchemeToWebURL(internalURL);
    YtDlpResult found = lookUp(internalURL, webURL, abortFlag);
    {
        const std::lock_guard lock(m_mutex);
        m_resolvingURLs.erase(internalURL);
    }

    if (!found.success) return failed(found.error, found.errorMessage);
    if (found.streamURL.empty()) return failed(JLCloudError::YtDlpFailed, "No stream URL extracted");

    result.success = true;
    result.streamURL = found.streamURL;
    result.trackInfo = std::move(found.trackInfo);

    const ParsedCloudURL address = URLUtils::parseURL(internalURL);
    if (result.trackInfo) {
        result.availableAt = result.trackInfo->streamAvailableAt;
        if (address.service == CloudService::Mixcloud) addTracklist(*result.trackInfo, address, abortFlag);
    }

    m_streams->set(internalURL, result.streamURL, address.service, result.availableAt);
    if (result.trackInfo) {
        TrackInfo info = *result.trackInfo;
        info.internalURL = internalURL;
        info.webURL = webURL;
        info.service = address.service;
        m_metadata->set(internalURL, info);
    }

    debug(": resolved " + internalURL + " -> stream URL obtained");
    return result;
}

std::string StreamResolver::freshLink(const std::string& internalURL, const Clock& clock,
                                      const std::function<bool()>& aborting) {
    const ResolveResult result = resolveAbortable(internalURL, true, aborting);
    if (!result.success) return "";
    Arrival<bool> never;
    while (true) {
        const double wait = youTubeLinkWait(result.availableAt, unixSeconds(clock.wall()));
        if (wait <= 0) return result.streamURL;
        if (aborting()) return "";
        never.wait(std::min(Millis(50), Millis(static_cast<std::int64_t>(wait * 1000) + 1)));
    }
}

void StreamResolver::prefetch(const std::string& internalURL, std::function<void()> onResolved) {
    if (m_shutdown || internalURL.empty()) return;

    if (m_streams->get(internalURL)) {
        debug(": prefetch skipped (already cached) for " + internalURL);
        return;
    }
    if (isResolving(internalURL)) {
        debug(": prefetch skipped (already resolving) for " + internalURL);
        return;
    }

    debug(": prefetching " + internalURL);
    m_executor->post(Priority::Utility, [this, address = internalURL, onResolved = std::move(onResolved)] {
        if (m_shutdown || !resolve(address).success || !onResolved) return;
        m_executor->postMain([this, onResolved] {
            if (!m_shutdown) onResolved();
        });
    });
}

JL_COMPONENT_END
