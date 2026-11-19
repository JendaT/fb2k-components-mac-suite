//
//  SimPlaylistController+HeaderSort.mm
//  foo_simplaylist_mac
//
//  See SimPlaylistController+HeaderSort.h.
//

#import "SimPlaylistController+HeaderSort.h"
#import "SimPlaylistController+Private.h"
#include "../fb2k_sdk.h"
#import "SimPlaylistColumnsController.h"
#import "SimPlaylistHeaderBar.h"
#import "SimPlaylistView.h"
#import "../Core/ColumnDefinition.h"
#import "../Core/ColumnDefinitionStore.h"
#include "../Core/OpenPathTimers.h"
#include "../Core/PlaylistChangeFlush.h"
#import "../Core/PlaylistCommands.h"
#include "../Core/PlaylistViewportSession.h"
#import "../Integration/PlaylistCallbacks.h"
#include "../Integration/SDKGuard.h"

#include <string>

using simplaylist::ColumnSortState;
using simplaylist::PlaylistRef;
using simplaylist::SortMark;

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
        items = simplaylist::headerSortItems(name.UTF8String ?: "", key.UTF8String ?: "", sortable, state, self->_sortMark);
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
                                     : simplaylist::nextSortDirection(self->_sortMark, columnKey) ==
                                           simplaylist::SortDirection::Descending;
        const PlaylistRef sorted = *ref;
        __weak SimPlaylistController *weakSelf = self;
        [commands sortPanelPlaylistByPattern:@(pattern->c_str())
                                  descending:down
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
        [[self headerSortCommands] undoPanelPlaylist];
    });
}

#pragma mark - The mark

// Only while the panel still shows that playlist: a sort that ended after a switch sets nothing.
- (void)setHeaderSortMark:(const SortMark &)mark {
    if (self->_session->current() != std::optional<PlaylistRef>(mark.ref)) return;
    self->_sortMark = mark;
    [self->_columnsController setSortIndicatorColumnIdentifier:@(mark.columnId.c_str()) descending:mark.descending];
}

- (void)clearHeaderSortMark {
    if (!self->_sortMark) return;
    self->_sortMark.reset();
    [self->_columnsController setSortIndicatorColumnIdentifier:nil descending:NO];
}

- (void)headerSortNoteChanges:(const simplaylist::PlaylistChanges &)changes {
    if (!self->_sortMark) return;
    for (const simplaylist::PlaylistDelta &delta : changes.deltas) {
        if (delta.ref == self->_sortMark->ref && delta.movesTracks) {
            [self clearHeaderSortMark];
            return;
        }
    }
}

- (void)headerSortNoteShowing:(const std::optional<PlaylistRef> &)ref {
    if (self->_sortMark && ref != std::optional<PlaylistRef>(self->_sortMark->ref)) [self clearHeaderSortMark];
}

- (void)headerSortNoteColumnsChanged {
    if (!self->_sortMark) return;
    NSString *key = @(self->_sortMark->columnId.c_str());
    for (ColumnDefinition *column in self->_columnsController.columns) {
        if ([[SimPlaylistHeaderBar sortKeyForColumn:column] isEqualToString:key]) return;
    }
    [self clearHeaderSortMark];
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
    if (!_sortMark) return nil;
    return [NSString stringWithFormat:@"column=%s descending=%d undo=%d", _sortMark->columnId.c_str(),
                                      _sortMark->descending ? 1 : 0, _sortMark->madeUndoPoint ? 1 : 0];
}

- (NSString *)probeSortIndicator {
    NSString *key = _headerBar.sortIndicatorIdentifier;
    if (!key) return nil;
    return [NSString stringWithFormat:@"%@ %d", key, _headerBar.sortIndicatorDescending ? 1 : 0];
}

- (BOOL)probeSortRunning {
    return [[self headerSortCommands] columnSortRunning];
}

@end
#endif
