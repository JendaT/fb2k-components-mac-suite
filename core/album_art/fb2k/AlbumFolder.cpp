#include "album_art/fb2k/AlbumFolder.h"
#include "album_art/fb2k/TrackInfoReader.h"

#include <algorithm>

JL_COMPONENT_BEGIN(album_art)

namespace {

constexpr std::uint32_t kMostTracksInAFile = 1000;

// foobar2000's locations of the audio files, by name. Nothing: there is no folder, or it can't be read.
std::optional<std::vector<std::string>> audioFiles(const metadb_handle_ptr& track, Files& files, abort_callback& abort) {
    const std::optional<TrackInfo> info = trackInfoOf(track);
    if (!info || !info->folder) return std::nullopt;
    std::vector<std::string> found;
    const Status visited = files.visit(*info->folder, [&](const std::string& name, FileInfo::Type type) {
        if (type != FileInfo::Type::File && type != FileInfo::Type::Link) return true;
        if (name.starts_with("._")) return true;                     // AppleDouble: what macOS keeps beside a file where the disk has no place for it
        pfc::string8 location;
        filesystem::g_get_canonical_path(siblingOf(info->location, name).c_str(), location);
        if (input_entry::g_is_supported_path(location.c_str())) found.emplace_back(location.c_str());
        return !abort.is_aborting();
    });
    abort.check();
    if (!visited) return std::nullopt;
    std::ranges::sort(found);
    return found;
}

metadb_info_container::ptr knownInfo(const std::string& location, std::uint32_t subsong) {
    metadb_info_container::ptr info;
    const metadb_handle_ptr handle = metadb::get()->handle_create(location.c_str(), subsong);
    return handle->get_info_ref(info) ? info : metadb_info_container::ptr();
}

// The file's subsongs, which begin at 0 or at 1 and have no gaps. foobar2000 learns of all of them at once.
std::vector<std::uint32_t> knownSubsongs(const std::string& location) {
    std::vector<std::uint32_t> known;
    for (std::uint32_t n = 0; n < kMostTracksInAFile; ++n) {
        if (knownInfo(location, n).is_valid()) known.push_back(n);
        else if (n > 0) break;
    }
    return known;
}

FileFact factOf(const file_info& info, const std::string& location, std::uint32_t tracks) {
    return fileFact([&](const char* field) { return info.meta_get(field, 0); }, location, info.get_length(), tracks);
}

FileFact readFile(const std::string& location, abort_callback& abort) {
    if (const auto known = knownSubsongs(location); !known.empty()) {
        if (const auto info = knownInfo(location, known.front()); info.is_valid()) return factOf(info->info(), location, static_cast<std::uint32_t>(known.size()));
    }
    try {
        service_ptr_t<input_info_reader> reader;
        input_entry::g_open_for_info_read(reader, nullptr, location.c_str(), abort);
        const std::uint32_t tracks = reader->get_subsong_count();
        if (tracks > 0) {
            file_info_impl info;
            reader->get_info(reader->get_subsong(0), info, abort);
            return factOf(info, location, tracks);
        }
    } catch (const foobar2000_io::exception_aborted&) {
        throw;
    } catch (...) {
    }
    FileFact unreadable;
    unreadable.location = location;
    return unreadable;
}

}  // namespace

FolderFacts readFolder(const metadb_handle_ptr& track, Files& files, abort_callback& abort) {
    FolderFacts facts;
    metadb_info_container::ptr own;
    const char* const embedded = track->get_info_ref(own) && own.is_valid() ? own->info().info_get("cue_embedded") : nullptr;
    facts.fromCueSheet = isCueSheet(track->get_path()) || (embedded && pfc::stricmp_ascii(embedded, "yes") == 0);
    std::optional<std::vector<std::string>> all = audioFiles(track, files, abort);
    if (!all) return facts;
    facts.listed = true;
    std::erase_if(*all, isCueSheet);
    facts.tooMany = all->size() > FolderFacts::kMost;
    if (facts.tooMany) return facts;
    for (const std::string& location : *all) {
        abort.check();
        facts.files.push_back(readFile(location, abort));
    }
    return facts;
}

std::vector<HostTrack> knownTracks(const metadb_handle_ptr& track, Files& files, abort_callback& abort) {
    std::vector<HostTrack> tracks;
    for (const std::string& location : audioFiles(track, files, abort).value_or(std::vector<std::string>{})) {
        abort.check();
        for (const std::uint32_t subsong : knownSubsongs(location)) tracks.push_back({location, subsong});
    }
    return tracks;
}

JL_COMPONENT_END
