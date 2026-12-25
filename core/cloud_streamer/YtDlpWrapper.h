//
//  YtDlpWrapper.h
//  cloud_streamer
//
//  yt-dlp subprocess wrapper with abort support and security validation
//

#pragma once

#include "cloud_streamer/CloudConfig.h"
#include "cloud_streamer/CloudErrors.h"
#include "cloud_streamer/TrackInfo.h"
#include "cloud_streamer/URLUtils.h"
#include "cloud_streamer/YtDlpParser.h"
#include "cloud_streamer/YtDlpProcess.h"
#include <atomic>
#include <mutex>

JL_COMPONENT_BEGIN(cloud_streamer)

// Result of yt-dlp execution
struct YtDlpResult {
    bool success = false;
    JLCloudError error = JLCloudError::None;
    std::string errorMessage;

    // For stream URL extraction
    std::string streamURL;

    // For metadata extraction
    std::optional<TrackInfo> trackInfo;
};

// YtDlpTrackInfo (search entry) is defined in cloud_streamer/YtDlpParser.h

// Result of search operation
struct YtDlpSearchResult {
    std::vector<YtDlpTrackInfo> entries;
    bool success = false;
    JLCloudError error = JLCloudError::None;
    std::string errorMessage;
};

// YtDlpRunner::run
using RunYtDlp = std::function<YtDlpProcessResult(const std::string& path, const std::vector<std::string>& arguments,
                                                  std::atomic<bool>* abort, double timeoutSeconds)>;

// Default timeout values in seconds
constexpr int kDefaultTimeoutSeconds = 30;
constexpr int kMetadataTimeoutSeconds = 60;  // Metadata extraction can be slower

// Thread-safe. Everything but isValidBinary, getYtDlpPath and clearPath
// may run a process and block: never call those on main.
class YtDlpWrapper {
public:
    YtDlpWrapper(RunYtDlp run, std::shared_ptr<CloudConfig> config, std::shared_ptr<Files> files,
                 std::shared_ptr<Log> log, YtDlpPlaces places)
        : m_run(std::move(run)), m_config(std::move(config)), m_files(std::move(files)), m_log(std::move(log)),
          m_places(std::move(places)) {}
    YtDlpWrapper(const YtDlpWrapper&) = delete;
    YtDlpWrapper& operator=(const YtDlpWrapper&) = delete;

    // Validate yt-dlp binary at path
    // Performs security checks: absolute path, executable, version output
    // An aborted check returns false and leaves the validated path as it was
    bool validateBinary(const std::string& path, std::atomic<bool>* abortFlag = nullptr);

    // Security check for path: absolute, in an allowed folder, exists,
    // executable. File checks only, no subprocess: safe on main.
    bool isValidBinary(const std::string& path) const;

    // Check if we have a valid yt-dlp path configured
    // Runs --version the first time and after the configured path changed
    bool isAvailable(std::atomic<bool>* abortFlag = nullptr);

    // Extract stream URL for a cloud URL
    // abortFlag: poll this to cancel operation
    YtDlpResult extractStreamURL(
        const std::string& cloudURL,
        const std::string& formatSpec,
        std::atomic<bool>* abortFlag = nullptr,
        int timeoutSeconds = kDefaultTimeoutSeconds
    );

    // Extract metadata for a cloud URL
    YtDlpResult extractMetadata(
        const std::string& cloudURL,
        std::atomic<bool>* abortFlag = nullptr,
        int timeoutSeconds = kMetadataTimeoutSeconds
    );

    // Search for tracks on SoundCloud or YouTube
    // query: search term
    // maxResults: maximum number of results (1-50)
    YtDlpSearchResult search(
        CloudService service,
        const std::string& query,
        int maxResults = 50,
        std::atomic<bool>* abortFlag = nullptr,
        int timeoutSeconds = kDefaultTimeoutSeconds
    );

    // Get the validated yt-dlp path (empty until something validated one)
    std::string getYtDlpPath() const;

    // Set the yt-dlp path (automatically validates)
    bool setYtDlpPath(const std::string& path);

    // Clear cached path
    void clearPath();

private:
    // The configured path once it is validated, else empty. A copy, so a
    // running process never depends on the fields below.
    std::string usablePath(std::atomic<bool>* abortFlag);

    // Store a validation's outcome
    void storeInvalid(bool clearStoredPath);
    void storeValid(const std::string& path);

    // Execute yt-dlp with arguments
    YtDlpResult execute(
        const std::vector<std::string>& arguments,
        std::atomic<bool>* abortFlag,
        int timeoutSeconds
    );

    void debug(const std::string& text) const { m_log->line(text); }

    const RunYtDlp m_run;
    const std::shared_ptr<CloudConfig> m_config;
    const std::shared_ptr<Files> m_files;
    const std::shared_ptr<Log> m_log;
    const YtDlpPlaces m_places;

    // Cached validated path. The lock is held only to read or store the two
    // fields, never while a process runs.
    mutable std::mutex m_pathMutex;
    std::string m_validatedPath;
    bool m_pathValidated = false;
};

JL_COMPONENT_END
