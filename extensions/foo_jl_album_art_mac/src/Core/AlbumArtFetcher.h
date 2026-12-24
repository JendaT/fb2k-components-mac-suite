//
//  AlbumArtFetcher.h
//  foo_jl_album_art_mac
//
//  Album art fetching and caching for currently playing track
//

#pragma once

#include "../fb2k_sdk.h"
#include "AlbumArtConfig.h"
#include "album_art/HeroSettings.h"
#include "album_art/HostGate.h"
#include <memory>
#include <vector>
#include <mutex>

#ifdef __OBJC__
@class AlbumArtController;
#endif

// Which track a panel shows; the rule that picks it is beside it.
using jl::album_art::TrackSource;

// Callback manager for album art controllers. Every callback arrives on main.
// It keeps the playing track, and tells the panels on main that the track to
// show may have changed; each panel then reads its track with trackFor. No hop
// to main captures a track handle. Hidden, as its exported names would have
// core's types in them.
class JL_HIDDEN AlbumArtCallbackManager {
public:
    static AlbumArtCallbackManager& instance();

#ifdef __OBJC__
    void registerController(AlbumArtController* controller);
    void unregisterController(AlbumArtController* controller);
#endif

    // Playback callbacks
    void onPlaybackNewTrack(metadb_handle_ptr track);
    void onPlaybackStop(play_control::t_stop_reason reason);

    // Selection callbacks
    void onSelectionChanged();

    // The track to show for a source. Main thread.
    metadb_handle_ptr trackFor(TrackSource source) const;

    // Get the selected track from active playlist (first selected item)
    metadb_handle_ptr getSelectedTrack() const;

    // Calls -trackSourceChanged on every live panel, on main. Nothing once
    // shutdown has begun.
    void notifyControllers();

    // on_quit, on main, after the gate closed: the playing track goes, and every
    // panel releases its tracks.
    void shutdownForQuit();

    // The playing track's title or tags changed (radio stream titles, a tag
    // edit): Hero panels format their text again. Main thread.
    void onPlayingTrackInfoChanged();

    // metadb_io_callback, main thread: Hero panels showing one of these tracks
    // format their text again.
    void onTracksChanged(metadb_handle_list_cref items);

private:
    AlbumArtCallbackManager() = default;
    void postNotify();
    metadb_handle_ptr playingTrack() const;

    metadb_handle_ptr m_playingTrack;
    mutable std::mutex m_trackMutex;
};

// What one art fetch holds in its place in the shutdown gate: the track and an
// abort of its own. The fetch's block owns it through a ticket, so the track is
// released before the place is given up, whether the block ran or was dropped.
struct AlbumArtFetchWork {
    explicit AlbumArtFetchWork(metadb_handle_ptr t) : track(std::move(t)) {}
    metadb_handle_ptr track;
    abort_callback_impl abort;
};

using AlbumArtFetchTicket = std::shared_ptr<jl::GateHeld<AlbumArtFetchWork>>;

// A place for one fetch, made on main. Test *ticket: false when the gate
// refused the place (shutdown has begun), and then nothing may be fetched.
// Every live ticket is listed (weakly) so a quit can abort it.
AlbumArtFetchTicket albumArtFetchTicket(const metadb_handle_ptr& track);

// Sends abort() to each ticket from a global queue. abort() runs other code's
// on_abort notifications synchronously, so it never runs on main.
JL_HIDDEN void albumArtSendAborts(std::vector<AlbumArtFetchTicket> tickets);

// on_quit: aborts every fetch still running or queued.
void albumArtAbortFetchesForQuit();

#ifdef __OBJC__
#import <Cocoa/Cocoa.h>

// Album art fetcher utility class
@interface AlbumArtFetcher : NSObject

// Fetch album art for a track and type
// Returns NSImage or nil if not found or aborted
// Called on a background thread, inside a place in the shutdown gate
+ (NSImage*)fetchArtworkForTrack:(const metadb_handle_ptr&)track
                            type:(albumart_config::ArtworkType)type
                           abort:(abort_callback&)abort;

// Check which artwork types are available for a track
// Returns array of NSNumber containing available ArtworkType values
// Called on a background thread, inside a place in the shutdown gate
+ (NSArray<NSNumber*>*)availableTypesForTrack:(const metadb_handle_ptr&)track
                                        abort:(abort_callback&)abort;

// The Hero view's fetch: one extractor session for all five types, in the
// order HeroArtSet.h's heroFetchInOrder sets. It checks which types the track
// has, then queries the start image (the layout's type if the track has it,
// else Front, else the first; one whose query gives nothing is dropped and the
// next tried), which the palette and backdrops come from. onImage with first
// YES carries the image shown first: the start image, or keepType (a refetch
// that keeps the shown image; -1 for none) when the track still has it, with
// the start image's bytes as paletteBytes (nil when the start image is shown).
// A track with no art gets one call with nil bytes and no types. With
// includeOthers, the other types follow in slideshow order from the shown one,
// one onImage each, nil bytes for one that failed. Each type is on its own: a
// check or query that throws counts as missing and the rest go on; only an
// abort ends the fetch, silently, with nothing more sent. available lists the
// types still believed present, in enum order. onImage runs on the calling
// thread. Called on a background thread, inside a place in the shutdown gate;
// abort.check() runs before every host call.
+ (void)fetchHeroDataForTrack:(const metadb_handle_ptr&)track
                    startType:(albumart_config::ArtworkType)layoutType
                     keepType:(NSInteger)keepType
                includeOthers:(BOOL)includeOthers
                        abort:(abort_callback&)abort
                      onImage:(void (^)(NSArray<NSNumber*>* available, albumart_config::ArtworkType type,
                                        NSData* bytes, BOOL first,
                                        NSData* paletteBytes))onImage;  // bytes nil: none

// Convert album_art_data to NSImage
+ (NSImage*)imageFromAlbumArtData:(const album_art_data_ptr&)data;

@end

#endif // __OBJC__
