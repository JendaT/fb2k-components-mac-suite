//
//  CloudStreamer.h
//  cloud_streamer
//
//  The component's parts, put together from what the platform supplies
//

#pragma once

#include "cloud_streamer/CloudConfig.h"
#include "cloud_streamer/CloudSearchDispatcher.h"
#include "cloud_streamer/MetadataCache.h"
#include "cloud_streamer/MixcloudAPI.h"
#include "cloud_streamer/RangeReader.h"
#include "cloud_streamer/StreamCache.h"
#include "cloud_streamer/StreamResolver.h"
#include "cloud_streamer/ThumbnailCache.h"
#include "cloud_streamer/YtDlpProcess.h"
#include "cloud_streamer/YtDlpWrapper.h"

JL_COMPONENT_BEGIN(cloud_streamer)

struct CloudPlatform {
    std::shared_ptr<Clock> clock;
    std::shared_ptr<Executor> executor;
    std::shared_ptr<Files> files;
    std::shared_ptr<Processes> processes;          // the only reference, see YtDlpRunner
    std::shared_ptr<Reachability> reachability;
    std::shared_ptr<SettingsStore> settings;       // its failed writes are told on the console from here on
    std::shared_ptr<Log> console;                  // adds "[Cloud Streamer] "
    std::function<std::shared_ptr<HttpClient>(const HttpClientOptions&)> makeHttp;
    YtDlpPlaces ytDlp;
    std::string metadataFolder, thumbnailFolder;
};

// Made once and never destroyed, since a worker may outlive quit.
class CloudStreamer {
public:
    explicit CloudStreamer(CloudPlatform platform);
    CloudStreamer(const CloudStreamer&) = delete;
    CloudStreamer& operator=(const CloudStreamer&) = delete;

    // Main thread, when foobar2000 has started
    void start();
    // Main thread, at quit, after the search sources: ends searches, yt-dlp and downloads, and saves the metadata
    void quit();

    const std::shared_ptr<Clock> clock;
    const std::shared_ptr<Executor> executor;
    const std::shared_ptr<Files> files;
    const std::shared_ptr<Reachability> reachability;
    const std::shared_ptr<Log> console;
    const YtDlpPlaces ytDlpPlaces;
    const std::shared_ptr<CloudConfig> config;
    const std::shared_ptr<Log> debug;              // the console, while debug logging is on
    const std::shared_ptr<StreamCache> streams;
    const std::shared_ptr<MetadataCache> metadata;
    const std::shared_ptr<ThumbnailCache> thumbnails;
    const RangeFetch fetchRange;

private:
    YtDlpRunner m_runner;

public:
    YtDlpWrapper ytDlp;
    MixcloudAPI mixcloud;
    StreamResolver resolver;
    CloudSearchDispatcher searches;
};

JL_COMPONENT_END
