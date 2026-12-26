//
//  CloudPreferencesController.mm
//  foo_jl_cloud_streamer_mac
//
//  Preferences page implementation
//

#import "CloudPreferencesController.h"
#include "Bridge.h"
#include "../fb2k_sdk.h"
#include "cloud_streamer/CloudPreferences.h"
#include "cloud_streamer/fb2k/CloudHost.h"
#import "../../../../shared/PreferencesCommon.h"
#include "../Integration/ComponentInfo.h"

using namespace jl::cloud_streamer;
using Page = CloudPreferences;

// The controls. The rows, their texts and what they do are in core/cloud_streamer/CloudPreferences.h.
@interface CloudPreferencesController ()
@property (nonatomic, strong) NSTextField *ytdlpPathField;
@property (nonatomic, strong) NSTextField *ytdlpStatusLabel;
@property (nonatomic, strong) NSPopUpButton *mixcloudFormatPopup;
@property (nonatomic, strong) NSPopUpButton *soundcloudFormatPopup;
@property (nonatomic, strong) NSTextField *streamCacheLabel;
@property (nonatomic, strong) NSTextField *metadataCacheLabel;
@property (nonatomic, strong) NSTextField *thumbnailCacheLabel;
@property (nonatomic, strong) NSButton *debugLoggingCheckbox;
- (void)showStatus:(const Page::PathStatus &)status;
@end

@implementation CloudPreferencesController {
    std::unique_ptr<Page> _page;
}

- (instancetype)init {
    self = [super initWithNibName:nil bundle:nil];
    if (self) {
        __weak CloudPreferencesController *weakSelf = self;
        _page = std::make_unique<Page>(cloud(), [weakSelf](const Page::PathStatus &status) { [weakSelf showStatus:status]; });
    }
    return self;
}

#pragma mark - Building the page

// A label of a fixed width and the controls beside it.
- (NSStackView *)rowWithLabel:(NSString *)text width:(CGFloat)width controls:(NSArray<NSView *> *)controls {
    NSStackView *row = [[NSStackView alloc] init];
    row.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    row.spacing = Page::kGap;
    row.alignment = NSLayoutAttributeCenterY;

    NSTextField *label = JLCreateLabel(text);
    label.translatesAutoresizingMaskIntoConstraints = NO;
    [label.widthAnchor constraintEqualToConstant:width].active = YES;
    [row addArrangedSubview:label];
    for (NSView *control in controls) [row addArrangedSubview:control];
    return row;
}

- (NSView *)pathRow:(NSString *)label {
    self.ytdlpPathField = [[NSTextField alloc] init];
    self.ytdlpPathField.translatesAutoresizingMaskIntoConstraints = NO;
    self.ytdlpPathField.font = [NSFont systemFontOfSize:11];
    self.ytdlpPathField.placeholderString = jl::ns(_page->examplePath());
    [self.ytdlpPathField.widthAnchor constraintEqualToConstant:Page::kPathWidth].active = YES;
    self.ytdlpPathField.target = self;
    self.ytdlpPathField.action = @selector(ytdlpPathChanged:);

    NSButton *browse = [NSButton buttonWithTitle:@(Page::kBrowse) target:self action:@selector(browseForYtdlp:)];
    return [self rowWithLabel:label width:Page::kPathLabelWidth controls:@[self.ytdlpPathField, browse]];
}

- (NSPopUpButton *)popupFor:(const jl::SettingRow &)row {
    NSPopUpButton *popup = [[NSPopUpButton alloc] init];
    for (const auto &[number, title] : row.choices) [popup addItemWithTitle:jl::ns(title)];   // the number is the place in the list
    popup.target = self;
    popup.action = @selector(settingChanged:);
    return popup;
}

- (NSView *)viewFor:(const jl::SettingRow &)row {
    using Kind = jl::SettingRow::Kind;
    NSString *label = jl::ns(row.label);
    switch (row.kind) {
        case Kind::Heading:
            return JLCreateSectionHeader(label);
        case Kind::Text:
            return [self pathRow:label];
        case Kind::Choice: {
            NSPopUpButton *popup = [self popupFor:row];
            if (row.id == kMixcloudRow) self.mixcloudFormatPopup = popup;
            else self.soundcloudFormatPopup = popup;
            return [self rowWithLabel:label width:Page::kFormatLabelWidth controls:@[popup]];
        }
        case Kind::Toggle:
            return self.debugLoggingCheckbox = [NSButton checkboxWithTitle:label target:self action:@selector(settingChanged:)];
        case Kind::Button:
            return [NSButton buttonWithTitle:label target:self action:@selector(clearCaches:)];
        default:
            break;
    }
    if (row.id == kPathStatusRow) return self.ytdlpStatusLabel = JLCreateHelperText(label);
    if (row.id == kStreamsRow) return self.streamCacheLabel = JLCreateLabel(label);
    if (row.id == kMetadataRow) return self.metadataCacheLabel = JLCreateLabel(label);
    if (row.id == kThumbnailsRow) return self.thumbnailCacheLabel = JLCreateLabel(label);
    return JLCreateHelperText(label);
}

- (void)loadView {
    NSView *container = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, Page::kWidth, Page::kHeight)];
    __block CGFloat top = Page::kTop;
    void (^add)(NSView *, CGFloat, CGFloat) = ^(NSView *view, CGFloat left, CGFloat height) {
        view.translatesAutoresizingMaskIntoConstraints = NO;
        [container addSubview:view];
        [NSLayoutConstraint activateConstraints:@[
            [view.topAnchor constraintEqualToAnchor:container.topAnchor constant:top],
            [view.leadingAnchor constraintEqualToAnchor:container.leadingAnchor constant:left],
            [view.trailingAnchor constraintLessThanOrEqualToAnchor:container.trailingAnchor constant:-JLPrefsLeftMargin],
        ]];
        top += height;
    };

    NSTextField *title = JLCreatePreferencesTitle(@(Page::kTitle));
    add(title, JLPrefsLeftMargin, Page::kTitleHeight);
    JLAddPreferencesInfoButton(container, title, self, @selector(showComponentInfo:));

    for (const PlacedPreference &placed : Page::rows()) {
        const bool heading = placed.row.kind == jl::SettingRow::Kind::Heading;
        add([self viewFor:placed.row], JLPrefsLeftMargin + (heading ? 0 : JLPrefsIndent), placed.height);
    }
    self.view = container;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    [self loadSettings];
    [self showCaches];
    [self checkPath];
}

#pragma mark - Settings

- (void)loadSettings {
    const Page::Values values = _page->load();
    self.ytdlpPathField.stringValue = jl::ns(values.path);
    [self.mixcloudFormatPopup selectItemAtIndex:(NSInteger)values.mixcloud];
    [self.soundcloudFormatPopup selectItemAtIndex:(NSInteger)values.soundcloud];
    self.debugLoggingCheckbox.state = values.debug ? NSControlStateValueOn : NSControlStateValueOff;
}

- (void)saveSettings {
    _page->save({
        .path = jl::str(self.ytdlpPathField.stringValue),
        .mixcloud = self.mixcloudFormatPopup.indexOfSelectedItem,
        .soundcloud = self.soundcloudFormatPopup.indexOfSelectedItem,
        .debug = self.debugLoggingCheckbox.state == NSControlStateValueOn,
    });
}

- (void)checkPath {
    _page->check(jl::str(self.ytdlpPathField.stringValue));
}

#pragma mark - Actions

- (void)ytdlpPathChanged:(id)sender {
    [self saveSettings];
    [self checkPath];
}

- (void)browseForYtdlp:(id)sender {
    NSOpenPanel *panel = [NSOpenPanel openPanel];
    panel.canChooseFiles = YES;
    panel.canChooseDirectories = NO;
    panel.allowsMultipleSelection = NO;
    panel.directoryURL = [NSURL fileURLWithPath:jl::ns(_page->browseFolder())];
    panel.message = @(Page::kBrowseMessage);

    __weak typeof(self) weakSelf = self;
    [panel beginSheetModalForWindow:self.view.window completionHandler:^(NSModalResponse result) {
        if (result == NSModalResponseOK && panel.URL) {
            weakSelf.ytdlpPathField.stringValue = panel.URL.path;
            [weakSelf ytdlpPathChanged:nil];
        }
    }];
}

- (void)settingChanged:(id)sender {
    [self saveSettings];
}

- (void)clearCaches:(id)sender {
    _page->clearCaches();
    [self showCaches];

    const jl::Prompt said = Page::cachesCleared();
    NSAlert *alert = [[NSAlert alloc] init];
    alert.messageText = jl::ns(said.title);
    alert.informativeText = jl::ns(said.message);
    alert.alertStyle = NSAlertStyleInformational;
    for (const std::string &button : said.buttons) [alert addButtonWithTitle:jl::ns(button)];
    [alert runModal];
}

#pragma mark - Updates

- (void)showStatus:(const Page::PathStatus &)status {
    self.ytdlpStatusLabel.stringValue = jl::ns(status.text);
    switch (status.kind) {
        case Page::PathStatus::Kind::Checking: self.ytdlpStatusLabel.textColor = NSColor.secondaryLabelColor; break;
        case Page::PathStatus::Kind::Valid: self.ytdlpStatusLabel.textColor = NSColor.systemGreenColor; break;
        case Page::PathStatus::Kind::Invalid: self.ytdlpStatusLabel.textColor = NSColor.systemRedColor; break;
        case Page::PathStatus::Kind::Missing: self.ytdlpStatusLabel.textColor = NSColor.systemOrangeColor; break;
    }
}

- (void)showCaches {
    const Page::CacheTexts texts = _page->cacheTexts();
    self.streamCacheLabel.stringValue = jl::ns(texts.streams);
    self.metadataCacheLabel.stringValue = jl::ns(texts.metadata);
    self.thumbnailCacheLabel.stringValue = jl::ns(texts.thumbnails);
}

- (void)showComponentInfo:(NSButton *)sender {
    JLShowComponentInfo(sender, JLComponentInfoRows());
}

@end
