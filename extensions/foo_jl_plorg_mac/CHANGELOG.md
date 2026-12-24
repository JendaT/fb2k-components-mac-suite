# Changelog

All notable changes to Playlist Organizer will be documented in this file.

## [Unreleased]

### Added
- **Active playlist**: The tree selects and reveals the active playlist whenever it changes (for example from Playback Controls' title click), like foobar2000's own playlist list.
- **Shadow link migration tool**: `Scripts/shadow_link_migrate.py` moves playlists, track cache, play statistics, BPM grids and the Media Library root from volume-ID paths to a fixed link path, with dry run, backup, drift check and rollback.
- **Mirror status field**: `%plorg_mirror_status%` shows per track whether its file is on a mirror SSD (`on SSD`, `not on SSD`, `SSD not connected`, `SSD indexing`); turn it on and set it up under Preferences > Mirror SSD, rescans on connect, every 15 min and on "Rescan now".
- **Store share tracks through the link**: New option under Preferences > Adding files (off by default); Finder drops, the Strawberry / DeaDBeeF / Vox imports and Import from Old foo_plorg store share files through the link folder instead of under a volume ID; can sync with other JL components.
- **Linked playlists in SimPlaylist**: plorg marks the playlists it links to Traktor in the shared `jl.playlist.kinds` key, so SimPlaylist can show them in its Linked display style; the marks are cleared when links are turned off and kept across a quit.
- **Browser and Now Playing badges**: While SimPlaylist's Browsing is on, its Browser and Now Playing playlists get a badge in the tree (a link's badge wins), with a tooltip that says what each is for.
- **Browser and Now Playing at the top**: plorg puts SimPlaylist's Browser, then Now Playing, at the top of the tree the first time it sees each of them (also the two already in the tree); after that they stay where you move them.
- **Track lists from JL components**: Tracks dragged from SimPlaylist's search results append to a playlist, and hovering over a playlist switches to it; plorg reads the shared track list (location and subsong), so no file on a share is read, and only falls back to the file URL without one.

### Changed
- **Preferences page**: Cards in two columns like Waveform Seekbar; Mirror SSD stays hidden behind a checkbox until turned on; Choose... picks the folder on the SSD; the page scrolls when it is taller than the window.
- **Script backups**: `shadow_link_migrate.py`, `metadb_cleanup.sh` and `volume_registry_prune.sh` need `--backup-dir` and keep one backup there, outside the profile and replaced each run, instead of piling full copies up inside it; copies are APFS clones where possible.

### Fixed
- **New playlist / folder name**: The new item opens with its name selected for typing; Return or a click elsewhere keeps what was typed, an untouched name stays "New Playlist".
- **First drag from SimPlaylist**: The first track drag onto a playlist after launch no longer fails; it used to work only from the second drag on.
- **Metadb repair**: only one quit-time repair runs at a time, so two foobar2000 instances quitting close together can no longer swap in a half-written copy.

## [1.5.2] - 2026-11-15

### Fixed
- **Outside renames**: A playlist renamed outside the organizer (by another component or in foobar2000) moves to the folder its new name encodes instead of leaving a dead entry.

## [1.5.1] - 2026-11-09

### Changed
- **Requires macOS 12**: Built with Xcode 27, which cannot target macOS 11.
- **About**: Shows the layout element name (`plorg`) and the preferences path; the copyright notice is replaced by the MIT license line.
- **Preferences title**: Same size as foobar2000's own page titles.
- **foobar2000 SDK 2026-10-01**: Built against the current SDK.

### Fixed
- **Playing playlist marker**: The play icon and bold name stay on the playlist that is playing instead of following the selected one; they clear on stop and stay on pause (thanks @Scannou, #54).
- **Crash on restart after a repair**: foobar2000 could be reopened while the migration still held the database, logging "SQLite error" and segfaulting. The migration now runs on a staged copy and is swapped in by rename, so reopening foobar2000 while it works cannot disturb the live database.
- **Database growth**: cached rows are renamed in place instead of copied and deleted, so the file no longer doubles during a migration and no longer needs a VACUUM to give the space back.
- **Migration speed**: 29.1s down to 4.6s on a 2.35 GB / 157,781-row database, with a byte-identical result.
- **Faster restart after a repair**: The working copy is an instant APFS clone, a redundant second integrity check is gone, and foobar2000 reopens before the old file is deleted.
- **Reclaiming old bloat**: the staged copy is compacted when it is mostly free pages, so space lost to earlier versions is recovered instead of being permanent. Compacting a copy carries none of the risk that compacting the live database did.

### Added
- **`Scripts/volume_registry_prune.sh`**: Removes foobar2000 volume bookmarks for the music share that no live playlist or cached metadata uses; each stale bookmark is a way for the share to be mounted a second time. Dry run by default; refuses to write while foobar2000 runs.
- **Component details**: A "?" button next to the preferences title shows the component file, version and layout element names, ready to copy.

## [1.5.0] - 2026-08-26

Playlists on network drives broke on every remount: macOS assigns a fresh volume UUID and `mac-volume://` entries stop resolving. This release repairs that automatically and moves foobar2000's cached metadata along with it. It also carries the work developed as 1.4.0, which was never published.

### Added
- **Automatic Volume UUID Sync**: Repairs stale `mac-volume://` UUIDs in playlists after SMB/Tailscale remounts; runs at startup and on `/Volumes` changes. Off by default.
- **Volume self-heal**: Registers a mounted volume foobar2000 has no working bookmark for, then remaps the stale playlists. Off by default.
- **Metadb cache migration**: Moves cached metadata from the dead UUID to the live one after foobar2000 quits; backed up, transactional, verified and compacted.
- **Restart prompt**: Optional "Restart Now" after a repair. Off by default.
- **Finder file drop**: Drop files or folders onto a playlist node to append them (thanks @Scannou, #36).
- **FTH Theme Import**: Imports tree structure and tracks from old Windows foo_plorg themes, with Windows-to-macOS path mapping (developed as 1.4.0).
- **Corrupted Playlist Detection**: Finds and safely removes playlists foobar2000 cannot load, including ones that crash it (developed as 1.4.0).
- **`Scripts/metadb_cleanup.sh`**: Offline tool that reclaims metadb space left by dead-UUID metadata copies.

### Changed
- **Testable core**: Pure logic extracted into Foundation-only modules; 270 unit checks now gate every build.
- **Network Volumes off by default**: Power-user feature; opt in from Preferences.

### Fixed
- **Restart after repair**: No longer reopens foobar2000 while the database is being written, which caused "database is locked" and "metadb is corrupted" reports.
- **Concurrent migrations**: Only one migration runs per session; two were observed running at once.
- **Database growth**: Migrations now compact the file, which previously kept its largest-ever size permanently.
- **Migration safety**: Integrity-checked after migrating; the backup is restored on failure and removed on success.
- **Lower-case UUIDs**: Cached metadata could be deleted instead of migrated when a UUID was stored in lower case.
- **Volume path matching**: `/Volumes/music` and `/Volumes/music/` are now recognised as the same drive.
- **Config load failure**: No longer mistaken for an empty configuration, which could replace your saved folder tree.
- **Corrupted-playlist removal**: Backs files up before deleting; the quarantine list is no longer wiped when unreadable.
- **Malformed input crashes**: FTH files under 4 bytes, DeaDBeeF bad length fields, truncated YAML quotes, non-UTF-8 Vox names, and bad drag payloads.
- **Path traversal**: Crafted playlist paths can no longer escape their drive; manual remap validates the UUID first.
- **Import databases**: Vox and Strawberry libraries are opened read-only.
- **Repair Volume UUIDs window**: Closing it cancels cleanly, a backup failure re-enables it, and reopening reuses the existing window.
- **Backup pruning**: Locale-independent timestamps keep the newest backups on non-Gregorian calendars.
- **Delete-folder dialog**: Describes what actually happens to the playlists inside.
- **UTF-8 BOM**: Manual remap preserves it when rewriting playlist files.
- **Volume sync log**: Reports the real outcome instead of always claiming nothing to patch.
- **`/Volumes` monitor**: Coalesces event bursts into a single repair.
- **Build tooling**: Failed project regeneration aborts the build; compiler warnings are no longer filtered out.

### Known limitations
- **Self-heal minting**: Unproven in the field; the console states the outcome and a one-click prompt covers failure.
- **Duplicate mounts**: A share mounted under two addresses yields two volumes and two metadata copies; avoid mounting the same share twice at once.

### Documentation
- **Volume UUID research**: `../../docs/research/volume-uuid-instability-deep-research.md` covers macOS volume identity, foobar2000's storage and prior incidents.
- **Issue log**: Updated `../../docs/VOLUME_UUID_ISSUE.md`.

## [1.3.2] - 2025-01-15

### Added
- **Network Volume UUID Remapping**: Tool to repair orphaned playlist entries caused by network volume UUID changes
  - Scans playlists for mac-volume:// references and identifies orphaned UUIDs
  - Browse button detects current UUID for mounted volumes (including network shares)
  - Automatic backup before applying changes
  - Shows restart notification after successful remapping
  - Access via Plorg menu > Network Volume UUID Remapping

## [1.2.0] - 2025-12-30

### Added
- **Transparent Background Option**: Preference to toggle glass effect background
- New checkbox in Appearance section (requires restart to apply)

## [1.1.0] - 2025-12-28

### Added
- **Tree Lines Display**: Optional Windows Explorer-style tree connection lines
- New preference toggle in Appearance section to enable/disable tree lines
- Works best for single-level folder nesting

## [1.0.0] - 2025-12-22

### Initial Release
- Hierarchical playlist organization with folders
- Unlimited folder nesting depth
- Drag & drop to reorder playlists and folders
- Customizable node display formatting with title formatting syntax
- Auto-sync with foobar2000 playlist changes
- Human-readable YAML configuration storage
- Import/Export functionality for sharing configurations
- Path mapping for portable library configurations
- Native macOS UI (NSOutlineView)
- Dark mode support
