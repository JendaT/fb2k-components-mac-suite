//
//  SVPlaylistPageEditing.mm
//  foo_jl_shellvanced_mac
//
//  Playlist page editing: remove, drag reorder, drop in, drag out, undo / redo.
//  Every mutation re-resolves the playlist by name, re-checks the picked tracks
//  against the live playlist, honours playlist locks, then takes an undo backup.
//

#import "SVPlaylistPageEditing.h"
#include <algorithm>
#include <string>
#include <unistd.h>
#include "../Core/PlaylistPageCore.h"
#include "../Integration/ShellPlaylists.h"

namespace {

// {sourcePlaylist, indices, paths} rows payload (SimPlaylist / AlbumViewVanced / this page),
// shape-checked like the sidebar's reader. nil when absent or malformed.
NSDictionary *SVPlaylistReadRowsPayload(NSPasteboard *pb) {
    if (![pb.types containsObject:SVPlaylistRowsPasteboardType]) return nil;
    NSData *data = [pb dataForType:SVPlaylistRowsPasteboardType];
    if (!data) return nil;
    NSSet *classes = [NSSet setWithObjects:[NSDictionary class], [NSArray class], [NSNumber class], [NSString class], nil];
    id obj = [NSKeyedUnarchiver unarchivedObjectOfClasses:classes fromData:data error:nil];
    if (![obj isKindOfClass:[NSDictionary class]]) return nil;
    NSDictionary *d = obj;
    id src = d[@"sourcePlaylist"], idx = d[@"indices"], paths = d[@"paths"];
    if (src && ![src isKindOfClass:[NSNumber class]]) return nil;
    if (idx) {
        if (![idx isKindOfClass:[NSArray class]]) return nil;
        for (id v in (NSArray *)idx) if (![v isKindOfClass:[NSNumber class]] || [v integerValue] < 0) return nil;
    }
    if (paths) {
        if (![paths isKindOfClass:[NSArray class]]) return nil;
        for (id v in (NSArray *)paths) if (![v isKindOfClass:[NSString class]]) return nil;
    }
    return d;
}

NSArray<NSURL *> *SVPlaylistReadFileURLs(NSPasteboard *pb) {
    return [pb readObjectsForClasses:@[[NSURL class]] options:@{NSPasteboardURLReadingFileURLsOnlyKey: @YES}] ?: @[];
}

// Async import of dropped files into the shown playlist at a row. The playlist is
// looked up by name on completion: it may have been renamed away, removed or edited meanwhile.
class SVPlaylistPageDropImport : public process_locations_notify {
public:
    std::string m_target;
    t_size m_hint = pfc_infinite;   // the page's index when the drop happened
    t_size m_at = 0;
    pfc::string_list_impl m_paths;
    void (^m_done)(t_size first, t_size count) = nil;

    void on_completion(metadb_handle_list_cref items) override {
        if (items.get_count() == 0 || SVPlaylistPageIsShutDown()) return;
        const t_size idx = SVFindPlaylistExact(m_target, m_hint);
        if (idx == pfc_infinite) {
            FB2K_console_formatter() << "[ShellVanced] drop target playlist no longer exists: " << m_target.c_str();
            return;
        }
        if (!SVPlaylistEditAllowed(idx, playlist_lock::filter_add)) return;
        auto pm = playlist_manager::get();
        const t_size at = std::min(m_at, pm->playlist_get_item_count(idx));
        pm->playlist_undo_backup(idx);
        const t_size first = pm->playlist_insert_items(idx, at, items, pfc::bit_array_false());
        if (first != pfc_infinite && m_done) m_done(first, items.get_count());
    }
    void on_aborted() override {}

    void start() {
        if (m_paths.get_count() == 0) return;
        pfc::list_t<const char *> ptrs;
        for (t_size i = 0; i < m_paths.get_count(); ++i) ptrs.add_item(m_paths[i]);
        playlist_incoming_item_filter_v2::get()->process_locations_async(
            ptrs, playlist_incoming_item_filter_v2::op_flag_delay_ui, nullptr, nullptr, nullptr, this);
    }
};

} // namespace

@implementation SVPlaylistPageViewController (Editing)

/// Insertion index for a drop "above" `row` (row == numberOfRows: the end), clamped to `count`.
- (t_size)itemIndexForDropRow:(NSInteger)row count:(t_size)count {
    const t_size item = row >= _table.numberOfRows ? count : [self itemIndexForRow:row];
    return std::min(item == pfc_infinite ? count : item, count);
}

/// The shown playlist's live index (looked up by exact name), pfc_infinite when gone.
- (t_size)livePlaylistIndex {
    if (!_playlistName || SVPlaylistPageIsShutDown()) return pfc_infinite;
    return SVFindPlaylistExact(SVToStd(_playlistName), _index);
}

- (SVPlaylistPicks)picksForRows:(NSIndexSet *)rows {
    SVPlaylistPicks picks;
    for (NSUInteger r = rows.firstIndex; r != NSNotFound; r = [rows indexGreaterThanIndex:r]) {
        const t_size item = [self itemIndexForRow:(NSInteger)r];
        if (item == pfc_infinite) continue;
        picks.items.push_back(item);
        picks.handles.add_item(_handles[item]);
    }
    return picks;
}

/// Selects items [first, first + count) once the observer's reload (queued by the mutation) has run.
- (void)selectItemsAfterReload:(t_size)first count:(t_size)count {
    __weak SVPlaylistPageViewController *weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        SVPlaylistPageViewController *s = weakSelf;
        if (!s) return;
        NSMutableIndexSet *rows = [NSMutableIndexSet indexSet];
        for (t_size i = first; i < first + count; i++) {
            const NSInteger r = [s rowForItemIndex:i];
            if (r >= 0) [rows addIndex:(NSUInteger)r];
        }
        [s->_table selectRowIndexes:rows byExtendingSelection:NO];
        if (rows.count) [s->_table scrollRowToVisible:(NSInteger)rows.firstIndex];
    });
}

#pragma mark Editing

- (void)removePicks:(const SVPlaylistPicks &)picks {
    const t_size idx = [self livePlaylistIndex];
    if (idx == pfc_infinite || picks.items.empty()) return;
    try {
        auto pm = playlist_manager::get();
        const t_size count = pm->playlist_get_item_count(idx);
        // Only items still holding the picked handle in the LIVE playlist; mismatches are dropped.
        std::vector<size_t> items;
        metadb_handle_ptr live;
        for (size_t k = 0; k < picks.items.size() && k < picks.handles.get_count(); k++) {
            const size_t i = picks.items[k];
            if (i < count && pm->playlist_get_item_handle(live, idx, i) && live == picks.handles[k]) items.push_back(i);
        }
        if (items.empty()) { NSBeep(); return; }   // every pick moved or vanished meanwhile
        if (!SVPlaylistEditAllowed(idx, playlist_lock::filter_remove)) return;
        std::sort(items.begin(), items.end());
        items.erase(std::unique(items.begin(), items.end()), items.end());
        pfc::bit_array_bittable mask(count);
        for (size_t i : items) mask.set(i, true);
        pm->playlist_undo_backup(idx);
        pm->playlist_remove_items(idx, mask);
        const t_size left = count - items.size();
        if (left > 0) [self selectItemsAfterReload:std::min(items.front(), left - 1) count:1];   // the row that moved up
    } catch (...) {
        console::info("[ShellVanced] remove playlist tracks failed");
    }
}

- (void)playPicks:(const SVPlaylistPicks &)picks {
    const t_size idx = [self livePlaylistIndex];
    if (idx == pfc_infinite || picks.items.empty() || picks.handles.get_count() == 0) return;
    try {
        // Where is the first picked track now? First match at/after its old index, else anywhere.
        metadb_handle_list live;
        playlist_manager::get()->playlist_get_all_items(idx, live);
        const metadb_handle_ptr want = picks.handles[0];
        const t_size n = live.get_count(), from = std::min<t_size>(picks.items[0], n);
        t_size found = pfc_infinite;
        for (t_size i = from; i < n && found == pfc_infinite; i++) if (live[i] == want) found = i;
        for (t_size i = 0; i < from && found == pfc_infinite; i++) if (live[i] == want) found = i;
        if (found == pfc_infinite) { NSBeep(); return; }
        [self playItem:found];
    } catch (...) {
        console::info("[ShellVanced] play playlist failed");
    }
}

// Moves this table's dragged items before item `at` in one reorder (one undo step).
- (BOOL)moveDraggedItemsTo:(t_size)at playlist:(t_size)idx {
    if (self.filterActive || _dragItems.empty()) return NO;
    auto pm = playlist_manager::get();
    const t_size count = pm->playlist_get_item_count(idx);
    // The playlist may have been edited elsewhere since the drag began: move only if
    // every dragged item is still where it was.
    metadb_handle_ptr live;
    for (size_t k = 0; k < _dragItems.size(); k++) {
        if (_dragItems[k] >= count || !pm->playlist_get_item_handle(live, idx, _dragItems[k]) || live != _dragHandles[k]) {
            console::info("[ShellVanced] playlist changed during the drag; move cancelled");
            return NO;
        }
    }
    const playlistpage::ReorderPlan plan = playlistpage::planMove(count, _dragItems, at);
    if (plan.order.size() != count) return NO;
    bool identity = true;
    for (t_size i = 0; i < count && identity; i++) identity = plan.order[i] == i;
    if (!identity) {
        if (!SVPlaylistEditAllowed(idx, playlist_lock::filter_reorder)) return NO;
        pm->playlist_undo_backup(idx);
        if (!pm->playlist_reorder_items(idx, plan.order.data(), count)) return NO;
    }
    [self selectItemsAfterReload:plan.firstMoved count:_dragItems.size()];
    return YES;
}

- (BOOL)insertHandles:(metadb_handle_list_cref)items at:(t_size)at playlist:(t_size)idx {
    if (items.get_count() == 0) return NO;
    auto pm = playlist_manager::get();
    at = std::min(at, pm->playlist_get_item_count(idx));
    if (!SVPlaylistEditAllowed(idx, playlist_lock::filter_add)) return NO;
    pm->playlist_undo_backup(idx);
    const t_size first = pm->playlist_insert_items(idx, at, items, pfc::bit_array_false());
    if (first == pfc_infinite) return NO;
    [self selectItemsAfterReload:first count:items.get_count()];
    return YES;
}

// Rows payload from another source -> handles. Rows of a live playlist are copied as its
// handles (keeps subsongs) when indices and paths still match; otherwise from the paths (subsong 0).
- (metadb_handle_list)handlesFromPayload:(NSDictionary *)rows {
    metadb_handle_list out;
    auto pm = playlist_manager::get();
    NSNumber *src = rows[@"sourcePlaylist"];
    NSArray<NSNumber *> *indices = rows[@"indices"];
    NSArray<NSString *> *paths = rows[@"paths"];
    if (src && src.integerValue >= 0 && (t_size)src.integerValue < pm->get_playlist_count() &&
        indices.count > 0 && paths.count == indices.count) {
        const t_size source = (t_size)src.integerValue;
        const t_size count = pm->playlist_get_item_count(source);
        metadb_handle_ptr h;
        for (NSUInteger k = 0; k < indices.count; k++) {
            const t_size i = (t_size)indices[k].integerValue;
            if (i >= count || !pm->playlist_get_item_handle(h, source, i) ||
                strcmp(h->get_path(), paths[k].UTF8String ?: "") != 0) { out.remove_all(); break; }
            out.add_item(h);
        }
        if (out.get_count() > 0) return out;
    }
    auto db = metadb::get();
    for (NSString *p in paths) {
        if (p.length == 0) continue;
        metadb_handle_ptr h;
        db->handle_create(h, make_playable_location(p.UTF8String, 0));
        if (h.is_valid()) out.add_item(h);
    }
    return out;
}

#pragma mark Undo

- (void)undoOrRedo:(BOOL)redo {
    const t_size idx = [self livePlaylistIndex];
    if (idx == pfc_infinite) { NSBeep(); return; }
    try {
        auto pm = playlist_manager::get();
        const bool ok = redo ? (pm->playlist_is_redo_available(idx) && pm->playlist_redo_restore(idx))
                             : (pm->playlist_is_undo_available(idx) && pm->playlist_undo_restore(idx));
        if (!ok) NSBeep();
    } catch (...) {
        console::info("[ShellVanced] playlist undo failed");
    }
}

// Edit menu (when its items use the standard actions and the table is in the responder chain).
- (void)undo:(id)sender { [self undoOrRedo:NO]; }
- (void)redo:(id)sender { [self undoOrRedo:YES]; }
- (void)delete:(id)sender { [self removePicks:[self picksForRows:_table.selectedRowIndexes]]; }

- (BOOL)validateMenuItem:(NSMenuItem *)item {
    const SEL a = item.action;
    if (a == @selector(undo:) || a == @selector(redo:)) {
        const t_size idx = [self livePlaylistIndex];
        if (idx == pfc_infinite) return NO;
        try {
            auto pm = playlist_manager::get();
            return a == @selector(undo:) ? pm->playlist_is_undo_available(idx) : pm->playlist_is_redo_available(idx);
        } catch (...) { return NO; }
    }
    if (a == @selector(delete:)) return _table.selectedRowIndexes.count > 0 && [self livePlaylistIndex] != pfc_infinite;
    return YES;
}

#pragma mark Drag and drop

// Called for each dragged row in ascending order. The first dragged row also carries the
// rows payload for the whole drag (the selection when the row is in it, else just that row).
- (id<NSPasteboardWriting>)tableView:(NSTableView *)tableView pasteboardWriterForRow:(NSInteger)row {
    const t_size item = [self itemIndexForRow:row];
    if (item == pfc_infinite || SVPlaylistPageIsShutDown()) return nil;
    SVPlaylistDragWriter *writer = [[SVPlaylistDragWriter alloc] init];
    try {
        pfc::string8 native;
        if (filesystem::g_get_native_path(_handles[item]->get_path(), native) && access(native.c_str(), F_OK) == 0) {
            if (NSString *posix = [NSString stringWithUTF8String:native.c_str()]) writer.fileURL = [NSURL fileURLWithPath:posix];
        }
        NSIndexSet *dragged = [self draggedRowsForRow:row];
        if ((NSInteger)dragged.firstIndex == row) {
            NSMutableArray<NSNumber *> *indices = [NSMutableArray array];
            NSMutableArray<NSString *> *paths = [NSMutableArray array];
            for (NSUInteger r = dragged.firstIndex; r != NSNotFound; r = [dragged indexGreaterThanIndex:r]) {
                const t_size i = [self itemIndexForRow:(NSInteger)r];
                if (i == pfc_infinite) continue;
                [indices addObject:@(i)];
                [paths addObject:SVToNS(_handles[i]->get_path())];
            }
            NSDictionary *payload = @{
                @"sourcePlaylist": @(_index == pfc_infinite ? -1 : (NSInteger)_index),
                @"indices": indices,
                @"paths": paths,
            };
            writer.rowsData = [NSKeyedArchiver archivedDataWithRootObject:payload requiringSecureCoding:YES error:nil];
        }
    } catch (...) {}
    return (writer.fileURL || writer.rowsData) ? writer : nil;
}

// Rows a drag starting at `row` carries: the selection when the row is in it, else just the row.
- (NSIndexSet *)draggedRowsForRow:(NSInteger)row {
    NSIndexSet *sel = _table.selectedRowIndexes;
    return [sel containsIndex:(NSUInteger)row] ? sel : [NSIndexSet indexSetWithIndex:(NSUInteger)row];
}

- (void)tableView:(NSTableView *)tableView draggingSession:(NSDraggingSession *)session
    willBeginAtPoint:(NSPoint)screenPoint forRowIndexes:(NSIndexSet *)rowIndexes {
    _dragItems.clear();
    _dragHandles.remove_all();
    _dragShowToken = _showToken;
    // Same rows as the payload: rows without a file URL return no writer and are missing from
    // rowIndexes, but the first dragged row always has one (it carries the payload).
    NSIndexSet *rows = rowIndexes.count ? [self draggedRowsForRow:(NSInteger)rowIndexes.firstIndex] : rowIndexes;
    for (NSUInteger r = rows.firstIndex; r != NSNotFound; r = [rows indexGreaterThanIndex:r]) {
        const t_size i = [self itemIndexForRow:(NSInteger)r];
        if (i == pfc_infinite) continue;
        _dragItems.push_back(i);
        _dragHandles.add_item(_handles[i]);
    }
}

- (void)tableView:(NSTableView *)tableView draggingSession:(NSDraggingSession *)session
        endedAtPoint:(NSPoint)screenPoint operation:(NSDragOperation)operation {
    _dragItems.clear();
    _dragHandles.remove_all();
}

// A drag that started in this table while the same playlist was shown (renames and playlist
// reorders don't count as a change). Its payload's sourcePlaylist is not consulted.
- (BOOL)isOwnDrag:(id<NSDraggingInfo>)info {
    return info.draggingSource == _table && !_dragItems.empty() && _dragShowToken == _showToken;
}

// Option-drag inside the page copies (like SimPlaylist): the source mask then lacks Move.
- (BOOL)isOwnCopyDrag:(id<NSDraggingInfo>)info {
    return (info.draggingSourceOperationMask & NSDragOperationMove) == 0;
}

- (NSDragOperation)tableView:(NSTableView *)tableView validateDrop:(id<NSDraggingInfo>)info
                 proposedRow:(NSInteger)row proposedDropOperation:(NSTableViewDropOperation)op {
    if (!_playlistName || _index == pfc_infinite || SVPlaylistPageIsShutDown()) return NSDragOperationNone;
    if (op != NSTableViewDropAbove || row < 0 || row > tableView.numberOfRows)
        [tableView setDropRow:std::clamp<NSInteger>(row, 0, tableView.numberOfRows) dropOperation:NSTableViewDropAbove];
    NSPasteboard *pb = info.draggingPasteboard;
    if (pb.changeCount != _dropChangeCount) {   // validateDrop runs on every mouse move
        _dropChangeCount = pb.changeCount;
        _dropRows = SVPlaylistReadRowsPayload(pb);
        _dropHasFiles = !_dropRows && SVPlaylistReadFileURLs(pb).count > 0;
    }
    if ([self isOwnDrag:info]) {
        if ([self isOwnCopyDrag:info]) return NSDragOperationCopy;
        return self.filterActive ? NSDragOperationNone : NSDragOperationMove;
    }
    if (_dropRows) {
        return [_dropRows[@"paths"] count] > 0 ? NSDragOperationCopy : NSDragOperationNone;
    }
    return _dropHasFiles ? NSDragOperationCopy : NSDragOperationNone;
}

- (BOOL)tableView:(NSTableView *)tableView acceptDrop:(id<NSDraggingInfo>)info
              row:(NSInteger)row dropOperation:(NSTableViewDropOperation)op {
    _dropChangeCount = 0;
    _dropRows = nil;
    const t_size idx = [self livePlaylistIndex];   // renamed / deleted during the drag: re-resolved here
    if (idx == pfc_infinite) return NO;
    NSPasteboard *pb = info.draggingPasteboard;
    try {
        const t_size at = [self itemIndexForDropRow:row count:playlist_manager::get()->playlist_get_item_count(idx)];
        if ([self isOwnDrag:info]) {   // never falls back to a copy when the move is refused
            if ([self isOwnCopyDrag:info]) return [self insertHandles:_dragHandles at:at playlist:idx];
            return [self moveDraggedItemsTo:at playlist:idx];
        }
        if (NSDictionary *rows = SVPlaylistReadRowsPayload(pb)) {   // foreign sources always copy
            return [self insertHandles:[self handlesFromPayload:rows] at:at playlist:idx];
        }
        NSArray<NSURL *> *urls = SVPlaylistReadFileURLs(pb);
        auto notify = fb2k::service_new<SVPlaylistPageDropImport>();
        notify->m_target = SVToStd(_playlistName);
        notify->m_hint = idx;
        notify->m_at = at;
        for (NSURL *url in urls)
            if (url.isFileURL && url.path.length) notify->m_paths.add_item(url.path.UTF8String);
        if (notify->m_paths.get_count() == 0) return NO;
        __weak SVPlaylistPageViewController *weakSelf = self;
        NSString *name = _playlistName;
        notify->m_done = ^(t_size first, t_size count) {
            SVPlaylistPageViewController *s = weakSelf;
            if (s && [s->_playlistName isEqualToString:name]) [s selectItemsAfterReload:first count:count];
        };
        notify->start();
        return YES;
    } catch (...) {
        console::info("[ShellVanced] playlist drop failed");
    }
    return NO;
}

@end
