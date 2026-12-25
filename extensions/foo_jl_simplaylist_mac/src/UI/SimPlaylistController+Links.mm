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
#include "simplaylist/SearchFold.h"
#include "simplaylist/TagValues.h"
#include "../Core/CoreNames.h"
#import "../Integration/PlaylistCallbacks.h"
#include "../Integration/PlayRouterService.h"
#include "../Integration/SdkPlaylistHost.h"
#include "../Integration/SourceHost.h"
#include "../Integration/TagRead.h"

#include <algorithm>
#include <string>
#include <utility>
#include <vector>

using BrowserLinks::LinkKind;
using SourceRelations::Relation;
using simplaylist::PlaylistRef;

namespace {

// The fields a key is made of, in the script Local's album and artist rows use, so a link's key finds what theirs does.
// Compiled once; main thread.
LocalGroups::Fields fieldsOf(const metadb_handle_ptr &track) {
    static const titleformat_object::ptr script = [] {
        titleformat_object::ptr compiled;
        titleformat_compiler::get()->compile_safe(compiled, LocalGroups::kScript);
        return compiled;
    }();
    pfc::string8 text;
    if (track.is_empty() || script.is_empty() || !track->format_title(nullptr, text, script, nullptr)) return {};
    return LocalGroups::split(text.c_str());
}

// Where a track's link of that kind leads; value: which genre, as the tag has it. Empty when the track has no such thing,
// or not that genre.
BrowserLinks::LinkTarget targetOf(LinkKind kind, const std::string &value, const metadb_handle_ptr &track) {
    if (!BrowserLinks::tagKind(kind)) return BrowserLinks::linkTarget(kind, fieldsOf(track));
    const simplaylist::TagTexts texts = simplaylist::tagTextsOf(track);
    if (kind == LinkKind::Year) return BrowserLinks::yearTarget(texts.date);
    if (kind == LinkKind::Bpm) return BrowserLinks::bpmTarget(texts.bpm);
    const std::string key = tagKey(value);
    const std::vector<std::string> genres = TagValues::genresOf(texts.genres);
    const bool has = std::any_of(genres.begin(), genres.end(), [&](const std::string &genre) { return tagKey(genre) == key; });
    return has ? BrowserLinks::genreTarget(value, key) : BrowserLinks::LinkTarget{};
}

// The track's title as the list has it: the file's name for one with no title.
std::string titleOf(const metadb_handle_ptr &track) {
    static const titleformat_object::ptr script = [] {
        titleformat_object::ptr compiled;
        titleformat_compiler::get()->compile_safe(compiled, "%title%");
        return compiled;
    }();
    pfc::string8 text;
    if (track.is_empty() || script.is_empty() || !track->format_title(nullptr, text, script, nullptr)) return {};
    return text.c_str();
}

}  // namespace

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
    const std::string key = targetOf(kind, {}, [self linkTrackAt:index]).key;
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
        fields.push_back(fieldsOf(track));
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
    [self goTo:kind value:value fromTrack:track];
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
    [self goToProvider:source->provider relation:*relation fromTrack:track orLocal:YES];
    return YES;
}

- (nullable NSString *)goToTitleOfKind:(LinkKind)kind forTrack:(const metadb_handle_ptr &)track {
    if (track.is_empty() || ![self linksLive]) return nil;
    const std::string title = BrowserLinks::goToTitle(kind, BrowserLinks::linkTarget(kind, fieldsOf(track)).label);
    return title.empty() ? nil : [NSString stringWithUTF8String:title.c_str()] ?: @"";
}

- (NSArray<SimPlaylistGoToTag *> *)goToTagsForTrack:(const metadb_handle_ptr &)track {
    NSMutableArray<SimPlaylistGoToTag *> *tags = [NSMutableArray array];
    if (track.is_empty() || ![self linksLive]) return tags;
    const simplaylist::TagTexts texts = simplaylist::tagTextsOf(track);
    const auto add = [&](LinkKind kind, const BrowserLinks::LinkTarget &target, const std::string &value) {
        NSString *title = [NSString stringWithUTF8String:BrowserLinks::goToTitle(kind, target.label).c_str()];
        NSString *held = [NSString stringWithUTF8String:value.c_str()];
        if (title.length == 0 || !held) return;
        [tags addObject:[[SimPlaylistGoToTag alloc] initWithTitle:title kind:kind value:held]];
    };
    add(LinkKind::Year, BrowserLinks::yearTarget(texts.date), {});
    add(LinkKind::Bpm, BrowserLinks::bpmTarget(texts.bpm), {});
    std::vector<std::string> seen;
    for (const std::string &genre : TagValues::genresOf(texts.genres)) {
        const std::string key = tagKey(genre);
        if (std::find(seen.begin(), seen.end(), key) != seen.end()) continue;
        seen.push_back(key);
        add(LinkKind::Genre, BrowserLinks::genreTarget(genre, key), genre);
    }
    return tags;
}

- (NSArray<SimPlaylistSourceItem *> *)sourceItemsForTrack:(const metadb_handle_ptr &)track {
    if (track.is_empty() || ![self linksLive]) return @[];
    const std::optional<simplaylist::search::TrackSource> source =
        simplaylist::search::sourceOfTrack(track->get_path(), track->get_subsong_index(),
                                           {Relation::Album, Relation::Artist, Relation::Radio});
    if (!source) return @[];
    NSMutableArray<SimPlaylistSourceItem *> *items = [NSMutableArray array];
    const auto add = [&](Relation relation, const std::string &text, BOOL enabled) {
        NSString *title = [NSString stringWithUTF8String:text.c_str()];
        if (title.length == 0 || !source->answers(relation)) return;
        [items addObject:[[SimPlaylistSourceItem alloc] initWithTitle:title
                                                             provider:@(source->provider.c_str())
                                                             relation:relation
                                                              enabled:enabled]];
    };
    if (source->ready()) {
        const LocalGroups::Fields fields = fieldsOf(track);
        for (const LinkKind kind : {LinkKind::Album, LinkKind::Artist}) {
            const std::string label = BrowserLinks::linkTarget(kind, fields).label;
            add(*BrowserLinks::linkRelation(kind), BrowserLinks::sourceGoToTitle(kind, label, source->name), YES);
        }
    }
    add(Relation::Radio, SourceRelations::radioTitle(source->name),
        source->state != SearchSession::SourceState::SignedOut);
    return items;
}

- (void)goToSource:(SimPlaylistSourceItem *)item fromTrack:(const metadb_handle_ptr &)track {
    [self goToProvider:item.provider.UTF8String ?: "" relation:item.relation fromTrack:track orLocal:NO];
}

// The Browser's label is the album's or artist's, as Local's link has it, or the radio's. orLocal: the album or artist is
// Local's to show when the provider can't be reached; the menu's items name the provider, so theirs isn't.
- (void)goToProvider:(std::string)provider
            relation:(Relation)relation
           fromTrack:(const metadb_handle_ptr &)track
             orLocal:(BOOL)orLocal {
    BrowserLinks::Navigation go;
    go.provider = std::move(provider);
    go.relation = relation;
    if (relation == Relation::Radio) {
        go.target.label = SourceRelations::radioLabel(titleOf(track));
    } else {
        go.kind = relation == Relation::Album ? LinkKind::Album : LinkKind::Artist;
        go.target = BrowserLinks::linkTarget(go.kind, fieldsOf(track));
        if (!orLocal) go.target.key.clear();
    }
    [self navigate:std::move(go) fromTrack:track];
}

- (void)goTo:(LinkKind)kind value:(NSString *)value fromTrack:(const metadb_handle_ptr &)track {
    BrowserLinks::Navigation go;
    go.kind = kind;
    go.target = targetOf(kind, value.UTF8String ?: "", track);
    if (const auto tag = BrowserLinks::tagKind(kind)) go.tag = TagValues::Ref{*tag, go.target.key};
    [self navigate:std::move(go) fromTrack:track];
}

// Through the element core/simplaylist/BrowserLinks.h picks. A beep with none, for a track that is gone and with nowhere to go.
- (void)navigate:(BrowserLinks::Navigation)go fromTrack:(const metadb_handle_ptr &)track {
    go.fromBrowserPanel = self->_playlistView.showsBrowser;
    id<SimPlaylistSearchFieldOwner> element =
        simplaylist::navigationOwner(self.view, go.fromBrowserPanel, [self browserPanelVisible]);
    if (!element || track.is_empty() || (go.provider.empty() && go.target.key.empty())) {
        NSBeep();
        return;
    }
    go.location = track->get_path();
    go.subsong = track->get_subsong_index();
    [element navigateTo:go];
}

@end
