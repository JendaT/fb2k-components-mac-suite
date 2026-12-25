//
//  SimPlaylistTrackMenu.mm
//  foo_simplaylist_mac
//
//  See SimPlaylistTrackMenu.h.
//

#import "SimPlaylistTrackMenu.h"
#include "../../../../shared/mac/Bridge.h"

using jl::ns, jl::str;
using simplaylist::TrackCommand;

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
    simplaylist::TrackMenuFacts facts;
    facts.tracks = selectedCount;
    if (NSString *title = [source trackMenuGoToAlbumTitle]) facts.album = str(title);
    if (NSString *title = [source trackMenuGoToArtistTitle]) facts.artist = str(title);
    NSArray<SimPlaylistSourceItem *> *sources = [source trackMenuSourceItems];
    for (SimPlaylistSourceItem *item in sources) facts.sources.push_back({str(item.title), str(item.provider), item.relation, item.enabled == YES});
    NSArray<SimPlaylistGoToTag *> *tags = [source trackMenuGoToTags];
    for (SimPlaylistGoToTag *tag in tags) facts.tags.push_back({str(tag.title), tag.kind, str(tag.value)});
    facts.showInBrowser = [source trackMenuShowsShowInBrowser];
    facts.remove = [source trackMenuShowsRemove];
    for (NSString *title in [source trackMenuReloadProgressTitles]) facts.reloads.push_back(str(title));
    facts.sort = (simplaylist::SortMenuState)[source trackMenuSortMenu];
    NSMenuItem *styleItem = [source trackMenuDisplayStyleItem];
    if (styleItem) facts.styles.emplace();  // the host's own item goes there

    NSMenu *menu = [[NSMenu alloc] initWithTitle:@""];
    menu.autoenablesItems = NO;
    for (const jl::MenuItem &item : simplaylist::trackMenu(facts)) {
        const TrackCommand command = (TrackCommand)item.id;
        if (command == TrackCommand::HostCommands) {
            hostCommands(menu);
        } else if (command == TrackCommand::StyleMenu) {
            [menu addItem:styleItem];
        } else {
            NSMenuItem *made = [self itemFor:item source:source sources:sources tags:tags];
            if (command == TrackCommand::FocusPlayingNow) made.enabled = [source trackMenuFocusPlayingNowEnabled];
            [menu addItem:made];
        }
    }
    return menu;
}

+ (NSMenuItem *)itemFor:(const jl::MenuItem &)item
                 source:(id<SimPlaylistTrackMenuSource>)source
                sources:(NSArray<SimPlaylistSourceItem *> *)sources
                   tags:(NSArray<SimPlaylistGoToTag *> *)tags {
    if (item.kind == jl::MenuItem::Kind::Separator) return [NSMenuItem separatorItem];
    NSMenuItem *made = [[NSMenuItem alloc] initWithTitle:ns(item.title) action:nil keyEquivalent:@""];
    made.enabled = item.enabled;
    if (item.kind == jl::MenuItem::Kind::Submenu) {
        NSMenu *submenu = [[NSMenu alloc] initWithTitle:(TrackCommand)item.id == TrackCommand::SortMenu ? @"Sort" : ns(item.title)];
        submenu.autoenablesItems = NO;
        for (const jl::MenuItem &child : item.children) [submenu addItem:[self itemFor:child source:source sources:sources tags:tags]];
        made.submenu = submenu;
        return made;
    }
    if (const auto sort = simplaylist::sortChoice(item.id)) {
        made.action = @selector(sortMenuItemClicked:);
        made.tag = (NSInteger)sort->entry->action | (sort->selectionOnly ? kSortSelectionOnlyFlag : 0);
        made.representedObject = sort->entry->pattern ? @(sort->entry->pattern) : nil;
    } else if (item.id >= simplaylist::kGoToTagId) {
        made.action = @selector(goToTagClicked:);
        made.representedObject = tags[(NSUInteger)(item.id - simplaylist::kGoToTagId)];
    } else if (item.id >= simplaylist::kSourceItemId) {
        made.action = @selector(goToSourceClicked:);
        made.representedObject = sources[(NSUInteger)(item.id - simplaylist::kSourceItemId)];
    } else {
        made.action = [self actionOf:(TrackCommand)item.id];
    }
    if (made.action) made.target = source;
    if ((TrackCommand)item.id == TrackCommand::ShowInBrowser) {
        // The view's own key (W16), shown here; the item takes it only while the menu is open.
        made.keyEquivalent = @"\r";
        made.keyEquivalentModifierMask = NSEventModifierFlagOption;
    }
    return made;
}

+ (nullable SEL)actionOf:(TrackCommand)command {
    switch (command) {
        case TrackCommand::GoToAlbum: return @selector(goToAlbumClicked:);
        case TrackCommand::GoToArtist: return @selector(goToArtistClicked:);
        case TrackCommand::ShowInBrowser: return @selector(showInBrowserClicked:);
        case TrackCommand::ReloadInfo: return @selector(reloadInfoClicked:);
        case TrackCommand::Remove: return @selector(removeSelectedTracksClicked:);
        case TrackCommand::FocusPlayingNow: return @selector(focusPlayingNowClicked:);
        case TrackCommand::None:
        case TrackCommand::GoToMenu:
        case TrackCommand::SortMenu:
        case TrackCommand::StyleMenu:
        case TrackCommand::HostCommands: break;
    }
    return nil;
}

@end
