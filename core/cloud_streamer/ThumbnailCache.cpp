#include "cloud_streamer/ThumbnailCache.h"
#include "cloud_streamer/TextRules.h"
#include "common/Codec.h"
#include "common/Url.h"
#include <algorithm>

JL_COMPONENT_BEGIN(cloud_streamer)

namespace {

constexpr auto kMaxAge = std::chrono::days(ThumbnailCache::kMaxAgeDays);

// The client's messages begin with the address.
std::string reasonOf(const Error& error, const std::string& url) {
    const std::string prefix = url + ": ";
    if (error.message.starts_with(prefix)) return error.message.substr(prefix.size());
    return error.kind == ErrorKind::Timeout ? "The request timed out." : error.message;
}

} // anonymous namespace

ThumbnailCache::ThumbnailCache(std::shared_ptr<Files> files, std::shared_ptr<HttpClient> http,
                               std::shared_ptr<Executor> executor, std::shared_ptr<Clock> clock,
                               std::shared_ptr<Log> log, std::string folder,
                               path::Style style)
    : m_files(std::move(files))
    , m_http(std::move(http))
    , m_executor(std::move(executor))
    , m_clock(std::move(clock))
    , m_log(std::move(log))
    , m_folder(std::move(folder))
    , m_style(style)
    , m_lane(m_executor->makeLane(kLaneName, Priority::Default)) {
}

ThumbnailCache::~ThumbnailCache() {
    m_cancel.cancel();
}

HttpClientOptions ThumbnailCache::httpOptions() {
    return {.userAgent = {}, .cookies = true, .diskCache = true};
}

void ThumbnailCache::initialize() {
    if (m_initialized) return;
    folder();
    m_initialized = true;
    m_log->line("ThumbnailCache initialized");
}

void ThumbnailCache::shutdown() {
    if (m_shutdown.exchange(true)) return;
    m_cancel.cancel();
    m_lane->runAndWait([this] { m_pending.clear(); });
    m_log->line("ThumbnailCache shutdown complete");
}

std::string ThumbnailCache::folder() {
    m_files->makeFolder(m_folder, true);
    return m_folder;
}

std::string ThumbnailCache::fileNameFor(const std::string& thumbnailURL) {
    const std::string url = textOf(thumbnailURL).value_or("");
    const Sha256 hash = sha256(ByteView(reinterpret_cast<const uint8_t*>(url.data()), url.size()));

    // Extract extension from URL if present
    std::string extension = "jpg";  // Default
    const std::string lowercase = text::lower(url);
    for (const char* known : {"png", "webp", "gif"}) {
        if (!text::find(lowercase, std::string(".") + known, 0)) continue;
        extension = known;
        break;
    }
    return hexLower(hash) + "." + extension;
}

std::string ThumbnailCache::pathFor(const std::string& thumbnailURL) {
    return path::join(folder(), fileNameFor(thumbnailURL), m_style);
}

std::optional<std::string> ThumbnailCache::getCachedPath(const std::string& thumbnailURL) {
    if (m_shutdown || !m_initialized || thumbnailURL.empty()) return std::nullopt;

    const std::string file = pathFor(thumbnailURL);
    const auto info = m_files->stat(file);
    if (!info) return std::nullopt;
    if (m_clock->wall() - info.value().modified < kMaxAge) return file;

    m_files->remove(file);
    return std::nullopt;
}

bool ThumbnailCache::refuse(const std::string& thumbnailURL, const ThumbnailCallback& callback) const {
    if (!m_shutdown && m_initialized && !thumbnailURL.empty()) return false;
    ThumbnailResult result;
    result.errorMessage = "Cache not initialized or invalid URL";
    callback(result);
    return true;
}

void ThumbnailCache::fetch(const std::string& thumbnailURL, ThumbnailCallback callback) {
    if (refuse(thumbnailURL, callback)) return;

    if (const auto cachedPath = getCachedPath(thumbnailURL)) {
        ThumbnailResult result;
        result.success = true;
        result.filePath = *cachedPath;
        callback(result);
        return;
    }
    download(thumbnailURL, {std::move(callback), false});
}

void ThumbnailCache::fetchData(const std::string& thumbnailURL, ThumbnailCallback callback) {
    if (refuse(thumbnailURL, callback)) return;

    if (const auto cachedPath = getCachedPath(thumbnailURL)) {
        if (auto data = m_files->read(*cachedPath)) {
            ThumbnailResult result;
            result.success = true;
            result.filePath = *cachedPath;
            result.imageData = std::make_shared<const Bytes>(std::move(data.value()));
            callback(result);
            return;
        }
    }
    download(thumbnailURL, {std::move(callback), true});
}

void ThumbnailCache::download(const std::string& thumbnailURL, Waiting waiting) {
    m_lane->post([self = shared_from_this(), thumbnailURL, waiting = std::move(waiting)] {
        if (!self->m_shutdown) self->start(thumbnailURL, waiting);
    });
}

// One download for all who want the same address.
void ThumbnailCache::start(const std::string& thumbnailURL, Waiting waiting) {
    std::vector<Waiting>& pending = m_pending[thumbnailURL];
    pending.push_back(std::move(waiting));
    if (pending.size() > 1) return;

    const auto address = textOf(thumbnailURL);
    auto url = address ? url::cleanLikeNSURL(*address) : std::nullopt;
    if (!url) {
        ThumbnailResult result;
        result.errorMessage = "Invalid URL";
        finish(thumbnailURL, result);
        return;
    }

    HttpRequest request;
    request.url = std::move(*url);
    request.idleTimeout = std::chrono::seconds(30);
    request.totalTimeout = std::chrono::seconds(60);
    m_http->send(std::move(request), m_cancel, [weak = weak_from_this(), thumbnailURL](Result<HttpResponse> answer) {
        const auto self = weak.lock();
        if (!self) return;
        self->m_lane->post([self, thumbnailURL, answer = std::move(answer)] {
            if (!self->m_shutdown) self->finish(thumbnailURL, self->keep(thumbnailURL, answer));
        });
    });
}

ThumbnailResult ThumbnailCache::keep(const std::string& thumbnailURL, Result<HttpResponse> answer) {
    ThumbnailResult result;
    if (!answer) {
        result.errorMessage = reasonOf(answer.error(), url::cleanLikeNSURL(thumbnailURL).value_or(thumbnailURL));
        return result;
    }

    HttpResponse& response = answer.value();
    const std::string contentType(header(response.headers, "Content-Type"));
    if (response.status != 200) {
        // An error may come with a picture too: YouTube's 404 does.
        result.errorMessage = "The server answered " + std::to_string(response.status);
    } else if (!contentType.empty() && contentType.find("image") == std::string::npos) {
        result.errorMessage = "Response is not an image";
    } else if (const std::string file = pathFor(thumbnailURL); m_files->write(file, response.body)) {
        result.success = true;
        result.filePath = file;
        result.imageData = std::make_shared<const Bytes>(std::move(response.body));
        result.mimeType = contentType;
        m_log->line("Thumbnail cached: " + thumbnailURL);
    } else {
        result.errorMessage = "Failed to write cache file";
    }
    return result;
}

void ThumbnailCache::finish(const std::string& thumbnailURL, const ThumbnailResult& result) {
    auto pending = m_pending.extract(thumbnailURL);
    if (pending.empty()) return;
    for (Waiting& waiting : pending.mapped()) {
        ThumbnailResult own = result;
        if (!waiting.wantsData) own.imageData = nullptr;
        m_executor->postMain([callback = std::move(waiting.callback), own = std::move(own)] { callback(own); });
    }
}

void ThumbnailCache::remove(const std::string& thumbnailURL) {
    if (m_shutdown || thumbnailURL.empty()) return;
    m_files->remove(pathFor(thumbnailURL));
}

std::vector<FolderEntry> ThumbnailCache::entries() {
    auto list = m_files->list(folder());
    return list ? std::move(list.value()) : std::vector<FolderEntry>{};
}

void ThumbnailCache::clear() {
    if (m_shutdown) return;

    m_lane->post([self = shared_from_this()] {
        for (const FolderEntry& entry : self->entries()) self->m_files->removeTree(path::join(self->m_folder, entry.name, self->m_style));
    });

    m_log->line("ThumbnailCache cleared");
}

void ThumbnailCache::prune() {
    if (m_shutdown || !m_initialized) return;

    m_lane->post([self = shared_from_this()] {
        std::vector<FolderEntry> files = self->entries();
        if (files.empty()) return;
        const auto remove = [&](const FolderEntry& entry) { self->m_files->removeTree(path::join(self->m_folder, entry.name, self->m_style)); };

        // Remove files older than max age
        const WallTime cutoff = self->m_clock->wall() - kMaxAge;
        uint64_t totalSize = 0;
        std::erase_if(files, [&](const FolderEntry& entry) {
            if (entry.info.modified < cutoff) {
                remove(entry);
                return true;
            }
            totalSize += entry.info.size;
            return false;
        });

        // If still over size limit, remove oldest files
        if (totalSize > kMaxCacheSize) {
            std::stable_sort(files.begin(), files.end(),
                             [](const FolderEntry& a, const FolderEntry& b) { return a.info.modified < b.info.modified; });
            for (const FolderEntry& entry : files) {
                if (totalSize <= kMaxCacheSize / 5 * 4) break;  // Leave 20% headroom
                remove(entry);
                totalSize -= entry.info.size;
            }
        }

        self->m_log->line("ThumbnailCache pruned, size: " + std::to_string(totalSize / 1024 / 1024) + " MB");
    });
}

size_t ThumbnailCache::entryCount() {
    return m_shutdown ? 0 : entries().size();
}

uint64_t ThumbnailCache::diskUsage() {
    if (m_shutdown) return 0;
    uint64_t totalSize = 0;
    for (const FolderEntry& entry : entries()) totalSize += entry.info.size;
    return totalSize;
}

JL_COMPONENT_END
