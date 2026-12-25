//
//  YtDlpWrapper.cpp
//  cloud_streamer
//
//  yt-dlp subprocess wrapper with abort support and security validation
//

#include "cloud_streamer/YtDlpWrapper.h"
#include <algorithm>

JL_COMPONENT_BEGIN(cloud_streamer)

// "2026.12.01", whatever follows (-nightly, a time)
static bool startsWithVersion(std::string_view text) {
    constexpr std::string_view kShape = "dddd.dd.dd";
    if (text.size() < kShape.size()) return false;
    for (size_t i = 0; i < kShape.size(); ++i) {
        if (kShape[i] == 'd' ? !(text[i] >= '0' && text[i] <= '9') : text[i] != kShape[i]) return false;
    }
    return true;
}

bool YtDlpWrapper::isValidBinary(const std::string& path) const {
    // Security check 1: Must be absolute path
    if (!path::isAbsolute(path, m_places.style)) {
        debug("yt-dlp path is not absolute");
        return false;
    }

    // Security check 2: Must be in allowed directory
    if (std::none_of(m_places.allowedFolders.begin(), m_places.allowedFolders.end(),
                     [&](const std::string& folder) { return path.starts_with(folder); })) {
        debug("yt-dlp path not in allowed directory");
        return false;
    }

    // Security check 3: Must exist and be executable
    const auto info = m_files->stat(path);
    if (!info || info.value().type == FileInfo::Type::Folder) {
        debug("yt-dlp path does not exist");
        return false;
    }
    if (!m_files->isExecutable(path)) {
        debug("yt-dlp is not executable");
        return false;
    }
    return true;
}

void YtDlpWrapper::storeInvalid(bool clearStoredPath) {
    std::lock_guard<std::mutex> lock(m_pathMutex);
    m_pathValidated = false;
    if (clearStoredPath) m_validatedPath.clear();
}

void YtDlpWrapper::storeValid(const std::string& path) {
    std::lock_guard<std::mutex> lock(m_pathMutex);
    m_validatedPath = path;
    m_pathValidated = true;
}

bool YtDlpWrapper::validateBinary(const std::string& path, std::atomic<bool>* abortFlag) {
    if (!isValidBinary(path)) {
        storeInvalid(true);
        return false;
    }

    // Security check 4: Run --version and verify output format (YYYY.MM.DD)
    YtDlpProcessResult run = m_run(path, {"--version"}, abortFlag, 5);
    switch (run.end) {
        case YtDlpProcessResult::End::Aborted:
            return false;
        case YtDlpProcessResult::End::LaunchFailed:
            debug("Failed to launch yt-dlp for version check");
            storeInvalid(false);
            return false;
        case YtDlpProcessResult::End::TimedOut:
            debug("yt-dlp version check timed out");
            storeInvalid(false);
            return false;
        case YtDlpProcessResult::End::Exited:
            break;
    }

    if (run.exitStatus != 0) {
        debug("yt-dlp version check failed with non-zero exit");
        storeInvalid(false);
        return false;
    }

    // Verify version format: YYYY.MM.DD (possibly with suffix like -nightly)
    if (!startsWithVersion(run.output)) {
        debug("yt-dlp version output doesn't match expected format");
        storeInvalid(false);
        return false;
    }

    debug("yt-dlp validated: " + run.output);
    storeValid(path);
    return true;
}

std::string YtDlpWrapper::usablePath(std::atomic<bool>* abortFlag) {
    std::string configured = m_config->getYtDlpPath();
    if (configured.empty()) return "";

    // Only the configured path counts: a slow validation of an earlier one may
    // have stored that one last.
    bool validated = false;
    {
        std::lock_guard<std::mutex> lock(m_pathMutex);
        validated = m_pathValidated && m_validatedPath == configured;
    }
    if (validated && isValidBinary(configured)) return configured;

    return validateBinary(configured, abortFlag) ? configured : "";
}

bool YtDlpWrapper::isAvailable(std::atomic<bool>* abortFlag) {
    return !usablePath(abortFlag).empty();
}

std::string YtDlpWrapper::getYtDlpPath() const {
    std::lock_guard<std::mutex> lock(m_pathMutex);
    return m_validatedPath;
}

bool YtDlpWrapper::setYtDlpPath(const std::string& path) {
    if (validateBinary(path)) {
        m_config->setYtDlpPath(path);
        return true;
    }
    return false;
}

void YtDlpWrapper::clearPath() {
    storeInvalid(true);
}

YtDlpResult YtDlpWrapper::extractStreamURL(
    const std::string& cloudURL,
    const std::string& formatSpec,
    std::atomic<bool>* abortFlag,
    int timeoutSeconds
) {
    // Convert internal URL to web URL
    std::string webURL = URLUtils::internalSchemeToWebURL(cloudURL);
    if (webURL.empty()) {
        webURL = cloudURL;  // Already a web URL
    }

    std::vector<std::string> args;
    args.push_back("-g");  // Get URL only
    args.push_back("--no-playlist");
    args.push_back("--no-warnings");

    if (!formatSpec.empty()) {
        args.push_back("-f");
        args.push_back(formatSpec);
    }

    args.push_back(webURL);

    return execute(args, abortFlag, timeoutSeconds);
}

YtDlpResult YtDlpWrapper::extractMetadata(
    const std::string& cloudURL,
    std::atomic<bool>* abortFlag,
    int timeoutSeconds
) {
    // Convert internal URL to web URL
    std::string webURL = URLUtils::internalSchemeToWebURL(cloudURL);
    if (webURL.empty()) {
        webURL = cloudURL;
    }

    std::vector<std::string> args;
    args.push_back("-j");  // JSON output
    args.push_back("--no-playlist");
    args.push_back("--no-download");
    args.push_back("--no-warnings");
    if (URLUtils::getService(webURL) == CloudService::YouTube) {
        args.push_back("-f");
        args.push_back(FormatStrings::kYouTubeAudio);
    }
    args.push_back(webURL);

    YtDlpResult result = execute(args, abortFlag, timeoutSeconds);

    if (result.success && !result.streamURL.empty()) {
        // streamURL contains JSON in this case
        result.trackInfo = YtDlpParser::parseMetadataJSON(result.streamURL, cloudURL);
        if (!result.trackInfo.has_value()) {
            debug("Failed to parse yt-dlp JSON");
        } else if (!result.trackInfo->chapters.empty()) {
            debug("Parsed " + std::to_string(result.trackInfo->chapters.size()) +
                     " chapters from yt-dlp");
        }
        // Get stream URL from parsed trackInfo
        if (result.trackInfo.has_value() && !result.trackInfo->streamURL.empty()) {
            result.streamURL = result.trackInfo->streamURL;
            debug("Extracted stream URL: " + result.streamURL.substr(0, 80) + "...");
        } else {
            result.streamURL.clear();
            debug("No stream URL found in metadata");
        }
    }

    return result;
}

YtDlpResult YtDlpWrapper::execute(
    const std::vector<std::string>& arguments,
    std::atomic<bool>* abortFlag,
    int timeoutSeconds
) {
    YtDlpResult result;

    const std::string path = usablePath(abortFlag);

    // Checked first: an abort also ends the version check, with no path
    if (abortFlag && abortFlag->load()) {
        result.error = JLCloudError::Cancelled;
        result.errorMessage = "Operation cancelled";
        return result;
    }

    if (path.empty()) {
        result.error = JLCloudError::YtDlpNotFound;
        result.errorMessage = "yt-dlp not available";
        return result;
    }

    YtDlpProcessResult run = m_run(path, arguments, abortFlag, timeoutSeconds);
    switch (run.end) {
        case YtDlpProcessResult::End::LaunchFailed:
            result.error = JLCloudError::YtDlpFailed;
            result.errorMessage = "Failed to launch yt-dlp: " + run.launchError;
            return result;
        case YtDlpProcessResult::End::Aborted:
            result.error = JLCloudError::Cancelled;
            result.errorMessage = "Operation cancelled";
            return result;
        case YtDlpProcessResult::End::TimedOut:
            result.error = JLCloudError::Timeout;
            result.errorMessage = "yt-dlp timed out";
            return result;
        case YtDlpProcessResult::End::Exited:
            break;
    }

    if (run.exitStatus != 0) {
        result.error = YtDlpParser::parseErrorOutput(run.errorOutput);
        if (result.error == JLCloudError::None) {
            result.error = JLCloudError::YtDlpFailed;
        }
        result.errorMessage = run.errorOutput.empty() ? "yt-dlp failed" : run.errorOutput;
        return result;
    }

    // Trim whitespace from output
    std::string output = std::move(run.output);
    while (!output.empty() && (output.back() == '\n' || output.back() == '\r')) {
        output.pop_back();
    }

    result.success = true;
    result.streamURL = std::move(output);  // Contains URL or JSON depending on operation
    return result;
}

YtDlpSearchResult YtDlpWrapper::search(
    CloudService service,
    const std::string& query,
    int maxResults,
    std::atomic<bool>* abortFlag,
    int timeoutSeconds
) {
    YtDlpSearchResult result;

    if (query.empty()) {
        result.error = JLCloudError::SearchNoResults;
        result.errorMessage = "Empty search query";
        return result;
    }

    // Clamp maxResults to 1-50 range
    maxResults = std::max(1, std::min(50, maxResults));

    // Build search query: scsearch<N>:<query> or ytsearch<N>:<query>
    const char* prefix = service == CloudService::YouTube ? "ytsearch" : "scsearch";
    std::string searchQuery = prefix + std::to_string(maxResults) + ":" + query;

    std::vector<std::string> args;
    args.push_back("--flat-playlist");  // Don't extract full info for each entry
    args.push_back("-J");               // JSON output
    args.push_back("--no-warnings");
    args.push_back(searchQuery);

    YtDlpResult execResult = execute(args, abortFlag, timeoutSeconds);

    if (!execResult.success) {
        result.error = execResult.error;
        result.errorMessage = execResult.errorMessage;

        // Map specific errors for search context
        if (result.error == JLCloudError::Cancelled) {
            result.error = JLCloudError::SearchCancelled;
        } else if (result.error == JLCloudError::Timeout) {
            result.error = JLCloudError::SearchTimeout;
        }
        return result;
    }

    // Parse JSON output
    result.entries = YtDlpParser::parseSearchJSON(execResult.streamURL);

    if (result.entries.empty()) {
        result.error = JLCloudError::SearchNoResults;
        result.errorMessage = "No results found";
        return result;
    }

    result.success = true;
    debug("Search returned " + std::to_string(result.entries.size()) + " results");
    return result;
}

JL_COMPONENT_END
