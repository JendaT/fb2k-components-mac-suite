//
//  OpenPathTimers.h
//  foo_simplaylist_mac
//
//  Timer macros for the playlist open path: cold start, switch-in, detection,
//  paint and art. Compiled out of normal builds: without SIMPLAYLIST_PROBE every
//  macro below is empty and its arguments are not evaluated. See
//  docs/OPEN_PATH_PROBE.md.
//
//  Code that moves keeps its macros: a moved timer is part of the move.
//
//  Free of the foobar2000 SDK, so files that include it can become SDK-free.
//

#pragma once

#if SIMPLAYLIST_PROBE

#include <atomic>
#include <cstdint>

// Instants. The name is the event in the TSV. Logged integers (a b c), 0 if unset:
//   init_stage         a = the stage id from init_stages
//   schema_run         a = SchemaOutcome
//   orphan_sweep       a = anchor rows listed, b = erased, c = 1 if it ran. Marks a cold or switch trial perturbed
//   v1_cache_sweep     right after it, 1.6.x's group cache rows (Z8): a = keys the list gave (listed=), -1 if it failed,
//                      b = rows erased (erased=), c = how long the list and the deletes' transaction took, in us (us=).
//                      Marks a cold or switch trial perturbed, as orphan_sweep does
//   h_added, h_removed, h_reordered, h_modified
//                      a flush of the item callbacks took events of that kind, before any panel's refresh
//                      for it. Once a flush, not per panel. a = events of that kind it took. h_modified
//                      counts replaced items too. Before S19 each panel marked each event as it handled it.
//                      From S20 the refresh of the list on screen is a delta span, a rebuild only if it opens again.
//                      From W4 they count the panels' own callback's events only, the active playlist's
//   b_edits            a flush took the bound callback's item events (D207): a playlist a bound panel shows, while
//                      another was active. Once a flush, before any panel's refresh. a = those events, of any kind.
//                      None with no bound panel
//   h_metadb           a flush took metadb notes, before any panel's lookup of them. Once a flush, not per panel.
//                      a = tracks in all its notes, b = notes. Before S19 each panel marked each note, a = its tracks.
//                      From S20 the lookup is off main, find_bg, where it was a scan of the list on main
//   h_focus            a = the index a focus change a panel takes went to, -1 for none: on the active playlist, or from
//                      W4 a bound panel's own playlist (D207). Per panel
//   settings_applied   a = the SettingsClass bits that differed, 0 if none did
//   groups_complete    a = CompletionPath
//   art_req            a load started for a key in view
//   art_req_over       a load started for a key only near the view
//   art_done           a load answered for a key in view. a = 1 with an image
//   art_done_over      a load answered for a key that isn't. a = 1 with an image
//   art_redraw         the panel's 16 ms batch of answers fired. a = 1 if a draw is on its way, 0 with no
//                      art column in view. A hidden panel reads 0: its draw waits for it to come back
//   art_stale          tracks changed that the art cache has seen this session. a = tracks in the
//                      change, b = of those, c = of those, with a recheck queued, one from before included
//   flick_b, flick_e   a flick trial's scrolling. flick_b: a = steps, b = ms per step, c = points per step
//   ret_b              a return trial sets off for R. a = R's y, b = S's y, c = the screen's height, in points
//   ret_left           one draw has landed at R, and it leaves. a = art rects in view, b = of those, a cover or word
//                      that there's none already in memory (R wasn't fresh), c = held for how many ms first
//   ret_back           the loads are back, and it scrolls back to R. Of R's rects, a = a cover came, b = word that
//                      there's none came, c = nothing came
//   ret_e              it has settled at R. a = art rects in view, b = of those, last painted with a cover,
//                      c = of those, left with no cover though one is there or nothing has asked
//   query_called       a metadb read is about to be made. a = the query's number in this process, b = 1 for
//                      queryMultiParallel, 0 for queryMulti, 2 for the background builder's queryMulti (N1), c = tracks.
//                      With kBatchedMetadbReads off, the plain loop that stands in for one marks as that one
//   query_entered      that read's first answer: the worker is inside the call. The same a, b and c
//   query_returned     that read has come back. The same a, b and c
//   quit_requested     an in-flight trial quits now. a = the number of the query it quits in: one still out, or at
//                      its timeout, if no hop found one out, the last hop's, which is back. b = that query's kind, as
//                      query_called's b: 1, or 2 for a trial that quits in the background builder's read. 0 before N1
//   bld_pass           the background builder's pass begins (N1). a = playlists in it, b = ms since the first open
//   bld_wait           a look found something to wait for, other than last time. a = BuildWait
//   bld_skip           a playlist gets no file. a = its index, b = BuildSkip, c = its item count
//   bld_yield          a build stopped reading between chunks for an open, a scroll, a playback start or a job.
//                      a = tracks read so far
//   bld_resume         it reads on. a = ms it waited
//   bld_write          the store's queue with a built layout. a = bytes encoded, 0 if it didn't get that far,
//                      b = CachedLayouts::BuiltWrite: 1 written, 2 a file was there, 3 over the budget, 4 too big, 5 failed
//   bld_done           the pass is over. a = files queued, b = playlists skipped, c = BuildStop
//   gate_closed        on_quit has closed the shutdown gate
//   edit_b             an edits trial's step is about to make its edit on main. a = EditStep, b = the index it
//                      edits, c = the list's count before it. A full replace and its put back, and from W18 a Show
//                      into the Browser: b = the count it puts in
//   edit_e             that step has settled, or timed out. a = EditStep, b = 1 settled, 0 timed out, c = the count
//   finder_arm         a clear of the active playlist reached the Finder-open detector (FinderOpenPolicy.cpp, BT1).
//                      a = 1 if it armed: the override is on and redo was off before the clear; 0 if not (the
//                      override off, redo on, as an undo or redo has it, or the override's own restore). b = the playlist
//   finder_detect      an add on the playlist it armed for used the clear up. a = 1 if that's a Finder open's replace:
//                      at base 0, redo off after too, not the override's own; 0 if not. b = the add's base, c = its count
//   finder_exit        applyFinderOpenOverride returned, a hop after a detect. a = FinderExit, b = the mode (1 append,
//                      2 send to a playlist), c = 1 for finder_locked when it was the target playlist's lock
//   move_readback      a Move to another playlist read its insert back, before anything is taken out of the source
//                      (PanelCommands.cpp's local drop, from B4a; the controller's own
//                      at BT3f). a = 1 if the tracks were where playlist_insert_items said it put them, 0 if not
//                      (then they're copied, not moved); b = the tracks; c = the first index the insert gave
//   worker_held        the estimated trial's hold has a detection worker, before its first query
//   worker_released    the hold has let it go. a = 1 for the trial's release, 0 for the gate or the job's cancel
//   knob_wait          an answer came back while the scroller's knob was held, and waits for the live scroll's end (S23).
//                      a = 1 a detection job's, 2 a lookup of changed tracks
//   anchor_drift       a correction has held the viewport to its anchor, as its last step (D21): a = how far the anchor's
//                      track moved on screen, in 1/100 px, positive downwards, 0 when it held, INT32_MIN if it has no row
//                      after (kAnchorDriftNoRow); b = CorrectionKind; c = 1 if it waited for a held knob (S23). The
//                      session works it out whether or not a probe is armed (Counts), so the tables check what's marked
//   mark_ns            a = cost of one mark in 1/100 ns, b = calls timed
//   draw_r1            a = first row, b = last row (of the dirty rect), c = groups detected
//   draw_r2            a = top index, b = top offset in 1/100 px, c = detected up to
//   draw_r3            a = placeholders, b = DrawFlags, c = NSWindow occlusionState
//   draw_r4            what's on screen after this draw, whatever earlier draws gave it (ArtRectShown):
//                      a = art rects in view, b = of those, all of it shows an answer, c = of those, a cover
//   draw_r5            in Grid only, while a cold or switch trial has an anchor track: that track's own item.
//                      a = its top from the viewport's top in 1/100 pt, positive downwards, INT32_MIN if it has
//                      no item; b = its height in 1/100 pt; c = the anchor track. -anchorIndex:offset: names the
//                      first track of the top tile row once the hint has lapsed, which needn't be the anchor's
//   rl                 the main runloop, until the first draw with the window visible. a = the
//                      CFRunLoopActivity bit, b = RunLoopObserver: which of the two observers saw it
//   win_note           a window changed. a = WindowNote, b = its windowNumber, c = its occlusionState
//                      for an occlusion change, its backing scale in 1/100 for a backing change
//   style_preview      the live style preview applied a step to the panel (Y14, p6-design 2.7), in place of a
//                      settings_applied: nothing was stored. a = the SettingsClass bits that differed, 0 if none did;
//                      b = the choice shown, its index in kDisplayStyleChoices, -1 the settings as stored or the
//                      welcome sheet's look; c = simplaylist::StylePreviewKind (core/simplaylist/StylePreview.h): 1 a choice, 2 the
//                      revert (the menu's, or the welcome sheet's Skip, closing or quit), 3 a commit (the menu's, or the
//                      welcome sheet's Done keeping its look), 4 the welcome sheet's look (D310)
//   style_menu         what the Display Style menu and its host did, in the order they did it (Y14), for the probe's
//                      menu trial: a = StyleMenuEvent, b = the choice for a highlight, a preview or an action, else 0
//   router_lock        the play router's lock (W12, K11; shared/JLPlayRouter.h through PlayRouterService.mm): a = 1 it called
//                      playlist_lock_install, 2 playlist_lock_uninstall; b = 1 if the playlist manager took it; c = the
//                      playlist, -1 for one already gone. Never in mode 0: every mode-0 run gates it at 0
//   router_prop        the router wrote a playlist property (playlist_set_property, K11): a = 0 the role tag, 1 the origin;
//                      b = the playlist. Never in mode 0, gated at 0 there as router_lock is
//   finder_role_skip   a clear of the active playlist didn't reach the Finder-open detector because Browsing is on and the
//                      playlist is a role playlist, the router's resolved owner (W13, D217, K15): a = jl_router::Role,
//                      1 Browser, 2 Now Playing; b = the playlist. Never in mode 0, which reads no role
//   queue_map          the queue column's map took the queue's entries by handle in a role playlist (W15, D223), with
//                      Browsing on: a = the tracks queued by handle, b = the rows of the playlist that hold one of them,
//                      c = the playlist. Never in mode 0, nor with no entry by handle in the queue
//   status_enum        the status line host enumerated jl_status_provider, once, a main hop after the first registered
//                      panel's first draw (p9s-design D2, S6): a = the providers found, 0 with none
//   status_read        the host read the providers' lines (a read tick, D4): a = 1 if a line shows, 0 for none; b = 1 if
//                      the line shows stale (the popover open, D9); c = 1 while the popover is open
//   status_pill        the host showed, moved or hid the pill (apply): a = 1 shown, 0 hidden; b = the panel's draw order,
//                      0 for none; c = 1 if the pill was asked to show the line again (a redraw or a move, D5)
#define SPL_PROBE_POINTS(X)                                                        \
    X(proc_start) X(comp_loaded) X(init_stage) X(on_init) X(instantiate)           \
    X(schema_run) X(orphan_sweep) X(v1_cache_sweep)                                \
    X(switch_req) X(switch_ret) X(cb_switch) X(h_switch)                           \
    X(h_metadb) X(h_modified) X(h_added) X(h_removed) X(h_reordered) X(h_focus)    \
    X(b_edits)                                                                     \
    X(groups_complete) X(settings_applied) X(mark_ns)                              \
    X(draw_r1) X(draw_r2) X(draw_r3) X(draw_r4) X(draw_r5)                         \
    X(art_req) X(art_req_over) X(art_op) X(art_done) X(art_done_over)              \
    X(art_stale) X(art_redraw) X(flick_b) X(flick_e)                               \
    X(ret_b) X(ret_left) X(ret_back) X(ret_e)                                      \
    X(query_called) X(query_entered) X(query_returned)                             \
    X(quit_requested) X(gate_closed) X(worker_held) X(worker_released)             \
    X(knob_wait) X(anchor_drift)                                                   \
    X(edit_b) X(edit_e)                                                            \
    X(finder_arm) X(finder_detect) X(finder_exit) X(move_readback)                 \
    X(bld_pass) X(bld_wait) X(bld_skip) X(bld_yield) X(bld_resume) X(bld_write)    \
    X(bld_done)                                                                    \
    X(rl) X(win_note) X(style_preview) X(style_menu)                               \
    X(router_lock) X(router_prop) X(finder_role_skip) X(queue_map)                 \
    X(status_enum) X(status_read) X(status_pill)

// Spans: <name>_b and <name>_e. A span whose code returns early has no _e. Logged
// integers go on the _e:
//   out_save, apply    a = group count
//   cache              a = 1 on a hit. b = how the store's entry for this spec and count stood, from S21:
//                      LayoutFreshness, 1 clean, 2 read from its file, 3 marked, 4 put at another
//                      metadb epoch, 0 with no entry and in a label from before. A fingerprint that turns an
//                      entry down reads a = 0 with its b
//   cache_get          a = JSON bytes
//   val_main           a = 1 if the groups changed
//   cont_hop, val_main from S19 hold the flush the answer's hop takes first. A flush that refreshes the
//                      panel cancels the job, and the span then has no _e, as a cancelled job's never had
//   sync               a miss's whole time on main, around a window since S18, around a prefix before it.
//                      a = detected up to, b = group count detected, c = itemCount
//   sync_build         its read: since S18 detectWindowNow, and query_called inside it says how many tracks
//   async_*            nothing marks them since S18: a label from before has them, for a list with no position
//                      that went up as flat rows first
//   job_compile        a detection job's patterns compiled on main, and its place taken in the gate
//   dur_handles        nothing marks it since S16: a label from before has it, as a handle copy on main
//   dur_walk           before S16 the walk over get_length on main, a = handle count. Since then the setting of
//                      the headers' durations from the layout, a = group count, as the walk's now in detection
//   art_plan           a = visible keys asked for, b = overscan keys asked for
//   art_mgr            all of a load on its worker: the cover file, the host's manager, the encode, the
//                      decode and, after a not-found, g_exists. a = what the host answered:
//                      1 image, 0 not found, 2 failed, 3 aborted. A load started for a key in view
//   art_mgr_over       a = the same. A load started for a key only near the view
//   art_store          the lane's read and decode of a key. a = 0 miss, 1 image, 2 no art, 3 corrupt.
//                      b = 1 for a key only near the view
//   art_recheck        a stored cover asked about again, in the background. a = the answer code,
//                      b = 1 if its bytes are the ones stored. Not in art_mgr, and nothing waits for it
//   art_host           the host's part of a fetch (G1), inside an art_mgr, art_mgr_over or art_recheck on the
//                      same thread: a = 0 the cover file beside the track and the host's manager, 1 the check
//                      that the track is there after a not-found. The rest of art_mgr is the hash, the
//                      render and encode for the store and the decode. Several at once, each on its own thread
//   art_sweep          the art store's sweep, on its lane: the walk, temp files and what to evict. The
//                      deletes of trash and evicted entries are after it, off the lane. Inside the
//                      orphan sweep's 30 s
//   quit_wait          on_quit's wait for workers. a = how many were still in when it ended
//   art_mark           the art column outside the view is marked, on a scroll, a change of frame or an answer.
//                      a = rects marked
//   delta              a flush applied to the list on screen without opening it again (S20), on main, with the
//                      span it read inline in it. a = DeltaPath, b = the tracks its span may read (spanReadBound),
//                      0 with none, c = the list's count
//   delta_handles      the list taken again for it, a handle copy on main. From E1 an edit's is made from the list before
//                      where it can: a = 1 for that, the kept handles moved over and only what the edits put in or
//                      changed read from the host; 0 for a whole copy, and for a lookup's, which has no edits to go by;
//                      from FX4 2 for a whole copy because the list held wasn't the playlist's at a place checked
//                      (PlaylistHost.h, PatchOutcome)
//   delta_plan         what the deltas do to what's up, planRefresh: applyDelta over the layout, from E1. a = RefreshPlan::Kind
//   delta_store        an inline span's layout and position put in the store, from E1
//   delta_finish       what every edit's refresh does after its layout (PanelHooks::editFinished): the view's caches by
//                      row, the host's selection, focus and playing row, from E1
//   span_sync          an edit's span read inline on main, query_called inside it says how many tracks.
//                      a = spanReadBound
//   span_compile       inside span_sync, its patterns compiled, from E1
//   span_print         inside span_sync, the fingerprint of what it gives, from E1
//   span_bg            an edit's span off main, from queued to read: one past kInlineSpanTracks
//   span_hop           its hop to main and its commit
//   find_bg            where the metadb's changed tracks are in the list on screen, off main on a queue of its
//                      own. a = tracks found, b = changed tracks, c = the list's count
//   find_hop           its answer on main: the flush it takes first, the decorations and what it reads
//   metadb_cb          SimPlaylist's own on_changed_sorted, on main (P9S-F): the metadb epoch moved, the art cache's look at
//                      the tracks unless from a display hook, and the note for the next flush. a = tracks, b = 1 from a
//                      display hook, c = 1 if a panel was there to take the note. A component's dispatch_refresh for its
//                      metadb_display_field_provider's fields reaches the panels this way
//   cb_flush           a flush of what the item and metadb callbacks noted (SimPlaylistCallbackManager::flushPendingNow), on
//                      main, whichever hop takes it: its own, a handler's, an answer's. Only one that had something to take:
//                      the h_* and b_edits marks and every panel's refresh of it are inside (P9S-F)
//   job_land           a detection job's answer on main (LayoutJobs::detectAsync's hop), from the hop's start: the
//                      flush it takes first and the answer's commit. cont_hop, val_main and span_hop begin off main as the
//                      answer is queued, so they hold the wait for main too; this doesn't. a = 1 a continuation's, 2 a
//                      validation's, 3 a span's. None for an answer cancelled before its hop ran (P9S-F)
//   frame_cb           the view's watch on its clip's frame (the panel's window), with the
//                      refit in it through the delegate. A refit can change the clip again, so they nest: the report
//                      takes the outermost. Until B1a the controller had two, the scroll view's and the clip's
//   win_order          -[NSWindow makeKeyAndOrderFront:] and orderWindow:relativeTo:, until the first draw with
//                      the window visible and only the outermost. a = WindowCall, b = its windowNumber
//   win_layout         the same for setFrame:display: and layoutIfNeeded
//   win_display        the same for display and displayIfNeeded
//   bld_handles        a background build's turn on main (N1): the list taken and the patterns compiled, its place in
//                      the gate. a = the playlist's index, b = its item count
//   bld_read           that build's reads, on the builder's thread, from its first chunk to its last or its stop.
//                      a = tracks read, b = how often it waited, c = that thread's CPU time in us
//   bld_hop            the build's answer on main: what's checked and the store's write queued. a = BuildOutcome
//   router_fork        the play router's fork from the Browser into Now Playing on main (W12, D214): the lock's hop,
//                      and from W15 SimPlaylist's own Play from the Browser (Return, a double click, Space when stopped),
//                      around forkFromBrowser, the start hook's recorder included. a = jl_router::Result (0 done, 1 refused,
//                      2 no role, 3 locked), b = the item
//   sort_snapshot      a column header's sort (P9-7, P9-D11): the playlist's tracks taken on main before the order goes off
//                      main (PanelCommands). a = tracks, 0 for a gone playlist
//   sort_order         its order worked out off main, on the sort's serial queue (SdkPlaylistHost::startSortOrder): the
//                      formatting and the stable sort of sort_by_format_get_order_v2. a = tracks, b = SortOrderOutcome
//   sort_apply         back on main: the tracks taken again and held to the snapshot by identity, the lock read again, the
//                      undo point and the reorder. a = ColumnSortResult (0 sorted, 1 in order already, 2 refused,
//                      4 dropped), b = tracks
//   sort_reorder       inside sort_apply, playlist_reorder_items alone, every component's callbacks inside it.
//                      a = 1 if the host took it, b = tracks
//   sort_flush         the panel's flush right after a Sorted reorder (the flush-first rule), before it sets its mark: every
//                      panel's refresh of the reorder. a = 1 for the panel that sorted
//   band               a role panel's band read again (PanelController::refreshRoleBand, W18b): its plan, its label and its
//                      text, with the order hashes made for it (band_hash) inside. An open's nests inside its delta; a
//                      flush's own comes after it
//   band_hash          the label's check over every track (SdkRoleReads::orderHash, K18): the list taken and each track's key
//                      hashed. a = tracks
#define SPL_PROBE_SPANS(X)                                                         \
    X(load_view)                                                                   \
    X(rebuild) X(out_save) X(anchor_load)                                          \
    X(frame) X(sel_sync) X(playing) X(reload)                                      \
    X(cache) X(cache_get) X(cache_parse) X(cache_valid) X(cache_apply)             \
    X(val_handles) X(val_bg) X(val_build) X(val_main)                              \
    X(sync) X(sync_handles) X(sync_compile) X(sync_build) X(sync_apply)            \
    X(sync_restore) X(sync_dur)                                                    \
    X(cont_wait) X(cont_build) X(cont_hop) X(cont_merge)                           \
    X(cont_anchor) X(cont_save) X(cont_dur) X(cont_reload)                         \
    X(async_flat) X(async_handles) X(async_wait) X(async_build)                    \
    X(async_hop) X(async_apply) X(async_dur) X(async_reload)                       \
    X(apply) X(apply_filter) X(apply_pad) X(apply_cache)                           \
    X(job_compile) X(dur_handles) X(dur_walk) X(restore_deferred) X(open_restore)  \
    X(draw) X(draw_art) X(art_plan) X(art_mark)                                    \
    X(art_mgr) X(art_mgr_over) X(art_store) X(art_recheck) X(art_sweep)            \
    X(art_host)                                                                    \
    X(quit_wait)                                                                   \
    X(delta) X(delta_handles) X(span_sync) X(span_bg) X(span_hop)                  \
    X(delta_plan) X(delta_store) X(delta_finish) X(span_compile) X(span_print)     \
    X(find_bg) X(find_hop) X(metadb_cb) X(cb_flush) X(job_land)                    \
    X(frame_cb) X(win_order) X(win_layout) X(win_display)                          \
    X(bld_handles) X(bld_read) X(bld_hop)                                          \
    X(router_fork)                                                                 \
    X(sort_snapshot) X(sort_order) X(sort_apply) X(sort_reorder) X(sort_flush)     \
    X(band) X(band_hash)

namespace spl_probe {

enum Event : uint16_t {
#define SPL_PROBE_POINT_ENUM(name) name,
    SPL_PROBE_POINTS(SPL_PROBE_POINT_ENUM)
#undef SPL_PROBE_POINT_ENUM
#define SPL_PROBE_SPAN_ENUM(name) name##_b, name##_e,
    SPL_PROBE_SPANS(SPL_PROBE_SPAN_ENUM)
#undef SPL_PROBE_SPAN_ENUM
    event_count
};

// Which code path finished, on groups_complete. Ungrouped and empty playlists
// signal too: "settled" needs a completion signal on every path.
enum CompletionPath : int32_t {
    complete_sync_merge = 1,   // the whole list corrected a window, or before S18 a prefix
    complete_async = 2,        // before S18: async detection applied. A label from before has it
    complete_validate = 3,     // validation after a cache hit finished
    complete_sync_full = 4,    // the window, or before S18 the prefix, already covered the whole list
    complete_ungrouped = 5,    // no grouping, nothing to detect
    complete_empty = 6,        // no active playlist, or no items
    complete_clean = 7         // from S21: a clean hit went up as it was, with nothing to validate
};

// Which correction anchor_drift's b is about: what detection sent back that changed the groups on screen.
enum CorrectionKind : int32_t {
    correction_window = 1,      // the whole list corrected a window
    correction_validation = 2,  // validation found other groups than those up: a hit's, or a refresh that kept them
    correction_span = 3,        // an edit's or a tag change's span, off main
    correction_span_inline = 4  // from FX4: a tag change's span read on main, in answer to its lookup
};

// What a flush did with the list on screen, on delta's a (S20). RefreshPlan's kinds, and the flat rows of a
// list with no grouping or no tracks.
enum DeltaPath : int32_t {
    delta_redetect = 1,     // opened again where it lands, with a rebuild inside this span
    delta_unchanged = 2,    // nothing to do
    delta_shift_window = 3, // a window moved, its correction started again
    delta_span_inline = 4,  // a span read on main
    delta_span_async = 5,   // a span off main, the shifted layout up meanwhile
    delta_span_waits = 6,   // a span that waits for the same flush's lookup of changed tracks
    delta_flat = 7          // no grouping, or no tracks: rows only
};

// An edits trial's steps, on edit_b's and edit_e's a. In this order, so the list ends as it started.
enum EditStep : int32_t {
    edit_add_end = 1,       // a copy of the last track's handle, added after it
    edit_remove_end = 2,    // that one removed
    edit_add_middle = 3,    // a copy of the middle track's handle, added before it: above the view at a deep anchor
    edit_remove_middle = 4, // that one removed
    edit_refresh = 5,       // metadb_io::dispatch_refresh on the track at the top of the view: no file is written
    edit_replace_all = 6,   // from X1: the whole list for another's tracks, emptied and filled in one block on main
    edit_put_back = 7,      // the list as it was, the same way, with its selection
    edit_update_content = 8,  // from W2, --edits --bound only: playlist_update_content with another's tracks, no undo point
    edit_same_count = 9,      // and the list for as many of another's tracks as it has, emptied and filled in one block
    // From W18, --browser only: the play router's Show into the Browser, which a role:browser panel shows (its undo point,
    // clear, add and origin in one block on main, so one flush on the panel's bound callback). In this order:
    edit_show_cold = 10,        // the launch's first Show: the 50k fixture, whose tags no panel has read in this process
    edit_show_10k = 11,         // the 10k fixture over the 50k list: X1's 50k-to-10k direction, judged
    edit_show_same_count = 12,  // as many of the 50k fixture's tracks as the Browser holds, from its first: the count kept
    edit_show_50k = 13,         // the 50k fixture over that 10k list: X1's 10k-to-50k direction, judged
    edit_show_200k = 14         // the 50k fixture's handles four times over: the scratch 200k Browser
};

// Which way applyFinderOpenOverride went, on finder_exit's a (BT1). Each return is one, and so is a throw.
enum FinderExit : int32_t {
    finder_acted = 1,        // undone, and the tracks added at the end of the active playlist or the target
    finder_changed = 2,      // by the hop the playlist wasn't active, was gone or held other tracks: left as it is
    finder_no_undo = 3,      // append with no undo point: the replacement left as it is
    finder_locked = 4,       // a lock refused it: add on the active playlist or the target, or remove with no undo point
    finder_undo_failed = 5,  // playlist_undo_restore said no: the replacement left as it is
    finder_no_target = 6,    // send: the target playlist couldn't be found or made
    finder_cleared = 7,      // send with no undo point: the active playlist cleared, the tracks added to the target
    finder_failed = 8        // it threw
};

// How a column header's sort order work ended off main, on sort_order_e's b (P9-7, N3).
enum SortOrderOutcome : int32_t {
    sort_order_done = 1,     // the order came out
    sort_order_aborted = 2,  // its abort came first: a cancel, or the quit (stopHeaderSortsForQuit)
    sort_order_failed = 3,   // the host threw something else
    sort_order_skipped = 4   // aborted before it began
};

// Bits of draw_r3's b.
enum DrawFlags : int32_t {
    draw_full_visible = 1,     // the dirty rect covers the whole visible rect
    draw_window_visible = 2,   // -[NSWindow isVisible]
    draw_not_occluded = 4,     // occlusionState has NSWindowOcclusionStateVisible
    draw_estimated_in_view = 8 // a group with rows in view is estimated, so this isn't a grouped paint
};

// What rl's b says. The first runs before anything else at each activity, the last after everything else at
// the two it watches. So a display pass in a runloop's observers is what lies between them.
enum RunLoopObserver : int32_t {
    observer_first = 0,
    observer_last = 1
};

// What a window span's a says.
enum WindowCall : int32_t {
    call_make_key_and_order_front = 1,
    call_order_window = 2,
    call_set_frame = 3,
    call_layout_if_needed = 4,
    call_display = 5,
    call_display_if_needed = 6
};

// What win_note's a says.
enum WindowNote : int32_t {
    window_occlusion = 1,
    window_screen = 2,
    window_backing = 3
};

// What style_menu's a says (Y14).
enum StyleMenuEvent : int32_t {
    style_menu_open = 1,       // a menu built for the Display Style choices opened (menuWillOpen:)
    style_menu_highlight = 2,  // an option, a title or nothing highlighted (menu:willHighlightItem:); b = the choice
    style_menu_close = 3,      // that menu closed (menuDidClose:)
    style_menu_action = 4,     // an option's action; b = the choice
    style_menu_return = 5,     // the controller's popUpMenuPositioningItem: returned
    style_menu_end = 6,        // the controller ended the preview session; b = 1 if that put the panel back
    style_menu_revert = 7      // the menu's revert reached the host, a turn after its close
};

// True from the constructor in OpenPathProbe.mm if SPL_PROBE_PLAN is set, until
// the interlock refuses.
extern std::atomic<bool> armed;

void mark(uint16_t ev, int32_t a = 0, int32_t b = 0, int32_t c = 0);

// How far group detection has got, for draw_r2. A global, so one panel per process.
void setDetectedUpTo(int32_t n);

// What prints on main without a list-operations step's cause (BT3f): a timer, the background builder, a background
// write's failure, a notification from outside, the display pass. While SPL_CONSOLE_ASIDE()'s scope is open on main,
// that trial keeps no console line (OpenPathProbe.mm). Off main it counts nothing, as the trial takes only main's lines.
void consoleAsideEnter();
void consoleAsideLeave();

struct ConsoleAside {
    ConsoleAside() { consoleAsideEnter(); }
    ~ConsoleAside() { consoleAsideLeave(); }
    ConsoleAside(const ConsoleAside &) = delete;
    ConsoleAside &operator=(const ConsoleAside &) = delete;
};

// A group was sent to the providers by the list that draws now. Main thread. Core asks for this too.
void noteGroupPrepared(int64_t group);

// For functions with several returns.
struct Scope {
    uint16_t e;
    Scope(uint16_t b, uint16_t endEvent) : e(endEvent) {
        if (__builtin_expect(armed.load(std::memory_order_relaxed), 0)) mark(b);
    }
    ~Scope() {
        if (__builtin_expect(armed.load(std::memory_order_relaxed), 0)) mark(e);
    }
};

}  // namespace spl_probe

#define SPL_PROBE_ARMED() __builtin_expect(spl_probe::armed.load(std::memory_order_relaxed), 0)

#define SPL_MARK(ev, ...)          do { if (SPL_PROBE_ARMED()) spl_probe::mark(spl_probe::ev, ##__VA_ARGS__); } while (0)
#define SPL_BEGIN(ev)              SPL_MARK(ev##_b)
#define SPL_END(ev, ...)           SPL_MARK(ev##_e, ##__VA_ARGS__)
#define SPL_SCOPE(ev)              spl_probe::Scope _splScope(spl_probe::ev##_b, spl_probe::ev##_e)
// Around code whose console lines no list-operations step causes, to the end of the enclosing scope. Around a
// runGuarded, not inside its block, so its catch's line is held too.
#define SPL_CONSOLE_ASIDE()        spl_probe::ConsoleAside _splConsoleAside
#define SPL_DETECTED_UPTO(n)       do { if (SPL_PROBE_ARMED()) spl_probe::setDetectedUpTo((int32_t)(n)); } while (0)
// Need Integration/OpenPathProbe.h at the call site.
#define SPL_ON_DRAW(view, rect)    do { if (SPL_PROBE_ARMED()) spl_probe::onDraw((view), (rect)); } while (0)
#define SPL_NOTE_ART(image)        do { if (SPL_PROBE_ARMED()) spl_probe::noteArt((image)); } while (0)
#define SPL_ON_SCROLL(view)        do { if (SPL_PROBE_ARMED()) spl_probe::onScroll((view)); } while (0)
#define SPL_NOTE_ART_RECT(view, group, rect, image) \
    do { if (SPL_PROBE_ARMED()) spl_probe::noteArtRect((view), (group), (rect), (image)); } while (0)
// Of the list that says so with SPL_DRAWS at the start of its draw.
#define SPL_DRAWS(view)               do { if (SPL_PROBE_ARMED()) spl_probe::drawBegins((view)); } while (0)
#define SPL_NOTE_GROUP_BADGE(group)   do { if (SPL_PROBE_ARMED()) spl_probe::noteGroupBadgeAsked((group)); } while (0)
#define SPL_NOTE_GROUP_PREPARE(group) do { if (SPL_PROBE_ARMED()) spl_probe::noteGroupPrepared((group)); } while (0)

#else  // !SIMPLAYLIST_PROBE

#define SPL_MARK(ev, ...)          ((void)0)
#define SPL_BEGIN(ev)              ((void)0)
#define SPL_END(ev, ...)           ((void)0)
#define SPL_SCOPE(ev)              ((void)0)
#define SPL_CONSOLE_ASIDE()        ((void)0)
#define SPL_DETECTED_UPTO(n)       ((void)0)
#define SPL_ON_DRAW(view, rect)    ((void)0)
#define SPL_NOTE_ART(image)        ((void)0)
#define SPL_ON_SCROLL(view)        ((void)0)
#define SPL_NOTE_ART_RECT(view, group, rect, image) ((void)0)
#define SPL_DRAWS(view)               ((void)0)
#define SPL_NOTE_GROUP_BADGE(group)   ((void)0)
#define SPL_NOTE_GROUP_PREPARE(group) ((void)0)

#endif  // SIMPLAYLIST_PROBE
