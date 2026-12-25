//
//  PlaylistOrganizerController.mm
//  foo_plorg_mac
//
//  The panel: the tree's rows, menu, drags and editing. What they do is in core/plorg.
//

#import "PlaylistOrganizerController.h"
#import "LinkPickerController.h"
#import "LinkReviewController.h"
#import "PlorgNameCellView.h"
#import "PlorgOutlineView.h"
#import "PathMappingWindowController.h"
#import "StrawberryImportPreviewController.h"
#import "../Core/TreeModel.h"
#import "../Core/TreeNode.h"
#import "../Core/PlorgPathCodec.h"
#import "../Core/ConfigHelper.h"
#import "../Integration/LinkService.h"
#import "../Integration/PlorgLinkPaths.h"
#import "../Integration/PlorgPlaylistRoles.h"
#import <objc/runtime.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <sqlite3.h>

// For the drop log
#include "../fb2k_sdk.h"
#include "../../../../shared/jl_pasteboard.h"

#include "Bridge.h"
#include "MacPrompts.h"
#include "Services.h"
#include "common/Text.h"
#include "plorg/OrganizerMenu.h"
#include "plorg/PlaylistCheck.h"
#include "plorg/PlaylistImports.h"
#include "plorg/TreeCommands.h"
#include "plorg/TreeDrag.h"
#include "plorg/TreeLines.h"
#include "plorg/TreeRow.h"
#include "plorg/fb2k/FoobarPlaylists.h"

#include <map>
#include <memory>
#include <optional>
#include <string>
#include <vector>

using namespace jl::plorg;

static const char *kTreeNodeKey = "treeNode";

// Pasteboard type constants
static NSPasteboardType const PlorgNodePasteboardType = @"com.foobar2000.plorg.node";
static NSPasteboardType const SimPlaylistPasteboardType = @"com.foobar2000.simplaylist.rows";

// [plorg drop log] begin (temporary, revert before merge)
// What a drag brings, to find out why SimPlaylist's search results don't drop. Types only, no data and no
// location: reading types runs no file promise. In foobar2000's console and the system log.
static BOOL g_dropLogValidated = NO;
static void PlorgDropLog(NSString *line) {
    FB2K_console_formatter() << "[Plorg drop log] " << line.UTF8String;
    NSLog(@"[Plorg drop log] %@", line);
}
static NSString *PlorgDropLogTypes(id<NSDraggingInfo> info) {
    NSPasteboard *pb = info.draggingPasteboard;
    NSMutableArray<NSString *> *items = [NSMutableArray array];
    for (NSPasteboardItem *item in pb.pasteboardItems) [items addObject:[item.types componentsJoinedByString:@","]];
    return [NSString stringWithFormat:@"mask=%lu types=[%@] items=%lu [%@]", (unsigned long)info.draggingSourceOperationMask,
                                      [pb.types componentsJoinedByString:@","], (unsigned long)items.count,
                                      [items componentsJoinedByString:@" | "]];
}
// [plorg drop log] end

#pragma mark - Tree Lines Row View

@interface PlorgTreeLinesRowView : NSTableRowView
@property (nonatomic, weak) NSOutlineView *outlineView;
@property (nonatomic, weak) id item;
@end

@implementation PlorgTreeLinesRowView

- (void)drawBackgroundInRect:(NSRect)dirtyRect {
    [super drawBackgroundInRect:dirtyRect];
    [self drawTreeLinesInRect:dirtyRect];
}

- (void)drawTreeLinesInRect:(NSRect)dirtyRect {
    TreeNode *node = self.item;
    if (!self.outlineView || !node) return;
    const NSInteger row = [self.outlineView rowForItem:node];
    if (row < 0) return;

    NSInteger column = [self.outlineView columnWithIdentifier:@"NameColumn"];
    if (column == NSNotFound) column = 0;
    const NSRect cell = [self convertRect:[self.outlineView frameOfCellAtColumn:column row:row] fromView:self.outlineView];
    const TreeRowMetrics metrics{NSMinX(cell), self.outlineView.indentationPerLevel, self.bounds.size.height};

    // A medium gray that's visible on both light and dark backgrounds
    [[NSColor colorWithWhite:0.5 alpha:1.0] setStroke];
    for (const TreeLine &line : treeLines(*nodeOf(node), treeOf([TreeModel shared]).roots(), metrics)) {
        NSBezierPath *path = [NSBezierPath bezierPath];
        [path moveToPoint:jl::cg(line.from)];
        [path lineToPoint:jl::cg(line.to)];
        path.lineWidth = 1.0;
        [path stroke];
    }
}

@end

#pragma mark - The core

namespace {

std::vector<std::string> throughLink(const std::vector<std::string> &paths) {
    NSMutableArray<NSString *> *texts = [NSMutableArray arrayWithCapacity:paths.size()];
    for (const std::string &path : paths) [texts addObject:PlorgNameText(path)];
    return jl::strs(PlorgLinkPathsTranslate(texts));
}

void dropArrived(const std::string &name) {
    NSDictionary *info = @{@"foobarName": PlorgNameText(name)};
    dispatch_async(dispatch_get_main_queue(), ^{
        [[NSNotificationCenter defaultCenter] postNotificationName:@"PlorgPlaylistContentsChanged" object:nil userInfo:info];
    });
}

Organizer makeOrganizer(PlaylistTree &tree) {
    const std::shared_ptr<jl::Log> log = jl::fb2kx::makeConsoleLog("[Plorg]");
    return {.tree = tree,
            .playlists = makeFoobarPlaylists({.log = log, .stored = throughLink, .dropArrived = dropArrived}),
            .settings = plorg_config::sharedSettings(),
            .files = jl::makeFiles(),
            .log = log,
            .clock = jl::makeClock(),
            .calendar = jl::makeCalendar(),
            .prompts = jl::makePrompts({.place = jl::PromptOptions::Place::Modal}),
            .make = makeTreeNode,
            .profile = jl::str([NSHomeDirectory() stringByAppendingPathComponent:@"Library/foobar2000-v2"])};
}

// Never destroyed: an alert can still be open while foobar2000 quits.
PlaylistCheck &sharedCheck() {
    static Organizer &organizer = *new Organizer(makeOrganizer(treeOf([TreeModel shared])));
    static PlaylistCheck &check = *new PlaylistCheck(organizer);
    return check;
}

// The panel's part of core/plorg.
struct Panel {
    Panel(PlaylistTree &tree, TreeDrag::View view) : organizer(makeOrganizer(tree)), drag(organizer, jl::makeExecutor(), std::move(view)) {}

    Organizer organizer;
    TreeCommands commands{organizer};
    PlaylistImports imports{organizer};
    TreeDrag drag;
};

LinkedPlaylist linkedPlaylist(PlorgLinkInfo *link) {
    static_assert(static_cast<int>(LinkState::Suggested) == PlorgLinkStateSuggested);
    static_assert(static_cast<int>(LinkState::Broken) == PlorgLinkStateBroken);
    return {static_cast<LinkState>(link.state), jl::str(link.remoteName), jl::str(link.remotePath), jl::str(link.sentence)};
}

std::map<std::string, LinkedPlaylist> currentLinks() {
    std::map<std::string, LinkedPlaylist> out;
    for (PlorgLinkInfo *link in [PlorgLinkService shared].links) out.insert_or_assign(jl::str(link.playlistName), linkedPlaylist(link));
    return out;
}

std::map<std::string, PlaylistRole> currentRoles() {
    static_assert(static_cast<int>(PlaylistRole::Browser) == PlorgPlaylistRoleBrowser);
    static_assert(static_cast<int>(PlaylistRole::NowPlaying) == PlorgPlaylistRoleNowPlaying);
    std::map<std::string, PlaylistRole> out;
    NSDictionary<NSString *, NSNumber *> *roles = PlorgPlaylistRolesByName();
    for (NSString *name in roles) out.emplace(jl::str(name), static_cast<PlaylistRole>(roles[name].integerValue));
    return out;
}

template <typename Value>
std::optional<Value> valueOf(const std::map<std::string, Value> &values, const std::string &key) {
    const auto found = values.find(key);
    return found == values.end() ? std::nullopt : std::optional(found->second);
}

int compareNames(std::string_view a, std::string_view b) {
    return static_cast<int>([PlorgNameText(a) localizedStandardCompare:PlorgNameText(b)]);
}

// What SimPlaylist put on the pasteboard: a dictionary with the rows since 1.1.4, before that the rows alone.
std::optional<std::vector<size_t>> rowsOn(NSPasteboard *pasteboard) {
    NSData *data = [pasteboard dataForType:SimPlaylistPasteboardType];
    if (!data) return std::nullopt;
    NSSet *classes = [NSSet setWithObjects:[NSDictionary class], [NSArray class], [NSNumber class], [NSString class], nil];
    id rows = [NSKeyedUnarchiver unarchivedObjectOfClasses:classes fromData:data error:nil];
    if ([rows isKindOfClass:[NSDictionary class]]) rows = ((NSDictionary *)rows)[@"indices"];
    std::vector<size_t> out;
    if (![rows isKindOfClass:[NSArray class]]) return out;
    for (id row in (NSArray *)rows) {
        if ([row isKindOfClass:[NSNumber class]]) out.push_back([row unsignedIntegerValue]);
    }
    return out;
}

TreeDrag::Payload payloadOf(NSPasteboard *pasteboard) {
    NSArray<NSPasteboardType> *types = pasteboard.types;
    if ([types containsObject:SimPlaylistPasteboardType]) return TreeDrag::Payload::Rows;
    if ([types containsObject:jl_pb::kEntities] || [types containsObject:NSPasteboardTypeFileURL]) return TreeDrag::Payload::Tracks;
    return [types containsObject:PlorgNodePasteboardType] ? TreeDrag::Payload::Nodes : TreeDrag::Payload::Other;
}

} // namespace

#pragma mark - Controller

@interface PlaylistOrganizerController () <NSTextFieldDelegate, NSMenuDelegate, PathMappingWindowDelegate, StrawberryImportPreviewDelegate, UUIDRemappingWindowDelegate>
@property (nonatomic, strong) NSOutlineView *outlineView;
@property (nonatomic, strong) NSScrollView *scrollView;
@property (nonatomic, strong) TreeModel *treeModel;
@property (nonatomic, strong) PathMappingWindowController *pathMappingController;
@property (nonatomic, strong) StrawberryImportPreviewController *strawberryPreviewController;
@property (nonatomic, strong) UUIDRemappingWindowController *uuidRemappingController;
@property (nonatomic, copy) NSString *pendingThemePath;
@property (nonatomic, copy) NSString *pendingPlaylistsDir;
@property (nonatomic, weak) TreeNode *pendingTargetFolder;  // Target folder for import operations
@property (nonatomic, assign) BOOL showTreeLines;  // Show Windows Explorer-style tree lines
@property (nonatomic, assign) BOOL transparentBackground;  // Glass effect background
@property (nonatomic, assign) BOOL isImporting;  // Suppress outline view callbacks during import
@end

@implementation PlaylistOrganizerController {
    std::unique_ptr<Panel> _panel;

    // foobar2000's names of the active playlist, and of the one that is played.
    std::optional<std::string> _active, _playing;

    // YES while the tree selects a node because foobar2000's active playlist changed.
    // outlineViewSelectionDidChange: then must not activate it back: that resolves by
    // name, so with two playlists of the same name it would switch to the other one.
    BOOL _followingActivePlaylist;

    // The linked playlists, by foobar2000's name.
    std::map<std::string, LinkedPlaylist> _links;

    // SimPlaylist's Browser and Now Playing, by foobar2000's name.
    // Read again at most once per main-queue turn: names change in many places.
    std::map<std::string, PlaylistRole> _roles;
    BOOL _rolesFresh;

    // The row the context menu is for (nil = empty area)
    __weak TreeNode *_menuNode;
}

#pragma mark - Lifecycle

- (instancetype)init {
    console::info("[Plorg] Controller init");
    self = [super initWithNibName:nil bundle:nil];
    if (self) {
        _treeModel = [TreeModel shared];
        console::info("[Plorg] Controller init completed");
    }
    return self;
}

- (Panel &)panel {
    if (!_panel) {
        __weak PlaylistOrganizerController *weakSelf = self;
        _panel = std::make_unique<Panel>(treeOf(self.treeModel), TreeDrag::View{
            .isExpanded = [weakSelf](const NodePtr &folder) { return [weakSelf.outlineView isItemExpanded:treeNodeOf(folder.get())] == YES; },
            .expand = [weakSelf](const NodePtr &folder) { [weakSelf.outlineView expandItem:treeNodeOf(folder.get())]; },
            // [plorg drop log] begin (temporary, revert before merge)
            .waited = [](TreeDrag::Waited over) {
                PlorgDropLog([NSString stringWithFormat:@"hover fired: %@ current=%d",
                              over == TreeDrag::Waited::Gone ? @"gone" : (over == TreeDrag::Waited::Playlist ? @"playlist" : @"folder"),
                              over == TreeDrag::Waited::Gone ? 0 : 1]);
            },
            // [plorg drop log] end
        });
    }
    return *_panel;
}

- (void)loadView {
    // Load settings from config
    self.showTreeLines = plorg_config::getConfigBool(plorg_config::kShowTreeLines, plorg_config::kDefaultShowTreeLines);
    self.transparentBackground = plorg_config::getConfigBool(plorg_config::kTransparentBackground, plorg_config::kDefaultTransparentBackground);

    // Create scroll view
    self.scrollView = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 250, 400)];
    self.scrollView.hasVerticalScroller = YES;
    self.scrollView.hasHorizontalScroller = NO;
    self.scrollView.autohidesScrollers = YES;
    self.scrollView.borderType = NSNoBorder;
    self.scrollView.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;

    // Create outline view (PlorgOutlineView subclass for drag lifecycle callbacks)
    self.outlineView = [[PlorgOutlineView alloc] initWithFrame:self.scrollView.bounds];
    self.outlineView.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    self.outlineView.dataSource = self;
    self.outlineView.delegate = self;
    self.outlineView.headerView = nil;  // No header
    self.outlineView.floatsGroupRows = NO;
    self.outlineView.allowsMultipleSelection = YES;  // Enable shift/cmd-click selection
    self.outlineView.indentationPerLevel = 13.0;  // Match native sidebar indentation
    self.outlineView.rowHeight = 15.0;  // Compact row height
    self.outlineView.intercellSpacing = NSMakeSize(0, 0);  // Remove gaps between cells

    // Enable drag & drop (internal reordering + external track drops)
    [self.outlineView registerForDraggedTypes:@[
        PlorgNodePasteboardType,       // Internal drag
        SimPlaylistPasteboardType,     // SimPlaylist tracks
        jl_pb::kEntities,              // JL components' track lists (SimPlaylist's search results)
        NSPasteboardTypeFileURL        // Finder files (append to a playlist)
    ]];
    self.outlineView.draggingDestinationFeedbackStyle = NSTableViewDraggingDestinationFeedbackStyleSourceList;

    // Name column - main content
    NSTableColumn *nameColumn = [[NSTableColumn alloc] initWithIdentifier:@"NameColumn"];
    nameColumn.resizingMask = NSTableColumnAutoresizingMask;
    [self.outlineView addTableColumn:nameColumn];
    self.outlineView.outlineTableColumn = nameColumn;

    // Count column - fixed width (just enough for 4-5 digits)
    NSTableColumn *countColumn = [[NSTableColumn alloc] initWithIdentifier:@"CountColumn"];
    countColumn.resizingMask = NSTableColumnNoResizing;
    countColumn.width = 35;
    countColumn.minWidth = 35;
    countColumn.maxWidth = 35;
    [self.outlineView addTableColumn:countColumn];

    // First column expands to fill available space
    self.outlineView.columnAutoresizingStyle = NSTableViewFirstColumnOnlyAutoresizingStyle;

    // Style as source list (the selectionHighlightStyle form is deprecated in macOS 12)
    self.outlineView.style = NSTableViewStyleSourceList;

    // Apply opaque background if transparent is disabled
    // (Source list style provides glass effect by default - only override when user wants opaque)
    if (!self.transparentBackground) {
        self.scrollView.drawsBackground = YES;
        self.scrollView.backgroundColor = [NSColor windowBackgroundColor];
        self.outlineView.backgroundColor = [NSColor windowBackgroundColor];
    }

    self.scrollView.documentView = self.outlineView;
    self.view = self.scrollView;
}

- (void)viewDidLoad {
    [super viewDidLoad];

    // Load tree from config
    [self.treeModel loadFromConfig];

    // Get initial active playlist
    [self refreshActivePlaylist];
    [self refreshPlayingPlaylist];

    // Sync any missing playlists from foobar2000 (delayed to not block startup)
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [weakSelf.treeModel syncWithFoobarPlaylists];
        PlorgPlaceRolePlaylists();
    });

    // Register for tree changes
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(treeModelDidChange:)
                                                 name:TreeModelDidChangeNotification
                                               object:nil];

    // Register for settings changes
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(settingsDidChange:)
                                                 name:@"PlorgSettingsChanged"
                                               object:nil];

    // Register for playing playlist changes
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(playingPlaylistDidChange:)
                                                 name:@"PlorgPlayingPlaylistChanged"
                                               object:nil];

    // Follow foobar2000's active playlist, whoever activated it
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(activePlaylistDidChange:)
                                                 name:@"PlorgActivePlaylistChanged"
                                               object:nil];

    // Register for corruption check requests from preferences
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(handleCheckCorruptedRequest:)
                                                 name:@"PlorgCheckCorruptedPlaylists"
                                               object:nil];

    // Register for track-count refreshes after an async file drop import
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(playlistContentsDidChange:)
                                                 name:@"PlorgPlaylistContentsChanged"
                                               object:nil];

    // Badges of linked playlists
    _links = currentLinks();
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(linksDidChange:)
                                                 name:PlorgLinksChangedNotification
                                               object:nil];

    // Badges of SimPlaylist's Browser and Now Playing
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(rolesDidChange:)
                                                 name:PlorgPlaylistRolesChangedNotification
                                               object:nil];

    // Check for corrupted playlists on startup if enabled
    if (plorg_config::getConfigBool(plorg_config::kCheckCorruptedOnStartup,
                                     plorg_config::kDefaultCheckCorruptedOnStartup)) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [weakSelf checkPlaylistsAndTellIfFine:NO];
        });
    }

    // Size columns after layout (delayed to ensure proper bounds)
    dispatch_async(dispatch_get_main_queue(), ^{
        [weakSelf.outlineView sizeLastColumnToFit];
    });

    // Set up context menu
    [self setupContextMenu];

    // Initial reload
    [self reloadTree];

    // Select and reveal active playlist on startup (delayed to ensure view is ready)
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.1 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [weakSelf selectActivePlaylist];
    });
}

- (void)activePlaylistDidChange:(NSNotification *)notification {
    [self refreshActivePlaylist];
    [self selectActivePlaylist];
}

/// Selects and reveals the node of foobar2000's active playlist, like foobar2000's
/// own playlist list. Never calls set_active_playlist, so a duplicate name cannot
/// switch to another playlist. Leaves first responder and window focus alone.
- (void)selectActivePlaylist {
    // Selecting another row would end a rename (committing it) or fight a drag,
    // whose hover activates playlists on purpose; the tree is rebuilt during imports
    if (!_active || self.isImporting || [self isRenamingInTree] || [self isDragInProgress]) return;
    if (const NodePtr node = nodeToFollow(self.panel.organizer.tree, *_active, [self selectedNodes])) [self revealNode:treeNodeOf(node.get())];
}

- (BOOL)isRenamingInTree {
    if (self.outlineView.editedRow >= 0) return YES;
    NSResponder *responder = self.outlineView.window.firstResponder;
    if (![responder isKindOfClass:[NSText class]] || !((NSText *)responder).isFieldEditor) return NO;
    // The field editor sits inside the text field it edits, and has it as delegate
    if ([(NSView *)responder isDescendantOf:self.outlineView]) return YES;
    id delegate = ((NSText *)responder).delegate;
    return [delegate isKindOfClass:[NSView class]] && [(NSView *)delegate isDescendantOf:self.outlineView];
}

- (BOOL)isDragInProgress {
    return self.panel.drag.inProgress();
}

// Nothing also if the name isn't UTF-8.
- (std::optional<std::string>)nameOfPlaylist:(std::optional<size_t> (OrganizerHost::*)())which {
    try {
        OrganizerHost &playlists = *self.panel.organizer.playlists;
        const auto index = (playlists.*which)();
        return index ? jl::text::decodeLikeNSString(playlists.name(*index)) : std::nullopt;
    } catch (...) {
        return std::nullopt;
    }
}

- (void)refreshActivePlaylist {
    _active = [self nameOfPlaylist:&OrganizerHost::active];
}

- (void)refreshPlayingPlaylist {
    _playing = [self nameOfPlaylist:&OrganizerHost::playing];
}

- (void)playingPlaylistDidChange:(NSNotification *)notification {
    const auto playing = jl::optStr(notification.userInfo[@"foobarName"]);
    const Nodes changed = rowsOfPlaying(self.panel.organizer.tree, _playing, playing);
    _playing = playing;
    for (const NodePtr &node : changed) [self reloadRowOf:treeNodeOf(node.get())];
}

- (void)playlistContentsDidChange:(NSNotification *)notification {
    NSString *foobarName = notification.userInfo[@"foobarName"];
    if (foobarName.length > 0) [self reloadRowOf:[self.treeModel findPlaylistForFoobarName:foobarName]];
}

// Only this row, which preserves the selection
- (void)reloadRowOf:(TreeNode *)node {
    const NSInteger row = node ? [self.outlineView rowForItem:node] : -1;
    if (row < 0) return;
    [self.outlineView reloadDataForRowIndexes:[NSIndexSet indexSetWithIndex:row]
                                columnIndexes:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(0, self.outlineView.numberOfColumns)]];
}

- (void)linksDidChange:(NSNotification *)notification {
    const auto before = std::exchange(_links, currentLinks());
    if (_links != before && !self.isImporting) [self updateBadges];
}

- (const std::map<std::string, PlaylistRole> &)playlistRoles {
    if (!_rolesFresh) {
        _roles = currentRoles();
        _rolesFresh = YES;
        __weak PlaylistOrganizerController *weakSelf = self;
        dispatch_async(dispatch_get_main_queue(), ^{
            PlaylistOrganizerController *strongSelf = weakSelf;
            if (strongSelf) strongSelf->_rolesFresh = NO;
        });
    }
    return _roles;
}

- (void)rolesDidChange:(NSNotification *)notification {
    const auto before = _roles;
    _rolesFresh = NO;
    if ([self playlistRoles] != before && !self.isImporting) [self updateBadges];
}

- (std::optional<NameBadge>)badgeOf:(TreeNode *)node {
    const auto name = self.panel.organizer.tree.foobarName(*nodeOf(node));
    if (!name) return std::nullopt;
    return nameBadge(valueOf(_links, *name), valueOf([self playlistRoles], *name).value_or(PlaylistRole::None));
}

// Changes only the badges: a row that is being renamed must not be reloaded.
- (void)updateBadges {
    NSInteger column = [self.outlineView columnWithIdentifier:@"NameColumn"];
    [self.outlineView enumerateAvailableRowViewsUsingBlock:^(NSTableRowView *rowView, NSInteger row) {
        TreeNode *node = row >= 0 ? [self.outlineView itemAtRow:row] : nil;
        PlorgNameCellView *cell = node ? [rowView viewAtColumn:column] : nil;
        if ([cell isKindOfClass:[PlorgNameCellView class]]) [cell showBadge:[self badgeOf:node]];
    }];
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)viewWillDisappear {
    [super viewWillDisappear];
    self.panel.drag.left();
    self.panel.drag.flush();
}

#pragma mark - Rows

- (TreeNode *)clickedNode {
    const NSInteger row = self.outlineView.clickedRow;
    return row >= 0 ? [self.outlineView itemAtRow:row] : nil;
}

// The clicked row, else the selected one
- (TreeNode *)chosenNode {
    TreeNode *clicked = [self clickedNode];
    const NSInteger row = self.outlineView.selectedRow;
    return clicked ?: (row >= 0 ? [self.outlineView itemAtRow:row] : nil);
}

- (Nodes)selectedNodes {
    __block Nodes out;
    [self.outlineView.selectedRowIndexes enumerateIndexesUsingBlock:^(NSUInteger row, BOOL *stop) {
        TreeNode *node = [self.outlineView itemAtRow:(NSInteger)row];
        if (node) out.push_back(nodeOf(node));
    }];
    return out;
}

#pragma mark - Context Menu

- (void)setupContextMenu {
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@"Context"];
    menu.delegate = self;
    menu.autoenablesItems = NO;
    self.outlineView.menu = menu;
}

- (void)menuNeedsUpdate:(NSMenu *)menu {
    TreeNode *node = _menuNode = [self clickedNode];
    using Clicked = OrganizerMenuState::Clicked;
    OrganizerMenuState state;
    state.clicked = !node ? Clicked::Nothing : node.isFolder ? Clicked::Folder : Clicked::Playlist;
    state.selection = self.outlineView.selectedRow >= 0;
    state.voxImport = state.volumeRepair = true;
    state.linking = plorg_config::getConfigBool(plorg_config::kTraktorEnabled, plorg_config::kDefaultTraktorEnabled);
    if (state.linking) {
        PlorgLinkService *service = [PlorgLinkService shared];
        state.linksWork = service.active;
        state.problem = jl::optStr(service.problem);
        if (state.clicked == Clicked::Playlist) {
            if (PlorgLinkInfo *link = [self menuLink]) state.link = linkedPlaylist(link);
            if (state.linksWork) state.whyNotLinkable = jl::optStr([service whyNotLinkable:[self.treeModel foobarNameForNode:node] ?: @""]);
        }
    }

    __weak PlaylistOrganizerController *weakSelf = self;
    NSMenu *made = jl::menu(organizerMenu(state), [weakSelf](int command) { [weakSelf run:static_cast<OrganizerCommand>(command)]; });
    [self addToolTipsTo:made state:state];
    [menu removeAllItems];
    for (NSMenuItem *item in [made.itemArray copy]) {
        [made removeItem:item];
        [menu addItem:item];
    }
}

- (void)addToolTipsTo:(NSMenu *)menu state:(const OrganizerMenuState &)state {
    for (NSMenuItem *item in menu.itemArray) {
        if (item.submenu) [self addToolTipsTo:item.submenu state:state];
        else if (const auto why = whyNot(static_cast<OrganizerCommand>(item.tag), state)) item.toolTip = jl::ns(*why);
    }
}

- (void)run:(OrganizerCommand)command {
    switch (command) {
        case OrganizerCommand::NewFolder: return [self createFolder];
        case OrganizerCommand::NewPlaylist: return [self createPlaylist];
        case OrganizerCommand::NewFromTraktor: return [self importFromTraktor];
        case OrganizerCommand::Rename: return [self startEditingNode:[self clickedNode]];
        case OrganizerCommand::Delete: return [self deleteSelection];
        case OrganizerCommand::LinkToTraktor: return [self linkToTraktor];
        case OrganizerCommand::ReviewLink: return [PlorgLinkReviewController showForLink:[self menuLink].linkId];
        case OrganizerCommand::Unlink: return [self unlinkFromTraktor];
        case OrganizerCommand::SortAscending: return [self sortAscending:YES];
        case OrganizerCommand::SortDescending: return [self sortAscending:NO];
        case OrganizerCommand::ExpandAll: return [self.outlineView expandItem:nil expandChildren:YES];
        case OrganizerCommand::CollapseAll: return [self.outlineView collapseItem:nil collapseChildren:YES];
        case OrganizerCommand::ImportTree: return [self importFromYAML];
        case OrganizerCommand::ImportStrawberry: return [self importFromStrawberry];
        case OrganizerCommand::ImportDeadbeef: return [self importFromDeaDBeeF];
        case OrganizerCommand::ImportVox: return [self importFromVox];
        case OrganizerCommand::ImportOldOrganizer: return [self importFromOldPlorg];
        case OrganizerCommand::AddMissing: return [self importMissingPlaylists];
        case OrganizerCommand::ExportTree: return [self exportTree];
        case OrganizerCommand::RepairVolumes: return [self repairVolumeUUIDs];
    }
}

#pragma mark - Playlist Links

// The link of the playlist the context menu is for
- (PlorgLinkInfo *)menuLink {
    TreeNode *node = _menuNode;
    if (!node || node.isFolder) return nil;
    return [[PlorgLinkService shared] linkForPlaylist:[self.treeModel foobarNameForNode:node] ?: @""];
}

- (void)linkToTraktor {
    TreeNode *node = _menuNode;
    if (!node || node.isFolder || !self.view.window) return;
    NSString *name = [self.treeModel foobarNameForNode:node];
    if (!name) return;
    [PlorgLinkPickerController linkPlaylist:name title:PlorgNameText(leafName(*nodeOf(node))) relinking:[self menuLink].linkId
                                   inWindow:self.view.window];
}

- (void)unlinkFromTraktor {
    PlorgLinkInfo *link = [self menuLink];
    TreeNode *node = _menuNode;
    if (!link || !node || !self.view.window) return;
    NSString *linkId = link.linkId;
    [jl::alertFor(unlinkQuestion(*nodeOf(node))) beginSheetModalForWindow:self.view.window completionHandler:^(NSModalResponse response) {
        if (response == NSAlertFirstButtonReturn) [[PlorgLinkService shared] unlink:linkId];
    }];
}

// A new playlist in the right-clicked folder, or at the top
- (void)importFromTraktor {
    if (!self.view.window) return;
    NSMutableArray<NSString *> *folder = [NSMutableArray array];
    for (TreeNode *node = _menuNode; node; node = node.parent) [folder insertObject:node.name atIndex:0];
    __weak typeof(self) weakSelf = self;
    [PlorgLinkPickerController importToFolder:folder inWindow:self.view.window completion:^(NSString *newName) {
        TreeNode *node = [weakSelf.treeModel findPlaylistForFoobarName:newName];
        if (node) [weakSelf revealNode:node];
    }];
}

#pragma mark - Actions

- (void)reloadTree {
    [self.outlineView reloadData];

    // Restore expanded state
    for (TreeNode *node in self.treeModel.rootNodes) {
        [self restoreExpandedStateForNode:node];
    }
}

- (void)restoreExpandedStateForNode:(TreeNode *)node {
    if (node.isFolder) {
        if (node.isExpanded) {
            [self.outlineView expandItem:node];
        }
        for (TreeNode *child in node.children) {
            [self restoreExpandedStateForNode:child];
        }
    }
}

// Selects the node of the active playlist without activating it again
- (void)revealNode:(TreeNode *)node {
    for (PlaylistNode *folder : foldersAbove(*nodeOf(node))) {
        folder->expanded = true;
        [self.outlineView expandItem:treeNodeOf(folder)];
    }

    // Select and scroll to the playlist
    NSInteger row = [self.outlineView rowForItem:node];
    if (row < 0) return;
    BOOL wasFollowing = _followingActivePlaylist;
    _followingActivePlaylist = YES;
    [self.outlineView selectRowIndexes:[NSIndexSet indexSetWithIndex:row] byExtendingSelection:NO];
    _followingActivePlaylist = wasFollowing;
    [self.outlineView scrollRowToVisible:row];
}

#pragma mark - Context Menu Actions

- (void)createFolder {
    [self showNewNode:self.panel.commands.newFolder(nodeOf([self clickedNode]))];
}

- (void)createPlaylist {
    if (const auto made = self.panel.commands.newPlaylist(nodeOf([self clickedNode]))) [self showNewNode:*made];
}

- (void)showNewNode:(const NewNode &)made {
    if (made.folder) [self.outlineView expandItem:treeNodeOf(made.folder)];
    [self.outlineView reloadData];

    // Start inline editing after a brief delay to let the view update
    __weak typeof(self) weakSelf = self;
    TreeNode *node = treeNodeOf(made.node.get());
    dispatch_async(dispatch_get_main_queue(), ^{
        [weakSelf startEditingNode:node];
    });
}

- (void)deleteSelection {
    const Nodes nodes = [self selectedNodes];
    if (nodes.empty()) return;

    const DeleteQuestion question = TreeCommands::deleteQuestion(nodes);
    NSAlert *alert = jl::alertFor(question.prompt);
    NSButton *keep = nil, *contents = nil;
    if (question.canKeep) {
        NSView *boxes = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 300, question.canDeleteContents ? 44 : 22)];
        keep = [self checkBox:kKeepPlaylists at:0 in:boxes];
        if (question.canDeleteContents) contents = [self checkBox:kDeleteContents at:22 in:boxes];
        alert.accessoryView = boxes;
    }
    if ([alert runModal] != NSAlertFirstButtonReturn) return;

    self.panel.commands.remove(nodes, keep.state == NSControlStateValueOn, contents.state == NSControlStateValueOn);
    [self.outlineView reloadData];
}

- (NSButton *)checkBox:(std::string_view)title at:(CGFloat)y in:(NSView *)view {
    NSButton *box = [[NSButton alloc] initWithFrame:NSMakeRect(0, y, 300, 18)];
    box.buttonType = NSButtonTypeSwitch;
    box.title = jl::ns(title);
    box.state = NSControlStateValueOff;
    [view addSubview:box];
    return box;
}

- (void)sortAscending:(BOOL)ascending {
    TreeNode *folder = [self clickedNode];
    if (!folder.isFolder) return;  // the top level can't be sorted
    self.panel.commands.sort(nodeOf(folder), ascending, compareNames);
    [self.outlineView reloadItem:folder reloadChildren:YES];
}

#pragma mark - Tree Model Notifications

- (void)treeModelDidChange:(NSNotification *)notification {
    TreeModelChangeType type = (TreeModelChangeType)[notification.userInfo[TreeModelChangeTypeKey] integerValue];

    switch (type) {
        case TreeModelChangeTypeReload:
            [self reloadTree];
            break;
        case TreeModelChangeTypeInsert:
        case TreeModelChangeTypeRemove:
        case TreeModelChangeTypeUpdate:
        case TreeModelChangeTypeMove:
            [self.outlineView reloadData];
            break;
    }
}

- (void)settingsDidChange:(NSNotification *)notification {
    // Reload tree lines setting
    self.showTreeLines = plorg_config::getConfigBool(plorg_config::kShowTreeLines, plorg_config::kDefaultShowTreeLines);
    [self.outlineView reloadData];
}

- (void)handleCheckCorruptedRequest:(NSNotification *)notification {
    [self checkPlaylistsAndTellIfFine:YES];
}

- (void)checkPlaylistsAndTellIfFine:(BOOL)tell {
    __weak typeof(self) weakSelf = self;
    sharedCheck().check(tell, [weakSelf] { [weakSelf reloadTree]; });
}

#pragma mark - NSOutlineViewDataSource

- (NSInteger)outlineView:(NSOutlineView *)outlineView numberOfChildrenOfItem:(id)item {
    // During import, tree is being modified - return 0 to prevent access to invalid nodes
    if (self.isImporting) return 0;

    if (!item) {
        return self.treeModel.rootNodes.count;
    }
    TreeNode *node = (TreeNode *)item;
    return node.childCount;
}

- (id)outlineView:(NSOutlineView *)outlineView child:(NSInteger)index ofItem:(id)item {
    // During import, tree is being modified - return nil to prevent access to invalid nodes
    if (self.isImporting) return nil;

    if (!item) {
        return self.treeModel.rootNodes[index];
    }
    TreeNode *node = (TreeNode *)item;
    return [node childAtIndex:index];
}

- (BOOL)outlineView:(NSOutlineView *)outlineView isItemExpandable:(id)item {
    // During import, tree is being modified - return NO to prevent access to invalid nodes
    if (self.isImporting) return NO;

    if (!item) return NO;
    TreeNode *node = (TreeNode *)item;
    if (![node isKindOfClass:[TreeNode class]]) return NO;
    return node.isFolder;
}

#pragma mark - NSOutlineViewDelegate

- (BOOL)selectionShouldChangeInOutlineView:(NSOutlineView *)outlineView {
    // Prevent selection changes during external drag operations
    // This avoids spurious selection on hovered items
    return !self.panel.drag.holdsSelection();
}

- (NSTableRowView *)outlineView:(NSOutlineView *)outlineView rowViewForItem:(id)item {
    // During import, tree is being modified - use default row view to prevent access to invalid nodes
    if (self.isImporting) return nil;

    if (self.showTreeLines) {
        PlorgTreeLinesRowView *rowView = [[PlorgTreeLinesRowView alloc] init];
        rowView.outlineView = outlineView;
        rowView.item = item;
        return rowView;
    }
    return nil;  // Use default row view
}

- (NSView *)outlineView:(NSOutlineView *)outlineView viewForTableColumn:(NSTableColumn *)tableColumn item:(id)item {
    // During import, tree is being modified - return nil to prevent access to invalid nodes
    if (self.isImporting) return nil;

    // Safety: item could be nil during tree modifications
    if (!item) return nil;

    TreeNode *node = (TreeNode *)item;
    return [self createViewForNode:node tableColumn:tableColumn outlineView:outlineView];
}

- (NSView *)createViewForNode:(TreeNode *)node tableColumn:(NSTableColumn *)tableColumn outlineView:(NSOutlineView *)outlineView {
    // Validate node before proceeding
    if (!node || ![node isKindOfClass:[TreeNode class]]) {
        return nil;
    }

    // Count column - simple right-aligned text
    if ([tableColumn.identifier isEqualToString:@"CountColumn"]) {
        NSTableCellView *cellView = [outlineView makeViewWithIdentifier:@"CountCell" owner:self];
        if (!cellView) {
            cellView = [[NSTableCellView alloc] initWithFrame:NSMakeRect(0, 0, 35, 17)];
            cellView.identifier = @"CountCell";

            NSTextField *textField = [[NSTextField alloc] initWithFrame:NSZeroRect];
            textField.translatesAutoresizingMaskIntoConstraints = NO;
            textField.bordered = NO;
            textField.drawsBackground = NO;
            textField.editable = NO;
            textField.selectable = NO;
            textField.font = [NSFont systemFontOfSize:[NSFont smallSystemFontSize]];
            textField.textColor = [NSColor secondaryLabelColor];
            textField.alignment = NSTextAlignmentRight;
            [cellView addSubview:textField];
            cellView.textField = textField;

            // Auto Layout for vertical centering
            [NSLayoutConstraint activateConstraints:@[
                [textField.leadingAnchor constraintEqualToAnchor:cellView.leadingAnchor],
                [textField.trailingAnchor constraintEqualToAnchor:cellView.trailingAnchor],
                [textField.centerYAnchor constraintEqualToAnchor:cellView.centerYAnchor]
            ]];
        }

        const auto name = self.panel.organizer.tree.foobarName(*nodeOf(node));
        cellView.textField.stringValue = jl::ns(countText(name ? sharedCheck().trackCount(*name) : node.childCount));
        return cellView;
    }

    // Name column
    BOOL showIcons = plorg_config::getConfigBool(plorg_config::kShowIcons, plorg_config::kDefaultShowIcons);
    NSString *cellId = showIcons ? @"IconCell" : @"TextCell";
    PlorgNameCellView *cellView = [outlineView makeViewWithIdentifier:cellId owner:self];

    if (!cellView) {
        cellView = [[PlorgNameCellView alloc] initWithFrame:NSMakeRect(0, 0, 200, 17)];
        cellView.identifier = cellId;

        CGFloat textLeading = showIcons ? 17 : 0;  // Icon 13px + 4px gap

        if (showIcons) {
            NSImageView *imageView = [[NSImageView alloc] initWithFrame:NSZeroRect];
            imageView.translatesAutoresizingMaskIntoConstraints = NO;
            imageView.imageScaling = NSImageScaleProportionallyUpOrDown;
            [cellView addSubview:imageView];
            cellView.imageView = imageView;

            // Auto Layout - center icon vertically, fixed size 13x13
            [NSLayoutConstraint activateConstraints:@[
                [imageView.leadingAnchor constraintEqualToAnchor:cellView.leadingAnchor],
                [imageView.centerYAnchor constraintEqualToAnchor:cellView.centerYAnchor],
                [imageView.widthAnchor constraintEqualToConstant:13],
                [imageView.heightAnchor constraintEqualToConstant:13]
            ]];
        }

        NSTextField *textField = [[NSTextField alloc] initWithFrame:NSZeroRect];
        textField.translatesAutoresizingMaskIntoConstraints = NO;
        textField.bordered = NO;
        textField.drawsBackground = NO;
        textField.editable = YES;
        textField.selectable = YES;
        textField.font = [NSFont systemFontOfSize:[NSFont systemFontSize]];
        textField.lineBreakMode = NSLineBreakByTruncatingTail;
        textField.focusRingType = NSFocusRingTypeNone;
        [cellView addSubview:textField];
        cellView.textField = textField;

        // Auto Layout - center text vertically, fill width
        cellView.textTrailing = [textField.trailingAnchor constraintEqualToAnchor:cellView.trailingAnchor];
        [NSLayoutConstraint activateConstraints:@[
            [textField.leadingAnchor constraintEqualToAnchor:cellView.leadingAnchor constant:textLeading],
            cellView.textTrailing,
            [textField.centerYAnchor constraintEqualToAnchor:cellView.centerYAnchor]
        ]];
    }

    // Store node reference in text field for delegate callbacks
    cellView.textField.delegate = self;
    objc_setAssociatedObject(cellView.textField, kTreeNodeKey, node, OBJC_ASSOCIATION_ASSIGN);

    // The playing playlist is marked, not the selected one, so it stays visible while browsing
    const TreeRow row = treeRow(*nodeOf(node), self.panel.organizer.tree, _playing);
    if (showIcons && cellView.imageView) {
        NSString *symbol = row.icon == RowIcon::Folder ? @"folder" : row.icon == RowIcon::Playing ? @"play.fill" : @"music.note.list";
        cellView.imageView.image = [NSImage imageWithSystemSymbolName:symbol accessibilityDescription:jl::ns(row.iconLabel)];
    }
    cellView.textField.stringValue = PlorgNameText(row.name);
    cellView.textField.font = row.icon == RowIcon::Playing ? [NSFont boldSystemFontOfSize:[NSFont systemFontSize]]
                                                           : [NSFont systemFontOfSize:[NSFont systemFontSize]];
    [cellView showBadge:[self badgeOf:node]];

    return cellView;
}

- (void)outlineViewItemDidExpand:(NSNotification *)notification {
    TreeNode *node = notification.userInfo[@"NSObject"];
    if (node.isFolder) {
        node.isExpanded = YES;
        [self.treeModel saveToConfig];
    }
}

- (void)outlineViewItemDidCollapse:(NSNotification *)notification {
    TreeNode *node = notification.userInfo[@"NSObject"];
    if (node.isFolder) {
        node.isExpanded = NO;
        [self.treeModel saveToConfig];
    }
}

- (void)outlineViewSelectionDidChange:(NSNotification *)notification {
    // The tree is following foobar2000's active playlist (revealNode:)
    if (_followingActivePlaylist) return;

    const NSInteger row = self.outlineView.selectedRow;
    TreeNode *node = row >= 0 ? [self.outlineView itemAtRow:row] : nil;
    if (node && !node.isFolder) activatePlaylist(self.panel.organizer, nodeOf(node));
}

#pragma mark - Drag & Drop

- (BOOL)outlineView:(NSOutlineView *)outlineView writeItems:(NSArray *)items toPasteboard:(NSPasteboard *)pasteboard {
    [pasteboard declareTypes:@[PlorgNodePasteboardType] owner:self];

    // Store the dragged items (we'll retrieve them in acceptDrop)
    NSMutableArray *paths = [NSMutableArray array];
    for (TreeNode *node in items) {
        [paths addObject:node.path];
    }

    NSData *data = [NSKeyedArchiver archivedDataWithRootObject:paths requiringSecureCoding:NO error:nil];
    [pasteboard setData:data forType:PlorgNodePasteboardType];

    return YES;
}

- (NSDragOperation)outlineView:(NSOutlineView *)outlineView validateDrop:(id<NSDraggingInfo>)info proposedItem:(id)item proposedChildIndex:(NSInteger)index {
    NSPasteboard *pb = info.draggingPasteboard;
    TreeNode *targetNode = (TreeNode *)item;
    // [plorg drop log] begin (temporary, revert before merge)
    if (!g_dropLogValidated) {
        g_dropLogValidated = YES;
        PlorgDropLog([NSString stringWithFormat:@"validate first: target=%@ index=%ld %@",
                      !targetNode ? @"root" : (targetNode.nodeType == TreeNodeTypePlaylist ? @"playlist" : @"folder"),
                      (long)index, PlorgDropLogTypes(info)]);
    }
    // [plorg drop log] end

    const NodePtr target = nodeOf(targetNode);
    const BOOL copyKey = ([NSEvent modifierFlags] & NSEventModifierFlagOption) != 0;
    // Of files and tracks only the types are looked at here, so no file promise is read while the drag moves.
    switch (self.panel.drag.over(payloadOf(pb), target, copyKey, [pb] { return rowsOn(pb); })) {
        case TreeDrag::Effect::None: return NSDragOperationNone;
        case TreeDrag::Effect::Copy: return NSDragOperationCopy;
        case TreeDrag::Effect::Move: return NSDragOperationMove;
    }
}

- (BOOL)outlineView:(NSOutlineView *)outlineView acceptDrop:(id<NSDraggingInfo>)info item:(id)item childIndex:(NSInteger)index {
    self.panel.drag.dropped();
    // [plorg drop log] begin (temporary, revert before merge)
    PlorgDropLog([NSString stringWithFormat:@"accept: target=%@ %@",
                  !item ? @"root" : (((TreeNode *)item).nodeType == TreeNodeTypePlaylist ? @"playlist" : @"folder"),
                  PlorgDropLogTypes(info)]);
    // [plorg drop log] end

    NSPasteboard *pb = info.draggingPasteboard;
    TreeNode *targetNode = (TreeNode *)item;

    if ([pb.types containsObject:SimPlaylistPasteboardType]) {
        const BOOL dropped = self.panel.drag.dropRows(nodeOf(targetNode));
        if (dropped) [self reloadRowOf:targetNode];
        return dropped;
    }

    if ([pb.types containsObject:PlorgNodePasteboardType]) {
        return [self handleInternalDrop:info targetNode:targetNode index:index];
    }

    // The entities first: they name each track's location and subsong, so no file promise is read. With no
    // location among them, the drop goes on to the file URL.
    if ([pb.types containsObject:jl_pb::kEntities]) {
        const std::optional<jl_pb::OrderedDrop> drop = jl_pb::readEntities(pb);
        // [plorg drop log] begin (temporary, revert before merge)
        if (drop) {
            PlorgDropLog([NSString stringWithFormat:@"entities read: locations=%lu allLocal=%d rejected=%lu",
                          (unsigned long)drop->locations.count, drop->allLocal ? 1 : 0, (unsigned long)drop->rejected]);
        } else {
            PlorgDropLog(@"entities read: none declared");
        }
        // [plorg drop log] end
        if (drop && drop->locations.count > 0) {
            return [self dropLocations:*drop onNode:targetNode];
        }
    }

    if ([pb.types containsObject:NSPasteboardTypeFileURL]) {
        return [self handleFileDrop:info targetNode:targetNode];
    }

    return NO;
}

// A JL component's track list (jl_pasteboard.h), appended to the target playlist in the drag's order. Local tracks
// are added as they are, location and subsong, so nothing on a share is read; a list with anything else is imported
// as URLs, as the header says. Share tracks go through the link when that option is on.
- (BOOL)dropLocations:(const jl_pb::OrderedDrop &)drop onNode:(TreeNode *)targetNode {
    if (drop.subsongs.count != drop.locations.count) return NO;
    std::vector<TrackPlace> tracks;
    for (NSUInteger i = 0; i < drop.locations.count; i++) {
        tracks.push_back({jl::str(drop.locations[i]), drop.subsongs[i].unsignedIntValue});
    }
    const BOOL dropped = dropTracks(self.panel.organizer, nodeOf(targetNode), tracks, drop.allLocal);
    if (dropped && drop.allLocal) [self reloadRowOf:targetNode];  // an import tells when it is through
    return dropped;
}

- (BOOL)handleFileDrop:(id<NSDraggingInfo>)info targetNode:(TreeNode *)targetNode {
    if (!targetNode || targetNode.nodeType != TreeNodeTypePlaylist) {
        return NO;
    }

    NSPasteboard *pasteboard = info.draggingPasteboard;
    NSArray<NSURL *> *urls = [pasteboard readObjectsForClasses:@[[NSURL class]]
                                                       options:@{NSPasteboardURLReadingFileURLsOnlyKey: @YES}];
    // [plorg drop log] begin (temporary, revert before merge)
    {
        NSUInteger fileURLs = 0;
        for (NSURL *url in urls) if (url.isFileURL && url.path.length > 0) fileURLs++;
        PlorgDropLog([NSString stringWithFormat:@"file read: urls=%lu file urls with a path=%lu", (unsigned long)urls.count,
                      (unsigned long)fileURLs]);
    }
    // [plorg drop log] end

    std::vector<std::string> paths;
    for (NSURL *url in urls) {
        if (url.isFileURL && url.path.length > 0) paths.push_back(jl::str(url.path));
    }
    return dropFiles(self.panel.organizer, nodeOf(targetNode), paths);
}

- (BOOL)handleInternalDrop:(id<NSDraggingInfo>)info targetNode:(TreeNode *)targetNode index:(NSInteger)index {
    NSData *data = [info.draggingPasteboard dataForType:PlorgNodePasteboardType];
    if (!data) return NO;
    NSArray *paths = [NSKeyedUnarchiver unarchivedObjectOfClass:[NSArray class] fromData:data error:nil];
    if (paths.count == 0) return NO;

    self.panel.commands.move(jl::strs(paths), nodeOf(targetNode), index == NSOutlineViewDropOnItemIndex ? 0 : index);
    [self.outlineView reloadData];
    return YES;
}

#pragma mark - PlorgOutlineViewDelegate

- (void)outlineView:(NSOutlineView *)outlineView draggingEntered:(id<NSDraggingInfo>)sender {
    // Set flag to block selection changes via selectionShouldChangeInOutlineView:
    self.panel.drag.entered();
    // [plorg drop log] begin (temporary, revert before merge)
    PlorgDropLog([@"entered: " stringByAppendingString:PlorgDropLogTypes(sender)]);
    // [plorg drop log] end
}

- (void)outlineView:(NSOutlineView *)outlineView draggingExited:(id<NSDraggingInfo>)sender {
    self.panel.drag.left();  // it may come back; draggingEnded: is called in any case
}

- (void)performDragCleanup {
    self.panel.drag.ended();

    // Force complete rebuild to clear any lingering visual state
    // Preserve current selection across reload
    NSIndexSet *currentSelection = [self.outlineView.selectedRowIndexes copy];
    [self.outlineView reloadData];
    if (currentSelection.count > 0) {
        [self.outlineView selectRowIndexes:currentSelection byExtendingSelection:NO];
    }
}

- (void)outlineView:(NSOutlineView *)outlineView draggingEnded:(id<NSDraggingInfo>)sender {
    // [plorg drop log] begin (temporary, revert before merge)
    if (g_dropLogValidated) PlorgDropLog(@"ended");
    g_dropLogValidated = NO;
    // [plorg drop log] end
    [self performDragCleanup];
}

#pragma mark - Inline Editing

- (void)startEditingNode:(TreeNode *)node {
    if (!node) return;
    NSInteger row = [self.outlineView rowForItem:node];
    NSInteger column = [self.outlineView columnWithIdentifier:@"NameColumn"];
    if (row < 0 || column < 0) return;

    // New Playlist / New Folder call this right after reloadData, before the table
    // has made the new row's view. Lay out first so the row is on screen, then let
    // the table make the view instead of giving up on a nil one.
    [self.outlineView scrollRowToVisible:row];
    [self.outlineView layoutSubtreeIfNeeded];
    NSTableCellView *cellView = [self.outlineView viewAtColumn:column row:row makeIfNecessary:YES];
    NSTextField *textField = cellView.textField;
    if (!textField.editable || !textField.window) return;

    textField.stringValue = PlorgNameText(leafName(*nodeOf(node)));
    // selectText: makes the field first responder through its window and selects the
    // whole name, so typing replaces it. Return or a click elsewhere commits the text
    // (controlTextDidEndEditing:); committing it unchanged keeps the default name.
    [textField selectText:nil];
}

#pragma mark - NSTextFieldDelegate

- (void)controlTextDidEndEditing:(NSNotification *)notification {
    NSTextField *textField = notification.object;
    TreeNode *node = objc_getAssociatedObject(textField, kTreeNodeKey);
    if (!node) return;
    const auto shown = self.panel.commands.rename(nodeOf(node), jl::str(textField.stringValue));
    if (shown) textField.stringValue = PlorgNameText(*shown);
}

- (BOOL)control:(NSControl *)control textShouldEndEditing:(NSText *)fieldEditor {
    return YES;  // Always allow ending edit
}

#pragma mark - Import/Export

// The outline view must not reach the tree while it changes: it keeps pointers to its nodes.
- (void)whileImporting:(void (NS_NOESCAPE ^)(void))import {
    self.isImporting = YES;
    [self.outlineView reloadData];
    import();
    self.isImporting = NO;
}

- (void)tell:(NSString *)title message:(NSString *)message {
    self.panel.organizer.prompts->ask({jl::str(title), jl::str(message), {"OK"}, 0, true}, nullptr);
}

- (void)importFromYAML {
    // Capture selected item before opening panel
    TreeNode *selectedNode = [self chosenNode];

    NSOpenPanel *openPanel = [NSOpenPanel openPanel];
    openPanel.allowedContentTypes = @[[UTType typeWithFilenameExtension:@"yaml"], [UTType typeWithFilenameExtension:@"yml"]];
    openPanel.title = @"Import Playlist Tree from YAML";
    openPanel.message = @"Select a YAML file exported from foo_plorg";

    __weak typeof(self) weakSelf = self;
    [openPanel beginSheetModalForWindow:self.view.window completionHandler:^(NSModalResponse result) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf || result != NSModalResponseOK) return;
        if ([strongSelf panel].imports.importTree(jl::str(openPanel.URL.path), nodeOf(selectedNode))) [strongSelf reloadTree];
    }];
}

- (void)importFromStrawberry {
    // Capture selected folder before any operations
    TreeNode *selectedNode = [self chosenNode];
    TreeNode *targetFolder = selectedNode.isFolder ? selectedNode : nil;

    NSString *dbPath = [@"~/Library/Application Support/Strawberry/Strawberry/strawberry.db" stringByExpandingTildeInPath];
    if (![[NSFileManager defaultManager] fileExistsAtPath:dbPath]) {
        [self tell:@"Strawberry Not Found" message:@"Could not find Strawberry database at the expected location."];
        return;
    }

    // Show preview dialog
    self.strawberryPreviewController = [[StrawberryImportPreviewController alloc] init];
    self.strawberryPreviewController.delegate = self;
    self.strawberryPreviewController.targetFolder = targetFolder;

    __weak typeof(self) weakSelf = self;
    [self.view.window beginSheet:self.strawberryPreviewController.window completionHandler:^(NSModalResponse returnCode) {
        weakSelf.strawberryPreviewController = nil;
    }];

    // Load data after sheet is shown
    dispatch_async(dispatch_get_main_queue(), ^{
        [weakSelf.strawberryPreviewController loadFromStrawberryDatabase];
    });
}

#pragma mark - StrawberryImportPreviewDelegate

- (void)strawberryImportDidComplete:(NSArray<StrawberryPlaylistItem *> *)selectedPlaylists
                       targetFolder:(TreeNode *)targetFolder {
    if (selectedPlaylists.count == 0) return;
    std::vector<FoundPlaylist> found;
    for (StrawberryPlaylistItem *item in selectedPlaylists) {
        found.push_back({jl::str(item.name), jl::str(item.uiPath), jl::strs(item.trackPaths)});
    }
    [self whileImporting:^{ self.panel.imports.importStrawberry(found, nodeOf(targetFolder).get()); }];
    [self reloadTree];
}

- (void)strawberryImportDidCancel {
    FB2K_console_formatter() << "[Plorg] Strawberry import cancelled";
}

- (void)importFromDeaDBeeF {
    NSString *folder = @"~/Library/Preferences/deadbeef";
    if (self.panel.imports.importDeadbeef(jl::str([folder stringByExpandingTildeInPath]), jl::str(folder),
                                          PlaylistImports::folderFor(nodeOf([self chosenNode])))) [self reloadTree];
}

#pragma mark - Vox Import

- (void)importFromVox {
    PlaylistNode *folder = PlaylistImports::folderFor(nodeOf([self chosenNode]));

    NSString *voxDbPath = [@"~/Library/Containers/com.coppertino.Vox/Data/Library/Application Support/Vox/voxdb.storedata" stringByExpandingTildeInPath];

    if (![[NSFileManager defaultManager] fileExistsAtPath:voxDbPath]) {
        [self tell:@"Vox Not Found" message:@"Could not find Vox database at ~/Library/Containers/com.coppertino.Vox"];
        return;
    }

    sqlite3 *db;
    if (sqlite3_open_v2([voxDbPath fileSystemRepresentation], &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, NULL) != SQLITE_OK) {
        FB2K_console_formatter() << "[Plorg] Failed to open Vox database";
        return;
    }

    // Get playlists (Z_ENT=8, but skip generic "Playlist" names)
    sqlite3_stmt *stmt;
    const char *playlistQuery = "SELECT Z_PK, ZNAME FROM ZVXLOCALOBJECT WHERE Z_ENT = 8 AND ZNAME != 'Playlist'";

    if (sqlite3_prepare_v2(db, playlistQuery, -1, &stmt, NULL) != SQLITE_OK) {
        FB2K_console_formatter() << "[Plorg] Failed to query Vox playlists";
        sqlite3_close(db);
        return;
    }

    PlaylistImports::Count imported;
    while (sqlite3_step(stmt) == SQLITE_ROW) {
        int playlistId = sqlite3_column_int(stmt, 0);
        const char *namePtr = (const char *)sqlite3_column_text(stmt, 1);
        if (!namePtr) continue;

        NSString *playlistName = [NSString stringWithUTF8String:namePtr];
        if (!playlistName || playlistName.length == 0) {
            FB2K_console_formatter() << "[Plorg] Vox import: skipping playlist " << playlistId << " (name failed to decode as UTF-8)";
            continue;
        }
        self.panel.imports.addPlain(jl::str(playlistName), [&] { return [self voxTracksOf:playlistId in:db]; }, folder, imported);
    }

    sqlite3_finalize(stmt);
    sqlite3_close(db);

    [self reloadTree];
    [self.treeModel saveToConfig];

    FB2K_console_formatter() << "[Plorg] Imported " << imported.playlists << " playlists with " << imported.tracks << " tracks from Vox (loading async)";
}

- (std::vector<std::string>)voxTracksOf:(int)playlistId in:(sqlite3 *)db {
    std::vector<std::string> paths;
    sqlite3_stmt *stmt;
    const char *query = "SELECT T.ZURL FROM ZVXLOCALOBJECT T JOIN Z_7TRACKS R ON T.Z_PK = R.Z_10TRACKS WHERE R.Z_7PLAYLISTS = ?";
    if (sqlite3_prepare_v2(db, query, -1, &stmt, NULL) != SQLITE_OK) return paths;
    sqlite3_bind_int(stmt, 1, playlistId);
    while (sqlite3_step(stmt) == SQLITE_ROW) {
        const char *text = (const char *)sqlite3_column_text(stmt, 0);
        NSString *url = text ? [NSString stringWithUTF8String:text] : nil;
        NSString *path = [url hasPrefix:@"file://"] ? [NSURL URLWithString:url].path : nil;
        if (path) paths.push_back(jl::str(path));
    }
    sqlite3_finalize(stmt);
    return paths;
}

- (void)importFromOldPlorg {
    // Check if a folder is selected/clicked - import into that folder
    TreeNode *chosen = [self chosenNode];
    TreeNode *targetFolder = chosen.isFolder ? chosen : nil;

    NSOpenPanel *openPanel = [NSOpenPanel openPanel];
    openPanel.allowedContentTypes = @[[UTType typeWithFilenameExtension:@"fth"]];
    openPanel.title = @"Import from Old foo_plorg";
    if (targetFolder) {
        openPanel.message = [NSString stringWithFormat:@"Select a theme.fth file. Contents will be imported into \"%@\".", targetFolder.name];
    } else {
        openPanel.message = @"Select a Columns UI theme file (theme.fth) containing foo_plorg data";
    }

    // Try to find Wine foobar location as default
    NSString *winePath = [@"~/Applications/Wine10-slim/drive_c/Programs/foobar2000" stringByExpandingTildeInPath];
    if ([[NSFileManager defaultManager] fileExistsAtPath:winePath]) {
        openPanel.directoryURL = [NSURL fileURLWithPath:winePath];
    }

    __weak typeof(self) weakSelf = self;
    [openPanel beginSheetModalForWindow:self.view.window completionHandler:^(NSModalResponse result) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf || result != NSModalResponseOK) return;

        NSString *foobarDir = [[openPanel.URL path] stringByDeletingLastPathComponent];
        NSString *playlistsDir = [foobarDir stringByAppendingPathComponent:@"playlists-v2.0"];

        FB2K_console_formatter() << "[Plorg] Selected theme file: " << [[openPanel.URL path] UTF8String];
        FB2K_console_formatter() << "[Plorg] Playlists directory: " << [playlistsDir UTF8String];

        // Store paths and target folder for after mapping completes
        strongSelf.pendingThemePath = [openPanel.URL path];
        strongSelf.pendingPlaylistsDir = playlistsDir;
        strongSelf.pendingTargetFolder = targetFolder;

        // Show path mapping window
        strongSelf.pathMappingController = [[PathMappingWindowController alloc] init];
        strongSelf.pathMappingController.delegate = strongSelf;
        [strongSelf.pathMappingController beginScanningWithPlaylistsDir:playlistsDir
                                                          themeFilePath:[openPanel.URL path]];
    }];
}

#pragma mark - PathMappingWindowDelegate

- (void)pathMappingDidComplete:(PathMappingWindowController *)controller
                      mappings:(NSDictionary<NSString *, NSString *> *)mappings
                 defaultMapping:(NSString *)defaultMapping {
    FolderMapping mapping{{}, jl::str(defaultMapping)};
    for (NSString *share in mappings) mapping.folders.emplace(jl::str(share), jl::str(mappings[share]));
    [self whileImporting:^{
        self.panel.imports.importOldOrganizer(jl::str(self.pendingThemePath), jl::str(self.pendingPlaylistsDir), mapping,
                                              nodeOf(self.pendingTargetFolder).get());
    }];
    [self reloadTree];
    [self forgetPendingImport];
}

- (void)pathMappingDidCancel:(PathMappingWindowController *)controller {
    FB2K_console_formatter() << "[Plorg] Path mapping cancelled";
    [self forgetPendingImport];
}

- (void)forgetPendingImport {
    self.pathMappingController = nil;
    self.pendingThemePath = nil;
    self.pendingPlaylistsDir = nil;
    self.pendingTargetFolder = nil;
}

- (void)importMissingPlaylists {
    [self whileImporting:^{ self.panel.imports.addMissing(); }];
    [self.outlineView reloadData];
}

- (void)exportTree {
    NSSavePanel *savePanel = [NSSavePanel savePanel];
    savePanel.allowedContentTypes = @[[UTType typeWithFilenameExtension:@"yaml"]];
    savePanel.nameFieldStringValue = @"playlist_tree.yaml";
    savePanel.title = @"Export Playlist Tree";

    __weak typeof(self) weakSelf = self;
    [savePanel beginSheetModalForWindow:self.view.window completionHandler:^(NSModalResponse result) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf || result != NSModalResponseOK) return;

        @try {
            NSString *yaml = [strongSelf.treeModel toYaml];
            NSError *error = nil;
            [yaml writeToURL:savePanel.URL atomically:YES encoding:NSUTF8StringEncoding error:&error];

            if (error) {
                FB2K_console_formatter() << "[Plorg] Failed to export tree: " << [[error localizedDescription] UTF8String];
                return;
            }

            FB2K_console_formatter() << "[Plorg] Tree exported successfully";
        } @catch (...) {
            FB2K_console_formatter() << "[Plorg] Failed to export tree";
        }
    }];
}

#pragma mark - UUID Remapping

- (void)repairVolumeUUIDs {
    const auto scope = sharedCheck().repairScope(nodeOf([self chosenNode]));
    if (!scope) return;
    if (self.uuidRemappingController) {
        [self.uuidRemappingController showWindow:nil];
        return;
    }

    self.uuidRemappingController = [[UUIDRemappingWindowController alloc] init];
    self.uuidRemappingController.delegate = self;
    [self.uuidRemappingController beginScanningWithPlaylistsDir:jl::ns(scope->folder)
                                            singlePlaylistPath:scope->file.empty() ? nil : jl::ns(scope->file)
                                            singlePlaylistName:scope->name ? PlorgNameText(*scope->name) : nil];
}

#pragma mark - UUIDRemappingWindowDelegate

- (void)uuidRemappingDidComplete:(UUIDRemappingWindowController *)controller
                    changedFiles:(NSArray<NSString *> *)changedFiles
                          errors:(NSArray<NSError *> *)errors {
    if (changedFiles.count > 0) {
        FB2K_console_formatter() << "[Plorg] UUID remapping complete: " << changedFiles.count << " playlists updated";
    }

    if (errors.count > 0) {
        FB2K_console_formatter() << "[Plorg] UUID remapping had " << errors.count << " errors";
        for (NSError *error in errors) {
            FB2K_console_formatter() << "[Plorg]   - " << [[error localizedDescription] UTF8String];
        }
    }

    if (changedFiles.count == 0 && errors.count == 0) {
        FB2K_console_formatter() << "[Plorg] UUID remapping: no changes needed";
    }

    self.uuidRemappingController = nil;
}

- (void)uuidRemappingDidCancel:(UUIDRemappingWindowController *)controller {
    FB2K_console_formatter() << "[Plorg] UUID remapping cancelled";
    self.uuidRemappingController = nil;
}

- (void)uuidRemappingDidFail:(UUIDRemappingWindowController *)controller
                       error:(NSError *)error {
    FB2K_console_formatter() << "[Plorg] UUID remapping failed: " << [[error localizedDescription] UTF8String];

    NSAlert *alert = [[NSAlert alloc] init];
    alert.messageText = @"UUID Remapping Failed";
    alert.informativeText = [error localizedDescription];
    alert.alertStyle = NSAlertStyleCritical;
    [alert addButtonWithTitle:@"OK"];
    [alert runModal];

    self.uuidRemappingController = nil;
}

@end
