//
//  PlaylistCommands.mm
//  foo_simplaylist_mac
//
//  See PlaylistCommands.h.
//

#import "PlaylistCommands.h"

#import "Bridge.h"
#import "ImportURLString.h"
#include "CoreNames.h"

#include <string>
#include <utility>

using simplaylist::ColumnSortEnd;
using simplaylist::DragCapture;
using simplaylist::FocusEchoAction;
using simplaylist::PanelCommands;
using simplaylist::PlaylistRef;
using simplaylist::SortMenuState;

static_assert((NSInteger)SortMenuState::Hidden == PlaylistSortMenuHidden &&
              (NSInteger)SortMenuState::Disabled == PlaylistSortMenuDisabled &&
              (NSInteger)SortMenuState::Enabled == PlaylistSortMenuEnabled, "one numbering");
static_assert((NSInteger)ColumnSortEnd::Sorted == ColumnSortResultSorted &&
              (NSInteger)ColumnSortEnd::AlreadyInOrder == ColumnSortResultAlreadyInOrder &&
              (NSInteger)ColumnSortEnd::Refused == ColumnSortResultRefused &&
              (NSInteger)ColumnSortEnd::NoPattern == ColumnSortResultNoPattern &&
              (NSInteger)ColumnSortEnd::Dropped == ColumnSortResultDropped &&
              (NSInteger)ColumnSortEnd::Cancelled == ColumnSortResultCancelled &&
              (NSInteger)ColumnSortEnd::Gone == ColumnSortResultGone, "one numbering");

@implementation SimPlaylistDragCapture {
    DragCapture _capture;
}

- (instancetype)initWithCapture:(DragCapture)capture {
    self = [super init];
    if (self) _capture = std::move(capture);
    return self;
}

- (const DragCapture &)capture {
    return _capture;
}

@end

// A pressed track as an object the view can hold and compare.
@interface PlaylistPressedTrack : NSObject {
@public
    std::shared_ptr<const simplaylist::PressedPlaylistTrack> track;
}
@end

@implementation PlaylistPressedTrack
- (BOOL)isEqual:(id)other {
    if (other == self) return YES;
    if (![other isKindOfClass:[PlaylistPressedTrack class]]) return NO;
    return track->same(*((PlaylistPressedTrack *)other)->track);
}
- (NSUInteger)hash {
    return track->hash();
}
@end

@implementation PlaylistCommands {
    std::shared_ptr<PanelCommands> _commands;
}

- (instancetype)initWithHost:(std::shared_ptr<simplaylist::PlaylistEditHost>)host
                    playlist:(std::optional<PlaylistRef> (^)(void))playlist
                         hop:(void (^)(dispatch_block_t))hop
                         log:(void (^)(NSString *))log {
    return [self initWithHost:std::move(host) playlist:playlist target:nil hop:hop log:log];
}

- (instancetype)initWithHost:(std::shared_ptr<simplaylist::PlaylistEditHost>)host
                    playlist:(std::optional<PlaylistRef> (^)(void))playlist
                      target:(std::optional<PlaylistRef> (^)(void))target
                         hop:(void (^)(dispatch_block_t))hop
                         log:(void (^)(NSString *))log {
    self = [super init];
    if (self) {
        PanelCommands::Setup setup;
        setup.host = std::move(host);
        setup.playlist = [playlist] { return playlist(); };
        if (target) setup.target = [target] { return target(); };
        setup.hop = [hop](jl::Task task) {
            dispatch_block_t block = ^{
                task();
            };
            if (hop) {
                hop(block);
            } else {
                dispatch_async(dispatch_get_main_queue(), block);
            }
        };
        if (log) setup.log = [log](const std::string &line) { log(jl::ns(line)); };
        _commands = std::make_shared<PanelCommands>(std::move(setup));
    }
    return self;
}

- (std::optional<PlaylistRef>)gatedPlaylist {
    return _commands->gatedPlaylist();
}

- (void)pushSelection:(NSIndexSet *)indices focusAfterHop:(NSInteger (^)(void))focus {
    _commands->pushSelection(jl::indexSet(indices), [focus] { return focus(); });
}

- (FocusEchoAction)focusEchoFor:(NSInteger)to inPlaylist:(const std::optional<PlaylistRef> &)ref {
    return _commands->focusEchoIn(ref, to);
}

- (FocusEchoAction)focusEchoFor:(NSInteger)to {
    return _commands->focusEcho(to);
}

+ (void)forgetPushedFocusIn:(const std::optional<PlaylistRef> &)ref {
    PanelCommands::forgetPushedFocusIn(ref);
}

+ (void)forgetPushedFocus {
    PanelCommands::forgetPushedFocus();
}

- (id)pressedTrackAt:(NSInteger)playlistIndex {
    auto track = _commands->pressedTrackAt(playlistIndex);
    if (!track) return nil;
    PlaylistPressedTrack *pressed = [[PlaylistPressedTrack alloc] init];
    pressed->track = std::move(track);
    return pressed;
}

- (NSMutableIndexSet *)hostSelection {
    const std::optional<jl::IndexSet> selection = _commands->hostSelection();
    return selection ? [jl::ns(*selection) mutableCopy] : nil;
}

- (NSInteger)hostFocus {
    return _commands->hostFocus();
}

- (void)undoPanelPlaylist {
    _commands->undoPanelPlaylist();
}

- (void)redoPanelPlaylist {
    _commands->redoPanelPlaylist();
}

- (void)activateIndex:(NSInteger)playlistIndex preserveQueue:(BOOL)preserveQueue {
    _commands->activate(playlistIndex, preserveQueue);
}

- (void)playPauseWithFocus:(NSInteger)focus selection:(NSIndexSet *)selection preserveQueue:(BOOL)preserveQueue {
    _commands->playPause(focus, jl::indexSet(selection), preserveQueue);
}

- (void)queueIndices:(NSIndexSet *)indices {
    _commands->queue(jl::indexSet(indices));
}

- (BOOL)mayShowInBrowser {
    return _commands->mayShowInBrowser();
}

- (BOOL)showsBrowser {
    return _commands->showsBrowser();
}

- (BOOL)showIndices:(NSIndexSet *)indices {
    return _commands->show(jl::indexSet(indices));
}

- (void)removeIndices:(NSIndexSet *)indices {
    // Read each time it's asked: indices may be the view's own set, which the removal's callbacks change.
    _commands->remove([indices] { return jl::indexSet(indices); });
}

- (PlaylistSortMenu)sortMenu {
    return (PlaylistSortMenu)_commands->sortMenu();
}

- (void)sortPattern:(nullable NSString *)pattern selectionOnly:(BOOL)selectionOnly {
    // A pattern with no UTF-8 form shuffles, as none does.
    const char *utf8 = pattern.UTF8String;
    _commands->sortPattern(utf8 ? std::optional<std::string>(jl::str(pattern)) : std::nullopt, selectionOnly);
}

- (void)reverseSelectionOnly:(BOOL)selectionOnly {
    _commands->reverse(selectionOnly);
}

- (simplaylist::ColumnSortState)columnSortState {
    return _commands->columnSortState();
}

- (BOOL)columnSortRunning {
    return _commands->columnSortRunning();
}

- (void)cancelColumnSort {
    _commands->cancelColumnSort();
}

- (void)sortPanelPlaylistByPattern:(NSString *)pattern
                        descending:(BOOL)descending
                        completion:(void (^)(ColumnSortResult))completion {
    [self sortPanelPlaylistByPattern:pattern descending:descending willReorder:nil completion:completion];
}

- (void)sortPanelPlaylistByPattern:(NSString *)pattern
                        descending:(BOOL)descending
                       willReorder:(void (^)(void))willReorder
                        completion:(void (^)(ColumnSortResult))completion {
    std::function<void()> beforeReorder;
    if (willReorder) beforeReorder = [willReorder] { willReorder(); };
    std::function<void(ColumnSortEnd)> finish;
    if (completion) finish = [completion](ColumnSortEnd end) { completion((ColumnSortResult)end); };
    _commands->sortByColumn(pattern.UTF8String ?: "", descending, std::move(beforeReorder), std::move(finish));
}

- (SimPlaylistDragCapture *)captureIndices:(NSIndexSet *)indices {
    std::optional<DragCapture> capture = _commands->capture(jl::indexSet(indices));
    return capture ? [[SimPlaylistDragCapture alloc] initWithCapture:std::move(*capture)] : nil;
}

- (BOOL)dragIndicesNameActivePlaylist {
    return _commands->dragIndicesNameActivePlaylist();
}

- (void)receiveCapture:(SimPlaylistDragCapture *)box atInsertionIndex:(NSInteger)insertionIndex move:(BOOL)move {
    if (box) _commands->receive(box.capture, insertionIndex, move);
}

- (void)insertPaths:(NSArray<NSString *> *)paths atInsertionIndex:(NSInteger)insertionIndex {
    std::vector<std::string> strings;
    strings.reserve(paths.count);
    for (NSString *path in paths) {
        if (const char *utf8 = path.UTF8String) strings.emplace_back(utf8);
    }
    _commands->insertPaths(std::move(strings), insertionIndex);
}

- (void)insertLocations:(NSArray<NSString *> *)paths
               subsongs:(NSArray<NSNumber *> *)subsongs
       atInsertionIndex:(NSInteger)insertionIndex {
    if (paths.count != subsongs.count) return;
    std::vector<std::string> locations;
    std::vector<uint32_t> subsongValues;
    locations.reserve(paths.count);
    subsongValues.reserve(paths.count);
    for (NSUInteger i = 0; i < paths.count; i++) {
        const char *utf8 = paths[i].UTF8String;
        if (!utf8) continue;
        locations.emplace_back(utf8);
        subsongValues.push_back(subsongs[i].unsignedIntValue);
    }
    _commands->insertLocations(locations, subsongValues, insertionIndex);
}

- (void)importURLs:(NSArray<NSURL *> *)urls atInsertionIndex:(NSInteger)insertionIndex keepOrder:(BOOL)keepOrder {
    // Each URL crosses as its absoluteString, which the host makes a URL again (ImportURLString.h).
    std::vector<std::string> strings;
    strings.reserve(urls.count);
    for (NSURL *url in urls) {
        std::string text = simplaylist::importURLString(url);
        if (!text.empty()) strings.push_back(std::move(text));
    }
    _commands->importURLs(std::move(strings), insertionIndex, keepOrder);
}

@end
