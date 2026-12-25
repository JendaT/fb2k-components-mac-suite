//
//  ScrobblePreferencesController.mm
//  foo_scrobble_mac
//
//  Preferences page implementation. Its words, places and values are in
//  scrobble/PreferencesModel.h.
//

#import "ScrobblePreferencesController.h"
#import "ScrobbleColorUtils.h"
#import "../../../../shared/PreferencesCommon.h"
#include "../Integration/ComponentInfo.h"

#include "Services.h"
#include "scrobble/PreferencesModel.h"

using namespace jl::scrobble;
using Kind = jl::SettingRow::Kind;

@interface ScrobblePreferencesController () <NSTableViewDataSource, NSTableViewDelegate>
@end

@implementation ScrobblePreferencesController {
    std::unique_ptr<PreferencesModel> _model;

    // Authentication UI
    NSImageView *_profileImageView;
    NSTextField *_authStatusLabel;
    NSTextField *_usernameLabel;
    NSButton *_authButton;
    NSProgressIndicator *_authSpinner;

    NSMutableDictionary<NSString *, NSControl *> *_controls;    // of the settings, by their keys

    // Status labels
    NSTextField *_queueStatusLabel;
    NSTextField *_sessionStatsLabel;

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
    NSView *container = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, page.size.w, page.size.h)];
    _controls = [NSMutableDictionary dictionary];

    // Title (non-bold, matches foobar2000 style)
    NSTextField *title = JLCreatePreferencesTitle(jl::ns(page.title));
    [self place:title at:page.titleAt in:container];
    JLAddPreferencesInfoButton(container, title, self, @selector(showComponentInfo:));

    for (const PlacedRow &placed : page.rows) {
        if (placed.row.id == kQueueListRow) [self addQueueListAt:placed.at to:container];
        else [self place:[self viewForRow:placed.row] at:placed.at in:container];
    }
    self.view = container;
}

- (void)makeModel {
    __weak typeof(self) weakSelf = self;
    PreferencesModel::Host host;
    host.accountChanged = [weakSelf] { [weakSelf updateAuthUI]; };
    host.linesChanged = [weakSelf] { [weakSelf updateStatusLabels]; };
    host.queueChanged = [weakSelf] { [weakSelf reloadCacheTable]; };
    _model = std::make_unique<PreferencesModel>(scrobbler(), jl::makeCalendar({.date = jl::DateStyle::Short, .time = jl::DateStyle::Short}),
                                                jl::makePrompts({.place = jl::PromptOptions::Place::Modal}), std::move(host));
}

- (void)viewDidLoad {
    [super viewDidLoad];
    [self updateAuthUI];
    [self updateStatusLabels];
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
    if (row.id == kAccountRow) return [self accountView];
    if (row.id == kAccountButtonRow) {
        _authButton = [NSButton buttonWithTitle:jl::ns(_model->account().button) target:self action:@selector(authButtonClicked:)];
        return _authButton;
    }
    if (row.id == kDeleteRow) {
        _deleteButton = [NSButton buttonWithTitle:label target:self action:@selector(deleteSelectedTracks:)];
        _deleteButton.font = [NSFont systemFontOfSize:11];
        return _deleteButton;
    }
    if (row.id == kFooterRow) return JLCreateHelperText(label);

    NSTextField *line = JLCreateLabel(label);
    line.textColor = [NSColor secondaryLabelColor];
    if (row.id == kQueueLineRow) _queueStatusLabel = line;
    else _sessionStatsLabel = line;
    return line;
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

#pragma mark - Authentication

- (NSView *)accountView {
    NSStackView *profileRow = [[NSStackView alloc] init];
    profileRow.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    profileRow.spacing = 12;
    profileRow.alignment = NSLayoutAttributeCenterY;

    // Profile image (rounded)
    const double side = _model->page().pictureSide;
    _profileImageView = [[NSImageView alloc] init];
    _profileImageView.translatesAutoresizingMaskIntoConstraints = NO;
    _profileImageView.imageScaling = NSImageScaleProportionallyUpOrDown;
    _profileImageView.wantsLayer = YES;
    _profileImageView.layer.cornerRadius = side / 2;
    _profileImageView.layer.masksToBounds = YES;
    _profileImageView.layer.borderWidth = 1;
    _profileImageView.layer.borderColor = [[NSColor separatorColor] CGColor];
    [NSLayoutConstraint activateConstraints:@[
        [_profileImageView.widthAnchor constraintEqualToConstant:side],
        [_profileImageView.heightAnchor constraintEqualToConstant:side]
    ]];
    [profileRow addArrangedSubview:_profileImageView];

    // Vertical stack for username and status
    NSStackView *infoStack = [[NSStackView alloc] init];
    infoStack.orientation = NSUserInterfaceLayoutOrientationVertical;
    infoStack.spacing = 2;
    infoStack.alignment = NSLayoutAttributeLeading;

    _usernameLabel = [NSTextField labelWithString:@""];
    _usernameLabel.font = [NSFont boldSystemFontOfSize:13];
    _usernameLabel.textColor = [NSColor labelColor];
    [infoStack addArrangedSubview:_usernameLabel];

    _authStatusLabel = [NSTextField labelWithString:@""];
    _authStatusLabel.font = [NSFont systemFontOfSize:11];
    _authStatusLabel.textColor = [NSColor secondaryLabelColor];
    [infoStack addArrangedSubview:_authStatusLabel];

    [profileRow addArrangedSubview:infoStack];

    _authSpinner = [[NSProgressIndicator alloc] init];
    _authSpinner.style = NSProgressIndicatorStyleSpinning;
    _authSpinner.controlSize = NSControlSizeSmall;
    [_authSpinner setHidden:YES];
    [profileRow addArrangedSubview:_authSpinner];
    return profileRow;
}

- (void)updateAuthUI {
    const PreferencesModel::Account &account = _model->account();
    NSImage *picture = _model->picture() ? [[NSImage alloc] initWithData:jl::data(_model->picture())] : nil;
    // The picture has colours of its own
    _profileImageView.image = picture ?: [NSImage imageWithSystemSymbolName:@"person.circle.fill" accessibilityDescription:jl::ns(_model->page().pictureSpokenName)];
    _profileImageView.contentTintColor = picture ? nil : [NSColor tertiaryLabelColor];

    _usernameLabel.stringValue = jl::ns(account.name);
    _authStatusLabel.stringValue = jl::ns(account.status);
    _authButton.title = jl::ns(account.button);
    _authButton.enabled = account.buttonEnabled;
    _authSpinner.hidden = !account.busy;
    if (account.busy) [_authSpinner startAnimation:nil];
    else [_authSpinner stopAnimation:nil];
}

- (void)authButtonClicked:(id)sender {
    _model->pressAccountButton();
}

#pragma mark - Status Updates

- (void)updateStatusLabels {
    _queueStatusLabel.stringValue = jl::ns(_model->queueLine());
    _sessionStatsLabel.stringValue = jl::ns(_model->sessionLine());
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

- (void)reloadCacheTable {
    [_cacheTableView reloadData];
    [self updateDeleteButton];
}

- (void)updateDeleteButton {
    _deleteButton.enabled = _cacheTableView.selectedRowIndexes.count > 0;
}

- (void)deleteSelectedTracks:(id)sender {
    __block std::vector<std::size_t> rows;
    [_cacheTableView.selectedRowIndexes enumerateIndexesUsingBlock:^(NSUInteger row, BOOL *) { rows.push_back(row); }];
    _model->deletePlays(std::move(rows));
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
