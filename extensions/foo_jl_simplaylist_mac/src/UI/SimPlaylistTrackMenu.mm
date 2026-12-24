//
//  SimPlaylistTrackMenu.mm
//  foo_simplaylist_mac
//
//  See SimPlaylistTrackMenu.h. The sections below moved from SimPlaylistContextMenu.mm.
//

#import "SimPlaylistTrackMenu.h"

@implementation SimPlaylistGoToTag

- (instancetype)initWithTitle:(NSString *)title kind:(BrowserLinks::LinkKind)kind value:(NSString *)value {
    self = [super init];
    if (self) {
        _title = [title copy];
        _kind = kind;
        _value = [value copy];
    }
    return self;
}

@end

@implementation SimPlaylistSourceItem

- (instancetype)initWithTitle:(NSString *)title
                     provider:(NSString *)provider
                     relation:(SourceRelations::Relation)relation
                      enabled:(BOOL)enabled {
    self = [super init];
    if (self) {
        _title = [title copy];
        _provider = [provider copy];
        _relation = relation;
        _enabled = enabled;
    }
    return self;
}

@end

@implementation SimPlaylistTrackMenu

+ (NSMenu *)menuWithSource:(id<SimPlaylistTrackMenuSource>)source
             selectedCount:(NSUInteger)selectedCount
              hostCommands:(void(NS_NOESCAPE ^)(NSMenu *menu))hostCommands {
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@""];
    [menu setAutoenablesItems:NO];

    [self appendGoToSectionToMenu:menu source:source selectedCount:selectedCount];

    [self appendBrowsingSectionToMenu:menu source:source];

    [self appendReloadSectionToMenu:menu source:source];

    [self appendSortAndStyleSectionToMenu:menu source:source selectedCount:selectedCount];

    // The host's commands, then the decorator providers' actions (e.g. intake propose/approve).
    hostCommands(menu);

    [self appendFocusPlayingNowItemToMenu:menu source:source];
    return menu;
}

// S43, K6: the clicked track's album and artist, each left out with no title, and under each the same at the track's own
// source (S51); its year, BPM and genres in one submenu (S48), so that they take one line however many there are; its
// source's radio (S50) when the menu is for that track alone; and a separator after whichever there is.
+ (void)appendGoToSectionToMenu:(NSMenu *)menu
                         source:(id<SimPlaylistTrackMenuSource>)source
                  selectedCount:(NSUInteger)selectedCount {
    NSString *album = [source trackMenuGoToAlbumTitle];
    NSString *artist = [source trackMenuGoToArtistTitle];
    NSArray<SimPlaylistSourceItem *> *offered = [source trackMenuSourceItems];
    if (album) {
        NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:album action:@selector(goToAlbumClicked:) keyEquivalent:@""];
        item.target = source;
        [menu addItem:item];
    }
    [self appendSourceItemsOf:SourceRelations::Relation::Album from:offered toMenu:menu source:source];
    if (artist) {
        NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:artist action:@selector(goToArtistClicked:) keyEquivalent:@""];
        item.target = source;
        [menu addItem:item];
    }
    [self appendSourceItemsOf:SourceRelations::Relation::Artist from:offered toMenu:menu source:source];
    NSArray<SimPlaylistGoToTag *> *tags = [source trackMenuGoToTags];
    if (tags.count > 0) {
        NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:@"Go to" action:nil keyEquivalent:@""];
        item.submenu = [self goToMenuWithTags:tags source:source];
        [menu addItem:item];
    }
    if (selectedCount == 1) {
        [self appendSourceItemsOf:SourceRelations::Relation::Radio from:offered toMenu:menu source:source];
    }
    if (menu.numberOfItems > 0) [menu addItem:[NSMenuItem separatorItem]];  // this section is the menu's first
}

+ (void)appendSourceItemsOf:(SourceRelations::Relation)relation
                       from:(NSArray<SimPlaylistSourceItem *> *)items
                     toMenu:(NSMenu *)menu
                     source:(id<SimPlaylistTrackMenuSource>)source {
    for (SimPlaylistSourceItem *offered in items) {
        if (offered.relation != relation) continue;
        NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:offered.title
                                                      action:@selector(goToSourceClicked:)
                                               keyEquivalent:@""];
        item.target = source;
        item.representedObject = offered;
        item.enabled = offered.enabled;
        [menu addItem:item];
    }
}

// The year and the BPM, a separator, the genres.
+ (NSMenu *)goToMenuWithTags:(NSArray<SimPlaylistGoToTag *> *)tags source:(id<SimPlaylistTrackMenuSource>)source {
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@"Go to"];
    menu.autoenablesItems = NO;
    BOOL genres = NO;
    for (SimPlaylistGoToTag *tag in tags) {
        const BOOL genre = tag.kind == BrowserLinks::LinkKind::Genre;
        if (genre && !genres && menu.numberOfItems > 0) [menu addItem:[NSMenuItem separatorItem]];
        genres = genre;
        NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:tag.title action:@selector(goToTagClicked:) keyEquivalent:@""];
        item.target = source;
        item.representedObject = tag;
        [menu addItem:item];
    }
    return menu;
}

// W16, K14: Show in Browser, with Browsing on, in any panel but the Browser's, and a separator. Its key is the view's
// Option+Return, shown here; the item takes it only while the menu is open. Nothing with Browsing off.
+ (void)appendBrowsingSectionToMenu:(NSMenu *)menu source:(id<SimPlaylistTrackMenuSource>)source {
    if (![source trackMenuShowsShowInBrowser]) return;
    NSMenuItem *showItem = [[NSMenuItem alloc] initWithTitle:@"Show in Browser"
                                                      action:@selector(showInBrowserClicked:)
                                               keyEquivalent:@"\r"];
    showItem.keyEquivalentModifierMask = NSEventModifierFlagOption;
    showItem.target = source;
    [menu addItem:showItem];
    [menu addItem:[NSMenuItem separatorItem]];
}

// Shared context-menu preamble (v2 and v1 builders): the "Reload Info" item,
// progress rows for in-flight reload operations, and a trailing separator.
// Completed operations are compacted out before display (the source's).
+ (void)appendReloadSectionToMenu:(NSMenu *)menu source:(id<SimPlaylistTrackMenuSource>)source {
    NSMenuItem *reloadItem = [[NSMenuItem alloc] initWithTitle:@"Reload Info"
                                                        action:@selector(reloadInfoClicked:)
                                                 keyEquivalent:@""];
    reloadItem.target = source;
    [menu addItem:reloadItem];

    // "Remove" - deletes the selected tracks from the playlist, matching the
    // native playlist UI and foobar2000's "Edit / Selection / Remove" command.
    // Left out of the Browser's, which gives up no track (S43, K1).
    if ([source trackMenuShowsRemove]) {
        NSMenuItem *removeItem = [[NSMenuItem alloc] initWithTitle:@"Remove"
                                                            action:@selector(removeSelectedTracksClicked:)
                                                     keyEquivalent:@""];
        removeItem.target = source;
        [menu addItem:removeItem];
    }

    // Show progress for any active reload operations
    for (NSString *progressText in [source trackMenuReloadProgressTitles]) {
        NSMenuItem *progressItem = [[NSMenuItem alloc] initWithTitle:progressText
                                                              action:nil
                                                       keyEquivalent:@""];
        progressItem.enabled = NO;  // Non-selectable
        [menu addItem:progressItem];
    }

    [menu addItem:[NSMenuItem separatorItem]];
}

#pragma mark - Sort submenu

// The Sort submenu (GitHub issue #20) sorts through the documented
// playlist_manager API rather than proxying the host's own Sort commands.
//
// The host does register Sort under edit_part2_sort and
// edit_part2_selection_sort, as one dynamic mainmenu command per group that
// expands to exactly these eight entries. But it reports every entry disabled
// unless its own playlist view is the context: a startup dump with foobar2000
// frontmost and an ordinary unlocked 8,732-item playlist active showed all of
// them — and Remove duplicates — flagged disabled. SimPlaylist can never be
// that context, so a proxied submenu is permanently greyed out, and executing
// entries the host marks disabled would rely on undocumented behaviour.
//
// Labels and order match the host's menu, plus disc-and-track first. The field sorts use the field the
// label names; each entry runs through the panel's PlaylistCommands (SimPlaylistContextMenu's
// -sortMenuItemClicked:): a null pattern is the SDK's randomize, and Reverse is planned by the tested
// simplaylist::planReverse.

+ (NSMenuItem *)sortItemWithTitle:(NSString *)title
                           action:(NSInteger)action
                          pattern:(nullable NSString *)pattern
                    selectionOnly:(BOOL)selectionOnly
                          enabled:(BOOL)enabled
                           source:(id<SimPlaylistTrackMenuSource>)source {
    NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:title
                                                  action:@selector(sortMenuItemClicked:)
                                           keyEquivalent:@""];
    item.target = source;
    item.tag = action | (selectionOnly ? kSortSelectionOnlyFlag : 0);
    item.representedObject = pattern;
    item.enabled = enabled;
    return item;
}

// The Sort submenu, then the host's Display Style submenu (p6-design D180), then a separator: a section of the
// two, or of whichever there is.
+ (void)appendSortAndStyleSectionToMenu:(NSMenu *)menu
                                 source:(id<SimPlaylistTrackMenuSource>)source
                          selectedCount:(NSUInteger)selectedCount {
    NSMenuItem *sortItem = [self sortItemForSelectedCount:selectedCount source:source];
    NSMenuItem *styleItem = [source trackMenuDisplayStyleItem];
    if (sortItem) [menu addItem:sortItem];
    if (styleItem) [menu addItem:styleItem];
    if (sortItem || styleItem) [menu addItem:[NSMenuItem separatorItem]];
}

// With two or more tracks selected the user means "sort these", so the item
// reads "Sort Selection" and every entry acts on the selection only — the
// same split the host makes with its two Sort groups. Otherwise it sorts the
// whole playlist.
+ (nullable NSMenuItem *)sortItemForSelectedCount:(NSUInteger)selectedCount source:(id<SimPlaylistTrackMenuSource>)source {
    // Hidden with nothing to order; disabled under a lock that forbids reordering.
    const PlaylistSortMenu sortMenu = [source trackMenuSortMenu];
    if (sortMenu == PlaylistSortMenuHidden) return nil;

    const BOOL selectionOnly = (selectedCount > 1);
    const BOOL enabled = (sortMenu == PlaylistSortMenuEnabled);

    NSMenu *submenu = [[NSMenu alloc] initWithTitle:@"Sort"];
    [submenu setAutoenablesItems:NO];
    // First, and not in the host's menu: restoring an album's running order is
    // the sort people reach for most, and needs both fields. Zero-padded so
    // disc 10 follows disc 9 and a missing disc number sorts as disc 0; ties
    // keep their order. Across several albums it interleaves them, as the
    // host's track-number sort does — it is meant for one album's tracks.
    [submenu addItem:[self sortItemWithTitle:@"Sort by disc and track number" action:kSortActionPattern
                                     pattern:@"$num(%discnumber%,3)$num(%tracknumber%,4)"
                               selectionOnly:selectionOnly enabled:enabled source:source]];
    [submenu addItem:[self sortItemWithTitle:@"Sort by..." action:kSortActionPrompt
                                     pattern:nil selectionOnly:selectionOnly enabled:enabled source:source]];
    [submenu addItem:[self sortItemWithTitle:@"Randomize" action:kSortActionRandomize
                                     pattern:nil selectionOnly:selectionOnly enabled:enabled source:source]];
    [submenu addItem:[self sortItemWithTitle:@"Reverse" action:kSortActionReverse
                                     pattern:nil selectionOnly:selectionOnly enabled:enabled source:source]];
    static NSArray<NSArray<NSString *> *> *const kFieldSorts = @[
        @[@"Sort by album", @"%album%"],
        @[@"Sort by artist", @"%artist%"],
        @[@"Sort by file path", @"%path%"],
        @[@"Sort by title", @"%title%"],
        @[@"Sort by track number", @"%tracknumber%"],
    ];
    for (NSArray<NSString *> *entry in kFieldSorts) {
        [submenu addItem:[self sortItemWithTitle:entry[0] action:kSortActionPattern
                                         pattern:entry[1] selectionOnly:selectionOnly enabled:enabled source:source]];
    }

    // Named for what it will do, so sorting a selection is never a surprise
    // on a playlist too long to see all of.
    NSMenuItem *sortItem = [[NSMenuItem alloc] initWithTitle:(selectionOnly ? @"Sort Selection" : @"Sort")
                                                      action:nil
                                               keyEquivalent:@""];
    sortItem.submenu = submenu;
    return sortItem;
}

#pragma mark - Focus Playing Now

// Append the custom "Focus Playing Now" navigation item at the very bottom of
// the context menu (both the v2 and v1 menu builders call this last).
+ (void)appendFocusPlayingNowItemToMenu:(NSMenu *)menu source:(id<SimPlaylistTrackMenuSource>)source {
    [menu addItem:[NSMenuItem separatorItem]];

    NSMenuItem *focusItem = [[NSMenuItem alloc] initWithTitle:@"Focus Playing Now"
                                                       action:@selector(focusPlayingNowClicked:)
                                                keyEquivalent:@""];
    focusItem.target = source;

    // Enabled only while a track with a known playlist location is playing, and in a bound panel only while that's the
    // playlist it shows (the source says).
    focusItem.enabled = [source trackMenuFocusPlayingNowEnabled];

    [menu addItem:focusItem];
}

@end
