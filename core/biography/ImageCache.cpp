#include "biography/ImageCache.h"
#include "biography/ApiConstants.h"
#include "biography/CacheKeys.h"
#include "biography/RequestQueue.h"
#include "common/Numbers.h"
#include "common/Text.h"
#include "common/Url.h"
#include <algorithm>
#include <atomic>
#include <deque>
JL_COMPONENT_BEGIN(biography)
namespace {
constexpr std::size_t kMostInMemory = 50, kMostBytesInMemory = 100 * 1024 * 1024;
constexpr int kThumbnailEdge = 480, kFullEdge = 2048, kMostPerHost = 3, kNewFilesUntilCheck = 50;
constexpr std::chrono::hours kMarkedAgainAfter{24};

std::string keyOf(const std::string& url, PictureSize size) { return imageFileName(url, size == PictureSize::Thumbnail); }

std::string nameOf(const std::string& url) {                       // for the log
    const auto parts = url::splitLikeNSURL(url);
    if (!parts) return url;
    return std::string(path::fileName(url::decode(parts->path).value_or(parts->path), path::Style::Posix));
}

bool isPlaceholder(const std::string& url) {                       // where the service led, not what was asked for
    return text::find(url, kDeezerPlaceholderHash, 0) || text::find(url, kLastFmPlaceholderHash, 0);
}

struct Download { std::string url, key, name, host; PictureSize size; int tries = 0; };
}

struct ImageCache::State : std::enable_shared_from_this<State> {
    const std::string folder;
    const std::shared_ptr<PictureCodec> codec;
    const std::shared_ptr<Files> files;
    const std::shared_ptr<Executor> executor;
    const std::shared_ptr<Clock> clock;
    const std::shared_ptr<Log> log;
    const path::Style style;
    const std::weak_ptr<HttpClient> http;                          // it mustn't end within its own callback
    // One picture is decoded at a time, since a large one needs much memory meanwhile.
    const std::shared_ptr<Lane> decoding = executor->makeLane("com.foobar2000.biography.imagecache", Priority::Default);
    const std::shared_ptr<Lane> writing = executor->makeLane("com.foobar2000.biography.imagefiles", Priority::Utility);   // of files, and their removal
    const CancelToken closed;
    std::atomic<std::uint64_t> limit;
    int newFiles = 0;                                              // since the folder was looked at; on the writing lane

    struct Host {
        std::deque<Download> waiting;
        int underWay = 0;
        MonoTime heldUntil{};
        TimerToken timer;                                          // while it is held, and only then
    };
    std::mutex mutex;                                              // for all below
    BoundedCache<std::string, PictureRef> memory{kMostInMemory, kMostBytesInMemory};
    std::map<std::string, std::vector<Done>> waiting;              // by key: one download is under way or in a queue
    std::map<std::string, Host> hosts;                             // those that have something to do or are held

    State(std::string f, std::uint64_t most, std::shared_ptr<PictureCodec> c, std::shared_ptr<Files> d, std::shared_ptr<Executor> e, std::shared_ptr<Clock> k, std::shared_ptr<Log> l,
          path::Style s, std::weak_ptr<HttpClient> h)
        : folder(std::move(f)), codec(std::move(c)), files(std::move(d)), executor(std::move(e)), clock(std::move(k)), log(std::move(l)), style(s), http(std::move(h)), limit(most) {}

    std::string pathOf(const std::string& key) const { return path::join(folder, key, style); }
    void say(const std::string& what) const { log->line("[Gallery/Cache] " + what); }
    void remember(const std::string& key, const PictureRef& picture) {
        const std::lock_guard l(mutex);
        memory.put(key, picture, static_cast<std::size_t>(picture->size.w * picture->size.h * 4));
    }

    // On the decoding lane: from the disk, else into the host's queue.
    static void begin(const std::shared_ptr<State>& s, Download d) {
        if (s->closed.cancelled()) return;
        const std::string path = s->pathOf(d.key);
        if (const auto file = s->files->read(path)) {
            if (const PictureRef picture = s->codec->open(file.value())) {
                s->say("Disk hit: " + d.name + ", size: " + num::fixed(picture->size.w, 0) + "x" + num::fixed(picture->size.h, 0));
                s->remember(d.key, picture);
                s->markUsed(path);
                s->finish(d.key, picture, PictureOutcome::There);
                return;
            }
            s->say("Disk hit but image init failed: " + d.name);
        }
        const std::string host = d.host;
        { const std::lock_guard l(s->mutex); s->hosts[host].waiting.push_back(std::move(d)); }
        next(s, host);
    }

    // The date of a file says when it was last used.
    void markUsed(const std::string& path) const {
        const WallTime now = clock->wall();
        if (const auto info = files->stat(path); info && now - info.value().modified >= kMarkedAgainAfter) (void)files->setModified(path, now);
    }

    // Sends what the host may have now.
    static void next(const std::shared_ptr<State>& s, const std::string& name) {
        std::vector<Download> now;
        std::map<std::string, Host>::node_type idle;               // ends after the lock
        {
            const std::lock_guard l(s->mutex);
            const auto found = s->hosts.find(name);
            if (found == s->hosts.end() || found->second.timer) return;
            Host& host = found->second;
            for (; host.underWay < kMostPerHost && !host.waiting.empty(); ++host.underWay) {
                now.push_back(std::move(host.waiting.front()));
                host.waiting.pop_front();
            }
            if (host.underWay == 0) idle = s->hosts.extract(found);
        }
        const auto http = s->http.lock();
        if (!http || s->closed.cancelled()) return;
        for (Download& d : now) {
            s->say("Downloading: " + d.name);
            ++d.tries;
            HttpRequest request;
            request.url = d.url;
            request.idleTimeout = kImageDownloadTimeout;
            http->send(std::move(request), s->closed, [weak = std::weak_ptr(s), lane = s->decoding, name, d](Result<HttpResponse> response) {
                lane->post([weak, name, d, response = std::move(response)] { if (const auto state = weak.lock()) answered(state, name, d, response); });
            });
        }
    }

    // On the lane, as the next two.
    static void released(const std::shared_ptr<State>& s, const std::string& name) {
        TimerToken fired;
        {
            const std::lock_guard l(s->mutex);
            if (const auto found = s->hosts.find(name); found != s->hosts.end()) std::swap(fired, found->second.timer);
        }
        next(s, name);
    }

    static void answered(const std::shared_ptr<State>& s, const std::string& name, const Download& d, const Result<HttpResponse>& response) {
        const bool wikimedia = name.ends_with(".wikimedia.org");
        const RetryRule rule{.leastIfBusy = wikimedia ? Millis(kWikimediaBusy) : Millis(0)};
        const Retry later = response && isBusy(response.value()) ? retry(rule, d.tries, response, s->clock->wall()) : Retry();
        TimerToken timer;
        if (later.hold > Millis(0)) {
            s->say(name + " is busy for " + num::fixed(std::chrono::duration<double>(later.hold).count(), 1) + "s");
            timer = s->decoding->after(later.hold, [weak = std::weak_ptr(s), name] { if (const auto state = weak.lock()) released(state, name); });
        }
        {
            const std::lock_guard l(s->mutex);
            Host& host = s->hosts[name];
            --host.underWay;
            if (later.again) host.waiting.push_front(d);
            if (const MonoTime until = s->clock->awake() + later.hold; timer && (!host.timer || until > host.heldUntil)) {
                host.heldUntil = until;
                std::swap(host.timer, timer);
            }
        }
        next(s, name);
        if (!later.again) s->downloaded(d.key, d.name, d.size, response);
    }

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
        finish(key, picture, outcome);
    }

    void finish(const std::string& key, const PictureRef& picture, PictureOutcome outcome) {
        std::vector<Done> all;
        { const std::lock_guard l(mutex); if (auto waited = waiting.extract(key)) all = std::move(waited.mapped()); }
        executor->postMain([all = std::move(all), picture, outcome, closed = closed] {
            for (const Done& done : all) if (!closed.cancelled()) done(picture, outcome);   // one of them may end the cache
        });
    }

    void keep(const std::string& key, const PictureRef& picture) {
        remember(key, picture);
        // By itself, so that a picture is also kept if the cache ends meanwhile.
        writing->post([weak = weak_from_this(), key, picture, path = pathOf(key), codec = codec, files = files, clock = clock, log = log] {
            const Bytes png = codec->png(*picture);
            if (png.empty() || !files->write(path, png, {.modified = clock->wall()})) { log->line("[Gallery/Cache] Failed to write image to disk: " + key); return; }
            if (const auto state = weak.lock(); state && ++state->newFiles >= kNewFilesUntilCheck) state->limitSize();
        });
    }

    // ---- The folder, on the writing lane

    std::vector<FolderEntry> kept() const {
        const auto all = files->list(folder);
        std::vector<FolderEntry> out;
        if (all) for (const FolderEntry& e : all.value()) if (e.info.type == FileInfo::Type::File) out.push_back(e);
        return out;
    }

    void removeOldFiles() const {
        for (const FolderEntry& e : kept()) if (e.name.ends_with(kOldThumbnailEnding)) (void)files->remove(pathOf(e.name));
        (void)files->removeTree(path::join(path::parent(folder, style), "gallery", style));   // the lists of pictures, which are in the database now
    }

    void limitSize() {
        newFiles = 0;
        std::vector<FolderEntry> all = kept();
        std::uint64_t bytes = 0;
        for (const FolderEntry& e : all) bytes += e.info.size;
        if (bytes <= limit) return;
        std::ranges::sort(all, {}, [](const FolderEntry& e) { return e.info.modified; });
        std::size_t removed = 0;
        for (const FolderEntry& e : all) {
            if (bytes <= limit) break;
            if (!files->remove(pathOf(e.name))) continue;
            bytes -= e.info.size;
            ++removed;
        }
        say("Removed " + std::to_string(removed) + " pictures that weren't used for long");
    }

    // f(state) there, if it still exists by then.
    template <class F> void onWriting(F f) {
        writing->post([weak = weak_from_this(), f = std::move(f)] { if (const auto state = weak.lock()) f(*state); });
    }
};

ImageCache::ImageCache(std::string folder, std::uint64_t limit, std::shared_ptr<PictureCodec> codec, std::shared_ptr<HttpClient> http, std::shared_ptr<Files> files,
                       std::shared_ptr<Executor> executor, std::shared_ptr<Clock> clock, std::shared_ptr<Log> log, path::Style style)
    : state_(std::make_shared<State>(std::move(folder), limit, std::move(codec), std::move(files), std::move(executor), std::move(clock), std::move(log), style, http)),
      http_(std::move(http)) {
    (void)state_->files->makeFolder(state_->folder, true);
    state_->onWriting([](State& s) { s.removeOldFiles(); s.limitSize(); });
}

ImageCache::~ImageCache() { state_->closed.cancel(); }

PictureRef ImageCache::find(const std::string& url, PictureSize size) {
    State& s = *state_;
    PictureRef picture;
    { const std::lock_guard l(s.mutex); if (const PictureRef* there = s.memory.get(keyOf(url, size))) picture = *there; }
    if (picture) s.say("Memory hit: " + nameOf(url));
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
    s.decoding->post([weak = std::weak_ptr(state_), d = Download{url, key, nameOf(url), text::lower(parts->host), size}] {
        if (const auto state = weak.lock()) State::begin(state, d);
    });
}

void ImageCache::loadAhead(std::span<const std::string> urls, PictureSize size) {
    for (const std::string& url : urls) load(url, size, [](const PictureRef&, PictureOutcome) {});
}

void ImageCache::setLimit(std::uint64_t bytes) {
    if (state_->limit.exchange(bytes) != bytes) state_->onWriting([](State& s) { s.limitSize(); });
}

void ImageCache::clear() {
    { const std::lock_guard l(state_->mutex); state_->memory.clear(); }
    state_->onWriting([](State& s) { for (const FolderEntry& e : s.kept()) (void)s.files->remove(s.pathOf(e.name)); });
}

std::uint64_t ImageCache::bytesOnDisk() {
    std::uint64_t bytes = 0;
    state_->writing->runAndWait([&] { for (const FolderEntry& e : state_->kept()) bytes += e.info.size; });
    return bytes;
}
JL_COMPONENT_END
