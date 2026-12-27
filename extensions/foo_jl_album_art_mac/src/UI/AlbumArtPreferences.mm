//
//  AlbumArtPreferences.mm
//  foo_jl_album_art_mac
//

#import "AlbumArtPreferences.h"
#import "SaveDialogs.h"
#import "../Integration/OnlineSearch.h"
#include "../Integration/ComponentInfo.h"
#import "../../../../shared/PreferencesCommon.h"
#include "Bridge.h"
#include "Services.h"
#include "album_art/ArtPreferences.h"
#include "album_art/fb2k/HostCovers.h"
#include "album_art/fb2k/HostPanel.h"

#include <algorithm>

using jl::SettingRow;
using Kind = jl::SettingRow::Kind;

static const CGFloat kWidth = 460, kTop = 20, kControlLeft = 200, kGap = 8, kListRow = 18, kLongNote = 28, kNoteButton = 56;

@interface AlbumArtFlippedView : NSView
@end
@implementation AlbumArtFlippedView
- (BOOL)isFlipped { return YES; }
@end

namespace {
struct ShownRow {
    SettingRow row;
    NSControl *control = nil;                                      // nil for a heading or a text that never changes
};
}

@interface AlbumArtPreferences () <NSTableViewDataSource, NSTableViewDelegate>
@end

@implementation AlbumArtPreferences {
    AlbumArtFlippedView *_page;
    std::vector<ShownRow> _rows;                                   // a control's tag is its index here
    std::shared_ptr<jl::SettingsStore> _settings;
    jl::ObserverList<>::Token _changes, _coverChanges;
    NSTableView *_folderTable, *_coverTable;
    std::vector<std::string> _folders;                             // to leave alone, as the host names them
    std::vector<jl::album_art::SavedRow> _covers;
    std::shared_ptr<jl::LocalCalendar> _calendar;
    NSButton *_remove, *_show, *_undo;
}

- (instancetype)init {
    self = [super initWithNibName:nil bundle:nil];
    if (self) {
        _settings = AlbumArtSettings();
        __weak AlbumArtPreferences *weakSelf = self;
        _calendar = jl::makeCalendar({.date = jl::DateStyle::Short, .time = jl::DateStyle::Short});
        _coverChanges = jl::album_art::coverLog()->changed().add([weakSelf] { [weakSelf showValues]; });
        _changes = jl::album_art::artSettingsChanged().add([weakSelf] { [weakSelf showValues]; });
        // The choice remembered by a save, and a sign-in to TIDAL, come from elsewhere without a word.
        [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(windowIsKey:) name:NSWindowDidBecomeKeyNotification object:nil];
    }
    return self;
}

- (void)loadView {
    _page = [[AlbumArtFlippedView alloc] initWithFrame:NSMakeRect(0, 0, kWidth, 0)];
    [self buildUI];
    // The page scrolls when the preferences window is shorter than it.
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:_page.frame];
    scroll.hasVerticalScroller = YES;
    scroll.autohidesScrollers = YES;
    scroll.borderType = NSNoBorder;
    scroll.drawsBackground = NO;
    scroll.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    scroll.documentView = _page;
    self.view = scroll;
}

- (void)viewWillAppear {
    [super viewWillAppear];
    [self showValues];
}

- (void)windowIsKey:(NSNotification *)notification {
    if (self.viewLoaded && notification.object == self.view.window) [self showValues];
}

#pragma mark - Building the page

- (void)buildUI {
    CGFloat y = kTop;
    NSTextField *title = JLCreatePreferencesTitle(@JL_PREFERENCES_TITLE);
    [self add:title at:NSMakePoint(JLPrefsLeftMargin, y)];
    JLAddPreferencesInfoButton(_page, title, self, @selector(showComponentInfo:));
    y += 30;

    const std::vector<SettingRow> rows = jl::album_art::artPage({.tidal = AlbumArtTidalState, .automatic = [] { return jl::album_art::autoCovers().state(); },
                                                                         .selected = [] { return jl::album_art::autoCovers().selected(); },
                                                                         .shown = [] { return jl::album_art::coverCache()->size(); }});
    for (std::size_t i = 0; i < rows.size(); ++i) {
        const BOOL goesOn = i + 1 < rows.size() && rows[i + 1].sameLine;
        const CGFloat height = [self addRow:rows[i] at:y goesOn:goesOn];
        if (!goesOn) y += height;
    }
    [_page setFrameSize:NSMakeSize(kWidth, y + kTop)];
    [self showValues];
}

/// Gives the height of its line.
- (CGFloat)addRow:(const SettingRow &)row at:(CGFloat)y goesOn:(BOOL)goesOn {
    NSString *label = jl::ns(row.label);
    NSControl *control = nil;
    CGFloat height = JLPrefsRowHeight;
    switch (row.kind) {
        case Kind::Heading:
            [self add:JLCreateSectionHeader(label) at:NSMakePoint(JLPrefsLeftMargin, y + kGap)];
            height = 22 + kGap;
            break;
        case Kind::Note:
            if (row.id == jl::album_art::kRowSkipFolders) {
                height = [self addFolderList:label at:y];
            } else if (row.id == jl::album_art::kRowSavedCovers) {
                height = [self addCoverListAt:y];
            } else if (row.format && !row.sameLine) {              // a line of its own, which may be long
                NSTextField *text = JLCreateHelperText(@"");
                text.lineBreakMode = NSLineBreakByWordWrapping;
                text.maximumNumberOfLines = 2;
                text.cell.truncatesLastVisibleLine = YES;
                text.frame = NSMakeRect(JLPrefsLeftMargin + JLPrefsIndent, y + 2, kWidth - 2 * JLPrefsLeftMargin - JLPrefsIndent - (goesOn ? kNoteButton + kGap : 0), kLongNote);
                [_page addSubview:text];
                control = text;
                height = kLongNote + kGap;
            } else if (row.format) {                               // beside the control before it, up to the margin
                const CGFloat left = NSMaxX(_rows.back().control.frame) + kGap;
                control = JLCreateHelperText(@"");
                control.frame = NSMakeRect(left, y + 3, kWidth - JLPrefsLeftMargin - left, 14);
                [_page addSubview:control];
            } else if (goesOn) {
                [self addLabel:label at:y];
            } else {
                NSTextField *text = [NSTextField wrappingLabelWithString:label];
                text.font = [NSFont systemFontOfSize:10];
                text.textColor = NSColor.tertiaryLabelColor;
                text.selectable = NO;
                const CGFloat width = kWidth - 2 * JLPrefsLeftMargin - JLPrefsIndent;
                text.frame = NSMakeRect(JLPrefsLeftMargin + JLPrefsIndent, y + 2, width, ceil([text.cell cellSizeForBounds:NSMakeRect(0, 0, width, CGFLOAT_MAX)].height));
                [_page addSubview:text];
                height = text.frame.size.height + kGap;
            }
            break;
        case Kind::Toggle:
            control = [NSButton checkboxWithTitle:label target:nil action:nil];
            control.controlSize = NSControlSizeSmall;
            control.font = [NSFont systemFontOfSize:11];
            [self add:control at:NSMakePoint(kControlLeft, y + 2)];
            break;
        case Kind::Choice: {
            [self addLabel:label at:y];
            NSPopUpButton *popup = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(kControlLeft - 3, y - 2, 166, 25)];
            for (const auto &[number, name] : row.choices) {
                [popup addItemWithTitle:jl::ns(name)];
                popup.lastItem.tag = static_cast<NSInteger>(number);
            }
            [popup sizeToFit];
            [popup setFrameSize:NSMakeSize(std::clamp(NSWidth(popup.frame), 166.0, kWidth - JLPrefsLeftMargin - kControlLeft + 3), 25)];
            [_page addSubview:popup];
            control = popup;
            height = 28;
            break;
        }
        case Kind::Button: {                                       // beside a long note
            NSButton *button = [self addButton:label action:row.id == jl::album_art::kRowClearShown ? @selector(clearShown:) : @selector(stopSelected:) at:NSZeroPoint];
            button.frame = NSMakeRect(kWidth - JLPrefsLeftMargin - kNoteButton, y, kNoteButton, NSHeight(button.frame));
            button.accessibilityLabel = jl::ns(row.spokenName);
            control = button;
            height = kLongNote + kGap;
            break;
        }
        default:
            break;
    }
    if (control && row.kind != Kind::Note && row.kind != Kind::Button) {
        if (!row.help.empty()) control.toolTip = jl::ns(row.help);
        control.accessibilityLabel = jl::ns(row.spokenName.empty() ? row.label : row.spokenName);
        control.tag = static_cast<NSInteger>(_rows.size());
        control.target = self;
        control.action = @selector(controlChanged:);
    }
    _rows.push_back({row, control});
    return height;
}

- (void)add:(NSControl *)control at:(NSPoint)at {
    [control sizeToFit];
    [control setFrameOrigin:at];
    [_page addSubview:control];
}

- (void)addLabel:(NSString *)text at:(CGFloat)y {
    [self add:JLCreateLabel(text) at:NSMakePoint(JLPrefsLeftMargin + JLPrefsIndent, y + 3)];
}

#pragma mark - Lists

struct ListColumn { NSString *name, *title; CGFloat width; };

- (NSTableView *)addTableNamed:(NSString *)name columns:(const std::vector<ListColumn> &)columns rows:(int)rows at:(CGFloat)y {
    NSTableView *table = [[NSTableView alloc] initWithFrame:NSZeroRect];
    table.style = NSTableViewStylePlain;
    table.rowHeight = kListRow;
    table.intercellSpacing = NSMakeSize(6, 0);
    table.usesAlternatingRowBackgroundColors = YES;
    table.accessibilityLabel = name;
    for (const ListColumn &c : columns) {
        NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:c.name];
        column.title = c.title;
        column.width = c.width;
        [table addTableColumn:column];
    }
    const BOOL titled = columns.size() > 1;
    if (!titled) table.headerView = nil;
    table.columnAutoresizingStyle = NSTableViewFirstColumnOnlyAutoresizingStyle;
    table.dataSource = self;
    table.delegate = self;
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(JLPrefsLeftMargin + JLPrefsIndent, y, kWidth - 2 * JLPrefsLeftMargin - JLPrefsIndent,
                                                                          rows * kListRow + 2 + (titled ? NSHeight(table.headerView.frame) : 0))];
    scroll.borderType = NSBezelBorder;
    scroll.hasVerticalScroller = YES;
    scroll.autohidesScrollers = YES;
    scroll.documentView = table;
    [_page addSubview:scroll];
    [table sizeLastColumnToFit];
    return table;
}

- (NSButton *)addButton:(NSString *)title action:(SEL)action at:(NSPoint)at {
    NSButton *button = [NSButton buttonWithTitle:title target:self action:action];
    button.controlSize = NSControlSizeSmall;
    button.font = [NSFont systemFontOfSize:11];
    [self add:button at:at];
    return button;
}

- (CGFloat)addFolderList:(NSString *)label at:(CGFloat)y {
    [self addLabel:label at:y];
    const CGFloat top = y + 22, left = JLPrefsLeftMargin + JLPrefsIndent;
    _folderTable = [self addTableNamed:label columns:{{@"folder", @"", 380}} rows:3 at:top];
    const CGFloat under = NSMaxY(_folderTable.enclosingScrollView.frame) + 6;
    NSButton *add = [self addButton:@"Add Folder..." action:@selector(addFolder:) at:NSMakePoint(left, under)];
    _remove = [self addButton:@"Remove" action:@selector(removeFolder:) at:NSMakePoint(NSMaxX(add.frame) + kGap, under)];
    return NSMaxY(add.frame) + 4 - y;
}

- (CGFloat)addCoverListAt:(CGFloat)y {
    const CGFloat left = JLPrefsLeftMargin + JLPrefsIndent;
    _coverTable = [self addTableNamed:@"Saved covers" columns:{{@"album", @"Album", 128}, {@"source", @"Source", 62}, {@"size", @"Size", 76}, {@"time", @"Time", 112}} rows:6 at:y + 2];
    const CGFloat under = NSMaxY(_coverTable.enclosingScrollView.frame) + 6;
    _show = [self addButton:@"Show in Finder" action:@selector(showCover:) at:NSMakePoint(left, under)];
    _undo = [self addButton:@"Undo" action:@selector(undoCover:) at:NSMakePoint(NSMaxX(_show.frame) + kGap, under)];
    return NSMaxY(_show.frame) + 4 - y;
}

- (void)showLists {
    const std::string folder = _folderTable.selectedRow >= 0 ? _folders[static_cast<std::size_t>(_folderTable.selectedRow)] : "";
    const std::string cover = _coverTable.selectedRow >= 0 ? _covers[static_cast<std::size_t>(_coverTable.selectedRow)].id : "";
    _folders = jl::album_art::storedSkipFolders(*_settings).value_or(std::vector<std::string>{});
    _covers = jl::album_art::savedRows(*jl::album_art::coverLog(), *_calendar);
    [_folderTable reloadData];
    [_coverTable reloadData];
    // The same rows stay selected, wherever they are now.
    const auto select = [](NSTableView *table, std::ptrdiff_t row, std::size_t count) {
        if (row < static_cast<std::ptrdiff_t>(count)) [table selectRowIndexes:[NSIndexSet indexSetWithIndex:static_cast<NSUInteger>(row)] byExtendingSelection:NO];
        else [table deselectAll:nil];
    };
    select(_folderTable, std::ranges::find(_folders, folder) - _folders.begin(), _folders.size());
    select(_coverTable, std::ranges::find(_covers, cover, &jl::album_art::SavedRow::id) - _covers.begin(), _covers.size());
    [self showButtons];
}

- (void)showButtons {
    _remove.enabled = _folderTable.selectedRow >= 0;
    _show.enabled = _undo.enabled = _coverTable.selectedRow >= 0;
}

- (NSInteger)numberOfRowsInTableView:(NSTableView *)table {
    return static_cast<NSInteger>(table == _folderTable ? _folders.size() : _covers.size());
}

- (NSView *)tableView:(NSTableView *)table viewForTableColumn:(NSTableColumn *)column row:(NSInteger)row {
    NSTextField *cell = [table makeViewWithIdentifier:column.identifier owner:nil];
    if (!cell) {
        cell = [NSTextField labelWithString:@""];
        cell.identifier = column.identifier;
        cell.font = [NSFont systemFontOfSize:11];
        cell.lineBreakMode = table == _folderTable ? NSLineBreakByTruncatingMiddle : NSLineBreakByTruncatingTail;
    }
    const auto index = static_cast<std::size_t>(row);
    if (table == _folderTable) {
        const std::string native = jl::album_art::nativeFolderOf(_folders[index]);
        cell.stringValue = cell.toolTip = jl::ns(native.empty() ? _folders[index] : native);   // its drive may not be there
        return cell;
    }
    const jl::album_art::SavedRow &cover = _covers[index];
    NSString *const name = column.identifier;
    cell.stringValue = jl::ns([name isEqual:@"album"] ? cover.album : [name isEqual:@"source"] ? cover.source : [name isEqual:@"size"] ? cover.size : cover.time);
    cell.toolTip = [name isEqual:@"album"] ? [NSString stringWithFormat:@"%@\n%@", cell.stringValue, jl::ns(cover.tip)] : cell.stringValue;
    return cell;
}

- (void)tableViewSelectionDidChange:(NSNotification *)notification { [self showButtons]; }

- (void)addFolder:(NSButton *)sender {
    NSOpenPanel *panel = [NSOpenPanel openPanel];
    panel.canChooseFiles = NO;
    panel.canChooseDirectories = YES;
    panel.allowsMultipleSelection = YES;
    panel.prompt = @"Add";
    panel.message = @"Automatic covers are never saved in these folders and in what is inside them.";
    __weak AlbumArtPreferences *weakSelf = self;
    [panel beginSheetModalForWindow:self.view.window completionHandler:^(NSModalResponse response) {
        AlbumArtPreferences *me = weakSelf;
        if (!me || response != NSModalResponseOK) return;
        std::vector<std::string> folders = jl::album_art::storedSkipFolders(*me->_settings).value_or(std::vector<std::string>{});
        for (NSURL *url in panel.URLs) {
            const std::string folder = jl::album_art::hostFolderOf(jl::str(url.path));
            if (!folder.empty() && std::ranges::find(folders, folder) == folders.end()) folders.push_back(folder);
        }
        [me storeFolders:folders];
    }];
}

- (void)removeFolder:(NSButton *)sender {
    const NSInteger row = _folderTable.selectedRow;
    if (row < 0) return;
    std::vector<std::string> folders = _folders;
    folders.erase(folders.begin() + row);
    [self storeFolders:folders];
}

- (void)storeFolders:(const std::vector<std::string> &)folders {
    jl::album_art::storeSkipFolders(*_settings, folders);
    jl::album_art::artSettingsChanged().notify();                  // this page too
}

- (void)showCover:(NSButton *)sender {
    const NSInteger row = _coverTable.selectedRow;
    const auto cover = row < 0 ? std::nullopt : jl::album_art::coverLog()->find(_covers[static_cast<std::size_t>(row)].id);
    const auto file = cover ? jl::album_art::fileOf(*cover) : std::nullopt;
    if (file) [NSWorkspace.sharedWorkspace activateFileViewerSelectingURLs:@[ [NSURL fileURLWithPath:jl::ns(*file) isDirectory:NO] ]];
    else NSBeep();
}

- (void)undoCover:(NSButton *)sender {
    const NSInteger row = _coverTable.selectedRow;
    if (row >= 0) jl::album_art::undoSavedCover(std::string(_covers[static_cast<std::size_t>(row)].id));
}

#pragma mark - Values

- (void)showValues {
    if (!_coverTable) return;                                      // told of a change before the page is there
    [self showLists];
    for (const ShownRow &shown : _rows) {
        if (!shown.control) continue;
        if (shown.row.kind == Kind::Note) {
            shown.control.stringValue = jl::ns(jl::settingText(shown.row, *_settings));
            continue;
        }
        if (shown.row.kind == Kind::Button) {
            shown.control.hidden = !shown.row.visible(*_settings);
            continue;
        }
        const double value = jl::settingValue(shown.row, *_settings);
        if (shown.row.kind == Kind::Toggle) static_cast<NSButton *>(shown.control).state = value != 0 ? NSControlStateValueOn : NSControlStateValueOff;
        else [static_cast<NSPopUpButton *>(shown.control) selectItemWithTag:static_cast<NSInteger>(value)];
        shown.control.enabled = !shown.row.enabled || shown.row.enabled(*_settings);
    }
}

- (void)controlChanged:(NSControl *)sender {
    const SettingRow &row = _rows[static_cast<std::size_t>(sender.tag)].row;
    const double value = row.kind == Kind::Toggle ? static_cast<NSButton *>(sender).state == NSControlStateValueOn
                                                  : static_cast<double>(static_cast<NSPopUpButton *>(sender).selectedTag);
    jl::changeSetting(row, *_settings, value);
    jl::album_art::artSettingsChanged().notify();                  // this page too
}

- (void)stopSelected:(NSButton *)sender { jl::album_art::autoCovers().stopSelected(); }
- (void)clearShown:(NSButton *)sender { jl::album_art::clearShownCovers(); }

- (void)showComponentInfo:(NSButton *)sender {
    JLShowComponentInfo(sender, JLComponentInfoRows());
}

@end
