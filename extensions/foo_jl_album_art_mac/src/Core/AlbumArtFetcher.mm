//
//  AlbumArtFetcher.mm
//  foo_jl_album_art_mac
//
//  Album art fetching implementation
//

#import "AlbumArtFetcher.h"
#import "../UI/AlbumArtController.h"
#include "HeroArtSet.h"

#include <algorithm>

// Registered controllers
static std::vector<__weak AlbumArtController*> g_controllers;
static std::mutex g_controllersMutex;

AlbumArtCallbackManager& AlbumArtCallbackManager::instance() {
    static AlbumArtCallbackManager manager;
    return manager;
}

void AlbumArtCallbackManager::registerController(AlbumArtController* controller) {
    std::lock_guard<std::mutex> lock(g_controllersMutex);

    // Drop panels that have gone, then check if already registered
    g_controllers.erase(
        std::remove_if(g_controllers.begin(), g_controllers.end(),
            [](const __weak AlbumArtController* weak) { return weak == nil; }),
        g_controllers.end()
    );
    for (const auto& weak : g_controllers) {
        if (weak == controller) return;
    }

    g_controllers.push_back(controller);
}

void AlbumArtCallbackManager::unregisterController(AlbumArtController* controller) {
    std::lock_guard<std::mutex> lock(g_controllersMutex);

    g_controllers.erase(
        std::remove_if(g_controllers.begin(), g_controllers.end(),
            [controller](const __weak AlbumArtController* weak) {
                return weak == nil || weak == controller;
            }),
        g_controllers.end()
    );
}

// The live panels, copied out so the lock is free while they run: a panel
// released inside the loop unregisters itself, which takes the same lock.
static NSArray<AlbumArtController*>* copyControllers() {
    NSMutableArray<AlbumArtController*>* live = [NSMutableArray array];
    std::lock_guard<std::mutex> lock(g_controllersMutex);
    for (__weak AlbumArtController* weak : g_controllers) {
        AlbumArtController* controller = weak;
        if (controller) [live addObject:controller];
    }
    return live;
}

// Captures nothing: each panel reads its track on main when the hop runs.
void AlbumArtCallbackManager::postNotify() {
    dispatch_async(dispatch_get_main_queue(), ^{
        AlbumArtCallbackManager::instance().notifyControllers();
    });
}

void AlbumArtCallbackManager::notifyControllers() {
    if (albumart::hostIsShuttingDown()) return;
    for (AlbumArtController* controller in copyControllers()) {
        [controller trackSourceChanged];
    }
}

void AlbumArtCallbackManager::onPlaybackNewTrack(metadb_handle_ptr track) {
    // A handle stored after the quit would be released at exit
    if (albumart::hostIsShuttingDown()) return;
    {
        std::lock_guard<std::mutex> lock(m_trackMutex);
        m_playingTrack = track;
    }
    postNotify();
}

void AlbumArtCallbackManager::onPlaybackStop(play_control::t_stop_reason reason) {
    switch (reason) {
        case play_control::stop_reason_starting_another:
            // The new-track callback that follows replaces the playing track;
            // telling the panels now would show the selection for a moment.
            return;
        case play_control::stop_reason_shutting_down: {
            std::lock_guard<std::mutex> lock(m_trackMutex);
            m_playingTrack.release();
            return;
        }
        default:
            break;
    }
    {
        std::lock_guard<std::mutex> lock(m_trackMutex);
        m_playingTrack.release();
    }
    if (albumart::hostIsShuttingDown()) return;
    postNotify();
}

void AlbumArtCallbackManager::onSelectionChanged() {
    if (albumart::hostIsShuttingDown()) return;
    postNotify();
}

void AlbumArtCallbackManager::onPlayingTrackInfoChanged() {
    if (albumart::hostIsShuttingDown()) return;
    for (AlbumArtController* controller in copyControllers()) {
        [controller playingTrackInfoChanged];
    }
}

void AlbumArtCallbackManager::onTracksChanged(metadb_handle_list_cref items) {
    if (albumart::hostIsShuttingDown()) return;
    for (AlbumArtController* controller in copyControllers()) {
        [controller tracksDidChange:items];
    }
}

void AlbumArtCallbackManager::shutdownForQuit() {
    {
        std::lock_guard<std::mutex> lock(m_trackMutex);
        m_playingTrack.release();
    }
    for (AlbumArtController* controller in copyControllers()) {
        [controller releaseTracksForQuit];
    }
}

metadb_handle_ptr AlbumArtCallbackManager::getSelectedTrack() const {
    try {
        auto pm = playlist_manager::get();
        if (!pm.is_valid()) return metadb_handle_ptr();

        t_size activePlaylist = pm->get_active_playlist();
        if (activePlaylist == pfc::infinite_size) return metadb_handle_ptr();

        // Get selected items from active playlist
        metadb_handle_list selected;
        pm->playlist_get_selected_items(activePlaylist, selected);

        if (selected.get_count() > 0) {
            return selected[0];  // Return first selected item
        }
    } catch (...) {
        // Ignore errors
    }
    return metadb_handle_ptr();
}

metadb_handle_ptr AlbumArtCallbackManager::playingTrack() const {
    std::lock_guard<std::mutex> lock(m_trackMutex);
    return m_playingTrack;
}

metadb_handle_ptr AlbumArtCallbackManager::trackFor(TrackSource source) const {
    if (source == TrackSource::PlayingFirst) {
        metadb_handle_ptr playing = playingTrack();
        if (playing.is_valid()) return playing;
        return getSelectedTrack();
    }

    metadb_handle_ptr selected = getSelectedTrack();
    if (selected.is_valid()) return selected;
    return playingTrack();
}

#pragma mark - Fetch tickets

namespace {

// The live tickets, weakly: a fetch's block owns its ticket, and a quit sends
// an abort to every one still alive. Never destroyed, like the gate.
struct FetchTickets {
    std::mutex mutex;
    std::vector<std::weak_ptr<albumart::GateHeld<AlbumArtFetchWork>>> live;
};

FetchTickets& fetchTickets() {
    static FetchTickets* tickets = new FetchTickets();
    return *tickets;
}

}  // namespace

AlbumArtFetchTicket albumArtFetchTicket(const metadb_handle_ptr& track) {
    auto ticket = std::make_shared<albumart::GateHeld<AlbumArtFetchWork>>(albumart::hostShutdownGate(), track);
    if (!*ticket) return ticket;

    FetchTickets& tickets = fetchTickets();
    std::lock_guard<std::mutex> lock(tickets.mutex);
    tickets.live.erase(
        std::remove_if(tickets.live.begin(), tickets.live.end(),
            [](const std::weak_ptr<albumart::GateHeld<AlbumArtFetchWork>>& weak) { return weak.expired(); }),
        tickets.live.end()
    );
    tickets.live.push_back(ticket);
    return ticket;
}

// Off main: abort() runs the on_abort notifications of whoever registered,
// synchronously and under the abort's own mutex, and one that blocked would
// hold main up. The block owns the tickets, so their places cover it and the
// quit's wait bounds it. As SimPlaylist's AlbumArtCache sends its aborts.
void albumArtSendAborts(std::vector<AlbumArtFetchTicket> tickets) {
    if (tickets.empty()) return;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        for (const AlbumArtFetchTicket& ticket : tickets) {
            // A libdispatch block is not exception-transparent.
            try {
                ticket->value().abort.abort();
            } catch (...) {
            }
        }
    });
}

void albumArtAbortFetchesForQuit() {
    std::vector<AlbumArtFetchTicket> running;
    {
        FetchTickets& tickets = fetchTickets();
        std::lock_guard<std::mutex> lock(tickets.mutex);
        for (const auto& weak : tickets.live) {
            if (AlbumArtFetchTicket ticket = weak.lock()) running.push_back(std::move(ticket));
        }
        tickets.live.clear();
    }
    albumArtSendAborts(std::move(running));
}

@implementation AlbumArtFetcher

// Console lines from a fetch stop once shutdown begins: the console may be
// going away, and an error then says nothing about the art.
static bool shouldLogFetchErrors() {
    return !albumart::hostIsShuttingDown();
}

+ (NSImage*)fetchArtworkForTrack:(const metadb_handle_ptr&)track
                            type:(albumart_config::ArtworkType)type
                           abort:(abort_callback&)abort {
    if (!track.is_valid()) {
        return nil;
    }

    @autoreleasepool {
        try {
            GUID artGUID = albumart_config::artworkTypeToGUID(type);

            // Try to get album art using album_art_manager_v2
            abort.check();
            auto manager = album_art_manager_v2::get();
            if (!manager.is_valid()) {
                return nil;
            }

            // Create list with single track
            metadb_handle_list tracks;
            tracks.add_item(track);

            // Create list with the requested art type
            pfc::list_t<GUID> ids;
            ids.add_item(artGUID);

            // Open album art extractor
            abort.check();
            auto extractor = manager->open(tracks, ids, abort);
            if (!extractor.is_valid()) {
                return nil;
            }

            // Query for the artwork
            album_art_data_ptr data;
            abort.check();
            if (!extractor->query(artGUID, data, abort)) {
                return nil;
            }

            return [self imageFromAlbumArtData:data];

        } catch (const exception_album_art_not_found&) {
            // Art not found - this is expected for some types
            return nil;
        } catch (const exception_album_art_unsupported_format&) {
            if (shouldLogFetchErrors()) {
                FB2K_console_formatter() << "[AlbumArt] Unsupported album art format";
            }
            return nil;
        } catch (const foobar2000_io::exception_aborted&) {
            // A newer fetch or the quit took over; nothing to report
            return nil;
        } catch (const std::exception& e) {
            if (shouldLogFetchErrors()) {
                FB2K_console_formatter() << "[AlbumArt] Error fetching artwork: " << e.what();
            }
            return nil;
        } catch (...) {
            if (shouldLogFetchErrors()) {
                FB2K_console_formatter() << "[AlbumArt] Unknown error fetching artwork";
            }
            return nil;
        }
    }
}

+ (NSArray<NSNumber*>*)availableTypesForTrack:(const metadb_handle_ptr&)track
                                        abort:(abort_callback&)abort {
    if (!track.is_valid()) {
        return @[];
    }

    NSMutableArray<NSNumber*>* available = [NSMutableArray array];

    @autoreleasepool {
        try {
            // Try to get album art using album_art_manager_v2
            abort.check();
            auto manager = album_art_manager_v2::get();
            if (!manager.is_valid()) {
                return @[];
            }

            // Create list with single track
            metadb_handle_list tracks;
            tracks.add_item(track);

            // Request all art types
            pfc::list_t<GUID> allIds;
            allIds.add_item(album_art_ids::cover_front);
            allIds.add_item(album_art_ids::cover_back);
            allIds.add_item(album_art_ids::disc);
            allIds.add_item(album_art_ids::icon);
            allIds.add_item(album_art_ids::artist);

            abort.check();
            auto extractor = manager->open(tracks, allIds, abort);
            if (!extractor.is_valid()) {
                return @[];
            }

            // Check each type
            for (int i = 0; i < static_cast<int>(albumart_config::ArtworkType::Count); ++i) {
                auto type = static_cast<albumart_config::ArtworkType>(i);
                GUID guid = albumart_config::artworkTypeToGUID(type);

                abort.check();
                if (extractor->have_entry(guid, abort)) {
                    [available addObject:@(i)];
                }
            }

        } catch (const exception_album_art_not_found&) {
            // No art at all for this track
        } catch (const exception_album_art_unsupported_format&) {
            if (shouldLogFetchErrors()) {
                FB2K_console_formatter() << "[AlbumArt] Unsupported album art format";
            }
        } catch (const foobar2000_io::exception_aborted&) {
            // A newer fetch or the quit took over; nothing to report
        } catch (const std::exception& e) {
            if (shouldLogFetchErrors()) {
                FB2K_console_formatter() << "[AlbumArt] Error checking artwork types: " << e.what();
            }
        } catch (...) {
            if (shouldLogFetchErrors()) {
                FB2K_console_formatter() << "[AlbumArt] Unknown error checking artwork types";
            }
        }
    }

    // On an error, the types found before it, as before
    return [available copy];
}

// One type's bytes from an open extractor, or nil when the track has none of
// it or its format is unsupported. Aborts and other errors go to the caller.
static NSData* queryHeroBytes(const album_art_extractor_instance_v2::ptr& extractor, int type, abort_callback& abort) {
    album_art_data_ptr data;
    abort.check();
    try {
        if (!extractor->query(albumart_config::artworkTypeToGUID(static_cast<albumart_config::ArtworkType>(type)), data,
                              abort)) {
            return nil;
        }
    } catch (const exception_album_art_not_found&) {
        return nil;
    } catch (const exception_album_art_unsupported_format&) {
        if (shouldLogFetchErrors()) {
            FB2K_console_formatter() << "[AlbumArt] Unsupported album art format";
        }
        return nil;
    }
    if (!data.is_valid() || data->size() == 0) return nil;
    return [NSData dataWithBytes:data->data() length:data->size()];
}

+ (void)fetchHeroDataForTrack:(const metadb_handle_ptr&)track
                    startType:(albumart_config::ArtworkType)layoutType
                includeOthers:(BOOL)includeOthers
                        abort:(abort_callback&)abort
                      onImage:(void (^)(NSArray<NSNumber*>* available, albumart_config::ArtworkType type,
                                        NSData* bytes, BOOL first))onImage {
    using albumart_config::ArtworkType;
    std::vector<int> available;  // types still believed present, enum order
    std::vector<int> pending;    // other types not reported yet
    bool firstSent = false;
    bool aborted = false;

    auto availableArray = [&available]() {
        NSMutableArray<NSNumber*>* out = [NSMutableArray arrayWithCapacity:available.size()];
        for (int type : available) [out addObject:@(type)];
        return (NSArray<NSNumber*>*)out;
    };
    auto drop = [&available](int type) {
        available.erase(std::remove(available.begin(), available.end(), type), available.end());
    };

    @autoreleasepool {
        try {
            if (track.is_valid()) {
                abort.check();
                auto manager = album_art_manager_v2::get();
                album_art_extractor_instance_v2::ptr extractor;
                if (manager.is_valid()) {
                    metadb_handle_list tracks;
                    tracks.add_item(track);
                    pfc::list_t<GUID> ids;
                    for (int i = 0; i < static_cast<int>(ArtworkType::Count); ++i) {
                        ids.add_item(albumart_config::artworkTypeToGUID(static_cast<ArtworkType>(i)));
                    }
                    abort.check();
                    extractor = manager->open(tracks, ids, abort);
                }
                if (extractor.is_valid()) {
                    for (int i = 0; i < static_cast<int>(ArtworkType::Count); ++i) {
                        abort.check();
                        if (extractor->have_entry(albumart_config::artworkTypeToGUID(static_cast<ArtworkType>(i)),
                                                  abort)) {
                            available.push_back(i);
                        }
                    }
                }
                if (!available.empty()) {
                    const size_t n = available.size();
                    const size_t start = albumart_hero::heroStartIndex(available, static_cast<int>(layoutType));
                    std::vector<int> order;
                    for (size_t k = 0; k < n; ++k) order.push_back(available[(start + k) % n]);

                    // The start image: the first in order that gives bytes.
                    size_t next = 0;
                    while (next < order.size() && !firstSent) {
                        const int type = order[next++];
                        NSData* bytes = queryHeroBytes(extractor, type, abort);
                        if (!bytes) {
                            drop(type);
                            continue;
                        }
                        firstSent = true;
                        onImage(availableArray(), static_cast<ArtworkType>(type), bytes, YES);
                    }
                    if (firstSent && includeOthers) {
                        pending.assign(order.begin() + static_cast<long>(next), order.end());
                        while (!pending.empty()) {
                            const int type = pending.front();
                            NSData* bytes = queryHeroBytes(extractor, type, abort);
                            pending.erase(pending.begin());
                            if (!bytes) drop(type);
                            onImage(availableArray(), static_cast<ArtworkType>(type), bytes, NO);
                        }
                    }
                }
            }
        } catch (const exception_album_art_not_found&) {
            // No art at all for this track
        } catch (const exception_album_art_unsupported_format&) {
            if (shouldLogFetchErrors()) {
                FB2K_console_formatter() << "[AlbumArt] Unsupported album art format";
            }
        } catch (const foobar2000_io::exception_aborted&) {
            // A newer fetch or the quit took over: nothing to report, and the
            // panel drops whatever this fetch would have sent
            aborted = true;
        } catch (const std::exception& e) {
            if (shouldLogFetchErrors()) {
                FB2K_console_formatter() << "[AlbumArt] Error fetching artwork: " << e.what();
            }
        } catch (...) {
            if (shouldLogFetchErrors()) {
                FB2K_console_formatter() << "[AlbumArt] Unknown error fetching artwork";
            }
        }
        if (aborted) return;

        // No start image (no art, or an error first): one call with nothing.
        // An error part way: what's left is reported missing, so no step waits
        // on it.
        if (!firstSent) {
            onImage(@[], layoutType, nil, YES);
        } else {
            for (int type : pending) {
                drop(type);
                onImage(availableArray(), static_cast<ArtworkType>(type), nil, NO);
            }
        }
    }
}

+ (NSImage*)imageFromAlbumArtData:(const album_art_data_ptr&)data {
    if (!data.is_valid() || data->size() == 0) {
        return nil;
    }

    NSData* imageData = [NSData dataWithBytes:data->data() length:data->size()];
    if (!imageData) {
        return nil;
    }

    NSImage* image = [[NSImage alloc] initWithData:imageData];
    return image;
}

@end
