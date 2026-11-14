//
//  SimPlaylistContextMenu.mm
//  foo_simplaylist_mac
//
//  See SimPlaylistContextMenu.h. Moved from SimPlaylistController.
//

#import "SimPlaylistContextMenu.h"
#import "../Core/ConfigHelper.h"
#include "../Core/PlaylistActionPlan.h"
#import "../Core/ReorderPlanner.h"
#import "../Integration/DecorationCoordinator.h"
#include "../Integration/SDKGuard.h"
#include "../Integration/SdkPlaylistHost.h"

#include <SDK/menu_helpers.h>
#include <algorithm>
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

@interface SimPlaylistContextMenu () {
    __weak id<SimPlaylistContextMenuHost> _host;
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

- (instancetype)initWithHost:(id<SimPlaylistContextMenuHost>)host {
    self = [super init];
    if (self) {
        _host = host;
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

        // Build NSMenu from menu_tree_item
        NSMenu *menu = [[NSMenu alloc] initWithTitle:@""];
        [menu setAutoenablesItems:NO];

        [self appendReloadSectionToMenu:menu];

        [self appendSortSubmenuToMenu:menu selectedCount:handles.get_count()];

        [self buildNSMenu:menu fromMenuItem:root contextManager:_contextMenuManager];

        // Decorator provider actions (e.g. intake propose/approve)
        [_host.contextMenuDecorationCoordinator appendContextActionsToMenu:menu forHandles:_contextMenuHandles];

        [self appendFocusPlayingNowItemToMenu:menu];

        // Show menu
        NSPoint screenPoint = [view.window convertPointToScreen:[view convertPoint:point toView:nil]];
        [menu popUpMenuPositioningItem:nil atLocation:screenPoint inView:nil];
    });
}

- (void)showContextMenuWithManagerV1:(contextmenu_manager::ptr)cmm atPoint:(NSPoint)point inView:(NSView *)view {
    contextmenu_node *root = cmm->get_root();
    if (!root) return;

    NSMenu *menu = [[NSMenu alloc] initWithTitle:@""];
    [menu setAutoenablesItems:NO];

    [self appendReloadSectionToMenu:menu];

    // _contextMenuHandles was set by the caller before falling back here.
    [self appendSortSubmenuToMenu:menu selectedCount:_contextMenuHandles.get_count()];

    [self buildNSMenuFromNode:menu parentNode:root contextManager:cmm baseID:0];

    // Decorator provider actions (e.g. intake propose/approve)
    [_host.contextMenuDecorationCoordinator appendContextActionsToMenu:menu forHandles:_contextMenuHandles];

    [self appendFocusPlayingNowItemToMenu:menu];

    NSPoint screenPoint = [view.window convertPointToScreen:[view convertPoint:point toView:nil]];
    [menu popUpMenuPositioningItem:nil atLocation:screenPoint inView:nil];
}

// Shared context-menu preamble (v2 and v1 builders): the "Reload Info" item,
// progress rows for in-flight reload operations, and a trailing separator.
// Completed operations are compacted out before display.
- (void)appendReloadSectionToMenu:(NSMenu *)menu {
    NSMenuItem *reloadItem = [[NSMenuItem alloc] initWithTitle:@"Reload Info"
                                                        action:@selector(reloadInfoClicked:)
                                                 keyEquivalent:@""];
    reloadItem.target = self;
    [menu addItem:reloadItem];

    // "Remove" - deletes the selected tracks from the playlist, matching the
    // native playlist UI and foobar2000's "Edit / Selection / Remove" command.
    NSMenuItem *removeItem = [[NSMenuItem alloc] initWithTitle:@"Remove"
                                                       action:@selector(removeSelectedTracksClicked:)
                                                keyEquivalent:@""];
    removeItem.target = self;
    [menu addItem:removeItem];

    // Show progress for any active reload operations
    _reloadOperations.erase(
        std::remove_if(_reloadOperations.begin(), _reloadOperations.end(),
            [](const ReloadOperation& op) { return op.completed; }),
        _reloadOperations.end());

    for (size_t i = 0; i < _reloadOperations.size(); i++) {
        const auto& op = _reloadOperations[i];
        NSString *progressText = [NSString stringWithFormat:@"Reloading: %zu / %zu",
                                  op.processedCount, op.totalCount];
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
// label names; playlist_sort_by_format with a null pattern is the SDK's
// randomize; Reverse is planned by the tested simplaylist::planReverse.
enum : NSInteger {
    kSortActionPrompt = 1,   // "Sort by..." — ask for a title-formatting pattern
    kSortActionRandomize,
    kSortActionReverse,
    kSortActionPattern,      // representedObject holds the pattern
};

// Entries on menu items carry the action in the tag and "sort only the
// selection" in the high bit, so a click acts on what the menu was built for.
static const NSInteger kSortSelectionOnlyFlag = 1 << 16;

- (NSMenuItem *)sortItemWithTitle:(NSString *)title action:(NSInteger)action
                          pattern:(NSString *)pattern selectionOnly:(BOOL)selectionOnly
                          enabled:(BOOL)enabled {
    NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:title
                                                  action:@selector(sortMenuItemClicked:)
                                           keyEquivalent:@""];
    item.target = self;
    item.tag = action | (selectionOnly ? kSortSelectionOnlyFlag : 0);
    item.representedObject = pattern;
    item.enabled = enabled;
    return item;
}

// With two or more tracks selected the user means "sort these", so the item
// reads "Sort Selection" and every entry acts on the selection only — the
// same split the host makes with its two Sort groups. Otherwise it sorts the
// whole playlist.
- (void)appendSortSubmenuToMenu:(NSMenu *)menu selectedCount:(NSUInteger)selectedCount {
    t_size playlist;
    if (![_host contextMenuResolvePlaylist:&playlist]) return;
    auto pm = playlist_manager::get();
    if (pm->playlist_get_item_count(playlist) < 2) return;  // nothing to order

    const BOOL selectionOnly = (selectedCount > 1);
    // A lock that forbids reordering (for example an autoplaylist) makes every
    // entry a no-op, so show them disabled rather than fail silently.
    const BOOL enabled = simplaylist::lockAllows(simplaylist::lockMaskAt(playlist), simplaylist::LockFilter::Reorder);

    NSMenu *submenu = [[NSMenu alloc] initWithTitle:@"Sort"];
    [submenu setAutoenablesItems:NO];
    // First, and not in the host's menu: restoring an album's running order is
    // the sort people reach for most, and needs both fields. Zero-padded so
    // disc 10 follows disc 9 and a missing disc number sorts as disc 0; ties
    // keep their order. Across several albums it interleaves them, as the
    // host's track-number sort does — it is meant for one album's tracks.
    [submenu addItem:[self sortItemWithTitle:@"Sort by disc and track number" action:kSortActionPattern
                                     pattern:@"$num(%discnumber%,3)$num(%tracknumber%,4)"
                               selectionOnly:selectionOnly enabled:enabled]];
    [submenu addItem:[self sortItemWithTitle:@"Sort by..." action:kSortActionPrompt
                                     pattern:nil selectionOnly:selectionOnly enabled:enabled]];
    [submenu addItem:[self sortItemWithTitle:@"Randomize" action:kSortActionRandomize
                                     pattern:nil selectionOnly:selectionOnly enabled:enabled]];
    [submenu addItem:[self sortItemWithTitle:@"Reverse" action:kSortActionReverse
                                     pattern:nil selectionOnly:selectionOnly enabled:enabled]];
    static NSArray<NSArray<NSString *> *> *const kFieldSorts = @[
        @[@"Sort by album", @"%album%"],
        @[@"Sort by artist", @"%artist%"],
        @[@"Sort by file path", @"%path%"],
        @[@"Sort by title", @"%title%"],
        @[@"Sort by track number", @"%tracknumber%"],
    ];
    for (NSArray<NSString *> *entry in kFieldSorts) {
        [submenu addItem:[self sortItemWithTitle:entry[0] action:kSortActionPattern
                                         pattern:entry[1] selectionOnly:selectionOnly enabled:enabled]];
    }

    // Named for what it will do, so sorting a selection is never a surprise
    // on a playlist too long to see all of.
    NSMenuItem *sortItem = [[NSMenuItem alloc] initWithTitle:(selectionOnly ? @"Sort Selection" : @"Sort")
                                                      action:nil
                                               keyEquivalent:@""];
    sortItem.submenu = submenu;
    [menu addItem:sortItem];
    [menu addItem:[NSMenuItem separatorItem]];
}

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

    // Modal, so before resolving the playlist: the prompt spins the run loop,
    // during which the active playlist can change.
    if (action == kSortActionPrompt) {
        pattern = [self promptForSortPattern];
        if (!pattern) return;
    }

    t_size playlist;
    if (![_host contextMenuResolvePlaylist:&playlist]) return;

    simplaylist::runGuarded("Sort playlist", ^{
        auto pm = playlist_manager::get();
        // Each sort is one undoable step, like the host's own.
        pm->playlist_undo_backup(playlist);

        switch (action) {
            case kSortActionRandomize:
                // A null pattern is the SDK's documented randomize.
                pm->playlist_sort_by_format(playlist, nullptr, selectionOnly);
                break;
            case kSortActionReverse: {
                const t_size count = pm->playlist_get_item_count(playlist);
                std::vector<size_t> positions;
                if (selectionOnly) {
                    bit_array_bittable mask(count);
                    pm->playlist_get_selection_mask(playlist, mask);
                    for (t_size i = 0; i < count; i++) if (mask.get(i)) positions.push_back(i);
                } else {
                    positions.resize(count);
                    for (t_size i = 0; i < count; i++) positions[i] = i;
                }
                std::vector<size_t> order = simplaylist::planReverse(count, positions);
                pm->playlist_reorder_items(playlist, order.data(), order.size());
                break;
            }
            case kSortActionPrompt:
            case kSortActionPattern:
                if (pattern.length) {
                    pm->playlist_sort_by_format(playlist, pattern.UTF8String, selectionOnly);
                }
                break;
            default:
                break;
        }
    });
}

// Append the custom "Focus Playing Now" navigation item at the very bottom of
// the context menu (both the v2 and v1 menu builders call this last).
- (void)appendFocusPlayingNowItemToMenu:(NSMenu *)menu {
    [menu addItem:[NSMenuItem separatorItem]];

    NSMenuItem *focusItem = [[NSMenuItem alloc] initWithTitle:@"Focus Playing Now"
                                                       action:@selector(focusPlayingNowClicked:)
                                                keyEquivalent:@""];
    focusItem.target = self;

    // Enabled only while a track with a known playlist location is playing
    t_size playingPlaylist = SIZE_MAX, playingItem = SIZE_MAX;
    focusItem.enabled = playlist_manager::get()->get_playing_item_location(&playingPlaylist, &playingItem);

    [menu addItem:focusItem];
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
