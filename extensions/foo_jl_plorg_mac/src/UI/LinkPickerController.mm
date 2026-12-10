//
//  LinkPickerController.mm
//  foo_plorg_mac
//
//  A sheet with Traktor's folders and playlists. See LinkPickerController.h.
//

#import "LinkPickerController.h"

#import "../Integration/LinkService.h"

static const CGFloat kPickerMargin = 20;

#pragma mark - What the list shows

@interface PlorgPickerItem : NSObject
@property (nonatomic, copy) NSString *name;
@property (nonatomic, assign) BOOL isFolder;
@property (nonatomic, strong) NSArray<NSString *> *inside;  // for a folder: the path of what is in it
@property (nonatomic, strong) PlorgRemoteNode *node;        // nil = new
@property (nonatomic, weak) PlorgPickerItem *parent;
@property (nonatomic, strong) NSMutableArray<PlorgPickerItem *> *children;
@property (nonatomic, strong) NSArray<PlorgPickerItem *> *shown;  // the children that match the search
@property (nonatomic, assign) BOOL expanded;                      // while nothing is searched
@property (nonatomic, copy) NSString *problem;   // why it can't be picked
@property (nonatomic, copy) NSString *linkedTo;  // the playlist it is linked to
@property (nonatomic, copy) NSString *deadLink;  // ID of its link, when that playlist is gone
@end

@implementation PlorgPickerItem

+ (instancetype)itemNamed:(NSString *)name folder:(BOOL)isFolder in:(PlorgPickerItem *)parent {
    PlorgPickerItem *item = [[self alloc] init];
    item.name = name;
    item.isFolder = isFolder;
    item.parent = parent;
    item.children = [NSMutableArray array];
    item.shown = item.children;
    item.inside = parent ? [parent.inside arrayByAddingObject:name] : @[];
    return item;
}

- (void)showAll {
    self.shown = self.children;
    for (PlorgPickerItem *child in self.children) [child showAll];
}

// Shows only what matches, and the folders that is in. NO: nothing does.
- (BOOL)showMatching:(NSString *)text {
    NSMutableArray<PlorgPickerItem *> *shown = [NSMutableArray array];
    for (PlorgPickerItem *child in self.children) {
        if ([child.name localizedStandardContainsString:text]) {
            [child showAll];
            [shown addObject:child];
        } else if ([child showMatching:text]) {
            [shown addObject:child];
        }
    }
    self.shown = shown;
    return shown.count > 0;
}

@end

#pragma mark - A row

@interface PlorgPickerCell : NSTableCellView
@property (nonatomic, strong) NSTextField *note;
@end

@implementation PlorgPickerCell

- (instancetype)initWithFrame:(NSRect)frame {
    if ((self = [super initWithFrame:frame])) {
        NSImageView *icon = [[NSImageView alloc] init];
        NSTextField *name = [NSTextField labelWithString:@""];
        name.lineBreakMode = NSLineBreakByTruncatingTail;
        name.allowsExpansionToolTips = YES;
        _note = [NSTextField labelWithString:@""];
        _note.font = [NSFont systemFontOfSize:[NSFont smallSystemFontSize]];
        _note.alignment = NSTextAlignmentRight;
        _note.lineBreakMode = NSLineBreakByTruncatingTail;
        for (NSView *view in @[icon, name, _note]) {
            view.translatesAutoresizingMaskIntoConstraints = NO;
            [self addSubview:view];
        }
        self.imageView = icon;
        self.textField = name;
        // The name gives way to the note.
        [name setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow
                                       forOrientation:NSLayoutConstraintOrientationHorizontal];
        [_note setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow + 10
                                        forOrientation:NSLayoutConstraintOrientationHorizontal];
        [_note setContentHuggingPriority:NSLayoutPriorityDefaultHigh
                          forOrientation:NSLayoutConstraintOrientationHorizontal];
        [NSLayoutConstraint activateConstraints:@[
            [icon.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:2],
            [icon.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
            [icon.widthAnchor constraintEqualToConstant:16],
            [name.leadingAnchor constraintEqualToAnchor:icon.trailingAnchor constant:5],
            [name.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
            [name.widthAnchor constraintGreaterThanOrEqualToAnchor:self.widthAnchor multiplier:0.4],
            [_note.leadingAnchor constraintGreaterThanOrEqualToAnchor:name.trailingAnchor constant:8],
            [_note.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-4],
            [_note.firstBaselineAnchor constraintEqualToAnchor:name.firstBaselineAnchor],
        ]];
    }
    return self;
}

@end

#pragma mark - The sheet

@interface PlorgLinkPickerController () <NSOutlineViewDataSource, NSOutlineViewDelegate, NSSearchFieldDelegate>
@property (nonatomic, copy) NSString *playlistName;  // nil = import
@property (nonatomic, copy) NSString *playlistTitle;
@property (nonatomic, copy) NSString *relinking;
@property (nonatomic, copy) NSArray<NSString *> *folder;
@property (nonatomic, copy) void (^imported)(NSString *newName);
@end

@implementation PlorgLinkPickerController {
    NSSearchField *_search;
    NSOutlineView *_outline;
    NSScrollView *_scroll;
    NSStackView *_status;
    NSProgressIndicator *_spinner, *_importSpinner;
    NSTextField *_statusText, *_message;
    NSButton *_newFolder, *_newPlaylist, *_keepLinked, *_cancel, *_pick;
    NSPopUpButton *_start;

    PlorgPickerItem *_root;                     // nil until loaded
    NSArray<PlorgPickerItem *> *_topLevel;
    BOOL _searching, _importing;
    NSAlert *_nameAlert;
    NSString *_nameAlertText;
}

+ (void)linkPlaylist:(NSString *)playlistName title:(NSString *)title relinking:(NSString *)linkId
            inWindow:(NSWindow *)window {
    [[[self alloc] initForPlaylist:playlistName title:title relinking:linkId] presentIn:window];
}

+ (void)importToFolder:(NSArray<NSString *> *)folder inWindow:(NSWindow *)window
            completion:(void (^)(NSString *))completion {
    [[[self alloc] initForFolder:folder completion:completion] presentIn:window];
}

- (instancetype)initForPlaylist:(NSString *)playlistName title:(NSString *)title relinking:(NSString *)linkId {
    if ((self = [self init])) {
        _playlistName = [playlistName copy];
        _playlistTitle = [title copy];
        _relinking = [linkId copy];
        [self buildWindow];
    }
    return self;
}

- (instancetype)initForFolder:(NSArray<NSString *> *)folder completion:(void (^)(NSString *))completion {
    if ((self = [self init])) {
        _folder = [folder copy];
        _imported = [completion copy];
        [self buildWindow];
    }
    return self;
}

- (instancetype)init {
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 440, 520)
                                                   styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskResizable
                                                     backing:NSBackingStoreBuffered
                                                       defer:YES];
    window.contentMinSize = NSMakeSize(360, 380);
    return [super initWithWindow:window];
}

- (BOOL)importing {
    return self.playlistName == nil;
}

- (void)presentIn:(NSWindow *)window {
    if (!window) return;
    [self load];
    // The block keeps this object alive until the sheet is closed.
    [window beginSheet:self.window completionHandler:^(NSModalResponse response) {
        (void)response;
        (void)self;
    }];
}

- (void)dismiss {
    [self.window.sheetParent endSheet:self.window];
}

#pragma mark Building

- (NSButton *)button:(NSString *)title action:(SEL)action {
    return [NSButton buttonWithTitle:title target:self action:action];
}

static NSStackView *horizontal(NSArray<NSView *> *views) {
    NSStackView *row = [NSStackView stackViewWithViews:views];
    row.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    row.spacing = 8;
    return row;
}

static NSView *space() {
    NSView *view = [[NSView alloc] init];
    [view setContentHuggingPriority:1 forOrientation:NSLayoutConstraintOrientationHorizontal];
    return view;
}

- (void)buildWindow {
    NSString *heading = [NSString stringWithFormat:self.relinking ? @"Relink “%@” to a Traktor playlist"
                                                                  : @"Link “%@” to a Traktor playlist", self.playlistTitle];
    if (self.importing) {
        heading = self.folder.count == 0 ? @"New playlist from Traktor"
                                         : [NSString stringWithFormat:@"New playlist from Traktor in “%@”", self.folder.lastObject];
    }
    NSTextField *title = [NSTextField labelWithString:heading];
    title.font = [NSFont boldSystemFontOfSize:[NSFont systemFontSize]];
    title.lineBreakMode = NSLineBreakByTruncatingMiddle;
    title.allowsExpansionToolTips = YES;

    _search = [[NSSearchField alloc] init];
    _search.placeholderString = @"Search";
    _search.delegate = self;
    _search.target = self;
    _search.action = @selector(searchChanged:);
    _search.sendsSearchStringImmediately = YES;

    _outline = [[NSOutlineView alloc] init];
    NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:@"name"];
    [_outline addTableColumn:column];
    _outline.outlineTableColumn = column;
    _outline.headerView = nil;
    _outline.rowHeight = 22;
    _outline.style = NSTableViewStyleFullWidth;
    _outline.autosaveExpandedItems = NO;
    _outline.autoresizesOutlineColumn = NO;  // as wide as the list, however deep the rows
    _outline.dataSource = self;
    _outline.delegate = self;
    _outline.target = self;
    _outline.doubleAction = @selector(doubleClicked:);
    _outline.accessibilityLabel = @"Traktor playlists";
    _scroll = [[NSScrollView alloc] init];
    _scroll.documentView = _outline;
    _scroll.hasVerticalScroller = YES;
    _scroll.autohidesScrollers = YES;
    _scroll.borderType = NSBezelBorder;
    [_scroll.heightAnchor constraintGreaterThanOrEqualToConstant:120].active = YES;

    _message = [NSTextField wrappingLabelWithString:@""];
    _message.textColor = [NSColor secondaryLabelColor];
    _message.font = [NSFont systemFontOfSize:[NSFont smallSystemFontSize]];
    _message.hidden = YES;
    _cancel = [self button:@"Cancel" action:@selector(cancel:)];
    _cancel.keyEquivalent = @"\e";
    _pick = [self button:self.importing ? @"Import" : @"Link" action:@selector(pick:)];
    _pick.keyEquivalent = @"\r";
    _importSpinner = [[NSProgressIndicator alloc] init];
    _importSpinner.style = NSProgressIndicatorStyleSpinning;
    _importSpinner.controlSize = NSControlSizeSmall;
    _importSpinner.displayedWhenStopped = NO;

    NSMutableArray<NSView *> *rows = [NSMutableArray arrayWithArray:@[title, _search, _scroll]];
    if (self.importing) {
        _keepLinked = [NSButton checkboxWithTitle:@"Keep linked" target:self action:@selector(selectionChanged)];
        _keepLinked.toolTip = @"The new playlist and Traktor's are kept in step.";
        [rows addObject:_keepLinked];
    } else {
        _newFolder = [self button:@"New Folder..." action:@selector(newFolder:)];
        _newPlaylist = [self button:@"New Playlist..." action:@selector(newPlaylist:)];
        [rows addObject:horizontal(@[_newFolder, _newPlaylist, space()])];
        _start = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
        [_start addItemsWithTitles:@[@"Both sides' tracks", @"Traktor's tracks", @"foobar2000's tracks"]];
        _start.itemArray[0].tag = PlorgLinkStartBoth;
        _start.itemArray[1].tag = PlorgLinkStartRemote;
        _start.itemArray[2].tag = PlorgLinkStartFoobar;
        NSTextField *label = [NSTextField labelWithString:@"Start with:"];
        _start.accessibilityTitleUIElement = label;
        [rows addObject:horizontal(@[label, _start, space()])];
    }
    [rows addObject:_message];
    [rows addObject:horizontal(@[_importSpinner, space(), _cancel, _pick])];

    NSStackView *stack = [NSStackView stackViewWithViews:rows];
    stack.orientation = NSUserInterfaceLayoutOrientationVertical;
    stack.alignment = NSLayoutAttributeLeading;
    stack.spacing = 10;
    [stack setCustomSpacing:16 afterView:rows[rows.count - 3]];
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    NSView *content = self.window.contentView;
    [content addSubview:stack];
    [NSLayoutConstraint activateConstraints:@[
        [stack.topAnchor constraintEqualToAnchor:content.topAnchor constant:kPickerMargin],
        [stack.bottomAnchor constraintEqualToAnchor:content.bottomAnchor constant:-kPickerMargin],
        [stack.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:kPickerMargin],
        [stack.trailingAnchor constraintEqualToAnchor:content.trailingAnchor constant:-kPickerMargin],
    ]];
    for (NSView *row in rows) {
        [row.widthAnchor constraintEqualToAnchor:stack.widthAnchor].active = YES;
        // Long text must not widen the sheet; only the list grows with it.
        [row setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow
                                      forOrientation:NSLayoutConstraintOrientationHorizontal];
        if (row != _scroll) {
            [row setContentHuggingPriority:NSLayoutPriorityRequired - 1
                            forOrientation:NSLayoutConstraintOrientationVertical];
        }
    }

    _spinner = [[NSProgressIndicator alloc] init];
    _spinner.style = NSProgressIndicatorStyleSpinning;
    _spinner.controlSize = NSControlSizeSmall;
    _statusText = [NSTextField wrappingLabelWithString:@""];
    _statusText.alignment = NSTextAlignmentCenter;
    _statusText.textColor = [NSColor secondaryLabelColor];
    _status = [NSStackView stackViewWithViews:@[_spinner, _statusText]];
    _status.orientation = NSUserInterfaceLayoutOrientationVertical;
    _status.spacing = 8;
    _status.translatesAutoresizingMaskIntoConstraints = NO;
    [content addSubview:_status];
    [NSLayoutConstraint activateConstraints:@[
        [_status.centerXAnchor constraintEqualToAnchor:_scroll.centerXAnchor],
        [_status.centerYAnchor constraintEqualToAnchor:_scroll.centerYAnchor],
        [_status.widthAnchor constraintLessThanOrEqualToAnchor:_scroll.widthAnchor constant:-40],
    ]];

    self.window.initialFirstResponder = _search;
    [self showStatus:nil busy:NO];
    [self selectionChanged];
}

// In the middle of the list; nil = none.
- (void)showStatus:(NSString *)text busy:(BOOL)busy {
    _status.hidden = text == nil;
    _statusText.stringValue = text ?: @"";
    _spinner.hidden = !busy;
    if (busy) [_spinner startAnimation:nil];
    else [_spinner stopAnimation:nil];
}

- (void)showMessage:(NSString *)text {
    _message.stringValue = text ?: @"";
    _message.hidden = text.length == 0;
}

#pragma mark Loading

- (void)load {
    [self showStatus:@"Reading Traktor's collection..." busy:YES];
    __weak PlorgLinkPickerController *weakSelf = self;
    [[PlorgLinkService shared] loadTraktorTree:^(PlorgRemoteNode *root, NSString *error) {
        [weakSelf loaded:root error:error];
    }];
}

// foobar2000's playlist of this link is gone. (One whose Traktor playlist is
// gone does not show up here.)
static BOOL isDead(PlorgLinkInfo *link) {
    if (link.state != PlorgLinkStateBroken) return NO;
    auto manager = playlist_manager_v5::tryGet();
    if (manager.is_empty()) return NO;
    const t_size index = manager->find_playlist_by_guid(pfc::GUID_from_text(link.playlistGUID.UTF8String));
    return index >= manager->get_playlist_count();
}

- (void)loaded:(PlorgRemoteNode *)root error:(NSString *)error {
    if (!root) {
        [self showStatus:error ?: @"Traktor's collection can't be read." busy:NO];
        return;
    }
    NSMutableDictionary<NSString *, PlorgLinkInfo *> *links = [NSMutableDictionary dictionary];
    for (PlorgLinkInfo *link in [PlorgLinkService shared].links) links[link.remoteId] = link;
    _root = [PlorgPickerItem itemNamed:root.name folder:YES in:nil];
    _root.node = root;
    _root.expanded = YES;
    [self addChildren:root.children to:_root links:links];
    // Something new can be put at the top, so that must be there to select.
    _topLevel = self.importing ? _root.children : @[_root];
    [self showStatus:_root.children.count == 0 ? @"There are no playlists in Traktor." : nil busy:NO];
    [_outline reloadData];
    [self restoreExpanded:_topLevel];
    [self selectionChanged];
}

- (void)addChildren:(NSArray<PlorgRemoteNode *> *)nodes to:(PlorgPickerItem *)parent
              links:(NSDictionary<NSString *, PlorgLinkInfo *> *)links {
    for (PlorgRemoteNode *node in nodes) {
        PlorgPickerItem *item = [PlorgPickerItem itemNamed:node.name folder:node.isFolder in:parent];
        item.node = node;
        [parent.children addObject:item];
        if (node.isFolder) {
            [self addChildren:node.children to:item links:links];
            continue;
        }
        if (node.problem.length > 0) {
            item.problem = [[node.problem substringToIndex:1].localizedUppercaseString
                stringByAppendingString:[node.problem substringFromIndex:1]];
        }
        PlorgLinkInfo *link = links[node.remoteId];
        if (!link) continue;
        if (isDead(link)) {
            item.deadLink = link.linkId;
        } else {
            item.linkedTo = link.playlistName;
            if (!self.importing && !item.problem) item.problem = @"Linked already";
        }
    }
}

#pragma mark Search

- (void)searchChanged:(id)sender {
    (void)sender;
    if (!_root) return;
    NSString *text = [_search.stringValue stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    PlorgPickerItem *selected = [self selectedItem];
    const BOOL searching = text.length > 0;
    BOOL any = YES;
    if (searching) any = [_root showMatching:text];
    else [_root showAll];

    // What opens and closes here is not the user's doing.
    _searching = YES;
    [_outline reloadData];
    if (searching) {
        [_outline expandItem:nil expandChildren:YES];
    } else {
        [_outline collapseItem:nil collapseChildren:YES];
        [self restoreExpanded:_topLevel];
    }
    _searching = searching;
    [self showStatus:any ? nil : @"No playlist has that name." busy:NO];
    // With no row selected, the down arrow goes to the first playlist found.
    [self select:searching && selected.isFolder ? nil : selected];
    [self selectionChanged];
}

- (void)restoreExpanded:(NSArray<PlorgPickerItem *> *)items {
    for (PlorgPickerItem *item in items) {
        if (!item.expanded) continue;
        [_outline expandItem:item];
        [self restoreExpanded:item.children];
    }
}

- (BOOL)control:(NSControl *)control textView:(NSTextView *)textView doCommandBySelector:(SEL)command {
    if (control != _search) return NO;
    if (command == @selector(insertNewline:)) {
        [_pick performClick:nil];
        return YES;
    }
    if (command == @selector(cancelOperation:) && textView.string.length == 0) {
        [self cancel:nil];
        return YES;
    }
    if (command == @selector(moveDown:)) {
        [self.window makeFirstResponder:_outline];
        for (NSInteger row = 0; _outline.selectedRow < 0 && row < _outline.numberOfRows; row++) {
            PlorgPickerItem *item = [_outline itemAtRow:row];
            if (!item.isFolder && !item.problem) [self select:item];
        }
        return YES;
    }
    return NO;
}

#pragma mark Selecting

- (PlorgPickerItem *)selectedItem {
    const NSInteger row = _outline.selectedRow;
    return row < 0 ? nil : [_outline itemAtRow:row];
}

// nil = nothing
- (void)select:(PlorgPickerItem *)item {
    const NSInteger row = item ? [_outline rowForItem:item] : -1;
    if (row < 0) {
        [_outline deselectAll:nil];
        return;
    }
    [_outline selectRowIndexes:[NSIndexSet indexSetWithIndex:(NSUInteger)row] byExtendingSelection:NO];
    [_outline scrollRowToVisible:row];
}

- (void)selectionChanged {
    PlorgPickerItem *item = [self selectedItem];
    const BOOL isNew = item && !item.node;
    NSString *why = nil;
    if (_keepLinked.state == NSControlStateValueOn && item.linkedTo) why = @"This Traktor playlist is linked already.";
    [self showMessage:why];
    _pick.enabled = item && !item.isFolder && !why && !_importing;
    _start.enabled = !isNew;
    _newFolder.enabled = _newPlaylist.enabled = _root != nil;
}

- (void)doubleClicked:(id)sender {
    (void)sender;
    if (_outline.clickedRow < 0) return;
    PlorgPickerItem *item = [_outline itemAtRow:_outline.clickedRow];
    if (!item.isFolder) {
        if (item == [self selectedItem]) [_pick performClick:nil];
    } else if ([_outline isItemExpanded:item]) {
        [_outline collapseItem:item];
    } else {
        [_outline expandItem:item];
    }
}

#pragma mark New folders and playlists

- (PlorgPickerItem *)selectedFolder {
    PlorgPickerItem *item = [self selectedItem];
    if (!item) return _root;
    return item.isFolder ? item : item.parent;
}

- (void)newFolder:(id)sender {
    (void)sender;
    PlorgPickerItem *folder = [self selectedFolder];
    [self askName:@"New folder in Traktor" suggestion:@"New Folder" in:folder then:^(NSString *name) {
        for (PlorgPickerItem *item in folder.children) {
            if (item.isFolder && [item.name isEqualToString:name]) {
                [self reveal:item];
                return;
            }
        }
        [self add:name folder:YES to:folder];
    }];
}

- (void)newPlaylist:(id)sender {
    (void)sender;
    PlorgPickerItem *folder = [self selectedFolder];
    [self askName:@"New playlist in Traktor" suggestion:self.playlistTitle in:folder then:^(NSString *name) {
        [self add:name folder:NO to:folder];
    }];
}

- (void)add:(NSString *)name folder:(BOOL)isFolder to:(PlorgPickerItem *)parent {
    PlorgPickerItem *item = [PlorgPickerItem itemNamed:name folder:isFolder in:parent];
    [parent.children insertObject:item atIndex:0];
    if (_searching) {
        _search.stringValue = @"";
        [self searchChanged:nil];
    } else {
        [_outline reloadData];
    }
    [self showStatus:nil busy:NO];
    [self reveal:item];
}

- (void)reveal:(PlorgPickerItem *)item {
    NSMutableArray<PlorgPickerItem *> *folders = [NSMutableArray array];
    for (PlorgPickerItem *folder = item.parent; folder; folder = folder.parent) [folders insertObject:folder atIndex:0];
    for (PlorgPickerItem *folder in folders) [_outline expandItem:folder];
    [self select:item];
    [self.window makeFirstResponder:_outline];
    [self selectionChanged];
}

static NSString *trimmed(NSString *text) {
    return [text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
}

- (void)askName:(NSString *)question suggestion:(NSString *)name in:(PlorgPickerItem *)folder
           then:(void (^)(NSString *name))then {
    NSTextField *field = [[NSTextField alloc] initWithFrame:NSMakeRect(0, 0, 230, 22)];
    field.stringValue = name;
    field.delegate = self;
    field.accessibilityLabel = @"Name";
    _nameAlert = [[NSAlert alloc] init];
    _nameAlert.messageText = question;
    _nameAlertText = folder == _root ? @"At the top, outside of all folders."
                                     : [NSString stringWithFormat:@"In the folder “%@”.", folder.name];
    [_nameAlert addButtonWithTitle:@"Add"];
    [_nameAlert addButtonWithTitle:@"Cancel"];
    _nameAlert.accessoryView = field;
    [self checkName:name];
    _nameAlert.window.initialFirstResponder = field;
    __weak PlorgLinkPickerController *weakSelf = self;
    [_nameAlert beginSheetModalForWindow:self.window completionHandler:^(NSModalResponse response) {
        PlorgLinkPickerController *me = weakSelf;
        if (!me) return;
        me->_nameAlert = nil;
        if (response == NSAlertFirstButtonReturn) then(trimmed(field.stringValue));
    }];
}

- (void)checkName:(NSString *)name {
    NSString *problem = [[PlorgLinkService shared] problemWithTraktorName:trimmed(name)];
    _nameAlert.buttons.firstObject.enabled = problem == nil;
    _nameAlert.informativeText = problem ?: _nameAlertText;
    [_nameAlert layout];
}

- (void)controlTextDidChange:(NSNotification *)notification {
    NSTextField *field = notification.object;
    if (field != _search) [self checkName:field.stringValue];
}

#pragma mark Buttons

- (void)cancel:(id)sender {
    (void)sender;
    [self dismiss];
}

- (void)pick:(id)sender {
    (void)sender;
    PlorgPickerItem *item = [self selectedItem];
    if (!item || item.isFolder) return;
    PlorgLinkService *service = [PlorgLinkService shared];
    if (self.importing) {
        [self import:item];
        return;
    }
    if (item.deadLink) [service unlink:item.deadLink];
    item.deadLink = nil;

    const PlorgLinkStart start = (PlorgLinkStart)_start.selectedTag;
    NSString *problem;
    if (item.node && self.relinking) {
        problem = [service relink:self.relinking foobarPlaylist:nil traktorPlaylist:item.node start:start];
    } else if (item.node) {
        problem = [service linkPlaylist:self.playlistName toPlaylist:item.node start:start];
    } else {
        // Only a Traktor playlist that is there can take over a link.
        if (self.relinking) [service unlink:self.relinking];
        self.relinking = nil;
        problem = [service linkPlaylist:self.playlistName toNewPlaylist:item.name inFolder:item.parent.inside];
    }
    if (problem) {
        [self showMessage:problem];
        NSBeep();
    } else {
        [self dismiss];
    }
}

- (void)import:(PlorgPickerItem *)item {
    const BOOL linked = _keepLinked.state == NSControlStateValueOn;
    if (linked && item.deadLink) {
        [[PlorgLinkService shared] unlink:item.deadLink];
        item.deadLink = nil;
    }
    [self setImportRuns:YES];
    __weak PlorgLinkPickerController *weakSelf = self;
    [[PlorgLinkService shared] importTraktorPlaylist:item.node toFolder:self.folder linked:linked
                                          completion:^(NSString *newName, NSString *message) {
        [weakSelf imported:newName message:message];
    }];
}

- (void)setImportRuns:(BOOL)running {
    _importing = running;
    _outline.enabled = _search.enabled = _keepLinked.enabled = !running;
    if (running) [_importSpinner startAnimation:nil];
    else [_importSpinner stopAnimation:nil];
    [self selectionChanged];
}

- (void)imported:(NSString *)newName message:(NSString *)message {
    [self setImportRuns:NO];
    if (newName && self.imported) self.imported(newName);
    if (newName && message.length == 0) {
        [self dismiss];
        return;
    }
    [self showMessage:message];
    if (!newName) return;
    // It is there, so all that is left is to read the message.
    _pick.hidden = YES;
    _cancel.title = @"Close";
    _cancel.keyEquivalent = @"\r";
    _outline.enabled = _search.enabled = _keepLinked.enabled = NO;
}

#pragma mark The list

- (NSArray<PlorgPickerItem *> *)shownIn:(PlorgPickerItem *)item {
    if (item) return item.shown;
    return self.importing ? _root.shown : _topLevel;
}

- (NSInteger)outlineView:(NSOutlineView *)outline numberOfChildrenOfItem:(id)item {
    return (NSInteger)[self shownIn:item].count;
}

- (id)outlineView:(NSOutlineView *)outline child:(NSInteger)index ofItem:(id)item {
    return [self shownIn:item][(NSUInteger)index];
}

- (BOOL)outlineView:(NSOutlineView *)outline isItemExpandable:(id)item {
    return ((PlorgPickerItem *)item).isFolder;
}

- (void)outlineViewItemDidExpand:(NSNotification *)notification {
    if (!_searching) ((PlorgPickerItem *)notification.userInfo[@"NSObject"]).expanded = YES;
}

- (void)outlineViewItemDidCollapse:(NSNotification *)notification {
    if (!_searching) ((PlorgPickerItem *)notification.userInfo[@"NSObject"]).expanded = NO;
}

- (void)outlineViewSelectionDidChange:(NSNotification *)notification {
    (void)notification;
    [self selectionChanged];
}

- (BOOL)outlineView:(NSOutlineView *)outline shouldSelectItem:(id)item {
    return ((PlorgPickerItem *)item).problem == nil;
}

- (NSString *)outlineView:(NSOutlineView *)outline typeSelectStringForTableColumn:(NSTableColumn *)column item:(id)item {
    return ((PlorgPickerItem *)item).name;
}

- (NSView *)outlineView:(NSOutlineView *)outline viewForTableColumn:(NSTableColumn *)column item:(id)object {
    PlorgPickerItem *item = object;
    PlorgPickerCell *cell = [outline makeViewWithIdentifier:@"cell" owner:nil];
    if (!cell) {
        cell = [[PlorgPickerCell alloc] initWithFrame:NSZeroRect];
        cell.identifier = @"cell";
    }
    const BOOL isNew = !item.node;
    const BOOL usable = !item.problem;
    cell.textField.stringValue = item.name;
    cell.textField.textColor = usable ? [NSColor labelColor] : [NSColor tertiaryLabelColor];
    cell.imageView.image = [NSImage imageWithSystemSymbolName:item.isFolder ? @"folder" : @"music.note.list"
                                     accessibilityDescription:item.isFolder ? @"Folder" : @"Playlist"];
    cell.imageView.contentTintColor = usable ? nil : [NSColor tertiaryLabelColor];

    NSString *note = @"", *tip = nil;
    NSColor *color = usable ? [NSColor secondaryLabelColor] : [NSColor tertiaryLabelColor];
    if (item.linkedTo) tip = [NSString stringWithFormat:@"Linked to “%@”", item.linkedTo];
    if (item.deadLink) tip = @"The playlist it was linked to is gone.";
    if (isNew) {
        note = @"New";
        color = [NSColor controlAccentColor];
        tip = @"It is made when Traktor's collection is next written.";
    } else if (item.linkedTo) {
        note = @"Linked";
    } else if (item.problem) {
        note = item.problem;
        tip = item.problem;
    } else if (!item.isFolder) {
        const NSUInteger count = item.node.trackCount;
        note = count == 1 ? @"1 track"
                          : [NSString stringWithFormat:@"%@ tracks",
                             [NSNumberFormatter localizedStringFromNumber:@(count) numberStyle:NSNumberFormatterDecimalStyle]];
    }
    cell.note.stringValue = note;
    cell.note.textColor = color;
    cell.toolTip = tip;
    return cell;
}

@end
