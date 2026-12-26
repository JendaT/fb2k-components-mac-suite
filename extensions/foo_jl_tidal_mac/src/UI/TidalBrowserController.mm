//
//  TidalBrowserController.mm
//  foo_jl_tidal_mac
//

#import "TidalBrowserController.h"
#import "TidalAlbumArtCache.h"
#include "../fb2k_sdk.h"
#include "../Core/TidalNamespace.h"
#include "tidal/TidalLog.h"
#include "tidal/fb2k/TidalBrowser.h"
#import "../Services/TidalAuthService.h"
#import "../../../../shared/UIStyles.h"
#include "../../../../shared/mac/Bridge.h"

namespace browser = tidal::browser;

// Where the last search is kept, in the user defaults
static NSString *const kDefaultsKeySearchType = @"JLTidalSearchType";
static NSString *const kDefaultsKeyLastSearch = @"JLTidalLastSearch";

// What dragged rows carry for SimPlaylist
static NSString *const kRowsPasteboardType = @"com.foobar2000.tidal.browser.rows";

// Private: which album a dragged album row is, read back by the data provider.
static NSString *const kAlbumIDPasteboardType = @"com.foobar2000.tidal.browser.album-id";

// The drag format Tidal-aware drop targets (SimPlaylist) read: every track
// URL of the drag, in order, on each pasteboard item.
static NSData *browserDragArchive(const std::vector<std::string> &urls) {
    NSDictionary *const rows = @{@"type": @"tidal", @"urls": jl::ns(urls)};
    NSError *error = nil;
    NSData *const data = [NSKeyedArchiver archivedDataWithRootObject:rows requiringSecureCoding:YES error:&error];
    if (!data) tidal::logError(("Drag archive failed: " + jl::str(error.localizedDescription)).c_str());
    return data;
}

static NSFont *fontFor(tidal::BrowserCell::Font font) {
    using Font = tidal::BrowserCell::Font;
    switch (font) {
        case Font::Row: return fb2k_ui::rowFont();
        case Font::Digits: return fb2k_ui::monospacedDigitFont();
        case Font::Small: return fb2k_ui::statusBarFont();
    }
}

static NSColor *colorFor(tidal::BrowserCell::Tone tone) {
    using Tone = tidal::BrowserCell::Tone;
    switch (tone) {
        case Tone::Primary: return fb2k_ui::textColor();
        case Tone::Secondary: return fb2k_ui::secondaryTextColor();
        case Tone::HiRes: return [NSColor systemOrangeColor];
        case Tone::Lossless: return [NSColor systemGreenColor];
    }
}

static tidal::SearchMemory searchMemory() {
    return {.load = [] {
                NSUserDefaults *const defaults = [NSUserDefaults standardUserDefaults];
                // Any integer may be there, also one that is no int.
                const NSInteger type = [defaults integerForKey:kDefaultsKeySearchType];
                return tidal::SavedSearch{.type = type == static_cast<int>(type) ? static_cast<int>(type) : -1,
                                          .query = jl::str([defaults stringForKey:kDefaultsKeyLastSearch])};
            },
            .save = [](const tidal::SavedSearch &search) {
                NSUserDefaults *const defaults = [NSUserDefaults standardUserDefaults];
                [defaults setObject:jl::ns(search.query) forKey:kDefaultsKeyLastSearch];
                [defaults setInteger:search.type forKey:kDefaultsKeySearchType];
            }};
}

// Root container view that reports no intrinsic content size, so the host fb2k
// column can be freely resized regardless of how wide our subviews would prefer to be.
@interface JLTidalContainerView : NSView
@end
@implementation JLTidalContainerView
- (NSSize)intrinsicContentSize {
    return NSMakeSize(NSViewNoIntrinsicMetric, NSViewNoIntrinsicMetric);
}
@end

@interface JLTidalBrowserController () <NSPasteboardItemDataProvider, NSMenuDelegate>
@property (nonatomic, strong) NSSegmentedControl *panelModeControl;
@property (nonatomic, strong) NSSearchField *searchField;
@property (nonatomic, strong) NSSegmentedControl *searchTypeControl;
@property (nonatomic, strong) NSSegmentedControl *librarySectionControl;
@property (nonatomic, strong) NSButton *backButton;
@property (nonatomic, strong) NSTextField *breadcrumbLabel;      // current level
@property (nonatomic, strong) NSStackView *breadcrumbStack;
@property (nonatomic, strong) NSButton *breadcrumbParentButton;  // clickable parent level
@property (nonatomic, strong) NSTextField *breadcrumbSeparator;
@property (nonatomic, strong) NSScrollView *scrollView;
@property (nonatomic, strong) NSTableView *tableView;
@property (nonatomic, strong) NSTextField *statusLabel;
@property (nonatomic, strong) NSProgressIndicator *loadingSpinner;
@property (nonatomic, strong) NSView *navigationBar;
@property (nonatomic, strong) NSButton *syncPullButton;
@property (nonatomic, strong) NSButton *syncPushButton;

- (void)showPanel;
- (void)rebuildColumns;
- (void)scrollToPoint:(NSPoint)point;
@end

namespace {

// The controller's controls for the model. The controller closes the model
// before it goes.
class PanelView final : public tidal::BrowserView {
public:
    explicit PanelView(JLTidalBrowserController *controller) : controller_(controller) {}

    void panelChanged() override { [controller_ showPanel]; }
    void columnsChanged() override { [controller_ rebuildColumns]; }
    void rowsChanged() override { [table() reloadData]; }

    void scrollToTop() override { [controller_ scrollToPoint:NSMakePoint(0, -clip().contentInsets.top)]; }
    jl::Point scrollPosition() override { return jl::point(clip().bounds.origin); }
    void scrollTo(jl::Point position) override { [controller_ scrollToPoint:jl::cg(position)]; }
    void reveal(std::int64_t row) override { [table() scrollRowToVisible:static_cast<NSInteger>(row)]; }

    jl::IndexSet selection() override { return jl::indexSet(table().selectedRowIndexes); }
    void select(const jl::IndexSet &rows) override { [table() selectRowIndexes:jl::ns(rows) byExtendingSelection:NO]; }
    std::int64_t selectedRow() override { return table().selectedRow; }

    std::string searchWords() override { return jl::str(controller_.searchField.stringValue); }
    void leaveSearchField() override {
        NSText *const editor = controller_.searchField.currentEditor;
        NSWindow *const window = controller_.view.window;
        if (editor && window.firstResponder == editor) [window makeFirstResponder:table()];
    }

private:
    NSTableView *table() const { return controller_.tableView; }
    NSClipView *clip() const { return controller_.scrollView.contentView; }

    __unsafe_unretained JLTidalBrowserController *const controller_;
};

}

@implementation JLTidalBrowserController {
    std::shared_ptr<tidal::BrowserModel> _model;
    std::unique_ptr<PanelView> _panelView;
}

#pragma mark - Life

- (instancetype)init {
    if ((self = [super initWithNibName:nil bundle:nil])) {
        _model = tidal::makeBrowserModel(searchMemory());
        _panelView = std::make_unique<PanelView>(self);
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(authStateChanged:)
                                                     name:JLTidalAuthStateDidChangeNotification
                                                   object:nil];
    }
    return self;
}

- (void)dealloc {
    _model->close();
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)authStateChanged:(NSNotification *)notification {
    __weak JLTidalBrowserController *const weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (JLTidalBrowserController *const me = weakSelf) me->_model->signInChanged();
    });
}

#pragma mark - Controls

- (NSSegmentedControl *)addSegments:(std::span<const char *const>)titles action:(SEL)action to:(NSView *)container {
    NSMutableArray<NSString *> *const labels = [NSMutableArray array];
    for (const char *title : titles) [labels addObject:jl::ns(title)];
    NSSegmentedControl *const control = [NSSegmentedControl segmentedControlWithLabels:labels trackingMode:NSSegmentSwitchTrackingSelectOne target:self action:action];
    control.translatesAutoresizingMaskIntoConstraints = NO;
    control.controlSize = NSControlSizeSmall;
    control.font = [NSFont systemFontOfSize:[NSFont smallSystemFontSize]];
    [container addSubview:control];
    return control;
}

- (NSButton *)addSyncButton:(const char *)title tip:(const char *)tip action:(SEL)action to:(NSView *)container {
    NSButton *const button = [NSButton buttonWithTitle:jl::ns(title) target:self action:action];
    button.translatesAutoresizingMaskIntoConstraints = NO;
    button.bezelStyle = NSBezelStyleRecessed;
    button.controlSize = NSControlSizeSmall;
    button.font = [NSFont systemFontOfSize:[NSFont smallSystemFontSize]];
    button.toolTip = jl::ns(tip);
    [container addSubview:button];
    return button;
}

- (void)loadView {
    // CRITICAL: A plain NSView reports an intrinsic content size derived from its
    // subviews' constraints, which makes fb2k's splitter refuse to shrink the column
    // past the panel's natural width. Subclass + override intrinsicContentSize +
    // low hugging/compression priorities together let the column be sized freely.
    // Same pattern as AlbumArtView / BiographyContentView. See docs/PANEL_COLUMN_RESIZING.md.
    NSView *container = [[JLTidalContainerView alloc] initWithFrame:NSMakeRect(0, 0, browser::kWidth, browser::kHeight)];
    container.wantsLayer = YES;
    [container setContentHuggingPriority:1 forOrientation:NSLayoutConstraintOrientationHorizontal];
    [container setContentHuggingPriority:1 forOrientation:NSLayoutConstraintOrientationVertical];
    [container setContentCompressionResistancePriority:1 forOrientation:NSLayoutConstraintOrientationHorizontal];
    [container setContentCompressionResistancePriority:1 forOrientation:NSLayoutConstraintOrientationVertical];

    // Panel mode control (Search / Library)
    self.panelModeControl = [self addSegments:browser::kPanelModes action:@selector(panelModeChanged:) to:container];

    // Search field
    self.searchField = [[NSSearchField alloc] init];
    self.searchField.translatesAutoresizingMaskIntoConstraints = NO;
    self.searchField.placeholderString = jl::ns(browser::kSearchPlaceholder);
    self.searchField.delegate = self;
    self.searchField.sendsSearchStringImmediately = YES;
    self.searchField.sendsWholeSearchString = NO;
    [container addSubview:self.searchField];

    // Search type segmented control
    self.searchTypeControl = [self addSegments:browser::kSearchTypes action:@selector(searchTypeChanged:) to:container];

    // Library section control (Fav Tracks / Fav Albums / Playlists)
    self.librarySectionControl = [self addSegments:browser::kSections action:@selector(librarySectionChanged:) to:container];

    // Sync buttons (Library mode only)
    self.syncPullButton = [self addSyncButton:browser::kPull tip:browser::kPullTip action:@selector(syncPullClicked:) to:container];
    self.syncPushButton = [self addSyncButton:browser::kPush tip:browser::kPushTip action:@selector(syncPushClicked:) to:container];

    // Loading spinner
    self.loadingSpinner = [[NSProgressIndicator alloc] init];
    self.loadingSpinner.translatesAutoresizingMaskIntoConstraints = NO;
    self.loadingSpinner.style = NSProgressIndicatorStyleSpinning;
    self.loadingSpinner.controlSize = NSControlSizeSmall;
    [self.loadingSpinner setHidden:YES];
    [container addSubview:self.loadingSpinner];

    // Navigation bar (back button + breadcrumb) - hidden by default
    self.navigationBar = [[NSView alloc] init];
    self.navigationBar.translatesAutoresizingMaskIntoConstraints = NO;
    [self.navigationBar setHidden:YES];
    [container addSubview:self.navigationBar];

    if (@available(macOS 11.0, *)) {
        NSImage *chevron = [NSImage imageWithSystemSymbolName:@"chevron.left"
                                    accessibilityDescription:jl::ns(browser::kBack)];
        self.backButton = [NSButton buttonWithImage:chevron target:self action:@selector(backButtonClicked:)];
    } else {
        self.backButton = [NSButton buttonWithTitle:@"<" target:self action:@selector(backButtonClicked:)];
    }
    self.backButton.translatesAutoresizingMaskIntoConstraints = NO;
    self.backButton.bezelStyle = NSBezelStyleRecessed;
    self.backButton.controlSize = NSControlSizeSmall;
    self.backButton.bordered = NO;
    [self.navigationBar addSubview:self.backButton];

    // Parent level, e.g. the artist an album was opened from. Click to go there.
    self.breadcrumbParentButton = [NSButton buttonWithTitle:@""
                                                     target:self
                                                     action:@selector(breadcrumbParentClicked:)];
    self.breadcrumbParentButton.bordered = NO;
    self.breadcrumbParentButton.font = [NSFont boldSystemFontOfSize:[NSFont smallSystemFontSize]];
    self.breadcrumbParentButton.contentTintColor = [NSColor linkColor];
    self.breadcrumbParentButton.hidden = YES;

    self.breadcrumbSeparator = [NSTextField labelWithString:jl::ns(browser::kTrailSeparator)];
    self.breadcrumbSeparator.font = [NSFont boldSystemFontOfSize:[NSFont smallSystemFontSize]];
    self.breadcrumbSeparator.textColor = fb2k_ui::secondaryTextColor();
    self.breadcrumbSeparator.hidden = YES;

    self.breadcrumbLabel = [NSTextField labelWithString:@""];
    self.breadcrumbLabel.font = [NSFont boldSystemFontOfSize:[NSFont smallSystemFontSize]];
    self.breadcrumbLabel.textColor = fb2k_ui::textColor();
    self.breadcrumbLabel.lineBreakMode = NSLineBreakByTruncatingTail;

    self.breadcrumbStack = [NSStackView stackViewWithViews:@[self.breadcrumbParentButton,
                                                             self.breadcrumbSeparator,
                                                             self.breadcrumbLabel]];
    self.breadcrumbStack.translatesAutoresizingMaskIntoConstraints = NO;
    self.breadcrumbStack.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    self.breadcrumbStack.alignment = NSLayoutAttributeCenterY;
    self.breadcrumbStack.spacing = browser::kTrailGap;
    [self.navigationBar addSubview:self.breadcrumbStack];

    [NSLayoutConstraint activateConstraints:@[
        [self.backButton.leadingAnchor constraintEqualToAnchor:self.navigationBar.leadingAnchor],
        [self.backButton.centerYAnchor constraintEqualToAnchor:self.navigationBar.centerYAnchor],
        // Explicit size: the styling pass below drops every control's
        // compression resistance so the panel can be narrowed, which otherwise
        // lets a long breadcrumb squeeze the chevron to zero width.
        [self.backButton.widthAnchor constraintEqualToConstant:browser::kBackButtonSize],
        [self.backButton.heightAnchor constraintEqualToConstant:browser::kBackButtonSize],
        [self.breadcrumbStack.leadingAnchor constraintEqualToAnchor:self.backButton.trailingAnchor constant:browser::kBackGap],
        // Less-than so a short trail does not stretch; the current-level label
        // has the lowest compression resistance, so it truncates first.
        [self.breadcrumbStack.trailingAnchor constraintLessThanOrEqualToAnchor:self.navigationBar.trailingAnchor],
        [self.breadcrumbStack.centerYAnchor constraintEqualToAnchor:self.navigationBar.centerYAnchor],
    ]];

    // Table view inside scroll view
    self.tableView = [[NSTableView alloc] init];
    self.tableView.translatesAutoresizingMaskIntoConstraints = NO;
    self.tableView.dataSource = self;
    self.tableView.delegate = self;
    self.tableView.rowHeight = browser::kRowHeight;
    self.tableView.intercellSpacing = NSMakeSize(browser::kCellGapX, browser::kCellGapY);
    self.tableView.allowsMultipleSelection = YES;
    self.tableView.usesAlternatingRowBackgroundColors = NO;
    self.tableView.backgroundColor = fb2k_ui::backgroundColor();
    self.tableView.doubleAction = @selector(doubleClickRow:);
    self.tableView.target = self;

    // Register for dragging (both local and non-local)
    [self.tableView setDraggingSourceOperationMask:NSDragOperationCopy forLocal:YES];
    [self.tableView setDraggingSourceOperationMask:NSDragOperationCopy forLocal:NO];
    [self.tableView registerForDraggedTypes:@[kRowsPasteboardType]];

    // The items come when it opens.
    self.tableView.menu = [[NSMenu alloc] init];
    self.tableView.menu.autoenablesItems = NO;
    self.tableView.menu.delegate = self;

    self.scrollView = [[NSScrollView alloc] init];
    self.scrollView.translatesAutoresizingMaskIntoConstraints = NO;
    self.scrollView.documentView = self.tableView;
    self.scrollView.hasVerticalScroller = YES;
    self.scrollView.hasHorizontalScroller = NO;
    self.scrollView.autohidesScrollers = YES;
    self.scrollView.borderType = NSBezelBorder;
    [container addSubview:self.scrollView];

    // Status label
    self.statusLabel = [NSTextField labelWithString:@""];
    self.statusLabel.translatesAutoresizingMaskIntoConstraints = NO;
    self.statusLabel.font = fb2k_ui::statusBarFont();
    self.statusLabel.textColor = fb2k_ui::secondaryTextColor();
    [container addSubview:self.statusLabel];

    // Lower compression resistance on every controlled subview so the toolbar
    // controls don't pin the container's min width to the sum of their intrinsic
    // content widths. They'll clip gracefully when the column is narrowed.
    for (NSView *sv in @[self.panelModeControl, self.searchField, self.searchTypeControl,
                          self.librarySectionControl, self.navigationBar, self.scrollView,
                          self.statusLabel, self.syncPullButton, self.syncPushButton,
                          self.breadcrumbStack, self.breadcrumbLabel]) {
        [sv setContentCompressionResistancePriority:1
                                       forOrientation:NSLayoutConstraintOrientationHorizontal];
        [sv setContentHuggingPriority:1
                       forOrientation:NSLayoutConstraintOrientationHorizontal];
    }

    // Layout constraints
    [NSLayoutConstraint activateConstraints:@[
        // Panel mode control (top row)
        [self.panelModeControl.topAnchor constraintEqualToAnchor:container.topAnchor constant:browser::kMargin],
        [self.panelModeControl.leadingAnchor constraintEqualToAnchor:container.leadingAnchor constant:browser::kMargin],
        [self.panelModeControl.heightAnchor constraintEqualToConstant:browser::kControlHeight],

        // Loading spinner (aligned to panel mode)
        [self.loadingSpinner.centerYAnchor constraintEqualToAnchor:self.panelModeControl.centerYAnchor],
        [self.loadingSpinner.trailingAnchor constraintEqualToAnchor:container.trailingAnchor constant:-browser::kMargin],
        [self.loadingSpinner.widthAnchor constraintEqualToConstant:browser::kSpinnerSize],
        [self.loadingSpinner.heightAnchor constraintEqualToConstant:browser::kSpinnerSize],

        // Search field (second row - search mode)
        [self.searchField.topAnchor constraintEqualToAnchor:self.panelModeControl.bottomAnchor constant:browser::kControlGap],
        [self.searchField.leadingAnchor constraintEqualToAnchor:container.leadingAnchor constant:browser::kMargin],
        [self.searchField.trailingAnchor constraintEqualToAnchor:container.trailingAnchor constant:-browser::kMargin],
        [self.searchField.heightAnchor constraintEqualToConstant:browser::kSearchFieldHeight],

        // Search type control (third row - search mode)
        [self.searchTypeControl.topAnchor constraintEqualToAnchor:self.searchField.bottomAnchor constant:browser::kControlGap],
        [self.searchTypeControl.leadingAnchor constraintEqualToAnchor:container.leadingAnchor constant:browser::kMargin],
        [self.searchTypeControl.heightAnchor constraintEqualToConstant:browser::kControlHeight],

        // Library section control (second row - library mode, shares position with search field)
        [self.librarySectionControl.topAnchor constraintEqualToAnchor:self.panelModeControl.bottomAnchor constant:browser::kControlGap],
        [self.librarySectionControl.leadingAnchor constraintEqualToAnchor:container.leadingAnchor constant:browser::kMargin],
        [self.librarySectionControl.heightAnchor constraintEqualToConstant:browser::kControlHeight],

        // Sync buttons (trailing side of library section row)
        [self.syncPushButton.trailingAnchor constraintEqualToAnchor:container.trailingAnchor constant:-browser::kMargin],
        [self.syncPushButton.centerYAnchor constraintEqualToAnchor:self.librarySectionControl.centerYAnchor],
        [self.syncPullButton.trailingAnchor constraintEqualToAnchor:self.syncPushButton.leadingAnchor constant:-browser::kSyncButtonGap],
        [self.syncPullButton.centerYAnchor constraintEqualToAnchor:self.librarySectionControl.centerYAnchor],

        // Navigation bar
        [self.navigationBar.topAnchor constraintEqualToAnchor:self.searchTypeControl.bottomAnchor constant:browser::kListGap],
        [self.navigationBar.leadingAnchor constraintEqualToAnchor:container.leadingAnchor constant:browser::kMargin],
        [self.navigationBar.trailingAnchor constraintEqualToAnchor:container.trailingAnchor constant:-browser::kMargin],
        [self.navigationBar.heightAnchor constraintEqualToConstant:browser::kControlHeight],

        // Scroll view (table)
        [self.scrollView.topAnchor constraintEqualToAnchor:self.navigationBar.bottomAnchor constant:browser::kListGap],
        [self.scrollView.leadingAnchor constraintEqualToAnchor:container.leadingAnchor constant:browser::kMargin],
        [self.scrollView.trailingAnchor constraintEqualToAnchor:container.trailingAnchor constant:-browser::kMargin],
        [self.scrollView.bottomAnchor constraintEqualToAnchor:self.statusLabel.topAnchor constant:-browser::kListGap],

        // Status label
        [self.statusLabel.leadingAnchor constraintEqualToAnchor:container.leadingAnchor constant:browser::kMargin],
        [self.statusLabel.trailingAnchor constraintEqualToAnchor:container.trailingAnchor constant:-browser::kMargin],
        [self.statusLabel.bottomAnchor constraintEqualToAnchor:container.bottomAnchor constant:-browser::kListGap],
        [self.statusLabel.heightAnchor constraintEqualToConstant:browser::kStatusHeight],
    ]];

    self.view = container;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.searchField.stringValue = jl::ns(_model->searchText());
    [self showPanel];
    _model->open(*_panelView);

    // Observe scroll for pagination
    self.scrollView.contentView.postsBoundsChangedNotifications = YES;
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(scrollViewDidScroll:)
                                                 name:NSViewBoundsDidChangeNotification
                                               object:self.scrollView.contentView];
}

- (void)showPanel {
    const tidal::BrowserPanel &panel = _model->panel();
    const bool isSearch = panel.mode == tidal::PanelMode::Search;
    self.panelModeControl.selectedSegment = static_cast<NSInteger>(panel.mode);
    self.searchTypeControl.selectedSegment = static_cast<NSInteger>(panel.searchType);
    self.librarySectionControl.selectedSegment = static_cast<NSInteger>(panel.section);
    self.searchField.hidden = !isSearch;
    self.searchTypeControl.hidden = !isSearch;
    self.librarySectionControl.hidden = isSearch;
    self.syncPullButton.hidden = isSearch;
    self.syncPushButton.hidden = isSearch;
    self.syncPullButton.enabled = panel.canSync;
    self.syncPushButton.enabled = panel.canSync;

    self.navigationBar.hidden = !panel.trail;
    if (panel.trail) {
        const bool hasParent = !panel.trail->parent.empty();
        self.breadcrumbParentButton.hidden = !hasParent;
        self.breadcrumbSeparator.hidden = !hasParent;
        self.breadcrumbParentButton.title = jl::ns(panel.trail->parent);
        self.breadcrumbParentButton.toolTip = jl::ns(panel.trail->parentTip);
        self.breadcrumbLabel.stringValue = jl::ns(panel.trail->current);
        self.backButton.toolTip = jl::ns(panel.trail->backTip);
    }

    self.statusLabel.stringValue = jl::ns(panel.status);
    if (self.loadingSpinner.hidden == panel.isBusy) {
        self.loadingSpinner.hidden = !panel.isBusy;
        if (panel.isBusy) [self.loadingSpinner startAnimation:nil];
        else [self.loadingSpinner stopAnimation:nil];
    }
}

- (void)rebuildColumns {
    while (self.tableView.tableColumns.count > 0) [self.tableView removeTableColumn:self.tableView.tableColumns.lastObject];
    for (const tidal::BrowserColumn &column : _model->columns()) {
        NSTableColumn *const made = [[NSTableColumn alloc] initWithIdentifier:jl::ns(column.id)];
        made.title = jl::ns(column.title);
        made.width = column.width;
        made.minWidth = column.minWidth;
        if (column.maxWidth > 0) made.maxWidth = column.maxWidth;
        [self.tableView addTableColumn:made];
    }
}

- (void)scrollToPoint:(NSPoint)point {
    [self.scrollView.contentView scrollToPoint:point];
    [self.scrollView reflectScrolledClipView:self.scrollView.contentView];
}

#pragma mark - What the user does

- (void)panelModeChanged:(id)sender { _model->choosePanel(static_cast<tidal::PanelMode>(self.panelModeControl.selectedSegment)); }
- (void)searchTypeChanged:(id)sender { _model->chooseSearchType(static_cast<tidal::SearchType>(self.searchTypeControl.selectedSegment)); }
- (void)librarySectionChanged:(id)sender { _model->chooseSection(static_cast<tidal::LibrarySection>(self.librarySectionControl.selectedSegment)); }
- (void)backButtonClicked:(id)sender { _model->back(); }
- (void)breadcrumbParentClicked:(id)sender { _model->goToParent(); }
- (void)syncPullClicked:(id)sender { _model->sync(tidal::SyncDirection::Pull); }
- (void)syncPushClicked:(id)sender { _model->sync(tidal::SyncDirection::Push); }
- (void)doubleClickRow:(id)sender { _model->doubleClick(self.tableView.clickedRow); }

- (void)scrollViewDidScroll:(NSNotification *)notification {
    const NSRect visible = self.scrollView.contentView.bounds;
    _model->scrolled(visible.origin.y, visible.size.height, self.tableView.frame.size.height);
}

- (void)controlTextDidChange:(NSNotification *)notification {
    if (notification.object == self.searchField) _model->type(jl::str(self.searchField.stringValue));
}

- (void)controlTextDidEndEditing:(NSNotification *)notification {
    if (notification.object != self.searchField) return;
    _model->endTyping([notification.userInfo[@"NSTextMovement"] integerValue] == NSTextMovementReturn);
}

- (void)tableViewSelectionDidChange:(NSNotification *)notification { _model->selectionChanged(); }

- (void)menuNeedsUpdate:(NSMenu *)menu {
    [menu removeAllItems];
    const NSInteger row = self.tableView.clickedRow;
    __weak JLTidalBrowserController *const weakSelf = self;
    NSMenu *const made = jl::menu(_model->menu(row), [weakSelf, row](int command) {
        if (JLTidalBrowserController *const me = weakSelf) me->_model->run(static_cast<tidal::BrowserCommand>(command), row);
    });
    while (made.numberOfItems > 0) {
        NSMenuItem *const item = [made itemAtIndex:0];
        [made removeItemAtIndex:0];
        [menu addItem:item];
    }
}

#pragma mark - Rows

- (NSInteger)numberOfRowsInTableView:(NSTableView *)tableView { return static_cast<NSInteger>(_model->rowCount()); }

- (NSTableRowView *)tableView:(NSTableView *)tableView rowViewForRow:(NSInteger)row {
    static NSString * const kRowViewID = @"TidalBrowserRowView";
    NSTableRowView *rowView = [tableView makeViewWithIdentifier:kRowViewID owner:self];
    if (!rowView) {
        rowView = [[NSTableRowView alloc] init];
        rowView.identifier = kRowViewID;
    }
    rowView.backgroundColor = (row % 2 == 1) ? fb2k_ui::alternateRowColor() : fb2k_ui::backgroundColor();
    return rowView;
}

- (NSView *)tableView:(NSTableView *)tableView viewForTableColumn:(NSTableColumn *)tableColumn row:(NSInteger)row {
    NSString *const identifier = tableColumn.identifier;
    if ([identifier isEqualToString:jl::ns(browser::kPictureColumn)]) {
        const auto picture = _model->picture(row);
        return picture ? [self artCellForCoverID:jl::ns(*picture) identifier:identifier] : nil;
    }
    const auto cell = _model->cell(jl::str(identifier), row);
    return cell ? [self textCell:identifier text:jl::ns(cell->words) font:fontFor(cell->font) color:colorFor(cell->tone)] : nil;
}

- (NSTableCellView *)artCellForCoverID:(NSString *)coverID identifier:(NSString *)identifier {
    NSTableCellView *cell = [self.tableView makeViewWithIdentifier:identifier owner:self];
    if (!cell) {
        cell = [[NSTableCellView alloc] init];
        cell.identifier = identifier;

        NSImageView *imageView = [[NSImageView alloc] init];
        imageView.translatesAutoresizingMaskIntoConstraints = NO;
        imageView.imageScaling = NSImageScaleProportionallyUpOrDown;
        imageView.wantsLayer = YES;
        imageView.layer.cornerRadius = browser::kPictureRadius;
        imageView.layer.masksToBounds = YES;
        [cell addSubview:imageView];
        cell.imageView = imageView;

        [NSLayoutConstraint activateConstraints:@[
            [imageView.centerXAnchor constraintEqualToAnchor:cell.centerXAnchor],
            [imageView.centerYAnchor constraintEqualToAnchor:cell.centerYAnchor],
            [imageView.widthAnchor constraintEqualToConstant:browser::kPictureSize],
            [imageView.heightAnchor constraintEqualToConstant:browser::kPictureSize],
        ]];
    }

    // Record which cover this image view currently represents so a late
    // download completion for a recycled cell is dropped instead of
    // painting the wrong artwork.
    cell.imageView.identifier = coverID.length > 0 ? coverID : @"";

    const tidal::ArtKind artKind = _model->pictureKind();

    if (coverID.length > 0) {
        NSImage *cached = [[JLTidalAlbumArtCache shared] cachedImageForCoverID:coverID size:browser::kPicturePixels kind:artKind];
        if (cached) {
            cell.imageView.image = cached;
            cell.imageView.contentTintColor = nil;
        } else {
            [self setPlaceholderImage:cell.imageView];
            // This cell alone, not a reload of all visible rows for each
            // picture that comes.
            __weak NSImageView *weakImageView = cell.imageView;
            [[JLTidalAlbumArtCache shared] loadImageForCoverID:coverID
                                                          size:browser::kPicturePixels
                                                          kind:artKind
                                                    completion:^(NSImage *image) {
                if (!image || ![weakImageView.identifier isEqualToString:coverID]) return; // cell reused
                weakImageView.image = image;
                weakImageView.contentTintColor = nil;
            }];
        }
    } else {
        [self setPlaceholderImage:cell.imageView];
    }

    return cell;
}

- (void)setPlaceholderImage:(NSImageView *)imageView {
    if (@available(macOS 11.0, *)) {
        imageView.image = [NSImage imageWithSystemSymbolName:@"music.note"
                                     accessibilityDescription:jl::ns(browser::kNoPicture)];
        imageView.contentTintColor = [NSColor tertiaryLabelColor];
    }
}

- (NSTableCellView *)textCell:(NSString *)identifier text:(NSString *)text
                         font:(NSFont *)font color:(NSColor *)color {
    NSTableCellView *cell = [self.tableView makeViewWithIdentifier:identifier owner:self];
    if (!cell || !cell.textField) {
        cell = [[NSTableCellView alloc] init];
        cell.identifier = identifier;

        NSTextField *textField = [NSTextField labelWithString:@""];
        textField.translatesAutoresizingMaskIntoConstraints = NO;
        textField.lineBreakMode = NSLineBreakByTruncatingTail;
        textField.drawsBackground = NO;
        textField.bordered = NO;
        textField.editable = NO;
        textField.selectable = NO;
        [cell addSubview:textField];
        cell.textField = textField;

        [NSLayoutConstraint activateConstraints:@[
            [textField.leadingAnchor constraintEqualToAnchor:cell.leadingAnchor constant:browser::kCellPadding],
            [textField.trailingAnchor constraintEqualToAnchor:cell.trailingAnchor constant:-browser::kCellPadding],
            [textField.centerYAnchor constraintEqualToAnchor:cell.centerYAnchor],
        ]];
    }

    cell.textField.stringValue = text ?: @"";
    cell.textField.font = font;
    cell.textField.textColor = color;
    return cell;
}

#pragma mark - Drags

- (nullable id<NSPasteboardWriting>)tableView:(NSTableView *)tableView pasteboardWriterForRow:(NSInteger)row {
    const auto drag = _model->dragTrack(row);
    if (_model->dragsAlbums()) return [self pasteboardItemForAlbumRow:row];
    if (!drag) return nil;

    // The table asks once per dragged row. A target that knows nothing of TIDAL
    // reads one URL from each item, so this row's own is there; SimPlaylist
    // reads all of them from the archive of any.
    NSPasteboardItem *const item = [[NSPasteboardItem alloc] init];
    [item setString:jl::ns(drag->url) forType:NSPasteboardTypeURL];
    NSData *const data = browserDragArchive(drag->urls);
    if (data) [item setData:data forType:kRowsPasteboardType];
    [item setString:[jl::ns(drag->urls) componentsJoinedByString:@"\n"] forType:NSPasteboardTypeString];
    tidal::BrowserModel::logTrackDrag(row, *drag, data != nil);
    return item;
}

// An album row drags as its tracks. Which tracks is only known once the
// album's list has been fetched, so the item promises its data and fills it
// in when the drop target asks (see the data provider below); the types are
// declared now, which is all a target checks while the drag is over it.
- (nullable id<NSPasteboardWriting>)pasteboardItemForAlbumRow:(NSInteger)row {
    const auto albumId = _model->dragAlbum(row);
    if (!albumId) return nil;
    NSPasteboardItem *const item = [[NSPasteboardItem alloc] init];
    [item setString:jl::ns(*albumId) forType:kAlbumIDPasteboardType];
    [item setDataProvider:self forTypes:@[kRowsPasteboardType, NSPasteboardTypeURL, NSPasteboardTypeString]];
    return item;
}

- (void)tableView:(NSTableView *)tableView
    draggingSession:(NSDraggingSession *)session
   willBeginAtPoint:(NSPoint)screenPoint
      forRowIndexes:(NSIndexSet *)rowIndexes {
    _model->beginDrag(jl::indexSet(rowIndexes));
}

- (void)pasteboard:(nullable NSPasteboard *)pasteboard item:(NSPasteboardItem *)item provideDataForType:(NSPasteboardType)type {
    if ([type isEqualToString:kRowsPasteboardType]) {
        NSData *const data = browserDragArchive(_model->draggedUrls());
        if (data) [item setData:data forType:type];
    } else if ([type isEqualToString:NSPasteboardTypeURL]) {
        // One URL per item, as for tracks. Only a target that cannot read
        // the format above gets this far, and it cannot expand an album.
        NSString *const albumId = [item stringForType:kAlbumIDPasteboardType];
        if (albumId.length) [item setString:jl::ns(tidal::BrowserModel::albumLink(jl::str(albumId))) forType:type];
    } else if ([type isEqualToString:NSPasteboardTypeString]) {
        // Album links, not tracks: text targets may read this while the drag
        // is still moving, and must not wait for a fetch.
        [item setString:jl::ns(_model->draggedAlbumLinks()) forType:type];
    }
}

@end
