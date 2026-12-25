#include "biography/ImageCache.h"
#include "biography/ApiConstants.h"
#include "biography/CacheKeys.h"
#include "common/Numbers.h"
#include "common/Text.h"
#include "common/Url.h"
JL_COMPONENT_BEGIN(biography)
namespace {
constexpr std::size_t kMostInMemory = 50, kMostBytesInMemory = 100 * 1024 * 1024;
constexpr int kThumbnailEdge = 200, kFullEdge = 2048;

std::string keyOf(const std::string& url, PictureSize size) { return imageFileName(url, size == PictureSize::Thumbnail); }

std::string nameOf(const std::string& url) {                       // for the log
    const auto parts = url::splitLikeNSURL(url);
    if (!parts) return url;
    return std::string(path::fileName(url::decode(parts->path).value_or(parts->path), path::Style::Posix));
}

bool isPlaceholder(const std::string& url) {                       // where the service led, not what was asked for
    return text::find(url, kDeezerPlaceholderHash, 0) || text::find(url, kLastFmPlaceholderHash, 0);
}
}

struct ImageCache::State {
    const std::string folder;
    const std::shared_ptr<PictureCodec> codec;
    const std::shared_ptr<Files> files;
    const std::shared_ptr<Executor> executor;
    const std::shared_ptr<Log> log;
    const path::Style style;
    // One picture is decoded at a time, since a large one needs much memory meanwhile.
    const std::shared_ptr<Lane> decoding = executor->makeLane("com.foobar2000.biography.imagecache", Priority::Default);
    const CancelToken closed;

    std::mutex mutex;                                              // for the next two
    BoundedCache<std::string, PictureRef> memory{kMostInMemory, kMostBytesInMemory};
    std::map<std::string, std::vector<Done>> waiting;              // by key: one download is under way

    std::string pathOf(const std::string& key) const { return path::join(folder, key, style); }
    void say(const std::string& what) const { log->line("[Gallery/Cache] " + what); }
    void remember(const std::string& key, const PictureRef& picture, std::size_t cost) { const std::lock_guard l(mutex); memory.put(key, picture, cost); }

    // On the lane.
    void downloaded(const std::string& key, const std::string& name, PictureSize size, const Result<HttpResponse>& response) {
        PictureRef picture;
        PictureOutcome outcome = PictureOutcome::Failed;
        if (!response) {
            say("Download error for " + name + ": " + response.error().message);
        } else if (const HttpResponse& r = response.value(); r.status != 200) {
            say("HTTP " + std::to_string(r.status) + " for " + name);
            if (r.status == 404 || r.status == 410) outcome = PictureOutcome::NoPicture;
        } else {
            say("Downloaded " + std::to_string(r.body.size()) + " bytes from " + name);
            if (!isPlaceholder(r.finalUrl)) picture = codec->decode(r.body, size == PictureSize::Thumbnail ? kThumbnailEdge : kFullEdge);
            outcome = picture ? PictureOutcome::There : PictureOutcome::NoPicture;
        }
        if (picture) keep(key, picture);

        std::vector<Done> all;
        { const std::lock_guard l(mutex); if (auto waited = waiting.extract(key)) all = std::move(waited.mapped()); }
        executor->postMain([all = std::move(all), picture, outcome, closed = closed] {
            for (const Done& done : all) if (!closed.cancelled()) done(picture, outcome);   // one of them may end the cache
        });
    }
    void keep(const std::string& key, const PictureRef& picture) {
        remember(key, picture, static_cast<std::size_t>(picture->size.w * picture->size.h * 4));
        executor->post(Priority::Utility, [key, picture, path = pathOf(key), codec = codec, files = files, log = log] {
            const Bytes png = codec->png(*picture);
            if (png.empty() || !files->write(path, png)) log->line("[Gallery/Cache] Failed to write image to disk: " + key);
        });
    }
};

ImageCache::ImageCache(std::string folder, std::shared_ptr<PictureCodec> codec, std::shared_ptr<HttpClient> http, std::shared_ptr<Files> files,
                       std::shared_ptr<Executor> executor, std::shared_ptr<Log> log, path::Style style)
    : state_(new State{std::move(folder), std::move(codec), std::move(files), std::move(executor), std::move(log), style}), http_(std::move(http)) {
    (void)state_->files->makeFolder(state_->folder, true);
}

ImageCache::~ImageCache() { state_->closed.cancel(); }

PictureRef ImageCache::find(const std::string& url, PictureSize size) {
    State& s = *state_;
    const std::string key = keyOf(url, size);
    PictureRef picture;
    { const std::lock_guard l(s.mutex); if (const PictureRef* there = s.memory.get(key)) picture = *there; }
    if (picture) { s.say("Memory hit: " + nameOf(url)); return picture; }
    const auto file = s.files->read(s.pathOf(key));
    if (!file) return nullptr;
    picture = s.codec->open(file.value());
    if (!picture) { s.say("Disk hit but image init failed: " + nameOf(url)); return nullptr; }
    s.remember(key, picture, 0);                                   // only the number of pictures limits these
    s.say("Disk hit: " + nameOf(url) + ", size: " + num::fixed(picture->size.w, 0) + "x" + num::fixed(picture->size.h, 0));
    return picture;
}

void ImageCache::load(const std::string& url, PictureSize size, Done onMain) {
    State& s = *state_;
    const PictureRef there = find(url, size);
    const auto parts = url::splitLikeNSURL(url);
    const bool web = parts && (parts->scheme == "https" || parts->scheme == "http");
    if (there || !web) {
        if (!there) s.say("Rejecting non-HTTP URL: " + url);
        s.executor->postMain([there, onMain = std::move(onMain), closed = s.closed] { 
            if (!closed.cancelled()) onMain(there, there ? PictureOutcome::There : PictureOutcome::NoPicture);
        });
        return;
    }
    const std::string key = keyOf(url, size);
    {
        const std::lock_guard l(s.mutex);
        auto& waiting = s.waiting[key];
        waiting.push_back(std::move(onMain));
        if (waiting.size() > 1) return;
    }
    const std::string name = nameOf(url);
    s.say("Downloading: " + name);
    HttpRequest request;
    request.url = url;
    request.idleTimeout = kImageDownloadTimeout;
    http_->send(std::move(request), s.closed, [weak = std::weak_ptr(state_), lane = s.decoding, key, name, size](Result<HttpResponse> response) {
        lane->post([weak, key, name, size, response = std::move(response)] {
            if (const auto state = weak.lock()) state->downloaded(key, name, size, response);
        });
    });
}

void ImageCache::loadAhead(std::span<const std::string> urls, PictureSize size) {
    for (const std::string& url : urls) load(url, size, [](const PictureRef&, PictureOutcome) {});
}
JL_COMPONENT_END
