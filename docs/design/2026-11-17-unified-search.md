# Unified search (master design phase C): the design to build

**Created**: 2026-11-17
**Status**: Adopted design (D276); corrections S15-S52 after SimPlaylist 2.0.0
**Reviewed**: 2026-12-14 by a fresh reviewer; findings applied (D458).
**Source**: main at simplaylist-v2.0.0 (8ebce19d)
**Related**: `docs/design/2026-10-30-sources-search-playlists.md` (master design, sections 6, 7, 12 and 13), `docs/design/2026-11-17-play-router-and-drag-contract.md` (the adoption doc: router, drag contract, and the briefs as sent), `shared/JLPlayRouterCore.h`, `knowledge_base/15_SHELL_READINESS.md`

This design began as a read-only sketch, checked against dev/simplaylist at 1198573e on 2026-11-17. It took the best parts of three proposals and checked the SDK and the main code points again. Nothing was written, built or launched for it. Corrections S15-S28 checked it again against simplaylist-v2.0.0.

`Dnnn` labels are SimPlaylist v2's decision numbers. Its decision log is not in the repo, so every decision cited here is stated in full in "Decisions this design rests on" below. `Sn` labels are this design's own corrections. Other labels (W, Z, K, N and R checks, P8-, P9- and U steps) are SimPlaylist v2's plan steps and checks; the text says what each one does where it matters.

**Tags:**
- **[verified]**: I read it in code or an SDK header (file:line).
- **[map]**: read by a mapping agent and spot-checked.
- **[measured]**: from DEVLOG or a probe report.
- **[inference]**: my reasoning.
- **[unverified]**: a sandbox step or a hands-on check still has to answer it.

**Paths** are repo-relative:
- SimPlaylist: `extensions/foo_jl_simplaylist_mac/`. Bare `src/...`, `Tests/...` and `Scripts/...` paths in SimPlaylist's sections are under it.
- TIDAL: `extensions/foo_jl_tidal_mac/`, on branch dev/tidal-integration.
- Cloud Streamer: `extensions/foo_jl_cloud_streamer_mac/`, on branch dev/cloud-streamer.
- plorg: `extensions/foo_jl_plorg_mac/`, on branch dev/plorg.
- SDK headers, named "SDK <file>" or by file name (`service.h`, `search_tools.h`, ...): `SDK-2026-10-01/foobar2000/SDK/`.

Line numbers are hints. Find code by name.

**Not on disk at 1198573e, when this was drafted** (all have landed by simplaylist-v2.0.0):
- `shared/jl_pasteboard.h` (W9) and W10. The P8 run was building them.
- W18's Browser measurement.
- The adoption doc (W19, which the P8 run didn't include).
- P9 (designed, not built).

---

## Corrections after 2.0.0 (S15-S52)

Checked against main at simplaylist-v2.0.0 (8ebce19d) on 2026-12-14 and adopted as D453. The design's fresh review the same day amended S16, S20-S24, S26 and S28 and added S29 (D458). S30 records U1-0's numbers and the user's answer to section 9 item 2 (D479), S31 the rules U1-2 chose where the design was open (D482), S32 U1-3's (D483), S33 U1-4's (D488), S34 U2-1's (D489, D490), S35 U2-2's and U2-3's (D492-D498), S36 the fresh review of S31-S35, the default engine and the shell's Search page (D499-D501, D503), S37 the user's hands-on change to Cmd+F and Cmd+Shift+F (D521, D522), S38 the shell's Search page renamed Browser (D539), S39 the 50k Show cap's removal (D545), S40 U3-1 as built: result sections, row verbs, track-row drags and the Local split (D524, D547-D559), S41 the rule for a main-thread pass while typing (D561; P1b's page-in stall, run23, D563), and S43 the user's hands-on of U3-1, approved before its code: back to the results, no removal from the Browser, the search mode (Preview or Instant), the settings' places, and going to an album or artist from any playlist (D564, D567, D569, D570, D571, D572, D574-D576). S42 is reserved for U3-2's exit. **They win over the body text they amend.** The body below reads as corrections S1-S14 left it (they are folded in; see "Folded corrections" at the end), apart from stale facts the review fixed in place, and U1-0's measurement text (5.5, 6, 7), brought in line with the trial as built at aba7a9b2. Where S15-S43 amend the body, the body has not been rewritten: read these first.

**S15 (wording): the base is simplaylist-v2.0.0.**
- The design is based on simplaylist-v2.0.0 (8ebce19d), not 1198573e.
- 4315d1f5, 670da404 and f550382b are reachable from no branch after the D445 rebase. The router and pasteboard headers are byte-identical between f550382b and 8ebce19d.
- Adopters take the shared headers by rebasing onto main at or after 8ebce19d, not by byte copies (amends S5, folded into section 8).
- In the adoption doc each `<sha>` reads "main at simplaylist-v2.0.0". Its "merge only after 2.0 is on main" condition is met.
- Section 7's rows "stale key never counts" and "router unchanged by the rename" were done in P9-1 (cf53b8df). `--browsing-hidden` stays in the classic set.

**S16 (blocking U2): how `jl_search` reaches the shell.**
- Since JL Shell 0.2.0 (D347), window mode ignores `pages=` and `sidebar=` unless the shell's Preferences preset is "From the layout line" (ShellPlan.cpp:86-100).
- Try JL Shell writes a bare `jl_shell`. The Playlist page choice is simplaylist or playlist only (ShellSettings.h).
- So section 2.4's "Nothing changes in the shell" no longer holds (nor section 0 item 1's "as the shell is today"). **The default Try JL Shell setup (bare `jl_shell`, window mode) can't host `jl_search`.** It reaches the shell only:
  - through window mode's "From the layout line" preset plus `pages=`. That preset drops the user's own preset, such as Waveform on top (ShellPlan.cpp ~:107), and forces the sidebar and inspector to show (~:91-92);
  - or through `jl_shell mode=tabs pages=jl_search`. That is a different shell mode, not the window mode Try JL Shell sets up.
- `jl_search jl_host=shell jl_slot=page` is not a way into the shell (struck, D458). It is a classic layout line that types the shell's parameters; nothing puts it inside JL Shell. Its form, as Scripts/layouts/shell-typed.txt, is a test layout that imitates the shell's parameters without the shell (OPEN_PATH_PROBE.md, layout templates).
- The U2 exit's shell row uses `mode=tabs` (as Scripts/layouts/shell-tabs.txt), plus the typed form (as shell-typed.txt) as that test layout.
- Whether JL Shell offers `jl_search` as a Playlist page choice (a shell release; Try JL Shell's drawing and card text follow) is a new question for the user, section 9 item 13.

**S17 (blocking U2, small): `get_name` is user-visible.**
- The shell titles a page tab with the element's `get_name` when its own table has no entry (JLShellPages.mm, JLShellHost.mm). It uses `get_guid` as the element's identity for its one-of-each rule.
- So `get_name` is user-visible: "Search" (amends section 2.1). The GUID is final from U2-1.

**S18 (blocking U2): the embedded Browser keeps its band.**
- `jl_chrome=none` hides a panel's band (PanelHostParams.mm, `showsBand`). Since P9-S it also takes the panel out of the status pill's candidates (StatusLineModel.h:349-357). The pill rule picks a role panel when no panel shows the active playlist.
- `jl_search` forwards at most `minimal` to its embedded Browser (amends section 2.2's `jl_chrome` row), so the band's texts (Browsing isn't available yet, Browsing is off, Browser · text, Save) stay.
- The U2 exit adds `--status --no-provider` (panel_hops 0) with search-browser.txt.

**S19 (blocking U2): sizing in the shell.**
- The shell pins every hosted root with Auto Layout at 999 (JLShellSlot.mm). A hosted child hugging above 500 can shrink the window (D381).
- The `jl_search` root follows `knowledge_base/15_SHELL_READINESS.md` section 1: no intrinsic size, hugging 1. No child, the search field included, sets the root's size.
- The U2 exit adds a shell resize check.

**S20 (blocking U2): the Preferences card.**
- Preferences is a fixed card table for 2, 3 and 4 columns (P10-D2; SimPlaylistPrefsPage.mm `kCardColumn`, `cardColumnsValid`). Try JL Shell is the last, wide card (P10-D4). Layout Lines is one playlist pop-up plus [Copy Line] for `guid:` binds, with no list of entries.
- "Browsing and Search" is the seventh column card, carrying the three Copy buttons. Six column cards plus Try JL Shell exist today (SimPlaylistPrefsPage.h).
  - `kColumnCardCount` goes from 6 to 7, every `kCardColumn` row gains the new card's column, and the prefs tests' copy of the table (Tests/SimPlaylistPrefsPageTests.mm) changes with them.
  - Its slot in each of the 2-, 3- and 4-column tables is after the existing column cards and before Try JL Shell (D458).
- Section 4.4's Layout Lines entry is dropped (and U2-2's).
- The prefs trial is re-run (3 and 4 columns, writes=0, cut=0).

**S21 (blocking U2): Show without a Browser panel (decided, D458).**
- Show still never activates the Browser (PlayRouterService.h:87-92). The hands-on finding behind D250 was that Show gives no visible feedback without a Browser panel.
- Show in Browser is offered only when a visible Browser panel exists in the process:
  - a SimPlaylist panel bound to `role:browser`, or a `jl_search`'s embedded Browser;
  - in a visible window, and not on a hidden shell page (pages are hidden, not destroyed: KB 15 section 3);
  - a `jl_search jl_browser=none` alone doesn't count.
- The condition is evaluated when a menu opens and when ⌥Return is pressed. With no such panel, the menu items are absent, and ⌥Return writes nothing and beeps (NSBeep).
- The way to get a Browser panel is the "Browsing and Search" card's [Copy Browser Panel Line] (S20).
- Built in U2-2, beside the `kBrowsingOffered` flip that brings Show back.
- New U2 exit row: with Browsing on and no visible Browser panel, the track menu has no Show item and ⌥Return writes nothing; with one, Show fills the Browser and that panel draws it.
- Section 4.3's "come back on their own" is amended to this condition.

**S22 (blocking U2): the 200k Show.**
- W18 landed and missed item 3: the 200k Show blocked main for 33.1 ms median against 16 ms (D304). W18b is in the backlog for this release.
- Section 9 item 10: U2 ships with the 50k cap and its strip text (D455).
- **Where the cap sits (D458):** in the host, as pure policy in `SearchSession`, after `resolve()` and before `showFound()`. Show takes the first 50,000 handles in the sort's order; the sort still runs on all N hits. The strip reads "Showing the first 50,000 of N".
- **W18b's slot (D458, amends D455's "before U3-3"):** after U2's hands-on and before U3-1, so U3's sections and streaming trials run on the final Browser list policy. The cap goes only when W18b's 200k block is under 16 ms.
- **Amended rows:** the U2 exit's Return-to-first-grouped-draw row (section 6), section 7's "Show is fast enough" row and section 11's "Bound-path Show at 200k" row read: measured at 10k and 50k; 200k only through W18's existing Browser trial; the cap goes only when W18b's 200k block is under 16 ms. The first two keep their p95 < 100 ms target at 10k warm. Their "50k and 200k reported" and the U2 exit's "W18's trial on the bound path if W18 hasn't landed" go.

**S23 (blocking U1): the badge's tooltip.**
- D432 (2026-12-07) added the quality badge's tooltip to the master design's old struct as `pfc::string8 quality_note`.
- Section 5.4 is the only draft: `jl_entity_view` gains `const char *badge_note; // the badge's tooltip, "" = none` (borrowed, as every view field).
- **Its place (D458):** right after `badge`, before `artwork`. Section 5.4's line `const char *isrc, *badge, *artwork;` becomes `const char *isrc, *badge, *badge_note, *artwork;`.
- Section 8.1's TIDAL mapper list ("Prepare" item 3) adds `badge_note`, from `mediaTags` (for example the Atmos note "Dolby Atmos mix on TIDAL. Plays here in stereo.").
- The master design's section 7 and 12 C point to section 5.4 plus S14 (S14 is folded into section 5.4 here).
- `shared/jl_status_api.h` (on main, hosted by 2.0) joins section 5.3's precedents.

**S24 (blocking U1): the classic reference.**
- The sandbox base moved to the shadow link, and labels recorded on the old base aren't references (D293). Reference shots are baseline plus p9s-ref-* (D357). Listops compare runs with the same launch count, as every launch adds a `file://YES` item (D292).
- Before U1-0 the classic reference is recorded from the 8ebce19d probe archive on the current base:
  - the classic, styles and roles sets;
  - listops at the same launch count;
  - the benchmark checksum, re-run (4419639474 expected);
  - 2.0's added trials (status --no-provider, prefs, welcome, shell_trial, decorated, fields).
- "Classic unchanged" in sections 6 and 7 means equal to that reference: the u-ref-* shot sets and listops recorded at 8ebce19d.
- The lines that said "listops = p4-base, shots 29/29" (the U2 exit's classic set in section 6, and section 7's "Classic untouched" row) now read "equal to the S24 reference" (D458). p4-base was recorded on the old base.

**S25 (wording): U0-2 was the adoption doc alone.**
- U0-2 is the adoption doc alone (120e0802).
- W19's other items never landed: SHELL_HOSTING has no jl_style row and its role row says Browsing is off; KB 09 (`knowledge_base/09_DRAG_AND_DROP.md`) has no entities section; KB 15 says jl_slot and jl_bind act on nothing yet.
- They join the backlog's "2.0 developer docs" and land by U2-4.

**S26 (wording, U3 scope): ⇧Return.**
- ⇧Return (Play Next) was deferred by K14 until TIDAL adopts the router. Return handles only ⌥ (SimPlaylistView.mm), and no Play Next exists.
- In 2.1's first cut the Browser's keys are the fork on play, Q, ⌥Return and ⌘Z. ⇧Return comes in U3 with K14's check, or is dropped.
- This also amends section 0 item 3 ("⇧Return plays next") and section 3.3's Browser row ("Play Next"): the Browser's keys are the ones above (D222's entry states K14's deferral, D458).

**S27 (wording): the classic recipe's format.**
- Section 2.4's classic recipe is written in the real layout format: indented lines under `splitter vertical style=thin`, as Scripts/layouts/role-pair.txt.

**S28 (wording): sizes.**
- The sandbox library is known: one small folder, 15 files, kept small on purpose so a launch doesn't rescan the share (D293). It is not the daily library, so U1-0's corpus (c) and Shape L can't speak for scale in the sandbox.
- Section 9 item 2 (as S12 left it) is amended in place: it is answered with the daily library's track count, which the orchestrator asks the user for together with U1-0's numbers (S29, D458).
- The installed 2.0.0 binary is 8,333,776 bytes.

**S29 (blocking U1-3 and U2-3; D458): the user stop before U1-3, and ⌘F's registry.**
- **The stop:** U1-3 builds the Local corpus, so it waits for the user's answer to section 9 item 2. The orchestrator stops after U1-0's report and asks for that answer with U1-0's numbers and the daily library's track count (S28). U1-1 and U1-2 don't depend on the corpus and go ahead meanwhile.
- **⌘F, decided now from KB 15 section 3:** the shell switches pages by hiding views, not destroying them. So section 2.5's window registry counts only visible controllers: a search controller whose view is in a window and not hidden. A `jl_search` on a hidden shell page doesn't count, and ⌘F then runs the core's search item. Built in U2-3, with `SimPlaylistMenuSearchTests` rows. Since S37 this is Cmd+Shift+F's rule, with the shell asked for its page first; Cmd+F finds in the panel's playlist.

**S30 (blocking U1-3; D479): U1-0's numbers, the build path and two search engines.**
- **Measured** (run u10-r3 of the trial as built at ddfa7e94, rebased since as 3c419882, 2026-12-15: 80,240 tracks in 41 playlists, the sandbox library's 10; machine load 15-18 on 18 cores, 6 of them performance cores) [measured]:
  - `create_index` is main-thread only on the Mac core 2.26: off main it hits a deliberate bugcheck (knowledge_base 03 section 13, 07 section 4.5). Its last release must be on main too [inference, from the disassembly].
  - The one-shot `create_index` on main returns in 1.5-2 ms because it is lazy: the first search then builds the index, 1.9 s app-cold and 2.7 s OS-cold.
  - `add_tracks` works off main on an index created empty on main: 20 chunks of 4,096, the longest 102 ms (off main), 654 ms in all, then a first search of 66 ms: 720 ms, under 1 s.
  - The same `add_tracks` slices on main take up to 39-122 ms, so slicing on main is out.
  - The snapshot on main: 105-117 ms at 80k, 13-14.5 ms per 10k, over 16 ms from about 11k tracks.
  - Keystrokes on the core's index: 1-2 characters 4-40 ms (the union's p95 32 and 39 ms); from the third, p50 72-83 ms at 10k (one pick kept about 113 hits throughout) and 52-66 ms at 50k; at 80k most ran past the 80 ms between keys, and the last key of each pick (the 12th character, never cut off) took p50 188 ms, p95 394 ms. The cost doesn't follow the hit count, and 50k ran faster than 10k. Whether the load inflated it is open. **The 30 ms target can't be met on the core's index.**
  - `flag_sort`: 747 ms over a plain search at 100k by the fit, and its order matched the pattern sort's keys but not track for track: off. `sort_by_format_v2` over all hits: 320-340 ms at 50k.
  - Shape P is worse than Shape U everywhere (73-84 ms at 1-2 characters, about 1 s at the last): out.
  - A custom index sees a tag edit. No quoting rule passes in the album query (backslash, bare, doubled). Abort latency p95 10.4 ms against the proposed 10 ms.
  - The library index was 10 tracks: unmeasured at scale.
- **The report's "Shape P" is the rule's flaw, not P's merit.** Section 6's exit rule ends "else P" without checking P. It now reads: "Shape U if (as before); else Shape P if P meets the same two targets; else undecided". The report script follows in U1-3's probe commit.
- **The user's answer to section 9 item 2 (D479):** the daily library holds tens of thousands of tracks, so the 80k figures apply. Shape U stays (Library plus every playlist), and both engines below are built, chosen by a setting.
- **The build (amends 5.5's "Off main, `create_index(snapshot, nullptr)`"):**
  - The snapshot is taken on main in slices: one playlist at a time, at most 8,192 tracks per run-loop turn (about 12 ms at 14.5 ms per 10k; a longer playlist is read in ranges through `bit_array_range`), the Library's `get_all_items` in one call first. That call's cost at the daily count is unmeasured; U1-3's trial logs it as `lib_items_ms`.
  - Deduplication runs off main on the task's own list.
  - The core engine: `create_index` over no tracks on main, then `add_tracks` off main in chunks of 4,096, checking the task's abort between chunks. The last reference to the index is released on main.
  - 5.5's dirty marking and rebuild rule stays for both engines (rebuild at a search start, at least 2 s after the last build). Keeping the index current with `add_tracks` / `remove_tracks` is a later step, if a rebuild is noticeable in use.
- **Two engines (new; amends 5.5's `search()` and `debounce_ms`, and U1-0's flag rules):**
  - **`core`, foobar2000's index:** as built above. Local's `debounce_ms` is 150, narrowing and `flag_sort` are off. Target: p95 within 0.6 s of the last key at N, the debounce included (the measured 394 ms plus 150 ms is 544 ms).
  - **`own`, SimPlaylist's text index** (`src/Core/TextIndex.{h,cpp}`, pure C++ with no SDK, tested):
    - Per track, one folded string of artist, album artist, album, title, composer, performer, genre and date, joined by a newline, which no typed word can contain. Folding is lowercase with diacritics removed (the Integration side folds through CoreFoundation; the core part takes folded UTF-8). The query is folded the same way.
    - A match is every whitespace-separated word found as a substring of that string. No quoting and no syntax.
    - Built off main from the snapshot through `get_info_ref`, which takes any thread (metadb_handle.h:109); about 100 bytes per track, about 8 MB at 80k [inference]. S48 adds a table of years, genres and BPM.
    - Per keystroke a linear scan, narrowed to the last hits while the text only grows. Debounce 0. Target: p95 < 30 ms at N and at the 100k fit [unverified until U1-3's trial].
    - Tag edits: a `metadb_io_callback_dynamic` (metadb_callbacks.h), registered while an element exists, marks the changed handles on main; the worker folds them again before the next search.
    - Its hits differ from the core's: the core's bare words search more fields than artist, album and title (U1-0's `# search_bare`, 20 of 24 words found more), and its exact field set is unknown.
  - **Syntax always goes to `core`:** text that `LocalQuery`'s syntax detection marks as a query (operators, `%field%`, SORT BY, and `artist:`-style prefixes, which it turns into clauses) runs on the core's index whatever the setting, so query syntax works with either engine.
  - **The setting:** "Search engine: foobar2000 / SimPlaylist (fast)" on the "Browsing and Search" card (S20), stored as SimPlaylist's config key `search_engine` (ConfigHelper.h; 0 `core`, 1 `own`). Changing it drops the other engine's index. The probe pins it per launch. The default is `core` until U1-3's trial has measured `own`; then the one that meets its target, the user deciding if both do.
  - **Order:** `own` returns hits in the snapshot's order; the order of the core's hits isn't known yet [unverified]. `resolve()` keeps 5.5's pattern sort, measured at 320-340 ms for 50k hits: off main, but it delays a large Show. U2's Show trial measures it end to end.
- **Album and artist ids (U3; amends 5.5 and U1-2):** with no quoting rule that passes, an id is the formatted `%album artist%|%album%` (or artist) value, and `resolve()` filters by comparing formatted values. It never builds query text from a value.
- **Abort:** the 10 ms target stays; U1-4's host trial measures it again.
- **U1-3 adds:** both engines and the setting; the `--search` trial gains the corpus `own` (the same picks, typed at the same 80 ms) and logs the snapshot's slices (`snap_slice_ms`, the longest per turn, target 16 ms) and `lib_items_ms`. It runs when the sandbox is free.
- **Amended rows:** 5.5's "Cost" line and section 7's "Keystroke target" read: `core` p95 within 0.6 s of the last key at N, the debounce included; `own` p95 < 30 ms at N and at the 100k fit. Section 7's "Local snapshot" row reads: the longest `snap_slice_ms` ≤ 16 ms. U1's exit row "Local through the host: p95 < 30 ms" applies to `own`. Section 9 item 2 is answered (D479). Section 11's U1-0 rows are answered here.

**S31 (U1-2 as built; D482): the rules the design left open.**
- **Syntax detection (5.5, U1-2):** a field reference (`%` then a non-space, a later `%`), an operator keyword standing alone in capitals (AND OR NOT HAS IS EQUAL GREATER LESS MISSING PRESENT DURING BEFORE AFTER SINCE), SORT then BY, ASCENDING or DESCENDING, or the whole text ALL. Capitals only, so "love is all" and "Not Fade Away" stay words. Syntax runs as typed; a prefix inside it isn't converted.
- **Prefixes:** the name in any case; the value is the rest of the token, a double-quoted run, or the next token when the token ends at the colon. A prefix with no value (mid-typing "artist:") is dropped, and text left with nothing is Empty. `year:` is `date HAS`. Every clause value is quoted (U1-0's `quoted_plain` passed with IS; with HAS it is unverified until U1-3's trial).
- **Words beside a prefix** become `"<the own index's eight fields>" HAS "w"` clauses: the core's own bare-word fields can't be named (S30), and the eight are the own engine's. Words alone still run as typed on the core.
- **A double quote inside a value or word** (no rule quotes it, U1-0) splits it into pieces, each its own clause or word: wider than the text, never narrower. The own index splits its words the same way.
- **`narrows(prev, next)`** works on folded words: every word of prev inside some word of next. It applies to the own index only; the core doesn't narrow (S30).
- **`albumQuery` and `artistQuery` are not built:** S30 made album and artist ids formatted values, so U1-2 has no query text to build for them; U3 compares formatted values.
- **`SearchSession`:** a source not ready isn't searched and its line shows the provider's reason, or a fallback; one that turns ready searches the text already typed. Lines the design didn't word: "<name> — searching…", "<name> — no matches", "<name> — stopped", "<name> — couldn't search", "<name> is loading…", "<name> needs setting up". Counts read "1,204 tracks, 12 albums", "10+ tracks" when the total is unknown at the limit. Playlists have no section in v1. `searchElementMatches` sits in `SearchElementPolicy.h`, which U2's ⌘F rule joins (Cmd+Shift+F's since S37).
- **`TextIndex`:** rows in the caller's order; one byte store with spans; a shorter text replaced in place, a longer one appended, compacted when the old bytes pass half the store; longest word first; abort every 4,096 rows and once at the end. Ad hoc at 100k synthetic rows (64 bytes each, load about 10): 0.3-2 ms per search, not a gate.

**S32 (U1-3 as built; D483): the source host and the Local provider.**
- **Local:** GUID `{0732080C-3AC9-4082-8CA7-0A7C7109481F}`, name "Local", capabilities resolve, query syntax and settings, tracks only, natural context the list. `debounce_ms` follows the engine setting (150 core, 0 own) and the host reads it at each keystroke; `jl_source_api.h`'s Threads comment now allows that (amended after U1-1's sha went out). Deadlines are the host's defaults. Settings opens the Media Library's preferences.
- **State:** loading ("Library is loading…") until the library is initialized; needs setup when the core engine is chosen and foobar2000's index service is missing, and "No Media Library folders" when a built corpus holds nothing. `get_state` never starts a build: the first search does.
- **The corpus (Shape U):** the library's `get_all_items` in one call, then every playlist at most 8,192 tracks a run-loop turn, the live role playlists left out; deduplicated off main in its own order (the first place a track has wins). Each engine is built on a corpus the first time a search needs it; changing the setting drops the corpus, and the next one has the new engine.
- **Freshness:** playlist items added, removed or replaced (not a role playlist's), playlists removed, and library adds, removes and initialization mark the corpus dirty; creation, reorder and rename don't. A search start rebuilds a dirty corpus at least 2 s after the last build began, with the engines the current one has; the current one serves until the new one has them. Tag edits reach the core's index by themselves (U1-0); the own index folds edited tracks again before its next search, even when that search was cancelled.
- **Searching:** one serial queue. The last hits are kept per corpus and engine: the same text again, and Return's resolve of it, take them. The core reruns a resolve only for a query's own SORT BY. Words that fold to nothing find nothing. A row is %title% (else the file name), %artist%, %album%, the length and the handle; its id is the path, with `#subsong` when there is one.
- **Resolve:** a query ref is sorted by the library selection's sort pattern (`sort_by_format_v2`), or by the query's own SORT BY on the core; an empty pattern keeps the search's order. Track refs become handles in order; one that can't is counted in the message.
- **The host:** providers are enumerated when the first session opens; one that declares no searchable kind is skipped. Local comes first, then the others by name, case ignored. A provider that throws is hidden until foobar2000 restarts. States are read at each keystroke, and every second while one isn't ready. The sources get the normalized text; the origin's label is the text as typed, trimmed and collapsed, its query the normalized text, its entity the provider's GUID. Return shows nothing from a source that isn't ready or can't resolve, and its outcome always comes a hop later. A Show's resolve has its provider's resolve deadline (60 s by default), then "<name> isn't answering". When the last session closes, Local's corpus goes.
- **Not yet:** the engine setting's control waits for U2's "Browsing and Search" card (S20); until then `search_engine` is a config key, 0 by default. U3's row verbs (play, queue, play next) come with U3.
- **The probe:** `search_engine` is pinned to 0 unless a plan pins it, and the census names it. `# search_idle enumerated= providers= builds= engine=` at quit shows whether anything of search ran.

**S33 (U1-4 as built; D488): the fake sources, the host trial and the status enum's name.**
- **The fake provider (5.5):** three, Fake A, B and C, not one: the storm needs a paged, a racy and a quick source at once, and the throw step a C++ and an Objective-C thrower beside one that keeps answering. They register from the launch's environment (`SPL_PROBE_FAKE_SOURCE=1`, `probe_sandbox.sh launch --fake-source`), not from a plan key: the core takes a component's services as it loads it, before any plan is read. Each follows the script the trial sets for a step: pages, hang, error, signed out, a late page after cancel, a C++ or an Objective-C throw. Probe build only.
- **The trial (`search_host`):** one session through the real host, Local first: warm, Local typed (the search trial's picks, a key every 80 ms), a storm of 300 keys 2 ms apart, a flood of 500 pages of 20 rows, a hang to the default 15 s deadline, two throws. The engine is pinned `own`, as S30 applies U1's "Local through the host" row to `own`; "at the largest corpus and at the fit" reads: at N, the run copy's corpus, and scaled to 100k in proportion to N, as S30's `own` row.
- **The host's record:** in a probe build the host records each task and every call in `jl_source_contract.h`'s form; the verdict runs `violations()` per provider with its kinds and the host's limit. Fake B's page after cancel is its script, the one violation allowed; Fake C's rows over the limit in the flood are expected, and the checker has to catch them.
- **Flood amends SearchSession (5.5):** `page()` takes rows up to the limit and drops the rest, and returns whether the page changed anything; the host redraws only then. Before, rows past the limit still counted and every page redrew.
- **Hang:** "isn't answering" is timed from the key to the line, and passes from the deadline to 500 ms past it; the step's longest main-thread pass is under 16 ms. The fake's `on_done(cancelled)` after the host's cancel comes once and isn't taken.
- **Abort latency:** reported against section 7's 10 ms, not judged (S30 kept the target).
- **Exit rows outside this trial:** "classic set and census unchanged" come from the classic reference run and every launch's census. "`# search_idle enumerated=0` on every classic launch" is a flag in every label's report: a launch with no `search_host` trial whose quit shows providers listed or a corpus built. The nm gates are OPEN_PATH_PROBE.md's, with a row for the fakes and the host's record; `posix_spawn` left that list, as the shared dependency gate imports it in every build.
- **The status enum is renamed (amends 5.4 and 8.1):** `jl_status` is `jl_source_status` and `jl_status_*` is `jl_source_*`, values unchanged. `jl_status_api.h`, released with 2.0, already defines `jl_status_failed`, so a file including both headers didn't compile, and the probe includes both. 8.1's "error codes → `jl_status`" reads `jl_source_status`. TIDAL and Cloud keep their own copies of the numbers (`ts_*`, `cs_*`), so neither breaks; the note with U1-1's sha names the rename.

**S34 (U2-1 as built; D489): the element's parameters, its strip and its Return.**
- **GUID (2.1):** `{27278802-A1B0-41B6-92EA-49B477F2474A}`, final from U2-1. The element's name is "Search" (S17).
- **jl_chrome (S18):** the element's `none` gives the embedded Browser `minimal`, so its band and the band's texts stay; `minimal` and `full` pass through. The strip's separator shows unless `none`. `jl_style`, `jl_host` and `jl_slot` pass to the embedded Browser; a `jl_bind` on a `jl_search` line is ignored (the Browser is always `role:browser`).
- **The embedded Browser counts as a panel:** it gets its own instantiate mark, so the census sees one more SimPlaylist panel in a layout with `jl_search`.
- **Strip (3.5):** the host's visible lines, then at most one notice saying what the last Return came to, each line with an optional button. On an empty field: "Type to search. Return shows everything in the Browser." Any typed change clears the notice.
- **Return (3.3):** an empty or blank field does nothing. With Browsing off, until U2-2's prompt, the notice is "Browsing isn't available yet" with no button, and nothing is resolved. Shown: the Browser playlist's focus moves to its first item and the embedded Browser takes first responder; a capped Show's text is the notice. Refused while Browsing is on (the router found the Browser playlist locked or missing): "The Browser playlist couldn't take the results". A keystroke that leaves the normalized query unchanged (a trailing space) keeps the Show and its outcome, as the host does.
- **Keys:** Esc with text clears it; Esc on an empty field, and Down, focus the embedded Browser.
- **`jl_browser=none` (S21 prepared):** after a Show with no visible Browser panel in the process (a `role:browser` panel in a visible window, not hidden): "Results went to the Browser playlist. This layout has no Browser panel." with [Copy Browser Panel Line].
- **The trial (`search_flow`, D490) reads U2's exit rows so:** "strip counts equal to the index's hits" is checked at each typed pick's end, once Local's last search has ended, against a reference index the trial builds over Local's corpus with the pinned engine. "p95 < 100 ms at 10k hits warm" uses the two candidates nearest 10k alternating, 2 warm-up and 10 timed, from the Return to the first grouped draw after the Show's flush; 50k and the largest available are reported. "Exactly one undo point" is one Cmd+Z going back exactly one Show. The driver's three launches: search-browser.txt with Browsing on and off, search-split.txt on. The legacy-key seed and the prompt's button wait for U2-2.

**S35 (U2-2 and U2-3 as built; D492-D498): the turn-on points, Show in Browser's panel rule and Cmd+F.**
- **The card (4.2, D492):** "Browsing and Search" is the seventh column card, built last and placed in the shortest column: 2 columns right, 3 columns under Behavior, 4 columns under Layout Lines. In order: D210's checkbox and note, the "Search engine" pop-up (foobar2000 / SimPlaylist (fast)) with a hint that field syntax always uses foobar2000's, then "Panel lines" with a hint and the three Copy buttons at one width. The engine pop-up is a Preferences control row (`search_engine`, 25 rows); the checkbox isn't, as it writes the suite key.
- **The prompt (3.2, D493):** a strip line whose text wraps over the width, with [Not Now] [Turn On Browsing] on a row under it at the right. [Turn On Browsing] writes what the card writes (`storeBrowsingMode(1)`); once the router has applied it, the same Return goes on if the field still holds that text. [Not Now] only clears the prompt; the next Return with Browsing off asks again. The words are in `Core/BrowsingPrefs.h`.
- **S21 as built (D494):** one process-wide test, `SimPlaylistVisibleBrowserPanelExists()`, read when the track menu opens and at Option+Return. Without such a panel the menu has no Show in Browser, and Option+Return is still taken (it doesn't play) and beeps.
- **Cmd+F (2.5, U2-3, D498; amends S31's last clause and 2.3's "pure Core" list: the rule is in a UI header, tested by `SimPlaylistMenuSearchTests`):** `searchKeyAction` and a weak registry of `jl_search` elements live in `SimPlaylistMenuSearch.h`. An element counts in a window while its view is in it, the window is visible and nothing on the way up is hidden. A panel's Cmd+F asks the registry first; the element's root takes Cmd+F while the focus is inside it, its field included. **Amended by S37:** the rule is Cmd+Shift+F's (`searchPageStep`), a panel's Cmd+F finds in its playlist, and the element's root takes Cmd+F only in its field.
- **The trials (D495-D497):** `search_flow` mode 0 adds `turn_on` (of the click's config writes the switch is the one setting, written once; the router's owner keys for the Browser it makes are its own record and a panel's scroll anchor for the playlist it now shows is view state, both counted apart since the first runs in the host, D512; the Browser made at the click, the Return shown into it, no Now Playing yet) and its fork's `np_made` (Now Playing made by the first Play). `turn_on` replaces section 6's mode-0 `prepare-run --clear-roles` (D497): the step asserts the first-use state (no switch, Browser or Now Playing before the click), so a base holding role playlists fails it instead of being cleaned. `search_host` leaves a key that doesn't change the normalized query out of the p95, and its storm script stays within the limit. `--browsing-hidden` stays in the classic set: with `build_offered=1` both bands must show [Turn On…]; the `new` run becomes a negative control like `offered-new`.

**S36 (2026-12-17; D499-D501, D503): the review of S31-S35, the default engine and the shell's Search page.**
- **Default engine (amends S30's default and S32's "0 by default" and "pinned to 0"; D499):** both engines met their targets in U1-3's trial (`own` p95 9.1 ms at 80k; the core's last key 446 ms plus the 150 ms debounce, 596 ms against 600) and the user chose `own`: `kDefaultSearchEngine` is 1, and the probe pins 1 unless a plan pins it.
- **The review (D500):** a fresh review of S31-S35 against the code found no blockers, 4 important and 9 minor issues. Fixed:
  - **Local's empty corpus (S32, State):** "No Media Library folders" only while the corpus is clean. Once a library or playlist change marks it dirty, Local reads ready and the next search rebuilds it; a rebuild still empty says so again. Before, a user who added a folder through [Set Up…] stayed stuck until the element closed.
  - **S21 in the router trial:** launch 1 (base's layout, no Browser panel) sent Option+Return and wanted a Show, which S21 refuses. Its `key_show` now checks the no-panel half (no Show in Browser in the menu, the key taken, nothing shown, played or written). Launch 2 moves to `role-trio.txt` (role-pair's two role panels and a plain one) and adds `key_show` with the panel in view, the Show as W16 wanted. Together they are S21's exit row.
  - **A kept Show and the focus (S34, Return):** a Show that ends after more keys reached the field (a trailing space keeps it) leaves the focus in the field. In the Browser, Space would play and Q queue.
  - **The empty-field hint (S34, Strip; 3.5):** "Type to search. Return shows the results in the Browser." An empty Return still does nothing.
  - **Visible (S21, Cmd+F):** a panel or element counts only while some of it isn't clipped away, so a pane collapsed to no size takes neither Cmd+F nor a Show. (Cmd+Shift+F since S37.)
  - **Cmd+F's registry (S35):** kept in registration order, a weak `NSPointerArray`. A hash table picked between two elements in one window at random. (Cmd+Shift+F's since S37.)
  - Stale comments and docs that still said Browsing was hidden.
- **Recorded, not changed (D500):**
  - **Quoted text (amends S30's "no quoting" and S31):** a double-quoted run stays one word with its spaces, a phrase, on both engines.
  - **Syntax under `own` (S32):** text with syntax or a prefix runs on the core with `own`'s debounce of 0, so each key starts a core search the next key aborts (about 10 ms). CPU only: the provider can't see the text when the host asks for `debounce_ms`. Left for U3.
  - **Source order (S32 against 3.2):** 3.2's table of known sources (TIDAL, Mixcloud, SoundCloud) comes with U3; until then Local, then the others by name.
- **The shell's Search page (section 9 item 13, answered yes; D501, D503):** JL Shell's Playlist page gets a third choice, "SimPlaylist with Search". Its pages are then Playlist, Search (`jl_search`) and Now Playing. Search in place of the playlist would leave the shell no page that shows the active playlist, and with Browsing off nothing but the prompt. Search comes second, not first as 2.4's layout-line recipe has it: the shell doesn't remember its selected page, so it opens on the first at every launch (D503). The default stays SimPlaylist, so Try JL Shell's drawing and card text don't change. While the Playlist page shows, the Search page's Browser is hidden, so Show in Browser isn't offered there (S21). It is a shell release, with or after SimPlaylist 2.1; its plan was reviewed before building (D503).

**S37 (2026-12-18, the user's hands-on; D521, D522): Cmd+F finds in the panel's playlist, Cmd+Shift+F goes to the search field.**
- **Cmd+F (H4):** in any SimPlaylist panel, the embedded Browser included, Cmd+F opens a find bar at the panel's top with "n of m". Typing marks the matching rows with a find highlight, not the selection, and brings the first into view. The match is the own engine's: `searchFold`, the own index's eight fields, every word a substring, a quoted run one word (`Core/PlaylistFind.h`). Return and Cmd+G go to the next match, Shift+Return and Cmd+Shift+G to the previous one, both wrapping. Esc closes the bar and selects and focuses the current match; Done closes it alone. No row is hidden, so selection, Delete, drag, reorder, undo and grouping work as without it. An edit of the playlist while the bar is open searches it again. Inside `jl_search`'s own field Cmd+F still selects the field's text.
- **Cmd+Shift+F (H5):** takes over the old Cmd+F rule (2.5, S29, S35), through one local key monitor in a window with a SimPlaylist panel or a `jl_search`, whatever has the focus: the window's visible `jl_search` field, its text selected; else a `JLSearchPageRequest` notification (`shared/jl_search_page.h`, the object the window), which the shell answers by showing its `jl_search` page, and the field tried again on the next run-loop turn; else the core's search item. The probe's M8 step lists any main-menu item with Cmd+Shift+F (or Cmd+Option+F, the fallback chord) as its key.
- **Classic change, said openly:** Cmd+F in a SimPlaylist panel no longer opens foobar2000's search dialog, for classic users too. The dialog stays in its menu, and Cmd+Shift+F runs it when the window has no `jl_search`. This amends 2.5, 2.6, 3.3 and 4.4's "Menus and Cmd+F behave as today".

**S38 (2026-12-18, the user's hands-on S1, S2, S5; D539): JL Shell's Search page is called Browser.**
- **Name:** JL Shell titles its `jl_search` page "Browser" and the Playlist page's third choice "SimPlaylist with Browser". Stored values (`playlist_element=jl_search`) and the element name are unchanged. This amends S36's page and choice names.
- **Shell behaviour around it (shell side, `dev/shell-search`):** the visualization pane's fold is kept per page in layouts with a Browser page, the Browser page starting folded (S2); with Browsing on, activating the Browser playlist shows the Browser page and activating another while it shows goes to the Playlist page (S5).

**S39 (2026-12-18, W18b; D545): the 50k Show cap is gone.**
- **Why:** W18b met p7-design section 6's item 3 at 200k, with the role band's reads counted in the gate: the longest block of the panel's work on main was 6.5 ms median, 6.6 highest, against 16 ms (label w18b1). D455 removes the cap once that holds.
- **What changes:** a Show puts every hit in the Browser. `SearchSession`'s `kShowCap`, `showCount` and `showCapText` are gone, and the host passes the resolved list to `showFound` as it is. The strip says nothing after a Show; no "Showing the first 50,000 of N".
- **Amended:** S22's second and third bullets, section 9 item 10's cap and where the cap sits (D455, D458); section 9 item 10 itself (now: no cap); and S34's "a capped Show's text is the notice" (its Return bullet). S22's other bullets stand as history.
- **Probe:** the search flow's Show expects the Browser's count to equal the hits and the strip's line to be Local's (`strip_ok`, in place of `capped` and `cap_ok`).

**S40 (2026-12-19, U3-1 as built; D524, D547-D559): result sections, row verbs, track-row drags and the Local split.**
U3-1's plan labels its drift-check rows D1-D27. Those are the plan's own labels, not v2's decision numbers, and the plan isn't in the repo, so each is stated here in full and cited as "plan D5"; D547-D559 are the decisions that settled or accepted them. S40 amends 2.3's layout and lists, 3.2's screen 2 and U3 additions, 3.3's U3 rows, 5.5's Local kinds, ids and grouping, and U3-1's step, and S26, S32 and S35-S37 where named below.
- **Numbers (run14-run21, 80k tracks; D551-D559):** the own engine's keystroke p95 9.2-10.0 ms from P1 on, 6.96 on the baseline (12.5 at most scaled to 100k), against 30; the core's last-key p95 452-465 ms against 600; Return to the first grouped draw p95 59.9-89.9 ms against 100; a container Show about 105 ms to its outcome. The sections step's longest main pass is typically about 13.5 ms against 16: a thin margin before U3-2 adds streaming sources. Load alone put 2 of 50 picks over 16 ms (run21, on P5), so an outlier is read through the CPU fields before code is blamed (D559; OPEN_PATH_PROBE.md's search flow trial). The per-part figures are in the DEVLOG's "2026-12-19: Result sections, row verbs, drags and the Local split (U3-1)".
- **The core engine's Hang row (amends S36's "both engines met their targets": the keystroke targets):** under `--engine core` the host trial's hang step has a main pass of 20-30 ms against S33's 16 ms, as foobar2000's index build finishes during the step. It predates U3-1 (20.28 ms on the baseline) and is the one failure allowed under core (D551, D552; in BACKLOG). The own engine passes it.
- **Sections (2.3; plan D7; D547 answer 3):** design item 12 is built as sections that cover the Browser while typing. A new SDK-free view, `JLSearchResultsView`, lies over the embedded Browser's frame as a later sibling. The strip keeps its lines above it. One `drawRect:` draws the session's layout, with no subview per row. A row shows title, subtitle · detail, the duration at the right, and a badge with its note as tooltip (S23); no artwork.
- **2.3's lists:** the SDK-free views add `JLSearchResultsView`; the pure Core adds `CorpusDedup.h`, `LocalGroups.h`, `LocalScope.h`, `SearchRowVerbs.h` and `resultsShown` (in `SearchElementPolicy.h`).
- **Layout rule (3.2, `SearchSession::layout`; D551):**
  - Per visible source, the sections of the kinds it declares: Tracks (4 slots, mixes too), Albums (3), Artists (3). Playlists have no section. A source header line shows only when more than one source does (the split below).
  - "Show all (N)" follows for a source that declares tracks, N the track total, or the rows with "+" when the total is unknown. It is a placeholder until the count comes.
  - While a source waits or searches, every slot shows: filled, stale or a grey placeholder.
  - Once it ends, only its filled slots show, and an empty section goes, as does Show all with no hits. If a later source has drawn rows for this text by then, every slot stays, unfilled ones and Show all blank, so no drawn row moves. Which way it goes is decided at the source's end (D551).
  - The session keeps a copy of each source's rows, at most 10 per kind (`RowData`); the host keeps their handles.
- **Cover (2.3; plan D6, D8; D548):**
  - Every Return outcome dismisses the text: Shown, no matches or failed. So does a row's Show. Browsing's prompt is not an outcome. An edit that changes the text clears the dismissal.
  - The results show while the text is not empty, isn't the dismissed text, the focus is in the field or the rows, and something is to show (`resultsShown`).
  - While they show, the embedded Browser's root has `alphaValue` 0, never hidden, so S21, the status pill and the kind styles read as before.
  - The results view takes the panels' background rule (`panelBackground`): filled where a panel fills (Glass off, or Reduce Transparency), its own glass under Glass (the Browser's glass is at alpha 0 with the Browser), nothing under the shell. Plan D8 said nothing under Glass.
  - With `jl_browser=none` the results take the element's space under the strip and cover nothing.
  - Esc clears the text, which uncovers. ↓ no longer uncovers. With every source done and nothing to show, nothing covers.
- **Clipping (found on the way, run18; D557):** the results view sets `clipsToBounds`. From macOS 14 a view doesn't clip unless told, and with Glass off its fill drew over the field and the strip. The flow trial's "Field and strip drawn" check now holds it.
- **Accessibility and drops (D554):** the rows are a list, each usable row an element labelled "title, subtitle, section". While covered, the element's root leaves the Browser's subtree out of its `accessibilityChildren`; an Accessibility Inspector check by hand is still owed. The results view registers the panel's drag types and refuses them, so nothing drops into the hidden Browser. VoiceOver is checked in hands-on only.
- **Keys (3.3; plan D5, D9, D15, D22; D547, D549):**
  - Field ↓: the first usable row while the results show; with none yet (placeholders or stale rows only), the field keeps focus. Otherwise the Browser, as S34.
  - No ↑/↓ mark-moving in the field (amends 3.2 screen 2).
  - In the rows, ↑/↓ move over usable rows. ↑ on the first row and Esc go back to the field, text kept.
  - The ↵ mark follows the focused row's source. A click on a source's strip line, or on its header in the results, marks it.
  - Cmd+F in the rows focuses the field, text selected. This widens S35's rule, as S37 amended it, from "only in its field" to the field and the rows. Cmd+Shift+F is unchanged.
  - Return and double-click: a track row plays its section's loaded rows (at most 10) from that row, in the provider's natural context (Single: that row alone; D547 answer 2). An album or artist row shows its tracks in the Browser.
  - ⌥Return: a track row shows its section's loaded tracks in the Browser. An album or artist row shows the container, as Return does (plan D22).
  - Q queues the track, or the container's tracks.
  - ⇧Return acts as Return, as Shift does in the Browser (plan D9; D548, D549). This replaces 3.3's "⇧Return Play Next" for rows.
  - Show all (N): Return or a double-click is Return in the field for its source.
- **Play Next is not built (plan D9; D548):** no `playNextFound`. Play Next for result rows and Browser panels together is a later item, past U3-1. This amends S32's "U3's row verbs (play, queue, play next) come with U3", section 6's U1-3 list, and S26's "⇧Return comes in U3" for the Browser too.
- **Verbs (`Core/SearchRowVerbs.h`, `rowVerbPlan`; D556):**
  - The router service gains `playFound(tracks, start, show, single)` and `queueFound(tracks)`, in SimPlaylist types (D218). `playFound` sets the fork marks, as a Browser play does.
  - Rows with handles (Local's) use them; others go through `resolve()` as track refs, in order. A session runs one resolve at a time: the next verb, Return or key cancels a running one.
  - After a row Show, focus goes to the Browser's first item and the results uncover. After Play or Queue, focus stays.
  - With Browsing off any verb shows Browsing's prompt, and nothing is resolved or written. [Turn On Browsing] replays that verb if the text and the row are unchanged.
  - A row Show with no visible Browser panel shows S34's notice with [Copy Browser Panel Line] (plan D23).
- **Container label (5.5's origin; D547):** a container Show's `entity` is `"{guid}/album/<id>"` (or `/artist/`), its `query` the normalized text, as S32's, and its `label` the row's title, so the band reads "Browser · A Love Supreme".
- **Stale rows (3.2; plan D21, a departure from "placeholders hold the slots"; D548):** a new text keeps each source's rows, dimmed in their slots, until that source's first page or end for the new text, so no placeholders flash at each key. Stale rows are inert: no focus, selection, verb or drag; ↓ skips them; a click does nothing. Their handles are gone, which is why inert is safe. A focused row that turns stale sends focus to the field.
- **Local albums and artists (5.5; plan D2, D3, D24, D25; D548, D553):**
  - Kinds: track, album, artist. The strip reads "Local — 1,204 tracks, 12 albums, 7 artists".
  - Two hops: the track page (exact total, up to 10 rows) first. Then the search queue groups the first 2,000 hits, and a second hop delivers the album page, the artist page and `on_done`. With no hits, hop 1 carries `on_done`. S30's targets are judged at the track page. Album and artist slots stay placeholders until hop 2.
  - One script per hit, `[%album artist%]$char(31)[%album%]$char(31)[%artist%]$char(31)[$year(%date%)]`, the abort checked every 256 hits. An album's key is `%album artist%|%album%`.
  - The artist key is `%artist%`, not `%album artist%` (D547), so a compilation hit makes no "Various Artists" row. A track with no album joins no album row, one with no artist no artist row.
  - Groups are ordered by hit count, ties by first appearance.
  - Ids are the formatted keys (S30), not `LocalQuery::albumQuery` or `artistQuery` strings. A container resolve formats the current Build's tracks with the same script on the search queue, keeps the equal keys, sorts by the library selection pattern, and checks the abort every 4,096 tracks.
  - Counts are exact when the window held every hit. Otherwise they are unknown, and a host-side `Source::unknownIsPartial` (Local only, not in `jl_source_api.h`) prints the rows with "+" at any count: "10,000 tracks, 7+ albums, 10+ artists". Other providers keep S31.
  - Known limits, accepted for v1: a `|` inside a field can merge two albums; a multi-value artist is one row ("A, B").
- **Syntax debounce (S36's leftover; plan D11; D551):** while syntax is typed, the session waits a source's `syntaxDebounceMs`. Local's is 150 ms, so the own engine no longer starts a core search at every key.
- **Source order (3.2; plan D10; amends S36's "comes with U3"):** no table of known GUIDs yet: Local first, then by name. The table comes when an adopter mints its GUID.
- **Track-row drags (U3-1's step; plan D26; D548, D557):**
  - One item, as a one-track panel drag, by the panel's rule (`dragNativePath`, `dragOfferForTrack`): a file URL, with NSURL's own types, when the file is on a local volume and there with nothing behind it; a promise through `dragPromise(…, nil)` for anything else (every mac-volume track, a link, a share); no file for a missing local file, so the item carries entities only, as the panel's does. A remote location the panel allows gets `kEntities`, `public.url` and plain text.
  - The item adds `jl_pb::kEntities` with one entity whose `src` is the provider's GUID.
  - Copy only, in and outside the app, whatever `drag_to_finder_move` says. Album, artist and stale rows don't drag.
  - Unlike the panel, which withdraws its promises when a drag ends, a result drag's promise stays on the drag pasteboard. It is one track, so the cost is small: at quit AppKit may read it, a stat and the resolver's wait. Found in review (D557); left as is.
  - Playlist Organizer is untested: the sandbox never loads it.
- **Local split, H7 (plan D12, D17, D27; D524, D547 answer 1, D548, D558, D559):**
  - A test setting, `search_split_local`, 0 by default (D524), in Release builds (D548). Its switch is "Split Local Results (Test)" in the strip's new right-click menu, in `jl_search` only. It is not on the Preferences card, which classic users see (D547 answer 1).
  - With it on, the host lists Local as two sources, "Library" then "Elsewhere" (host labels; `get_name` stays "Local"), each with its own count, sections, Show all and Return.
  - The key is read when a session opens. On a change the element opens a new session and sets its text before the old one closes, so the corpus stays. The old session's running Show or verb, its notice and a pending [Turn On Browsing] replay go with it. The focused row and the selection are dropped, and focus in the rows goes to the field (D559).
  - Scope rule (`Core/LocalScope.h`): the corpus is the library first, then the playlists, deduplicated by `CorpusDedup` (the first place wins; two Unicode forms of a path are one track). Rows before the library's end are Library, the rest Elsewhere.
  - Scope entry points in `LocalSearch.h`: `localSearch(query, sink, scope)` and `localResolve(refs, count, notify, scope)`. The service's own `search` and `resolve` use All. No `jl_source_api.h` change.
  - The scope filters after the search: the own engine by row, the core through a handle-to-row map the first scoped search on a Build makes on the search queue (no cost with the split off). The last hits stay unscoped, so the other scope's search of the same text reuses them. A container resolves within its scope.
  - Path aliases (plan D27; D548): a library file reached through another path (a link, `/Volumes/...` against `mac-volume://`, another letter case) counts as Elsewhere. The menu item's tooltip says so: "Splits Local into Library and Elsewhere (tracks only playlists hold). A library file reached through another path, such as a link or a /Volumes path, counts as Elsewhere."
- **Also fixed on the way (D554, D556):** `SearchSession::nextWake` takes `now` and no longer offers a "still searching" time already past. With a deadline over 15 s it spun the main queue from 15 s to the deadline (from U1; a 30 s deadline test holds it). A search now expires past its deadline, not at it: the host's clock is whole milliseconds, floored, so "isn't answering" came up to 1 ms early (14999.77 ms in u31p2's host run). The Hang check keeps its strict edge.
- **Unchanged:** classic users (no `jl_search`), `jl_source_api.h`, S26's keys in the Browser, S37's Cmd+F and Cmd+Shift+F in panels and the field, no Show cap (S39). No setting turns the sections off (plan D16).
- **Noted in review, not fixed (D556, D557):** a large container's queue loop runs on main; `act()` throwing inside `on_resolved` leaves the spinner; a location and subsong held twice in a section plays from the first; the drag promise above.
- **Probe (D550, D559):** the host trial's core gate (`--engine core`, `started=`, `track_ms=`) and `--split-local`; the flow trial's sections, focus, no-match, verb, row-drag, PNG and split steps over five launches. The probe pins `search_split_local` to 0 unless a plan pins it, as it does the engine (S32, S36). See OPEN_PATH_PROBE.md's search sections.

**S41 (2026-12-19, U3-2 P1 and P1b; D561, D563): a main-thread pass while typing is judged on its CPU and its waits.**
S41 amends the 16 ms pass rule U3-1's "Sections while typing" took from S33's Hang rule (S40's Numbers bullet) and
OPEN_PATH_PROBE.md's sections check. U3-2's "Sections while streaming" takes the same rule. S33's Hang rule is unchanged.
- **Why:** the rule judged a pass's wall time against 16 ms. A typical pick's longest pass reads about 13.5 ms by the
  clock, and load alone failed it: run22's 16.12 ms with 12.48 ms of CPU, and its rerun's 17.07 ms with 3.81 ms of CPU.
  The main thread can wait on a lock a worker holds, rarely: the shutdown gate's mutex, a task's abort mutex and the
  core's abort registry. So time off the CPU can't simply be dropped.
- **The rule:** each pass's CPU time, less the probe's own, plus its waits, under 16 ms. Its waits are the larger of the
  main thread's blocked time, sampled about every millisecond, and the time off the CPU in the calls that can take such a
  lock. Time waiting to be scheduled is forgiven; blocked time isn't.
- **Ceiling:** a pass's wall time under 33 ms, two frames at 60 Hz. Any pass over 16.7 ms drops a frame; the rule accepts
  that only when the time over is spent waiting to be scheduled, the machine's load.
- **The window pick's page-in stall (P1b, run23, D563):** on the window pick only, the first key after the launch, a pass
  that paged in with no lock call and no gate wait has its blocked time reported on its own line as a page-in stall and
  forgiven as preemption is. The pick is then held to its most CPU and waits in a pass with such stalls left out, and to
  the ceiling. Why: in run23 the window pick's blocked time followed its page-ins in all 10 launches (with no page-in
  1.3-3.0 ms, with one 2.5-4.5 ms, with four 16.6 ms and no lock call, gate wait or refresh in the pass), the same
  shape as run22's rerun: a cold first key, not a lock and not U3 code. Every other pick is judged as before. The
  page-ins are the process's (TASK_EVENTS_INFO), not the main thread's: in a pass where another thread paged in, a main
  block of another untimed cause is forgiven too. The window pick only, the ceiling and the two-run check bound that.
- **Guards:** a launch with 5 judged picks or more fails when the median time off the CPU of their longest passes is 4 ms
  or more (run21-run22's launches read 1.28-1.87 ms). A pick forgiven in both of two runs fails
  (`--search-flow-recur`), a page-in stall included.
- **macOS's own state save (K6, D587):** AppKit saves the windows' state for "reopen windows" on a timer of its own
  (`NSPersistentUIManager`), in whatever pass comes: 4 to 26 ms of waiting for the window server, under 2 ms of CPU. The
  probe times it apart, leaves it out of the pass's CPU, waits and wall time, and the Instant check's evidence names it.
  Why: run in turn, 3 of 4 launches before K6 and 3 of 4 with it had a pass near the ceiling that waited 9 to 26 ms with
  1 to 2 ms of CPU. The stacks taken with K6 all show this save and no SimPlaylist code.
- **Fallback:** a pick whose sampler missed a read or read nothing (P1b), and every line from before U3-2 P1, keeps the
  wall rule. A line from P1's build has no time without stalls, so its window pick is judged as P1 judged it.
- **Unchanged:** U1's exit row "hang → no main-thread block over 16 ms" (U1-4's exit) and
  section 7's "Host contract" row ("longest main block < 16 ms") mean a pass by the wall clock. The host trial's Hang step
  keeps that rule, and under the core engine stays the known failure (D551) until its excess is explained.
- **Numbers (run22, 8b42791a):** the most CPU in a judged launch's pass 13.06 ms. One pass in the Browsing-off launch,
  which no check judges on passes, read 18.48 ms of CPU (22.97 ms wall). Run23 (a96cbe03): the split launch's window
  pick 20.19 ms by the clock, 3.81 ms of CPU, 16.61 ms blocked with 4 page-ins (P1b's case).

**S42 (2026-12-20, U3-2 as built; D561, D597-D599): the results while sources stream.**
U3-2 changed no product code: the Release binary at its last commit is the same file, byte for byte, as the one before
it. It added the probe's streaming fake sources and a trial, `measure_open_path.sh --search-stream` (OPEN_PATH_PROBE.md,
"Search stream trial"). Two launches on 2935007d pass every check, with one noted.
- **S40's promise holds:** at 50, 200 and 1000 ms between pages, 758 filled rows and 108 Show all kept their place and
  their row over about 280 redraws a launch. A cancelled search's late page is refused, each search ends once, an error
  stays on its source, and an Enter-only source waits for Return.
- **`resolve()` works end to end,** which no shipped source but Local uses yet: a Single source's track alone, an album's
  tracks in the Browser, a track row's whole section, each through one resolve, about 104 ms from the key.
- **S40, made exact:** "no drawn row moves" holds for a later source's rows. A source's own rows can move up once, at its
  own end, when no later source has drawn rows: an album row under empty track slots, and Show all.
  - In the trial that came 7-8 ms after the row was drawn, under a frame at 60 Hz, as the fake ends right after its last
    page. A source that ends later, after another request, would show the jump.
  - So a provider should send `on_done` with its last page, or right after it. No adopter has been told yet: the rule goes
    into `jl_source_api.h`'s comments and to both adopters at the freeze (U3-3), before any provider is registered in a
    release. Keeping the slots instead would leave one to three blank lines in every such result.
- **At a Return that starts an Enter-only source** nothing moved on screen: the results uncover the Browser first.
- **The noted check:** in each launch 2 of 22 parts had a pass over 16 ms of CPU and waits, the most 18.8 and 27.5 ms, none
  over the 33 ms ceiling. D561 takes that as a finding about the product, not a failure.
  - A refresh itself is about 1.5 ms at 25-34 lines, 4.0 at most, against the 1 ms this design hoped for (3.1).
  - The long waits are Core Animation's: all 20 stacks of passes that waited 6 ms or more are in its commit or display,
    waiting for a layer's drawing surface. Several redraws within a frame are the likely reason (inference). Redrawing
    the results once a frame at most is the thing to try; it is in the backlog with "Sections while typing" (D591).
- **Not shown by it:** a real provider's threads, network and row contents. The fakes deliver from main.

**S43 (2026-12-19; D564, D565, D567, D569, D570, D571, D572, D574-D576): back to the results, no removal from the Browser, the search mode, and going to an album or artist.**
The user's hands-on of U3-1 (D564, D569; the hands-on plan's K1, K2, K5 and K6), with its fresh review's answers (D567).
The user approved it with the plan before K1's code (D574). K6's part, added after that review, had its own (D572).
- **What it amends:** 3.1 ("keystrokes never write the Browser"); section 0 item 2 ("No keystroke ever writes a
  playlist"); 2.3's cover ("the sections cover the Browser"); 3.2 screen 3's "one undo point" on every Enter; the key
  table in 3.3; 3.4's "typing" row; 3.5's empty-field text; section 7's rows "Typing writes nothing" and "Enter = one
  Show"; section 9 item 3; section 10's "A live Browser while typing"; S26's list of the Browser's keys; S34's Return
  ("the Browser playlist's focus moves to its first item") and strip text; S35's card; S40's cover rule, its Local-split
  bullet ("It is not on the Preferences card") and its "Unchanged: ... No setting turns the sections off". K6 also
  amends 3.1's list of what writes the Browser (a navigation, one Show and one undo point), 3.4 (a row below), S40's
  row verbs (an album or artist Show from outside the results), and the track menu's order (p7-design W16 and K14, and
  S35's S21 bullet, put Show in Browser first). For its own menu items K6 also replaces S21's visible Browser panel with
  a reachable one (D575). Where S43 and S26, S34, S35 or S40 differ, S43 wins.
- **Names:** "Back to the results" is K1's Backspace in the Browser. 3.3's "⌘Z = Back" in the Browser stays what it was,
  undo through earlier Shows (K18).

**No removal from the Browser (K1).** With Browsing on, no user edit through SimPlaylist removes tracks from the Browser
playlist (`roleOf == Browser`); the router's Show and undo replace its list as before.
- The Delete keys in a panel showing it don't remove (below), and its track menu has no Remove.
- A Move drag between the Browser and a different playlist, in either direction, inserts the tracks and removes none from
  either playlist; the drop cursor shows Copy. A reorder inside the Browser stays.
- In mode 0 the former Browser is an ordinary playlist and nothing here applies.
- **Outside SimPlaylist, accepted:** foobar2000's own Edit-menu commands on the active Browser, and the host's commands
  in the track menu (`contextmenu_manager::init_context` on the rows' handles, such as File Operations). A lock that
  refuses removals would also refuse the router's own Show, which returns Locked when the Browser's mask holds add or
  remove (JLPlayRouterCore.h:886). The probe reports which of them are there.

**The Browser holds a Show** while both are true (amends the plan review's RoleListMemo reading: a sort keeps the hold):
- its origin's generation is the one the Show wrote. Each Show draws a fresh random one (JLPlayRouterCore.h:888).
  `showFound` returns it, reading the origin in the same main-thread call, so no hop can come between;
- it holds the Show's set of tracks. An element's Show includes a K6 navigation. The order doesn't count: a sort or a drag reorder keeps the hold, and so does a
  tag change. An insert (a paste, a drop), a removal, another Show, or an undo to another list ends it. A redo back to
  the Show's list restores it.

How (the cheapest exact rule):
- At the Show, the element keeps a hold: the generation, the Browser's count, a set hash of the tracks, and the
  Browser's set mark.
  - The set hash is order-free: a sum of per-track hashes of path and subsong, so it is a multiset's.
  - It is computed off main, over the handles given to the router, before the hop to main.
  - The set mark is a per-playlist sequence bumped by the host callback for added, removed and replaced items, and not
    for reordered or modified ones. It sits beside the layout marks (LayoutCache.h).
  - If the Browser's count after the write isn't the handles' count, no hold is kept.
- **A check** reads the origin's generation, a property read as the band's label makes, and compares the set mark.
  That is constant time.
- After a set mark it compares the count. Only when the count is equal does it hash the Browser's tracks on main; when
  the hash is the hold's, it takes the new set mark.
- **Cost:**
  - a check, constant time;
  - per Show, the set hash on the worker (another provider's tracks: on main up to 10,000, about 1.4 ms, and above that
    none, so a set change ends the hold): about 0.14 µs a track, so about 2 ms at Instant's 15,000 and 11 ms at 80k
    (estimated from D545's order hash, unmeasured);
  - after a set change with an equal count (a redo, a removal and re-add), one hash on main at that key: about 11 ms
    at 80k.
- **Why not cheaper:** marks alone would end the hold for good after a redo; the band's order rule would end it at a
  sort.

**Back to the results (K1).** In a panel showing the Browser:
- **⌫ (Backspace)** with any modifiers, on a fresh key-down only, goes back while the Browser holds an element's Show.
  Otherwise nothing happens: no removal, no beep. **⌦ (Forward Delete)** does nothing.
- **Repeats:** after a Back, the key's auto-repeat is swallowed and never reaches the field or the result rows. The
  swallowing ends at the key-up or the next fresh key-down.
- **Which element:**
  - the embedded Browser's own;
  - for a Browser panel that isn't embedded, the element in its window whose Show the Browser holds;
  - when that element is on a hidden shell page, the page is asked for first, as ⌘⇧F does (S37);
  - with no such element, or when the page doesn't show it, nothing happens.
- **The order:**
  1. the dismissal cleared;
  2. focus to the field, caret at the end;
  3. the cover applied, now that focus is in the field (`resultsShown` reads it);
  4. for a row target, the row selected and the rows made first responder.
- **The target:**
  - **a row,** after a row's Show (an album or artist Return, a track's ⌥Return), if the results still hold that row
    (place and row id);
  - **the field** after Return or Show all, after any edit of the text since the Show, or when the row is gone. An
    edit since the Show means the current text's results cover, not the Show's.
  - **Instant** has no preview, so Back goes to the field.

**Forward again without a write.** A Show's key is what makes its hits:
- for Return and Show all: the normalized text, the marked source and its scope (the split), the engine, and the
  session's search generation for that source (each search start makes a new one);
- for a row's Show: the Show it makes, not the verb: the source and scope, the kind and id (a track row's ⌥Return: its
  section, how many rows it holds, and the text), the engine, and the generation of the search the row came from;
- for both but a track row's ⌥Return, with Local: the id of the corpus the resolve read and the library selection's sort
  pattern. A search of a changed library starts the rebuild and is still served by the old corpus, so the corpus can
  change with no new search (K1's review, D578).

A library change with no search after it changes nothing here: only a search or a resolve starts a rebuild, a held Show
asks for neither, and until then the results on screen and the Show are of the same corpus. A Show that left tracks out ("3 tracks couldn't be found") has no key, so
asking again tries them again.

While the Browser holds a Show with the same key, Return in the field, Show all or the same row's Show only dismisses
the results and focuses the Browser where its focus is, or at its first row when it has none. There is no Show and no
undo point. A changed key writes as before. This holds in both modes.

**The search mode (K2).** A setting, `search_mode`: 0 Preview, the default and today's behaviour; 1 Instant. It is read
as 0 when missing or unknown and written only when the user changes it. The probe pins it to 0 unless a plan pins it.
- **3.1, section 0 item 2, section 9 item 3 and section 10 stand for Preview.**
  - Instant is the user's new, opt-in answer, recorded in D564 as "a search mode setting, Preview (today, default) or
    Instant (the Browser fills as you type)".
  - It writes the Browser while typing, which those sections ruled out: section 10 rejected it because Back history
    floods and a playlist write lands per key.
  - Instant writes at most once per pause, and not at all when the Browser already holds that key. A slow typist
    pausing after every key gets a write per pause.
  - Undo gets one point per write. That trade-off is part of what the user approves with the plan.
- **When Instant applies:** the mode is Instant, Browsing is on, the element and a Browser panel are on screen, the focus
  isn't in the result rows, and the marked source is local (Local, or Library or Elsewhere with the split). Otherwise the
  element behaves as Preview. So with TIDAL or Cloud marked, typing previews and only Return writes.
  - **The result rows** show only in Preview's column. Selecting a row marks its source, as in Preview, and the results
    stay: hidden there, because that source is under the ceiling, they would go from under the keys and leave the second
    press of a double-click to the Browser under them.
  - The conditions are read again at each key, each settle, and each focus change. They are also read when a source
    is marked (a click on its line or the keys), when the mode or the split changes, and when Browsing turns on or off.
  - When Instant stops applying, a pending settle is cancelled and the cover is applied as Preview's. When it starts
    applying with text long enough and no marked text, a settle is scheduled.
  - A Browser panel shown or hidden has no event of its own; it is read at the next of those.
- **The ceiling:** a settle writes only when the marked source's exact track total, from the session's count before
  any resolve, is at most 15,000 (`kInstantMaxHits`). An unknown or "+" total counts as over.
  - The size, measured by the probe's fills at 10,800 and 28,600 tracks: the Show call takes about 0.19 µs a track on
    main and the panel's refresh in the flush after it about 0.07, so about 4 ms at 15,000. The panel's draw and the
    commit after it take about 8 ms more at any count. 30,000, the first size (from D545's 200k Show), read passes of 17
    to 30 ms against S41's 16 ms, with nothing left for the playlist callbacks of plorg and other components, which the
    sandbox doesn't load (D241) and nobody has measured.
  - The probe measures a settle near the ceiling: the Show and the refresh, in proportion, under 8 ms.
  - The passes of the settles near the ceiling, and of those between them, follow S41's rule. Its median guard leaves out
    their blocked time, which the rule's waits count already: each full draw of the panel waits about 4.5 ms for the
    window server at its commit, whether the removal's own transaction ends there or the run loop's does. The other
    settles' passes are reported, as Return's are: 20 to 45 ms at the launch's first fill, most of it that wait, and 12
    to 30 ms where the focus moves or the group headers land in the same pass and draw the panel again. These costs are
    fixed, not the tracks', and they come in a pause of the typing.
  - Over the ceiling, that query behaves as Preview: the sections cover, nothing is written, and the marked source's
    line ends in "· ↵ to show" in place of " ↵", for example "Local — 62,104 tracks · ↵ to show". Return shows them as
    in Preview. The results come once the typing has paused for a settle's 300 ms, or at ↓: a text's first letters often
    match more than the ceiling, and would bring the results up for a key or two. Results already there stay while typing
    goes on.
- **Settle:**
  - It comes 300 ms after the last edit, from 2 characters of the trimmed text, counted as composed characters (one
    CJK character counts one).
  - Each edit restarts the timer and cancels a running resolve.
  - A settle resolves the marked local source and shows it through `showFound`. It starts nothing else: no Enter-only
    source, no source made due.
  - Focus stays in the field, and the results never cover the Browser.
  - A settle that finds nothing or fails writes nothing and adds no notice, since the source's line already says it.
    The router refuses an empty list anyway.
- **IME:** no settle is scheduled or runs while the field has marked text, and a pending one is cancelled when
  composition starts. The commit's text change schedules it as any edit does, 300 ms later. Return, ↓ and Esc during
  composition belong to the input method.
- **The user acting in the Browser:**
  - A pending settle is cancelled when focus moves to a panel showing the Browser by the user's doing (a click, Tab),
    or a mouse button goes down in one. The element's own moves (↓, Return) don't count.
  - A running settle's write is dropped when a panel showing the Browser has had a mouse-down, a key-down or the focus
    since the settle started (a sequence those events bump, read before the write). So a click or a double-click never meets a
    list that changed under it: writes happen on main, never between two events.
- **↓ and Return in the field, with a settle pending or running:**
  - **↓:** a pending settle runs now, and focus moves when it, or a running one, lands: to the Browser at its first row.
    If it writes nothing (no hits, a failure), focus moves to the Browser with its list. It moves only while the field
    still has it, so a user who went elsewhere meanwhile isn't pulled back. With the marked source not ready (the library
    still loading) nothing can land, so focus moves at once. With no embedded Browser (`jl_browser=none`) the field keeps
    focus.
  - **Return:**
    - a pending settle runs now;
    - a running one with the same key is waited for, not started again;
    - with none, as in Preview: a Show now, or no write when the Browser holds the key;
    - Enter-only sources start;
    - focus goes to the Browser, at its first row after this write, otherwise where its focus is (a settle's Show sets
      none, so then its first row).
  - Esc cancels a pending settle, and so does a row's Show.
  - Focus leaving the field for anything but a Browser panel leaves the settle running.
  - Browsing turning off, Preview chosen, a remote source marked, the session reopened or the element closing cancel it.
- **Another panel:** Instant replaces the Browser while the user may be reading it in another panel that isn't
  focused. That is what Instant is; the user chose it.
- **Strip:** the empty-field text in Instant is "Type to search. The Browser fills as you type." (amends 3.5).

**Keys (amends 3.3's rows for the field, the result rows and the Browser).** Over the ceiling, or with a remote source
marked, Instant takes Preview's column.

| Where | Key | Preview (default) | Instant (a local source marked, under the ceiling) |
|---|---|---|---|
| field | type | search; strip and sections update; nothing written | search; no sections; 300 ms after the last edit, from 2 characters, the Browser fills |
| field | IME composition | no search until the commit, as today (AppKit tells no text change for marked text); Return, ↓, Esc belong to the input method | no settle until the commit; Return, ↓, Esc belong to the input method |
| field | Return | Show the marked source, results dismissed, the Browser at its first row; with the same key held, no write: dismiss, focus the Browser where its focus is | a pending settle now, a running one waited for, otherwise as Preview; Enter-only sources start; focus the Browser (first row after a write, else where its focus is, else first row) |
| field | ↓ | as S40: the first usable result row; with none yet the field keeps focus | a pending or running settle lands first, then the Browser at its first row; no write, the Browser with its list; with `jl_browser=none` the field keeps focus |
| field | Esc | clear the text; if already empty, focus the Browser | cancel a pending settle; then as Preview; the Browser keeps its list |
| result row | Return (album, artist), ⌥Return, Show all | as S40; with the same key held, no write: dismiss, focus the Browser where its focus is | (no rows) |
| result row | Esc | back to the field, text kept | (no rows) |
| result row | ⌫ | as today (nothing; the system beep); after a Back, its repeats swallowed | (no rows) |
| window | ⌘⇧F | the field, text selected; after a Return the results stay dismissed until an edit | the field, text selected |
| Browser | ⌫, any modifiers, fresh key-down | while a Show is held: back to the results, at its row or the field; otherwise nothing | while held: back to the field; otherwise nothing |
| Browser | ⌦, any modifiers | nothing | nothing |
| Browser | click, Tab into it | as today | as today; cancels a pending settle, drops a running one's write |
| any playlist panel | plain single click on an Artist or Album link (K6, D570, D575) | selects as today; the double-click interval after its mouse-up with no second click, the album's or artist's tracks Shown, the Browser's shell page brought up if it is hidden; the field's text kept | the same, and it is Browser input |
| any playlist panel | double-click on an Artist or Album link (K6, D570, D575) | plays, as on the row's other text; no navigation | the same |
| any playlist panel | in that wait: a mouse-down or a key-down anywhere in the app, a drag, ⌘ ⇧ ⌥ ⌃ down, the panel's playlist changing, the panel losing focus, its links turning off (K6, D570-D572) | the navigation cancelled; the event does what it does today | the same |
| any panel's track menu | Go to Album "X", Go to Artist "Y" (K6) | as a link click, for the clicked row's track | the same |

**Where the settings are (K5; amends U3-1's strip menu, S35's card and S40's Local-split bullet):**
- The strip's menu opens on a right-click anywhere on the strip, not only over a line. It holds the mode as two radio
  items, "Preview while typing" and "Fill the Browser as you type", then a separator and "Split Local Results (Test)".
  The field keeps its system text menu, and the results view has none.
- In Preferences, the Browsing and Search card's Search section, under the engine:
  - a "Search results" pop-up with the same two choices, and the hint "Fill needs Browsing, a Browser panel and a
    local source; Return always shows";
  - the split's checkbox, "Split Local Results (Test)", with the hint "Local lists two sources: tracks in your Media
    Library, and tracks only your playlists hold." and the menu item's tooltip (LocalScope.h, the path caveat D548
    asks to be said).
- The card shows for every user, so classic users see the two rows. Neither does anything without a jl_search element:
  the mode is read only by the element, and the split only by an element's search session. This amends D547's
  answer 1.

**Go to the album or artist (K6; D569-D572, D575, D576).** From a track in any playlist, the user goes to its whole
album or to its artist in the Browser: by clicking the Artist or Album text, or through two items first in the track menu. Only artist
and album. Each choice marked "(drafter's choice)" fills a gap D569 left. D570 accepted the nine first drafted and
changed the click rule; D571 accepted the two gaps filled in that rule, marked "(D571)"; D572 answered K6's fresh
review; the choices made while applying it are marked "(drafter's choice, D572)".
- **What a navigation does:** the element's container Show, as an album or artist row's (U3-1 P4, S40's row verbs).
  - It resolves Local's container (LocalSourceProvider's `containerOnQueue`) by the track's album key
    ("%album artist%|%album%") or artist key (%artist%), as LocalGroups formats them.
  - It goes over all of Local whatever the split, sorted as that row's Show is. The host resolves through Local's
    session source (Library's when split) with the scope overridden to All, so the resolve's deadline, one resolve at
    a time and K1's hold apply as to any Show (D572).
  - The Browser gets one Show with the album's or the artist's name as the label ("Browser · Chill Out"), so one undo
    point.
  - The field keeps its text. The Show's origin records the field's text as its query, as a row's Show does (D572).
  - The strip's spinner shows for a slow resolve, as for any Show. The outcome doesn't dismiss the results or move the
    Browser's focus to its first item, as a Return's does (D572).
  - The navigation is the element's Show for the hold, and its Back target is the field. So ⌫ in the Browser brings
    back the field's results (K1). From another playlist the field may be empty, and ⌫ then goes to the empty field:
    nothing can ask the shell for its Playlist page (D576).
  - When the Browser holds a navigation with the same kind and key, and the new resolve's count and set hash equal the
    hold's, nothing is written; only the focus moves (drafter's choice: exact, at the cost of the resolve). A hidden
    Browser page is brought up all the same (D576).
- **Focus after it:** the Browser's focus and selection go to the track the navigation came from, else to the first
  item. The track is found among the tracks Shown by its handle, else by its NFC path and subsong (TrackPathKey: the
  corpus keeps one Unicode form of a path, so a track from a playlist holding the other form has another handle;
  D572). Panels showing the Browser scroll to it as for any focus change.
  - For a header, the track is the group's first.
  - First responder (drafter's choice): a clicked Browser panel keeps it. From a link or a menu elsewhere, the element's
    embedded Browser takes it if there is one, as after Return; otherwise it stays (D575).
- **Nothing found:** a resolve that finds no tracks, or fails, writes nothing and beeps (drafter's choice). That
  happens to a track that is neither in the library nor in any playlist, such as a remote source's. A track just added
  to a playlist may be missing from Local's corpus, which is rebuilt while the old one still answers: when the result
  lacks the source track and the corpus was out of date, the host resolves once more on the rebuilt one before it
  writes or beeps (D576).
- **Which element runs it:** (drafter's choice) the first of these:
  1. the element embedding the clicked Browser panel;
  2. the element whose Show the Browser holds, so Back returns to the results that led there;
  3. the first registered element the user can see in the panel's window (⌘⇧F's pick, S37);
  4. the first reachable element in the panel's window (D575);
  5. the first reachable element.
  Only a reachable one counts, in 1 and 2 too. From a panel not showing the Browser, 3 and 4 come before 2, so a click
  doesn't act in another window when its own has an element (D576). With none, there are no links and no items.
- **Reachable (D575):** the user can see the element's Browser, or the shell can bring it up.
  - An element counts when a Browser panel is visible (S21's test), or when the element's view is in a visible window
    and hidden there: the shell keeps its content pages loaded and hides all but one, so a jl_search on its own page is
    alive in the window while the Playlist page shows.
  - A clicked panel that shows the Browser playlist counts as a visible one, bound to it or not (D576).
  - When the tracks are found, for a write and for a same-target focus move alike (D576), and no Browser panel is
    visible, the host posts the shell's page request
    (shared/jl_search_page.h, ⌘⇧F's and K1's Back's, with the element's window) and tests again on the next main-queue turn, as
    ⌘⇧F does, then goes on. Still none: nothing is written, and it beeps. So a navigation never lands out of sight,
    and one that finds nothing leaves the user on the page they were on. An element whose request brought nothing up (one
    in a drawer, a side, or outside the shell) isn't reachable again until the user next sees it (D576).
  - The active playlist doesn't change, so the shell's follow rule (D539's S5) doesn't move the page back.
- **Where links are (D575):** in every SimPlaylist panel, whatever playlist it shows, with Browsing on and a reachable
  jl_search element. Group headers link only in a panel showing the Browser playlist (`roleOf == Browser`): in another
  playlist a click on a header selects its tracks to edit them, and a jump would follow each such click. Every panel in
  mode 0, or with no reachable element, is unchanged.
  - "A reachable element exists" is read from the registry when the mouse moves, a click lands or a menu opens, never cached. So
    an element that registers after the panel was bound counts at once, and links go when the last element does
    (D572).
  - **List columns:** the built-in Artist (`builtin.artist`) and Album (`builtin.album`), and a custom column whose
    pattern, trimmed, is exactly `%artist%`, `[%artist%]`, `%album%` or `[%album%]`. Album Artist, Artist/album and
    every other pattern don't link.
  - A cell or line whose key is empty, or whose drawn text is empty or "?", has no link (D572).
  - **List group headers,** in a panel showing the Browser, in every header style's drawn heading:
    - the album when every track of the group has the first track's album key, else the artist when every track has
      its artist key, else no link;
    - decided at the first mouse move over the header, from the group's tracks formatted with LocalGroups' script, and
      kept until the playlist's contents change;
    - a group of more than 200 tracks has no header link. 200 formats cost about 0.5 ms warm and 11 ms cold on main,
      from 3.1's formatting numbers (2.6 µs a track warm at 50k, 52-55 µs cold at 10k);
    - the re-check after a scroll or a reload uses kinds already decided. An undecided one is worked out on a later
      main-queue turn, coalesced, and the header shows no link until then (D572). So the 11 ms is a pass of its own,
      never added to a scroll's draw or a Show's flush and draw, and stays under S41's 16 ms.
  - **Rows:** the artist line, which formats `[%artist%]`, links to the artist. Rows' group headers link by the header
    rule, in a panel showing the Browser (drafter's choice: D569 names List's, and Rows draws the same heading). Rows' columns link by the column rule
    once K3 lands (S44): Album, or a custom column by the rule, since Rows' set has no built-in Artist.
  - **Rows' album until K3 (D572, Q1):** a Rows track row draws the title, the artist and the length. Its album is
    reached through a header, where group headers show, or through the menu, until K3 lets the user add an Album
    column, as the user said support for those items is being added. The cover art doesn't link.
  - **Grid:** no links, the menu items only.
- **A link** is the drawn text only: its measured width in the cell or line, placed by its alignment, not the cell's
  empty part. Draw and hit test share one rect function.
  - On hover the text is underlined and the cursor is the pointing hand, set whenever the hovered link changes, not
    only on entering the panel (D572).
  - Hover is read from mouse moves, through a tracking area only on panels with Browsing on (D575), and read again after a
    scroll.
  - Only while the panel is what the mouse hits (D572): under the results' cover the embedded Browser, at alpha 0 but
    still in the view tree, shows no link and sets no cursor.
- **Clicks (D570, D571, D572):**
  - Mouse-down selects as today: a header selects its group, and a drag from a link drags as today.
  - A plain single click on a link starts a pending navigation at its mouse-up: no drag, no modifier, click count 1,
    released over the same link. It navigates once the system's double-click interval (`NSEvent.doubleClickInterval`)
    has passed since that mouse-up with no second click. Timed from the mouse-up, the wait outlasts any press the
    system counts as a double-click's second.
  - A double-click on a link's text does what a double-click there does today, so on a track row it plays, as anywhere
    else in the row: its second mouse-down cancels the pending navigation, and its mouse-up activates as today.
  - During the wait, each of these cancels the pending navigation, and the event then does what it does today. The
    events are seen app-wide while a navigation waits, not only in the panel (D572):
    - a second mouse-down, any button, any click count: in the panel, another panel, the field, or a control that
      never takes focus (a transport button, the panel's scroller);
    - a drag past the threshold (the click's own drag starts no navigation, and a later one needs a press, which has
      already cancelled);
    - ⌘, ⇧, ⌥ or ⌃ going down; Caps Lock and fn don't count (D571);
    - a key-down, one a menu's key equivalent takes included;
    - the panel's playlist changing: an add, a removal, a reorder or a replace in it, or the panel opening a playlist
      again (another one, or the host's undo, D303);
    - scrolling past the drag threshold (D576), so "click a row, then scroll" never jumps; less doesn't cancel, so a
      finger resting on a trackpad can't;
    - the panel losing first responder, and the panel's links turning off (D571).
  - When the wait ends with a mouse button down, or with a mouse-down or a key-down queued and not yet handled, the
    navigation is cancelled, as that event would cancel it on arrival (D572; cancel rather than wait again: drafter's
    choice, D572).
  - A navigation from a panel not showing the Browser, by a link or the menu, is dropped by any mouse-down or key-down in
    the app until its outcome, before the page is asked for: it would otherwise change the page and take the focus from
    what the user went on to do (D576). It is silent.
  - A mouse-down or a key-down in a panel showing the Browser while any navigation resolves (K2's Browser-input
    sequence) drops its write, as for a running settle, with no beep (D572). So the list is never replaced under a
    click.
  - A tag edit during the wait doesn't cancel: the key is read when the navigation runs.
  - The wait comes before the resolve, so a navigation lands the interval (about 0.3-0.5 s) later than at the mouse-up.
    The menu items don't wait.
  - With ⌘, ⇧, ⌥ or ⌃ held, a click behaves as today and doesn't navigate. ⌃-click and right-click open the menu.
- **The menu items,** in every SimPlaylist panel's track menu (List, Rows, Grid):
  - shown with Browsing on and a reachable jl_search element, as the links are (D575; Show in Browser keeps S21's
    visible panel);
  - "Go to Album "X"" and "Go to Artist "Y"" are the first items, then a separator, then Show in Browser where it
    shows;
  - X is the clicked track's %album% and Y its %artist%, cut at 50 characters with "…" (drafter's choice). A character
    is a Unicode code point, never cut inside its UTF-8 bytes; a title that still won't convert is empty, never nil, so
    the menu always builds (D572);
  - they act on the clicked row's track, not the selection. On a header or in the group column, the group's first track
    (drafter's choice); on a Grid tile, its group's first track. The view says which track was clicked, as the selection
    can't tell: a right-click inside a multi-selection keeps it (D572). A right-click on empty space names no track,
    and the items are left out;
  - an item whose key is empty is left out, and with both empty so is the separator.
- **Instant (K2):** a navigation is input in the Browser, wherever it came from: it bumps the sequence as it fires
  (D576). It cancels a pending settle and drops a running one's write.
  Its resolve is the session's one resolve, so the next keystroke cancels it, as for any Show.
- **No new key and no setting.**
- **3.4's new row:** a navigation (link or Go to item) | Browser replaced | Now Playing — | 1 Browser point (0 when the
  same target is held).

**Probe** (the plan's steps; section 7's two rows then hold for Preview and a changed key):
- the flow trial's `browser_back` steps;
- a `search_flow_instant` launch, pinned to 1, with a settle near the ceiling judged by S41's rule and the 8 ms size (the Show and the refresh),
  and the IME, click and same-key checks;
- the router trial's `# menu_keys` fields (Delete bindings, the Edit menu's enabled items, the host's items in the
  Browser's track menu) and a mode-1 delete step in a plain panel;
- the `prefs` trial's two rows;
- the flow trial's `browser_link` steps (K6, D570, D572): hover, and none under the results' cover; a plain click on
  each link kind, Shown only after the double-click interval; a double-click on link text, recorded and not played,
  which doesn't navigate; a key-down and a change of the Browser in the wait, each cancelling; a drag from a link; Back after a
  navigation; the menu items; from a plain playlist panel, an artist link Shown in the Browser, and from the shell's
  Playlist page, the Browser page brought up with the Show (D575); the longest main pass across a navigation with the mouse over a header, reported; with
  Local split (`search_flow_splitlocal`), a navigation's count equal to the All reference; and the router trial's plain
  panel, which has no element and gets no link.

**Unchanged:** the router's Show, lock and undo rule; shared/; the band's held rule (K18: plain after a sort); the
Browser's own verbs (D222); every playlist but the Browser, and the Browser itself in mode 0.

**Open after the check:**
- Cloud pinned its enums to the draft's numbers (CloudSourcePolicy.h, 2026-11-19): section 5.4's enum values stay as sent.
- Adopter state (TIDAL, Cloud, plorg) is unknown since the 2.0 notes expired undelivered (D451).

---

**S44 (2026-12-20; D564, D572, D594, D595): columns in Rows, and a Columns page in Preferences.**
The user's hands-on (2026-12-19): Rows should show columns too (codec, year, BPM and so on), its own set, usually fewer
than List's, edited in Preferences beside the custom columns. The hands-on plan's K3 holds the user's answers: a page of
its own next to Custom Columns, with the custom column creator and the lists for List and for Rows; the header's
right-click menu stays as it is. Choices marked (choice) fill gaps the plan left (D594, D595).

- **What must not change:**
  - List, Grid, and every Rows panel until the user changes Rows' list: the same pixels and the same writes. The 29
    classic and 19 style reference shots stay as they are, and the roles set (its `rows-echo`) at its known 13 of 14.
  - `columns`, `custom_columns` and their copies: no edit of Rows' list writes them, byte for byte.
  - A panel reads `rows_columns` when it goes to Rows, and not before. The one exception is a catalogue that needs repair
    (below).
- **The set.** One for every panel drawing Rows, whichever way Rows came to it: the stored style, `jl_style=rows`, a playlist
  kind's style or a Display Style preview. No set per playlist kind.
  - It holds what List's chooser offers: the built-in columns, those of other components, the custom ones. Queue # works,
    and has List's accent under List's conditions (`queue_display_style` 1, the row not selected).
  - Playing, Title and Artist aren't offered: a row always shows them in its text block. A stored entry of theirs (a
    hand-edited document) is kept and not shown (choice).
  - **The default is Duration alone**, with Rows' pattern today, `[%length%]`, so a stream with no length shows nothing.
    Rows' Duration has that pattern wherever it's added from, so taking it off and putting it back changes nothing
    (choice).
  - **A missing value is blank** (choice): where a built-in column's formatted text is exactly "?", Rows draws nothing. The
    check comes before `displayValue:`, which would make it "–", in one function of `ColumnDefinition` that both can be
    tested through. List keeps its "–" and "?". A custom or component column shows what its pattern gives.
- **Storage.**
  - New keys `rows_columns` and `rows_columns.corrupt`, named as List's are. The same document: `schema`, and `columns` with
    id, name, pattern, width and alignment. No copy from before ids (the plan had one): a Rows document has had ids from
    the start.
  - `ColumnMigration`'s functions take which set they work on, List or Rows, which picks the slots. The catalogue and its
    copy are shared. Every rule there holds for Rows: an unreadable document is never replaced, a malformed one is copied
    aside first, each write is read back, fields of a later version stay.
  - **No columns is a valid set, for Rows only.** A whole document with an empty `columns` list is "none". Nothing stored
    is the default set. The difference from List's reading, by case:

    | Stored | List | Rows |
    |---|---|---|
    | Nothing | defaults | defaults |
    | Whole, an empty list | defaults | none |
    | Whole, every entry's custom column deleted | defaults | none, and the repair saves the empty list |
    | Whole, every entry hidden (its component is away) | defaults | none, the entries kept |
    | Malformed, nothing usable | defaults | defaults |
    | Unreadable | defaults on a first load, nothing saved | the same |
    | A save with nothing shown | refused | saved |

  - The default set is worked out, not written. The first write is the user's first change to Rows' list.
  - **When a panel loads it:** as its style becomes Rows, before the view takes the settings, so the band is known before
    any text is asked for. That is in three places: the panel's creation, a settings change, and the style a playlist
    opens with. Never in a draw, since a load can write (a `.corrupt` copy, a repair).
    - A Display Style preview promises no config write. The load it causes only reads: no copy, no repair. Both wait
      for the panel's next ordinary load, which the choice of a style makes, and so does a change to the set.
  - **Ids the catalogue lost.** An edit in 1.6.x drops the catalogue's ids, and an entry then takes back the id a layout
    holds for its name. Today that looks only in List's layout, so a custom column shown only in Rows would read as
    deleted. Rows' document is looked in too, after List's, in the migration, the editor's load and the catalogue's save:
    - only when an entry of the catalogue has no id, or the catalogue isn't whole. In every other launch it isn't read;
    - unreadable: as List's. The migration stops with no write, and the editor's list isn't saveable;
    - malformed: its usable entries count, and List's migration goes on. A broken Rows set never holds up List's ids;
    - the editor's recovery of a malformed catalogue adds the custom columns of both documents (choice).
  - A 2.0.x build ignores `rows_columns`. **Known limit:** after 1.6.x has dropped the ids, a 2.0.x launch gives a column
    shown only in Rows a new id, and Rows then loses its place for it. The custom column itself stays.
- **Where columns sit.** To the right of the title and artist: a band that ends 8 pt from the row's right edge.
  - **Duration alone, the built-in one,** is sized to its text, as today. On a row where it's empty it takes neither width nor gap,
    so the title still runs to 8 pt from the edge.
  - **Any other set** has a slot of the stored width for each column, limited to 20 to 400 pt, in the set's order from left
    to right, 12 pt apart, so values line up from row to row. A slot keeps its width on a row where it's empty. Text sits
    in its slot by the column's alignment, centred vertically, on one line, cut at the slot's end.
  - Which of the two it is goes by the set's shown columns, never by what is left in a narrow panel. A column of another
    kind alone has a slot too: sized to its text, a long album name would take the title's room (choice).
  - The text block ends 12 pt left of the band, or 8 pt from the row's edge with no columns. A decorator's icon slot is
    the text block's last 16 pt, as today.
  - **In a narrow panel** columns go from the band's left until the text block, after its icon slot, has 160 pt.
    - The last column stays. Its slot shrinks to leave the text block those 160 pt, but not under 40 pt.
    - Where that leaves the text block under 40 pt, the column goes too: the title comes first (choice).
    - The result depends on the panel, not the row, so it's worked out once a draw.
  - Widths don't follow the display size, as List's don't. A stretching column doesn't stretch in Rows: the text block takes
    what's left.
  - Duration, Number and Sample Rate columns, as in List, and any right-aligned one are drawn in the length's
    monospaced-digit font, the others in the artist line's font. All in the secondary colour, or the selected text's colour.
    A decoration strikes them through. "Dim parentheses" stays the title's alone, as today.
  - The geometry is in a pure header, `Core/RowsBand.h`. In: where the text block starts, the row's right edge, whether there
    is an icon slot, the columns' widths, and for Duration alone its text's width. Out: each shown column's slot and the text
    block's end. The draw, the links' hit test and the probe's icon rect all ask it. It joins `check_sdk_free.sh`.
- **Text.** The data source's `rowsTextForIndex:` gives title, artist, then one string per shown column, as drawn. It takes the
  queue style, as List's values do.
  - The view gets the shown columns as `rowsColumns`. nil is Duration alone, so every present caller and test fixture keeps
    its meaning; an empty list is no columns. The draw takes a string that isn't there (the provider's answer after a
    throw) as empty.
  - Its setter does what `setColumns:` does for List: it empties `rowsTextCache` and drops the link under the mouse.
  - Cached as today, 1,000 rows. Scripts compile at the first text asked for.
  - **A queue change** clears both styles' caches when either set has Queue #, whichever style is drawn, and redraws when
    the drawn one has it. Each style keeps its cache over a switch, so a rule by the drawn set alone would bring
    old numbers back. A set not loaded counts as having none.
- **Links (K6).** A Rows column links by `columnLink`, as List's: Album, or a custom column that is exactly the album or
  artist field. The drawn text only, underlined on hover. The place is the column's index among the shown ones, a dropped
  column has none. The artist line and the headings stay as they are.
- **What tells panels and pages.** `SimPlaylistColumnsChangedNotification` gains a user-info key with the set that changed,
  `list` or `rows`. Without it both did: a custom column's edit, and posts from anything that doesn't say.
  - A panel's header edits, which post today without it, say `list`. The group column width the same post carries is
    applied whatever the key says.
  - Every panel reloads List's layout on a `list` post, one drawing Rows too: otherwise its next save puts back an old one. A
    panel reloads Rows' set on a `rows` post only if it has loaded it.
  - A panel redraws only for the set it draws. Grid's open group draws List's columns, so Grid counts as List.
  - **The Preferences pages listen too,** the Columns page and Custom Columns: each reloads its tables on a post that isn't its
    own, after the end of an edit if a field is being edited.
- **Preferences > SimPlaylist > Columns.** A page with its own id. foobar2000 sorts sibling pages by name, so it comes
  right before Custom Columns. Three cards in the page frame the others use:
  - **Custom Columns:** the table of the Custom Columns page, with its + and −. Both pages are built from one class over one
    store, so a column made on either is on both, and in the two lists beside it at once.
  - **List Columns** and **Rows Columns**, side by side: a table with a checkbox and the column's name.
    - Shown columns come first, in their order; the others follow in the chooser's order.
    - A check adds the column after the shown ones, and clearing it takes it out. Dragging a shown row reorders.
    - List's last shown column can't be unchecked, as in the header's menu. Rows' can.
    - In Rows' table, Playing, Title and Artist come first, checked and disabled, with "Always shown".
    - **Rows' table has a Width field** (choice): Rows has no header to drag, and a new custom column is 100 pt wide whatever it
      shows. 20 to 400 pt, shown columns only. With Duration alone, which is sized to its text, it reads "Auto" and is
      disabled. A stored width outside the limits stays until it's edited. List's widths stay the header's.
    - The Rows card's hint says that a narrow panel shows fewer, from the right (choice).
    - A column whose component is away isn't listed and stays stored.
  - **Each change reads the stored document, makes the one change, and saves,** in all three tables, so a page never writes
    back a stale list. The Custom Columns page saves its whole loaded list today, and with a second page that could
    delete a column made on the other. A change names its column by id, never by row; an entry with no id yet by its name
    and pattern. One that's no longer there drops the change and reloads the table.
  - Where a document can't be read or kept, its table is disabled with a line that says so.
  - The header menu's choice and the page's check use one function, so they can't differ.
  - The Custom Columns page stays, and the header menu's Edit Custom Columns… opens it. Once the new page has proved
    itself, one of the two can go: that is for a later release, and the user's choice.
- **As built** (D600, D601), where the rules above say nothing:
  - Duration alone never narrows or goes in a narrow panel, as before K3.
  - A custom column's name or pattern is saved when its field loses focus, on both pages; before, on Return alone.
  - A refused save disables its table, with the line, until something else changes or the page is opened again.
  - A typed width is rounded and kept to the limits; what isn't a number goes back.
  - The styles trial holds "a preview writes nothing": its launches store a Rows document that an ordinary load copies aside.
  - Measured (b4fa1bf1): a Rows flick's longest draw is 3.1-3.7 ms with Duration alone and 4.5-4.8 ms with five columns,
    against the 8.3 ms below. The shots of List, Grid and Rows with nothing stored are the 2.0.1 ones, pixel for pixel.
- **Cost.** A row draws one more string per column. The probe's Rows flick, with the default set and with five columns, has to
  stay under its 8.3 ms. If five don't, the trial says so and the number goes to the user.
- **Tests.**
  - `ColumnMigrationTests`: the table above, a row each; Rows' saves leave List's keys byte-identical and the reverse; an id
    found only in Rows' layout, in all three places, with Rows' document missing, malformed and unreadable; Rows'
    document not read when the catalogue is whole with its ids; a read-only load writes nothing.
  - `ColumnDefinitionTests`: "?" is blank for a built-in column and kept for a custom one.
  - `RowsBandTests`: no column, Duration alone with a text and with none, each alignment alone, several, the drop order at
    each width with and without the icon slot, exactly 160 pt, a last slot wider than the panel, both 40 pt limits.
  - `SimPlaylistViewRowsTests`: the title's right end against fixed numbers, as today's code gives them, with a length, with
    none, and with the icon slot; several columns lined up over rows; struck through; selected; a queue change
    while the other style shows, then the switch back, both ways.
  - `SimPlaylistViewNavigateTests`: an Album column's text links in Rows; its empty part doesn't, nor does a dropped column; a
    changed set drops the hover.
  - The Columns page: the order, a check and a drag write the one document, the last List column, "Always shown", the width's
    limits and "Auto", a custom column made there in both lists, a disabled table on an unreadable document; with the page
    open, a header edit in a panel and a custom column from the other page both show, and neither is undone by the
    page's next change.
- **Probe.** The overlay pins `rows_columns` to nothing stored in every launch that doesn't name a set, so a profile's own can't
  move a shot; a launch that names one has that pinned. The shots' settings step posts the columns notification when
  `rows_columns` changes, as for `columns`. New: a Rows shot with five columns, for the eye, not compared, that checks how
  many were drawn; the `prefs` trial opens the page (its layout, a light and a dark render); a Rows flick with five
  columns; a link on a Rows Album column in the flow's plain launch.
- **Documents that change with it:** `DISPLAY_STYLES.md` (the cell text, the caches), `VIEW_BOUNDARY.md` (`rowsTextForIndex:` gives
  more than three strings), the comments in `SimPlaylistNotifications.h` and `ColumnMigration.h` (its tables),
  `docs/simplaylist.md`, both changelogs.

**S45 (2026-12-22, U3-3; D604): the source API is frozen as v1.**
- **`shared/jl_source_api.h` replaces section 5.4's draft.** Layout, GUIDs and values are U1-1's, unchanged. What a provider
  needs to know is in `docs/design/2026-12-22-source-api.md`.
- **Added to its comments:** `on_done` with the last page (S42); a total is exact or unknown; no null tasks; no delivery
  inside `cancel()`; `resolve()` of a query gives the whole result, not search()'s 10 rows, and searches again after a
  failure; what Return calls; how to read an unknown value; `get_kinds()` without `jl_kind_query`.
- **A mix with a location is a playable track;** without one it is a container. The table in 3.3 says mixes play Single, but
  U3-1 built every mix as a container. The host now follows 3.3 (`rowVerbPlan`'s `playable`). No shipped source sends
  mixes. Dragging one, and "Show all" for a source of mixes alone, are in the backlog.
- **No lower-bound total** (D561 left it to this step): TIDAL's search returns `totalNumberOfItems` for each kind and Cloud
  Streamer's gives no total. A capability bit can add it later without a v2.
- `static_assert`s in the header hold the structs' sizes.

**S46 (2026-12-22, the user's hands-on; D606): the source Return shows, by keyboard, and where a source searches.**
- **Why:** the mark followed any row the user touched and then stayed through every later search, so Return went on showing
  Elsewhere's one track. A click on a source's line marked it but left the focus where it was, so Return did nothing.
- **The mark:** a new text marks the first source again. One the user chose (a line, a header, the arrows) stays while the
  text is the one it was chosen for, longer or shorter at its end; one marked by a row's focus doesn't. With several sources the marked line is drawn
  stronger.
- **Right and Left, in place of 3.3's Up and Down in the field:** in the field with the caret at the end of the text; at the
  first source Left moves the caret; a held key's repeats never change the source. Down goes to the marked source's first
  row. In the results they go to the next or previous source's first usable row. In a panel
  showing the Browser, List and Rows, they show the other source as Return does, only while the Browser holds what a Return, a
  Show all or a settle put there for the text as it is. Grid keeps its arrows.
- **A click on a source's line:** shows that source under the same condition; otherwise marks it and focuses the field.
- **Names:** Elsewhere shows as "Only in Playlists". Each Local line's tooltip says what it searches, and the empty field's
  text says "your library and playlists". Code and probe logs keep the word Elsewhere.
- **Preferences:** "SimPlaylist Preferences…" in the strip's menu, and in one for the band and the field's bar, after a
  copy of the menu the click would have opened there (JL Shell's).
- **[Save]** reads "Save as Playlist", with a tooltip.

**S47 (2026-12-22; D615): what the host lacked for TIDAL, Mixcloud and SoundCloud.**
- **Source order (ends S36's wait for 3.2's table):** Local, TIDAL, Mixcloud, SoundCloud, then the others by name.
  `SearchSession::sourceBefore` has the three GUIDs, in `textOfGuid`'s form.
- **A search that ends `jl_source_signed_out`** has every source's state read again on the next main-queue turn; no other
  status does. A source that then says signed out is polled each second as before, so signing in searches the text again with
  no typing. One that still says ready isn't polled or searched again: only a change to ready starts a search. Its line keeps
  "Sign in to search TIDAL" until the text changes.
- **"Show all" (amends 3.2 and S45)** counts the tracks, or the mixes for a source whose kinds include mixes and no tracks.
  A source with both counts its tracks, as before, so one that found only mixes has no "Show all"; Return shows them.
- **A mix row with a location drags (amends S40 and S45),** as a track row does, with `kind` "mix" in the entity list. A drop
  reads the location alone. A mix without one is a container and doesn't drag.
- **The line's button** (Sign In…, Set Up…) shows only for a source with `jl_cap_settings`; the text stays.
- **Not updated:** `docs/design/2026-12-22-source-api.md`, kept as main has it, still says "by name", that "Show all" needs
  tracks, and that mixes don't drag. These three change on main once 2.1 is merged.

**S48 (2026-12-23; D618): the year, genre and BPM as links, and typed `genre:` and `bpm:`.**
- **The values (`Core/TagValues.h`, the one place):** a date's year, each genre of the tag by its folded text, and the BPM
  rounded to a whole number. A key is that text or number. Nothing else reads a date, genre or BPM for a link or a search.
- **Links (amends S43's "artist and album only", D569):** Date, Genre and BPM columns in List and Rows, and a custom column of
  exactly that field. In a Genre cell each genre drawn is a link of its own; the comma belongs to the nearer one. A press on one
  link and a release on another, or beside it, neither opens nor edits.
- **The track menu:** one **Go to** item after S43's two, its submenu the year, the BPM and each genre.
- **Local's table (`Core/TrackFacets.h`, amends 5.5):** a year, a BPM and the genres per track in the corpus's order, for both
  engines. Made at the first link or `bpm:` search, then with every rebuild before the new corpus takes over, and kept current by
  tag edits. A link resolves by it over all of Local, as S43's do.
- **Typed (amends S31):** `genre:` is a clause on the core's index, as `artist:` is. `bpm:128` and `bpm:125-130` are SimPlaylist's own and are
  taken out of the text before either engine sees it. Both go to Local alone, as does any text with a prefix whose value isn't
  typed yet.
- **`entity` (amends 5.5):** `kind` is also year, genre or bpm, with the key as its id.
- **Memory (amends S30's "about 100 bytes per track"):** the table is about 8 bytes per track and each genre's name once; the
  handle-to-row map a tag edit needs is a few MB at 100,000 tracks, which the own engine has already [inference].

**S49 (2026-12-24, the user's request): the source lines by keyboard (`Core/SourceWalk.h`).**
- **Why:** Down in the field went past the source lines to the tracks. Only Right and Left at the text's end reached them.
- **Down in the field (amends 3.3 and S46):** with several visible sources and text, it marks the next source, whether or not
  the results cover the Browser. On the last one it goes to the tracks. With one source, or no text, it goes there at once, as
  before.
- **The tracks:** while the results cover, the first usable row of the source marked before the walk, or the first there is; it marks its
  source as any focused row does (S46). With no usable row yet, or no embedded Browser to go to, the focus and the mark stay. Uncovered, the Browser as it is, and the mark from before the first
  Down is back, chosen or not as it was, so walking through doesn't leave the last source chosen.
- **What ends a walk:** Return, Right or Left at the text's end, Tab, a click on a source, another text, and the focus leaving
  the field. The mark stays where it is and S46's rules apply.
- **Up:** the source before; at the first source, and with one source, AppKit's.
- **Tab:** the tracks of the marked source, at once. AppKit's Tab when the focus wouldn't move: no usable row yet, no embedded
  Browser, or one with no tracks, where no key would lead back. While a settle is awaited Tab is taken and the focus follows it.
  Shift+Tab is AppKit's.
- **Up in the element's own Browser,** List and Rows, with the focus on the first track: the field, its text kept.
- **Fresh, plain keys only:** a held key's repeats and a key with a modifier never step or cross between the field and the
  tracks, with one source too. While an input method composes, Down, Up and Tab are its own.
- **Instant:** a step settles as Right and Left do. A source left before its settle came was passed over: nothing is written for
  it. One whose settle came stays in the Browser when the walk goes on there, and the mark put back writes nothing.
- **VoiceOver** says the newly marked line after Down, Up, Right and Left in the field.

**S50 (2026-12-24, the user's request): a track's radio (`shared/jl_source_api_v2.h`).**
- **The interface:** `jl_source_provider_v2` adds `related()` to a provider: the radio, album or artist of a track of its own, by the
  track's location, as a ref for its own `resolve()`. Main thread, no I/O. v1's file is unchanged, and a provider without v2
  answers nothing.
- **The menu:** "TIDAL Track Radio" after the Go to items, for one track whose source has a radio, where links are live. The name
  is the provider's. Grey while the source is signed out; in any other state that isn't ready the click says the state's text.
- **The Show:** the navigation of S43's links, with a provider in place of Local: one undo point, the seed track focused, or the first
  row without it. The label is "Radio: <title>". There is no second resolve and no "already held": asking again asks the
  source and writes again.
- **`entity` (amends 5.5):** `"{guid}/radio/<location>"`, the seed track's, cut at 1024 bytes or at the first byte that isn't UTF-8.
  The provider's id goes into no origin and no log.
- **A failure** is the strip's notice, in the provider's words ("No radio for this track"), beside the beep. When the element's page
  isn't on screen, the shell is asked for it, as for a Show.
- **A late answer** is dropped in silence when the Browser's origin or its tracks have changed since the click, whoever changed them, or
  when the user acted there. Whether a Browser panel is on screen is read when the answer comes, not at the click.
- **Style:** a kind of its own, Radio (`radio_display_style`, Rows by default), as in the display-profiles design, A.2. The strip's
  icons light and write it while the Browser holds a radio. A radio that was only sorted is one still, though its label goes as any
  sorted list's does: the list was found to be its origin's, and neither the origin's generation nor the playlist's set mark has
  changed since. An added or removed track ends it. Nothing of this is stored, so a sorted radio is the search view after a
  restart; so it is after a redone sort, which the host makes as a clear and an add.
- **When it changes:** a panel on the Browser asks in the flush that brings it the new tracks, so they aren't drawn in the old style
  first; the strip hears of it a hop later.
- **Save as Playlist** marks the new playlist `radio:tidal` in `jl.playlist.kinds`, from the Browser and from Now Playing, while the
  playlist still holds the radio by the same rule. SimPlaylist writes the radio family alone and prunes no mark, so a restored
  playlist keeps its kind. The mark goes by the provider's GUID, and only TIDAL's has one; another source's saved radio is an ordinary playlist.

**S51 (2026-12-24, the user's request): album and artist links of a source's own track.**
- **The click (amends S43):** a link on the album or artist of a track whose source answers `related()` for it goes to that source
  while its state is ready, and to Local otherwise. Year, genre and BPM stay with Local. A source that turns out to be offline, or
  doesn't answer in time, leaves the link to Local too; any other failure is the source's, in the strip.
- **The track menu:** Local's item stays, and `Go to Album "X" on TIDAL` or `Go to Artist "Y" on TIDAL` comes under it while the
  source is ready. It names the source, so its failure stays the source's.
- **Asked at a click and a menu only,** never for a row drawn or pointed at: the underline and the cursor don't know which of the two
  a click goes to. A library file costs each provider one look at its location per relation.
- **`entity`:** `"{guid}/album/<location>"` or `"{guid}/artist/<location>"`, as the radio's.

**S52 (2026-12-25, the user's request): Back in the Browser.**
- **What it does:** a button at the left end of the Browser's title bar, and Cmd+[ in any panel that shows the Browser, bring back the
  screen the Browser had before, up to 20. Backspace is as in S43: it goes to the search results and leaves the Browser as it is.
- **An entry is the tracks themselves,** their handles with the router's origin and the focused place (`core/simplaylist/BrowserHistory.h`), never
  a request to run again: no network, and a sorted or edited list comes back as it was left. An edited one comes back without its
  title, as K18 has it; a sorted one with it. One history for the process, in memory, gone at quit and when Browsing goes off.
- **What makes one:** every Show of SimPlaylist's that writes. Not a settle over a settle that stood under 3 s unedited, not the same
  tracks shown again as the same thing, not an empty Browser. A Finder open that replaces the tracks of an active Browser isn't a
  Show, so it makes none.
- **The write** is the router's `restore`: as `show`, one undo point included, but with the origin's own generation, so the playing row
  is marked again and a Play needs no copy. It never makes a Browser. A refusal beeps and changes nothing. There is no Forward;
  Cmd+Z after a Back returns to the list left, without its title.
- **After the host's undo** the Browser holds the newest entry's tracks already, so Back passes over an entry with the same set, but only
  while the Browser doesn't hold its Show: an album and then its artist with the same tracks are two screens.
- **Sets on main:** no list over 10,000 tracks is hashed for this. Its set is then unknown and counts as different.
- **The search element:** Back drops a running Show, settle or navigation of every element, never a Play or a Queue. An element whose
  own Show comes back takes it up again, so Backspace, Left and Right work there as after the Show itself.
- **Left out:** the mouse's back button, a menu item, Forward, the scroll offset, and the field's text.

## Decisions this design rests on

One line each. The body cites them by number. P9-Dn labels are P9's decisions, logged as D(255+n), so P9-D2 is D257.

- **D89:** The sandbox's Media Library has one watched folder, which holds a link to the share; a launch's library scan reads that one folder.
- **D210:** One suite switch, a configStore int: absent or 0 means classic, 1 means Browsing on (plays go to Now Playing). One switch in one place, shown in SimPlaylist's Preferences. S1 renamed its key from `jl.browsing.mode` to `jl.browsing.enabled`.
- **D211:** Role playlists (Browser, Now Playing) are created only in mode 1 and only at a need (a Play, a Show, the band's Create button, or a role-bound panel opening when no owner was ever recorded), at the end of the tab list, never activated, and found by their recorded owner GUID (`jl.browsing.owner.*`), never by name.
- **D218:** Header hygiene: each shared header wraps its body in hidden visibility and an inline namespace (`v1`); no mutable inline or static-member state and no Objective-C classes; one router Instance per component, in one .mm; gate: `nm -gU` shows no `jl_router` or `jl_pb` symbol. Why: weak symbols coalesce across bundles and would mix versions.
- **D219:** The drag contract: `com.foobar2000.jl.entities` holds an array of entity dictionaries, and a writer may put the whole list on one item (SimPlaylist: item 0, eagerly, no plain text). Reader order: the in-process capture; entities (all local: exact paths and subsongs; otherwise an ordered URL import); the archived rows; legacy TIDAL rows from item 0; everything else as before.
- **D220:** A drag from a bound panel whose playlist isn't active archives `indices` as an empty array. plorg reads `indices` against the active playlist and would insert the wrong tracks; with an empty array it refuses the drop.
- **D222:** Browsing's verbs and keys, mode 1 only: ⇧Return Play Next, ⌥Return Show in Browser, Space when stopped in a Browser panel plays the focused track, and a menu section with Play, Play Next, Add to Queue, Show in Browser, Add to Current Playlist and Save as New Playlist. Classic keys and menus are unchanged. K14 (D233) deferred most of it: W16 exposes only Show in Browser (⌥Return and a menu item); Play Next, Add to Current Playlist, the menu-section Save, ⇧Return and the `menu_keys` probe check for ⇧Return wait until TIDAL adopts the router.
- **D230:** The probe: its pin answers the switch key as 0 in every run unless the plan pins it; the router's start hook is a recorder in every probe build; SimPlaylist starts its router one main-queue hop after `on_init`, so the probe pins first. S1 moved the pin to the new key.
- **D233:** Phase 7's fresh review was accepted as corrections K2-K17. Among them K14, the scope cut stated in D222's entry.
- **D241:** The sandbox never loads plorg (it is in `EXCLUDED_COMPONENTS`); a component joins `ALLOWED_COMPONENTS` only after a grep shows it builds no path into the daily profile. The sandbox library's one watched folder (plorg's link test) stays.
- **D247:** SimPlaylist's Show writes the origin `source` "foo_jl_simplaylist" (its own file name), kind "playlist", and the source playlist's name as its label. The general rule, that an origin's `source` is the file name of the component that filled the list, is the router header's (`shared/JLPlayRouterCore.h`, `Origin::source`'s comment, ~:293).
- **D250:** Browsing is hidden in 2.0. The plumbing (router, role playlists, bands, echo, Show) stays, but no install can turn it on: no Preferences box, no Show in Browser, no ⌥Return, role bands with no Turn On. The old key `jl.browsing.mode` must stop counting, because the maintainer's daily profile holds 1 from testing. Browsing comes back with unified search, which is what fills the Browser.
- **D251:** 2.0 is not released on its own: it ships together with a way to try JL Shell, whose release needs the user's approval.
- **D276:** This design adopted for the user's review. Its fresh review (1 critical, 12 important, 24 minor findings) was accepted in full as corrections S1-S12; search itself (U1-U3) is 2.1.
- **D292:** Every sandbox launch appends one `file://YES` item, so listops compare only runs with the same launch count.
- **D293:** The sandbox base moved from the share's volume paths to the shadow link. Labels recorded on the old base aren't references for content-derived fields, so each later gate records its reference on the new base. The base's library stays one small folder of 15 files.
- **D304:** W18 missed its item 3: the 200k Show's longest block on main was 33.1 ms median against 16 ms, which calls for W18b (the Browser list policy, built only on such a miss). Since Browsing is hidden in 2.0, W18b moved to the backlog for the release that brings Browsing back.
- **D347:** JL Shell's layout precedence: in window mode the shell's own Preferences pick the layout, and the layout line's region parameters (sidebar, pages, inspector, controls, seekbar) count only under the preset "From the layout line"; `mode=tabs` reads parameters as before; SimPlaylist's trial card writes `jl_shell` alone.
- **D357:** The probe keeps reference shots only as the baseline set plus the p9s-ref-* sets.
- **D381:** The shell pins every hosted root with Auto Layout at priority 999; a hosted child hugging above 500 could shrink the window.
- **D432:** The master design's old source struct gained `quality_note`, the quality badge's tooltip (empty = none), for TIDAL's Atmos badge note. S23 moves it into section 5.4 as `badge_note`.
- **D445:** dev/simplaylist was rebased onto main on 2026-12-08, before 2.0.0. Commits from before that rebase, such as 4315d1f5, 670da404 and f550382b, are on no branch now.
- **D446:** P8-C (2.0's user docs, the changelog fold and version 2.0.0) ran as one agent on 2026-12-08. 2.0's developer docs were skipped for the release and follow later.
- **D448:** P8-C landed (docs, changelog, 2.0.0) with its gates passed, before the 2.0.0 release.
- **D451:** The 2.0 notes to the adopter sessions expired undelivered and were not resent. The adoption doc on main is the durable handover.
- **D453:** Corrections S15-S28 adopted after a drift check against simplaylist-v2.0.0 (2026-12-14).
- **D455:** U2 ships with the 50k Show cap and its strip text. W18b is built after U2's hands-on and before U3-1 (D455 said U3-3; D458 moved it), and the cap goes only if W18b's 200k block is under 16 ms.
- **D458:** This design's fresh review (2026-12-14: 0 critical, 4 important, 8 minor findings) was applied: S16, S20-S24, S26 and S28 amended, S29 added, stale body facts fixed in place. Its decisions: Show in Browser only with a visible Browser panel (S21); the 50k cap in the host after `resolve()`, and W18b before U3-1 (S22); the seventh card's slot (S20); U1-3 waits for the user's item 2 answer, and ⌘F's registry counts only visible controllers (S29).
- **D479:** U1-0's numbers and the user's answer (2026-12-16): the daily library holds tens of thousands of tracks; Shape U stays; both search engines are built, foobar2000's index and SimPlaylist's own text index, chosen by a setting, with query syntax always on the core's index (S30).
- **D482:** U1-2's open rules, decided by the orchestrator (2026-12-16): capitals-only syntax keywords, prefix values, words beside a prefix in the own index's eight fields, double quotes split, narrowing on folded words for the own index only, no album or artist query text, and SearchSession's unworded lines (S31).
- **D483:** U1-3's open rules, decided by the orchestrator (2026-12-16): Local's identity and states, the corpus built at the first search with each engine on demand, freshness by dirty marks and a 2 s gap, kept hits per corpus, resolve's sort, the host's discovery, polling and Show rules, and the engine setting's control deferred to U2 (S32).
- **D488:** U1-4's rules, decided by the orchestrator (2026-12-17): three fake sources registered from the environment, the trial's steps and pass bounds, the session's page cap, the classic `# search_idle` flag, and the status enum renamed `jl_source_status` (S33).
- **D489:** U2-1's rules, decided by the orchestrator (2026-12-17): the element's GUID, the embedded Browser's chrome at most minimal, its own instantiate mark, the strip's notice, Return's texts and focus, and the `jl_browser=none` notice (S34).
- **D490:** U2-1's trial, decided by the orchestrator (2026-12-17): the reference index for the strip's counts, the 10k pair and its p95, the draw timed from the flush, one Cmd+Z per Show, and the three launches (S34).
- **D491:** The first sandbox runs crashed in Local's completion hop: a block kept a C++ reference to a vector gone by the hop. The block holds a copy now, and a `block_captures` test suite fails on any block that uses a reference parameter (2026-12-17).
- **D492:** U2-2's card, decided by the orchestrator: "Browsing and Search" as the seventh column card, its contents and order, the engine pop-up as a Preferences control row (S35).
- **D493:** U2-2's prompt: design 3.2's text, [Not Now] [Turn On Browsing] under it, Turn On writing the card's switch and running the same Return once applied (S35).
- **D494:** S21 as built: one process-wide test of a visible Browser panel for the menu item and Option+Return, which beeps without one (S35).
- **D495:** `search_host`'s fixes: a key that leaves the normalized query unchanged is out of the p95, and the storm's script stays within the limit (S35).
- **D496:** `--browsing-hidden` in an offered build: both bands show [Turn On…], and the `new` run is a negative control (S35).
- **D497:** No `--clear-roles`: `search_flow`'s `turn_on` asserts the first-use state instead (S35).
- **D498:** U2-3's Cmd+F: the rule and a weak registry in `SimPlaylistMenuSearch.h`; the element's root takes Cmd+F only with the focus inside (S35).
- **D499:** The default search engine is SimPlaylist's own index, the user's choice once both met their targets (2026-12-17; S36).
- **D500:** The fresh review of S31-S35 (2026-12-17): its fixes and what it recorded unchanged (S36).
- **D501:** Section 9 item 13, answered yes by the user (2026-12-17): JL Shell's Playlist page offers "SimPlaylist with Search", which adds a Search page (S36).
- **D503:** The shell plan's fresh review (2026-12-17): Search goes after the Playlist page, as the shell opens on its first page at every launch; a line's `titles=` keeps its labels (S36).
- **D512:** The first host runs of `turn_on` (2026-12-18) counted 3 writes: the switch, the router's owner key for the Browser it made, and the panel's `scroll_anchor.*` for the playlist it now shows (named on the second run, which records other keys with ids masked). The trial counts owner keys and view state apart; the check is that no other setting is written.
- **D521:** The hands-on plan revised with every review finding (2026-12-18): H4 becomes find and jump, not a filter, with S37 for the Cmd+F change; H5 is Cmd+Shift+F through a local key monitor and a shared notification the shell answers (S37).
- **D522:** The user approved H4 (Cmd+F finds in the panel's playlist, find and jump, not a filter) and H5 (Cmd+Shift+F goes to the search field) on 2026-12-18 (S37).
- **D524:** The user (2026-12-18): H7 "ok ok": the first test splits Local into two lines, Library and Elsewhere, as the hands-on plan proposed it, a test setting, off by default (S40). The same answer kept a kind's display profile to its style alone, which belongs to the display-profiles design.
- **D539:** The shell batch on dev/shell-search accepted (2026-12-18): the Browser page's name, its fold per page, the page request and the playlist swap. SimPlaylist's texts follow the rename (S38).
- **D545:** W18b met item 3 (2026-12-18, run11, label w18b1): the 200k Show's longest block of panel work on main 6.5 ms median, 6.6 highest, against 16; by D455 the 50k cap goes (S39).
- **D547:** The U3-1 plan (2026-12-18) and the orchestrator's answers: (1) H7's switch in the search strip's right-click menu, so Preferences stays as it is for classic users; (2) Return on a track row plays the tracks the source sent, up to 10; (3) design item 12 is the sections covering the Browser while typing. Accepted with them: ↓ from the field to the first result row, artist rows by `%artist%`, a container Show labelled with its name (S40).
- **D548:** The U3-1 plan's fresh review (2026-12-18), applied: mac-volume track drags through `dragPromise` and no Move; the core engine measurable through the host, with a baseline; tracks and counts first, albums and artists in a later delivery; "+" past the 2,000-hit window; one tested dedup; the cover by alpha 0; stale rows inert. Its questions decided: ⇧Return dropped from result rows and `playNextFound` not built, a later item; a link or `/Volumes` path to a library file counting as Elsewhere is accepted for a test setting and said; the "(Test)" item ships in Release, off by default (S40).
- **D549:** The revised U3-1 plan (2026-12-18): ⇧Return on a result row acts as Return, as Shift does in the Browser; P0 first (S40).
- **D550:** U3-1 P0, the core engine judged through the host (2026-12-18), probe and report only (S40).
- **D551:** U3-1's baseline, run14 (2026-12-18): own p95 6.96 ms, core last keys 456.51 ms, Return p95 88.5 and 64.0 ms. Under the core engine the host trial's Hang row fails on code from before U3-1 (20.28 ms against 16): the one failure allowed under core, in BACKLOG. P1 accepted with its deviations: Show all's placeholder, slots kept or not decided at a source's end, the 150 ms syntax debounce (S40).
- **D552:** U3-1 P1 accepted (2026-12-18, run15): the core's Hang failure is the hang step alone, where foobar2000's index build finishes, not P1 (S40).
- **D553:** U3-1 P2 accepted (2026-12-18, run16): Local's albums and artists in a second delivery, "N+" past the window (S40).
- **D554:** P2's follow-ups and P3 accepted (2026-12-19): a search expires past its deadline, the Hang rule stays strict; the Browser kept out of the accessibility tree by the root's `accessibilityChildren`, an Inspector check by hand owed; the `nextWake` spin found (S40).
- **D555:** run17 on P3 (2026-12-19): flow 4/4, listops, refshots and the benchmark as before; the Glass shot was byte for byte the dark one, sent back (S40).
- **D556:** `nextWake(now)`, the Glass shot's fix and U3-1 P4 accepted (2026-12-19). Left unfixed from the review: a large container's queue loop on main, `act()` throwing in `on_resolved`, a duplicate location and subsong (S40).
- **D557:** The results' clipping fix and U3-1 P5 accepted (2026-12-19): a file URL, a promise, or entities only for a missing file, Copy only. Left unfixed: the result drag's promise, made with `reads:nil`, isn't withdrawn after the drag; the entities-only item matches the panel (S40).
- **D558:** U3-1 P6 built (2026-12-19); run20's "Sections while typing" failures sent back as a suspected regression with the split off (S40).
- **D559:** U3-1 P6 accepted (2026-12-19) with the busy attribution, the split launch's refused-pin check and the reopen's focus fix. run21 interleaved builds: run20's failures were wall-time noise, typical picks about 13.5 ms against 16 (S40).
- **D561:** The U3-2 plan's questions and its fresh review answered (2026-12-19): a pass while typing is judged on its CPU and waits under 16 ms, with a 33 ms wall ceiling, a median off-CPU guard and a recurrence guard; the host trial's Hang step keeps its wall rule. In the stream trial, rows moving between Return and an Enter-only source's outcome, and a source turning ready or hidden mid-text, are reported, not judged; `--search-stream` is its own mode; draw time is reported; "Sections while streaming" failing on CPU is a product finding that doesn't block U3-2's exit, only the ceiling does; lower-bound counts for remote providers are U3-3's (S41).
- **D564:** The user's hands-on of U3-1 (2026-12-19, SimPlaylist 764f5afc): five asks for a hands-on plan. K1 Backspace in the Browser goes back to the results preview, and SimPlaylist never removes tracks from the Browser playlist; K2 a search mode setting, Preview (today, default) or Instant (the Browser fills as you type); K3 Rows gets its own column set, fewer by default, edited with the custom column creator and both styles' lists; K4 the result drag into plorg (SimPlaylist's half); K5 the split switch: say where it is, and give it a Preferences entry or not (S43, S44).
- **D565:** The hands-on plan's fresh review answered (2026-12-19): Back only while the Browser still holds the element's Show, on a fresh key-down, repeats swallowed; no write for an unchanged query in Preview too; Instant is the user's opt-in answer against 9.3 and section 10, local sources only; both settings in Preferences' Search section and the strip's menu on the whole strip; S43 before K1's code; Rows' columns with their own keys and slots (S44); a Move drag into the Browser becomes a copy; foobar2000's Edit-menu commands accepted, as a removal-refusing lock would make every router's Show fail (JLPlayRouterCore.h:886). The same day U3-2 P1b was accepted (S41).
- **D567:** S43's fresh review answered (2026-12-19): Instant's hit ceiling is a rule, sized so the measured main pass (the Show plus the panel) stays at about 8 ms, half the budget, for others' unmeasured callbacks; above it Instant doesn't write and the strip shows the count with "↵ to show"; the same-key skip's key includes the search generation, the engine and the source; no settle during IME composition; a pending settle is cancelled by focus or a mouse-down in the Browser, and a running one's write is dropped after Browser input; every amended section named; Back moves focus before it covers; the probe pins `search_mode`; Back survives a sort: a reorder keeps the hold, a change of the set ends it (S43).
- **D569:** Navigation from the Browser (2026-12-19, the user's ask): the Artist and Album text clickable (List columns, List group headers, Rows' artist line, Rows' columns once K3 lands) and "Go to Album" / "Go to Artist" first in the track menu; artist and album only. Decided: the existing container resolve (LocalGroups' keys) over all of Local, the split ignored, Shown as an album or artist row's Show; the field keeps its text, so Back returns to its results; the Browser's focus on the track the navigation came from when the Show holds it, else the first item; links only in a panel showing the Browser while a jl_search exists; the drawn text only, underlined with a pointing hand on hover; mouse-down selects as today, a plain single click navigates on mouse-up, a second click inside the double-click interval after a navigation is swallowed; columns link when built-in Artist or Album, or a custom column of exactly %artist% or %album%; Album Artist doesn't; a header links to the album when all its tracks share the first one's album key, else the artist, else nothing, checked on first hover and cached; the menu items act on the clicked row's track, hidden when the key is empty, shown in every panel when a jl_search exists and Browsing is on, a separator before Show in Browser; Grid gets the items only; no new key, no setting (S43).
- **D570:** K6 drafted (2026-12-19). Its nine drafter's choices accepted: the element that runs a navigation, the same-target no-write, the 200-track header cap, Rows' headers linking, a header's first track, first responder, the beep, 50-character menu titles, the menu's visible-Browser condition. Reversing D569's click rule: a link click navigates only after the double-click interval passes with no second click, so a double-click on link text plays as anywhere in the row; a second mouse-down, a drag, a modifier, a key press or a change of the Browser's contents during the wait cancels it (S43).
- **D571:** D570 applied to the plan's K6 and S43 (2026-12-19). The drafter's two gaps in its rule accepted: Caps Lock and fn don't cancel; the panel losing first responder, or its links turning off, cancels (S43).
- **D572:** K6's fresh review answered (2026-12-19: 0 critical, 6 important, 10 minor, 1 question), all applied: Local's session source resolved with its scope overridden to All, so the deadline, one resolve at a time and K1's hold apply; "an element exists" read at hover, click and menu time, never cached; no hover under the results' cover; header kinds after a scroll or reload from the cache only, an undecided one on a later main-queue turn; menu titles cut by code points, never nil; the view names the right-clicked track (List row, header, Grid tile); the cursor set on each hover change; at the wait's end a held button or a queued press or key cancels; Browser input during the resolve drops the write; an app-wide event monitor while a navigation waits; the source track found by handle, then by NFC path and subsong; no link over an empty key or "?"; the navigation's own outcome path with the strip's spinner; the field's text as the Show's query; 3.4's undo count 0 for the same target; K3's Rows-column link test. Q1: in Rows the album is reached through a header or the menu until K3 adds an Album column; no cover link (S43).
- **D574:** The user approved the hands-on plan K1-K6 and S43 (2026-12-19). Order: K4 and K1, K2 and K5, K6, U3-2 P2-P5, then S44 and K3 (S43).
- **D575:** K6 widened on the user's message (2026-12-19): the Artist and Album text links in every playlist panel with Browsing on and a reachable jl_search element, group headers only in the Browser; reachable includes an element on a hidden shell page, which the Show brings up, for the menu items too (S43).
- **D576:** The widening's fresh review answered (2026-12-19: 0 critical, 5 important, 8 minor, 1 question), all applied: input anywhere drops a navigation from another playlist until its outcome, the page comes up for a same-target navigation too, one more resolve when the corpus was out of date, scrolling cancels the wait, and Backspace goes to the field, not back to the playlist (S43).
- **D582:** Instant's ceiling lowered from 30,000 to 15,000 tracks (2026-12-20): passes of 17-30 ms near 30,000 against 16. The cost check measures the Show and the panel's refresh, which grow with the tracks (S43).
- **D583:** K2 and K5's fresh review answered (2026-12-20: 0 critical, 2 important, 7 minor, 2 questions): the results stay while the focus is in them; Down's focus moves on landing only while the field has it, at once while the source isn't ready; the focus in the Browser drops a running fill; an element on a hidden page fills nothing; over the ceiling the results come once the typing pauses (S43).
- **D584:** The trial holds S41's rule to the fills near the ceiling, as S43 says, and reports the others (2026-12-20): a full draw waits for the window server at its commit, whoever ends the transaction, and the first fill, Down and key-by-key typing draw twice or wait longer, 12-45 ms at any count (S43).
- **D594:** S44 drafted for columns in Rows (2026-12-20), the plan's gaps filled: a Width field in Rows' list, a missing built-in value blank, Rows' Duration always `[%length%]`, Playing, Title and Artist stored but not shown, custom ids recovered from both layouts (S44).
- **D595:** S44's fresh review answered (2026-12-20: 0 critical, 6 important, 10 minor, 1 question): only Duration alone is sized to its text; a queue change clears both styles' caches; the last column shrinks, then goes, before the title does; Rows' set loads as the style becomes Rows, read-only in a preview; its document is read for lost ids only when the catalogue needs repair; both Preferences pages follow posts and change by id over a fresh read (S44).
- **D597:** U3-2 P2-P4's fresh review (2026-12-20: 1 critical, 2 important, 6 minor, 2 questions) and first run (8 of 12 checks failed, most as the fakes' identities were built over at load) answered in one round; a source's own rows moving at its end is wanted in one step and fails elsewhere (S42).
- **D598:** U3-2 accepted on 2935007d (2026-12-20): the stream trial twice, the host trial and seven search-flow launches pass; "Sections while streaming" noted. Own rows may move at their source's end: providers end with their last page, the layout stays (S42).
- **D599:** U3-2's regression rows (reference shots, benchmark, the other trials) run once, on K3's final build, since U3-2's Release binary is the one before it byte for byte (2026-12-20).
- **D600:** K3's choices where S44 is silent accepted (2026-12-20; S44, "As built").
- **D601:** K3's fresh review (2026-12-20: 0 critical, 0 important, 3 minor, 1 question) answered in b4fa1bf1: two edits in a row of custom columns stored with no ids, and Escape with a change waiting, were lost or stale; the styles trial fails on a preview that writes.
- **D602:** K3 accepted on b4fa1bf1 and installed (2026-12-20). The same run closes U3-2's regression rows (D599): all pass but the search flow's two timing checks, which fail alike on the build before K3, run in turn with it on a slow hour.
- **D604:** U3-3 (2026-12-22): `jl_source_api.h` v1 frozen with the draft's layout, GUIDs and values; no lower-bound total; the missing rules in its comments; a mix with a location plays as a track; a provider guide (S45).
- **D606:** The user (2026-12-22): Return kept showing the source last touched; asked for arrow keys between sources, a visible place for "Elsewhere" and SimPlaylist's Preferences in the Browser's right-click menu (S46).
- **P9-D2 (D257):** Browsing is hidden by `kBrowsingOffered = false` and a pure `effectiveBrowsingMode(probe, offered, stored)`, used by SimPlaylist's router `readInt` hook for the switch key only; with offered false the store is never read. Its "`shared/` is untouched" is amended by the key rename (section 4.1).
- **P9-D3 (D258):** The Browsing box is removed from Preferences, and `storeBrowsingMode` and `setSharedConfigInt` are deleted once nothing calls them, so no release build can write the key.
- **P10-D2:** SimPlaylist's Preferences lays its cards out in a fixed table for 2, 3 and 4 columns; views are moved between columns, never rebuilt.
- **P10-D4:** Try JL Shell is the last card, wide, at the left under every column.

---

## 0. What will be done

1. **A second layout element, `jl_search`, served from SimPlaylist's own binary.**
   - It has its own name and GUID. It is not a `simplaylist` parameter.
   - It is a search field, a results strip, and below them an embedded SimPlaylist panel bound to the Browser.
   - It works in classic layouts, and in a shell page as the shell is today.
2. **Typing only reads.**
   - Each keystroke searches off the main thread and updates the strip: counts first, sections later.
   - No keystroke ever writes a playlist.
3. **Enter fills the Browser** through the existing `Router::show`: one undo point, origin `kind "search"`, label = the text as typed. From there the paths built in phase 7 do the rest:
   - Return or double-click forks into Now Playing.
   - Q queues and ⇧Return plays next.
   - A drag carries entities (W10). plorg accepts it once it reads entities (brief 8.3).
4. **The Browsing switch key is renamed in `shared/`**, from `jl.browsing.mode` to `jl.browsing.enabled`. P9-1 does it, before the handover goes out, and 2.0 ships it.
   - The old test value then never counts again, in any component.
   - No adopter needs a hook, and one switch serves the whole suite.
5. **Browsing comes back in the release that ships `jl_search` (2.1).** Four things bring it back:
   - P9's `kBrowsingOffered` flips;
   - a "Browsing and Search" Preferences card;
   - an inline prompt in `jl_search`;
   - the role band's Turn On.

   A user who never adds `jl_search` sees one unticked card and nothing else.
6. **`shared/jl_source_api.h` v1**: a multi-provider service.
   - Calls are made on the main thread, return at once, and give back a cancellable task.
   - Delivery comes back on the main thread, with borrowed views.
   - A Local provider in SimPlaylist is the reference implementation.
   - TIDAL and Cloud Streamer become providers in their own branches.
7. **Facts before UI.** A census and a keystroke-cost trial in the probe (U1-0) come first. They run as their own `--search` trial, outside the classic smoke trial, so they can't hold up 2.0. They answer master §13 Q1 (does the Mac core have the index?) and decide the local corpus.
8. **Handover.** Two briefs, TIDAL and Cloud Streamer, plus a short plorg note. They go out once P9-1, W9 and U0-2 have landed.
   - Adopt the router and the drag contract now.
   - Build the search seams now.
   - Register as providers once v1 freezes.

---

## 1. Placement

**Decision: option B.** A second `ui_element_mac`, `jl_search`, registered by foo_jl_simplaylist. Not a separate foo_jl_search_mac, and not `simplaylist jl_view=search`.

| | A: separate foo_jl_search_mac | **B: `jl_search` in SimPlaylist's binary** | C: `simplaylist jl_view=search` |
|---|---|---|---|
| Cost for classic users | None unless installed | Estimated +0.25-0.5 MB on the 6,472,720-byte Release binary [inference: about 2-4k lines on 51k]. One more static factory; a singleton made only when enumerated (SDK service.h:680-685, :759). No `on_init` work, no index and no callback until a layout names `jl_search` | As B, plus a branch in the instantiate and controller code every classic panel runs (Main.mm `simplaylist_ui_element::instantiate`) |
| Shell slot | Works by name | Works by name (`JLShellInstantiateElement`: enumerate → `match_name` → `instantiate`, shell `JLShellHost.mm` ~:25-36) | **Fails**: a slot passes only `{jl_host, jl_slot}` (`JLShellSlot.mm:88`) [verified]. Needs per-slot parameters the shell doesn't have |
| Router and Browsing gate | A second `jl_router::Instance` with its own gate to keep in step | SimPlaylist's one Instance (`PlayRouterService.mm` ~:140) and one gate | As B |
| Embedding the Browser with SimPlaylist's view (Rows/Grid, band, echo, [Save], undo) | Only by instantiating SimPlaylist's element by name across binaries; breaks when SimPlaylist is missing or older | Direct child: `[[SimPlaylistController alloc] initWithParameters:@{@"jl_bind":@"role:browser", …}]` | One controller with two personalities |
| SDK-free view boundary | Its own SDK-free UI | New SDK-free views listed in `check_sdk_free.sh`; `SimPlaylistView*` untouched | Search code enters `SimPlaylistController`'s init path |
| Sandbox probe | Must pass K19's grep to join `ALLOWED_COMPONENTS` (`probe_sandbox.sh:132-136`); the probe lives in SimPlaylist, so it would drive search across binaries | The existing probe, pins, census and trial kinds | As B |
| Release cadence | Independent; new pipeline, version.h, README, jl_dependency entry | Rides SimPlaylist's releases. This branch owns both anyway | As B |
| Provider registry | API in shared/; host and Library provider in the new binary | API in shared/; host and Local provider in SimPlaylist | As B |
| Moving out later | — | Cheap: layouts store names, not binaries (`ui_element_mac.h:11-12`) [verified]. The factory moves, the name stays (never register both at once) | Locks the name to `simplaylist …` |

**The user's idea on its merits.** The idea was: "part of simplaylist, just allowed to be rendered as a standalone component using params (similar to the lines feature)".
- **"Part of SimPlaylist": kept.** Same binary, branch, probe and releases.
- **"Rendered standalone": kept.** It is its own layout line.
- **"Using params": kept, with one change.** The element takes parameters like `jl_bind` does (`jl_browser`, `jl_style`, `jl_chrome`). The choice between list and search is the element's name, not a parameter on `simplaylist`, for three reasons:
  1. a parameter-selected mode can't sit in a shell slot;
  2. one name per personality keeps the classic controller free of a second mode;
  3. a name survives a later move to its own binary.

**Rejected:**
- **A.** It buys an independent version number nobody asked for. In exchange it costs a second router Instance and gate, embedding the Browser across binaries, and a new sandbox component.
- **C.** It fails the shell test.
- **A `jl_view=search` alias next to B.** It gives two spellings, and the alias still can't go in a shell slot.

**Master design changes to log as decisions:**
- §7's provider table: Local lives in foo_jl_simplaylist.
- §12 C: `jl_search` is built in SimPlaylist.
- §13 Q1 is answered by U1-0.

---

## 2. The element

### 2.1 Registration [inference; pattern verified in Main.mm and ui_element_mac.h:5-17]

- **Where:** `jl_search_ui_element : ui_element_mac` in a new `extensions/foo_jl_simplaylist_mac/src/Integration/SearchElement.mm`, with its own `FB2K_SERVICE_FACTORY` (SDK service.h:759).
- **GUID:** a new GUID, generated with uuidgen in U2-1.
- **`match_name`:** a pure `searchElementMatches(name)` in Core: an exact `strcmp` against `jl_search`, the same compare `JLMatchesLayoutName` makes, with no aliases (an alias can never be dropped later). It never calls `JLMatchesLayoutName`, which matches SimPlaylist's own names.
- **`get_name`:** returns "JL Search". `get_name` and `get_guid` are "Reserved for future use" (ui_element_mac.h:13-16) [verified]. The shell reads `get_guid` to refuse hosting itself, and as the element's identity for its one-of-each rule (S17).
- **`instantiate`:** unwraps the NSDictionary as `Main.mm` does. The constructor is empty: no SDK call.

### 2.2 Parameters

Parsed by `SearchHostParams` with `PanelHostParams`' rules: exact keys, ASCII case-insensitive values, unknown keys ignored.

| Key | Values | Default | Effect |
|---|---|---|---|
| `jl_browser` | `embedded`, `none` | `embedded` | `embedded`: the lower part is a `SimPlaylistController` with `jl_bind=role:browser`. `none`: field and strip only, for layouts that already have a Browser panel |
| `jl_style` | as W8 | the global style | Passed to the embedded Browser |
| `jl_chrome` | `full`, `minimal`, `none` | `full` | The strip's border; passed to the embedded Browser |
| `jl_host`, `jl_slot` | from the shell | — | Read as SimPlaylist reads them; passed to the embedded panel (`jl_host=shell` gives a transparent background) |

### 2.3 Structure

- **`JLSearchController`** (SDK side). It owns:
  - its session with the source host;
  - the embedded `SimPlaylistController`, which gets its own `instantiate` mark, so the probe counts it as a panel;
  - the router calls, through new `PlayRouterService` functions whose signatures use only SimPlaylist and SDK types, so no `jl_router` symbol is exported.
- **SDK-free views, added to `check_sdk_free.sh`:**
  - `JLSearchBar`: an NSSearchField;
  - `JLSearchStripView`: one status line per source in U2, sections in U3.
- **Pure Core with table tests:**
  - `SearchHostParams`;
  - `LocalQuery`;
  - `SearchSession`;
  - `searchOrigin`;
  - `searchElementMatches`;
  - the ⌘F rule (a UI header, S35; Cmd+Shift+F's since S37, and Cmd+F's find in `Core/PlaylistFind.h`).
- **Frame rule.** The search controller places the child controller's root view as any host does. `SimPlaylistView` stays the only writer of its document frame (VIEW_BOUNDARY "The frame").
- **Layout.** A vertical stack: the field (fixed height), the strip (sized to its content), and the Browser (fills the rest).
  - U2: the strip is 1-3 lines, so both stay visible.
  - U3: while the field has focus and its text differs from the last Show, the sections cover the Browser. Enter, Esc or ↓ into the Browser uncovers it. This is the user's "swap to the browser view".

### 2.4 Shell and recipes

- **Shell, as it is today:** `jl_shell pages=jl_search,simplaylist sidebar=plorg`. The search page carries its own Browser; plorg in the sidebar is the drop target. Nothing changes in the shell.
- **Classic layout:** `splitter vertical { jl_search ; plorg }`.
- **Power layout:** `jl_search jl_browser=none` next to `simplaylist jl_bind=role:browser`.
  - With `jl_browser=none` and no live Browser panel in the process (SimPlaylist's bound-panel tables already count them), Enter says: "Results went to the Browser playlist. This layout has no Browser panel. [Copy Browser Panel Line]".
  - Show never activates the Browser (K12).

### 2.5 ⌘F

**Amended by S37:** this is now Cmd+Shift+F's rule, with the shell asked for its page before the core's search item; Cmd+F finds in the panel's playlist.

- When the window holds a live `jl_search`, ⌘F in any SimPlaylist panel, or inside the element, focuses its field with the text selected.
- Otherwise ⌘F runs the core's search item, as it does today (`SimPlaylistMenuSearch.h`).
- The rule is pure, `searchKeyAction(hasSearchInWindow)`, backed by a weak in-process registry of live search controllers keyed by window.

### 2.6 Classic unchanged

`simplaylist_ui_element` gets no new branch. `SimPlaylistController` gets one: its ⌘F asks the section 2.5 rule. The proof is the classic gate set (section 7). **Amended by S37:** Cmd+F in a panel finds in its playlist for classic users too; foobar2000's search dialog stays in its menu.

---

## 3. The flow

### 3.1 Decision: keystrokes never write the Browser

What writes the Browser, one `router.show` and one undo point each:
- Enter in the field;
- Show All on a section (U3);
- Return on an album, artist or playlist row (U3);
- ⌥Return on a track row (U3).

Play from a result row writes Now Playing. Typing writes nothing.

| Step | When | Thread | Cost | Source |
|---|---|---|---|---|
| parse (`create_ex`) + `search_index::search` | each keystroke | provider worker | **unmeasured**; target p95 < 30 ms at 100k (master §12) | U1-0 |
| deliver, update the strip | each keystroke | main | < 1 ms for counts or ≤ 30 rows [inference] | U2-1 trial |
| sort the hits for the Browser | Enter | provider worker | **unmeasured**. Formatting alone, as a bound: 8.5 ms warm at 10k, 130 ms warm at 50k; cold 520-549 ms at 10k and 1,023-1,084 ms at 50k | [measured] knowledge_base/12 §10 |
| `Router::show`: undo point, clear, add, order hash, origin | Enter | main | same shape as the measured fork: 1.9 / 2.1 / 1.8 ms and 1.6 ms at 10k; 8.1 and 7.9 ms at 50k | [measured] p7-bc-router.report.md :47, :71 |
| Browser grouped draw | after Show | main | active-path full replace 10k→50k: first grouped draw 12.7 / 11.5 ms, whole list 30.3 / 29.4 ms; 50k→10k: 9.2 / 8.4 and 17.7 / 16.3 ms. Bound path **unmeasured** (W18) | [measured] p6-d-tip-edits.report.md :179 |

**Why not per keystroke:**
- Each Show adds an undo point, a property write, a playlist write that the core saves, and a playlist callback in every component.
- Eight letters would be eight "Back" steps in the Browser's undo (each Show is one Back step: holds_after_undo=0 [measured]).
- `Router::show` refuses an empty list (JLPlayRouterCore.h:882) [verified], so intermediate "no results" couldn't even be shown.
- Master §9.2 already says Enter writes the Browser.

### 3.2 Screens

0. **No `jl_search` in the layout.** Nothing changes (section 4.4).
1. **`jl_search` added, Browsing off.**
   - The field works: searching only reads.
   - The embedded Browser shows its band: "Browsing is off [Turn On…]" from 2.1, "Browsing isn't available yet" before.
   - The first verb (Enter or Play) shows an inline prompt: "Search results go into a Browser playlist, and playing from it fills a Now Playing playlist. Your own playlists stay untouched. A Browser playlist is added now, and a Now Playing playlist when you first play. [Turn On Browsing] [Not Now]".
   - [Turn On Browsing] runs the Preferences card's own write of `jl.browsing.enabled = 1`.
   - Nothing is written before that click.
2. **Typing "coltr".**
   - The strip updates per keystroke: "Local — 1,204 tracks ↵". The ↵ marks what Enter will show; ↑/↓ in the field move the mark between sources (U3).
   - A syntax error shows on that source's line with the exception text, as the SDK advises (search_tools.h:62, :78) [verified].
   - Nothing is written.
3. **Enter.**
   - The host calls the targeted source's `resolve({kind: query, id: text})`.
   - Local returns all hits sorted (section 5.5). A spinner shows in the strip after 150 ms, and the next keystroke cancels the sort.
   - Then `PlayRouterService::showFound(handles, origin)` runs: one undo point, the Browser cleared and filled, the origin written.
   - Focus moves to the embedded Browser, and its first row gets focus.
   - The band reads "Browser · coltrane [Save]".
4. **Play.** Return or double-click in the Browser panel runs SimPlaylist's own fork, `forkFromBrowser`, not a lock path: Now Playing gets the list and plays from that row. Its band reads "Playing from coltrane", and the Browser shows the echo.
5. **Drag.** Rows dragged from the embedded Browser carry `kEntities` on item 0 (W10).
   - They drop in order into SimPlaylist today.
   - Until plorg reads entities, plorg refuses them: D220 archives empty indices for a bound panel, and plorg returns NO (`PlaylistOrganizerController.mm` `handleSimPlaylistDrop` ~:1757) [map].
6. **Refine and Enter again.**
   - That is a second Show and a second undo point.
   - ⌘Z in the Browser goes back to the previous Show; the band goes plain when the list differs (K18).
   - [Save] makes an ordinary playlist (`router.save`).
7. **No matches.** Enter writes nothing. The strip says "No matches in Local". The Browser keeps its previous list.

**U3 additions (sections):**
- Below the local line come sections with fixed slots: Tracks 4, Albums 3, Artists 3 (Mixes as Tracks), then "Show all (N)". The host asks each provider for at most 10 rows per kind; Show All goes through `resolve(query)`.
- Placeholder rows hold the slots while a section waits. A drawn row never moves; later pages only fill empty slots.
- TIDAL starts 400 ms after typing stops (its `debounce_ms`); Mixcloud the same.
- SoundCloud reads "Press Return to search SoundCloud" (`jl_cap_enter_only`).
- Section order is fixed: Local, then a table of known source GUIDs (TIDAL, Mixcloud, SoundCloud), then others by name. Enumeration order is unspecified.

### 3.3 Keys

| Where | Key | Does |
|---|---|---|
| window (SimPlaylist panel or element) | ⌘F | focus the field, text selected (S37: now ⌘⇧F; ⌘F finds in the panel's playlist) |
| field | type | search; strip and sections update; nothing written |
| field | Return | Show the marked source's full result; start Enter-only sources |
| field | Esc | clear the text; if already empty, focus the Browser |
| field | ↓ | U2: focus the Browser. U3: first result row |
| result row (U3) | Return / double-click | track: Play its section's loaded tracks from this row, in natural context (List; Single for mixes). Album, artist, playlist: Show |
| result row (U3) | ⌥Return / ⇧Return / Q | Show the section's tracks / Play Next / Add to Queue |
| Browser | as SimPlaylist phase 7 (D222) | fork-on-play, Play Next, queue, ⌘Z = Back |

### 3.4 What lands where

| Action | Browser | Now Playing | Undo |
|---|---|---|---|
| typing | — | — | — |
| Return in field (≥ 1 hit); Show All; Return on a container row; ⌥Return on a track row | replaced | — | 1 Browser point |
| Return on a track row (U3) | — | replaced, plays | 1 Now Playing point |
| Return in the Browser | — | fork (StartOnly on repeats) | 0-1 Now Playing point |
| drag to plorg | — | — | plorg's own point (once it reads entities) |

### 3.5 States in the strip

| State | Text |
|---|---|
| empty field | "Type to search your library and playlists. Return shows the results in the Browser." (S36, S46) |
| Local corpus empty, or the library has no folders (if Library-only) | "No Media Library folders [Set Up…]" → `library_manager::show_preferences()` (library_manager.h:53) [verified] |
| library still loading | "Library is loading…" until `library_manager_v4::is_initialized()` (library_manager.h:99-106) [verified] |
| query syntax typed | Local runs it; remote sections read "Query syntax searches Local only" |
| signed out | "Sign in to search TIDAL [Sign In…]" → `open_settings()` |
| a search still running past 15 s (a provider that declares a longer deadline) | "still searching…" on that source's line |
| offline / rate limited / timed out | "TIDAL is offline" / "TIDAL is busy" / "TIDAL isn't answering" |
| yt-dlp missing | "SoundCloud needs yt-dlp [How…]" |
| a provider threw | section hidden for the session; logged once |

---

## 4. How Browsing comes back

### 4.1 The gate: rename the key in shared/ (amends P9-D2's "shared/ is untouched")

[verified]:
- The router's single mode read is `browsingOn()`, which returns `readInt(kModeKey, 0) == 1` (JLPlayRouterCore.h:747).
- `kModeKey = "jl.browsing.mode"` (:91).
- Without a hook, `SdkHost::readInt` reads configStore directly (JLPlayRouter.h:297-300).
- P9-1 hides Browsing only inside SimPlaylist's hook, through `effectiveBrowsingMode(probe, kBrowsingOffered, stored)`.

So TIDAL or Cloud Streamer, adopting the header as it is, would read the maintainer's stale 1 and turn Browsing on in that component.

| | G1: P9 as designed, each adopter copies a gate hook | G2: `Hooks::offered = false` in shared/ | **G3: rename the key (chosen)** |
|---|---|---|---|
| Stale `jl.browsing.mode=1` | Counts again in SimPlaylist the moment the constant flips | Counts again in each component when it sets `offered` | Never counts again, anywhere |
| One switch for the suite | Yes, if every adopter flips in lockstep | No: TIDAL stays off after the user turns Browsing on, until TIDAL ships `offered=true` | Yes: SimPlaylist's prompt writes the new key and every router copy reads it |
| Adopter work | A hook plus a release to flip it | A field plus a release to flip it | None (default Hooks) |
| Cost | Nothing in shared/ | `Hooks` layout change, so namespace v2 | One mechanical change over the literal key in src, Tests (fixtures included), Scripts and docs: about 68 literal and 19 `kModeKey` references [verified, grep] |

**Details (P9-1):**
- `kModeKey = "jl.browsing.enabled"` (int; 1 = on, anything else off). This amends D210's key and D230's pin.
- `kRouterVersion` stays 1, so the lock name still says "router 1", and the "(router 1)" checks in JLPlayRouterCoreTests, OpenPathProbe and probe_report.py keep passing.
- The inline namespace stays v1: no layout or signature change (the header's own rule, JLPlayRouterCore.h:19-20).
- **Ordering:** the rename is part of P9-1, which already rewrites this exact code. So it lands before the handover goes out, and 2.0 ships it.
- Nothing has shipped the old key outside SimPlaylist, and P9-D3 deletes every writer, so nothing writes the new key until 2.1's prompt or card.
- **Consequence for the maintainer:** Browsing stays off on the daily profile after 2.1 until it is turned on again through the new card or prompt. Intended: the real first-use path then gets exercised.
- **Why the rename beats deleting the stale key from the daily profile:**
  - It needs no write to the user's profile and no restart.
  - One switch serves the whole suite.
  - P9-1 already rewrites this exact code.
- Deleting the old key at a restart (with the user's yes) stays an alternative for the user to pick instead.

### 4.2 Turn-on points (U2-2)

1. `kBrowsingOffered = true` in `src/Core/BrowsingOffered.h`. The `CHECK(!kBrowsingOffered)` test row is flipped on purpose.
2. The Preferences card "Browsing and Search", in P9's card style:
   - D210's checkbox and wording, writing `jl.browsing.enabled` through a restored `storeBrowsingMode` (P9-D3 deleted it);
   - [Copy Search Panel Line] (`jl_search`), [Copy Browser Panel Line], [Copy Now Playing Panel Line];
   - a note.
3. The role band's [Turn On…] (P9-1 already wires it behind `kBrowsingOffered`).
4. `jl_search`'s inline prompt, at the first verb.

Not used:
- **Adding the element** turns nothing on. No implicit consent: it would also change TIDAL and Cloud double-click once they adopt the router.
- **The welcome sheet** stays as P9 leaves it. It shows once per install, so updaters would never see a new row.

### 4.3 What existing Show paths do

Show in Browser and ⌥Return come back on their own once Browsing is on, because both ask `browsingOn()`.

### 4.4 A user who never adds `jl_search`

- **2.0:** nothing new.
- **2.1:** one unticked card and one extra entry under Layout Lines.
- **Unchanged:** no role playlist, lock, playlist callback, property read or key write (p7 3.12 still holds). Menus behave as today; Cmd+F finds in the panel's playlist instead of opening foobar2000's search dialog (S37).
- **No search work:** providers are registered but never enumerated, so no index is obtained.
- **Proof:** `# search_idle enumerated=0 index=0` at quit, census untouched, classic set identical.

---

## 5. `shared/jl_source_api.h` v1 and the Local provider

### 5.1 SDK facts it rests on [verified]

| Item | Rule | Where |
|---|---|---|
| Mac API level | non-Windows target 81 (2.0), so every "since 2.0" item is declared; whether the core implements it is a runtime question | foobar2000-versions.h:22-25 |
| `search_index_manager` | `FB2K_MAKE_SERVICE_COREAPI`, so `tryGet()` exists | search_tools.h:133; service.h:265-270 |
| `get_library_index()` | "Call from main thread to obtain index, then can use obtained object from any thread" | search_tools.h:144-146 |
| `create_playlist_index(guid)` | same rule; a null GUID follows the active playlist | :139-142 |
| `create_index(items, data)` | custom index; "OK to call from any thread" | :135-137 |
| `search_index::search(filter, subset, flags, abort)` | any thread; `subset` optional (nullptr = whole index); returns `fb2k::arrayRef`, `as_list_of<metadb_handle>()` safe | :111-116 |
| `search_index::flag_sort` | `1 << 0`; the header doesn't say which order | :107-108 |
| `add_tracks` / `remove_tracks` | custom indexes only; illegal on library or playlist indexes | :121-128 |
| `search_filter_manager_v2::create_ex(q, notify, flags)` | throws on a query error, and the header advises relaying the message (:78); self-refreshing queries off main only with `KFlagSuppressNotify` (:79-80) | :74-82 |
| `KFlagAllowSort`, `KFlagSuppressNotify` | `1<<0`, `1<<1` | :75-76 |
| `search_filter_manager_v3::combine` | INVALIDATES its inputs, so chips fold into one query string instead | :98-100 |
| `search_filter_v2::test_multi_ex(list, out, abort)` | abortable; on abort the output is undefined and it throws `exception_aborted` | :27-28 |
| `test_multi_here(list, abort)` | helper that removes non-matching items (plan B) | :31 |
| `search_filter_v3::is_sort_explicit()` | whether SORT BY was given | :39-40 |
| `exception_aborted` | — | abort_callback.h:16 |
| `abort_callback_impl::abort()` | — | abort_callback_impl.h:13 |
| `metadb::handle_create(path, subsong)` | O(log n); the header states no thread, so call it on main | metadb.h:303, :322 (class notes :286-299) |
| `sort_by_pointer_remove_duplicates`, `sort_by_path_quick`, `sort_by_format_v2(…, abort)` | — | metadb_handle.h:204, :205, :226 |
| `library_manager::get_all_items`, `is_library_enabled`, `show_preferences` | main thread | library_manager.h:48, :51, :53 |
| `library_manager_v4::is_initialized` | 2.0 | library_manager.h:99-106 |
| `autoplaylist_manager::add_client_simple` | core autoplaylists filter the Media Library only | autoplaylist.h:8, :115 |
| `FB2K_MAKE_SERVICE_INTERFACE_ENTRYPOINT` | gives `enumerate()` | service.h:245-249, :262 |
| `std_api_try_get` | true only when exactly one factory is registered | service.h:655-665; service.cpp:55-63 |
| `FB2K_SERVICE_FACTORY` | `service_factory_singleton_t`; instance made at `instance_create` | service.h:680-685, :759 |
| `service_by_guid` | static per-type template data (`service_by_guid_data`) | service_by_guid.h:15-30 |
| `process_locations_async` flags | `op_flag_no_filter` disables presort and duplicate removal; `op_flag_delay_ui` | playlist.h:846, :850, :860 |

### 5.2 How the probe answers Q1 (U1-0)

One line, logged once on main in the `--search` trial (not in the classic smoke trial):

```
# search_census sim= sfm2= sfm3= lm4= lib_enabled= lib_init= lib_count= apm2= mdb2= libidx= libidx_ms= pl_union= pl_union_ms= lib_items_ms= merge_ms= snap= snap_ms= lib_added= playlists=
```

| Field | What it records |
|---|---|
| `sim` | `search_index_manager::tryGet()` |
| `sfm2`, `sfm3` | `search_filter_manager_v2::tryGet()`, `_v3::tryGet()` |
| `lm4` | `library_manager_v4::tryGet()`; then `lib_enabled`, `lib_init` and `lib_count` (the `get_all_items` count), only when it resolved: `get()` crashes on failure |
| `apm2` | `autoplaylist_manager_v2::tryGet()` |
| `mdb2` | `metadb_v2::tryGet()` |
| `libidx`, `libidx_ms` | whether `get_library_index()` is valid, and its first-call time |
| `pl_union`, `pl_union_ms` | the pointer-deduplicated track count over all playlists, and its time |
| `lib_items_ms`, `merge_ms`, `snap`, `snap_ms`, `lib_added` | Shape U's whole main-thread snapshot: the Library's `get_all_items` time, the merge's, the snapshot's track count and total time, and how many Library tracks no playlist held |

`tryGet` exists on every core API and extension (service.h:269-270, :276-277). For an extension it gets the entrypoint first, then queries it (service.h:660-663).

### 5.3 Changes from master §7's sketch, and why

- **Calls are made on main and return a task; delivery comes on main.**
  - TIDAL and Cloud are callback- and queue-based, so a blocking off-main `search(…, abort_callback&)` would park a host thread per provider and query.
  - An `abort_callback&` can't outlive the call.
  - Main-thread delivery matches `jl_tidal_api.h` (its threading contract) and keeps the host simple.
- **Borrowed `const char*` views instead of `pfc::string8` fields.** Pages arrive per keystroke, so this saves 6+ allocations per entity on each side. It also keeps the struct layout independent of each component's compiled pfc.
  - Precedent differs: `jl_tidal_api.h` and `jl_decorator_api.h` use `pfc::string8` by value. That works while every component builds the same SDK, but carries the risk.
- **`browse()` waits for a v2 interface.** v1's host has no drill-in; Open and Miller columns are phase D.
- **`jl_kind_query` lets Show All go through `resolve()`** for every provider, so the host never makes handles itself.
- **Every provider row resolves to handles inside the provider**, which seeds metadata first. A track view's location is also seeded at delivery, so drop targets never wait. TIDAL's info reader otherwise waits up to 5 s per track [map].
- **Consumers enumerate.** Never `std_api_try_get`: it fails at two providers. Never `service_by_guid` in shared code: its static template data is the cross-bundle coalescing risk D218 guards against. Hosts map `get_guid()` themselves.

### 5.4 The header (U1-1 draft; frozen in U3-3)

**Superseded (S45):** v1 is frozen in `shared/jl_source_api.h`. What follows is the draft as first written.

```cpp
#pragma once
// jl_source_api.h -- search sources for SimPlaylist's jl_search element (unified search), v1.
//
// A component registers one jl_source_provider per source with FB2K_SERVICE_FACTORY (SDK service.h:759; a singleton
// made at the first instance_create, :680-685). The host (foo_jl_simplaylist) enumerates them on the main thread:
// for (auto p : jl_source_provider::enumerate()). Never fb2k::std_api_try_get: it fails unless exactly one factory
// exists (service.cpp:55-63). Never service_by_guid in shared code (static template data): hosts map get_guid().
//
// Threads
// - get_guid, get_name, get_capabilities, get_kinds, natural_context, debounce_ms, search_deadline_ms,
//   resolve_deadline_ms: any thread, constant for the process, no I/O. get_name may change only between processes.
// - get_state, open_settings, search, resolve: main thread. search and resolve return at once; the work runs on the
//   provider's own threads, on queues of its own, never behind its browser UI's jobs.
// - jl_search_sink and jl_resolve_notify methods: called by the provider on the main thread, never from inside the
//   search()/resolve() call that started them (the first delivery is at least one hop later).
// - jl_source_task::cancel(): main thread, idempotent, returns at once.
// Completion
// - on_done / on_resolved: exactly once per task, last, also after cancel (jl_status_cancelled) or an error, unless
//   foobar2000 is quitting. After cancel() no on_page is delivered.
// - A new task may start while a cancelled one still unwinds: no abort state is shared between tasks.
// Deadlines: search_deadline_ms() and resolve_deadline_ms(), 0 = the host's default (15 s and 60 s). The host caps
//   them at 60 s and 300 s. Past its deadline the host cancels a task and drops its late deliveries.
// Data
// - Every pointer in jl_entity_view, jl_entity_ref and jl_search_query is borrowed for the call: copy what you keep.
//   Strings are UTF-8 and never null ("" = none). handle may be null; take a reference to keep it.
// - A track view's location is playable and its metadata already seeded, so no info read waits on the network.
//   A provider may seed every delivered row's metadata; it starts no thumbnail fetch at delivery.
// - The host asks for at most 10 rows per kind. Show All goes through resolve() with a jl_kind_query ref.
// - resolve() delivers handles in play order: track refs one to one, a container expanded, a query's result sorted.
//   A track that can't be resolved is skipped and counted in on_resolved's message.
// - resolve() of a jl_kind_query for the text of a search still running joins that search (never a second
//   subprocess); for the text of the last finished search it returns that result.
// Errors: no method throws or lets an Objective-C exception escape; hosts guard every call anyway.
// Quit: providers cancel their own work in their initquit::on_quit; hosts cancel their tasks in theirs. Either order.
//   Once a provider's on_quit begins it calls no sink: every main-queue hop checks a quitting flag. Host sinks stay
//   valid after the host quits and do nothing.
// Cost: a provider without jl_cap_enter_only must answer a keystroke without a subprocess. Debounce is the host's,
//   never sooner than debounce_ms() after the last keystroke.
// ABI: structs FROZEN per interface GUID (no adding, removing, reordering); enums and bit sets append-only, unknown
//   values read as the default. Anything more is jl_source_provider_v2 : jl_source_provider with its own GUID, found
//   with service_query_t (the search_filter_v2..v4 pattern, search_tools.h:23-56). Until SimPlaylist 2.1 freezes v1
//   the layout may change with new GUIDs, earlier ones recorded below (jl_beatgrid_api.h precedent); providers
//   outside SimPlaylist register in debug builds only until then.

#include <foobar2000/SDK/foobar2000.h>
#include <cstdint>

enum jl_entity_kind : uint32_t {
    jl_kind_track = 0, jl_kind_album, jl_kind_artist, jl_kind_playlist, jl_kind_mix,
    jl_kind_query,                       // a container whose id is the search text: Show All
};
static inline constexpr uint32_t jl_kind_bit(jl_entity_kind k) { return 1u << (uint32_t)k; }
static inline const char *jl_kind_name(jl_entity_kind k) {   // the text jl_pasteboard.h and origins use
    switch (k) {
        case jl_kind_track: return "track";       case jl_kind_album: return "album";
        case jl_kind_artist: return "artist";     case jl_kind_playlist: return "playlist";
        case jl_kind_mix: return "mix";           case jl_kind_query: return "query";
    }
    return "";
}

enum : uint32_t {                        // get_capabilities()
    jl_cap_resolve      = 1u << 0,       // resolve() expands containers (album, artist, playlist, query)
    jl_cap_enter_only   = 1u << 1,       // searched only on Return (SoundCloud: one yt-dlp per query)
    jl_cap_query_syntax = 1u << 2,       // takes foobar2000 query syntax as typed (Local)
    jl_cap_settings     = 1u << 3,       // open_settings() does something
};
enum jl_source_state : uint32_t { jl_state_ready = 0, jl_state_signed_out, jl_state_offline, jl_state_needs_setup,
                                  jl_state_loading };
enum jl_context : uint32_t { jl_context_list = 0, jl_context_single };       // jl_router::Context
enum jl_status : uint32_t { jl_status_ok = 0, jl_status_cancelled, jl_status_failed, jl_status_query_error,
                            jl_status_signed_out, jl_status_offline, jl_status_rate_limited, jl_status_timeout };
enum : uint32_t { jl_entity_explicit = 1u << 0, jl_entity_unavailable = 1u << 1 };   // jl_entity_view::flags
enum : uint32_t { jl_query_enter = 1u << 0 };                                        // jl_search_query::flags
inline constexpr uint32_t jl_total_unknown = UINT32_MAX;

struct jl_entity_view {                  // FROZEN v1; borrowed
    jl_entity_kind kind; uint32_t flags;
    const char *id;                      // provider id, stable across sessions
    const char *location;                // tracks: playable fb2k path, metadata seeded; containers: ""
    uint32_t subsong;
    const char *title, *subtitle, *detail;   // subtitle: artist; detail: album, year or "12 tracks"
    double duration;                     // seconds, 0 unknown
    const char *isrc, *badge, *artwork;  // badge "MAX", "HI-RES", "320"; artwork: https URL or provider key
    metadb_handle *handle;               // local tracks; null otherwise
};
struct jl_entity_ref { jl_entity_kind kind; const char *id; const char *location; uint32_t subsong; };  // FROZEN v1
struct jl_search_query {                 // FROZEN v1
    const char *text;                    // trimmed, non-empty
    uint32_t kinds;                      // subset of get_kinds()
    uint32_t limit;                      // rows wanted per kind across this task's pages; 0 = totals only
    uint32_t flags;                      // jl_query_enter when the user pressed Return
};

class NOVTABLE jl_source_task : public service_base {          // provider-implemented
public:
    virtual void cancel() = 0;
    FB2K_MAKE_SERVICE_INTERFACE(jl_source_task, service_base);
};
class NOVTABLE jl_search_sink : public service_base {           // host-implemented
public:
    // Rows of one kind, after that kind's earlier pages; count may be 0 with a total.
    virtual void on_page(jl_entity_kind kind, const jl_entity_view *items, size_t count, uint32_t total) = 0;
    virtual void on_done(jl_status status, const char *message) = 0;   // exactly once, last; message user-facing
    FB2K_MAKE_SERVICE_INTERFACE(jl_search_sink, service_base);
};
class NOVTABLE jl_resolve_notify : public service_base {        // host-implemented
public:
    virtual void on_resolved(jl_status status, metadb_handle_list_cref tracks, const char *message) = 0;  // once
    FB2K_MAKE_SERVICE_INTERFACE(jl_resolve_notify, service_base);
};
class NOVTABLE jl_source_provider : public service_base {
public:
    virtual GUID get_guid() = 0;                         // the source, forever: pasteboard src, origin entity
    virtual void get_name(pfc::string_base &out) = 0;    // "Local", "TIDAL", "SoundCloud"
    virtual uint32_t get_capabilities() = 0;
    virtual uint32_t get_kinds() = 0;                    // jl_kind_bit mask search() can return
    virtual jl_context natural_context(jl_entity_kind kind) = 0;
    virtual uint32_t debounce_ms() = 0;
    virtual uint32_t search_deadline_ms() = 0;           // 0 = the host's default, 15 s; capped at 60 s
    virtual uint32_t resolve_deadline_ms() = 0;          // 0 = the host's default, 60 s; capped at 300 s
    virtual jl_source_state get_state(pfc::string_base &reason) = 0;   // cheap; read before each query
    virtual void open_settings() = 0;
    virtual jl_source_task::ptr search(const jl_search_query &query, jl_search_sink::ptr sink) = 0;
    virtual jl_source_task::ptr resolve(const jl_entity_ref *refs, size_t count, jl_resolve_notify::ptr notify) = 0;
    FB2K_MAKE_SERVICE_INTERFACE_ENTRYPOINT(jl_source_provider);
};
// GUIDs: uuidgen at U1-1, as inline const GUID X::class_guid = {...} for all four classes (jl_tidal_api.h's form).
```

**Companion header `shared/jl_source_contract.h`** (U1-1):
- Pure C++20, no SDK, hidden visibility, `inline namespace v1`, header-only. The new shared files add no .mm and no .cpp: Cloud Streamer compiles every top-level `shared/*.{cpp,mm}` (generate_xcode_project.rb ~:83) [map].
- A provider's unit test records its sink calls as `Event{type: Start|Page|Done|Resolved|Cancel|Quit, task, kind, count, status, onMain, insideCall}`.
  `Start` is the host's `search()` or `resolve()` call (added at U1-1): without it a task that never delivers anything
  couldn't be caught missing its completion.
- `violations(events, Rules{kinds, limit})` returns the broken rules:
  - exactly one completion per task, unless Quit came first, and it comes last;
  - no Page after Cancel;
  - no sink call after Quit (the provider's `on_quit` has begun);
  - every event on main;
  - none inside the starting call;
  - rows per kind ≤ limit;
  - kinds within the declared mask (a kind past 31 never is).
- TIDAL and Cloud prove their providers with it, since they can't run in the sandbox.

### 5.5 The host and the Local provider (SimPlaylist)

**Host** (`src/Integration/SourceHost.{h,mm}`; pure policy in `src/Core/SearchSession.h`):
- **Discovery:** enumerates providers on main at the first `jl_search` instantiate (components can't appear at runtime) and builds its own GUID map.
- **Guarding:** every call is wrapped in try/catch plus `@try`, as `DecorationCoordinator.mm` does with `runGuarded` (~:113-141). A throw disables that provider for the session, logged once.
- **One task per provider:** it cancels the provider's previous task before a new search, and drops any delivery whose generation is stale.
- **Rows:** it asks each provider for at most 10 rows per kind (`limit`); the sections show Tracks 4, Albums 3, Artists 3, and Mixes as Tracks. Show All goes through `resolve(query)`.
- **Schedule:** live (debounce 0), debounced (`debounce_ms`) or Enter-only (`jl_cap_enter_only`), on a fake clock in tests.
- **Deadline:** each task gets its provider's `search_deadline_ms()` or `resolve_deadline_ms()`. 0 means the default, 15 s for a search and 60 s for a resolve; the host caps them at 60 s and 300 s. Past 15 s a search's line reads "still searching…". At the deadline the section reads "isn't answering", the task is cancelled, and late deliveries are dropped.
- **Pure tests:** schedule, generations, fixed slots and append-only merge, the Enter target, status texts, `searchOrigin`.

**Origin of a search Show** (`searchOrigin`, pure):
- `source` = `JL_COMPONENT_FILE` ("foo_jl_simplaylist"): the component that filled the list, as Show already writes (`PlayRouterService.mm` ~:272, D247).
- `kind` = "search".
- `label` = the text as typed (trimmed, whitespace collapsed; the router cuts at 256 bytes, JLPlayRouterCore.h:111).
- `query` = the query actually run (left out if the origin would pass 4,096 bytes, :110).
- `entity` = the provider GUID text. For a container Show from U3 it is `"{guid}/<kind>/<id>"` with `kind` = album, artist or playlist, and from S48 year, genre or bpm.
- The router header already states this rule: `Origin::source`'s comment (JLPlayRouterCore.h ~:293) names the component file name. That fix landed with U0-2.

**Local provider** (`src/Integration/LocalSourceProvider.mm`, `FB2K_SERVICE_FACTORY`):
- **Identity:** `get_name` is "Local". If the user picks Library only, the strip shows "Library": that label is the host's display string, not `get_name`. Caps `resolve | query_syntax | settings`. Kinds: track in U1-U2; track, album, artist from U3. `natural_context` = list. `debounce_ms` = 0, or 100-150 if U1-0 shows p95 over 30 ms.
- **Construction:** the constructor makes no SDK call.
- **Corpus** (the user decides, section 9 item 2; built only while a `jl_search` exists):
  - **Shape U, union (recommended):**
    - On main, snapshot the Library (`get_all_items`, only when `library_manager_v4::tryGet()` is valid and `is_initialized()`) plus every playlist's items. In mode 1 the two live role playlists (router `findRole`) are left out. Deduplicate with `sort_by_pointer_remove_duplicates`.
    - **Main-thread budget:** U1-0 gates the whole snapshot (`snap_ms`: the Library's items, every playlist's and the merge) at 16 ms or less (the longest `snap_ms` over the launches), and reports it per 10k tracks so it projects to the daily library; at S29's stop the orchestrator re-judges it at the daily library's count by the per-10k figure. Over that, the snapshot is sliced across run-loop turns, or the index is kept with `add_tracks` / `remove_tracks` (search_tools.h:121-128).
    - Off main, `create_index(snapshot, nullptr)`.
    - Mark it dirty from a `playlist_callback` (items added, removed or replaced; playlists created or removed) and from `library_callback_v2_dynamic`. Both are registered only while an element exists. Role-playlist events never mark it dirty.
    - Rebuild at the next search start once dirty and at least 2 s after the last build, searching the stale index meanwhile.
  - **Shape L, Library only:** `get_library_index()`, obtained on main at the first search.
  - **Shape P, per-playlist fallback** (if U1-0's shape rule picks it: Shape U's cold build plus first search over 1 s, or its p95 at 30 ms or more; section 6, U1-0's exit): `create_playlist_index(guid)` per playlist (obtained on main), searched in turn, results merged and deduplicated.
  - **Plan B** (if `sim=0`): `test_multi_here` over the snapshot, in chunks of 4,096 with abort (search_tools.h:28, :31).
- **`search()` (main):**
  1. Make a task holding an `abort_callback_impl` and a place in SimPlaylist's `ShutdownGate`. Each job owns its abort, as P9's N3 sort jobs do; `on_quit` aborts all of them.
  2. Queue the work on the serial queue "jl.search.local".
  3. On the worker:
     - build the query with `LocalQuery::build`;
     - `create_ex(q, nullptr, KFlagSuppressNotify | KFlagAllowSort)`. A `pfc::exception` ends in `on_done(query_error, what)`;
     - `index->search(filter, narrows ? lastHits : nullptr, flags, abort)`. `exception_aborted` ends in `on_done(cancelled)`. `flags` = `flag_sort` only if U1-0 shows its extra cost over a plain search under 5 ms at 100k and its order the pattern sort's; subset narrowing only if U1-0 shows the full search over 30 ms p95 and a gain in both typing orders with no hit count differing;
     - keep `lastText` and `lastHits`; both are reset when the index is rebuilt;
     - hop to main once: `on_page(track, first limit rows, limit, total=N)`, the rows formatted on the worker with patterns compiled once (GroupDetectionService practice);
     - U3: albums and artists grouped from the first 2,000 hits by `%album artist%|%album%`, checking abort every 256 rows, delivered after the tracks. Ids are `LocalQuery::albumQuery` / `artistQuery` strings, with quoting checked by U1-0;
     - `on_done(ok)`.
- **`resolve()`:**
  - `jl_kind_query` with the same text returns `lastHits`; otherwise it re-runs.
  - Order:
    - with explicit SORT BY (`is_sort_explicit`), the search's `flag_sort` order;
    - otherwise `sort_by_format_v2` with abort (metadb_handle.h:226) by the user's library selection sort pattern (`library_selection_sort_pattern`, default `ConfigDefaults.h:36`). That is the order SimPlaylist already gives the library viewer's selection.
  - Delivered one hop later.
  - Track refs return their own handles.
- **`get_state`:**
  - `needs_setup` when `search_index_manager::tryGet()` fails and plan B isn't built;
  - `loading` until `is_initialized()`;
  - `needs_setup` with "No Media Library folders" for Library-only with `is_library_enabled()` false.
- **Cost:** per keystroke, the target is p95 < 30 ms at 100k (U1-0 measures). Formatting 4-50 rows warm is under 1 ms (re-reads 1-3 µs per track [measured], knowledge_base/12 §10).

**Probe-only fake provider** (`src/Integration/SearchProbeFake.mm`, under `SIMPLAYLIST_PROBE`, registered only when the plan says `fake_source`):
- Scripted pages (count, delay), errors, signed-out, hang, throw, flood, and Enter-only and Single modes.
- `nm` shows no probe symbol in Release.

---

## 6. Phases and the exact commit sequence

**Prerequisites:**
- The P8 run (W8 jl_style, W9 `jl_pasteboard.h`, W10, W18, Z1-Z8) and the P9 run (P9-1..P9-11) are landed and gated.
- P8-C (2.0's docs, changelog, version) ran before 2.0.0 (D446, D448).
- Commit ids are `Plan-Step: Un` ("U" is unused in the log).
- Every user-visible commit adds entries to both changelogs (the extension's and the global one).

### Batch U0: before 2.0 (ships in 2.0; nothing a user sees changes)

U0 is only U0-2, the adoption doc. It runs as the last step of the first P9 run, after W9 has landed. The key rename runs inside P9-1 (below), and the census and keystroke trial is U1-0.

2.0 also needs P9-10 (P9's second run, which started only once the shell trial's R2 measurement held, N15) and a JL Shell release, which needs the user's approval (D251).

**The key rename, part of P9-1** (R)
- **`shared/JLPlayRouterCore.h`:** `kModeKey`, the switch paragraph in the header comment, and `Origin::source`'s comment. `kRouterVersion` stays 1 and the inline namespace stays v1.
- **Every literal of the old key in SimPlaylist's src, Tests, Scripts, fixtures and docs** moves to the new one:
  - covers probe pins, `probe_report.py`, `probe_report_check.py`, `probe_sandbox_selftest.sh`, `measure_open_path.sh`, and the `probe_report_fixtures` `plan.json` / `events-1.tsv` files;
  - except DEVLOG history and one probe constant `kLegacyModeKey`.
- **`probe_sandbox.sh prepare-run`:** `--seed-browsing <v>` writes the new key; `--seed-legacy-browsing <v>` writes the old one. P9's `browsing_hidden` line logs `legacy=`.
- **Tests:**
  - `JLPlayRouterCoreTests`: a store holding only `jl.browsing.mode=1` → `browsingOn` false, every verb refused after one read; `jl.browsing.enabled=1` → on;
  - `check_shared_versions` still loads two versions side by side.
- **Sandbox:**
  - `--router` r1 and r2, `--roles`, and the role steps, all pinned on the new key: pass as before;
  - `--browsing-hidden` A, with only the legacy key at 1: read=0, on=0;
  - `--browsing-hidden` B, with the new key at 1: read=0, because `kBrowsingOffered` is false;
  - the negative-control pair, with the probe-only `browsing_offered: true` (P9's correction N11): the legacy key at 1 only → read=0; the new key at 1 → read=1. The second run is the control and must fail the verdict, so the pair can fail either way;
  - census untouched in mode-0 runs; classic set unchanged; `nm -gU -C` shows 0 `jl_router`, `jl_pb`, `jl_dep::`.

**U0-2 `docs: the play router and drag contract adoption doc`** (W19's doc, completed)
- `docs/design/2026-11-17-play-router-and-drag-contract.md` contains:
  - what an adopter does (one Instance, default Hooks, D218 hygiene and the nm gate, the verbs, origins, locks without bit 6, never writing a role playlist);
  - `jl_pasteboard.h` writers and readers;
  - the switch (SimPlaylist owns it; adopters show none);
  - the three briefs from section 8 as appendices.
- Also W19's other doc items:
  - knowledge_base/09;
  - SHELL_HOSTING's `jl_bind` and `jl_style` rows;
  - V2_PLAN;
  - OPEN_PATH_PROBE.
- **After P9-1, W9 and U0-2 land, the orchestrator sends the briefs, naming the shas.** That is the "before 2.0" handover.

### Batch U1: facts, the API and the Local provider (no UI)

**U1-0 `test(simplaylist): search census and keystroke cost trial`** (probe only, compiled out of Release; outside the classic smoke trial, so it can't hold up 2.0)
- `# search_census` (section 5.2) in the `--search` trial.
- **New trial kind `search`, launched as `--search`:** custom indexes only, read-only on the profile. Corpora:
  - (a) `create_playlist_index` on the 10k and 50k fixtures, found by name in base's `index.txt`, as every probe trial finds them; plus custom indexes over the same two fixtures' tracks (`u10k`, `u50k`), built off main, for the fit and flag_sort;
  - (b) Shape U, the union over all playlists: log N and build ms, app-cold, OS-cold (through `reclone`) and warm;
  - (c) `get_library_index()`, with its count;
  - (d) Shape P, all per-playlist indexes searched in turn;
  - (e) plan B's `test_multi_here` over the union list.
- **Queries:**
  - seeded at run time: K tracks picked by a fixed seed, a field taken with `formatTitle_v2_`, and its prefixes of 1-12 characters typed at 80 ms intervals;
  - plus fixed syntax queries with no user text (`%codec% IS FLAC`, `%length_seconds% GREATER 300`);
  - only the query's length and the pick's number are logged: no text and no hash of it (a hash of consecutive prefixes can be reversed).
- **Per keystroke on a serial worker:** abort the previous one, then `create_ex` with SuppressNotify, then `search`.
  ```
  # search_key corpus= n= pass=full|narrow kind=typed|syntax pick= qlen= hits= parse_us= search_us= total_us= sorted= subset= aborted= err= started=
  ```
- **Also logged:**
  - `# search_build corpus= n= build_ms= cold=`;
  - `# search_abort latency_us=` (abort storm: abort 1-5 ms after the start);
  - `# search_first app_cold= os_cold= ms=`;
  - `# search_sort corpus=u10k|u50k n= plain_ms= flagsort_ms= reps= same_keys= ...`: one untimed warm-up, then plain and flag_sort 3 times each, alternating which goes first, medians;
  - `# search_bare word_hits= fields_hits= same=` (open question 2: bare word against `"%artist% %album% %title%" HAS w`);
  - `# search_quote ok=` (a value containing AND and a quote, through `LocalQuery::albumQuery`).
- **Also checked:** whether a custom index sees tag edits.
- **Report:**
  - p50/p95/max per corpus and query length; an aborted keystroke counts as infinite (its user waited past it);
  - the 100k figure as a linear fit over the custom indexes only (`u10k`, `u50k` and Shape U at N), stated as a fit, with no synthetic metadb top-up. If the fitted p95 is over 25 ms, a top-up trial is designed then;
  - narrowing typed in both orders (full first in the OS-cold launch, narrow first in the app-cold one);
  - a DEVLOG section, and a knowledge_base entry for search_index on the Mac core.
- **Exit:**
  - Q1 answered;
  - corpus shape picked by the rule "Shape U if a cold build made an index and Shape U has keystrokes, its cold build plus the first search (the longer of the two launches') is ≤ 1 s off main, and its search p95 (the larger of the measured one at N and the fit's at 100k) is < 30 ms; else P; plan B only if `sim=0`; undecided, for the orchestrator to judge, when no Shape U was measured or the fit has too few points";
  - `snap_ms` at 16 ms or less (the longest over the launches; at S29's stop re-judged at the daily library's count by the per-10k figure); over that, the snapshot is sliced across run-loop turns or the index is kept with `add_tracks` / `remove_tracks` (5.5);
  - `flag_sort` on only if its extra cost over a plain search, fitted to 100k, is under 5 ms and its order matches the pattern sort; narrowing on only if the picked shape's full search p95 is over 30 ms and both typing orders show a lower narrowed p95 with no hit count differing;
  - bare-word rule fixed;
  - census untouched apart from the trial's allowance;
  - the user then answers section 9 item 2 with N and the timings in hand.

**U1-1 `feat(shared): jl_source_api.h v1 draft and jl_source_contract.h`** (not R; no consumer)
- The headers from 5.4, with GUIDs minted and marked as an unreleased layout.
- `check_sdk_free` compiles the contract header.
- `JLSourceContractTests.cpp` covers each rule with good and bad logs.

**U1-2 `feat(simplaylist): LocalQuery and SearchSession`** (not R; pure, tested)
- `LocalQuery`:
  - syntax detection (operator tokens, `%field%`, SORT BY);
  - prefixes `artist:` / `album:` / `title:` / `year:` become clauses;
  - bare words follow U1-0's rule;
  - `narrows(prev, next)`;
  - album and artist queries;
  - `searchLabel`.
- `SearchSession`: schedule, generations, fixed slots, Enter target, texts.
- `searchOrigin` and `searchElementMatches`.

**U1-3 `feat(simplaylist): the source host and the Local provider`** (R: one more factory; never enumerated without `jl_search`)
- `SourceHost` and `LocalSourceProvider` (5.5).
- `PlayRouterService` gets `showFound`, plus `playFound`, `queueFound` and `playNextFound` for U3.
- `on_quit` aborts every search job through the shutdown gate.
- `# search_idle enumerated= index=` at quit.

**U1-4 `test(simplaylist): fake source and the search-host trial`** (probe only)
- Fake provider (5.5) and trial kind `search_host`, which drives enumerate → search → sink through the real host.
- **Exit for U1:**
  - `build.sh` prints BUILD SUCCEEDED with the new suites;
  - a cancel storm leaves 0 late pages, and every task ends with exactly one `on_done`;
  - hang → "isn't answering" at 15 s, with no main-thread block over 16 ms;
  - throw → isolated, logged once;
  - flood → capped at limit;
  - Local through the host: p95 < 30 ms at the largest corpus and at the fit;
  - classic set and census unchanged;
  - `# search_idle enumerated=0` on every classic launch;
  - nm gates 0.

### Batch U2: the element and Browsing's return (the first hands-on build)

**U2-1 `feat(simplaylist): jl_search, a search field over an embedded Browser`** (R)
- Section 2: registration, `SearchHostParams`, `JLSearchController`, `JLSearchBar` and `JLSearchStripView` (status lines).
- Enter → `resolve(query)` → `showFound` → focus the Browser.
- Empty Enter writes nothing. The Browsing-off prompt reads "Browsing isn't available yet" with no button until U2-2.
- **Probe:**
  - layouts `search-browser.txt` (`jl_search`) and `search-split.txt` (`jl_search jl_browser=none` + `simplaylist jl_bind=role:browser`);
  - trial kind `search_flow`, which types through the field editor's `insertText:` and presses Return through `insertNewline:`.

**U2-2 `feat(simplaylist): Browsing comes back with search`** (R)
- Section 4.2: the constant, the card, the band, the prompt button, and a Layout Lines entry for `jl_search`.
- Opening Preferences writes nothing; ticking writes only `jl.browsing.enabled`.

**U2-3 `feat(simplaylist): ⌘F focuses the window's search field`** (R)
- The section 2.5 rule, with `SimPlaylistMenuSearchTests` rows.

**U2-4 `docs(simplaylist): unified search, first cut`**
- SHELL_HOSTING row, OPEN_PATH_PROBE sections, DEVLOG, changelog entries (marked "untested in the app" until hands-on).

**Exit for U2 (sandbox; orchestrator only):**
- **Mode 1 pinned, `search-browser.txt`:**
  - typed keys give strip counts equal to the index's hits;
  - typing writes nothing (playlist count, Browser count, undo depth unchanged);
  - Return → Browser count = hits, origin kind=search, label, gen, exactly one undo point;
  - a second Return then ⌘Z → list 1 (Back);
  - empty Return leaves the Browser byte-identical;
  - Return in the Browser hits the K2 fork recorder (nothing plays);
  - a drag from the embedded panel gives `drag_entities` = N, in order, through `readEntities`;
  - Return-to-first-grouped-draw p95 < 100 ms at 10k hits warm; 50k and 200k reported (W18's trial on the bound path if W18 hasn't landed).
- **Mode 0 (new key absent, legacy key seeded at 1):**
  - the run copy is first cleaned of owner keys and role tags (`prepare-run --clear-roles`, run copy only), so the first-use path is real;
  - typing works;
  - the prompt shows;
  - nothing is written until the prompt's button, which writes only the key;
  - the Browser appears when the button is clicked (the embedded role panel's plan creates it, RolePanelPlan.h, D211); Now Playing appears at the first Play;
  - census untouched before the click.
- **Mixed panels:** the mixed Properties check, because an embedded role panel switches Active panels into the bound-panel policy.
- **Shell:** `prepare-run --add-component foo_jl_shell` with `jl_shell pages=jl_search sidebar=none` instantiates it and shows the band.
- **Shots:** light and dark, × List, Rows and Grid.
- **Classic set:** equal to the S24 reference (the u-ref-* shot sets and listops recorded at 8ebce19d), styles 4/4, checksum 4419639474, census untouched, nm 0.
- **Then hands-on with the user:** daily typing, Show, play.

### Batch U3: sections and the freeze (completes 2.1)

**U3-1 `feat(simplaylist): result sections with fixed slots, row verbs and track-row drags`** (R)
- Sections and placeholders, the covering behaviour (2.3), and the ↵ mark.
- Local Albums and Artists.
- Row verbs through `resolve` and the `*Found` functions; natural context (Single → Now Playing holds 1 track).
- Track rows drag `kEntities` plus `public.url` and plain text. An entity's `src` is the GUID text of whoever wrote it: the dragging component for drags, the provider for result rows.
- Container rows don't drag in v1.

**U3-2 `test(simplaylist): streaming, cancel and no-reflow on the fake source`** (probe only)
- Pages at 50 ms, 200 ms and 1 s; a cancel mid-stream; errors; Enter-only; Single.
- **Exit:**
  - every drawn row's frame is unchanged across later pages;
  - no page after cancel;
  - `on_done` exactly once;
  - Enter-only is never searched on keystrokes;
  - resolve → Show with kind=album;
  - nm shows no probe symbols in Release.

**U3-3 `docs(shared): jl_source_api.h v1 frozen`**
- GUIDs final; comment updated; `docs/design/<date>-source-api.md`; changelogs.
- Release SimPlaylist 2.1 needs the user's explicit approval. So does every merge.

### Batch U4: other branches, after their briefs

| Branch | Work | Proof |
|---|---|---|
| TIDAL | adopt the router and drags now; provider after the freeze | `jl_source_contract.h`, its own tests, hands-on |
| Cloud Streamer | rebase, classic fix, router, drags; two providers after the freeze | same |
| plorg | entity drop | its own tests plus hands-on (excluded from the sandbox, `probe_sandbox.sh:136`) |

**Releases:**

| Release | Contents |
|---|---|
| 2.0 | P8, P9 (with P9-1's key rename) and U0-2, as D250 and D251 say: Browsing hidden, renamed key, adoption doc. It also needs P9-10 and a JL Shell release (D251) |
| 2.1 | U1-U3: search, Browsing's return, frozen API |
| Providers | ship in TIDAL's and Cloud Streamer's own releases after 2.1 |

---

## 7. Sandbox measurements that show it worked

| Claim | Run | Pass when |
|---|---|---|
| Stale key never counts | P9-1's `--browsing-hidden` A/B plus the negative-control pair | A, B and the pair's legacy run: read=0, on=0, no `jl:` delta; the control (new key, offered) reads 1 and fails |
| Router unchanged by the rename | `--router` r1/r2, `--roles`, role steps | the router verdicts pass as on 4315d1f5, and every fork is under 16 ms on main |
| Mac core has the index (Q1) | `# search_census` (`--search`) | `sim=1 sfm2=1 libidx=1`, or plan B chosen |
| Keystroke target | `--search` `# search_key` | the picked shape's p95(parse+search) < 30 ms, an aborted keystroke infinite; for Shape U the larger of the p95 at N and the fit's at 100k over `u10k`, `u50k` and the union |
| Local snapshot stays off main's budget | `--search` `# search_census` `snap_ms` | the longest `snap_ms` over the launches ≤ 16 ms, re-judged at the daily library's count at S29's stop, or slicing or `add_tracks` / `remove_tracks` chosen |
| Abort is prompt | `# search_abort` | p95 latency < 10 ms [target, proposed] |
| Host contract | `--search-host` | 0 late pages, 1 `on_done` per task, longest main block < 16 ms |
| Typing writes nothing | `--search-flow` | Browser count, playlist count, undo depth unchanged; census untouched in mode 0 |
| Enter = one Show | `--search-flow` | count = hits, kind=search, label, one undo point, ⌘Z → previous list |
| Show is fast enough | `# search_enter n= sort_ms= show_ms= first_draw_ms=` | first draw p95 < 100 ms at 10k warm; 50k and 200k reported |
| Play forks | K2 recorder | the fork is recorded and nothing plays |
| Drag order | `drag_entities` round trip | n = rows, order equal |
| No reflow | U3-2 | drawn row frames unchanged across pages |
| Classic untouched | classic set | equal to the S24 reference (the u-ref-* shot sets and listops recorded at 8ebce19d), styles 4/4, checksum 4419639474, census untouched, `search_idle enumerated=0`, nm 0 |
| Shell hosts it | shell run copy | `pages=jl_search` instantiates and shows the band |

**Hands-on only (needs the user):**
- the whole flow on the daily profile;
- a drag into plorg, once plorg reads entities;
- TIDAL and Cloud providers with live accounts;
- whether the library index stays current after a library change.

---

## 8. Handover briefs

U0-2 sent these briefs, revised against the branches as they then stood, as Appendices A-C of `docs/design/2026-11-17-play-router-and-drag-contract.md`. Adopters read that version. Where the two differ, the adoption doc is the later text: for example its A.1 item 6 writes no entities for an album row whose track list isn't known (nothing in TIDAL resolves `tidal://album/<id>`), and its Appendix C keeps plorg's SimPlaylist branch first in `validateDrop`.

### 8.1 TIDAL session

**Where:** worktree tidal-integration, branch dev/tidal-integration (at 4e3c6f36, 0 ahead and 91 behind main, gnu++20). It fast-forwards to main before any work. Follow that worktree's CLAUDE.md.

**Goal:**
- TIDAL plays and queues through the suite's play router, so with Browsing on a double-click never writes a user playlist.
- Its drags write the suite drag contract.
- Its search is ready to become a `jl_source_provider` for SimPlaylist's `jl_search`.
- With Browsing off, everything behaves exactly as today.

**Read first:** `git show <sha>:docs/design/2026-11-17-play-router-and-drag-contract.md` from dev/simplaylist (U0-2). The SimPlaylist session names the sha.

**Headers to take** (owned by dev/simplaylist; never edit them, send change requests instead):
- `shared/JLPlayRouterCore.h` and `shared/JLPlayRouter.h` at or after P9-1. Check: `grep -c '"jl.browsing.enabled"' shared/JLPlayRouterCore.h` = 1. Never take a copy that reads `jl.browsing.mode`: it would turn Browsing on for anyone who tested phase 7.
- `shared/jl_pasteboard.h` once W9 has landed.
- Later, `shared/jl_source_api.h` and `shared/jl_source_contract.h` (U1-1 draft; frozen at U3-3).

**How to get them:**
- Router adoption goes on its own branch, `feature/<name>-router` (here `feature/tidal-router`), so the component's other work can still merge and release.
- The header copies go in one commit of their own: `git show <sha>:shared/<file> > shared/<file>`, with "copied byte for byte from dev/simplaylist <sha>" in the commit body.
- Merge to main only after SimPlaylist 2.0 is on main. Rebase first: identical add/add content merges cleanly. Before `ff-merge.sh`, `git diff origin/main -- shared/JLPlayRouter.h shared/JLPlayRouterCore.h shared/jl_pasteboard.h` must be empty.
- When main's copy of a header differs at rebase time, the session stops and asks. The SimPlaylist orchestrator supplies the new copy with the user's approval.

**Adopt now:**
1. **One Instance.** In one new .mm (`src/Integration/TidalPlayRouter.mm`), heap-held and never freed. `start()` in `TidalInit::on_init` (Main.mm:68); `stop()` first in `on_quit` (Main.mm:93), before `cancelAllRequests` (:105).
   - Default Hooks plus `log`. Release builds set no `readInt` hook.
   - Debug builds only may install a `readInt` hook that returns 1 for `jl_router::kModeKey` when `TIDAL_ROUTER_FORCE_ON=1`, so you can test before SimPlaylist 2.1 exists. It is for a throwaway profile only, never the daily one, and it needs a terminal launch.
2. **A source GUID.** Mint one (uuidgen) in a TIDAL header. It is the drag entities' `src` (GUID text) and later your provider's `get_guid()`.
   - Origins use `source = "foo_jl_tidal"` (the component file name, D247), `kind` = search, album, playlist, artist or favorites, and `label`.
3. **A pure plan function** `src/Core/TidalPlayPlan.h` with table tests: (browsingOn, row kind, context, selection count) → Classic | Play(List, row) | Show | Queue | PlayNext | AddToCurrent. Off = Classic everywhere.
4. **Handles.** Seed metadata first, then `metadb::get()->handle_create(url, 0)` on main (SDK metadb.h:322).
   - `addAlbum` (~:2490) doesn't seed today, and each info read can then wait up to 5 s.
   - Web links still go through `process_locations_async`.
5. **Mode-1 branches** (each method keeps today's code for mode 0):

   | Method (TidalBrowserController.mm) | Mode 1 |
   |---|---|
   | `doubleClickRow` (~:2308), track rows | `router().play(handles of the shown list, row, origin, List)` |
   | `contextMenuPlay` (~:2397) | the selection in view order if more than one row, else the shown list from the row (today plays only the first selected) |
   | `contextMenuQueue` (~:2456), `addTracksToPlaylistAndQueue` | `addToQueue` by handle, never `queue_add_item_playlist` |
   | new Play Next / Show in Browser (`setupContextMenu` ~:614, `validateMenuItem` ~:2730), mode 1 only | `playNext` / `show`; album, playlist and artist rows resolve tracks first |
   | `contextMenuAddToPlaylist` (~:2418) | `addToCurrent` |
   | `addAlbum`, `addPlaylist` (~:2490, :2533) | `addAlbum` seeds metadata as `addPlaylist` does, then calls the verbs. Neither waits: `waitForAlbumIDs` lives on the drag path (`draggedAlbumTrackURLList`, `kAlbumDropWait = 10.0`), not in `addAlbum` |
   | `TidalPlayNotify::on_completion` (~:117-196) | calls the verbs instead of inserting |

   Import as New Playlist stays. In mode 0 the menus stay identical.
6. **Drags** (with `jl_pasteboard.h`). A drop never waits on the network.
   - `pasteboardWriterForRow` (~:2126) adds `kEntities`: one drag id, ordinals, `src`, kind track, `loc`.
   - Album rows (`pasteboardItemForAlbumRow` ~:2203, `provideDataForType` ~:2270) write container entities only from track lists already cached by selection prefetch. Otherwise the row writes album URLs only.
   - Keep `public.url`, the legacy `com.foobar2000.tidal.browser.rows` and plain text until a SimPlaylist with W10 has shipped.
   - Delete the dead `registerForDraggedTypes` (~:484).
7. **Locks.** Sync locks keep a mask without bit 6 (`TidalPlaylistLock.mm` ~:84) and never go on a playlist that carries the router's role property.

**Prepare for `jl_source_api.h`** (seams with tests; register no provider until U1-1, then in debug builds only until U3-3):
1. Extract a UI-free `TidalSearchService` (src/Services) from `searchWithQuery` (~:1232): input (text, kinds, limit, generation), completion on main. Your browser keeps its own 400 ms debounce; the search host debounces separately (`debounce_ms` = 400).
2. Give `requestWithURL` a cancellable handle (today it returns void, TidalAPI.h ~:233-266). A provider's `cancel()` then removes a request still queued behind the 4-slot gate, so it never runs, and aborts one in flight, freeing one of the 4 shared request slots. Tests cover both. Until then, cancel means dropping by generation.
3. Pure mappers with tests:
   - `JLTidalTrack` / `Album` / `Artist` / `Playlist` → view fields: id, location (`tidal://track/<id>`), title, subtitle, detail, duration, artwork (coverID), isrc, badge, explicit flag;
   - the badge comes from `mediaTags` first (HIRES_LOSSLESS, DOLBY_ATMOS; `JLTidalTrack` parses it, TidalModels.h:61), then `audioQuality`, which often says LOSSLESS for hi-res tracks;
   - auth state → `jl_source_state` (`hasSession` false = signed_out, with no network call);
   - error codes → `jl_status`: 100/104/105 → signed_out; 200 → offline; 202 → rate_limited; 901 → cancelled; anything else, 201, 203, 204, 205, 206 and 900 included → failed with the message.
4. `resolve()` plan:
   - albums, playlists and artist top tracks are fetched asynchronously, seeded, and delivered in order;
   - a track that can't be resolved is skipped and counted in the completion's message;
   - `jl_kind_query` gives up to 300 tracks across pages;
   - `natural_context` is list for every kind; `open_settings` opens TIDAL's Preferences.
5. "All" is likely one `/v1/search?types=TRACKS,ALBUMS,ARTISTS,PLAYLISTS` request: the client already calls the generic `/v1/search?types=…` (TidalAPI.mm:480/512/542). That makes "All" one request per settled query instead of three under the shared 4-request gate. TIDAL confirms it in an in-app self-test.
6. **Quit:** once the provider's `on_quit` begins, no sink is called; every main-queue hop checks a quitting flag (5.4).

**Acceptance now:**
- `./Scripts/build.sh` prints BUILD SUCCEEDED; tests pass, including the plan, origin and mapper suites and a `kModeKey == "jl.browsing.enabled"` row.
- `nm -gU -C <binary> | grep -cE 'jl_router|jl_pb'` = 0.
- The header diff against the source sha is empty.
- Hands-on with the user, release build, on a profile whose old `jl.browsing.mode` is 1:
  - double-click appends and plays as today;
  - album and playlist rows drill in;
  - the menu is unchanged;
  - an album dragged into SimPlaylist keeps its order.
- If the user can't test (they often can't): an in-app self-test armed by a config int, with its results read from the console log.

**Acceptance later** (SimPlaylist U2-2 installed and Browsing on, or the debug override):
- A search double-click replaces Now Playing and plays that row; no user playlist changes; ⌘Z in Now Playing restores it.
- Q and Play Next queue handles (`queue_get_contents` shows handle items).
- Show on an album fills the Browser in order.
- With SimPlaylist installed there is exactly one Browser lock.
- No 5 s info stall (log the time).
- The provider passes `jl_source_contract.h`, and makes no request when signed out.

**Stays TIDAL's:** the API client, auth, the request gate, caches, quality pins, sync and its locks, `jl_tidal_lookup`, the input and link resolver, prefetch, the browser UI and its debounce, id formats, releases and changelogs.

### 8.2 Cloud Streamer session

**Where:** worktree cloud-streamer, branch dev/cloud-streamer (at 7b4fd06a, 3 ahead and 440 behind main, before its rebase).

**Goal:**
- SoundCloud and Mixcloud play through the router and drag with entities.
- The classic add path is fixed.
- Search is ready as two providers.
- Browsing off behaves as today, apart from the classic fixes.

**First step: rebase onto main** with the Safe Worktree Rebase Procedure. Done (Cloud, 2026-11-19):
- Its 3 extra commits were on main as patch-equivalent copies (different SHAs), so `git rebase origin/main` skipped all three with no conflicts. Not a fast-forward, same outcome: dev/cloud-streamer now equals origin/main 5c7d7ff9, SDK 2026-10-01, gnu++20, BUILD SUCCEEDED, 5 suites pass.
- Before it the branch built with gnu++17 (`Scripts/generate_xcode_project.rb:477, :522`) [verified]. The router needs C++20 (defaulted `operator==`, JLPlayRouterCore.h:304), which main's generator has (gnu++20) [map].
- The generator compiles every top-level `shared/*.{cpp,h,mm}` (~:83). The new headers add no compile unit.

**Headers:** as in 8.1, by the same routes and with the same `kModeKey` check and merge rule.

**Adopt now:**
1. **Classic fix, every mode** (`CloudTrackImportNotify` ~:489-517, `addTrackToPlaylist` ~:519):
   - pin the target by GUID (`playlist_manager_v5::playlist_get_guid` / `find_playlist_by_guid`);
   - refuse when `playlist_lock_get_filter_mask & filter_add`;
   - `playlist_undo_backup`;
   - check the `playlist_insert_items` return (SIZE_MAX = refused) and play the returned base, not `m_insertAt`.
2. **One Instance:** Main.mm `on_init` (:46), `stop()` first in `on_quit` (:69). `on_quit` also cancels `CloudSearchService` (it doesn't today). Debug override as in 8.1 (`CLOUD_ROUTER_FORCE_ON`): a throwaway profile only, never the daily one, launched from a terminal.
3. **Two source GUIDs:** SoundCloud and Mixcloud. A drag entity's `src` is the GUID of the row's service. Origins use `source = "foo_jl_cloud_streamer"`, `kind` search, label = the query.
4. **A pure plan function** `src/Core/CloudPlayPlan.h` with tests.
5. **Mode 1:** double-click (~:464) and Cmd+Enter → `addAndPlaySelectedTrack` (~:478):
   - `cacheMetadataForTrack` (~:699) first. A list play from a result list seeds every row's metadata without starting a thumbnail download for each row;
   - then `handle_create(url, 0)` on main (the input takes both URL forms);
   - then `router().play(…, Single for Mixcloud mixes, List for SoundCloud results)`.
   - Enter keeps "add" through `addToCurrent`.
6. **A context menu** (none today), mode 1 only: Play, Play Next, Add to Queue, Add to Current Playlist, Show in Browser, Copy URL.
7. **Drags:** `pasteboardWriterForRow` (~:742) adds `kEntities`. Before enabling multi-select, fix `CloudBrowserTableView`'s last-write-wins merge (~:28-38), or put the whole list on item 0 (D219).
8. **`loadView` (~:144-149):** stop re-running the last search when SoundCloud is selected. It spawns yt-dlp at layout load.

**Prepare for `jl_source_api.h`:**
1. **A job object per request**, with its own abort flag (`std::shared_ptr<std::atomic<bool>>`), replacing the shared `_abortFlag` (CloudSearchService.mm:22). `searchTracks` cancels and then resets that same flag (:69-72) [verified], so a running job may never see the cancel.
2. **Queues:**
   - one queue per service, so SoundCloud and Mixcloud run side by side (today one serial queue, :37);
   - provider jobs run on queues of their own, not behind the browser UI's jobs, so an uncancelled browser search never delays a provider search (at most one subprocess per client at once).
3. **SoundCloud:**
   - `jl_cap_enter_only`, with no debounce search;
   - it declares `search_deadline_ms` 35000 (35 s) and keeps yt-dlp's own 30 s timeout, so it reports the timeout itself first;
   - `resolve(query)` for the text of a search still running joins that search, never a second subprocess; for the text of the last finished search it returns that result.
4. **Mixcloud:** `debounce_ms` 400; `natural_context(mix)` = single.
5. **Pure mapper** `CloudTrack` → view:
   - id = `trackId`;
   - location = `internalURL` (soundcloud:// or mixcloud://, the drag's form); SoundCloud uses `webURL` when `internalURL` is empty;
   - title; subtitle = `artist` (CloudTrack has no uploader field); duration; artwork = `thumbnailURL`; kind track or mix;
   - at most 10 rows per kind; a provider may seed every delivered row's metadata, with no thumbnail fetch at delivery.
6. **Error mapping** with tests:
   - 100 → ok with 0 rows; 101 → cancelled; 102 → timeout;
   - 24 → rate_limited; 13 → failed with the message;
   - 10, 11, 12 (yt-dlp not found, not executable, invalid path; CloudErrors.h:23-25), carried raw and not folded into 13 → the search ends failed with the message; `get_state` then returns `needs_setup` with "SoundCloud needs yt-dlp", from a file check (exists and executable), never a subprocess;
   - Mixcloud: 20 → offline only when the network is known to be down (NSURLError -1009, -1005, -1020 and -1018), otherwise failed with the message; HTTP 429 → rate_limited; NSURLErrorTimedOut → timeout;
   - anything else → failed with the message.
7. **`resolve()`:** `cacheMetadataForTrack`, then `handle_create`. A track ref without seeded metadata is still created (it is playable), in ref order. A track that can't be resolved is skipped and counted in the completion's message.
8. **Quit:** once the provider's `on_quit` begins, no sink is called; every main-queue hop checks a quitting flag (5.4).

**Acceptance now:**
- Rebased; BUILD SUCCEEDED; tests pass (job and abort logic, mappers, plan); nm 0; the header diff is empty.
- Hands-on with the user. These checks must fail on today's code:
  - a playlist above the target is removed or reordered before an add completes: the track still lands in the original target (today the captured index then points wrong);
  - items are added to the target meanwhile: the new track lands at the end, and that track plays;
  - ⌘Z after an add removes it;
  - opening a layout with SoundCloud selected starts no yt-dlp;
  - nothing completes after quit.
- If the user can't test (they often can't): an in-app self-test armed by a config int, with its results read from the console log.

**Acceptance later:**
- As TIDAL's.
- A Mixcloud mix played from search leaves exactly one item in Now Playing and doesn't roll on to the next hit.
- Typing never spawns yt-dlp; Return does (one console line per spawn).
- Two overlapping searches, the first cancelled, deliver only the second.
- `jl_source_contract.h` passes.

**Stays Cloud's:** `CloudSearchService` internals, `YtDlpWrapper`, `MixcloudAPI`, caches, the input and link resolver, the Cloud Browser UI and Preferences, releases.

### 8.3 plorg note (needed for the user's "drag to plorg" step)

**Where:** worktree plorg, branch dev/plorg: 5 ahead and 86 behind main, in the middle of shadow-link work.

**Branch and headers:** as in 8.1: router work on its own branch (`feature/plorg-router`), the header copies in a commit of their own, the same merge rule, and a stop to ask when main's copy differs. plorg takes `jl_pasteboard.h`, and the router headers for `jl_router::kRoleProperty`.

1. **Register `kEntities`** in `registerForDraggedTypes` (`PlaylistOrganizerController.mm` ~:551).
2. **`validateDrop`** (~:1598): checks entities first. On a playlist node it accepts by type alone (`hoverHasOrderedTypes`, which reads no data) and returns Copy. It refuses a playlist that carries the router's role property.
3. **`acceptDrop`** (~:1689), a new first branch:
   - `readEntities` gives the locations in order;
   - order is kept: if every location is local, `handle_create(location, subsong)` for each one, in order; otherwise all locations, local ones included, go through one `process_locations_async` with `op_flag_no_filter` (SDK playlist.h:846: no presort, no duplicate removal);
   - on completion: target by GUID, refusal of a playlist with the role property, lock check (`filter_add`), undo point, append, check SIZE_MAX.
4. **Older SimPlaylists:** the SimPlaylist-rows path stays for them; entities win when present. SimPlaylist keeps D220 (empty indices from a bound panel) until it can require a plorg that reads entities: an older plorg would otherwise append the wrong tracks. Since entities win when present, keeping D220 costs nothing.
5. **Optional:** no 1 s hover-activation while a drag carries entities. Today it switches what Active-bound panels show.
6. **Proof:** plorg's tests, plus hands-on: a drag from a bound Browser panel lands in order, and ⌘Z undoes it.

---

## 9. Decisions for the user (recommendation first)

1. **Placement:** `jl_search` as a second element in SimPlaylist's binary. No standalone component, no `simplaylist jl_view=search` alias. **Yes.**
2. **Local corpus:** Library plus every playlist, deduplicated, live role playlists left out, shown as one "Local" source. **Yes, confirmed after U1-0's numbers.**
   - Why: the sandbox library is one small folder of 15 files, kept small on purpose so a launch doesn't rescan the share (D293). It is not your daily library, so the sandbox can't show what Library-only would find for you.
   - You answer this item with your daily library's track count, asked for together with U1-0's numbers (S28, S29).
   - The cost: "Save as autoplaylist" applies only to Library-only searches, so it moves to later.
3. **When the Browser is written:** Return and explicit Show only, never per keystroke. **Yes.**
4. **The gate:** rename the switch key in shared/ to `jl.browsing.enabled` in P9-1, so before the handover and in 2.0, amending P9-D2. **Yes.**
   - Your own Browsing then stays off until you turn it on in 2.1's card or prompt.
   - The alternative stays open for you to pick instead: delete the old key from the daily profile at a restart, with your yes.
5. **How Browsing is turned on:** the inline prompt in `jl_search`, the Preferences card and the band's Turn On. No welcome-sheet row, and nothing turns on just because the element is added. **Yes.**
6. **Embedded Browser by default** (`jl_browser=none` to opt out). **Yes.**
7. **Releases:** 2.0 = P8 + P9 (with the key rename) + U0-2, with Browsing hidden and the briefs sent; it also needs P9-10 and a JL Shell release, which needs your approval. 2.1 = search, Browsing's return and the frozen API. **Yes.**
8. **Send the plorg note with the two briefs.** **Yes.** Without it, the drag to plorg fails by design.
9. **Labels as typed** ("Browser · coltrane", "Playing from coltrane", Save named "coltrane"). **Yes.**
10. **Very large Shows** (a one-letter query hitting 100k): no cap if W18's 200k Show meets its targets. Otherwise cap at 50k, and the strip says "Showing the first 50,000 of N". **That rule.**
11. **⌘F** focuses the window's `jl_search`, and otherwise runs the core search as today. **Yes.** (S37 moves this to ⌘⇧F.)
12. **"Swap playlist to the browser view":** does it mean the sections cover the Browser while typing (as designed for U3, section 2.3), or something else? **Open.**
13. **`jl_search` as a JL Shell Playlist page choice:** the default Try JL Shell setup (bare `jl_shell`, window mode) can't host `jl_search`. Today it gets into the shell only through the "From the layout line" preset, which drops your own shell preset and forces the side columns, or through `mode=tabs`, a different shell mode (S16). Should JL Shell offer `jl_search` as a Playlist page choice, next to simplaylist and playlist? That is a shell release, and Try JL Shell's drawing and card text follow. **Answered 2026-12-17: yes (D501, S36).**

---

## 10. Rejected from the proposals, and why

**Placement and switching:**
- **A separate foo_jl_search_mac** (master §7): see section 1.
- **`simplaylist jl_view=search` and aliases for `jl_search`:** they don't work in a shell slot, and an alias can never be dropped.

**The gate:**
- **A default-off `Hooks::offered` in shared/** (Proposal 1): one switch would no longer serve the suite, and adopters would need lockstep releases.
- **Each adopter copying P9's hook:** the same problem.
- **Letting the maintainer's stale 1 bring Browsing on at 2.1:** D250 says it must stop counting.

**The source API:**
- **Off-main provider calls with sinks callable from any thread** (Proposal 2): more host complexity, and it breaks from `jl_tidal_api.h`'s rule.
- **`browse()` in v1:** no v1 caller.
- **`pfc::string8` fields in per-keystroke structs:** allocation per entity, and ABI coupling to each component's pfc.
- **`service_by_guid` to resolve sources** (Proposal 3): static template data in a shared header, where an own map is trivial.

**The flow and the UI:**
- **A live Browser while typing,** with or without merged undo points: Back history is flooded, and a playlist write lands per key.
- **⌘Return "play all hits":** not asked; one Return then Return covers it.
- **Results drawn in SimPlaylistView through `EphemeralListHost`** (p7 3.13): the real Browser already gives grouping, Grid, echo, undo, [Save] and drags. Entity rows have no handles.
- **A synthetic metadb top-up for a 100k corpus:** it writes a metadb, and whether hints stick is unproven. A stated linear fit comes first.
- **Facet columns, focus chips, the In-library badge, prefer-local, Save as autoplaylist, search history, pinned searches,** dragging container rows, artwork in result rows, cross-source ranking (master §6.1 option S1), Spotify: phase D or E, or later by request. History and pins would be profile writes.

---

## 11. Known unknowns, and who answers them

| Unknown | Answered by |
|---|---|
| Does `search_index_manager` resolve on the Mac core? | U1-0 census |
| Do bare words search all fields? | U1-0 `# search_bare` |
| What order does `flag_sort` produce? | U1-0 `# search_sort` |
| Cold build cost of a union index | U1-0 `# search_build` |
| Quoting of values in query syntax | U1-0 `# search_quote` |
| Does a custom index see tag edits? | U1-0 |
| Does the library index stay current after library changes? | hands-on |
| Does TIDAL's `/v1/search` take several types in one request? | TIDAL session, in-app self-test |
| Bound-path Show at 200k | W18, else U2-1's trial |

Edge case left as is: if SimPlaylist is uninstalled while `jl.browsing.enabled` is 1, an adopter keeps routing plays to Now Playing, and no switch is left in the UI. Now Playing is an ordinary playlist, and reinstalling SimPlaylist gives the switch back. Noted in the adoption doc.

---

## Folded corrections (S1-S14)

S1-S12 came from the fresh review behind D276 (1 critical, 12 important and 24 minor findings, all accepted). S13 and S14 came on 2026-11-18, from the TIDAL and Cloud Streamer sessions' checks of the preliminary provider spec. Each one won over the text it amended and is now folded into the sections listed, which read as the current rule, except where a row below is marked superseded.

| S | Correction | Sections changed |
|---|---|---|
| S1 | The switch key rename moves into P9-1 (`kRouterVersion` stays 1, namespace v1), so U0-1 is gone; probe flags seed either key; a negative-control pair that can fail either way; D210 and D230 amended; why the rename beats deleting the stale key, and that alternative left to the user | 0, 4.1, 5.5, 6 (Batch U0), 7, 8.1, 9 item 4 |
| S2 | D220 stays until SimPlaylist can require a plorg that reads entities; 8.3's "lets SimPlaylist drop D220" struck | 8.3 |
| S3 | TIDAL drags never block: `addAlbum` seeds then calls the verbs (`waitForAlbumIDs` is on the drag path); album rows write container entities only from cached track lists, else album URLs. **Superseded in part** by section 8's note: the adoption doc's A.1 item 6 is the later text, and it keeps the legacy rows' `kAlbumDropWait` until the legacy type goes | 8.1 |
| S4 | Cloud's acceptance checks must fail on today's code: a playlist above the target moved or removed, and items added meanwhile, replace the locked-add and deactivated-target checks | 8.2 |
| S5 | Adopters take headers in a commit of their own on `feature/<name>-router`, stop and ask when main's copy differs; TIDAL fast-forwards first; Cloud's rebase is done. **Superseded** for the header route by S15: adopters rebase onto main at or after 8ebce19d, not byte copies | 8.1, 8.2, 8.3 |
| S6 | The plorg note: order kept (all local: `handle_create` in order; else one `process_locations_async` with `op_flag_no_filter`), entities first in `validateDrop` returning Copy, headers and merge per S5, branch position named, role-property refusal. **Superseded in part:** "entities first" by section 8's note (the adoption doc's Appendix C keeps plorg's SimPlaylist branch first in `validateDrop`), and "headers and merge per S5" by S15 | 8.3 |
| S7 | U2's mode-0 exit: the Browser appears at the prompt's click and Now Playing at the first Play; the run copy is cleaned of roles first; the prompt's text | 3.2, 6 (U2 exit) |
| S8 | Quit is part of the provider contract: no sink call once `on_quit` begins; host sinks stay valid; a Quit event in the contract header | 5.4, 8.1, 8.2 |
| S9 | The Local snapshot's main-thread budget: role-playlist events never mark it dirty; `snap_ms` ≤ 16 ms, else slicing or `add_tracks` / `remove_tracks` | 5.5, 6 (U1-0), 7 |
| S10 | Acceptance without the user: an in-app self-test armed by a config int; the debug router override on a throwaway profile only, from a terminal | 8.1, 8.2 |
| S11 | Batch order: U0 is only U0-2, at the end of the first P9 run; the census and keystroke trial (old U0-3) becomes U1-0, outside the smoke trial; 2.0 also needs P9-10 and a JL Shell release; the handover goes out after P9-1, W9 and U0-2 | 0, 1, 3.1, 5.2, 5.5, 6, 7, 9 items 2 and 7, 11 |
| S12 | Minors: kind helpers `static inline`; `get_name` and Local's host label; resolve skips and counts, deadlines 15 s and 60 s; `lastHits` reset on rebuild; tag edits checked in U1-0; the embedded panel's `instantiate` mark and the mixed Properties check; ⌘F's one branch; `match_name` as an exact `strcmp`; Browser Return is SimPlaylist's own fork; the sandbox library's size unknown (D89); "H2" spelled out; TIDAL and Mixcloud error maps (its Cloud 11/12 → `needs_setup` item superseded by S14); no .mm or .cpp in shared/; entity `src`; Cloud list seeding; section 7's router row; question 12 | 2.1, 2.3, 2.6, 3.2, 5.4, 5.5, 6 (U1-0, U2 exit, U3-1), 7, 8.1, 8.2, 9 items 2 and 12, 11 |
| S13 | The TIDAL session's check: badge from `mediaTags` first; "All" likely one `/v1/search` request; 204 and 900 → failed; a cancellable handle removes queued requests too; dev/tidal-integration 91 behind and fast-forwards first; Cloud mapper fields and codes 10-12 | 8.1, 8.2, 11 |
| S14 | The Cloud Streamer session's answers: `search_deadline_ms` / `resolve_deadline_ms` in the header with caps and "still searching…"; at most 10 rows per kind; `resolve(query)` joins a running search; provider queues of their own; `needs_setup` from a file check; Mixcloud's offline rule; SoundCloud locations | 3.2, 3.5, 5.4, 5.5, 8.2 |
