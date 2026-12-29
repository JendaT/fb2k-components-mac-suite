# Changelog — foo_jl_intake

All notable changes to the Intake component are documented here.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.0.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

---

## [Unreleased]

### Added
- **Row tints**: SimPlaylist rows of intake releases get a tint and icon by status: new, resolved, proposed, approved, placing, placed, rejected.
- **Review marker**: Resolved and proposed releases that need review show amber with a "needs review" tooltip (warning icon on resolved); new ones get the tooltip only.
- **Row tooltip**: Hovering an intake row shows its status, the target folder from the tier on, who assigned it with the confidence, or what is still missing.
- **Cannot be placed**: A release whose target can never be built (for example graded tier reject) now says "cannot be placed" in its tooltip and group badge; "slot pending" is kept for singles.
- **Group badge**: A group of one proposed or approved release shows the target collection and confidence; amber when it needs review or is below 0.6.
- **Title-formatting fields**: `%intake_status%`, `%intake_target%` and `%intake_collection%` for SimPlaylist columns and group patterns; changed playlist rows refresh at most once per second, only after a field was used.
- **Context actions**: Propose, Assign (to a candidate or any collection), Approve, Reject, Execute placement, Resume placement, Swap to library paths, Delete local copy, Refresh.
- **Assign then propose**: Assigning a resolved release to a collection also proposes it, so it is ready to approve.
- **Assign picker**: "Assign to other collection…" shows the list at once (Suggested, Recent, All collections) and filters it as you type, by any part of the name, ignoring case, accents and brackets.
- **Reject reasons**: The Reject sheet offers preset reasons (Already in library, Lower quality than library copy, Not wanted) or Other… for your own text; it starts on Already in library, then keeps the last choice until quit.
- **Background execute**: Execute and Resume keep running when foobar2000 quits and are picked up at the next start.
- **Execute follow-ups**: The Execute sheet offers to swap playlist rows to the library copies when the placement ends, then delete the local copies; swap is remembered, delete starts unticked each time; the choice also applies after a restart.
- **Quit before follow-ups**: Quitting foobar2000 after a placement ended but before its swap or delete ran logs one console line per run, so they can be done by hand.
- **Status bar**: SimPlaylist shows the running command at the bottom right, with the placement count, and its result for 10 seconds; a click lists running commands and those just ended.
- **Live updates**: Income folders are watched with FSEvents; a sidecar change or a finished command reloads the status.
- **Automatic scan**: New files in an income folder are scanned (`intake scan <income>`) 60 s after they stop arriving, one scan at a time; income folders on this Mac are also scanned once at startup; errors go to the console only.
- **Propose after scan**: Releases an automatic scan writes as resolved are proposed in the same run, also those that need review, followed by one reload.
- **Propose in chunks**: A propose of more than 4 releases (menu, after Assign, after a scan) runs 4 at a time, so a batch killed at the 15-minute cap loses only those 4; the status bar counts n/m.
- **Timeout tooltips**: Refresh clears tooltips left by a timeout or the 15-minute cap; real per-root errors stay until the status changes.
- **Short cap reason**: The status bar reads "Assign failed: hit the 15-min limit" (any action), "Propose failed: chunk 3 hit the 15-min limit" or "Scan failed: hit the 15-min limit" when the 15-minute cap stops a call, a propose in chunks or a scan; tooltips and the console keep the full reason.
- **Album busy**: A release another intake process is working on (`E_LOCKED`) shows "Album busy" in its tooltip and the console; the other releases of the command are not affected.
- **Income folder guard**: A release root that is an income folder itself (loose files at its top level) is ignored, so stray rows under the folder are not tinted or acted on.
- **Network shares**: `mac-volume://` rows match, also when a share is mounted twice; a stalled volume is skipped instead of blocking; rows with decomposed (accented) names away from every release skip Unicode normalisation.
- **Share links**: Rows kept under a local symlink to the music share (`file://<link>/...`, the plorg shadow link) match the share's releases; the link is read without touching the share.
- **Swap with share links**: A playlist that uses a share link gets library rows in the link form; a row whose link does not lead to the library copy is skipped.
- **Delete with share links**: Rows under a link that does not point at the mounted share count as unchecked, so "Swap, then delete" deletes nothing.
- **Bundled CLI**: Intake ships its command-line tool; no checkout or bun needed.
- **Preferences**: Tools > Intake sets the CLI, bun, rules folder, watched folders, share links, row colours, confirmations, automatic scan and log level, with a Status card, Test CLI and Reload now.
- **Preferences in cards**: Tools > Intake groups its settings in cards, in one to three columns as the window's width allows, each setting's name above its field.
- **Preferences hints**: Wrapping hints show every line; the bun hint keeps each path on one line.
- **Preferences Tab order**: Tab and Shift-Tab follow the cards in order, each field before its Browse…, instead of the Preferences window's on-screen order, also when the page is shown again after being hidden; other preferences pages keep their own Tab order.
- **Status card**: No empty space under Test CLI and Reload now until one of them reports.
- **Tag review**: "Review tags…" compares a release's tags with MusicBrainz, Discogs and the spelling list, and lets you pick or type values; Execute writes the picks into the library copies.
- **Edit library tags**: The same window for a placed album (also one cleaned up after placing) writes the picks into the library files at once, keeping their modification time; Undo… takes a write back.
- **Pick all better and Preview**: Pick all better fills the rows not picked yet; Preview… lists what would change, with the target folder.
- **Find intake record**: "Find intake record for this folder…" opens the tag window for an album moved after placing, also by its audio.
- **Interrupted tag write**: A tag write is never cut off, runs on when foobar2000 quits and is picked up at the next start; one that was interrupted shows "Finish the interrupted write".
- **Tags re-read**: The files a tag write changed are read again, so playlists show the new tags, also under share links and double mounts.
- **Tag writes in the status bar**: "Writing tags of Artist – Album…" and its result; a write that hangs shows its pid in the menu after 30 minutes.
- **Gentler stops**: A command that is stopped gets 10 seconds to finish its helpers (was 2).
- **Rules file unusable**: A broken rules file (`E_BAD_RULES`) reads "Rules file unusable", and at startup makes intake inactive with the reason in the tooltip.
- **Delete local copy**: The sheet lists the files intake would delete, other files included; when that takes over 10 s, it shows the album record's list until then (CLI 0.5.0).
- **Tooltip reasons**: The row tooltip says why a release needs review, and why it can't be placed (CLI 0.5.0).
- **Too low quality**: Propose and Assign are off for a release no library folder takes, and an automatic scan does not propose it (CLI 0.5.0).
- **Archives left**: An income folder is scanned again by itself when a scan leaves archives to unpack (CLI 0.5.0).
- **Updated releases**: The status bar and the console count releases a scan updated apart from new ones (CLI 0.5.0).
- **Scans that wait**: An automatic scan waits for a propose in chunks and for an open confirmation (CLI 0.5.0).
- **Library mapping**: Removed; the CLI reports Mac paths, so the prefix pair never applied.
- **Set Up Intake**: Preferences › Tools › Intake › Set Up… writes new rules (income folders, library, journal) with the CLI's `init`, points Intake at them and turns on the bundled CLI.
- **Collection maps**: The setup sheet or Build Maps… on the Rules card builds the genre and label maps from the library (`bootstrap`) until the first assignment or placement; other commands wait until it ends.
- **Requirements**: The Command-line tool card and the setup sheet list missing programs (beets, flac, 7-Zip, unar) and the Discogs token, from `intake doctor`.
- **No rules yet**: The Rules card says why Intake is inactive (no rules, folder not found, empty, no income folders) and offers Set Up… or Show in Finder.

### Fixed
- **Delete local copy**: Covers, booklets and other extra files stay in the income folder unless the library holds an identical copy.
- **Copy check**: Placing, resuming, deleting and library tag writes refuse a FLAC copy that was cut short.
- **Nested albums**: An album no longer takes the covers and cues of another album inside its folder.
- **Crash safety**: Sidecars and the genre map are replaced atomically, parallel runs keep each other's changes, and a resume never links to an older album's record.
- **Batches**: A file error on one album no longer stops the run or hides the albums already done.
- **Command line**: A mistyped, misplaced or incomplete option is refused before anything runs; `--help` and `--version` work; people get one line per album instead of raw JSON.
- **Settings files**: Wrong values in `structure.yaml`, `income.yaml` and `config.toml` are reported instead of silently dropped.
- **Lookups**: MusicBrainz retries take seconds instead of up to a minute, and an outage (beets older than 2.4) is no longer reported as "album not found".
- **Names and years**: A date tag of 0 is no longer the album's year; catalogue numbers, years and format blocks in folder names no longer end up in the artist, album or label.
- **Archives**: A corrupt or password-protected archive is unpacked once, not on every scan; two scans no longer unpack the same one.
- **Slow share**: The first load, a chunked propose, and the swap or delete after a placement are tried again when the status call times out.
- **Preferences**: Income folders show Found or Missing correctly after a mount, and an older command-line tool at your path is pointed out.


### Notes
- **Changes only through the CLI**: Reads sidecars and CLI output; music files and sidecars change only through the intake command-line tool.
- **Requirements**: macOS 13 and a SimPlaylist build with the row decorator API; the bundled CLI needs Apple silicon. Your own CLI must report schema 1; tag review needs CLI 0.4.0, the items marked CLI 0.5.0 need that.
- **Bundled CLI**: Off until you turn it on in the preferences; not yet checked in the app.
- **Tag review**: Not yet checked in the app.
- **CLI 0.5.0 items**: Not yet checked in the app.
- **Changes made on the NAS**: Need Refresh; FSEvents sees only changes made through this Mac.
- **Fields outside playlists**: Items in no playlist (library viewers) are not refreshed when a field value changes; `mac-volume://` rows need a volume foobar2000 resolves, and an older volume id gets values once SimPlaylist has shown one of its rows, also before a field was used.
- **Placement count on shares**: Moves only when file events report the sidecar changes; on a share without them (SMB untested) it stays at 0/n until Refresh or the run ends.
- **Automatic scan limits**: Files written into a network income folder by another machine start no scan; the CLI keeps a folder's sidecar once written, so tracks arriving after its scan are not added (CLI 0.5.0: except to a release still new); a scan stopped at the 15-minute cap is not repeated for that folder until restart.
