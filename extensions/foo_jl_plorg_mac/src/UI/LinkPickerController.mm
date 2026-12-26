//
//  LinkPickerController.mm
//  foo_plorg_mac
//
//  A sheet with Traktor's folders and playlists. See LinkPickerController.h.
//

#import "LinkPickerController.h"

#import "../Integration/LinkService.h"

#include "Bridge.h"
#include "plorg/LinkPickerModel.h"
#include "plorg/fb2k/FoobarPlaylists.h"

#include <optional>
#include <unordered_map>

using namespace jl::plorg;

static const CGFloat kPickerMargin = 20;

#pragma mark - What the list shows

// The outline view compares its items as objects, so there is one for each of the model's.
@interface PlorgPickerItem : NSObject {
@public
    PickerItem *_item;
}
@end

@implementation PlorgPickerItem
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

    std::optional<LinkPickerModel> _model;
    std::unordered_map<PickerItem *, PlorgPickerItem *> _items;
    BOOL _filling;  // what opens, closes and is selected is not the user's doing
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
    return [self initFor:{.playlistName = jl::str(playlistName), .title = jl::str(title), .relinking = jl::optStr(linkId)}];
}

- (instancetype)initForFolder:(NSArray<NSString *> *)folder completion:(void (^)(NSString *))completion {
    return [self initFor:{.folder = jl::strs(folder), .imported = [completion](const std::string &newName) { completion(jl::ns(newName)); }}];
}

- (instancetype)initFor:(LinkPickerModel::Purpose)purpose {
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, picker_sheet::kSize.w, picker_sheet::kSize.h)
                                                   styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskResizable
                                                     backing:NSBackingStoreBuffered
                                                       defer:YES];
    window.contentMinSize = NSMakeSize(picker_sheet::kMinSize.w, picker_sheet::kMinSize.h);
    if ((self = [super initWithWindow:window])) {
        __weak PlorgLinkPickerController *weakSelf = self;
        _model.emplace(
            LinkPickerModel::Services{playlistLinks(), makePlaylistIds(), [](size_t number) {
                return jl::str([NSNumberFormatter localizedStringFromNumber:@(number) numberStyle:NSNumberFormatterDecimalStyle]);
            }},
            std::move(purpose),
            LinkPickerModel::View{[weakSelf] { [weakSelf loaded]; }, [weakSelf] { [weakSelf refresh]; }, [weakSelf] { [weakSelf dismiss]; }});
        [self buildWindow];
    }
    return self;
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
    NSTextField *title = [NSTextField labelWithString:jl::ns(_model->heading())];
    title.font = [NSFont boldSystemFontOfSize:[NSFont systemFontSize]];
    title.lineBreakMode = NSLineBreakByTruncatingMiddle;
    title.allowsExpansionToolTips = YES;

    _search = [[NSSearchField alloc] init];
    _search.placeholderString = @(picker_sheet::kSearch);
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
    _outline.accessibilityLabel = @(picker_sheet::kList);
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
    _cancel = [self button:@(picker_sheet::kCancel) action:@selector(cancel:)];
    _cancel.keyEquivalent = @"\e";
    _pick = [self button:jl::ns(_model->pickTitle()) action:@selector(pick:)];
    _pick.keyEquivalent = @"\r";
    _importSpinner = [[NSProgressIndicator alloc] init];
    _importSpinner.style = NSProgressIndicatorStyleSpinning;
    _importSpinner.controlSize = NSControlSizeSmall;
    _importSpinner.displayedWhenStopped = NO;

    NSMutableArray<NSView *> *rows = [NSMutableArray arrayWithArray:@[title, _search, _scroll]];
    if (_model->importing()) {
        _keepLinked = [NSButton checkboxWithTitle:@(picker_sheet::kKeepLinked) target:self action:@selector(keepLinkedChanged:)];
        _keepLinked.toolTip = @(picker_sheet::kKeepLinkedTip);
        [rows addObject:_keepLinked];
    } else {
        _newFolder = [self button:@(picker_sheet::kNewFolder) action:@selector(newFolder:)];
        _newPlaylist = [self button:@(picker_sheet::kNewPlaylist) action:@selector(newPlaylist:)];
        [rows addObject:horizontal(@[_newFolder, _newPlaylist, space()])];
        _start = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
        for (const picker_sheet::Start &choice : picker_sheet::kStarts) {
            [_start addItemWithTitle:@(choice.title)];
            _start.lastItem.tag = (NSInteger)choice.start;
        }
        NSTextField *label = [NSTextField labelWithString:@(picker_sheet::kStartWith)];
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
    [self showStatus];
    [self refresh];
}

// In the middle of the list
- (void)showStatus {
    const auto &status = _model->status();
    const BOOL busy = status && status->busy;
    _status.hidden = !status;
    _statusText.stringValue = status ? jl::ns(status->text) : @"";
    _spinner.hidden = !busy;
    if (busy) [_spinner startAnimation:nil];
    else [_spinner stopAnimation:nil];
}

- (void)refresh {
    _message.stringValue = jl::ns(_model->message());
    _message.hidden = _model->message().empty();
    const LinkPickerModel::Buttons buttons = _model->buttons();
    _pick.enabled = buttons.pick;
    _start.enabled = buttons.start;
    _newFolder.enabled = _newPlaylist.enabled = buttons.create;
    _outline.enabled = _search.enabled = buttons.list;
    _keepLinked.enabled = buttons.keepLinked;
    if (buttons.busy) [_importSpinner startAnimation:nil];
    else [_importSpinner stopAnimation:nil];
    if (!buttons.finished) return;
    _pick.hidden = YES;
    _cancel.title = @(picker_sheet::kClose);
    _cancel.keyEquivalent = @"\r";
}

#pragma mark Loading

- (void)load {
    _model->load();
    [self showStatus];
}

- (void)loaded {
    [self showStatus];
    _filling = YES;
    [_outline reloadData];
    [self restoreExpanded:_model->top()];
    _filling = NO;
    [self refresh];
}

- (PlorgPickerItem *)itemFor:(PickerItem *)item {
    PlorgPickerItem *__strong &object = _items[item];
    if (!object) {
        object = [[PlorgPickerItem alloc] init];
        object->_item = item;
    }
    return object;
}

#pragma mark Search

- (void)searchChanged:(id)sender {
    (void)sender;
    const auto found = _model->search(jl::str(_search.stringValue));
    if (!found) return;
    _filling = YES;
    [_outline reloadData];
    if (found->all) {
        [_outline collapseItem:nil collapseChildren:YES];
        [self restoreExpanded:_model->top()];
    } else {
        [_outline expandItem:nil expandChildren:YES];
    }
    [self showStatus];
    [self select:found->select];
    _filling = NO;
    _model->select([self selectedItem]);
}

- (void)restoreExpanded:(const std::vector<PickerItem *> &)items {
    for (PickerItem *item : items) {
        if (!item->expanded) continue;
        [_outline expandItem:[self itemFor:item]];
        std::vector<PickerItem *> children;
        for (const auto &child : item->children) children.push_back(child.get());
        [self restoreExpanded:children];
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
        if (_outline.selectedRow < 0) {
            std::vector<PickerItem *> rows;
            for (NSInteger row = 0; row < _outline.numberOfRows; row++) rows.push_back([self itemAtRow:row]);
            if (PickerItem *item = LinkPickerModel::firstPick(rows)) [self select:item];
        }
        return YES;
    }
    return NO;
}

#pragma mark Selecting

- (PickerItem *)itemAtRow:(NSInteger)row {
    return row < 0 ? nullptr : ((PlorgPickerItem *)[_outline itemAtRow:row])->_item;
}

- (PickerItem *)selectedItem {
    return [self itemAtRow:_outline.selectedRow];
}

// null = nothing
- (void)select:(PickerItem *)item {
    const NSInteger row = item ? [_outline rowForItem:[self itemFor:item]] : -1;
    if (row < 0) {
        [_outline deselectAll:nil];
        return;
    }
    [_outline selectRowIndexes:[NSIndexSet indexSetWithIndex:(NSUInteger)row] byExtendingSelection:NO];
    [_outline scrollRowToVisible:row];
}

- (void)keepLinkedChanged:(id)sender {
    (void)sender;
    _model->setKeepLinked(_keepLinked.state == NSControlStateValueOn);
}

- (void)doubleClicked:(id)sender {
    (void)sender;
    if (_outline.clickedRow < 0) return;
    PlorgPickerItem *object = [_outline itemAtRow:_outline.clickedRow];
    if (!object->_item->isFolder) {
        if (object->_item == [self selectedItem]) [_pick performClick:nil];
    } else if ([_outline isItemExpanded:object]) {
        [_outline collapseItem:object];
    } else {
        [_outline expandItem:object];
    }
}

#pragma mark New folders and playlists

- (void)newFolder:(id)sender {
    (void)sender;
    [self ask:_model->newFolder()];
}

- (void)newPlaylist:(id)sender {
    (void)sender;
    [self ask:_model->newPlaylist()];
}

- (void)add:(NSString *)name for:(const LinkPickerModel::NameQuestion &)question {
    const bool wasSearching = _model->searching();
    const LinkPickerModel::Added added = _model->add(question, jl::str(name));
    if (added.isNew) {
        if (wasSearching) {
            _search.stringValue = @"";
            [self searchChanged:nil];
        } else {
            [_outline reloadData];
        }
        [self showStatus];
    }
    [self reveal:&added.item];
}

- (void)reveal:(PickerItem *)item {
    std::vector<PickerItem *> folders;
    for (PickerItem *folder = item->parent; folder; folder = folder->parent) folders.insert(folders.begin(), folder);
    for (PickerItem *folder : folders) [_outline expandItem:[self itemFor:folder]];
    [self select:item];
    [self.window makeFirstResponder:_outline];
    _model->select([self selectedItem]);
}

- (void)ask:(LinkPickerModel::NameQuestion)question {
    NSTextField *field = [[NSTextField alloc] initWithFrame:NSMakeRect(0, 0, 230, 22)];
    field.stringValue = jl::ns(question.suggestion);
    field.delegate = self;
    field.accessibilityLabel = @(picker_sheet::kNameField);
    _nameAlert = [[NSAlert alloc] init];
    _nameAlert.messageText = jl::ns(question.title);
    _nameAlertText = jl::ns(question.place);
    [_nameAlert addButtonWithTitle:@(picker_sheet::kAdd)];
    [_nameAlert addButtonWithTitle:@(picker_sheet::kCancel)];
    _nameAlert.accessoryView = field;
    [self checkName:field.stringValue];
    _nameAlert.window.initialFirstResponder = field;
    __weak PlorgLinkPickerController *weakSelf = self;
    [_nameAlert beginSheetModalForWindow:self.window completionHandler:^(NSModalResponse response) {
        PlorgLinkPickerController *me = weakSelf;
        if (!me) return;
        me->_nameAlert = nil;
        if (response == NSAlertFirstButtonReturn) [me add:field.stringValue for:question];
    }];
}

- (void)checkName:(NSString *)name {
    const auto problem = _model->whyNotName(jl::str(name));
    _nameAlert.buttons.firstObject.enabled = !problem;
    _nameAlert.informativeText = problem ? jl::ns(*problem) : _nameAlertText;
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
    if (!_model->pick(_start ? (LinkStart)_start.selectedTag : LinkStart::Both)) NSBeep();
}

#pragma mark The list

- (const std::vector<PickerItem *> &)shownIn:(PlorgPickerItem *)object {
    return object ? object->_item->shown : _model->top();
}

- (NSInteger)outlineView:(NSOutlineView *)outline numberOfChildrenOfItem:(id)item {
    return (NSInteger)[self shownIn:item].size();
}

- (id)outlineView:(NSOutlineView *)outline child:(NSInteger)index ofItem:(id)item {
    return [self itemFor:[self shownIn:item][(size_t)index]];
}

- (BOOL)outlineView:(NSOutlineView *)outline isItemExpandable:(id)item {
    return ((PlorgPickerItem *)item)->_item->isFolder;
}

- (void)outlineViewItemDidExpand:(NSNotification *)notification {
    [self item:notification.userInfo[@"NSObject"] expanded:true];
}

- (void)outlineViewItemDidCollapse:(NSNotification *)notification {
    [self item:notification.userInfo[@"NSObject"] expanded:false];
}

- (void)item:(PlorgPickerItem *)object expanded:(bool)expanded {
    if (!_filling) _model->expansionChanged(*object->_item, expanded);
}

- (void)outlineViewSelectionDidChange:(NSNotification *)notification {
    (void)notification;
    if (!_filling) _model->select([self selectedItem]);
}

- (BOOL)outlineView:(NSOutlineView *)outline shouldSelectItem:(id)item {
    return !((PlorgPickerItem *)item)->_item->problem;
}

- (NSString *)outlineView:(NSOutlineView *)outline typeSelectStringForTableColumn:(NSTableColumn *)column item:(id)item {
    return jl::ns(((PlorgPickerItem *)item)->_item->name);
}

- (NSView *)outlineView:(NSOutlineView *)outline viewForTableColumn:(NSTableColumn *)column item:(id)object {
    const PickerItem &item = *((PlorgPickerItem *)object)->_item;
    const LinkPickerModel::Row row = _model->row(item);
    PlorgPickerCell *cell = [outline makeViewWithIdentifier:@"cell" owner:nil];
    if (!cell) {
        cell = [[PlorgPickerCell alloc] initWithFrame:NSZeroRect];
        cell.identifier = @"cell";
    }
    cell.textField.stringValue = jl::ns(row.name);
    cell.textField.textColor = row.usable ? [NSColor labelColor] : [NSColor tertiaryLabelColor];
    cell.imageView.image = [NSImage imageWithSystemSymbolName:item.isFolder ? @"folder" : @"music.note.list"
                                     accessibilityDescription:item.isFolder ? @"Folder" : @"Playlist"];
    cell.imageView.contentTintColor = row.usable ? nil : [NSColor tertiaryLabelColor];
    cell.note.stringValue = jl::ns(row.note);
    cell.note.textColor = row.isNew ? [NSColor controlAccentColor] : row.usable ? [NSColor secondaryLabelColor] : [NSColor tertiaryLabelColor];
    cell.toolTip = row.toolTip ? jl::ns(*row.toolTip) : nil;
    return cell;
}

@end
