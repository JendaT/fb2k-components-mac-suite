//
//  QueueOperations.h
//  foo_jl_queue_manager
//
//  Wrapper for SDK queue operations
//  All operations must be called from the main thread
//

#pragma once

#include <SDK/foobar2000.h>
#include "queue_manager/QueuePersistence.h"
#include <vector>
#include <string>

JL_COMPONENT_BEGIN(queue_manager)
namespace queue_ops {

// Get a cached compiled titleformat script for a pattern string.
// Avoids recompiling the same format on every call.
titleformat_object::ptr getCompiledScript(const char* formatString);

// Lets go of the cached scripts and keeps none from here on; call from initquit::on_quit
void releaseScripts();

// Get number of items in queue
size_t getCount();

// Get all queue contents
void getContents(pfc::list_base_t<t_playback_queue_item>& out);

// Get queue contents as std::vector (convenience)
std::vector<t_playback_queue_item> getContentsVector();

// Remove items at specified indices (indices must be sorted ascending)
void removeItems(const std::vector<size_t>& indices);

// Remove item at single index
void removeItem(size_t index);

// Clear entire queue
void clear();

// Add item from playlist to queue
void addItemFromPlaylist(size_t playlist, size_t item);

// Add orphan item (not associated with any playlist)
void addOrphanItem(metadb_handle_ptr handle);

// Flush the queue and re-add `contents` in the given order:
// order[newPosition] = index into contents. Items whose playlist
// reference went stale since contents was captured are re-added as
// orphans so no track is dropped. Fires one SDK callback per mutation;
// callers suppress reloads around this (see PanelReload).
void rebuildInOrder(const std::vector<t_playback_queue_item>& contents,
                    const std::vector<size_t>& order);

// Insert playlist items (in the given order) into the queue before row
// `destRow` of `contents`, the queue as currently captured. The SDK can
// only append, so a mid-queue insert flushes and re-adds everything
// (stale playlist references are re-added by handle); destRow at or past
// the end appends without a rebuild. Fires one SDK callback per mutation;
// callers suppress reloads around this (see PanelReload).
void insertFromPlaylist(const std::vector<t_playback_queue_item>& contents,
                        size_t destRow,
                        size_t playlist,
                        const std::vector<size_t>& playlistItems);

// The same for tracks by handle, which no playlist holds (orphans).
void insertHandles(const std::vector<t_playback_queue_item>& contents,
                   size_t destRow,
                   const std::vector<metadb_handle_ptr>& handles);

// Snapshot the current queue as location + playlist position entries
std::vector<SavedEntry> captureForPersistence();

// Append saved entries to the queue. Entries whose playlist position
// still holds the same track are re-added from the playlist; the rest are
// added by handle (orphan). Returns the number of entries added.
size_t restoreFromPersistence(const std::vector<SavedEntry>& entries);

// Playlist lookups (thin playlist_manager wrappers so UI code never
// touches the SDK directly)
size_t playlistCount();
size_t activePlaylist();  // SIZE_MAX if none
size_t playlistItemCount(size_t playlist);

// Check if a queue item is still valid (playlist/item references are current)
bool isItemValid(const t_playback_queue_item& item);

// Check if item is an orphan (not from a playlist)
bool isOrphanItem(const t_playback_queue_item& item);

// Play the first queue item and remove it from the queue, keeping the rest.
// Starting a track directly (e.g. from its playlist position) would make
// fb2k flush the whole queue, so callers move the wanted item to the front
// first and let "next" consume it.
void playQueueFront();

// Format a queue item for display using title format script
pfc::string8 formatItem(const t_playback_queue_item& item, const char* formatString);

// Format queue item duration as string (e.g., "3:45")
pfc::string8 formatDuration(const t_playback_queue_item& item);

} // namespace queue_ops
JL_COMPONENT_END
