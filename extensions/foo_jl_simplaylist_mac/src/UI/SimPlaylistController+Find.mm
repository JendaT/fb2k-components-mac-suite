//
//  SimPlaylistController+Find.mm
//  foo_simplaylist_mac
//
//  See SimPlaylistController+Find.h.
//

#import "SimPlaylistController+Find.h"

#import "SimPlaylistController+Private.h"
#import "SimPlaylistFindBar.h"
#import "SimPlaylistView.h"
#include "../fb2k_sdk.h"
#include "simplaylist/PlaylistViewportSession.h"
#include "../Integration/PlaylistFindIndex.h"
#include "../Integration/SdkPlaylistHost.h"

#include <memory>
#include <string>

namespace {

// An edit's rebuild waits this long after the last one: a run of edits builds once.
constexpr int64_t kRebuildDelayMs = 250;

NSString *stringOf(const std::string &text) {
    return [NSString stringWithUTF8String:text.c_str()] ?: @"";
}

}  // namespace

// SimPlaylistController.mm's: the panel's stack laid out again, the bar's height left at the top.
@interface SimPlaylistController (FindLayout)
- (void)layoutHeaderAndScrollView;
@end

@implementation SimPlaylistController (Find)

- (BOOL)findIsOpen {
    return _findBar != nil;
}

- (CGFloat)findBarHeight {
    return _findBar ? [SimPlaylistFindBar preferredHeight] : 0;
}

- (void)findPlaceBar {
    if (!_findBar) return;
    const NSSize size = self.view.bounds.size;
    const CGFloat height = [SimPlaylistFindBar preferredHeight];
    _findBar.frame = NSMakeRect(0, size.height - height, size.width, height);
}

- (void)findOpen {
    if (!_findBar) {
        SimPlaylistFindBar *bar = [[SimPlaylistFindBar alloc] initWithFrame:NSZeroRect];
        bar.autoresizingMask = NSViewWidthSizable | NSViewMinYMargin;
        bar.text = _findText ?: @"";
        bar.glassBackground = _playlistView.glassBackground;
        __weak SimPlaylistController *weakSelf = self;
        bar.onTextChanged = ^(NSString *text) {
            [weakSelf findTextChanged:text];
        };
        bar.onStep = ^(BOOL backward) {
            [weakSelf findStepBackward:backward];
        };
        bar.onEscape = ^{
            [weakSelf findCloseSelectingCurrent:YES];
        };
        bar.onDone = ^{
            [weakSelf findCloseSelectingCurrent:NO];
        };
        _findBar = bar;
        [self.view addSubview:bar];
        [self layoutHeaderAndScrollView];
        _find.reset();
        _find.setText(bar.text.UTF8String ?: "");
        _findRevealOnReady = YES;
        [self findBuildIndex];
        [self findShowMatches];
    }
    [_findBar focusSelectingAll];
}

- (BOOL)findStepBackward:(BOOL)backward {
    if (!_findBar) return NO;
    simplaylist::find::FindModel &model = _find.model();
    const bool moved = backward ? model.previous() : model.next();
    if (!moved) {
        NSBeep();
        return YES;
    }
    [self findShowMatches];
    [_playlistView revealPlaylistIndex:model.current()];
    return YES;
}

- (void)findCloseSelectingCurrent:(BOOL)select {
    if (!_findBar) return;
    const long current = _find.model().current();
    if (_findCancel) _findCancel->store(true);
    _findCancel.reset();
    _findGeneration++;
    _findRebuildSerial++;
    _findText = [_findBar.text copy];
    // The field's editor goes with the bar: the view takes the focus first, so the window never holds a responder that
    // has left it.
    NSWindow *window = self.view.window;
    if (window) [window makeFirstResponder:_playlistView];
    [_findBar removeFromSuperview];
    _findBar = nil;
    _find.reset();
    _findBuiltFor.reset();
    [_playlistView setFindMatches:nil current:-1];
    [self layoutHeaderAndScrollView];
    if (select && current >= 0 && current < _playlistView.itemCount) {
        [_playlistView selectAndFocusPlaylistIndex:(NSInteger)current];
    }
}

- (void)findNoteChanges:(const simplaylist::PlaylistChanges &)changes {
    if (!_findBar) return;
    const std::optional<simplaylist::PlaylistRef> &current = _session->current();
    bool ours = changes.trackChanges > 0;
    for (const simplaylist::PlaylistDelta &delta : changes.deltas) {
        if (current && delta.ref == *current) ours = true;
    }
    if (!ours) return;
    const uint64_t serial = ++_findRebuildSerial;
    __weak SimPlaylistController *weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, kRebuildDelayMs * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        SimPlaylistController *strongSelf = weakSelf;
        if (!strongSelf || !strongSelf->_findBar || strongSelf->_findRebuildSerial != serial) return;
        [strongSelf findBuildIndex];
    });
}

- (void)findNoteShowing {
    if (!_findBar) return;
    _findRebuildSerial++;
    // Another playlist: its matches start from its first, and the last one's marks go now. The same one opened again (a
    // rebuild): as an edit, the current kept.
    if (_session->current() != _findBuiltFor) {
        _find.reset();
        _find.setText(_findBar.text.UTF8String ?: "");
        _findRevealOnReady = YES;
        [self findShowMatches];
    }
    [self findBuildIndex];
}

#pragma mark - Private

// The text changed: searched now if the index is in, and the current match brought into view.
- (void)findTextChanged:(NSString *)text {
    _find.setText(text.UTF8String ?: "");
    [self findShowMatches];
    const long current = _find.model().current();
    if (current >= 0) [_playlistView revealPlaylistIndex:current];
}

// The index of the playlist on screen, built off main; a build in flight is cancelled. With none on screen, or gone, an
// empty index: no matches.
- (void)findBuildIndex {
    if (_findCancel) _findCancel->store(true);
    auto cancel = std::make_shared<std::atomic<bool>>(false);
    _findCancel = cancel;
    const uint64_t generation = ++_findGeneration;
    const std::optional<simplaylist::PlaylistRef> &current = _session->current();
    _findBuiltFor = current;
    const t_size playlist = current ? _host->indexOf(*current) : SIZE_MAX;
    __weak SimPlaylistController *weakSelf = self;
    simplaylist::find::buildPlaylistFindIndex(playlist, cancel, ^(std::shared_ptr<const TextIndex> index) {
        [weakSelf findIndexReady:index generation:generation];
    });
}

- (void)findIndexReady:(std::shared_ptr<const TextIndex>)index generation:(uint64_t)generation {
    if (!_findBar || generation != _findGeneration) return;
    _findCancel.reset();
    _find.setIndex(std::move(index));
    [self findShowMatches];
    if (_findRevealOnReady) {
        _findRevealOnReady = NO;
        const long current = _find.model().current();
        if (current >= 0) [_playlistView revealPlaylistIndex:current];
    }
}

// The matches to the view, and the bar's status and buttons.
- (void)findShowMatches {
    const simplaylist::find::FindModel &model = _find.model();
    NSMutableIndexSet *matches = nil;
    if (model.count() > 0) {
        matches = [NSMutableIndexSet indexSet];
        for (uint32_t index : model.matches()) [matches addIndex:index];
    }
    [_playlistView setFindMatches:matches current:model.current()];
    _findBar.status = stringOf(_find.statusText());
    _findBar.canStep = model.count() > 0;
}

@end

#if SIMPLAYLIST_PROBE
@implementation SimPlaylistController (FindProbe)

- (SimPlaylistFindBar *)probeFindBar {
    return _findBar;
}

- (BOOL)probeFindReady {
    return _find.ready();
}

- (NSInteger)probeFindCount {
    return (NSInteger)_find.model().count();
}

- (NSInteger)probeFindPosition {
    return (NSInteger)_find.model().position();
}

- (NSInteger)probeFindCurrent {
    return _find.model().current();
}

@end
#endif
