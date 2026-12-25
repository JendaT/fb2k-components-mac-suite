//
//  SimPlaylistController+HeaderSort.mm
//  foo_simplaylist_mac
//
//  See SimPlaylistController+HeaderSort.h.
//

#import "SimPlaylistController+HeaderSort.h"
#import "SimPlaylistController+Private.h"
#import "SimPlaylistController+Styles.h"
#include "../fb2k_sdk.h"
#import "SimPlaylistColumnsController.h"
#import "SimPlaylistHeaderBar.h"
#import "SimPlaylistView.h"
#import "../Core/ColumnDefinition.h"
#import "../Core/ColumnDefinitionStore.h"
#include "../Core/OpenPathTimers.h"
#include "simplaylist/PlaylistChangeFlush.h"
#include "../Core/CoreNames.h"
#import "../Core/PlaylistCommands.h"
#include "simplaylist/PlaylistViewportSession.h"
#include "../Core/ShutdownGate.h"
#import "../Integration/PlaylistCallbacks.h"
#include "../Integration/SDKGuard.h"
#if SIMPLAYLIST_PROBE
#import "../Integration/OpenPathProbe.h"
#endif

#include <string>

using simplaylist::ColumnSortState;
using simplaylist::PlaylistRef;
using simplaylist::SortMark;

namespace {

// P9-8 (P9-D15, N15): whether a header sort's reorder, and its undo while the mark is live, are the session's own reorder,
// whose flush opens a window rather than keeping the old groups until validation. On in every build; in a probe build a
// plan's "own_window": false turns it off for the A/B, and then the flushes go as P9-7's did.
bool headerSortOwnWindow() {
#if SIMPLAYLIST_PROBE
    return spl_probe::ownWindowByPlan();
#else
    return true;
#endif
}

// The session's own reorder ends with the scope that armed it, whatever happened in it, a throw included.
struct OwnReorderScope {
    simplaylist::PlaylistViewportSession &session;
    ~OwnReorderScope() { session.clearOwnReorder(); }
};

}  // namespace

@implementation SimPlaylistController (HeaderSort)

#pragma mark - What a column sorts by

// ColumnSort.h's input for the column, with a provider column's sort script and flag read now, by its id (P9-D13).
- (std::optional<std::string>)headerSortPatternForColumn:(ColumnDefinition *)column {
    simplaylist::ColumnSortInput input;
    input.identifier = column.identifier.UTF8String ?: "";
    input.pattern = column.pattern.UTF8String ?: "";
    input.isQueuePosition = column.kind == ColumnKindQueuePosition;
    if ([column.identifier hasPrefix:ColumnIdPrefixSDK]) {
        NSString *script = nil;
        BOOL positionDependent = NO;
        if ([ColumnDefinition providerSortInfoForColumnID:column.identifier sortScript:&script positionDependent:&positionDependent]) {
            if (script) input.providerSortScript = std::string(script.UTF8String ?: "");
            input.providerPositionDependent = positionDependent;
        }
    }
    return simplaylist::columnSortPattern(input);
}

- (std::vector<simplaylist::HeaderSortItem>)headerSortItemsForColumn:(ColumnDefinition *)column {
    __block std::vector<simplaylist::HeaderSortItem> items;
    simplaylist::runGuarded("Header sort menu", ^{
        const bool sortable = [self headerSortPatternForColumn:column].has_value();
        const ColumnSortState state = [[self headerSortCommands] columnSortState];
        NSString *name = column.name ?: @"";
        NSString *key = [SimPlaylistHeaderBar sortKeyForColumn:column];
        items = simplaylist::headerSortItems(name.UTF8String ?: "", key.UTF8String ?: "", sortable, state,
                                             self->_sortMark.mark());
    });
    return items;
}

#pragma mark - The sort

- (void)headerSortColumn:(ColumnDefinition *)column descending:(NSNumber *)descending {
    simplaylist::runGuarded("Header sort", ^{
        PlaylistCommands *commands = [self headerSortCommands];
        const std::optional<std::string> pattern = [self headerSortPatternForColumn:column];
        if (!pattern || [commands columnSortState] != ColumnSortState::Enabled) {
            NSBeep();
            return;
        }
        // So Cmd+Z reaches this panel's playlist (playlistViewRequestsUndo:), whichever panel had the keys.
        NSWindow *window = self->_playlistView.window;
        if (window && window.firstResponder != self->_playlistView) [window makeFirstResponder:self->_playlistView];
        // The flush-first rule: the snapshot below is the list every panel has heard.
        SimPlaylistCallbackManager::instance().flushPendingNow();
        const std::optional<PlaylistRef> ref = [commands gatedPlaylist];
        if (!ref) return;
        NSString *key = [SimPlaylistHeaderBar sortKeyForColumn:column];
        const std::string columnKey = key.UTF8String ?: "";
        const bool down = descending ? descending.boolValue
                                     : simplaylist::nextSortDirection(self->_sortMark.mark(), columnKey) ==
                                           simplaylist::SortDirection::Descending;
        const PlaylistRef sorted = *ref;
        __weak SimPlaylistController *weakSelf = self;
        [commands sortPanelPlaylistByPattern:@(pattern->c_str())
            descending:down
            willReorder:^{
                // The reorder's flush is the panel's own (P9-8): headerSortEnded: flushes it and clears this after.
                SimPlaylistController *strongSelf = weakSelf;
                if (strongSelf && headerSortOwnWindow()) strongSelf->_session->expectOwnReorder(sorted);
            }
            completion:^(ColumnSortResult result) {
                [weakSelf headerSortEnded:result ref:sorted column:columnKey descending:down];
            }];
    });
}

- (void)headerSortEnded:(ColumnSortResult)result
                    ref:(const PlaylistRef &)ref
                 column:(const std::string &)columnKey
             descending:(bool)descending {
    simplaylist::runGuarded("Header sort", ^{
        // What the reorder armed (P9-8) goes once its flush below has run, or at once for an answer with no reorder.
        const OwnReorderScope ownReorder{*self->_session};
        switch (result) {
            case ColumnSortResultSorted:
                // The reorder reaches every panel first, this one's old mark going with it, then the new mark is set: the
                // flush that would clear it has run (P9-D14).
                SPL_BEGIN(sort_flush);
                SimPlaylistCallbackManager::instance().flushPendingNow();
                SPL_END(sort_flush, 1);
                [self setHeaderSortMark:SortMark{ref, columnKey, descending, true}];
                break;
            case ColumnSortResultAlreadyInOrder:
                SimPlaylistCallbackManager::instance().flushPendingNow();
                [self setHeaderSortMark:SortMark{ref, columnKey, descending, false}];
                break;
            case ColumnSortResultRefused:
            case ColumnSortResultNoPattern:
                NSBeep();
                break;
            case ColumnSortResultDropped:
            case ColumnSortResultCancelled:
            case ColumnSortResultGone:
                break;
        }
    });
}

- (void)headerUndoSort {
    simplaylist::runGuarded("Undo/redo", ^{
        [self undoWithHeaderSortMark];
    });
}

- (void)undoWithHeaderSortMark {
    PlaylistCommands *commands = [self headerSortCommands];
    const std::optional<SortMark> &mark = self->_sortMark.mark();
    if (!mark || !mark->madeUndoPoint || !headerSortOwnWindow()) {
        [commands undoPanelPlaylist];
        return;
    }
    // The flush-first rule: an edit the callbacks noted since the sort ends its mark first, and then this undo is no longer
    // the sort's.
    SimPlaylistCallbackManager::instance().flushPendingNow();
    if (!mark || !mark->madeUndoPoint) {
        [commands undoPanelPlaylist];
        return;
    }
    // The undo puts back the order from before the sort (N4: its undo point is the sort's), so it's the panel's own reorder
    // too (P9-8): armed for its flush, made here rather than on the callbacks' hop, then cleared. A bound panel on a
    // playlist that isn't active hears the undo as a clear and an add from the bound callback, which that flush takes,
    // armed, and any flush takes the arming. On the active playlist the host's undo brings that flush no item event, only
    // two switches whose handler comes later (D303), so the arming is still there: the list is opened again here, armed,
    // through openIfDifferent, as that handler would have opened it unarmed, and the open ends the mark (P9-8b, D305).
    // Then the switches' handlers find nothing to do.
    const OwnReorderScope ownReorder{*self->_session};
    self->_session->expectOwnReorder(mark->ref);
    [commands undoPanelPlaylist];
    SimPlaylistCallbackManager::instance().flushPendingNow();
    if (self->_session->ownReorderExpected() && !simplaylist::hostIsShuttingDown() && self->_session->openIfDifferent()) {
        [self noteOpened];
    }
}

#pragma mark - The mark

// The header bar's chevron, as the mark now is.
- (void)showHeaderSortMark {
    const std::optional<SortMark> &mark = self->_sortMark.mark();
    if (mark) {
        [self->_columnsController setSortIndicatorColumnIdentifier:@(mark->columnId.c_str()) descending:mark->descending];
    } else {
        [self->_columnsController setSortIndicatorColumnIdentifier:nil descending:NO];
    }
}

// Only while the panel still shows that playlist: a sort that ended after a switch sets nothing.
- (void)setHeaderSortMark:(const SortMark &)mark {
    if (self->_sortMark.set(mark, self->_session->current())) [self showHeaderSortMark];
}

- (void)headerSortNoteChanges:(const simplaylist::PlaylistChanges &)changes {
    if (self->_sortMark.noteFlush(changes.deltas)) [self showHeaderSortMark];
}

- (void)headerSortNoteShowing:(const std::optional<PlaylistRef> &)ref {
    if (self->_sortMark.noteShowing(ref)) [self showHeaderSortMark];
}

- (void)headerSortNoteOpened {
    if (self->_sortMark.noteOpened()) [self showHeaderSortMark];
}

- (void)headerSortNoteColumnsChanged {
    const std::optional<SortMark> &mark = self->_sortMark.mark();
    if (!mark) return;
    NSString *key = @(mark->columnId.c_str());
    for (ColumnDefinition *column in self->_columnsController.columns) {
        if ([[SimPlaylistHeaderBar sortKeyForColumn:column] isEqualToString:key]) return;
    }
    if (self->_sortMark.clear()) [self showHeaderSortMark];
}

@end

#if SIMPLAYLIST_PROBE
@implementation SimPlaylistController (OpenPathProbeHeaderSort)

- (NSInteger)probeSortColumnKind:(NSString **)outKind pattern:(NSString **)outPattern {
    NSArray<ColumnDefinition *> *columns = _columnsController.columns;
    NSInteger chosen = -1;
    for (NSString *wanted in @[@"builtin.title", @"builtin.artist"]) {
        for (NSInteger i = 0; i < (NSInteger)columns.count && chosen < 0; i++) {
            if ([columns[i].identifier isEqualToString:wanted] && [self headerSortPatternForColumn:columns[i]]) chosen = i;
        }
        if (chosen >= 0) break;
    }
    for (NSInteger i = 0; i < (NSInteger)columns.count && chosen < 0; i++) {
        if ([self headerSortPatternForColumn:columns[i]]) chosen = i;
    }
    *outKind = nil;
    *outPattern = nil;
    if (chosen < 0) return -1;
    ColumnDefinition *column = columns[(NSUInteger)chosen];
    NSString *identifier = column.identifier ?: @"";
    if ([identifier hasPrefix:ColumnIdPrefixBuiltin]) {
        *outKind = [identifier substringFromIndex:ColumnIdPrefixBuiltin.length];
    } else if ([identifier hasPrefix:ColumnIdPrefixSDK]) {
        *outKind = @"provider";
    } else {
        *outKind = @"custom";
    }
    *outPattern = @([self headerSortPatternForColumn:column]->c_str());
    return chosen;
}

- (NSInteger)probeUnsortableColumn {
    NSArray<ColumnDefinition *> *columns = _columnsController.columns;
    for (NSInteger i = 0; i < (NSInteger)columns.count; i++) {
        if (![self headerSortPatternForColumn:columns[i]]) return i;
    }
    return -1;
}

- (BOOL)probeClickHeaderColumn:(NSInteger)index clickCount:(NSInteger)clickCount travel:(double)travel {
    SimPlaylistHeaderBar *bar = _headerBar;
    NSWindow *window = bar.window;
    const NSRect cell = [bar rectOfColumn:index];
    if (!window || bar.hidden || NSIsEmptyRect(cell)) return NO;
    const NSPoint down = [bar convertPoint:NSMakePoint(NSMidX(cell), NSMidY(cell)) toView:nil];
    const NSPoint up = NSMakePoint(down.x + travel, down.y);
    NSEvent * (^event)(NSEventType, NSPoint) = ^NSEvent *(NSEventType type, NSPoint at) {
        return [NSEvent mouseEventWithType:type
                                  location:at
                             modifierFlags:0
                                 timestamp:NSProcessInfo.processInfo.systemUptime
                              windowNumber:window.windowNumber
                                   context:nil
                               eventNumber:0
                                clickCount:clickCount
                                  pressure:1.0];
    };
    [bar mouseDown:event(NSEventTypeLeftMouseDown, down)];
    if (travel != 0) [bar mouseDragged:event(NSEventTypeLeftMouseDragged, up)];
    [bar mouseUp:event(NSEventTypeLeftMouseUp, up)];
    return YES;
}

- (NSArray<NSMenuItem *> *)probeSortMenuItemsForColumn:(NSInteger)index {
    return [_columnsController sortMenuItemsForColumn:index];
}

- (NSString *)probeSortKeyOfColumn:(NSInteger)index {
    NSArray<ColumnDefinition *> *columns = _columnsController.columns;
    if (index < 0 || index >= (NSInteger)columns.count) return nil;
    return [SimPlaylistHeaderBar sortKeyForColumn:columns[(NSUInteger)index]];
}

- (NSString *)probeSortMark {
    const std::optional<SortMark> &mark = _sortMark.mark();
    if (!mark) return nil;
    return [NSString stringWithFormat:@"column=%s descending=%d undo=%d", mark->columnId.c_str(), mark->descending ? 1 : 0,
                                      mark->madeUndoPoint ? 1 : 0];
}

- (NSString *)probeSortIndicator {
    NSString *key = _headerBar.sortIndicatorIdentifier;
    if (!key) return nil;
    return [NSString stringWithFormat:@"%@ %d", key, _headerBar.sortIndicatorDescending ? 1 : 0];
}

- (BOOL)probeSortRunning {
    return [[self headerSortCommands] columnSortRunning];
}

- (NSInteger)probeOwnWindows {
    return _session->counts().ownWindows;
}

@end
#endif
