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
#include "simplaylist/FileInfoModel.h"
#include "../Core/CoreNames.h"
#include "simplaylist/PanelHostParams.h"
#include "../Core/VolumeLocality.h"
#include "../Integration/DragNativePath.h"
#include "simplaylist/fb2k/FileInfoReader.h"
#include "../Integration/SDKGuard.h"
#include "Bridge.h"

#include <algorithm>
#include <memory>
#include <optional>
#include <string>

namespace fi = simplaylist::fileinfo;

namespace {

NSString *stringOf(const std::string &text) {
    return [[NSString alloc] initWithBytes:text.data() length:text.size() encoding:NSUTF8StringEncoding] ?: @"";
}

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

}  // namespace

@implementation JLFileInfoController {
    simplaylist::PanelHostParams _host;
    std::unique_ptr<simplaylist::FileInfoWatch> _watch;
    metadb_handle_list _selection;  // the last selection the core reported, in its order
    metadb_handle_ptr _shownTrack;  // the track the text shows, null for none
    fi::ShownTrack _shown;
    size_t _shownCount;             // the selection's size at the last pass
    fi::TrackFacts _facts;          // the shown track's, as read at the last render
    fi::FileInfoView _model;
    NSDateFormatter *_dateFormatter;
    BOOL _queued;     // a pass is on the main queue
    BOOL _dirty;      // a pass came while hidden; the next show runs one
    BOOL _dataDirty;  // the shown track's info changed, or the look did: the next pass renders whatever it finds
    BOOL _rendered;   // a pass has rendered
    uint64_t _events;
    uint64_t _passes;
    uint64_t _renders;
}

- (instancetype)initWithParameters:(NSDictionary *)params {
    self = [super initWithNibName:nil bundle:nil];
    if (self) {
        _host = simplaylist::parsePanelHostParams(jl::hostParameters(params));
        _dateFormatter = [[NSDateFormatter alloc] init];
        _dateFormatter.dateStyle = NSDateFormatterMediumStyle;
        _dateFormatter.timeStyle = NSDateFormatterMediumStyle;
    }
    return self;
}

- (void)dealloc {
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
        [weakSelf visibilityChanged];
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
    simplaylist::FileInfoEvents events;
    events.selection = [weakSelf](metadb_handle_list_cref selection) { [weakSelf selectionChanged:selection]; };
    events.focus = [weakSelf]() { [weakSelf focusChanged]; };
    events.playback = [weakSelf]() { [weakSelf playbackChanged]; };
    events.changed = [weakSelf](metadb_handle_list_cref tracks) { [weakSelf tracksChanged:tracks]; };
    _watch = std::make_unique<simplaylist::FileInfoWatch>(std::move(events));
    if (_watch->attached()) {
        simplaylist::runGuarded("File Info selection seed", ^{
            simplaylist::readSelection(self->_selection);
        });
        [self queuePass];
    }
}

// --- Events (main) ---

- (void)selectionChanged:(metadb_handle_list_cref)selection {
    // Copied once; the pass reads it, never a second get_selection.
    _selection.remove_all();
    _selection.add_items(selection);
    [self queuePass];
}

- (void)focusChanged {
    // The focus picks among several selected only.
    if (_selection.get_count() > 1) [self queuePass];
}

- (void)playbackChanged {
    // The playing track is shown only with nothing selected.
    if (_selection.get_count() == 0) [self queuePass];
}

- (void)tracksChanged:(metadb_handle_list_cref)tracks {
    if (!_shownTrack.is_valid()) return;
    if (metadb_handle_list_helper::bsearch_by_pointer(tracks, _shownTrack) == SIZE_MAX) return;
    _dataDirty = YES;
    [self queuePass];
}

- (void)settingsChanged:(NSNotification *)notification {
    if (![self isViewLoaded]) return;
    if ([self applyLook]) {
        _dataDirty = YES;
        [self queuePass];
    }
}

- (void)visibilityChanged {
    if (_dirty && self.infoView.isShowing) [self queuePass];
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
        const NSInteger size = (NSInteger)std::clamp<int64_t>(
            simplaylist_config::getConfigInt(simplaylist_config::kDisplaySize, simplaylist_config::kDefaultDisplaySize), 0, 2);
        if (size != view.sizeVariant) {
            view.sizeVariant = size;
            sizeChanged = YES;
        }
    });
    return sizeChanged;
}

// --- The pass: one per main-queue turn, whatever came before it ---

- (void)queuePass {
    _events++;
    if (_queued) return;
    _queued = YES;
    __weak JLFileInfoController *weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        [weakSelf runPass];
    });
}

- (void)runPass {
    _queued = NO;
    // After on_quit nothing reads the host.
    if (!_watch || !_watch->attached() || simplaylist::hostIsShuttingDown()) return;
    if (![self isViewLoaded] || !self.infoView.isShowing) {
        _dirty = YES;
        return;
    }
    _dirty = NO;
    _passes++;
    simplaylist::runGuarded("File Info pass", ^{
        [self passNow];
    });
}

- (void)passNow {
    const size_t count = _selection.get_count();
    std::optional<size_t> focusIndex;
    if (count > 1) {
        metadb_handle_ptr focus;
        if (playlist_manager::get()->activeplaylist_get_focus_item_handle(focus)) {
            for (size_t i = 0; i < count; i++) {
                if (_selection[i] == focus) {
                    focusIndex = i;
                    break;
                }
            }
        }
    }
    metadb_handle_ptr playing;
    const bool hasPlaying = count == 0 && playback_control::get()->get_now_playing(playing);
    const fi::ShownTrack shown = fi::pickShownTrack(count, focusIndex, hasPlaying);
    metadb_handle_ptr track;
    if (shown.source == fi::ShownSource::Selection) track = _selection[shown.index];
    if (shown.source == fi::ShownSource::Playing) track = playing;

    if (_rendered && !_dataDirty && track == _shownTrack && shown.source == _shown.source) {
        // The same track, its info as it was: only its place in the selection can differ.
        _shown = shown;
        _shownCount = count;
        _model.caption = fi::captionFor(shown, count);
        [self.infoView setCaption:stringOf(_model.caption)];
        return;
    }
    _dataDirty = NO;
    _rendered = YES;
    _shown = shown;
    _shownCount = count;
    _shownTrack = track;
    _facts = track.is_valid() ? simplaylist::readTrackFacts(track) : fi::TrackFacts();
    NSDateFormatter *formatter = _dateFormatter;
    const fi::DateFormatter formatDate = [formatter](int64_t seconds) {
        NSString *text = [formatter stringFromDate:[NSDate dateWithTimeIntervalSince1970:(NSTimeInterval)seconds]];
        return std::string(text.UTF8String ?: "");
    };
    _model = fi::buildView(shown, count, track.is_valid() ? &_facts : nullptr, formatDate);
    [self.infoView showInfo:_model];
    _renders++;
}

// --- Actions ---

- (void)copyAll {
    putOnPasteboard(stringOf(fi::copyText(_model)));
}

- (void)copyPath {
    putOnPasteboard(stringOf(_model.copyPath));
}

- (void)showInFinder {
    if (_model.finderPath.empty()) return;
    NSString *path = stringOf(_model.finderPath);
    // A mac-volume path's text can be out of date: ask the resolver at the click, as a drag's read does (a user's action,
    // at most its 1 s on a volume that doesn't answer). With no answer the text stands.
    if (_shownTrack.is_valid() && simplaylist::isMacVolumePath(_shownTrack->get_path())) {
        NSString *resolved = simplaylist::dragPathAtRead(@(_shownTrack->get_path()));
        if (resolved.length > 0) path = resolved;
    }
    [[NSWorkspace sharedWorkspace] activateFileViewerSelectingURLs:@[[NSURL fileURLWithPath:path]]];
}

#if SIMPLAYLIST_PROBE
- (NSDictionary *)probeState {
    return @{
        @"source" : @(sourceName(_shown.source)),
        @"index" : @(_shown.index),
        @"count" : @(_shownCount),
        @"meta" : @(fi::sectionRowCount(_model, fi::kMetadataTitle)),
        @"info" : @(fi::sectionRowCount(_model, fi::kTechnicalTitle)),
        @"loc" : @(fi::sectionRowCount(_model, fi::kLocationTitle)),
        @"meta_fields" : @(_facts.metas.size()),
        @"info_fields" : @(_facts.infos.size()),
        @"loaded" : @(_facts.infoLoaded ? 1 : 0),
        @"path_ok" : @(_model.finderPath.empty() ? 0 : 1),
        @"caption" : stringOf(_model.caption),
        @"events" : @(_events),
        @"passes" : @(_passes),
        @"renders" : @(_renders),
        @"queued" : @(_queued ? 1 : 0),
        @"dirty" : @(_dirty ? 1 : 0),
        @"attached" : @(_watch && _watch->attached() ? 1 : 0),
        @"showing" : @([self isViewLoaded] && self.infoView.isShowing ? 1 : 0),
    };
}

- (const void *)probeShownTrack {
    return _shownTrack.get_ptr();
}
#endif

@end
