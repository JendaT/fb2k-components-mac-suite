#include "biography/GalleryCache.h"
#include "biography/CacheKeys.h"
#include "common/Json.h"
JL_COMPONENT_BEGIN(biography)
namespace {
constexpr std::chrono::hours kKept{24};

std::optional<ArtistGallery> readJson(ByteView file) {
    const auto json = parseJson({reinterpret_cast<const char*>(file.data()), file.size()});
    if (!json) return std::nullopt;
    const auto text = [](const Json& in, std::string_view key) {
        const Json* value = in.find(key);
        return value && value->asString() ? std::optional(*value->asString()) : std::nullopt;
    };
    const auto number = [](const Json& in, std::string_view key) { const Json* value = in.find(key); return value ? value->asDouble().value_or(0) : 0; };
    const auto artist = text(json.value(), "artistName");
    const Json* images = json.value().find("images");
    if (!artist || !images || !images->asArray()) return std::nullopt;

    ArtistGallery out{.artistName = *artist, .mbid = text(json.value(), "mbid"), .images = {}, .fetchedAt = fromUnixSeconds(number(json.value(), "fetchedAt"))};
    std::vector<ArtistImage> found;
    for (const Json& image : *images->asArray()) {
        const auto url = text(image, "url");
        if (!url) return std::nullopt;
        found.push_back({.url = *url, .thumbnailUrl = text(image, "thumbnailURL"), .type = static_cast<ArtistImageType>(image.intOr("imageType", 0)),
                         .source = static_cast<BiographySource>(image.intOr("source", 0)), .likes = image.intOr("likes", 0),
                         .originalSize = {number(image, "originalWidth"), number(image, "originalHeight")}});
    }
    addImages(out.images, found);
    return out;
}

Bytes writeGalleryJson(const ArtistGallery& gallery) {
    Json images = Json::array();
    for (const ArtistImage& image : gallery.images) {
        Json one = Json::object();
        one.set("url", Json::string(image.url));
        if (image.thumbnailUrl) one.set("thumbnailURL", Json::string(*image.thumbnailUrl));
        one.set("imageType", Json::integer(static_cast<std::int64_t>(image.type)));
        one.set("source", Json::integer(static_cast<std::int64_t>(image.source)));
        one.set("likes", Json::integer(image.likes));
        one.set("originalWidth", Json::number(image.originalSize.w));
        one.set("originalHeight", Json::number(image.originalSize.h));
        images.push(std::move(one));
    }
    Json out = Json::object();
    out.set("artistName", Json::string(gallery.artistName));
    if (gallery.mbid) out.set("mbid", Json::string(*gallery.mbid));
    out.set("fetchedAt", Json::number(unixSeconds(gallery.fetchedAt)));
    out.set("images", std::move(images));
    const std::string text = writeJson(out);
    return Bytes(text.begin(), text.end());
}
}

GalleryFormat galleryJson() { return {readJson, writeGalleryJson}; }

GalleryCache::GalleryCache(std::string folder, GalleryFormat format, std::shared_ptr<Files> files, std::shared_ptr<Executor> executor,
                           std::shared_ptr<Clock> clock, std::shared_ptr<Log> log, path::Style style)
    : folder_(std::move(folder)), format_(std::move(format)), files_(std::move(files)), executor_(std::move(executor)), clock_(std::move(clock)),
      log_(std::move(log)), style_(style) {
    (void)files_->makeFolder(folder_, true);
}

std::string GalleryCache::pathOf(const std::string& artist) const { return path::join(folder_, galleryFileName(artist), style_); }

std::optional<ArtistGallery> GalleryCache::find(const std::string& artist) {
    const std::string path = pathOf(artist);
    const auto info = files_->stat(path);
    if (!info || clock_->wall() - info.value().modified > kKept) return std::nullopt;
    const auto file = files_->read(path);
    if (!file) return std::nullopt;
    auto gallery = format_.read(file.value());
    if (gallery) log_->line("[Gallery/Cache] Gallery cache hit: " + artist);
    return gallery;
}

void GalleryCache::keep(ArtistGallery gallery) {
    executor_->post(Priority::Utility, [path = pathOf(gallery.artistName), gallery = std::move(gallery), write = format_.write, files = files_, log = log_] {
        const auto done = files->write(path, write(gallery));
        log->line(done ? "[Gallery/Cache] Gallery cached: " + gallery.artistName : "[Gallery/Cache] Gallery cache write failed: " + done.error().message);
    });
}
JL_COMPONENT_END
