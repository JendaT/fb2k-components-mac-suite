//
//  StrawberryImportPreviewController.mm
//  foo_jl_plorg
//

#import "StrawberryImportPreviewController.h"
#import "../Core/TreeNode.h"

#include "Bridge.h"

#include <optional>
#include <unordered_map>

using namespace jl::plorg;
namespace sheet = jl::plorg::strawberry_sheet;

// The outline view compares its items as objects, so there is one for each of the preview's.
@interface PlorgStrawberryItem : NSObject {
@public
    StrawberryItem *_item;
}
@end

@implementation PlorgStrawberryItem
@end

static StrawberryItem &itemOf(id object) {
    return *((PlorgStrawberryItem *)object)->_item;
}

// In the window's content, whose origin is at the bottom.
static NSRect frameOf(const jl::Rect &r) {
    return NSMakeRect(r.x, sheet::kSize.h - r.bottom(), r.w, r.h);
}

@interface StrawberryImportPreviewController ()
@property (nonatomic, strong) NSOutlineView *outlineView;
@property (nonatomic, strong) NSScrollView *scrollView;
@property (nonatomic, strong) NSTextField *statusLabel;
@property (nonatomic, strong) NSButton *importButton;
@property (nonatomic, strong) NSButton *selectAllButton;
@end

@implementation StrawberryImportPreviewController {
    std::optional<StrawberryPreview> _preview;
    std::unordered_map<StrawberryItem *, PlorgStrawberryItem *> _items;
}

- (instancetype)initWithServices:(StrawberryPreview::Services)services {
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, sheet::kSize.w, sheet::kSize.h)
                                                   styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskResizable
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
    window.title = @(sheet::kTitle);
    window.minSize = NSMakeSize(sheet::kMinSize.w, sheet::kMinSize.h);

    self = [super initWithWindow:window];
    if (self) {
        _preview.emplace(std::move(services));
        [self setupUI];
    }
    return self;
}

- (void)setupUI {
    NSView *contentView = self.window.contentView;

    // Create scroll view for outline view
    self.scrollView = [[NSScrollView alloc] initWithFrame:frameOf(sheet::kListFrame)];
    self.scrollView.hasVerticalScroller = YES;
    self.scrollView.hasHorizontalScroller = NO;
    self.scrollView.autohidesScrollers = YES;
    self.scrollView.borderType = NSBezelBorder;
    self.scrollView.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;

    // Create outline view
    self.outlineView = [[NSOutlineView alloc] initWithFrame:self.scrollView.bounds];
    self.outlineView.dataSource = self;
    self.outlineView.delegate = self;
    self.outlineView.headerView = nil;
    self.outlineView.floatsGroupRows = NO;
    self.outlineView.allowsMultipleSelection = NO;
    self.outlineView.indentationPerLevel = sheet::kIndent;
    self.outlineView.rowHeight = sheet::kRowHeight;
    self.outlineView.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;

    // Checkbox column
    NSTableColumn *checkColumn = [[NSTableColumn alloc] initWithIdentifier:@"CheckColumn"];
    checkColumn.width = checkColumn.minWidth = checkColumn.maxWidth = sheet::kTickWidth;
    checkColumn.resizingMask = NSTableColumnNoResizing;
    [self.outlineView addTableColumn:checkColumn];

    // Name column
    NSTableColumn *nameColumn = [[NSTableColumn alloc] initWithIdentifier:@"NameColumn"];
    nameColumn.resizingMask = NSTableColumnAutoresizingMask;
    [self.outlineView addTableColumn:nameColumn];
    self.outlineView.outlineTableColumn = nameColumn;

    // Count column
    NSTableColumn *countColumn = [[NSTableColumn alloc] initWithIdentifier:@"CountColumn"];
    countColumn.width = countColumn.minWidth = sheet::kCountWidth;
    countColumn.maxWidth = sheet::kCountMaxWidth;
    countColumn.resizingMask = NSTableColumnNoResizing;
    [self.outlineView addTableColumn:countColumn];

    self.outlineView.columnAutoresizingStyle = NSTableViewFirstColumnOnlyAutoresizingStyle;
    self.scrollView.documentView = self.outlineView;
    [contentView addSubview:self.scrollView];

    // Status label
    self.statusLabel = [[NSTextField alloc] initWithFrame:frameOf(sheet::kStatusFrame)];
    self.statusLabel.bordered = NO;
    self.statusLabel.drawsBackground = NO;
    self.statusLabel.editable = NO;
    self.statusLabel.selectable = NO;
    self.statusLabel.font = [NSFont systemFontOfSize:[NSFont smallSystemFontSize]];
    self.statusLabel.textColor = [NSColor secondaryLabelColor];
    self.statusLabel.autoresizingMask = NSViewMaxXMargin | NSViewMaxYMargin;
    [contentView addSubview:self.statusLabel];

    // Select All / Deselect All button
    self.selectAllButton = [[NSButton alloc] initWithFrame:frameOf(sheet::kToggleFrame)];
    self.selectAllButton.bezelStyle = NSBezelStyleRounded;
    self.selectAllButton.target = self;
    self.selectAllButton.action = @selector(toggleSelectAll:);
    self.selectAllButton.autoresizingMask = NSViewMaxXMargin | NSViewMinYMargin;
    [contentView addSubview:self.selectAllButton];

    // Cancel button
    NSButton *cancelButton = [[NSButton alloc] initWithFrame:frameOf(sheet::kCancelFrame)];
    cancelButton.title = @(sheet::kCancel);
    cancelButton.bezelStyle = NSBezelStyleRounded;
    cancelButton.target = self;
    cancelButton.action = @selector(cancelImport:);
    cancelButton.autoresizingMask = NSViewMinXMargin | NSViewMaxYMargin;
    [contentView addSubview:cancelButton];

    // Import button
    self.importButton = [[NSButton alloc] initWithFrame:frameOf(sheet::kImportFrame)];
    self.importButton.title = @(sheet::kImport);
    self.importButton.bezelStyle = NSBezelStyleRounded;
    self.importButton.keyEquivalent = @"\r";  // Default button
    self.importButton.target = self;
    self.importButton.action = @selector(performImport:);
    self.importButton.autoresizingMask = NSViewMinXMargin | NSViewMaxYMargin;
    [contentView addSubview:self.importButton];

    [self showState];
    [self.window center];
}

- (void)showState {
    self.statusLabel.stringValue = jl::ns(_preview->status());
    self.selectAllButton.title = @(_preview->toggleTitle());
    self.importButton.enabled = _preview->canImport();
}

- (void)loadDatabase:(const std::string &)path {
    if (!self.window.sheetParent && !self.window.isVisible) {
        return;
    }
    _preview->load(path);
    [self.outlineView reloadData];
    [self.outlineView expandItem:nil expandChildren:YES];
    [self showState];
}

- (void)ticksChanged {
    [self.outlineView reloadData];
    [self showState];
}

#pragma mark - Actions

- (void)toggleSelectAll:(id)sender {
    _preview->toggleAll();
    [self ticksChanged];
}

- (void)cancelImport:(id)sender {
    _preview->cancelled();
    [self.window.sheetParent endSheet:self.window returnCode:NSModalResponseCancel];
}

- (void)performImport:(id)sender {
    const std::vector<FoundPlaylist> chosen = _preview->chosen();
    [self.window.sheetParent endSheet:self.window returnCode:NSModalResponseOK];
    [self.delegate strawberryImportDidComplete:chosen targetFolder:self.targetFolder];
}

- (void)checkboxClicked:(NSButton *)checkbox {
    NSInteger row = [self.outlineView rowForView:checkbox];
    if (row < 0) return;
    _preview->click(itemOf([self.outlineView itemAtRow:row]));
    [self ticksChanged];
}

#pragma mark - NSOutlineViewDataSource

- (const std::vector<std::unique_ptr<StrawberryItem>> &)childrenOf:(id)item {
    return item ? itemOf(item).children : _preview->top();
}

- (NSInteger)outlineView:(NSOutlineView *)outlineView numberOfChildrenOfItem:(id)item {
    return (NSInteger)[self childrenOf:item].size();
}

- (id)outlineView:(NSOutlineView *)outlineView child:(NSInteger)index ofItem:(id)item {
    StrawberryItem *child = [self childrenOf:item].at((size_t)index).get();
    PlorgStrawberryItem *__strong &object = _items[child];
    if (!object) {
        object = [[PlorgStrawberryItem alloc] init];
        object->_item = child;
    }
    return object;
}

- (BOOL)outlineView:(NSOutlineView *)outlineView isItemExpandable:(id)item {
    return itemOf(item).isFolder;
}

#pragma mark - NSOutlineViewDelegate

- (NSView *)outlineView:(NSOutlineView *)outlineView viewForTableColumn:(NSTableColumn *)tableColumn item:(id)item {
    const StrawberryItem &shown = itemOf(item);

    // Checkbox column
    if ([tableColumn.identifier isEqualToString:@"CheckColumn"]) {
        NSButton *checkbox = [outlineView makeViewWithIdentifier:@"CheckCell" owner:self];
        if (!checkbox) {
            checkbox = [[NSButton alloc] initWithFrame:NSMakeRect(0, 0, 18, 18)];
            checkbox.identifier = @"CheckCell";
            checkbox.buttonType = NSButtonTypeSwitch;
            checkbox.title = @"";
            checkbox.target = self;
            checkbox.action = @selector(checkboxClicked:);
        }

        const auto tick = shown.tick();
        checkbox.allowsMixedState = tick == StrawberryItem::Tick::Some;
        checkbox.state = tick == StrawberryItem::Tick::On ? NSControlStateValueOn
                         : tick == StrawberryItem::Tick::Some ? NSControlStateValueMixed : NSControlStateValueOff;

        return checkbox;
    }

    // Name column
    if ([tableColumn.identifier isEqualToString:@"NameColumn"]) {
        NSTableCellView *cellView = [outlineView makeViewWithIdentifier:@"NameCell" owner:self];
        if (!cellView) {
            cellView = [[NSTableCellView alloc] initWithFrame:NSMakeRect(0, 0, 200, 20)];
            cellView.identifier = @"NameCell";

            NSImageView *imageView = [[NSImageView alloc] initWithFrame:NSZeroRect];
            imageView.translatesAutoresizingMaskIntoConstraints = NO;
            imageView.imageScaling = NSImageScaleProportionallyUpOrDown;
            [cellView addSubview:imageView];
            cellView.imageView = imageView;

            NSTextField *textField = [[NSTextField alloc] initWithFrame:NSZeroRect];
            textField.translatesAutoresizingMaskIntoConstraints = NO;
            textField.bordered = NO;
            textField.drawsBackground = NO;
            textField.editable = NO;
            textField.selectable = NO;
            textField.font = [NSFont systemFontOfSize:[NSFont systemFontSize]];
            textField.lineBreakMode = NSLineBreakByTruncatingTail;
            [cellView addSubview:textField];
            cellView.textField = textField;

            [NSLayoutConstraint activateConstraints:@[
                [imageView.leadingAnchor constraintEqualToAnchor:cellView.leadingAnchor],
                [imageView.centerYAnchor constraintEqualToAnchor:cellView.centerYAnchor],
                [imageView.widthAnchor constraintEqualToConstant:sheet::kIconSize],
                [imageView.heightAnchor constraintEqualToConstant:sheet::kIconSize],
                [textField.leadingAnchor constraintEqualToAnchor:imageView.trailingAnchor constant:sheet::kIconGap],
                [textField.trailingAnchor constraintEqualToAnchor:cellView.trailingAnchor],
                [textField.centerYAnchor constraintEqualToAnchor:cellView.centerYAnchor]
            ]];
        }

        cellView.textField.stringValue = jl::ns(shown.name);
        cellView.imageView.image = [NSImage imageWithSystemSymbolName:shown.isFolder ? @"folder" : @"music.note.list"
                                             accessibilityDescription:@(shown.isFolder ? sheet::kFolder : sheet::kPlaylist)];

        return cellView;
    }

    // Count column
    if ([tableColumn.identifier isEqualToString:@"CountColumn"]) {
        NSTextField *textField = [outlineView makeViewWithIdentifier:@"CountCell" owner:self];
        if (!textField) {
            textField = [[NSTextField alloc] initWithFrame:NSMakeRect(0, 0, 50, 20)];
            textField.identifier = @"CountCell";
            textField.bordered = NO;
            textField.drawsBackground = NO;
            textField.editable = NO;
            textField.selectable = NO;
            textField.font = [NSFont systemFontOfSize:[NSFont smallSystemFontSize]];
            textField.textColor = [NSColor secondaryLabelColor];
            textField.alignment = NSTextAlignmentRight;
        }

        textField.stringValue = jl::ns(shown.count());
        return textField;
    }

    return nil;
}

@end
