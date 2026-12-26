#include "album_art/fb2k/HostCover.h"
#include "album_art/FolderFacts.h"
#include "album_art/fb2k/ArtFetch.h"
#include "album_art/fb2k/ArtworkGuid.h"

JL_COMPONENT_BEGIN(album_art)

namespace {

constexpr double kAskAgain = 0.5;                                  // seconds

std::string nativePath(const char* location) {
    pfc::string8 native;
    return filesystem::g_get_native_path(location, native) ? native.c_str() : location;
}

// Any error but an abort counts as no: a drive that has gone may answer in many ways.
template <class F> bool succeeds(F f) {
    try {
        return f();
    } catch (const foobar2000_io::exception_aborted&) {
        throw;
    } catch (...) {
        return false;
    }
}

}  // namespace

HostCover askHost(const metadb_handle_ptr& track, ArtworkType type, abort_callback& abort) {
    using Answer = HostCover::Answer;
    const GUID id = artworkGuid(type);
    album_art_extractor_instance_v2::ptr extractor;
    try {
        extractor = openArt(track, static_cast<int>(type), static_cast<int>(type) + 1, abort);
        if (!extractor.is_valid()) return {Answer::Failed, {}};
        album_art_data_ptr data;
        abort.check();
        if (!extractor->query(id, data, abort) || !data.is_valid() || data->size() == 0) return {Answer::None, {}};
    } catch (const foobar2000_io::exception_aborted&) {
        throw;
    } catch (const exception_album_art_not_found&) {
        return {Answer::None, {}};
    } catch (const exception_album_art_unsupported_entry&) {
        return {Answer::None, {}};
    } catch (const exception_album_art_unsupported_format&) {
        return {Answer::None, {}};
    } catch (...) {
        return {Answer::Failed, {}};
    }
    HostCover cover{Answer::Picture, {}};
    const bool told = succeeds([&] {
        const album_art_path_list::ptr paths = extractor->query_paths(id, abort);
        if (paths.is_valid()) for (t_size i = 0; i < paths->get_count(); ++i) cover.paths.push_back(nativePath(paths->get_path(i)));
        return true;
    });
    return told ? cover : HostCover{};
}

CoverState coverState(const metadb_handle_ptr& track, abort_callback& abort) {
    HostCover cover = askHost(track, ArtworkType::Front, abort);
    if (cover.answer == HostCover::Answer::None) {
        abort.sleep(kAskAgain);
        cover = askHost(track, ArtworkType::Front, abort);
    }
    return coverStateOf(cover, nativePath(track->get_path()), [&] {
        return !onADisk(track->get_path()) || succeeds([&] { return filesystem::g_exists(track->get_path(), abort); });
    });
}

bool driveThere(const metadb_handle_ptr& track, abort_callback& abort) {
    try {
        const char* const location = track->get_path();
        if (!onADisk(location) || succeeds([&] { return filesystem::g_exists(location, abort); })) return true;
        const std::string folder = siblingOf(location, "");
        return succeeds([&] { return filesystem::get(folder.c_str())->directory_exists(folder.c_str(), abort); });
    } catch (...) {
        return true;
    }
}

JL_COMPONENT_END
