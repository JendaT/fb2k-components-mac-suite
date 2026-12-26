//
//  SimPlaylistController+Links.mm
//  foo_simplaylist_mac
//
//  See SimPlaylistController+Links.h.
//

#import "SimPlaylistController+Links.h"
#import "SimPlaylistController+Binding.h"
#import "SimPlaylistController+Private.h"
#import "SimPlaylistMenuSearch.h"
#import "SimPlaylistView.h"
#include "simplaylist/PlaylistViewportSession.h"
#include "simplaylist/fb2k/TrackLinks.h"
#include "../Core/CoreNames.h"
#import "../Integration/PlaylistCallbacks.h"
#include "../Integration/PlayRouterService.h"
#include "../Integration/SdkPlaylistHost.h"
#include "../Integration/SourceHost.h"
#include "../Integration/TagRead.h"

#include <string>
#include <vector>

using BrowserLinks::LinkKind;
using SourceRelations::Relation;
using simplaylist::PlaylistRef;

@implementation SimPlaylistController (Links)

- (void)offerLinksFor:(const std::optional<PlaylistRef> &)ref {
    const BOOL offered = simplaylist::browsingOn() && ref.has_value();
    self->_playlistView.showsBrowser = offered && self->_host->roleOf(*ref) == simplaylist::PlaylistRole::Browser;
    self->_playlistView.linksOffered = offered;
}

- (void)linksNoteShowing:(const std::optional<PlaylistRef> &)ref {
    self->_linkListSerial++;
    [self->_playlistView cancelPendingLink];
    [self offerLinksFor:ref];
}

- (void)linksNoteBrowsing {
    [self offerLinksFor:self->_session->current()];
}

- (void)linksNoteChanges:(const simplaylist::PlaylistChanges &)changes {
    const std::optional<PlaylistRef> &current = self->_session->current();
    if (!current) return;
    for (const simplaylist::PlaylistDelta &delta : changes.deltas) {
        if (delta.ref != *current || !delta.movesTracks) continue;
        self->_linkListSerial++;
        [self->_playlistView cancelPendingLink];
        return;
    }
}

// Whether the user can see a Browser panel: this one, by whatever binding it shows the Browser, or any bound to it (S21).
- (BOOL)browserPanelVisible {
    return self->_playlistView.showsBrowser || SimPlaylistVisibleBrowserPanelExists();
}

- (BOOL)linksLive {
    if (!self->_playlistView.linksOffered || simplaylist::searchFieldOwners().count == 0 || !simplaylist::browsingOn()) return NO;
    return simplaylist::anySearchReachable([self browserPanelVisible]);
}

// The index of the playlist on screen; SIZE_MAX for none.
- (t_size)linkPlaylist {
    const std::optional<PlaylistRef> &current = self->_session->current();
    return current ? self->_host->indexOf(*current) : SIZE_MAX;
}

- (metadb_handle_ptr)linkTrackAt:(NSInteger)index {
    metadb_handle_ptr track;
    const t_size playlist = [self linkPlaylist];
    if (playlist != SIZE_MAX && index >= 0) playlist_manager::get()->playlist_get_item_handle(track, playlist, (t_size)index);
    return track;
}

- (nullable NSString *)linkKeyOfKind:(LinkKind)kind atIndex:(NSInteger)index {
    const std::string key = simplaylist::linkTargetOf(kind, {}, [self linkTrackAt:index]).key;
    return [NSString stringWithUTF8String:key.c_str()];
}

- (nullable NSArray<NSString *> *)linkValuesOfKind:(LinkKind)kind atIndex:(NSInteger)index {
    if (kind != LinkKind::Genre) return nil;
    NSMutableArray<NSString *> *values = [NSMutableArray array];
    for (const std::string &genre : simplaylist::tagTextsOf([self linkTrackAt:index]).genres) {
        NSString *value = [NSString stringWithUTF8String:genre.c_str()];
        if (!value) return nil;  // not UTF-8: what is drawn isn't it either
        [values addObject:value];
    }
    return values;
}

- (LinkKind)linkKindForRange:(NSRange)range {
    if (range.length > BrowserLinks::kGroupLinkMaxTracks) return LinkKind::None;
    const t_size playlist = [self linkPlaylist];
    if (playlist == SIZE_MAX) return LinkKind::None;
    auto manager = playlist_manager::get();
    std::vector<LocalGroups::Fields> fields;
    fields.reserve(range.length);
    for (NSUInteger i = range.location; i < NSMaxRange(range); i++) {
        metadb_handle_ptr track;
        manager->playlist_get_item_handle(track, playlist, (t_size)i);
        if (track.is_empty()) return LinkKind::None;  // the list has changed since: its reload asks again
        fields.push_back(simplaylist::linkFieldsOf(track));
    }
    return BrowserLinks::groupLink(fields);
}

// The wait is over. An edit the callbacks noted and no flush has brought yet would have cancelled it, so it is brought
// first: the index is the clicked track's only while the list is as it was.
- (void)goToLink:(LinkKind)kind value:(NSString *)value atIndex:(NSInteger)index {
    const uint64_t list = self->_linkListSerial;
    SimPlaylistCallbackManager::instance().flushPendingNow();
    if (self->_linkListSerial != list) return;
    const metadb_handle_ptr track = [self linkTrackAt:index];
    if ([self goToOwnSource:kind fromTrack:track]) return;
    [self navigate:simplaylist::wayTo(kind, value.UTF8String ?: "", track)];
}

// S51: an album or artist link of a source's own track goes to that source while it is ready. NO for anything else, a
// library file first, which Local then has. The click alone asks: a link is drawn and pointed at the same either way. A
// source that turns out to be out of reach leaves it to Local too, so Local's key goes along.
- (BOOL)goToOwnSource:(LinkKind)kind fromTrack:(const metadb_handle_ptr &)track {
    const std::optional<Relation> relation = BrowserLinks::linkRelation(kind);
    if (!relation || track.is_empty()) return NO;
    const std::optional<simplaylist::search::TrackSource> source =
        simplaylist::search::sourceOfTrack(track->get_path(), track->get_subsong_index(), {*relation});
    if (!source || !source->ready()) return NO;
    [self navigate:simplaylist::wayToSource(source->provider, *relation, track, true)];
    return YES;
}

- (void)navigate:(const BrowserLinks::Navigation &)to {
    BrowserLinks::Navigation go = to;
    go.fromBrowserPanel = self->_playlistView.showsBrowser;
    id<SimPlaylistSearchFieldOwner> element =
        simplaylist::navigationOwner(self.view, go.fromBrowserPanel, [self browserPanelVisible]);
    if (!element || go.location.empty() || (go.provider.empty() && go.target.key.empty())) {
        NSBeep();
        return;
    }
    [element navigateTo:go];
}

@end
