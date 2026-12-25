//
//  ScrobblePreferencesController.mm
//  foo_scrobble_mac
//
//  Preferences page implementation. Its words, places and values are in
//  scrobble/PreferencesModel.h.
//

#import "ScrobblePreferencesController.h"
#import "ScrobbleColorUtils.h"
#import "ScrobbleConnectPrompt.h"
#import "../../../../shared/PreferencesCommon.h"
#include "../Integration/ComponentInfo.h"

#include "Services.h"
#include "scrobble/PreferencesModel.h"

using namespace jl::scrobble;
using Kind = jl::SettingRow::Kind;

/// Top to bottom, so that it opens scrolled to its top
@interface ScrobblePreferencesPageView : NSView
@end

@implementation ScrobblePreferencesPageView
- (BOOL)isFlipped { return YES; }
@end

/// One service: its checkbox, button, picture and status
@interface ScrobbleServiceRow : NSObject
@property (nonatomic, strong) NSButton *checkbox;
@property (nonatomic, strong) NSButton *button;
@property (nonatomic, strong) NSImageView *picture;
@property (nonatomic, strong) NSTextField *status;
@end

@implementation ScrobbleServiceRow
@end

@interface ScrobblePreferencesController () <NSTableViewDataSource, NSTableViewDelegate>
@end

@implementation ScrobblePreferencesController {
    std::unique_ptr<PreferencesModel> _model;

    NSMutableArray<ScrobbleServiceRow *> *_serviceRows;         // by their number
    std::vector<jl::SharedBytes> _pictureFiles;                 // that the pictures were made from
    NSMutableDictionary<NSString *, NSControl *> *_controls;    // of the settings, by their keys

    // Cache table
    NSTableView *_cacheTableView;
    NSButton *_deleteButton;
}

- (instancetype)init {
    return [super initWithNibName:nil bundle:nil];
}

- (void)loadView {
    [self makeModel];
    const PreferencesPage &page = _model->page();
    NSView *container = [[ScrobblePreferencesPageView alloc] initWithFrame:NSMakeRect(0, 0, page.size.w, page.size.h)];
    _controls = [NSMutableDictionary dictionary];
    _serviceRows = [NSMutableArray array];

    // Title (non-bold, matches foobar2000 style)
    NSTextField *title = JLCreatePreferencesTitle(jl::ns(page.title));
    [self place:title at:page.titleAt in:container];
    JLAddPreferencesInfoButton(container, title, self, @selector(showComponentInfo:));

    for (const PlacedRow &placed : page.rows) {
        if (placed.row.id == kQueueListRow) [self addQueueListAt:placed.at to:container];
        else [self place:[self viewForRow:placed.row] at:placed.at in:container];
    }
    self.view = [self scrollViewWith:container];
}

/// The page scrolls when the preferences window is shorter than it
- (NSScrollView *)scrollViewWith:(NSView *)container {
    const PreferencesPage &page = _model->page();
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, page.size.w, page.size.h)];
    scroll.hasVerticalScroller = YES;
    scroll.autohidesScrollers = YES;
    scroll.borderType = NSNoBorder;
    scroll.drawsBackground = NO;
    scroll.documentView = container;
    container.translatesAutoresizingMaskIntoConstraints = NO;
    NSLayoutConstraint *width = [container.widthAnchor constraintEqualToAnchor:scroll.contentView.widthAnchor];
    width.priority = NSLayoutPriorityRequired - 1;
    [NSLayoutConstraint activateConstraints:@[
        [container.topAnchor constraintEqualToAnchor:scroll.contentView.topAnchor],
        [container.leadingAnchor constraintEqualToAnchor:scroll.contentView.leadingAnchor],
        [container.heightAnchor constraintEqualToConstant:page.height],
        width,
    ]];
    return scroll;
}

- (void)makeModel {
    __weak typeof(self) weakSelf = self;
    PreferencesModel::Host host;
    host.servicesChanged = [weakSelf] { [weakSelf updateServiceRows]; };
    host.queueChanged = [weakSelf] { [weakSelf reloadCacheTable]; };
    host.askConnect = ScrobbleAskConnect();
    _model = std::make_unique<PreferencesModel>(scrobbler(), jl::makeCalendar({.date = jl::DateStyle::Short, .time = jl::DateStyle::Short}),
                                                jl::makePrompts({.place = jl::PromptOptions::Place::Modal}), std::move(host));
}

- (void)viewDidLoad {
    [super viewDidLoad];
    [self updateServiceRows];
    [self reloadCacheTable];
}

#pragma mark - Rows

- (void)place:(NSView *)view at:(jl::Point)corner in:(NSView *)container {
    view.translatesAutoresizingMaskIntoConstraints = NO;
    [container addSubview:view];
    [NSLayoutConstraint activateConstraints:@[
        [view.topAnchor constraintEqualToAnchor:container.topAnchor constant:corner.y],
        [view.leadingAnchor constraintEqualToAnchor:container.leadingAnchor constant:corner.x],
        [view.trailingAnchor constraintLessThanOrEqualToAnchor:container.trailingAnchor constant:-_model->page().right],
    ]];
}

- (NSView *)viewForRow:(const jl::SettingRow &)row {
    NSString *label = jl::ns(row.label);
    if (row.kind == Kind::Heading) return JLCreateSectionHeader(label);
    if (row.kind == Kind::Toggle || row.kind == Kind::Choice || row.kind == Kind::Colour) return [self viewForSetting:row];
    if (row.id.starts_with(kServiceRow)) return [self viewForService:label];
    if (row.id == kDeleteRow) {
        _deleteButton = [NSButton buttonWithTitle:label target:self action:@selector(deleteSelectedTracks:)];
        _deleteButton.font = [NSFont systemFontOfSize:11];
        return _deleteButton;
    }
    return JLCreateHelperText(label);
}

- (NSView *)viewForSetting:(const jl::SettingRow &)row {
    const double value = _model->value(row.key);
    NSControl *control;
    if (row.kind == Kind::Toggle) {
        NSButton *box = [NSButton checkboxWithTitle:jl::ns(row.label) target:self action:@selector(settingChanged:)];
        box.state = value != 0 ? NSControlStateValueOn : NSControlStateValueOff;
        control = box;
    } else if (row.kind == Kind::Choice) {
        NSPopUpButton *popup = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
        popup.font = [NSFont systemFontOfSize:11];
        for (const auto &[number, title] : row.choices) {
            [popup addItemWithTitle:jl::ns(title)];
            popup.lastItem.tag = (NSInteger)number;
        }
        [popup selectItemWithTag:(NSInteger)value];
        control = popup;
    } else {
        NSColorWell *well = [[NSColorWell alloc] initWithFrame:NSMakeRect(0, 0, 40, 24)];
        if (@available(macOS 13.0, *)) well.colorWellStyle = NSColorWellStyleMinimal;
        well.translatesAutoresizingMaskIntoConstraints = NO;
        [NSLayoutConstraint activateConstraints:@[
            [well.widthAnchor constraintEqualToConstant:40],
            [well.heightAnchor constraintEqualToConstant:24]
        ]];
        well.color = ScrobbleColorFromARGBOrWindowBackground((uint32_t)value);
        control = well;
    }
    control.target = self;
    control.action = @selector(settingChanged:);
    control.enabled = _model->isEnabled(row.key);
    _controls[jl::ns(row.key)] = control;
    if (row.kind == Kind::Toggle) return control;

    NSStackView *line = [[NSStackView alloc] init];
    line.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    line.spacing = 8;
    line.alignment = NSLayoutAttributeCenterY;
    NSTextField *label = JLCreateLabel(jl::ns(row.label));
    label.textColor = [NSColor labelColor];
    [line addArrangedSubview:label];
    [line addArrangedSubview:control];
    if (!row.help.empty()) [line addArrangedSubview:JLCreateHelperText(jl::ns(row.help))];
    return line;
}

- (void)settingChanged:(NSControl *)sender {
    NSString *key = [_controls allKeysForObject:sender].firstObject;
    double value;
    if ([sender isKindOfClass:[NSColorWell class]]) value = ScrobbleARGBFromColor(((NSColorWell *)sender).color);
    else if ([sender isKindOfClass:[NSPopUpButton class]]) value = ((NSPopUpButton *)sender).selectedTag;
    else value = ((NSButton *)sender).state == NSControlStateValueOn;
    _model->change(jl::str(key), value);
    [_controls enumerateKeysAndObjectsUsingBlock:^(NSString *one, NSControl *control, BOOL *) { control.enabled = self->_model->isEnabled(jl::str(one)); }];
}

#pragma mark - Services

- (NSView *)viewForService:(NSString *)name {
    const PreferencesPage &page = _model->page();
    const NSInteger number = (NSInteger)_serviceRows.count;
    ScrobbleServiceRow *row = [[ScrobbleServiceRow alloc] init];
    [_serviceRows addObject:row];

    row.checkbox = [NSButton checkboxWithTitle:name target:self action:@selector(serviceToggled:)];
    row.checkbox.tag = number;

    row.button = [NSButton buttonWithTitle:@"" target:self action:@selector(serviceButtonClicked:)];
    row.button.controlSize = NSControlSizeSmall;
    row.button.font = [NSFont systemFontOfSize:11];
    row.button.tag = number;

    row.picture = [[NSImageView alloc] init];
    row.picture.imageScaling = NSImageScaleProportionallyUpOrDown;
    row.picture.wantsLayer = YES;
    row.picture.layer.cornerRadius = page.pictureSide / 2;
    row.picture.layer.masksToBounds = YES;

    row.status = JLCreateLabel(@"");
    row.status.textColor = [NSColor secondaryLabelColor];
    row.status.lineBreakMode = NSLineBreakByTruncatingTail;
    [row.status setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow
                                         forOrientation:NSLayoutConstraintOrientationHorizontal];

    [NSLayoutConstraint activateConstraints:@[
        [row.checkbox.widthAnchor constraintEqualToConstant:page.checkboxWidth],
        [row.button.widthAnchor constraintEqualToConstant:page.buttonWidth],
        [row.picture.widthAnchor constraintEqualToConstant:page.pictureSide],
        [row.picture.heightAnchor constraintEqualToConstant:page.pictureSide],
    ]];
    NSStackView *line = [NSStackView stackViewWithViews:@[row.checkbox, row.button, row.picture, row.status]];
    line.spacing = page.serviceSpacing;
    return line;
}

- (void)updateServiceRows {
    _pictureFiles.resize(_serviceRows.count);
    for (NSUInteger i = 0; i < _serviceRows.count; ++i) {
        const PreferencesModel::Service service = _model->service(i);
        ScrobbleServiceRow *row = _serviceRows[i];
        row.checkbox.state = service.checked ? NSControlStateValueOn : NSControlStateValueOff;
        row.checkbox.enabled = service.canCheck;
        row.status.stringValue = jl::ns(service.status);
        row.status.toolTip = row.status.stringValue;
        if (service.picture != _pictureFiles[i]) {
            _pictureFiles[i] = service.picture;
            row.picture.image = service.picture ? [[NSImage alloc] initWithData:jl::data(service.picture)] : nil;
        }
        row.picture.hidden = row.picture.image == nil;
        row.button.title = jl::ns(service.button);
        row.button.accessibilityLabel = jl::ns(service.spokenButton);
    }
}

- (void)serviceToggled:(NSButton *)sender {
    _model->switchService((std::size_t)sender.tag, sender.state == NSControlStateValueOn);
}

- (void)serviceButtonClicked:(NSButton *)sender {
    _model->pressServiceButton((std::size_t)sender.tag);
}

#pragma mark - Cache Table

- (void)addQueueListAt:(jl::Point)corner to:(NSView *)container {
    const PreferencesPage &page = _model->page();
    _cacheTableView = [[NSTableView alloc] initWithFrame:NSZeroRect];
    _cacheTableView.dataSource = self;
    _cacheTableView.delegate = self;
    _cacheTableView.allowsMultipleSelection = YES;
    _cacheTableView.usesAlternatingRowBackgroundColors = YES;
    _cacheTableView.rowHeight = 18;
    _cacheTableView.headerView.frame = NSMakeRect(0, 0, 0, 20);
    _cacheTableView.style = NSTableViewStylePlain;
    _cacheTableView.font = [NSFont systemFontOfSize:11];
    for (const QueueColumn &c : page.columns) {
        NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:@(c.title)];
        column.title = @(c.title);
        column.width = c.width;
        column.minWidth = c.minWidth;
        [_cacheTableView addTableColumn:column];
    }

    NSScrollView *scrollView = [[NSScrollView alloc] init];
    scrollView.documentView = _cacheTableView;
    scrollView.hasVerticalScroller = YES;
    scrollView.autohidesScrollers = YES;
    scrollView.borderType = NSBezelBorder;
    scrollView.translatesAutoresizingMaskIntoConstraints = NO;
    [container addSubview:scrollView];
    [NSLayoutConstraint activateConstraints:@[
        [scrollView.topAnchor constraintEqualToAnchor:container.topAnchor constant:corner.y],
        [scrollView.leadingAnchor constraintEqualToAnchor:container.leadingAnchor constant:corner.x],
        [scrollView.trailingAnchor constraintEqualToAnchor:container.trailingAnchor constant:-page.right],
        [scrollView.heightAnchor constraintEqualToConstant:page.queueHeight],
    ]];
}

- (std::vector<std::size_t>)selectedRows {
    __block std::vector<std::size_t> rows;
    [_cacheTableView.selectedRowIndexes enumerateIndexesUsingBlock:^(NSUInteger row, BOOL *) { rows.push_back(row); }];
    return rows;
}

/// The table keeps selected row numbers; the model keeps the selected plays instead
- (void)reloadCacheTable {
    NSMutableIndexSet *selection = [NSMutableIndexSet indexSet];
    for (const std::size_t row : _model->reloadPlays([self selectedRows])) [selection addIndex:row];
    [_cacheTableView reloadData];
    [_cacheTableView selectRowIndexes:selection byExtendingSelection:NO];
    [self updateDeleteButton];
}

- (void)updateDeleteButton {
    _deleteButton.enabled = _cacheTableView.selectedRowIndexes.count > 0;
}

- (void)deleteSelectedTracks:(id)sender {
    _model->deletePlays([self selectedRows]);
}

#pragma mark - NSTableViewDataSource

- (NSInteger)numberOfRowsInTableView:(NSTableView *)tableView {
    return (NSInteger)_model->plays().size();
}

#pragma mark - NSTableViewDelegate

- (NSView *)tableView:(NSTableView *)tableView viewForTableColumn:(NSTableColumn *)tableColumn row:(NSInteger)row {
    if (row < 0 || row >= (NSInteger)_model->plays().size()) return nil;

    NSString *identifier = tableColumn.identifier;
    NSTextField *cell = [tableView makeViewWithIdentifier:identifier owner:self];
    if (!cell) {
        cell = JLCreateLabel(@"");
        cell.identifier = identifier;
        cell.lineBreakMode = NSLineBreakByTruncatingTail;
    }
    for (const QueueColumn &c : _model->page().columns)
        if ([identifier isEqualToString:@(c.title)]) cell.stringValue = jl::ns(_model->cell((std::size_t)row, c.what));
    return cell;
}

- (void)tableViewSelectionDidChange:(NSNotification *)notification {
    [self updateDeleteButton];
}

- (void)showComponentInfo:(NSButton *)sender {
    JLShowComponentInfo(sender, JLComponentInfoRows());
}

@end
