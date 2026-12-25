//
//  TidalAlbumArtExtractor.cpp
//
//  Covers of tidal:// URLs, so that playlists show them instead of a note
//

#include "tidal/URLUtils.h"
#include "tidal/fb2k/TidalConfig.h"
#include "tidal/fb2k/TidalHost.h"

JL_COMPONENT_BEGIN(tidal)
namespace {

class TidalCover : public album_art_extractor_instance {
public:
    explicit TidalCover(album_art_data_ptr front) : m_front(std::move(front)) {}

    album_art_data_ptr query(const GUID &what, abort_callback &abort) override {
        abort.check();
        if (what != album_art_ids::cover_front) throw exception_album_art_not_found();
        return m_front;
    }

private:
    const album_art_data_ptr m_front;
};

class TidalAlbumArtExtractor : public album_art_extractor_v2 {
public:
    bool is_our_path(const char *path, const char *) override {
        if (!path || !*path || !isTidalUrl(path)) return false;
        logDebug(std::string("AlbumArtExtractor::is_our_path: YES for ") + path);
        return true;
    }

    album_art_extractor_instance_ptr open(file_ptr, const char *path, abort_callback &abort) override {
        logDebug(std::string("AlbumArtExtractor::open: ") + (path ? path : "(null)"));
        const auto parsed = parseUrl(path ? path : "");
        if (!parsed || parsed->type != ContentType::Track) {
            logDebug("AlbumArtExtractor::open: not a track URL, skipping");
            throw exception_album_art_not_found();
        }
        logDebug("AlbumArtExtractor::open: creating instance for track " + parsed->id);
        const CoverStore::Answer cover = component().covers.coverOfTrack(parsed->id, [&abort] { return abort.is_aborting(); });
        if (cover.wasAborted) throw exception_aborted();
        if (!cover.image) throw exception_album_art_not_found();
        return new service_impl_t<TidalCover>(album_art_data_impl::g_create(cover.image->data(), cover.image->size()));
    }

    GUID get_guid() override { return kTidalInputGuid; }
};

FB2K_SERVICE_FACTORY(TidalAlbumArtExtractor);

}
JL_COMPONENT_END
