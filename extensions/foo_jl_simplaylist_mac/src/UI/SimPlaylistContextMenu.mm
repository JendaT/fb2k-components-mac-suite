//
//  SimPlaylistContextMenu.mm
//  foo_simplaylist_mac
//
//  See SimPlaylistContextMenu.h. Moved from SimPlaylistController.
//

#import "SimPlaylistContextMenu.h"
#import "SimPlaylistTrackMenu.h"
#import "../Core/ConfigHelper.h"
#import "../Core/PlaylistCommands.h"
#include "../Core/RowsRating.h"
#import "../Integration/DecorationCoordinator.h"
#include "../Integration/SDKGuard.h"

#include <SDK/menu_helpers.h>
#include <algorithm>
#include <cctype>
#include <optional>
#include <string>
#include <vector>

// Track reload operations for progress display. Identified by a monotonic ID,
// not by position: completed entries are compacted out whenever the context
// menu is built, which shifts every index after them.
struct ReloadOperation {
    uint64_t opID;
    t_size totalCount;
    t_size processedCount;
    bool completed;
};

@interface SimPlaylistContextMenu () <SimPlaylistTrackMenuSource> {
    __weak id<SimPlaylistContextMenuHost> _host;
    __weak PlaylistCommands *_commands;
    // Context menu manager - must be stored for execute_by_id to work
    contextmenu_manager_v2::ptr _contextMenuManager;
    contextmenu_manager::ptr _contextMenuManagerV1;
    // Store handles for custom menu actions (Reload Info)
    metadb_handle_list _contextMenuHandles;
    // Active reload operations for progress tracking
    std::vector<ReloadOperation> _reloadOperations;
}
@end

@implementation SimPlaylistContextMenu

- (instancetype)initWithHost:(id<SimPlaylistContextMenuHost>)host commands:(PlaylistCommands *)commands {
    self = [super init];
    if (self) {
        _host = host;
        _commands = commands;
    }
    return self;
}

- (void)showForHandles:(metadb_handle_list_cref)handles atPoint:(NSPoint)point inView:(NSView *)view {
    simplaylist::runGuarded("Context menu build", ^{
        // Clear previous managers
        _contextMenuManager.release();
        _contextMenuManagerV1.release();

        // Store handles for custom menu actions
        _contextMenuHandles = handles;

        // Create context menu manager
        auto cmm = contextmenu_manager_v2::tryGet();
        if (!cmm.is_valid()) {
            // Fall back to v1
            _contextMenuManagerV1 = contextmenu_manager::g_create();
            _contextMenuManagerV1->init_context(handles, 0);
            [self showContextMenuWithManagerV1:_contextMenuManagerV1 atPoint:point inView:view];
            return;
        }

        // Store for use in click handler
        _contextMenuManager = cmm;
        _contextMenuManager->init_context(handles, 0);
        menu_tree_item::ptr root = _contextMenuManager->build_menu();

        if (!root.is_valid()) return;

        // Build NSMenu: SimPlaylist's own items around the host's, from menu_tree_item (SimPlaylistTrackMenu.h)
        NSMenu *menu = [SimPlaylistTrackMenu menuWithSource:self
                                              selectedCount:handles.get_count()
                                               hostCommands:^(NSMenu *into) {
            [self buildNSMenu:into fromMenuItem:root contextManager:_contextMenuManager];

            // Decorator provider actions (e.g. intake propose/approve)
            [_host.contextMenuDecorationCoordinator appendContextActionsToMenu:into forHandles:_contextMenuHandles];
        }];

        // Show menu
        NSPoint screenPoint = [view.window convertPointToScreen:[view convertPoint:point toView:nil]];
        [menu popUpMenuPositioningItem:nil atLocation:screenPoint inView:nil];
    });
}

// The track menu as plain data, from either manager: a submenu or a command, its name and command id, and what's in it.
struct MenuNode {
    std::string name;
    bool submenu = false;
    unsigned id = 0;
    std::vector<MenuNode> kids;
};

static void buildNodes(menu_tree_item::ptr item, MenuNode &out) {
    for (size_t i = 0; i < item->childCount(); i++) {
        menu_tree_item::ptr child = item->childAt(i);
        MenuNode node;
        node.name = child->name() ?: "";
        if (child->type() == menu_tree_item::itemSubmenu) {
            node.submenu = true;
            buildNodes(child, node);
        } else if (child->type() == menu_tree_item::itemCommand) {
            node.id = child->commandID();
        } else {
            continue;  // a separator
        }
        out.kids.push_back(std::move(node));
    }
}

static void buildNodesV1(contextmenu_node *parent, MenuNode &out) {
    for (t_size i = 0; i < parent->get_num_children(); i++) {
        contextmenu_node *child = parent->get_child(i);
        MenuNode node;
        node.name = child->get_name() ?: "";
        if (child->get_type() == contextmenu_item_node::TYPE_POPUP) {
            node.submenu = true;
            buildNodesV1(child, node);
        } else if (child->get_type() == contextmenu_item_node::TYPE_COMMAND) {
            node.id = (unsigned)child->get_id();
        } else {
            continue;
        }
        out.kids.push_back(std::move(node));
    }
}

// A Rating menu found: the group (the submenu of one of the two components it sits in, else empty), and its commands.
struct RatingMenu {
    std::string group;
    std::vector<std::string> names;
    std::vector<unsigned> ids;
};

static RatingMenu commandsOf(const MenuNode &submenu, const std::string &group) {
    RatingMenu menu;
    menu.group = group;
    for (const MenuNode &kid : submenu.kids) {
        if (kid.submenu) continue;
        menu.names.push_back(kid.name);
        menu.ids.push_back(kid.id);
    }
    return menu;
}

// Every Rating menu in the tree: a submenu named Rating (anywhere), with the group of the component it is in. A component's
// group with no Rating submenu has its own commands taken as the rating's, for a version that lists them there ("Rate 4").
static void collectRatingMenus(const MenuNode &node, const std::string &group, std::vector<RatingMenu> &out) {
    for (const MenuNode &kid : node.kids) {
        if (!kid.submenu) continue;
        if (simplaylist::isRatingMenuName(kid.name)) {
            RatingMenu menu = commandsOf(kid, group);
            if (!menu.ids.empty()) out.push_back(std::move(menu));
            continue;
        }
        const bool known = simplaylist::ratingProviderOfGroup(kid.name) != simplaylist::RatingProvider::None;
        const size_t before = out.size();
        collectRatingMenus(kid, known ? kid.name : group, out);
        if (known && out.size() == before) {
            RatingMenu menu = commandsOf(kid, kid.name);
            if (!menu.ids.empty()) out.push_back(std::move(menu));
        }
    }
}

// The commands directly in foo_ultimate_playcount's group ("Love", "Unlove", ...).
static bool findUltimateCommands(const MenuNode &node, RatingMenu &out) {
    for (const MenuNode &kid : node.kids) {
        if (!kid.submenu) continue;
        if (simplaylist::ratingProviderOfGroup(kid.name) == simplaylist::RatingProvider::UltimatePlaycount) {
            out = commandsOf(kid, kid.name);
            return true;
        }
        if (findUltimateCommands(kid, out)) return true;
    }
    return false;
}

// What the tree holds that bears on ratings, for the console when a rating can't be set: every submenu on the way to a
// name with "rating", "playcount", "statistics", "ultimate" or "love" in it, with its commands. Paths read "A > B".
static void logRatingRelevantMenu(const MenuNode &node, const std::string &path, int depth) {
    for (const MenuNode &kid : node.kids) {
        if (!kid.submenu) continue;
        std::string lowered;
        for (char c : kid.name) lowered += (char)std::tolower((unsigned char)c);
        const bool relevant = lowered.find("rating") != std::string::npos || lowered.find("playcount") != std::string::npos ||
                              lowered.find("statistics") != std::string::npos || lowered.find("ultimate") != std::string::npos ||
                              lowered.find("love") != std::string::npos;
        const std::string here = path.empty() ? kid.name : path + " > " + kid.name;
        if (relevant) {
            std::string names;
            for (const MenuNode &sub : kid.kids) names += (names.empty() ? "" : " | ") + (sub.submenu ? "[" + sub.name + "]" : sub.name);
            FB2K_console_formatter() << "[SimPlaylist]   menu \"" << here.c_str() << "\": " << names.c_str();
        }
        if (depth < 4) logRatingRelevantMenu(kid, here, depth + 1);
    }
}

// The track menu of these tracks as data, from whichever manager there is. The manager is kept for executing a command by id.
struct TrackMenu {
    contextmenu_manager_v2::ptr v2;
    contextmenu_manager::ptr v1;
    MenuNode root;
    void execute(unsigned id) {
        if (v2.is_valid()) {
            v2->execute_by_id(id);
        } else if (v1.is_valid()) {
            v1->execute_by_id(id);
        }
    }
};

static void buildTrackMenu(metadb_handle_list_cref handles, TrackMenu &menu) {
    menu.v2 = contextmenu_manager_v2::tryGet();
    if (menu.v2.is_valid()) {
        menu.v2->init_context(handles, 0);
        menu_tree_item::ptr root = menu.v2->build_menu();
        if (root.is_valid()) buildNodes(root, menu.root);
    } else {
        menu.v1 = contextmenu_manager::g_create();
        menu.v1->init_context(handles, 0);
        contextmenu_node *root = menu.v1->get_root();
        if (root) buildNodesV1(root, menu.root);
    }
}

// Finds the Rating menus of foo_playcount ("Playback Statistics") and foo_ultimate_playcount ("Ultimate Playcount") in the
// track menu of these tracks, one each, and runs the command of each for this rating. Those components have no API for
// ratings, and a file's tags are never written from here: their own commands are the way in, and a component that is not
// enabled has no menu to find. Returns how many components were reached. When none was, the console says what the menu held.
- (NSUInteger)setRating:(int)rating forHandles:(metadb_handle_list_cref)handles {
    if (handles.get_count() == 0) return 0;
    __block NSUInteger reached = 0;
    simplaylist::runGuarded("Set rating", ^{
        TrackMenu menu;
        buildTrackMenu(handles, menu);
        std::vector<RatingMenu> found;
        collectRatingMenus(menu.root, std::string(), found);
        std::vector<std::string> groups;
        for (const RatingMenu &m : found) groups.push_back(m.group);
        for (const size_t at : simplaylist::ratingTargets(groups)) {
            const RatingMenu &m = found[at];
            const std::optional<size_t> item = simplaylist::ratingMenuItem(m.names, rating);
            if (!item) {
                FB2K_console_formatter() << "[SimPlaylist] No \"" << m.group.c_str() << "\" command for rating " << rating << "; its items are:";
                for (const std::string &name : m.names) FB2K_console_formatter() << "[SimPlaylist]   \"" << name.c_str() << "\"";
                continue;
            }
            menu.execute(m.ids[*item]);
            reached++;
        }
        if (reached == 0) {
            FB2K_console_formatter() << "[SimPlaylist] Rating " << rating << " not set: no Rating command of foo_playcount (Playback Statistics) or foo_ultimate_playcount (Ultimate Playcount) in the track menu. Rating menus found: " << (unsigned)found.size();
            for (const RatingMenu &m : found) FB2K_console_formatter() << "[SimPlaylist]   in group \"" << m.group.c_str() << "\": " << (unsigned)m.names.size() << " commands";
            logRatingRelevantMenu(menu.root, std::string(), 0);
        }
    });
    return reached;
}

- (BOOL)setLoved:(BOOL)loved forHandles:(metadb_handle_list_cref)handles {
    if (handles.get_count() == 0) return NO;
    __block BOOL done = NO;
    simplaylist::runGuarded("Set loved", ^{
        TrackMenu menu;
        buildTrackMenu(handles, menu);
        RatingMenu commands;
        findUltimateCommands(menu.root, commands);
        const std::optional<size_t> item = simplaylist::lovedMenuItem(commands.names, loved);
        if (!item) {
            FB2K_console_formatter() << "[SimPlaylist] No Ultimate Playcount " << (loved ? "Love" : "Unlove") << " command in the track menu"
                                     << (commands.names.empty() ? ": foo_ultimate_playcount isn't enabled" : "");
            logRatingRelevantMenu(menu.root, std::string(), 0);
            return;
        }
        menu.execute(commands.ids[*item]);
        done = YES;
    });
    return done;
}

- (void)showContextMenuWithManagerV1:(contextmenu_manager::ptr)cmm atPoint:(NSPoint)point inView:(NSView *)view {
    contextmenu_node *root = cmm->get_root();
    if (!root) return;

    // _contextMenuHandles was set by the caller before falling back here.
    NSMenu *menu = [SimPlaylistTrackMenu menuWithSource:self
                                          selectedCount:_contextMenuHandles.get_count()
                                           hostCommands:^(NSMenu *into) {
        [self buildNSMenuFromNode:into parentNode:root contextManager:cmm baseID:0];

        // Decorator provider actions (e.g. intake propose/approve)
        [_host.contextMenuDecorationCoordinator appendContextActionsToMenu:into forHandles:_contextMenuHandles];
    }];

    NSPoint screenPoint = [view.window convertPointToScreen:[view convertPoint:point toView:nil]];
    [menu popUpMenuPositioningItem:nil atLocation:screenPoint inView:nil];
}

#pragma mark - SimPlaylistTrackMenuSource

// W16: Show in Browser applies here (Browsing on, not the Browser); NO with Browsing off, with nothing read past the mode.
- (BOOL)trackMenuShowsShowInBrowser {
    return [_commands mayShowInBrowser];
}

// The rows for in-flight reload operations, completed operations compacted out first.
- (NSArray<NSString *> *)trackMenuReloadProgressTitles {
    _reloadOperations.erase(
        std::remove_if(_reloadOperations.begin(), _reloadOperations.end(),
            [](const ReloadOperation& op) { return op.completed; }),
        _reloadOperations.end());

    NSMutableArray<NSString *> *titles = [NSMutableArray arrayWithCapacity:_reloadOperations.size()];
    for (size_t i = 0; i < _reloadOperations.size(); i++) {
        const auto& op = _reloadOperations[i];
        NSString *progressText = [NSString stringWithFormat:@"Reloading: %zu / %zu",
                                  op.processedCount, op.totalCount];
        [titles addObject:progressText];
    }
    return titles;
}

// Hidden with nothing to order; disabled under a lock that forbids reordering.
- (PlaylistSortMenu)trackMenuSortMenu {
    return [_commands sortMenu];
}

- (nullable NSMenuItem *)trackMenuDisplayStyleItem {
    return [_host contextMenuDisplayStyleItem];
}

// Enabled only while a track with a known playlist location is playing, and in a bound panel only while that's the
// playlist it shows (the host says).
- (BOOL)trackMenuFocusPlayingNowEnabled {
    t_size playingPlaylist = SIZE_MAX, playingItem = SIZE_MAX;
    return playlist_manager::get()->get_playing_item_location(&playingPlaylist, &playingItem) &&
           [_host contextMenuMayFocusPlayingIn:playingPlaylist];
}

// The view's selection at the click into the router's Browser, as Option+Return shows it (W16).
- (void)showInBrowserClicked:(NSMenuItem *)sender {
    [_host contextMenuShowSelectionInBrowser];
}

#pragma mark - Sort submenu

// The Sort entries (SimPlaylistTrackMenu.mm builds them) run through the panel's PlaylistCommands.

// Ask for a title-formatting pattern, remembering the last one used.
// Returns nil if the user cancels or enters nothing.
- (nullable NSString *)promptForSortPattern {
    std::string last = simplaylist_config::getConfigString(simplaylist_config::kLastSortPattern, "");
    NSString *initial = [NSString stringWithUTF8String:last.c_str()] ?: @"";

    NSAlert *alert = [[NSAlert alloc] init];
    alert.messageText = @"Sort by";
    alert.informativeText = @"Title formatting pattern, for example %album artist% - %date% - %album%";
    [alert addButtonWithTitle:@"Sort"];
    [alert addButtonWithTitle:@"Cancel"];
    NSTextField *field = [[NSTextField alloc] initWithFrame:NSMakeRect(0, 0, 320, 24)];
    field.stringValue = initial.length ? initial : @"%artist%";
    alert.accessoryView = field;
    alert.window.initialFirstResponder = field;

    if ([alert runModal] != NSAlertFirstButtonReturn) return nil;
    NSString *pattern = [field.stringValue stringByTrimmingCharactersInSet:
                         [NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (pattern.length == 0) return nil;
    simplaylist_config::setConfigString(simplaylist_config::kLastSortPattern, pattern.UTF8String);
    return pattern;
}

- (void)sortMenuItemClicked:(NSMenuItem *)sender {
    const NSInteger action = sender.tag & ~kSortSelectionOnlyFlag;
    const bool selectionOnly = (sender.tag & kSortSelectionOnlyFlag) != 0;
    NSString *pattern = [sender.representedObject isKindOfClass:[NSString class]] ? sender.representedObject : nil;

    // Modal, so before the commands look up the playlist: the prompt spins the
    // run loop, during which the active playlist can change.
    if (action == kSortActionPrompt) {
        pattern = [self promptForSortPattern];
        if (!pattern) return;
    }

    // Each runs on the playlist on screen while it's the active one, with an
    // undo point first (PlaylistCommands).
    PlaylistCommands *commands = _commands;
    simplaylist::runGuarded("Sort playlist", ^{
        switch (action) {
            case kSortActionRandomize:
                [commands sortPattern:nil selectionOnly:selectionOnly];
                break;
            case kSortActionReverse:
                [commands reverseSelectionOnly:selectionOnly];
                break;
            case kSortActionPrompt:
            case kSortActionPattern:
                // Never nil here, which would randomize: an entry with no pattern sorts by none.
                [commands sortPattern:(pattern ?: @"") selectionOnly:selectionOnly];
                break;
            default:
                break;
        }
    });
}

// Select + focus the currently playing track and scroll it to the vertical
// center of the view, switching to its playlist first when necessary.
- (void)focusPlayingNowClicked:(id)sender {
    simplaylist::runGuarded("Focus playing now", ^{
        auto pm = playlist_manager::get();
        t_size playingPlaylist = SIZE_MAX, playingItem = SIZE_MAX;
        if (!pm->get_playing_item_location(&playingPlaylist, &playingItem)) return;
        if (playingPlaylist == SIZE_MAX || playingItem == SIZE_MAX) return;

        t_size count = pm->playlist_get_item_count(playingPlaylist);
        if (playingItem >= count) return;
        // As the menu was built: a bound panel's own playlist only, which may have stopped playing since.
        if (![_host contextMenuMayFocusPlayingIn:playingPlaylist]) return;

        // Focus + select the playing track (valid on non-active playlists too);
        // the playlist callbacks propagate this into the view.
        pm->playlist_set_focus_item(playingPlaylist, playingItem);
        bit_array_bittable selection(count);
        selection.set(playingItem, true);
        pm->playlist_set_selection(playingPlaylist, pfc::bit_array_true(), selection);

        [_host contextMenuCenterPlaylistIndex:(NSInteger)playingItem inPlaylist:playingPlaylist];
    });
}

- (void)buildNSMenu:(NSMenu *)menu fromMenuItem:(menu_tree_item::ptr)item contextManager:(contextmenu_manager_v2::ptr)cmm {
    for (size_t i = 0; i < item->childCount(); i++) {
        menu_tree_item::ptr child = item->childAt(i);

        switch (child->type()) {
            case menu_tree_item::itemSeparator: {
                [menu addItem:[NSMenuItem separatorItem]];
                break;
            }

            case menu_tree_item::itemCommand: {
                // nil on invalid UTF-8 — initWithTitle:nil would throw
                NSString *title = [NSString stringWithUTF8String:child->name()] ?: @"";
                NSMenuItem *menuItem = [[NSMenuItem alloc] initWithTitle:title
                                                                  action:@selector(contextMenuItemClicked:)
                                                           keyEquivalent:@""];
                menuItem.target = self;
                menuItem.tag = child->commandID();

                menu_flags_t flags = child->flags();
                menuItem.enabled = !(flags & menu_flags::disabled);
                menuItem.state = (flags & menu_flags::checked) ? NSControlStateValueOn : NSControlStateValueOff;

                [menu addItem:menuItem];
                break;
            }

            case menu_tree_item::itemSubmenu: {
                NSString *title = [NSString stringWithUTF8String:child->name()] ?: @"";
                NSMenuItem *submenuItem = [[NSMenuItem alloc] initWithTitle:title
                                                                     action:nil
                                                              keyEquivalent:@""];

                NSMenu *submenu = [[NSMenu alloc] initWithTitle:title];
                [submenu setAutoenablesItems:NO];
                [self buildNSMenu:submenu fromMenuItem:child contextManager:cmm];

                submenuItem.submenu = submenu;
                [menu addItem:submenuItem];
                break;
            }
        }
    }
}

- (void)buildNSMenuFromNode:(NSMenu *)menu parentNode:(contextmenu_node *)parent contextManager:(contextmenu_manager::ptr)cmm baseID:(int)baseID {
    for (t_size i = 0; i < parent->get_num_children(); i++) {
        contextmenu_node *child = parent->get_child(i);

        switch (child->get_type()) {
            case contextmenu_item_node::TYPE_SEPARATOR: {
                [menu addItem:[NSMenuItem separatorItem]];
                break;
            }

            case contextmenu_item_node::TYPE_COMMAND: {
                // nil on invalid UTF-8 — initWithTitle:nil would throw
                NSString *title = [NSString stringWithUTF8String:child->get_name()] ?: @"";
                NSMenuItem *menuItem = [[NSMenuItem alloc] initWithTitle:title
                                                                  action:@selector(contextMenuItemClickedV1:)
                                                           keyEquivalent:@""];
                menuItem.target = self;
                menuItem.tag = child->get_id();

                unsigned flags = child->get_display_flags();
                menuItem.enabled = !(flags & contextmenu_item_node::FLAG_DISABLED);
                menuItem.state = (flags & contextmenu_item_node::FLAG_CHECKED) ? NSControlStateValueOn : NSControlStateValueOff;

                [menu addItem:menuItem];
                break;
            }

            case contextmenu_item_node::TYPE_POPUP: {
                NSString *title = [NSString stringWithUTF8String:child->get_name()] ?: @"";
                NSMenuItem *submenuItem = [[NSMenuItem alloc] initWithTitle:title
                                                                     action:nil
                                                              keyEquivalent:@""];

                NSMenu *submenu = [[NSMenu alloc] initWithTitle:title];
                [submenu setAutoenablesItems:NO];
                [self buildNSMenuFromNode:submenu parentNode:child contextManager:cmm baseID:baseID];

                submenuItem.submenu = submenu;
                [menu addItem:submenuItem];
                break;
            }

            default:
                break;
        }
    }
}

- (void)contextMenuItemClicked:(NSMenuItem *)sender {
    // Execute using the stored contextmenu_manager_v2
    // The command ID is stored in the tag
    unsigned commandID = (unsigned)sender.tag;
    simplaylist::runGuarded("Context menu command", ^{
        if (_contextMenuManager.is_valid()) {
            _contextMenuManager->execute_by_id(commandID);
        }
    });
}

- (void)contextMenuItemClickedV1:(NSMenuItem *)sender {
    // Execute using the stored contextmenu_manager (v1)
    unsigned commandID = (unsigned)sender.tag;
    simplaylist::runGuarded("Context menu command", ^{
        if (_contextMenuManagerV1.is_valid()) {
            _contextMenuManagerV1->execute_by_id(commandID);
        }
    });
}

- (void)removeSelectedTracksClicked:(NSMenuItem *)sender {
    [_host contextMenuRemoveSelection];
}

- (void)reloadInfoClicked:(NSMenuItem *)sender {
    if (_contextMenuHandles.get_count() == 0) return;

    // Create a new reload operation to track progress. Main-thread only (menu
    // action), so the counter needs no synchronisation.
    static uint64_t sNextReloadOpID = 1;
    uint64_t opID = sNextReloadOpID++;
    _reloadOperations.push_back({
        .opID = opID,
        .totalCount = _contextMenuHandles.get_count(),
        .processedCount = 0,
        .completed = false
    });

    // Copy handles for the async operation
    metadb_handle_list handles = _contextMenuHandles;

    // Use async background reload - no modal dialog
    // The SDK doesn't provide per-item progress, so we mark complete when done
    __weak SimPlaylistContextMenu *weakSelf = self;

    // Create completion callback
    auto notify = fb2k::makeCompletionNotify([weakSelf, opID](unsigned status) {
        dispatch_async(dispatch_get_main_queue(), ^{
            SimPlaylistContextMenu *strongSelf = weakSelf;
            if (!strongSelf) return;
            for (auto &op : strongSelf->_reloadOperations) {
                if (op.opID != opID) continue;
                op.completed = true;
                op.processedCount = op.totalCount;
                break;
            }
        });
    });

    // Run in background with no modal UI
    metadb_io_v2::get()->load_info_async(
        handles,
        metadb_io::load_info_force,
        core_api::get_main_window(),
        metadb_io_v2::op_flag_background | metadb_io_v2::op_flag_delay_ui,
        notify
    );
}

@end
