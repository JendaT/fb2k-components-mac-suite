//
//  ConfigDefaults.h
//  foo_simplaylist_mac
//
//  Default values of the config keys. Apart from ConfigHelper.h, which needs the SDK, so
//  that code with no SDK can start from the same values (Core/SimPlaylistSettings.h).
//

#pragma once

#include "common/Base.h"

#include <cstdint>

JL_COMPONENT_BEGIN(simplaylist)
namespace simplaylist_config {

// Default values - row heights sized for 13pt font
static const int64_t kDefaultRowHeight = 22;
static const int64_t kDefaultGroupColumnWidth = 80;  // Album art column width
static const int64_t kDefaultAlbumArtSize = 64;      // Album art size in pixels
static const bool kDefaultNowPlayingShading = true;
static const int64_t kDefaultHeaderDisplayStyle = 0;  // 0 = above tracks
static const bool kDefaultShowFirstSubgroupHeader = true;  // Show "Disc 1" etc.
static const bool kDefaultDimParentheses = true;  // Dim text in () and []
static const bool kDefaultHideSingleSubgroup = false;  // Don't hide single subgroups by default
static const int64_t kDefaultDisplaySize = 1;  // 0=compact, 1=normal, 2=large
static const int64_t kDefaultColumnHeaderSize = 1;  // 0=compact, 1=normal, 2=large
static const int64_t kDefaultHeaderAccentColor = 0;  // 0=none, 1=tinted
static const bool kDefaultGlassBackground = false;   // Opaque background by default
static const bool kDefaultAlbumColors = false;       // Album colors are opt-in (experimental)
static const int64_t kDefaultGroupHeaderSpacing = 1; // 0=compact, 1=normal, 2=larger
// Existing popup indices 0, 1 and 2 are saved as the number of empty rows.
static const int64_t kInlineSpacingInset = 3;
static const int64_t kDefaultInlineAlbumSpacing = kInlineSpacingInset;
static const bool kDefaultDebugRendering = false;     // Hide debug diagnostics by default
static const bool kDefaultDragToFinderMove = false;   // Copy files by default when dragging to Finder
static const int64_t kDefaultLinkClick = 0;           // A click on a link: 0=opens it in the Browser, 1=edits the tag
static const int64_t kDefaultQueueDisplayStyle = 0;   // 0=brackets [1], 1=accent color
static const bool kDefaultDoubleClickPreservesQueue = true;   // Default: preserve queue on double-click
static const bool kDefaultKeepPlayingPlaylist = true;         // Default: guard playing playlist while browsing library
static const bool kDefaultSortLibrarySelection = true;        // Default: each artist's albums oldest first
static const char* const kDefaultLibrarySelectionSortPattern =
    "%album artist% - %date% - %album% - %discnumber% - %tracknumber%";
static const int64_t kDefaultSearchEngine = 1;  // SimPlaylist's own index: both met their targets, the user chose (S30, D499)
static const int64_t kDefaultSearchSplitLocal = 0;  // Local as one source: the split is a test setting, off (U3-1 D17)
static const int64_t kDefaultSearchMode = 0;        // Preview: typing writes nothing (S43)
static const bool kDefaultShowGroupDuration = false;  // Default: don't show duration in group header
static const int64_t kDefaultDisplayStyle = 0;      // 0=List, 1=Rows, 2=Grid (DisplayStyle.h)
static const int64_t kDefaultRowsGroupHeaders = 1;  // Rows: 1=light, 0=none
static const int64_t kDefaultGridTileSize = 1;      // Grid: 0=small, 1=medium, 2=large
static const int64_t kDefaultLinkedDisplayStyle = 1;   // linked playlists: Rows (KindStyle.h)
static const int64_t kDefaultSearchDisplayStyle = -1;  // the search view: -1, "Same as Playlists"
static const int64_t kDefaultRadioDisplayStyle = 1;    // a source's radios: Rows
static const int64_t kDefaultFinderOpenBehavior = 0;  // 0=replace (default fb2k), 1=append, 2=named
static const char* const kDefaultFinderOpenTargetPlaylist = "Inbox";

}  // namespace simplaylist_config
JL_COMPONENT_END
