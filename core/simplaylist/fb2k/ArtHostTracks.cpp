//
//  ArtHostTracks.cpp
//  foo_simplaylist_mac
//
//  See ArtHostTracks.h.
//

#include "ArtHostTracks.h"

#include "simplaylist/ArtPathPolicy.h"

#include <utility>

JL_COMPONENT_BEGIN(simplaylist)
namespace art {

namespace {

class HostTrack final : public ArtTrack {
public:
    HostTrack(metadb_handle_ptr handle, const QuitGate &gate) : m_handle(std::move(handle)), m_gate(gate) {}

    std::optional<std::string> path() override {
        const char *path = m_handle.is_valid() ? m_handle->get_path() : nullptr;
        return path ? std::optional<std::string>(path) : std::nullopt;
    }

    Tags tags() override {
        Tags tags;
        try {
            throwIfShuttingDown();
            metadb_info_container::ptr container;
            if (m_handle.is_valid() && m_handle->get_info_ref(container) && container.is_valid()) {
                const file_info &info = container->info();
                if (const char *album = info.meta_get("ALBUM", 0)) tags.album = album;
                if (const char *artist = info.meta_get("ARTIST", 0)) tags.artist = artist;
            }
        } catch (...) {
        }
        return tags;
    }

    // album_art_manager_v2, which handles all fb2k path schemes natively, including mac-volume://UUID
    // for external volumes, and searches both embedded art and companion files (cover.jpg etc.).
    //
    // Bleed-through guard: the manager can fall back to library-wide stubs that return art from
    // unrelated tracks. We prevent this by checking that query_paths() reports a source in the same
    // directory as the track. Embedded art (no external path) is always accepted.
    //
    // Which exception came back is the answer. Plain exception_io_not_found isn't one of the album art
    // exceptions.
    ArtHostAnswer askManager() override {
        try {
            if (!m_handle.is_valid() || m_gate.isShuttingDown()) return {ArtAnswer::Failed, nullptr};
            const char *trackPath = m_handle->get_path();
            if (!trackPath) return {ArtAnswer::Failed, nullptr};
            throwIfShuttingDown();
            m_abort.check();
            auto manager = album_art_manager_v2::get();
            metadb_handle_list tracks;
            tracks.add_item(m_handle);
            pfc::list_t<GUID> ids;
            ids.add_item(album_art_ids::cover_front);

            throwIfShuttingDown();
            album_art_extractor_instance_v2::ptr instance = manager->open(tracks, ids, m_abort);
            if (!comesFromBeside(instance, trackPath)) return {ArtAnswer::NotFound, nullptr};

            throwIfShuttingDown();
            album_art_data::ptr data = instance->query(album_art_ids::cover_front, m_abort);
            if (!data.is_valid() || data->size() == 0) return {ArtAnswer::NotFound, nullptr};
            const auto *bytes = static_cast<const uint8_t *>(data->data());
            return {ArtAnswer::Image, std::make_shared<const Bytes>(bytes, bytes + data->size())};
        } catch (const foobar2000_io::exception_aborted &) {
            return {ArtAnswer::Aborted, nullptr};
        } catch (const exception_album_art_not_found &) {
            return {ArtAnswer::NotFound, nullptr};
        } catch (const exception_album_art_unsupported_entry &) {
            return {ArtAnswer::NotFound, nullptr};
        } catch (const exception_album_art_unsupported_format &) {
            return {ArtAnswer::NotFound, nullptr};
        } catch (...) {
            return {ArtAnswer::Failed, nullptr};
        }
    }

    // A throw means no, as a volume that's away may answer in any number of ways. The one exception is no
    // filesystem for the scheme at all, as with tidal:// or mixcloud://: there's no volume there to come
    // back, so the answer stands.
    bool isReachable() override {
        try {
            return foobar2000_io::filesystem::g_exists(m_handle->get_path(), m_abort);
        } catch (const foobar2000_io::exception_io_no_handler_for_path &) {
            return true;
        } catch (...) {
            return false;
        }
    }

    bool isAborting() const override { return m_abort.is_aborting(); }
    void abort() override {
        try {
            m_abort.abort();
        } catch (...) {
        }
    }

private:
    // The manager calls' catches already take the same way out for this as for an abort.
    void throwIfShuttingDown() const {
        if (m_gate.isShuttingDown()) throw foobar2000_io::exception_aborted();
    }

    bool comesFromBeside(const album_art_extractor_instance_v2::ptr &instance, const char *trackPath) {
        try {
            throwIfShuttingDown();
            album_art_path_list::ptr paths = instance->query_paths(album_art_ids::cover_front, m_abort);
            if (!paths.is_valid() || paths->get_count() == 0) return true;
            for (size_t i = 0; i < paths->get_count(); i++) {
                if (isInsideDirectory(paths->get_path(i), trackPath)) return true;
            }
            return false;
        } catch (const foobar2000_io::exception_aborted &) {
            throw;
        } catch (...) {
            return true;  // query_paths unavailable: be permissive
        }
    }

    const metadb_handle_ptr m_handle;
    const QuitGate &m_gate;
    abort_callback_impl m_abort;
};

class HostJob final : public ArtJob {
public:
    HostJob(metadb_handle_ptr handle, const QuitGate &gate) : m_handle(std::move(handle)), m_gate(gate) {}
    std::unique_ptr<ArtTrack> track() const override { return std::make_unique<HostTrack>(m_handle, m_gate); }

private:
    const metadb_handle_ptr m_handle;
    const QuitGate &m_gate;
};

class HostChange final : public ArtChange {
public:
    HostChange(metadb_handle_list_cref tracks, const QuitGate &gate) : m_tracks(tracks), m_gate(gate) {}
    size_t count() const override { return m_tracks.get_count(); }
    std::optional<std::string> cover(size_t i) const override {
        const metadb_handle_ptr &track = m_tracks[i];
        const char *path = track->get_path();
        return path ? std::optional<std::string>(artStoreKey(path, static_cast<uint32_t>(track->get_subsong_index()))) : std::nullopt;
    }
    std::unique_ptr<ArtTrack> track(size_t i) const override { return std::make_unique<HostTrack>(m_tracks[i], m_gate); }

private:
    const metadb_handle_list m_tracks;
    const QuitGate &m_gate;
};

}  // namespace

std::shared_ptr<const ArtJob> makeArtJob(const metadb_handle_ptr &track, const QuitGate &gate) {
    return std::make_shared<HostJob>(track, gate);
}

std::unique_ptr<ArtChange> makeArtChange(metadb_handle_list_cref tracks, const QuitGate &gate) {
    return std::make_unique<HostChange>(tracks, gate);
}

}  // namespace art
JL_COMPONENT_END
