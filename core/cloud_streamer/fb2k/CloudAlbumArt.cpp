#include "cloud_streamer/fb2k/CloudAlbumArt.h"
#include "cloud_streamer/Arrival.h"
#include "cloud_streamer/URLUtils.h"
#include "cloud_streamer/fb2k/CloudHost.h"

JL_COMPONENT_BEGIN(cloud_streamer)

// CloudAlbumArtInstance implementation

CloudAlbumArtInstance::CloudAlbumArtInstance(const std::string& internalURL)
    : m_internalURL(internalURL)
    , m_metadataLoaded(false) {
}

CloudAlbumArtInstance::~CloudAlbumArtInstance() {
}

void CloudAlbumArtInstance::loadMetadata(abort_callback& p_abort) {
    if (m_metadataLoaded) return;

    // Try metadata cache first
    auto cached = cloud().metadata->get(m_internalURL);
    if (cached.has_value() && !cached->thumbnailURL.empty()) {
        m_thumbnailURL = cached->thumbnailURL;
        m_metadataLoaded = true;
        console::info(("[Cloud Streamer] AlbumArt: cache hit for " + m_internalURL +
                       ", thumbnailURL=" + m_thumbnailURL).c_str());
        return;
    }

    console::info(("[Cloud Streamer] AlbumArt: cache miss for " + m_internalURL +
                   " (cached=" + (cached.has_value() ? "yes/no-thumb" : "no") +
                   "), resolving via yt-dlp...").c_str());

    // Need to resolve to get metadata
    auto result = cloud().resolver.resolveAbortable(m_internalURL, false,
                                                    [&p_abort] { return p_abort.is_aborting(); });

    if (p_abort.is_aborting()) {
        throw exception_aborted();
    }

    if (result.success && result.trackInfo.has_value()) {
        m_thumbnailURL = result.trackInfo->thumbnailURL;
        console::info(("[Cloud Streamer] AlbumArt: resolved thumbnailURL=" +
                       (m_thumbnailURL.empty() ? std::string("<empty>") : m_thumbnailURL)).c_str());
    } else {
        console::warning(("[Cloud Streamer] AlbumArt: resolve failed for " + m_internalURL).c_str());
    }

    m_metadataLoaded = true;
}

album_art_data_ptr CloudAlbumArtInstance::query(const GUID& p_what, abort_callback& p_abort) {
    console::info(("[Cloud Streamer] AlbumArt: query() called for " + m_internalURL).c_str());

    // Only support front cover
    if (p_what != album_art_ids::cover_front) {
        console::info("[Cloud Streamer] AlbumArt: not cover_front, skipping");
        throw exception_album_art_not_found();
    }

    // Load metadata if needed
    loadMetadata(p_abort);

    if (m_thumbnailURL.empty()) {
        console::warning(("[Cloud Streamer] AlbumArt: no thumbnail URL for " + m_internalURL).c_str());
        throw exception_album_art_not_found();
    }

    // Check if thumbnail is already cached
    auto cachedPath = cloud().thumbnails->getCachedPath(m_thumbnailURL);
    std::string filePath;

    if (cachedPath.has_value()) {
        filePath = *cachedPath;
        console::info(("[Cloud Streamer] AlbumArt: disk cache hit: " + filePath).c_str());
    } else {
        console::info(("[Cloud Streamer] AlbumArt: disk cache miss, fetching " + m_thumbnailURL).c_str());

        const auto arrival = std::make_shared<Arrival<ThumbnailResult>>();
        cloud().thumbnails->fetch(m_thumbnailURL, [arrival](const ThumbnailResult& result) { arrival->bring(result); });
        while (!arrival->wait(Millis(100))) {
            if (p_abort.is_aborting()) {
                throw exception_aborted();
            }
        }

        const ThumbnailResult result = arrival->take();
        if (!result.success || result.filePath.empty()) {
            console::warning(("[Cloud Streamer] AlbumArt: fetch failed: " +
                              (result.errorMessage.empty() ? std::string("<no error>") : result.errorMessage)).c_str());
            throw exception_album_art_not_found();
        }
        filePath = result.filePath;
    }

    const auto image = cloud().files->read(filePath);
    if (!image || image.value().empty()) {
        console::warning(("[Cloud Streamer] AlbumArt: empty file at " + filePath).c_str());
        throw exception_album_art_not_found();
    }

    console::info(("[Cloud Streamer] AlbumArt: returning " +
                   std::to_string(image.value().size()) + " bytes").c_str());

    // Create album_art_data using static factory method
    return album_art_data_impl::g_create(image.value().data(), image.value().size());
}

// CloudAlbumArtExtractor implementation

bool CloudAlbumArtExtractor::is_our_path(const char* p_path, const char*) {
    if (!p_path) return false;

    std::string path(p_path);
    return URLUtils::isInternalScheme(path);
}

album_art_extractor_instance_ptr CloudAlbumArtExtractor::open(file_ptr,
                                                               const char* p_path,
                                                               abort_callback&) {
    if (!p_path) {
        throw exception_io_not_found();
    }

    std::string path(p_path);
    if (!URLUtils::isInternalScheme(path)) {
        throw exception_io_unsupported_format();
    }

    return new service_impl_t<CloudAlbumArtInstance>(path);
}

GUID CloudAlbumArtExtractor::get_guid() {
    return kCloudInputGuid;
}

// Service factory registration
namespace {
    FB2K_SERVICE_FACTORY(CloudAlbumArtExtractor);
}

JL_COMPONENT_END
