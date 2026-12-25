//
//  JLFileInfoController.mm
//  foo_simplaylist_mac
//

#import "JLFileInfoController.h"

#import "JLFileInfoView.h"
#import "../Core/SimPlaylistNotifications.h"
#import "../../../../shared/UIStyles.h"
#include "../fb2k_sdk.h"
#include "../Core/ConfigHelper.h"
#include "simplaylist/FileInfoPanel.h"
#include "simplaylist/FileInfoText.h"
#include "../Core/CoreNames.h"
#include "simplaylist/PanelHostParams.h"
#include "../Core/VolumeLocality.h"
#include "../Integration/DragNativePath.h"
#include "../Core/ShutdownGate.h"
#include "../Integration/HostServices.h"
#include "../Integration/SDKGuard.h"
#include "simplaylist/fb2k/FileInfoTracks.h"
#include "Bridge.h"

#include <optional>
#include <string>

namespace fi = simplaylist::fileinfo;

namespace {

void putOnPasteboard(NSString *text) {
    if (text.length == 0) return;
    NSPasteboard *pasteboard = [NSPasteboard generalPasteboard];
    [pasteboard clearContents];
    [pasteboard setString:text forType:NSPasteboardTypeString];
}

#if SIMPLAYLIST_PROBE
const char *sourceName(fi::ShownSource source) {
    switch (source) {
        case fi::ShownSource::Selection:
            return "selection";
        case fi::ShownSource::Playing:
            return "playing";
        case fi::ShownSource::None:
            return "none";
    }
    return "none";
}
#endif

struct Screen final : fi::FileInfoScreen {
    __weak JLFileInfoController *controller = nil;

    bool showing() override { return controller.viewLoaded && controller.infoView.isShowing; }
    void show(const fi::FileInfoView &view) override { [controller.infoView showInfo:view]; }
    void setCaption(const std::string &caption) override { [controller.infoView setCaption:jl::ns(caption)]; }
};

fi::DateFormatter dateFormatter() {
    NSDateFormatter *formatter = [[NSDateFormatter alloc] init];
    formatter.dateStyle = NSDateFormatterMediumStyle;
    formatter.timeStyle = NSDateFormatterMediumStyle;
    return [formatter](int64_t seconds) {
        return jl::str([formatter stringFromDate:[NSDate dateWithTimeIntervalSince1970:(NSTimeInterval)seconds]]);
    };
}

}  // namespace

@implementation JLFileInfoController {
    simplaylist::PanelHostParams _host;
    Screen _screen;
    std::optional<simplaylist::HostFileInfoTracks> _tracks;  // from loadView, as _panel; let go of after it
    std::optional<fi::FileInfoPanel> _panel;
}

- (instancetype)initWithParameters:(NSDictionary *)params {
    self = [super initWithNibName:nil bundle:nil];
    if (self) {
        _host = simplaylist::parsePanelHostParams(jl::hostParameters(params));
        _screen.controller = self;
    }
    return self;
}

- (void)dealloc {
    if (_tracks) _tracks->stop();
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [NSWorkspace.sharedWorkspace.notificationCenter removeObserver:self];
}

- (JLFileInfoView *)infoView {
    return (JLFileInfoView *)self.view;
}

- (void)loadView {
    JLFileInfoView *view = [[JLFileInfoView alloc] initWithFrame:NSMakeRect(0, 0, 320, 360)];
    view.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    view.showsTopRow = simplaylist::showsHeader(_host);
    self.view = view;
    [self applyLook];

    __weak JLFileInfoController *weakSelf = self;
    view.onCopyAll = ^{
        [weakSelf copyAll];
    };
    view.onCopyPath = ^{
        [weakSelf copyPath];
    };
    view.onShowInFinder = ^{
        [weakSelf showInFinder];
    };
    view.onVisibilityChanged = ^{
        if (JLFileInfoController *strongSelf = weakSelf; strongSelf && strongSelf->_panel) strongSelf->_panel->shown();
    };

    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(settingsChanged:)
                                                 name:SimPlaylistSettingsChangedNotification
                                               object:nil];
    [NSWorkspace.sharedWorkspace.notificationCenter addObserver:self
                                                        selector:@selector(settingsChanged:)
                                                            name:NSWorkspaceAccessibilityDisplayOptionsDidChangeNotification
                                                          object:nil];

    // The callbacks exist from here, while this panel does (B.5): none while no File Info panel exists.
    _tracks.emplace([] { return simplaylist::hostIsShuttingDown(); });
    _panel.emplace(*_tracks, _screen, simplaylist::hostExecutor(), dateFormatter());
    _tracks->start(*_panel);
}

- (void)settingsChanged:(NSNotification *)notification {
    if ([self isViewLoaded] && [self applyLook] && _panel) _panel->lookChanged();
}

// The backdrop and the font size from the settings; YES when the size changed, so the text renders again.
- (BOOL)applyLook {
    JLFileInfoView *view = self.infoView;
    __block BOOL sizeChanged = NO;
    simplaylist::runGuarded("File Info look", ^{
        const bool glass = simplaylist_config::getConfigBool(simplaylist_config::kGlassBackground,
                                                             simplaylist_config::kDefaultGlassBackground);
        const simplaylist::PanelBackground background =
            simplaylist::panelBackground(glass, self->_host, fb2k_ui::shouldReduceTransparency());
        view.fill = background.fill;
        view.ownBlur = background.ownBlur;
        const auto size = static_cast<NSInteger>(fi::sizeVariantOf(
            simplaylist_config::getConfigInt(simplaylist_config::kDisplaySize, simplaylist_config::kDefaultDisplaySize)));
        if (size != view.sizeVariant) {
            view.sizeVariant = size;
            sizeChanged = YES;
        }
    });
    return sizeChanged;
}

// --- Actions ---

- (void)copyAll {
    putOnPasteboard(jl::ns(_panel->copyAllText()));
}

- (void)copyPath {
    putOnPasteboard(jl::ns(_panel->view().copyPath));
}

- (void)showInFinder {
    const std::string &shownPath = _panel->view().finderPath;
    if (shownPath.empty()) return;
    NSString *path = jl::ns(shownPath);
    // A mac-volume path's text can be out of date: ask the resolver at the click, as a drag's read does (a user's action,
    // at most its 1 s on a volume that doesn't answer). With no answer the text stands.
    const metadb_handle_ptr track = _tracks->shownTrack();
    if (track.is_valid() && simplaylist::isMacVolumePath(track->get_path())) {
        NSString *resolved = simplaylist::dragPathAtRead(@(track->get_path()));
        if (resolved.length > 0) path = resolved;
    }
    [[NSWorkspace sharedWorkspace] activateFileViewerSelectingURLs:@[[NSURL fileURLWithPath:path]]];
}

#if SIMPLAYLIST_PROBE
- (NSDictionary *)probeState {
    const fi::FileInfoPanel::State state = _panel ? _panel->state() : fi::FileInfoPanel::State();
    const fi::FileInfoView view = _panel ? _panel->view() : fi::FileInfoView();
    return @{
        @"source" : @(sourceName(state.track.source)),
        @"index" : @(state.track.index),
        @"count" : @(state.selected),
        @"meta" : @(fi::sectionRowCount(view, fi::kMetadataTitle)),
        @"info" : @(fi::sectionRowCount(view, fi::kTechnicalTitle)),
        @"loc" : @(fi::sectionRowCount(view, fi::kLocationTitle)),
        @"meta_fields" : @(state.metas),
        @"info_fields" : @(state.infos),
        @"loaded" : @(state.infoLoaded ? 1 : 0),
        @"path_ok" : @(view.finderPath.empty() ? 0 : 1),
        @"caption" : jl::ns(view.caption),
        @"events" : @(state.events),
        @"passes" : @(state.passes),
        @"renders" : @(state.renders),
        @"queued" : @(state.queued ? 1 : 0),
        @"dirty" : @(state.waitsForShow ? 1 : 0),
        @"attached" : @(_tracks && _tracks->attached() ? 1 : 0),
        @"showing" : @([self isViewLoaded] && self.infoView.isShowing ? 1 : 0),
    };
}

- (const void *)probeShownTrack {
    return _tracks ? _tracks->shownTrack().get_ptr() : nullptr;
}
#endif

@end
