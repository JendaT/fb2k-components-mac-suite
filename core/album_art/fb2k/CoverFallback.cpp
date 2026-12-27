#include "album_art/fb2k/CoverFallback.h"
#include "album_art/fb2k/HostCovers.h"

#include <SDK/album_art_helpers.h>

JL_COMPONENT_BEGIN(album_art)

namespace {

// Holds no track: whoever asked may let go of it at any time, also at the quit.
class Extractor : public album_art_extractor_instance_v2 {
public:
    explicit Extractor(ShownCover cover) : cover_(std::move(cover)) {}
    album_art_data_ptr query(const GUID& type, abort_callback& abort) override {
        abort.check();
        const std::optional<Bytes> picture = type == album_art_ids::cover_front ? readShownCover(cover_) : std::nullopt;
        if (!picture) throw exception_album_art_not_found();
        return album_art_data_impl::g_create(picture->data(), picture->size());
    }
    // An empty list: foobar2000 drops the picture if this throws.
    album_art_path_list::ptr query_paths(const GUID&, abort_callback&) override { return new service_impl_t<album_art_path_list_dummy>(); }
private:
    const ShownCover cover_;
};

class album_art_cover_fallback : public album_art_fallback {
public:
    album_art_extractor_instance_v2::ptr open(metadb_handle_list_cref tracks, const pfc::list_base_const_t<GUID>& types, abort_callback& abort) override {
        abort.check();
        return openShownCover(tracks, types);
    }
};
FB2K_SERVICE_FACTORY(album_art_cover_fallback);

}  // namespace

album_art_extractor_instance_v2::ptr openShownCover(metadb_handle_list_cref tracks, const pfc::list_base_const_t<GUID>& types) {
    bool front = false;
    for (t_size i = 0; i < types.get_count(); ++i) front = front || types[i] == album_art_ids::cover_front;
    std::optional<ShownCover> cover = front && tracks.get_count() > 0 ? shownCoverOf(tracks[0]) : std::nullopt;
    if (!cover) throw exception_album_art_not_found();
    return new service_impl_t<Extractor>(std::move(*cover));
}

JL_COMPONENT_END
