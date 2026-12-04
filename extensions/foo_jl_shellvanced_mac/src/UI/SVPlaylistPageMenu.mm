//
//  SVPlaylistPageMenu.mm
//  foo_jl_shellvanced_mac
//

#import "SVPlaylistPageMenu.h"
#include <set>
#include "../../../../shared/UpNext.h"   // after the SDK include
#include "../Core/ShellCore.h"
#include "../Integration/ShellPlaylists.h"
#include "../Integration/SVRemoteAlbums.h"
#include "../../../../shared/ArtistNames.h"
#import "../Artists/SVArtistLibrary.h"

@implementation SVPlaylistFoobarMenu {
    service_ptr_t<contextmenu_manager> _manager;   // v2 when available (a contextmenu_manager subclass)
}

- (BOOL)fillMenu:(NSMenu *)menu forHandles:(metadb_handle_list_cref)handles {
    _manager.release();
    if (handles.get_count() == 0) return NO;
    try {
        auto v2 = contextmenu_manager_v2::tryGet();
        if (v2.is_valid()) {
            v2->init_context_ex(handles, contextmenu_manager::flag_view_full, contextmenu_item::caller_undefined);
            _manager = v2;
            menu_tree_item::ptr root = v2->build_menu();
            if (root.is_valid()) [self addTreeChildren:root to:menu];
        } else {
            auto v1 = contextmenu_manager::g_create();
            v1->init_context(handles, contextmenu_manager::flag_view_full);
            _manager = v1;
            if (contextmenu_node *root = v1->get_root()) [self addNodeChildren:root to:menu];
        }
    } catch (...) {
        console::info("[ShellVanced] building the foobar2000 context menu failed");
    }
    [self removeDuplicates:menu];
    [self trimSeparators:menu];
    return menu.numberOfItems > 0;
}

- (NSMenuItem *)commandItem:(const char *)name id:(unsigned)commandID enabled:(BOOL)enabled checked:(BOOL)checked {
    NSMenuItem *mi = [[NSMenuItem alloc] initWithTitle:SVToNS(name ? name : "") action:@selector(runCommand:) keyEquivalent:@""];
    mi.target = self;
    mi.tag = (NSInteger)commandID;
    mi.enabled = enabled;
    if (checked) mi.state = NSControlStateValueOn;
    return mi;
}

- (void)addTreeChildren:(menu_tree_item::ptr)item to:(NSMenu *)menu {
    const size_t n = item->childCount();
    for (size_t i = 0; i < n; i++) {
        menu_tree_item::ptr child = item->childAt(i);
        if (!child.is_valid()) continue;
        if (child->isSeparator()) {
            [menu addItem:[NSMenuItem separatorItem]];
        } else if (child->isCommand()) {
            const auto flags = child->flags();
            [menu addItem:[self commandItem:child->name() id:child->commandID()
                                    enabled:!(flags & menu_flags::disabled)
                                    checked:(flags & (menu_flags::checked | menu_flags::radiochecked)) != 0]];
        } else if (child->isSubmenu()) {
            NSString *title = SVToNS(child->name() ? child->name() : "");
            NSMenu *sub = [[NSMenu alloc] initWithTitle:title];
            sub.autoenablesItems = NO;
            [self addTreeChildren:child to:sub];
            [self trimSeparators:sub];
            if (sub.numberOfItems == 0) continue;
            NSMenuItem *mi = [[NSMenuItem alloc] initWithTitle:title action:nil keyEquivalent:@""];
            mi.submenu = sub;
            [menu addItem:mi];
        }
    }
}

- (void)addNodeChildren:(contextmenu_node *)node to:(NSMenu *)menu {
    const t_size n = node->get_num_children();
    for (t_size i = 0; i < n; i++) {
        contextmenu_node *child = node->get_child(i);
        if (!child) continue;
        switch (child->get_type()) {
            case contextmenu_item_node::TYPE_SEPARATOR:
                [menu addItem:[NSMenuItem separatorItem]];
                break;
            case contextmenu_item_node::TYPE_COMMAND: {
                const unsigned flags = child->get_display_flags();
                [menu addItem:[self commandItem:child->get_name() id:child->get_id()
                                        enabled:!(flags & contextmenu_item_node::FLAG_DISABLED_GRAYED)
                                        checked:(flags & contextmenu_item_node::FLAG_CHECKED) != 0]];
                break;
            }
            case contextmenu_item_node::TYPE_POPUP: {
                NSString *title = SVToNS(child->get_name() ? child->get_name() : "");
                NSMenu *sub = [[NSMenu alloc] initWithTitle:title];
                sub.autoenablesItems = NO;
                [self addNodeChildren:child to:sub];
                [self trimSeparators:sub];
                if (sub.numberOfItems == 0) break;
                NSMenuItem *mi = [[NSMenuItem alloc] initWithTitle:title action:nil keyEquivalent:@""];
                mi.submenu = sub;
                [menu addItem:mi];
                break;
            }
            default:
                break;
        }
    }
}

// Top-level commands the row menu already offers (Play, Play Next / Add to Queue, Show in Finder).
- (void)removeDuplicates:(NSMenu *)menu {
    NSSet<NSString *> *names = [NSSet setWithObjects:@"play", @"add to playback queue", @"open containing folder", nil];
    for (NSInteger i = menu.numberOfItems - 1; i >= 0; i--) {
        NSMenuItem *mi = [menu itemAtIndex:i];
        if (!mi.hasSubmenu && [names containsObject:mi.title.lowercaseString]) [menu removeItemAtIndex:i];
    }
}

// No leading, trailing or doubled separators.
- (void)trimSeparators:(NSMenu *)menu {
    BOOL lastWasSeparator = YES;
    for (NSInteger i = 0; i < menu.numberOfItems;) {
        NSMenuItem *mi = [menu itemAtIndex:i];
        if (mi.isSeparatorItem && lastWasSeparator) { [menu removeItemAtIndex:i]; continue; }
        lastWasSeparator = mi.isSeparatorItem;
        i++;
    }
    while (menu.numberOfItems > 0 && [menu itemAtIndex:menu.numberOfItems - 1].isSeparatorItem)
        [menu removeItemAtIndex:menu.numberOfItems - 1];
}

- (void)runCommand:(NSMenuItem *)sender {
    if (_manager.is_empty()) return;
    try {
        _manager->execute_by_id((unsigned)sender.tag);
    } catch (...) {
        console::info("[ShellVanced] context menu command failed");
    }
}

@end

std::vector<std::pair<t_size, std::string>> SVPlaylistAddTargets(const std::string& exclude) {
    std::vector<std::pair<t_size, std::string>> out;
    const auto names = SVPlaylistNames();
    for (size_t i = 0; i < names.size(); ++i) {
        if (names[i] == shellcore::kNowPlayingPlaylistName || names[i] == exclude) continue;
        out.emplace_back(i, names[i]);
    }
    return out;
}

std::string SVPlaylistUniqueNewName() {
    const auto names = SVPlaylistNames();
    const std::set<std::string> used(names.begin(), names.end());
    std::string name = "New Playlist";
    for (int n = 2; used.count(name); n++) name = "New Playlist (" + std::to_string(n) + ")";
    return name;
}

#pragma mark - Row context menu

namespace {
// "%album artist%" and "%album%" (empty when missing).
void SVPlaylistAlbumInfo(const metadb_handle_ptr &h, std::string &artist, std::string &album) {
    static titleformat_object::ptr script;
    if (script.is_empty()) titleformat_compiler::get()->compile_safe_ex(script, "[%album artist%]$char(1)[%album%]");
    pfc::string8 out;
    h->format_title(nullptr, out, script, nullptr);
    std::string parts[2];
    size_t field = 0;
    for (const char *p = out.c_str(); *p; p++) {
        if (*p == '\x01') { if (++field > 1) break; }
        else parts[field].push_back(*p);
    }
    artist = parts[0];
    album = parts[1];
}
} // namespace

bool SVPlaylistEditAllowed(t_size idx, t_uint32 filter) {
    auto pm = playlist_manager::get();
    if (pm->playlist_lock_is_present(idx) && (pm->playlist_lock_get_filter_mask(idx) & filter)) {
        NSBeep();
        return false;
    }
    return true;
}

@interface SVPlaylistRowMenu () <NSMenuDelegate>
@end

// The album as AlbumViewVanced groups it ("%album%||%date%", artist = the one album artist or
// "Various Artists"), with every library track of that edition. The library is scanned off the
// main thread; a track outside the library falls back to this playlist's tracks of the album.
void SVResolveAlbumForTrack(const metadb_handle_ptr &clicked, metadb_handle_list fallbackPool,
                            void (^done)(NSDictionary<NSString *, id> *info)) {
    if (SVPlaylistPageIsShutDown()) return;
    // A streamed song: the Bandcamp album that lists it (there are no tags to group by).
    if (shellcore::isRemotePath(clicked->get_path())) {
        if (NSDictionary *album = SVRemoteAlbumContainingPath(SVToNS(clicked->get_path()))) {
            done(SVRemoteAlbumInfo(album));   // no paths when some songs are local: the page finds the whole album
            return;
        }
    }
    titleformat_object::ptr groupScript, artistScript;
    std::string group, title, year, albumArtist;
    bool inLibrary = false;
    metadb_handle_list pool;   // the library, or fallbackPool when the track is not in it
    try {
        auto compiler = titleformat_compiler::get();
        titleformat_object::ptr titleScript, yearScript;
        compiler->compile_safe_ex(groupScript, "%album%||%date%");   // AlbumDataSource.mm's fields, unbracketed
        compiler->compile_safe_ex(artistScript, "%album artist%");
        compiler->compile_safe_ex(titleScript, "%album%");
        compiler->compile_safe_ex(yearScript, "%date%");
        pfc::string8 out;
        clicked->format_title(nullptr, out, groupScript, nullptr); group = out.c_str();
        clicked->format_title(nullptr, out, artistScript, nullptr); albumArtist = out.c_str();
        clicked->format_title(nullptr, out, titleScript, nullptr); title = out.c_str();
        clicked->format_title(nullptr, out, yearScript, nullptr); year = out.c_str();
        auto library = library_manager::get();
        inLibrary = library->is_item_in_library(clicked);
        if (inLibrary) library->get_all_items(pool);
        else pool = fallbackPool;
    } catch (...) { return; }

    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSMutableArray<NSString *> *paths = [NSMutableArray array];
        std::set<std::string> artists;
        try {
            pfc::string8 out;
            for (t_size i = 0; i < pool.get_count(); i++) {
                if ((i & 511) == 0 && SVPlaylistPageIsShutDown()) return;
                out.reset();
                pool[i]->format_title(nullptr, out, groupScript, nullptr);
                if (group != out.c_str()) continue;
                out.reset();
                pool[i]->format_title(nullptr, out, artistScript, nullptr);
                if (!inLibrary && albumArtist != out.c_str()) continue;   // playlist fallback: same album artist only
                artists.insert(out.c_str());
                [paths addObject:SVToNS(pool[i]->get_path())];
            }
        } catch (...) { [paths removeAllObjects]; artists.clear(); }
        if (paths.count == 0) [paths addObject:SVToNS(clicked->get_path())];
        // AlbumViewVanced's rule: several distinct album artists -> "Various Artists".
        const std::string artist = inLibrary && artists.size() > 1 ? std::string("Various Artists") : albumArtist;
        NSDictionary *info = @{
            @"key": SVToNS(artist + shellcore::kAlbumKeySeparator + title),
            @"title": SVToNS(title),
            @"artist": SVToNS(artist),
            @"year": SVToNS(year),   // full %date%, as the grid's card
            @"paths": paths,
        };
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!SVPlaylistPageIsShutDown()) done(info);
        });
    });
}

static NSString *SVPlaylistIndexedArtist(const metadb_handle_ptr &h, const std::string &albumArtist);

// A streamed song: the artists come from the service's dictionaries, the album artist first.
static NSString *SVRemoteArtistTarget(const metadb_handle_ptr &h) {
    NSString *path = SVToNS(h->get_path());
    NSDictionary *album = SVRemoteAlbumContainingPath(path);
    if (!album) return nil;
    SVArtistLibrary *lib = [SVArtistLibrary shared];
    NSString *albumArtist = [album[@"artist"] isKindOfClass:[NSString class]] ? album[@"artist"] : @"";
    if (albumArtist.length && !artistnames::isVariousArtists(SVToStd(albumArtist)) && [lib trackCountForArtist:albumArtist] > 0)
        return [lib listedNameForArtist:albumArtist];
    // A wishlist song: its artist has a page when the wishlist names them (no music in the library).
    if (albumArtist.length && !artistnames::isVariousArtists(SVToStd(albumArtist)) && SVWishlistAlbumContainingPath(path)) {
        const auto credit = artistnames::splitArtists(SVToStd(albumArtist));
        NSString *wished = credit.empty() ? nil : SVWishlistNameForArtist(SVToNS(credit.front()));
        if (wished) return wished;
    }
    NSString *trackArtist = nil;
    for (NSDictionary *track in [album[@"tracks"] isKindOfClass:[NSArray class]] ? album[@"tracks"] : @[]) {
        if ([track isKindOfClass:[NSDictionary class]] && [track[@"path"] isEqual:path] &&
            [track[@"artist"] isKindOfClass:[NSString class]]) { trackArtist = track[@"artist"]; break; }
    }
    const auto parts = artistnames::splitArtists(SVToStd(trackArtist ?: @""));
    if (parts.empty() || artistnames::isVariousArtists(parts[0])) return nil;
    NSString *first = SVToNS(parts[0]);
    return [lib listedNameForArtist:first];
}

NSString *SVArtistTargetForTrack(const metadb_handle_ptr &h) {
    try {
        if (shellcore::isRemotePath(h->get_path())) return SVRemoteArtistTarget(h);
        std::string artist, album;
        SVPlaylistAlbumInfo(h, artist, album);
        return SVPlaylistIndexedArtist(h, artist);
    } catch (...) { return nil; }
}

void SVShowInFinder(metadb_handle_list_cref handles) {
    NSMutableOrderedSet<NSURL *> *urls = [NSMutableOrderedSet orderedSet];   // subsongs share a file
    try {
        for (t_size i = 0; i < handles.get_count(); i++) {
            pfc::string8 native;
            if (!filesystem::g_get_native_path(handles[i]->get_path(), native)) continue;
            NSString *path = SVToNS(native.c_str());
            if ([[NSFileManager defaultManager] fileExistsAtPath:path]) [urls addObject:[NSURL fileURLWithPath:path]];
        }
    } catch (...) {
        console::info("[ShellVanced] show in Finder failed");
    }
    if (urls.count == 0) { NSBeep(); return; }
    [[NSWorkspace sharedWorkspace] activateFileViewerSelectingURLs:urls.array];
}

@implementation SVPlaylistRowMenu {
    SVPlaylistPicks _picks;
    metadb_handle_list _handles;   // == _picks.handles, captured when the menu opened
    SVPlaylistFoobarMenu *_foobarMenu;
    NSMenu *_moreMenu;             // filled from foobar2000's context menu when first opened
    BOOL _moreFilled;
    NSString *_artistTarget;       // Go to Artist: a name the artist index knows, nil = disabled
}

// %album artist% when the artist index has it; else the first artist of %artist% if indexed; else nil.
static NSString *SVPlaylistIndexedArtist(const metadb_handle_ptr &h, const std::string &albumArtist) {
    SVArtistLibrary *lib = [SVArtistLibrary shared];
    if (!albumArtist.empty() && !artistnames::isVariousArtists(albumArtist)) {
        NSString *name = SVToNS(albumArtist);
        if (NSString *listed = [lib listedNameForArtist:name]) return listed;   // the index folds case / accents itself
    }
    static titleformat_object::ptr script;
    if (script.is_empty()) titleformat_compiler::get()->compile_safe_ex(script, "[%artist%]");
    pfc::string8 out;
    h->format_title(nullptr, out, script, nullptr);
    const auto parts = artistnames::splitArtists(out.c_str());
    if (parts.empty() || artistnames::isVariousArtists(parts[0])) return nil;
    NSString *first = SVToNS(parts[0]);
    return [lib listedNameForArtist:first];
}

- (NSMenuItem *)addItem:(NSString *)title action:(SEL)action enabled:(BOOL)enabled to:(NSMenu *)menu {
    NSMenuItem *mi = [menu addItemWithTitle:title action:action keyEquivalent:@""];
    mi.target = self;
    mi.enabled = enabled;
    return mi;
}

- (void)fillMenu:(NSMenu *)menu picks:(const SVPlaylistPicks &)picks
    playlistName:(NSString *)playlistName canOpenAlbum:(BOOL)canOpenAlbum canOpenArtist:(BOOL)canOpenArtist {
    [menu removeAllItems];
    menu.autoenablesItems = NO;
    _picks = picks;
    _handles = picks.handles;
    _foobarMenu = nil;
    _moreMenu = nil;
    _moreFilled = NO;
    _artistTarget = nil;
    if (_handles.get_count() == 0) return;

    [self addItem:@"Play" action:@selector(play:) enabled:YES to:menu];
    [self addItem:@"Play Next" action:@selector(playNext:) enabled:YES to:menu];
    [self addItem:@"Add to Queue" action:@selector(addToQueue:) enabled:YES to:menu];
    [menu addItem:[NSMenuItem separatorItem]];
    [self addItem:@"Remove from Playlist" action:@selector(remove:) enabled:YES to:menu];

    NSMenu *targets = [[NSMenu alloc] initWithTitle:@"Add to Playlist"];
    targets.autoenablesItems = NO;
    [self addItem:@"New Playlist…" action:@selector(addToNewPlaylist:) enabled:YES to:targets];
    const auto others = SVPlaylistAddTargets(SVToStd(playlistName));
    if (!others.empty()) [targets addItem:[NSMenuItem separatorItem]];
    for (const auto &t : others) {
        NSMenuItem *mi = [self addItem:SVToNS(t.second) action:@selector(addToPlaylist:) enabled:YES to:targets];
        mi.representedObject = SVToNS(t.second);
        mi.tag = (NSInteger)t.first;
    }
    [menu addItemWithTitle:@"Add to Playlist" action:nil keyEquivalent:@""].submenu = targets;
    [menu addItem:[NSMenuItem separatorItem]];

    std::string artist, album;
    BOOL streamed = NO;
    try {
        streamed = shellcore::isRemotePath(_handles[0]->get_path());
        if (streamed) {
            // No tags: the Bandcamp album listing the song stands in for %album%.
            if (SVRemoteAlbumContainingPath(SVToNS(_handles[0]->get_path()))) album = "streamed";
            if (canOpenArtist) _artistTarget = SVRemoteArtistTarget(_handles[0]);
        } else {
            SVPlaylistAlbumInfo(_handles[0], artist, album);
            if (canOpenArtist) _artistTarget = SVPlaylistIndexedArtist(_handles[0], artist);
        }
    } catch (...) {}
    [self addItem:@"Go to Album" action:@selector(goToAlbum:)
          enabled:canOpenAlbum && _handles.get_count() == 1 && !album.empty() to:menu];
    [self addItem:@"Go to Artist" action:@selector(goToArtist:) enabled:_artistTarget != nil to:menu];
    [self addItem:@"Show in Finder" action:@selector(showInFinder:) enabled:!SVAllHandlesRemote(_handles) to:menu];
    [menu addItem:[NSMenuItem separatorItem]];

    // foobar2000's menu is built only when the submenu opens (menuNeedsUpdate:).
    _moreMenu = [[NSMenu alloc] initWithTitle:@"More"];
    _moreMenu.autoenablesItems = NO;
    _moreMenu.delegate = self;
    [self addItem:@"Loading…" action:nil enabled:NO to:_moreMenu];
    [menu addItemWithTitle:@"More" action:nil keyEquivalent:@""].submenu = _moreMenu;
}

- (void)menuNeedsUpdate:(NSMenu *)menu {
    if (menu != _moreMenu || _moreFilled) return;
    _moreFilled = YES;
    [menu removeAllItems];
    _foobarMenu = [[SVPlaylistFoobarMenu alloc] init];
    if (SVPlaylistPageIsShutDown() || ![_foobarMenu fillMenu:menu forHandles:_handles])
        [self addItem:@"No Commands" action:nil enabled:NO to:menu];
}

// Key equivalents never build foobar2000's menu.
- (BOOL)menuHasKeyEquivalent:(NSMenu *)menu forEvent:(NSEvent *)event target:(id *)target action:(SEL *)action {
    return NO;
}

- (void)play:(id)sender { if (!_picks.items.empty() && self.onPlay) self.onPlay(_picks); }
- (void)remove:(id)sender { if (!_picks.items.empty() && self.onRemove) self.onRemove(_picks); }

- (void)queueNext:(BOOL)next {
    if (_handles.get_count() == 0) return;
    try {
        if (next) upnext::fb::playNext(_handles);
        else upnext::fb::addToQueue(_handles);
    } catch (...) {
        console::info("[ShellVanced] queue playlist tracks failed");
    }
}
- (void)playNext:(id)sender { [self queueNext:YES]; }
- (void)addToQueue:(id)sender { [self queueNext:NO]; }

- (void)appendToPlaylist:(t_size)idx {
    if (idx == pfc_infinite || _handles.get_count() == 0 || !SVPlaylistEditAllowed(idx, playlist_lock::filter_add)) return;
    auto pm = playlist_manager::get();
    pm->playlist_undo_backup(idx);
    pm->playlist_insert_items(idx, pm->playlist_get_item_count(idx), _handles, pfc::bit_array_false());
}

- (void)addToPlaylist:(NSMenuItem *)sender {
    try {   // by name: playlists may have moved while the menu was open
        [self appendToPlaylist:SVFindPlaylistExact(SVToStd(sender.representedObject), (t_size)sender.tag)];
    } catch (...) {
        console::info("[ShellVanced] add to playlist failed");
    }
}

- (void)addToNewPlaylist:(id)sender {
    try {
        const std::string name = SVPlaylistUniqueNewName();
        // create_playlist does not change the active playlist.
        [self appendToPlaylist:playlist_manager::get()->create_playlist(name.c_str(), name.size(), pfc_infinite)];
    } catch (...) {
        console::info("[ShellVanced] new playlist failed");
    }
}

- (void)goToAlbum:(id)sender {
    if (_handles.get_count() != 1 || !self.onOpenAlbum) return;
    metadb_handle_list pool;
    if (self.playlistItems) pool = self.playlistItems();
    __weak SVPlaylistRowMenu *weakSelf = self;
    SVResolveAlbumForTrack(_handles[0], pool, ^(NSDictionary *info) {
        SVPlaylistRowMenu *s = weakSelf;
        if (s && s.onOpenAlbum) s.onOpenAlbum(info);
    });
}

- (void)showInFinder:(id)sender { SVShowInFinder(_handles); }

- (void)goToArtist:(id)sender {
    if (_artistTarget && self.onOpenArtist) self.onOpenArtist(_artistTarget);
}

@end
