//
//  OrganizerPreferencesController.mm
//  foo_plorg_mac
//
//  Preferences page in the Waveform Seekbar / Level Meter style: two columns
//  of cards, each setting with a short hint. The rows, their places and what
//  they do are in plorg/OrganizerPage.h. Every control is built once; relayout
//  hides the Mirror SSD and Traktor rows while their checkbox is unticked and
//  re-frames the cards around text whose height changes (status, refusals).
//

#import "OrganizerPreferencesController.h"
#import "LinkFoldersController.h"
#import "../Core/TreeModel.h"
#import "../Core/ConfigHelper.h"
#import "../Core/MirrorStatusService.h"
#import "../../../../shared/PreferencesCommon.h"
#include "../Integration/ComponentInfo.h"
#import "../Integration/LinkService.h"
#import "../Integration/PlorgLinkPaths.h"
#include "../../../../shared/jl_link_paths.h"

#include "Bridge.h"
#include "MacPrompts.h"
#include "Services.h"
#include "fb2k/SdkServices.h"
#include "plorg/OrganizerPage.h"
#include "plorg/fb2k/MirrorField.h"

#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

#include <algorithm>
#include <cmath>
#include <optional>
#include <string>
#include <vector>

using namespace jl::plorg;
using Kind = jl::SettingRow::Kind;

// Flipped document view: the page scrolls from the top.
@interface PlorgPreferencesFlippedView : NSView
@end

@implementation PlorgPreferencesFlippedView
- (BOOL)isFlipped { return YES; }
@end

namespace {

struct RowViews {
    NSTextField *label = nil;   // above the control; of a heading: the card's title
    NSView *control = nil;      // of a heading: the card
    NSTextField *help = nil;
};

// The one hint style; refusals turn it red and restoring comes back here.
void styleHint(NSTextField *hint) {
    hint.font = [NSFont systemFontOfSize:11];
    hint.textColor = [NSColor secondaryLabelColor];
}

NSTextField *hintWithText(const std::string &text) {
    NSTextField *hint = [NSTextField wrappingLabelWithString:jl::ns(text)];
    styleHint(hint);
    return hint;
}

double textHeight(NSTextField *text, double width) {
    text.preferredMaxLayoutWidth = width;
    return std::ceil([text.cell cellSizeForBounds:NSMakeRect(0, 0, width, 10000)].height);
}

// What is seen of a push button
NSSize visibleSize(NSView *button) {
    return [button alignmentRectForFrame:button.frame].size;
}

void placeButton(NSView *button, const jl::Rect &visible) {
    button.frame = [button frameForAlignmentRect:jl::cg(visible)];
}

NSControlStateValue stateFor(bool on) {
    return on ? NSControlStateValueOn : NSControlStateValueOff;
}

} // namespace


@implementation OrganizerPreferencesController {
    PlorgPreferencesFlippedView *_page;
    std::optional<OrganizerPage> _model;
    std::vector<PageRow> _rows;
    std::vector<RowViews> _views;  // of each row
    OrganizerPage::DiskChoices _disks;
    NSButton *_resetButton;
}

- (instancetype)init {
    if ((self = [super initWithNibName:nil bundle:nil])) {
        __weak OrganizerPreferencesController *weakSelf = self;
        _model.emplace(
            OrganizerPage::Services{
                .settings = plorg_config::sharedSettings(),
                .tree = treeOf([TreeModel shared]),
                .files = jl::makeFiles(),
                .prompts = jl::makePrompts({.place = jl::PromptOptions::Place::Modal}),
                .log = jl::fb2kx::makeConsoleLog("[Plorg]"),
                .disks = localVolumes,
                .home = homeDirectory(),
            },
            OrganizerPage::View{
                .refresh = [weakSelf] { [weakSelf showSettings]; },
                .settingsChanged = [] { [[NSNotificationCenter defaultCenter] postNotificationName:@"PlorgSettingsChanged" object:nil]; },
                .mirrorChanged = [] {
                    [[PlorgMirrorStatusService shared] settingsChanged];
                    [[PlorgLinkService shared] settingsChanged];
                },
                .traktorChanged = [weakSelf] { [weakSelf traktorSettingsChanged]; },
            });
        _rows = organizerPageRows();
        _views.resize(_rows.size());
    }
    return self;
}

- (void)loadView {
    // The page is taller than the host's box: a flipped document view sized
    // to its content, inside a scroll view. The horizontal scroller (hidden
    // when the page fits) keeps the right column reachable in a narrow host.
    const NSRect frame = NSMakeRect(0, 0, layoutPage({}, {}, {}).size.w, 600);
    _page = [[PlorgPreferencesFlippedView alloc] initWithFrame:frame];
    _page.autoresizingMask = 0;

    NSScrollView *scrollView = [[NSScrollView alloc] initWithFrame:frame];
    scrollView.hasVerticalScroller = YES;
    scrollView.hasHorizontalScroller = YES;
    scrollView.autohidesScrollers = YES;
    scrollView.borderType = NSNoBorder;
    scrollView.drawsBackground = NO;
    scrollView.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    scrollView.documentView = _page;
    self.view = scrollView;

    [self buildPage];
    [self relayout];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    [self loadSettings];
    NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
    [center addObserver:self selector:@selector(mirrorStatusChanged:) name:PlorgMirrorStatusChangedNotification object:nil];
    [center addObserver:self selector:@selector(linksChanged:) name:PlorgLinksChangedNotification object:nil];
    // Another JL component (or this page) changed the Adding files settings
    [center addObserver:self selector:@selector(linkPathsChanged:) name:jl_link_paths::kChangedNotification object:nil];
}

- (void)viewWillAppear {
    [super viewWillAppear];
    if (_model->ticked(page::kTraktorEnabled)) [[PlorgLinkService shared] refreshStatus];
    [self updateLinkPathsStatus];  // the share may have been mounted or unmounted since
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

#pragma mark - Building the page

- (size_t)rowOf:(const std::string &)id {
    return (size_t)(std::ranges::find_if(_rows, [&](const PageRow &row) { return row.row.id == id; }) - _rows.begin());
}

- (NSButton *)buttonOf:(const std::string &)id { return (NSButton *)_views[[self rowOf:id]].control; }
- (NSTextField *)fieldOf:(const std::string &)id { return (NSTextField *)_views[[self rowOf:id]].control; }

- (void)buildPage {
    NSTextField *title = JLCreatePreferencesTitle(@(page::kTitle));
    [title sizeToFit];
    title.frameOrigin = jl::cg(layoutPage({}, {}, {}).title);
    [_page addSubview:title];
    JLAddPreferencesInfoButton(_page, title, self, @selector(showComponentInfo:));

    for (size_t i = 0; i < _rows.size(); i++) [self buildRow:_rows[i] views:_views[i]];
    [self buttonOf:page::kMirrorChoose].enabled = NO;

    _resetButton = [self pushButton:@(page::kReset) action:@selector(resetToDefaults:)];
    [_page addSubview:_resetButton];
}

- (void)buildRow:(const PageRow &)row views:(RowViews &)views {
    const jl::SettingRow &setting = row.row;
    if (setting.kind == Kind::Heading) return [self buildCard:jl::ns(setting.label) views:views];
    if (setting.kind == Kind::Text || setting.kind == Kind::Choice) {
        views.label = [NSTextField labelWithString:jl::ns(setting.label)];
        views.label.font = [NSFont systemFontOfSize:13];
    }
    if (!setting.help.empty() || setting.id == page::kMirrorStatus) views.help = hintWithText(setting.help);
    views.control = [self controlFor:setting];
    views.control.identifier = jl::ns(setting.id);
    for (NSView *view : {(NSView *)views.label, (NSView *)views.help, views.control}) {
        if (view) [_page addSubview:view];
    }

    if (setting.kind == Kind::Note) return;
    const std::string &help = row.spokenHelp.empty() ? setting.help : row.spokenHelp;
    if (views.label) views.control.accessibilityTitleUIElement = views.label;
    if (!help.empty()) views.control.accessibilityHelp = jl::ns(help);
    if (!setting.spokenName.empty()) views.control.accessibilityLabel = jl::ns(setting.spokenName);
}

- (void)buildCard:(NSString *)title views:(RowViews &)views {
    views.label = [NSTextField labelWithAttributedString:[[NSAttributedString alloc]
        initWithString:title.uppercaseString
            attributes:@{ NSFontAttributeName: [NSFont systemFontOfSize:11 weight:NSFontWeightMedium],
                          NSForegroundColorAttributeName: [NSColor secondaryLabelColor],
                          NSKernAttributeName: @0.6 }]];
    [views.label sizeToFit];
    [_page addSubview:views.label];
    NSBox *box = [[NSBox alloc] initWithFrame:NSZeroRect];
    box.boxType = NSBoxCustom;
    box.titlePosition = NSNoTitle;
    box.cornerRadius = 8.0;
    box.borderWidth = 1.0;
    box.borderColor = [NSColor separatorColor];
    box.fillColor = [[NSColor labelColor] colorWithAlphaComponent:0.035];
    [_page addSubview:box positioned:NSWindowBelow relativeTo:nil];
    views.control = box;
}

- (NSView *)controlFor:(const jl::SettingRow &)row {
    NSString *label = jl::ns(row.label);
    switch (row.kind) {
        case Kind::Toggle: {
            NSButton *box = [NSButton checkboxWithTitle:label target:self action:@selector(toggled:)];
            box.font = [NSFont systemFontOfSize:13];
            return box;
        }
        case Kind::Choice: {
            NSPopUpButton *popup = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
            popup.target = self;
            popup.action = @selector(mirrorVolumeChanged:);
            return popup;
        }
        case Kind::Text: {
            NSTextField *field = [[NSTextField alloc] initWithFrame:NSZeroRect];
            field.placeholderString = jl::ns(row.prompt);
            field.target = self;
            field.action = @selector(entered:);
            field.cell.sendsActionOnEndEditing = YES;
            return field;
        }
        case Kind::Button:
            return [self pushButton:label action:@selector(pressed:)];
        default: {
            if (!row.label.empty()) return hintWithText(row.label);
            NSTextField *text = [NSTextField wrappingLabelWithString:@""];
            text.font = [NSFont systemFontOfSize:11];
            return text;
        }
    }
}

- (NSButton *)pushButton:(NSString *)title action:(SEL)action {
    NSButton *button = [NSButton buttonWithTitle:title target:self action:action];
    [button sizeToFit];
    return button;
}

#pragma mark - Layout

// Text heights may have changed, or rows come and go.
- (void)relayout {
    const NSRect reset = [_resetButton alignmentRectForFrame:_resetButton.frame];
    const PageLayout layout = layoutPage(_rows, [self](const std::string &id) { return self->_model->ticked(id); }, {
        .label = [self](size_t row, double width) { return textHeight((NSTextField *)self->_views[row].control, width); },
        .help = [self](size_t row, double width) { return textHeight(self->_views[row].help, width); },
        .title = [self](size_t row) { return NSHeight(self->_views[row].label.frame); },
        .field = [self](size_t row) { return self->_views[row].control.intrinsicContentSize.height; },
        .button = [self](size_t row) {
            const NSSize size = visibleSize(self->_views[row].control);
            return jl::Size{size.width, size.height};
        },
        .reset = {NSWidth(reset), NSHeight(reset)},
        .resetOverhang = NSMaxY(_resetButton.frame) - NSMaxY(reset),
    });
    for (size_t i = 0; i < _rows.size(); i++) {
        const RowViews &views = _views[i];
        const RowBoxes &boxes = layout.rows[i];
        views.label.hidden = views.control.hidden = views.help.hidden = !boxes.shown;
        if (!boxes.shown) continue;
        if (_rows[i].row.kind == Kind::Button) placeButton(views.control, boxes.control);
        else views.control.frame = jl::cg(boxes.control);
        if (_rows[i].row.kind == Kind::Heading) views.label.frameOrigin = NSMakePoint(boxes.label.x, boxes.label.y);
        else views.label.frame = jl::cg(boxes.label);
        views.help.frame = jl::cg(boxes.help);
    }
    placeButton(_resetButton, layout.reset);
    [_page setFrameSize:NSMakeSize(layout.size.w, layout.size.h)];
}

#pragma mark - Settings

- (void)loadSettings {
    _model->load();
    [self showSettings];
    for (const char *id : {page::kMirrorSubfolder, page::kMirrorShareFolder, page::kTraktorCollection}) {
        [self fieldOf:id].stringValue = jl::ns(_model->text(id));
    }
    if (_model->ticked(page::kMirrorEnabled)) {
        [self rebuildMirrorVolumePopup];
        [self updateMirrorStatus];
    }
    [self fieldOf:page::kTraktorStatus].stringValue = [PlorgLinkService shared].statusText;
    [self loadLinkPaths];
    [self relayout];
}

// The switches and the node format. Those for adding files are not the model's.
- (void)showSettings {
    for (size_t i = 0; i < _rows.size(); i++) {
        const std::string &id = _rows[i].row.id;
        if (_rows[i].row.kind != Kind::Toggle || id == page::kLinkPathsEnabled || id == page::kLinkPathsSync) continue;
        ((NSButton *)_views[i].control).state = stateFor(_model->ticked(id));
    }
    [self fieldOf:page::kNodeFormat].stringValue = jl::ns(_model->nodeFormat());
}

- (void)toggled:(NSButton *)box {
    const std::string id = jl::str(box.identifier);
    const bool on = box.state == NSControlStateValueOn;
    if (id == page::kLinkPathsEnabled) return jl_link_paths::setEnabled(PlorgLinkPathsPrefix, on);
    if (id == page::kLinkPathsSync) return jl_link_paths::setSync(PlorgLinkPathsPrefix, on);
    // What is typed in a field commits before its row hides.
    if (id == page::kMirrorEnabled || id == page::kTraktorEnabled) [self commitPendingEdit];
    _model->typeNodeFormat(jl::str([self fieldOf:page::kNodeFormat].stringValue));
    _model->setTicked(id, on);
    if (id != page::kMirrorEnabled) return;
    if (on) {
        [self rebuildMirrorVolumePopup];
        [self updateMirrorStatus];
    }
    [self relayout];
}

- (void)entered:(NSTextField *)field {
    const std::string id = jl::str(field.identifier), typed = jl::str(field.stringValue);
    if (id == page::kNodeFormat) {
        _model->typeNodeFormat(typed);
        _model->save();
    } else if (id == page::kLinkPathsFolder) {
        [self linkPathsFolderEntered:typed];
    } else {
        [self show:id == page::kMirrorSubfolder     ? _model->enterSubfolder(typed)
                   : id == page::kMirrorShareFolder ? _model->enterShareFolder(typed)
                                                    : _model->enterCollection(typed)
                in:id];
    }
}

- (void)show:(const OrganizerPage::Entry &)entry in:(const std::string &)id {
    [self fieldOf:id].stringValue = jl::ns(entry.text);
    const size_t row = [self rowOf:id == page::kLinkPathsFolder ? page::kLinkPathsStatus : id];
    if (entry.refusal) [self refuse:jl::ns(*entry.refusal) hint:_views[row].help];
    else [self restoreHintOf:row];
}

- (void)pressed:(NSButton *)button {
    const std::string id = jl::str(button.identifier);
    if (id == page::kCheckNow) {
        // For PlaylistOrganizerController
        [[NSNotificationCenter defaultCenter] postNotificationName:@"PlorgCheckCorruptedPlaylists" object:nil];
    } else if (id == page::kTraktorChoose) {
        [self traktorChooseCollection:button];
    } else if (id == page::kTraktorFolders) {
        [self traktorEditFolders:button];
    } else if (id == page::kMirrorChoose) {
        [self mirrorChooseSubfolder:button];
    } else if (id == page::kMirrorRescan) {
        [[PlorgMirrorStatusService shared] rescanNow];
        [self updateMirrorStatus];
    }
}

- (void)resetToDefaults:(id)sender {
    _model->reset();
}

// Ends a field's edit so the typed text commits through the field's own
// action (sendsActionOnEndEditing). Only while a field editor is active, so
// keyboard focus on a checkbox or button stays where it is.
- (void)commitPendingEdit {
    NSWindow *window = self.view.window;
    if ([window.firstResponder isKindOfClass:[NSText class]]) [window makeFirstResponder:nil];
}

// Red hint, announced to VoiceOver, page re-framed for its height.
- (void)refuse:(NSString *)text hint:(NSTextField *)hint {
    NSBeep();
    hint.stringValue = text;
    hint.textColor = [NSColor systemRedColor];
    id element = self.view.window ?: NSApp;
    NSAccessibilityPostNotificationWithUserInfo(element, NSAccessibilityAnnouncementRequestedNotification, @{
        NSAccessibilityAnnouncementKey: text,
        NSAccessibilityPriorityKey: @(NSAccessibilityPriorityHigh),
    });
    [self relayout];
}

- (void)restoreHintOf:(size_t)row {
    NSTextField *hint = _views[row].help;
    NSString *text = jl::ns(_rows[row].row.help);
    if ([hint.stringValue isEqualToString:text]) return;
    hint.stringValue = text;
    styleHint(hint);
    [self relayout];
}

#pragma mark - Mirror SSD

- (NSPopUpButton *)mirrorVolumePopup {
    return (NSPopUpButton *)_views[[self rowOf:page::kMirrorDisk]].control;
}

- (void)rebuildMirrorVolumePopup {
    _disks = _model->disks();
    NSPopUpButton *popup = self.mirrorVolumePopup;
    [popup.menu removeAllItems];
    for (const auto &choice : _disks.choices) {
        [popup.menu addItem:[[NSMenuItem alloc] initWithTitle:jl::ns(choice.first) action:nil keyEquivalent:@""]];
    }
    [popup selectItemAtIndex:(NSInteger)_disks.selected];
    [self buttonOf:page::kMirrorChoose].enabled = _disks.connected;
}

- (MirrorVolume)selectedDisk {
    const NSInteger index = self.mirrorVolumePopup.indexOfSelectedItem;
    return index >= 0 && index < (NSInteger)_disks.choices.size() ? _disks.choices[(size_t)index].second : MirrorVolume{};
}

- (void)updateMirrorStatus {
    if (!_model->ticked(page::kMirrorEnabled)) return;  // hidden: skip counting every playlist track
    const size_t row = [self rowOf:page::kMirrorStatus];
    [self fieldOf:page::kMirrorStatus].stringValue = [PlorgMirrorStatusService shared].statusText;
    NSString *count = [NSNumberFormatter localizedStringFromNumber:@(playlistTracksUnderShare()) numberStyle:NSNumberFormatterDecimalStyle];
    _rows[row].row.help = mirrorCountText(jl::str(count));
    _views[row].help.stringValue = jl::ns(_rows[row].row.help);
    [self relayout];  // the status line can wrap to more lines
}

- (void)mirrorStatusChanged:(NSNotification *)note {
    [self updateLinkPathsStatus];                       // mounts and unmounts arrive here too
    if (!_model->ticked(page::kMirrorEnabled)) return;  // rebuilt when ticked
    // Connects and disconnects arrive here too: the popup lists mounted disks.
    if (!self.mirrorVolumePopup.menu.highlightedItem) [self rebuildMirrorVolumePopup];
    [self updateMirrorStatus];
}

- (void)mirrorVolumeChanged:(id)sender {
    if (!_model->chooseDisk([self selectedDisk])) return;
    [self rebuildMirrorVolumePopup];
    // A Choose... refusal named the previous SSD.
    [self restoreHintOf:[self rowOf:page::kMirrorSubfolder]];
}

- (void)mirrorChooseSubfolder:(id)sender {
    // A typed folder commits first, so it cannot overwrite the choice later.
    [self commitPendingEdit];
    const auto question = _model->askSubfolder([self selectedDisk]);
    if (!question) {
        NSBeep();
        return;
    }
    NSOpenPanel *panel = [NSOpenPanel openPanel];
    panel.canChooseFiles = NO;
    panel.canChooseDirectories = YES;
    panel.canCreateDirectories = NO;
    panel.allowsMultipleSelection = NO;
    panel.prompt = @(page::kChoose);
    panel.message = jl::ns(question->message);
    panel.directoryURL = [NSURL fileURLWithPath:jl::ns(question->start) isDirectory:YES];

    __weak OrganizerPreferencesController *weakSelf = self;
    const MirrorVolume disk = question->disk;
    void (^completion)(NSModalResponse) = ^(NSModalResponse response) {
        if (response != NSModalResponseOK || !panel.URL) return;
        [weakSelf applyChosenSubfolder:panel.URL on:disk];
    };
    if (self.view.window) {
        [panel beginSheetModalForWindow:self.view.window completionHandler:completion];
    } else {
        completion([panel runModal]);
    }
}

- (void)applyChosenSubfolder:(NSURL *)url on:(const MirrorVolume &)disk {
    [self commitPendingEdit];
    // Resolved, so a link on the SSD that points elsewhere is refused and the
    // stored folder is the real one the scan opens.
    [self show:_model->takeSubfolder(disk, jl::str(url.URLByResolvingSymlinksInPath.path)) in:page::kMirrorSubfolder];
}

#pragma mark - Adding files

// The card from the stored settings. The folder field keeps a half-typed value while it is being edited.
- (void)loadLinkPaths {
    [self buttonOf:page::kLinkPathsEnabled].state = stateFor(jl_link_paths::isEnabled(PlorgLinkPathsPrefix));
    [self buttonOf:page::kLinkPathsSync].state = stateFor(jl_link_paths::ownSync(PlorgLinkPathsPrefix));
    NSTextField *folder = [self fieldOf:page::kLinkPathsFolder];
    if (folder.currentEditor == nil) folder.stringValue = jl::ns(jl_link_paths::sharedFolder());
    [self updateLinkPathsStatus];
}

- (void)updateLinkPathsStatus {
    [self showStatus:jl_link_paths::statusText(jl_link_paths::linkTarget(jl_link_paths::sharedFolder())) in:page::kLinkPathsStatus];
}

- (void)showStatus:(NSString *)status in:(const std::string &)id {
    NSTextField *label = [self fieldOf:id];
    if ([status isEqualToString:label.stringValue]) return;
    label.stringValue = status;
    if (!label.hidden) [self relayout];  // it can wrap to more lines
}

- (void)linkPathsChanged:(NSNotification *)note {
    [self loadLinkPaths];
}

- (void)linkPathsFolderEntered:(const std::string &)typed {
    const OrganizerPage::Entry entry = _model->enterLinkFolder(typed, jl_link_paths::sharedFolder());
    [self show:entry in:page::kLinkPathsFolder];
    if (entry.stored) jl_link_paths::setFolder(entry.text);  // posts the notification, which updates the status
}

#pragma mark - Traktor

- (void)traktorSettingsChanged {
    PlorgLinkService *service = [PlorgLinkService shared];
    [service settingsChanged];
    if (_model->ticked(page::kTraktorEnabled)) [service refreshStatus];
    [self relayout];
}

- (void)linksChanged:(NSNotification *)note {
    [self showStatus:[PlorgLinkService shared].statusText in:page::kTraktorStatus];
}

- (void)traktorChooseCollection:(id)sender {
    // A typed path commits first, so it cannot overwrite the choice later.
    [self commitPendingEdit];
    NSWindow *window = self.view.window;
    if (!window) return;
    NSOpenPanel *panel = [NSOpenPanel openPanel];
    if (UTType *nml = [UTType typeWithFilenameExtension:@"nml"]) panel.allowedContentTypes = @[nml];
    panel.prompt = @(page::kChoose);
    panel.message = @(page::kChooseCollection);
    NSString *current = jl::ns(_model->text(page::kTraktorCollection)).stringByExpandingTildeInPath;
    if (current.length > 0) {
        panel.directoryURL = [NSURL fileURLWithPath:current.stringByDeletingLastPathComponent isDirectory:YES];
    }
    __weak OrganizerPreferencesController *weakSelf = self;
    [panel beginSheetModalForWindow:window completionHandler:^(NSModalResponse response) {
        if (response != NSModalResponseOK || !panel.URL) return;
        OrganizerPreferencesController *me = weakSelf;
        if (me) [me show:me->_model->enterCollection(jl::str(panel.URL.path.stringByAbbreviatingWithTildeInPath)) in:page::kTraktorCollection];
    }];
}

- (void)traktorEditFolders:(id)sender {
    [self commitPendingEdit];
    if (self.view.window) [PlorgLinkFoldersController presentIn:self.view.window];
}

- (void)showComponentInfo:(NSButton *)sender {
    JLShowComponentInfo(sender, JLComponentInfoRows());
}

@end
