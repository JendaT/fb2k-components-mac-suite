# Shadow link for a network music share

## Why

foobar2000 macOS stores files on a mounted volume as `mac-volume://<UUID>/<path>`. For SMB shares macOS hands out the UUID at mount time, so the same share can collect many UUIDs, a second mount (`/Volumes/music-1`) and a second copy of its cached metadata. See [VOLUME_UUID_ISSUE.md](VOLUME_UUID_ISSUE.md).

The shadow link removes the volume from foobar2000's view. foobar2000 stores one fixed local path, `file:///Users/<user>/Music/NAS/music/<path>`, and `~/Music/NAS/music` is a symlink that a mount agent keeps pointing at wherever the share is mounted right now. A partial local mirror with the same relative paths can later be a second target, for places without the NAS.

## What foobar2000 does with a link path (tested 2026-10/11)

- Playlists, metadb rows, both metadb index tables and the Media Library root keep the `file://` link form across restarts. Nothing is rewritten back to `mac-volume://`. Handles are created from the link string.
- Re-pointing the link (atomic swap, see below) during playback is safe.
- Tags are re-read only for files whose mtime changed, so a mirror must keep mtimes (`rsync -a`).
- The Media Library ignores a live re-point and rescans at startup. Tracks missing from a partial mirror drop out of the library and come back when the share returns, without touching their metadb rows.
- If the link target does not exist at startup (share not mounted), the library drops every track under the link. The next start with the target present re-adds them (tested 2026-11-17: 10 tracks, then 0, then 10; metadb rows kept throughout). No link target avoids this, since an empty local folder empties the library just the same. So the agent points the link at the usual mount point while unmounted, and the share has to be mounted before foobar2000 starts to keep the library filled.

## Mount agent rule

Kept outside this repo, because it carries home-network addresses.

- Decide from the mount table only. Never stat or resolve a path inside an smbfs mount: a hung share would freeze the agent.
- Share mounted: point the link at the mount point (the preferred one when duplicates exist).
- Not mounted: point it at the usual mount point (`/Volumes/<share>`), so it works again the moment the share returns.
- Swap with `ln -sh` to a temporary name in the same folder, then `rename(2)`. Not `mv -h`: BSD `mv` stats the destination through the link first, which reaches into the share.
- Never replace something at the link path that is not a symlink.

## Mirror status field

`%plorg_mirror_status%` says per track whether its file is on the partial mirror SSD: `on SSD`, `not on SSD`, `SSD not connected` or `SSD indexing`. Tracks outside the share (other disks, streams, archive members, `mac-volume://` rows) get nothing, so `[%plorg_mirror_status%]` collapses. Turn it on under Preferences > Display > Playlist Organizer > Mirror SSD ("Show which tracks are on a mirror SSD"; off by default, and unticked the rest of the card is hidden and the field stays empty, with the settings kept), then:
- **SSD**: picked from the mounted local disks and saved by its volume UUID. It is matched by UUID only, never by mount point: when its name collides with the share's mount point it mounts as `/Volumes/<name> 1`.
- **Folder on the SSD**: the folder that holds the same files as the share folder, relative; empty means the disk root. Choose... opens a folder picker on the SSD and refuses folders elsewhere (links are resolved first).
- **Share folder**: the link, e.g. `~/Music/NAS/music`. The link's current target is accepted too (read with readlink, never a stat inside the share), so `file:///Volumes/<share>/...` rows map the same way.

How it decides:
- `<share folder>/<rel>` is on the SSD when `<SSD>/<folder>/<rel>` exists. Names compare ignoring case and Unicode composition, like exFAT. A present path counts; size and mtime are not compared.
- plorg lists the SSD in the background on connect, every 15 minutes, after a settings change and on "Rescan now". No live updates. Skipped: `@eaDir`, `#recycle`, `.Spotlight-V100`, `.fseventsd`, `.Trashes`, `.DS_Store`, `._*`. Nothing is written to the SSD or the share.
- Before each walk the root is checked: a local file system, mounted where DiskArbitration says, with the saved volume UUID. An unreadable folder fails the scan. A failed rescan keeps the previous answers; when the first scan of a mount fails, the field stays empty until a scan succeeds. Either way the preferences show the error.
- While the SSD is unplugged every share track reads `SSD not connected`. Nothing is kept from the last scan.
- After each change plorg refreshes the affected tracks in one `metadb_io::dispatch_refresh` call (playlists, Media Library, playing track), since SimPlaylist rebuilds its view on each one.

## Migration: `Scripts/shadow_link_migrate.py`

A one-time rewrite of an existing profile. Run it with foobar2000 quit.

```
shadow_link_migrate.py --dry-run --link ~/Music/NAS/music --from mac-volume://<UUID>/ [--from file:///other/prefix/]
shadow_link_migrate.py --apply   (same arguments) --backup-dir ~/Projects/Foobar2000-backups/daily
shadow_link_migrate.py --check   --link ~/Music/NAS/music --from mac-volume://<UUID>/ --share-name music
shadow_link_migrate.py --rollback ~/Projects/Foobar2000-backups/daily/shadow-link [--restore-config | --keep-config]
```

What it rewrites:
- **Playlists** (`playlists-v2.0/*.fplite`): the prefix at line start. The BOM and line endings are kept.
- **metadb**: `metadb.name` (`<subsong>+<location>`) and `filename` in every `metadb_index_*` table.
- **BPM beat grids** (index `4C2B7E91-…`): the key is md5(`<location>|<subsong>`) folded to 64 bits, so every rewritten row gets a new key, and its `_data` row moves with it. A grid never overwrites another one.
- **Play statistics** (index `C653739F-…`): keyed by track metadata, not path. Only `filename` changes.
- **Archives**: `unpack://<type>|<len>|<archive>|<inner>`. `<len>` counts UTF-8 bytes, verified on real rows with non-ASCII archive paths. It is recomputed at every nesting level.
- **Media Library root** (`library-v2.0/folders`): binary, u32 count, then u32 length + URL per root, then 4 trailing bytes. It is replaced by one root at the link.
- **Not touched**: config.sqlite (the volume registry; prune it separately with `volume_registry_prune.sh`), waveform caches, plorg's own state.

Backup:
- `--apply` needs `--backup-dir DIR`. There is no default folder. DIR must be outside the profile and outside the live profile, and on the profile's volume. It is created if missing.
- One DIR per profile. plorg's three backup scripts use different names inside it (`shadow-link/`, `metadb.sqlite`, `config.sqlite`), so they can share it. Two profiles must not share one: the second run would replace the first profile's backup.
- One backup only: `DIR/shadow-link/` (metadb, config.sqlite, library-v2.0, all playlists, sha256 manifest). Every `--apply` that changes something replaces it. A run with nothing to change keeps it.
- The new backup is built in `DIR/shadow-link.new/` and replaces the old one before the profile is first written. A failed backup leaves the old one. The next run cleans up after an interrupted one.
- Copies are APFS clones where the volume can clone. The free-space check still assumes full copies, because the rewrite unshares the blocks.
- Backups made by older versions inside the profile (`<profile>/shadow-link-backup-<ts>/`) can still be rolled back.

Safety:
- It refuses while foobar2000 runs on the live profile, while a process has another profile's metadb.sqlite open (lsof), while plorg's quit-time migrator is pending, or with a non-empty WAL or journal.
- Order: backup, stage everything, verify, re-check the guards and file fingerprints, then swap. A failed swap restores every item from the backup.
- Conflicts: when the link-form row already exists, it wins and the old row is deleted. Every conflict is reported.

Undo:
- `--rollback DIR/shadow-link` undoes the last `--apply` that changed something, and only that run. After a drift fold, the pre-migration state is gone.
- It restores metadb, the Media Library root and the playlists that run rewrote. Other playlists are left alone.
- It warns about anything changed since then (play counts, playlist edits) and moves the files it replaces to `DIR/pre-rollback/`, next to the backup. That folder replaces the one an earlier rollback left.
- It refuses while config.sqlite differs from the backup (for example after the registry prune) until you choose `--restore-config` or `--keep-config`.
- A renamed or moved profile can still be rolled back while its metadb is the one the migration swapped in.

## Drift

New `mac-volume://` paths appear whenever files are added straight from `/Volumes/<share>`: Finder drops, file dialogs, downloads written there. `--check` reports them, and an `--apply --from mac-volume://<new UUID>/` at the next quit folds them in under the same conflict rule. That fold replaces the backup, so `--rollback` then undoes the fold, not the migration.

### Preventing it: "Store share tracks through the link"

The shared option in `shared/jl_link_paths.h` (off by default, per component, with "Sync with other JL components") stores a component's own adds through the link folder:
- **Rewritten paths:** a POSIX or `file://` path at or below the link's target is rewritten, and so is a path below an alias of the target. An alias is another mount of the same share: the same mount source, or the same share name with the same capacity (`f_bsize * f_blocks`). This covers `/Volumes/music-1`, the same share mounted under a second server identity. Components are compared NFC but kept byte for byte, so NFD names survive.
- **`mac-volume://<id>/...` paths:** each volume ID is resolved once in the background with `g_get_native_path`, and an add never waits for it. A path whose ID isn't resolved yet stays as it is. Results are forgotten on every mount, unmount and settings change. Never resolve an ID whose bookmark names another server than the current mount: that is how foobar2000 itself mounted `music-1`.
- **Plorg (Preferences > Playlist Organizer > Adding files):** Finder drops onto a playlist, the Strawberry, DeaDBeeF and Vox imports, and Import from Old foo_plorg. Verified in the app on 2026-12-18. A file and a folder dropped from `/Volumes/music` were stored as `file://<link>/...` (60 of 60 tracks), with the same metadb handle as the library's link row and an NFD name intact.
- **Still drifts:** adds outside these paths, such as foobar2000's own Add Files and drops onto playlist views that don't have the option yet. `--check` and the fold above still catch them.
