//
//  CloudStreamer.cpp
//  cloud_streamer
//
//  The component's parts, put together from what the platform supplies
//

#include "cloud_streamer/CloudStreamer.h"
#include "cloud_streamer/RangeFetch.h"
#include "cloud_streamer/SearchResults.h"

JL_COMPONENT_BEGIN(cloud_streamer)

namespace {

SearchBackend ytDlpSearch(YtDlpWrapper& ytDlp, CloudService service) {
    return [&ytDlp, service](const std::string& query, int maxResults, int timeoutSeconds, std::atomic<bool>* abort) {
        return outcomeOf(ytDlp.search(service, query, maxResults, abort, timeoutSeconds));
    };
}

SearchBackend mixcloudSearch(MixcloudAPI& api) {
    return [&api](const std::string& query, int maxResults, int timeoutSeconds, std::atomic<bool>* abort) {
        return outcomeOf(api.search(query, maxResults, abort, timeoutSeconds));
    };
}

} // anonymous namespace

CloudStreamer::CloudStreamer(CloudPlatform p)
    : clock(p.clock),
      executor(p.executor),
      files(p.files),
      reachability(p.reachability),
      console(p.console),
      ytDlpPlaces(p.ytDlp),
      config(std::make_shared<CloudConfig>(p.settings, p.files, p.ytDlp)),
      debug(std::make_shared<DebugLog>(config, console)),
      streams(std::make_shared<StreamCache>(clock, debug)),
      metadata(std::make_shared<MetadataCache>(files, executor, clock, debug, p.metadataFolder)),
      thumbnails(std::make_shared<ThumbnailCache>(files, p.makeHttp(ThumbnailCache::httpOptions()), executor, clock,
                                                  debug, p.thumbnailFolder)),
      fetchRange(rangeFetchOver(p.makeHttp(rangeHttpOptions()))),
      m_runner(std::move(p.processes), files, p.ytDlp),
      ytDlp([this](const std::string& path, const std::vector<std::string>& arguments, std::atomic<bool>* abort,
                   double timeoutSeconds) { return m_runner.run(path, arguments, abort, timeoutSeconds); },
            config, files, debug, p.ytDlp),
      mixcloud(p.makeHttp(MixcloudAPI::httpOptions())),
      resolver(executor, streams, metadata,
               {[this](std::atomic<bool>* abort) { return ytDlp.isAvailable(abort); },
                [this](const std::string& webURL, std::atomic<bool>* abort) { return ytDlp.extractMetadata(webURL, abort); },
                [this](const std::string& username, const std::string& slug, std::atomic<bool>* abort) {
                    return mixcloud.fetchTracklist(username, slug, abort);
                }},
               debug),
      searches(executor, {ytDlpSearch(ytDlp, CloudService::SoundCloud), mixcloudSearch(mixcloud),
                          ytDlpSearch(ytDlp, CloudService::YouTube)}) {
    p.settings->onFailedWrite([console = console](const std::string&, std::string_view) {
        console->error("Failed to save config value");
    });
}

void CloudStreamer::start() {
    metadata->initialize();
    thumbnails->initialize();
    resolver.initialize();
    config->getYtDlpPath();  // looks for yt-dlp if none is set
    console->line("Component loaded");
}

void CloudStreamer::quit() {
    // Aborts every search; none is delivered or started during the rest of quit
    searches.shutdown();
    // Stops searches and stream lookups
    m_runner.quit();
    resolver.shutdown();
    thumbnails->shutdown();
    metadata->shutdown();  // saves to disk
    streams->shutdown();
    console->line("Component unloading");
}

JL_COMPONENT_END
