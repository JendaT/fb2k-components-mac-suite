//
//  YtDlpWrapper.h
//  foo_jl_cloud_streamer_mac
//
//  yt-dlp subprocess wrapper with abort support and security validation
//

#pragma once

#include "cloud_streamer/CloudErrors.h"
#include "cloud_streamer/TrackInfo.h"
#include "cloud_streamer/URLUtils.h"
#include "cloud_streamer/YtDlpParser.h"
#include "../Core/CoreNamespace.h"
#include <string>
#include <optional>
#include <atomic>
#include <functional>
#include <mutex>

namespace cloud_streamer JL_HIDDEN {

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

// yt-dlp operation types
enum class YtDlpOperation {
    ExtractStreamURL,   // Get playable stream URL (-g)
    ExtractMetadata,    // Get JSON metadata (-j)
    ValidateBinary,     // Verify binary is valid (--version)
    Search              // Search for tracks (--flat-playlist -J)
};

// Default timeout values in seconds
constexpr int kDefaultTimeoutSeconds = 30;
constexpr int kMetadataTimeoutSeconds = 60;  // Metadata extraction can be slower

// Thread-safe. Everything but isValidYtDlpBinary, getYtDlpPath and clearPath
// may run a process and block: never call those on main.
class YtDlpWrapper {
public:
    // Singleton access; never destroyed, since a worker may outlive quit
    static YtDlpWrapper& shared();

    // Validate yt-dlp binary at path
    // Performs security checks: absolute path, executable, version output
    // An aborted check returns false and leaves the validated path as it was
    bool validateBinary(const std::string& path, std::atomic<bool>* abortFlag = nullptr);

    // Security check for path: absolute, in an allowed folder, exists,
    // executable. File checks only, no subprocess: safe on main.
    static bool isValidYtDlpBinary(const std::string& path);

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
    YtDlpWrapper() = default;
    ~YtDlpWrapper() = default;

    // Non-copyable
    YtDlpWrapper(const YtDlpWrapper&) = delete;
    YtDlpWrapper& operator=(const YtDlpWrapper&) = delete;

    // The configured path once it is validated, else empty. A copy, so a
    // running process never depends on the fields below.
    std::string usablePath(std::atomic<bool>* abortFlag);

    // Store a validation's outcome
    void storeInvalid(bool clearStoredPath);
    void storeValid(const std::string& path);

    // Execute yt-dlp with arguments
    YtDlpResult execute(
        const std::vector<std::string>& arguments,
        YtDlpOperation operation,
        std::atomic<bool>* abortFlag,
        int timeoutSeconds
    );

    // Cached validated path. The lock is held only to read or store the two
    // fields, never while a process runs.
    mutable std::mutex m_pathMutex;
    std::string m_validatedPath;
    bool m_pathValidated = false;
};

} // namespace cloud_streamer
