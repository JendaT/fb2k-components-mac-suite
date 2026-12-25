//
//  CloudBrowserController.mm
//  foo_jl_cloud_streamer_mac
//
//  UI controller for Cloud Browser panel
//

#import "CloudBrowserController.h"
#include "Bridge.h"
#include "../../shared/UIStyles.h"
#include "../fb2k_sdk.h"
#include "cloud_streamer/CloudBrowser.h"
#include "cloud_streamer/fb2k/AddToPlaylist.h"
#include "cloud_streamer/fb2k/CloudHost.h"

using namespace jl::cloud_streamer;
using Metrics = BrowserMetrics;

// NSTableView subclass that consolidates drag items into a single NSDraggingItem
// to prevent cursor offset. Without this, NSTableView creates one NSDraggingItem
// per row with stacked Y-offsets, displacing the drag image from the cursor.
@interface CloudBrowserTableView : NSTableView
@end

@implementation CloudBrowserTableView

- (NSDraggingSession*)beginDraggingSessionWithItems:(NSArray<NSDraggingItem*>*)items
                                              event:(NSEvent*)event
                                             source:(id<NSDraggingSource>)source {
    // Consolidate all pasteboard writers from the original items into one NSDraggingItem
    NSPasteboardItem* consolidated = [[NSPasteboardItem alloc] init];
    for (NSDraggingItem* item in items) {
        id writer = item.item;
        if ([writer isKindOfClass:[NSPasteboardItem class]]) {
            NSPasteboardItem* pbItem = (NSPasteboardItem*)writer;
            for (NSString* type in pbItem.types) {
                NSData* data = [pbItem dataForType:type];
                if (data) {
                    [consolidated setData:data forType:type];
                }
            }
        }
    }

    NSDraggingItem* singleItem = [[NSDraggingItem alloc] initWithPasteboardWriter:consolidated];

    // Position drag image at cursor
    NSPoint location = [self convertPoint:event.locationInWindow fromView:nil];
    NSInteger row = [self rowAtPoint:location];
    NSRect rowRect = row >= 0 ? [self rectOfRow:row] : NSMakeRect(location.x - 100, location.y - 15, 200, 30);

    singleItem.draggingFrame = rowRect;
    singleItem.imageComponentsProvider = ^NSArray<NSDraggingImageComponent*>* {
        NSDraggingImageComponent* component = [[NSDraggingImageComponent alloc]
                                                initWithKey:NSDraggingImageComponentIconKey];
        // Snapshot the row as drag image
        NSImage* dragImage = [[NSImage alloc] initWithSize:rowRect.size];
        [dragImage lockFocus];
        if (row >= 0) {
            NSView* rowView = [self rowViewAtRow:row makeIfNecessary:NO];
            if (rowView) {
                NSBitmapImageRep* rep = [rowView bitmapImageRepForCachingDisplayInRect:rowView.bounds];
                [rowView cacheDisplayInRect:rowView.bounds toBitmapImageRep:rep];
                [rep drawInRect:NSMakeRect(0, 0, rowRect.size.width, rowRect.size.height)];
            }
        }
        [dragImage unlockFocus];
        component.contents = dragImage;
        component.frame = NSMakeRect(0, 0, rowRect.size.width, rowRect.size.height);
        return @[component];
    };

    return [super beginDraggingSessionWithItems:@[singleItem] event:event source:source];
}

@end

// Column identifiers
static NSString* const kColumnArtwork = @"artwork";
static NSString* const kColumnTitle = @"title_artist";
static NSString* const kColumnDuration = @"duration";

// User defaults keys
static NSString* const kLastSearchKey = @"CloudBrowserLastSearch";
static NSString* const kSelectedServiceKey = @"CloudBrowserSelectedService";

@interface CloudBrowserController ()
@property (nonatomic, strong) NSSegmentedControl* serviceSelector;
@property (nonatomic, strong) NSTextField* searchField;
@property (nonatomic, strong) NSButton* searchButton;
@property (nonatomic, strong) NSScrollView* scrollView;
@property (nonatomic, strong) NSTableView* tableView;
@property (nonatomic, strong) NSTextField* statusBar;
@property (nonatomic, strong) NSProgressIndicator* progressIndicator;
- (void)showState;
- (void)showPlaceholder;
@end

namespace {

// It lives as long as its controller, and does nothing while that one goes.
class PanelHost final : public BrowserHost {
public:
    explicit PanelHost(CloudBrowserController* panel) : m_panel(panel) {}

    std::string searchText() override { return jl::str(m_panel.searchField.stringValue); }
    void setSearchText(const std::string& text) override { m_panel.searchField.stringValue = jl::nsWhole(text) ?: @""; }
    void rowsChanged() override { [m_panel.tableView reloadData]; }
    void stateChanged() override { [m_panel showState]; }
    void siteChanged() override { [m_panel showPlaceholder]; }
    void addToPlaylist(const std::string& location, bool play) override { addToActivePlaylist(location, play); }

    std::int64_t savedSite() override { return [NSUserDefaults.standardUserDefaults integerForKey:kSelectedServiceKey]; }
    void saveSite(std::int64_t site) override {
        [NSUserDefaults.standardUserDefaults setInteger:(NSInteger)site forKey:kSelectedServiceKey];
    }
    std::string savedSearch() override { return jl::str([NSUserDefaults.standardUserDefaults stringForKey:kLastSearchKey]); }
    void saveSearch(const std::string& query) override {
        [NSUserDefaults.standardUserDefaults setObject:jl::nsWhole(query) ?: @"" forKey:kLastSearchKey];
    }

    std::shared_ptr<void> untilTyped() override {
        struct Held { __strong CloudBrowserController* panel; };
        return std::make_shared<Held>(Held{m_panel});
    }

private:
    __weak CloudBrowserController* m_panel;
};

} // anonymous namespace

@implementation CloudBrowserController {
    std::unique_ptr<PanelHost> _host;
    std::unique_ptr<CloudBrowser> _browser;
}

- (instancetype)init {
    self = [super initWithNibName:nil bundle:nil];
    if (self) {
        _transparentBackground = NO;
        _host = std::make_unique<PanelHost>(self);
        _browser = std::make_unique<CloudBrowser>(cloud(), *_host);
    }
    return self;
}

- (void)dealloc {
    _browser = nullptr;
}

- (void)loadView {
    // Create root view
    NSView* rootView;
    if (_transparentBackground) {
        NSVisualEffectView* effectView = [[NSVisualEffectView alloc] initWithFrame:NSMakeRect(0, 0, 300, 400)];
        effectView.material = NSVisualEffectMaterialSidebar;
        effectView.blendingMode = NSVisualEffectBlendingModeBehindWindow;
        effectView.state = NSVisualEffectStateFollowsWindowActiveState;
        rootView = effectView;
    } else {
        rootView = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 300, 400)];
        rootView.wantsLayer = YES;
        rootView.layer.backgroundColor = fb2k_ui::backgroundColor().CGColor;
    }
    rootView.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    self.view = rootView;

    [self setupServiceSelector];
    [self setupSearchBar];
    [self setupTableView];
    [self setupStatusBar];
    _browser->open();
}

- (void)setupServiceSelector {
    CGFloat padding = Metrics::kPadding;

    // Service selector (segmented control)
    _serviceSelector = [[NSSegmentedControl alloc] initWithFrame:NSZeroRect];
    _serviceSelector.translatesAutoresizingMaskIntoConstraints = NO;
    _serviceSelector.segmentCount = (NSInteger)CloudBrowser::kSites.size();
    for (NSUInteger i = 0; i < CloudBrowser::kSites.size(); ++i) {
        [_serviceSelector setLabel:@(CloudBrowser::kSites[i]) forSegment:(NSInteger)i];
    }
    // The third segment must not make the narrowest column wider.
    [_serviceSelector setContentHuggingPriority:1 forOrientation:NSLayoutConstraintOrientationHorizontal];
    [_serviceSelector setContentCompressionResistancePriority:1
                                               forOrientation:NSLayoutConstraintOrientationHorizontal];
    _serviceSelector.segmentStyle = NSSegmentStyleTexturedRounded;
    _serviceSelector.selectedSegment = (NSInteger)_browser->site();
    _serviceSelector.target = self;
    _serviceSelector.action = @selector(serviceChanged:);
    [self.view addSubview:_serviceSelector];

    [NSLayoutConstraint activateConstraints:@[
        [_serviceSelector.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor constant:padding],
        [_serviceSelector.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:-padding],
        [_serviceSelector.topAnchor constraintEqualToAnchor:self.view.topAnchor constant:padding],
        [_serviceSelector.heightAnchor constraintEqualToConstant:Metrics::kSitesHeight],
    ]];
}

- (void)setupSearchBar {
    CGFloat padding = Metrics::kPadding;

    // Search field
    _searchField = [[NSTextField alloc] initWithFrame:NSZeroRect];
    _searchField.translatesAutoresizingMaskIntoConstraints = NO;
    _searchField.bezelStyle = NSTextFieldRoundedBezel;
    _searchField.delegate = self;
    _searchField.target = self;
    _searchField.action = @selector(searchFieldAction:);
    [self.view addSubview:_searchField];

    // Search button
    _searchButton = [[NSButton alloc] initWithFrame:NSZeroRect];
    _searchButton.translatesAutoresizingMaskIntoConstraints = NO;
    _searchButton.bezelStyle = NSBezelStyleTexturedRounded;
    _searchButton.target = self;
    _searchButton.action = @selector(searchButtonClicked:);
    [self.view addSubview:_searchButton];

    // Progress indicator (hidden by default)
    _progressIndicator = [[NSProgressIndicator alloc] initWithFrame:NSZeroRect];
    _progressIndicator.translatesAutoresizingMaskIntoConstraints = NO;
    _progressIndicator.style = NSProgressIndicatorStyleSpinning;
    _progressIndicator.controlSize = NSControlSizeSmall;
    _progressIndicator.displayedWhenStopped = NO;
    [self.view addSubview:_progressIndicator];

    [NSLayoutConstraint activateConstraints:@[
        [_searchField.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor constant:padding],
        [_searchField.topAnchor constraintEqualToAnchor:_serviceSelector.bottomAnchor constant:padding],
        [_searchField.heightAnchor constraintEqualToConstant:Metrics::kFieldHeight],

        [_searchButton.leadingAnchor constraintEqualToAnchor:_searchField.trailingAnchor constant:padding],
        [_searchButton.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:-padding],
        [_searchButton.centerYAnchor constraintEqualToAnchor:_searchField.centerYAnchor],
        [_searchButton.widthAnchor constraintEqualToConstant:Metrics::kButtonWidth],

        [_progressIndicator.trailingAnchor constraintEqualToAnchor:_searchField.trailingAnchor constant:-Metrics::kSpinnerInset],
        [_progressIndicator.centerYAnchor constraintEqualToAnchor:_searchField.centerYAnchor],
        [_progressIndicator.widthAnchor constraintEqualToConstant:Metrics::kSpinner],
        [_progressIndicator.heightAnchor constraintEqualToConstant:Metrics::kSpinner],
    ]];
}

- (void)setupTableView {
    // Scroll view
    _scrollView = [[NSScrollView alloc] initWithFrame:NSZeroRect];
    _scrollView.translatesAutoresizingMaskIntoConstraints = NO;
    _scrollView.hasVerticalScroller = YES;
    _scrollView.hasHorizontalScroller = NO;
    _scrollView.autohidesScrollers = YES;
    _scrollView.borderType = NSNoBorder;
    _scrollView.drawsBackground = NO;
    [self.view addSubview:_scrollView];

    // Table view (using subclass to fix drag cursor offset)
    _tableView = [[CloudBrowserTableView alloc] initWithFrame:NSZeroRect];
    _tableView.dataSource = self;
    _tableView.delegate = self;
    _tableView.rowHeight = Metrics::kRowHeight;
    _tableView.allowsMultipleSelection = NO;
    _tableView.allowsEmptySelection = YES;
    _tableView.usesAlternatingRowBackgroundColors = NO;
    _tableView.backgroundColor = _transparentBackground ? [NSColor clearColor] : fb2k_ui::backgroundColor();
    _tableView.doubleAction = @selector(tableViewDoubleClick:);
    _tableView.target = self;
    _tableView.intercellSpacing = NSMakeSize(0, 0);
    _tableView.gridStyleMask = NSTableViewGridNone;
    _tableView.selectionHighlightStyle = NSTableViewSelectionHighlightStyleRegular;

    // No header for cleaner look
    _tableView.headerView = nil;

    // Enable drag from table
    [_tableView setDraggingSourceOperationMask:NSDragOperationCopy forLocal:NO];
    [_tableView setDraggingSourceOperationMask:NSDragOperationCopy forLocal:YES];

    // Artwork column (fixed)
    NSTableColumn* artworkColumn = [[NSTableColumn alloc] initWithIdentifier:kColumnArtwork];
    artworkColumn.title = @"";
    artworkColumn.width = Metrics::kPictureColumn;
    artworkColumn.minWidth = Metrics::kPictureColumn;
    artworkColumn.maxWidth = Metrics::kPictureColumn;
    artworkColumn.resizingMask = NSTableColumnNoResizing;
    [_tableView addTableColumn:artworkColumn];

    // Title-Artist column (flexible)
    NSTableColumn* titleColumn = [[NSTableColumn alloc] initWithIdentifier:kColumnTitle];
    titleColumn.title = @"Title - Artist";
    titleColumn.width = Metrics::kTitleColumn;
    titleColumn.minWidth = Metrics::kTitleColumnMin;
    titleColumn.resizingMask = NSTableColumnAutoresizingMask | NSTableColumnUserResizingMask;
    [_tableView addTableColumn:titleColumn];

    // Duration column (fixed)
    NSTableColumn* durationColumn = [[NSTableColumn alloc] initWithIdentifier:kColumnDuration];
    durationColumn.title = @"Duration";
    durationColumn.width = Metrics::kDurationColumn;
    durationColumn.minWidth = Metrics::kDurationColumn;
    durationColumn.maxWidth = Metrics::kDurationColumn;
    durationColumn.resizingMask = NSTableColumnNoResizing;
    [_tableView addTableColumn:durationColumn];

    _scrollView.documentView = _tableView;

    [NSLayoutConstraint activateConstraints:@[
        [_scrollView.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [_scrollView.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [_scrollView.topAnchor constraintEqualToAnchor:self.view.topAnchor constant:Metrics::kListTop],
        [_scrollView.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor constant:-Metrics::kListBottom],
    ]];
}

- (void)setupStatusBar {
    _statusBar = [[NSTextField alloc] initWithFrame:NSZeroRect];
    _statusBar.translatesAutoresizingMaskIntoConstraints = NO;
    _statusBar.editable = NO;
    _statusBar.selectable = NO;
    _statusBar.bordered = NO;
    _statusBar.drawsBackground = NO;
    _statusBar.font = fb2k_ui::statusBarFont();
    _statusBar.textColor = fb2k_ui::secondaryTextColor();
    _statusBar.alignment = NSTextAlignmentLeft;
    _statusBar.lineBreakMode = NSLineBreakByTruncatingTail;
    [self.view addSubview:_statusBar];

    [NSLayoutConstraint activateConstraints:@[
        [_statusBar.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor constant:Metrics::kPadding],
        [_statusBar.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:-Metrics::kPadding],
        [_statusBar.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor constant:-Metrics::kStatusBottom],
        [_statusBar.heightAnchor constraintEqualToConstant:Metrics::kStatusHeight],
    ]];
}

#pragma mark - State

- (void)showState {
    _statusBar.stringValue = jl::ns(_browser->statusText());
    _searchButton.title = jl::ns(_browser->buttonTitle());
    if (_browser->searching()) {
        [_progressIndicator startAnimation:nil];
    } else {
        [_progressIndicator stopAnimation:nil];
    }
}

- (void)showPlaceholder {
    _searchField.placeholderString = jl::ns(_browser->placeholder());
}

#pragma mark - Actions

- (void)serviceChanged:(id)sender {
    _browser->setSite((SearchSite)_serviceSelector.selectedSegment);
}

- (void)searchFieldAction:(id)sender {
    _browser->submit();
}

- (void)searchButtonClicked:(id)sender {
    _browser->buttonPressed();
}

- (std::optional<std::size_t>)selectedRow {
    const NSInteger row = _tableView.selectedRow;
    return row < 0 ? std::nullopt : std::optional((std::size_t)row);
}

- (void)tableViewDoubleClick:(id)sender {
    _browser->doubleClicked([self selectedRow]);
}

#pragma mark - NSTableViewDataSource

- (NSInteger)numberOfRowsInTableView:(NSTableView*)tableView {
    return (NSInteger)_browser->rows().size();
}

#pragma mark - NSTableViewDelegate

- (NSView*)tableView:(NSTableView*)tableView viewForTableColumn:(NSTableColumn*)tableColumn row:(NSInteger)row {
    NSString* identifier = tableColumn.identifier;

    if (row < 0 || row >= (NSInteger)_browser->rows().size()) {
        return nil;
    }
    const CloudTrack& track = _browser->rows()[(size_t)row];

    // Artwork column - uses NSImageView
    if ([identifier isEqualToString:kColumnArtwork]) {
        NSTableCellView* cellView = [tableView makeViewWithIdentifier:identifier owner:self];
        if (!cellView) {
            cellView = [[NSTableCellView alloc] init];
            cellView.identifier = identifier;

            NSImageView* imageView = [[NSImageView alloc] init];
            imageView.translatesAutoresizingMaskIntoConstraints = NO;
            imageView.imageScaling = NSImageScaleProportionallyUpOrDown;
            imageView.wantsLayer = YES;
            imageView.layer.cornerRadius = Metrics::kPictureRadius;
            imageView.layer.masksToBounds = YES;
            imageView.layer.backgroundColor = [NSColor darkGrayColor].CGColor;
            imageView.tag = 100;  // Tag for finding later
            [cellView addSubview:imageView];
            cellView.imageView = imageView;

            [NSLayoutConstraint activateConstraints:@[
                [imageView.widthAnchor constraintEqualToConstant:Metrics::kPicture],
                [imageView.heightAnchor constraintEqualToConstant:Metrics::kPicture],
                [imageView.centerXAnchor constraintEqualToAnchor:cellView.centerXAnchor],
                [imageView.centerYAnchor constraintEqualToAnchor:cellView.centerYAnchor]
            ]];
        }

        NSImageView* imageView = cellView.imageView;
        imageView.image = nil;  // Clear while loading

        // Load thumbnail asynchronously
        if (!track.thumbnailURL.empty()) {
            __weak NSImageView* weakImageView = imageView;

            cloud().thumbnails->fetchData(track.thumbnailURL, [weakImageView](const ThumbnailResult& result) {
                if (result.success && result.imageData) {
                    NSImage* image = [[NSImage alloc] initWithData:jl::data(result.imageData)];
                    if (image) {
                        dispatch_async(dispatch_get_main_queue(), ^{
                            NSImageView* strongImageView = weakImageView;
                            if (strongImageView) {
                                strongImageView.image = image;
                            }
                        });
                    }
                }
            });
        }

        return cellView;
    }

    // Text columns
    NSTableCellView* cellView = [tableView makeViewWithIdentifier:identifier owner:self];
    if (!cellView) {
        cellView = [[NSTableCellView alloc] init];
        cellView.identifier = identifier;

        NSTextField* textField = [[NSTextField alloc] init];
        textField.bordered = NO;
        textField.editable = NO;
        textField.selectable = NO;
        textField.drawsBackground = NO;
        textField.translatesAutoresizingMaskIntoConstraints = NO;
        textField.lineBreakMode = NSLineBreakByTruncatingTail;
        [cellView addSubview:textField];
        cellView.textField = textField;

        [NSLayoutConstraint activateConstraints:@[
            [textField.leadingAnchor constraintEqualToAnchor:cellView.leadingAnchor constant:fb2k_ui::kCellTextPadding],
            [textField.trailingAnchor constraintEqualToAnchor:cellView.trailingAnchor constant:-fb2k_ui::kCellTextPadding],
            [textField.centerYAnchor constraintEqualToAnchor:cellView.centerYAnchor]
        ]];
    }

    NSTextField* textField = cellView.textField;

    if ([identifier isEqualToString:kColumnTitle]) {
        textField.stringValue = jl::ns(displayTitle(track));
        textField.font = fb2k_ui::rowFont();
        textField.textColor = fb2k_ui::textColor();
    } else if ([identifier isEqualToString:kColumnDuration]) {
        textField.stringValue = jl::ns(formattedDuration(track));
        textField.font = fb2k_ui::monospacedDigitFont();
        textField.textColor = fb2k_ui::secondaryTextColor();
        textField.alignment = NSTextAlignmentRight;
    }

    return cellView;
}

- (void)tableViewSelectionDidChange:(NSNotification*)notification {
    // Update UI based on selection if needed
}

#pragma mark - Drag Support

- (id<NSPasteboardWriting>)tableView:(NSTableView*)tableView pasteboardWriterForRow:(NSInteger)row {
    FB2K_console_formatter() << "[CloudBrowser] pasteboardWriterForRow:" << row;

    if (row < 0 || row >= (NSInteger)_browser->rows().size()) {
        FB2K_console_formatter() << "[CloudBrowser] row out of bounds";
        return nil;
    }

    NSString* urlString = jl::ns(_browser->dragged((std::size_t)row));
    FB2K_console_formatter() << "[CloudBrowser] urlString: " << [urlString UTF8String];

    if (urlString.length == 0) {
        FB2K_console_formatter() << "[CloudBrowser] empty URL";
        return nil;
    }

    // Create pasteboard item with multiple types for compatibility
    // This is the exact pattern from the working MVP
    NSPasteboardItem* item = [[NSPasteboardItem alloc] init];
    [item setString:urlString forType:NSPasteboardTypeURL];
    [item setString:urlString forType:NSPasteboardTypeString];

    FB2K_console_formatter() << "[CloudBrowser] returning pasteboard item with URL: " << [urlString UTF8String];
    return item;
}

#pragma mark - NSTextFieldDelegate

- (void)controlTextDidChange:(NSNotification*)notification {
    _browser->typed();
}

#pragma mark - Keyboard Handling

- (void)keyDown:(NSEvent*)event {
    NSString* chars = event.charactersIgnoringModifiers;
    unichar key = [chars characterAtIndex:0];

    jl::KeyInput pressed;
    pressed.modifiers = jl::modifiers(event.modifierFlags);
    if (key == NSCarriageReturnCharacter || key == NSEnterCharacter) {
        pressed.key = jl::Key::Return;
    } else if (key == 0x1B) {
        pressed.key = jl::Key::Escape;
    }
    if (!_browser->keyPressed(pressed, [self selectedRow])) [super keyDown:event];
}

@end
