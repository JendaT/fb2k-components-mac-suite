#include "album_art/fb2k/ArtFetch.h"
#include "album_art/HeroArtSet.h"
#include "album_art/HostGate.h"
#include "album_art/fb2k/ArtworkGuid.h"
#include "album_art/fb2k/HostExecutor.h"

JL_COMPONENT_BEGIN(album_art)

namespace {

constexpr int kTypeCount = static_cast<int>(ArtworkType::Count);

GUID guidOf(int type) { return artworkGuid(static_cast<ArtworkType>(type)); }

// Nothing once the shutdown begins: the console may be going away, and an error then says nothing about the art.
void logLine(const char* text, const char* what = "") {
    if (!hostIsShuttingDown()) FB2K_console_formatter() << "[AlbumArt] " << text << what;
}
void logUnsupported() { logLine("Unsupported album art format"); }
void logError(const char* what) { logLine("Error fetching artwork: ", what); }
void logUnknown() { logLine("Unknown error fetching artwork"); }

album_art_extractor_instance_v2::ptr openArt(const metadb_handle_ptr& track, int firstType, int endType, abort_callback& abort) {
    if (!track.is_valid()) return {};
    abort.check();
    auto manager = album_art_manager_v2::get();
    if (!manager.is_valid()) return {};
    metadb_handle_list tracks;
    tracks.add_item(track);
    pfc::list_t<GUID> ids;
    for (int type = firstType; type < endType; ++type) ids.add_item(guidOf(type));
    abort.check();
    return manager->open(tracks, ids, abort);
}

// Null if the track has none of this type or its query failed. Only an abort goes to the caller.
SharedBytes queryBytes(const album_art_extractor_instance_v2::ptr& extractor, int type, abort_callback& abort) {
    album_art_data_ptr data;
    abort.check();
    try {
        if (!extractor->query(guidOf(type), data, abort)) return nullptr;
    } catch (const foobar2000_io::exception_aborted&) {
        throw;
    } catch (const exception_album_art_not_found&) {
        return nullptr;
    } catch (const exception_album_art_unsupported_format&) {
        logUnsupported();
        return nullptr;
    } catch (const std::exception& e) {
        logError(e.what());
        return nullptr;
    } catch (...) {
        logUnknown();
        return nullptr;
    }
    if (!data.is_valid() || data->size() == 0) return nullptr;
    const auto* first = static_cast<const std::uint8_t*>(data->data());
    return std::make_shared<const Bytes>(first, first + data->size());
}

}  // namespace

ArtTickets& artTickets() {
    static ArtTickets* const tickets = new ArtTickets(hostShutdownGate(), hostExecutor());
    return *tickets;
}

std::vector<int> availableTypes(const metadb_handle_ptr& track, abort_callback& abort) {
    std::vector<int> available;
    try {
        const auto extractor = openArt(track, 0, kTypeCount, abort);
        if (!extractor.is_valid()) return available;
        for (int type = 0; type < kTypeCount; ++type) {
            abort.check();
            if (extractor->have_entry(guidOf(type), abort)) available.push_back(type);
        }
    } catch (...) {
    }
    return available;
}

SharedBytes fetchArtwork(const metadb_handle_ptr& track, ArtworkType type, abort_callback& abort) {
    try {
        const int number = static_cast<int>(type);
        const auto extractor = openArt(track, number, number + 1, abort);
        return extractor.is_valid() ? queryBytes(extractor, number, abort) : nullptr;
    } catch (const exception_album_art_not_found&) {
    } catch (const exception_album_art_unsupported_format&) {
        logUnsupported();
    } catch (const foobar2000_io::exception_aborted&) {
    } catch (const std::exception& e) {
        logError(e.what());
    } catch (...) {
        logUnknown();
    }
    return nullptr;
}

void fetchHeroArt(const metadb_handle_ptr& track, ArtworkType layoutType, int keepType, bool includeOthers, abort_callback& abort,
                  const OnHeroImage& onImage) {
    HeroReport<SharedBytes, std::reference_wrapper<const OnHeroImage>> report(std::cref(onImage));
    try {
        const auto extractor = openArt(track, 0, kTypeCount, abort);
        if (extractor.is_valid()) {
            // The first error of a check is logged, once, if it leaves the track with no image
            std::string checkError;
            bool checkFailed = false;
            const auto has = [&](int type) {
                abort.check();
                try {
                    return extractor->have_entry(guidOf(type), abort);
                } catch (const foobar2000_io::exception_aborted&) {
                    throw;
                } catch (const exception_album_art_not_found&) {
                    return false;
                } catch (const std::exception& e) {
                    if (!checkFailed) checkError = e.what();
                    checkFailed = true;
                    return false;
                } catch (...) {
                    checkFailed = true;
                    return false;
                }
            };
            const auto query = [&](int type) { return queryBytes(extractor, type, abort); };
            heroFetchInOrder<SharedBytes>(kTypeCount, static_cast<int>(layoutType), keepType, includeOthers, has, query, report);
            if (checkFailed && report.nothingAvailable()) {
                if (checkError.empty()) logUnknown();
                else logError(checkError.c_str());
            }
        }
    } catch (const foobar2000_io::exception_aborted&) {
        return;
    } catch (const exception_album_art_not_found&) {
    } catch (const std::exception& e) {
        logError(e.what());
    } catch (...) {
        logUnknown();
    }
    report.finish(static_cast<int>(layoutType), includeOthers);
}

JL_COMPONENT_END
