# Design: Sources, Search & Playlists — master design

**Created**: 2026-10-30
**Status**: Draft for discussion
**Author**: Jenda + Claude
**Related**: `docs/design/2026-10-30-jl-shell.md` (the shell), `knowledge_base/15_SHELL_READINESS.md` (component contract), `knowledge_base/09_DRAG_AND_DROP.md`, `shared/jl_decorator_api.h`, `shared/jl_tidal_api.h`

## 0. Scope

How music gets from a **source** (media library, TIDAL, SoundCloud, Mixcloud, later Spotify) into something that **plays** — in classic layouts and in the JL Shell. Covers playlist roles, one search across sources, a dual-pane "build" workspace, a search-first "browse" workspace, the shared verbs, and what SimPlaylist v2 must become to carry all of it.

## 1. Principles (foobar first)

People use foobar2000 because of foobar2000. Spotify and TIDAL contribute *ergonomics*, never the model.

1. **Playlists stay the currency.** Everything playable is a `metadb_handle` (`file://`, `tidal://`, `soundcloud://`, `mixcloud://`) and lives in real playlists you can see, sort, tag, convert. No hidden "context" object replaces them.
2. **Browsing never changes what plays next.** Today SimPlaylist patches this with a guard (*Keep playback in its playlist*). It becomes a system rule.
3. **Nothing writes into your playlist unless you pointed at it.** Double-clicking a search result must not grow "Road trip".
4. **Local first.** Library results come first and are instant; a streaming copy of something you own is marked, and can be skipped in favour of the local file.
5. **One search field, many scopes.** foobar's query syntax stays first-class.
6. **One verb set everywhere.** Play · Play next · Add to queue · Add to… · Show · Open · Save — same names, same keys, every source.
7. **Keyboard-complete.** Every action has a key.
8. **Layouts keep working.** Each piece is a component usable in the layout editor; the shell composes, it does not lock in.

## 2. Where we are (audit, 2026-10-30)

| Source / view | Single click | Double-click / Enter | Drag out | Notes |
|---|---|---|---|---|
| ReFacets, Album List (core, not hostable in the shell) | refills the hidden **Library Viewer Selection** playlist; can redirect the *playing* playlist to it | ReFacets: replaces the current playlist and plays (host behaviour, PR #53 notes) | Album List writes `com.foobar2000.location(s)` (SimPlaylist 1.6.0 reads it) | Advanced › Library Selection Playlist › Activate |
| TIDAL browser | select; album tracks prefetched | track: **append to active playlist + play**; falls back to a playlist named "Tidal" when the active one refuses adds. Album/artist/playlist: drill in | per-row `public.url` (tidal://); album rows as **promised data** (`setDataProvider`); legacy `com.foobar2000.tidal.browser.rows` | Context: Queue, Import as New Playlist; Sync creates **locked** playlists; Save to library; `jl_tidal_lookup` (ISRC / artist+title match) |
| Cloud browser (SoundCloud, Mixcloud) | select | **append to active playlist + play** | per-row `public.url` | search per service via segmented control; SoundCloud search spawns yt-dlp |
| SimPlaylist | — | play in place | `com.foobar2000.simplaylist.rows` | **always shows the active playlist; ignores layout params** (`Integration/Main.mm`); playing-playlist guard; PR #53 auto-sorts the library selection; dormant "Finder open target playlist" (default *Inbox*) |
| Queue Manager | — | play | queue items | accepts drops; restore after restart; Stop After Queue |
| plorg | activates playlist | — | nodes | accepts SimPlaylist drops onto playlists |

Code refs: `TidalBrowserController.mm` (`getActivePlaylistOrCreate`, `pasteboardItemForAlbumRow`), `CloudBrowserController.mm` (`addTrackToPlaylist:startPlayback:`), `SimPlaylistView.mm` (`registerForDraggedTypes`), `docs/simplaylist.md`.

**Friction**

- **F1 Three sink conventions.** Projection playlist (library viewers), append-to-active (TIDAL, Cloud), new playlist (TIDAL import/sync).
- **F2 Double-click means three things.** Replace current playlist, append-and-play, drill in.
- **F3 Curated playlists get polluted** by append-to-active.
- **F4 Playback hijack** by the core's projection playlist — patched per component, not prevented.
- **F5 A search box per pane**, none across sources; library search lives in a different UI from TIDAL search.
- **F6 Ad-hoc drag formats.** SimPlaylist special-cases TIDAL order and Album List locations.
- **F7 No shared verbs.** TIDAL has "Queue", Cloud has none, library goes through the core context menu.
- **F8 The shell can't host ReFacets/Album List** (per `docs/research/custom-tab-switcher-feasibility.md`; confirm in the shell spike), so the shell needs its own library browsing anyway.

## 3. The model in one picture

```
 SOURCES              ENTITIES        VERBS                         SINKS  (real fb2k playlists, except the queue)
 Library  ─┐          track           Play  ───────────────────────▶ Now Playing   system · replaced per Play · undoable
 TIDAL    ─┤ search   album           Show  ───────────────────────▶ Browser       system · rewritten by browsing · never plays
 SoundCl. ─┼ browse ▶ artist   ────▶  Play next / Add to queue ────▶ Queue         handles, not positions
 Mixcloud ─┤ resolve  playlist        Add to target / Add to… ─────▶ your playlist only when you point at it
 Spotify* ─┘          mix             Save ────────────────────────▶ playlist / autoplaylist / synced
 * catalogue only — plays through a Library or TIDAL match (§6.7)
```

## 4. Playlist roles — the order

### 4.1 Roles

| Role | Written by | User can | Lock | Notes |
|---|---|---|---|---|
| **User** (default, no role) | only explicit actions: Add to…, drag, paste, Target pane | everything | — | unchanged foobar behaviour; playing from it plays in place |
| **Now Playing** | **Play** verb (replaces contents, `playlist_undo_backup` first) | edit, sort, save | none | carries *origin* → "Playing from: Library · Jazz · Coltrane" |
| **Browser** | **Show** verb, facet clicks, search-first workspace | sort (PR #53 auto-sort applies), select, drag out, context menu | `filter_default_action` only | never the playing playlist (§4.3) |
| **Synced** | provider (TIDAL sync) | play, sort locally if provider allows | provider's lock (exists) | badge + lock icon in plorg |
| **Auto** | core autoplaylist | — | core | "Save search as autoplaylist" (§6.6) |
| *Inbox* (candidate) | Finder opens, paste | everything | — | revives SimPlaylist's dormant `finder_open_target_playlist` |
| *Liked* (candidate) | ♡ on local or remote tracks | everything | — | source-agnostic likes as an ordinary playlist (Gatefold does the same) |

**Target** is not a role: it is the playlist a Build-workspace pane is bound to (§9.3).

### 4.2 Mechanism (all SDK, verified in headers)

- **Identity**: `playlist_manager_v5::playlist_get_guid / find_playlist_by_guid`. *Verified 2026-11-05* on 2.26 preview build 66 (TIDAL findings doc on `dev/tidal-integration`, JL Shell census): unique, never null, matches `playlists-v2.0/index.txt`, survives restart, rename and reorder; not found = `SIZE_MAX`; main thread only. Recycler restore and duplicates get **new** GUIDs.
- **Role tag**: `playlist_manager_v2::playlist_set_property(playlist, GUID, …)` stores `jl.playlist.role` and `jl.playlist.origin` (small JSON: source, kind, query or entity, label, generation) *inside the playlist*, persisted by the core. Any component finds the system playlists by scanning `playlist_have_property` — no shared config needed. Properties survive restart, rename and recycler restore, so the role tag also re-links a restored role playlist. A duplicate made with side info copies it, so two playlists with the same role tag mean a duplicate, resolved by the owner record.
- **Fork-on-play**: a `playlist_lock` on Browser with mask `filter_default_action` only. Its `execute_default_action(item)` copies Browser into Now Playing and starts playback there. This catches double-clicks from *any* view, including core views. All other operations stay allowed, so every component's router can write Browser without lock ownership games.
- **Queue from Browser or results enqueues handles** (`queue_add_item(handle)`), never playlist positions, because Browser contents change under them.
- **No public API hides a playlist.** The core can hide its Library Viewer Selection; we can't. Browser and Now Playing therefore appear in core playlist lists; plorg and the shell pin them as a "System" group at the top instead.

### 4.3 Fork-on-play: eager vs lazy

| | Eager (chosen) | Lazy |
|---|---|---|
| When | copy Browser → Now Playing at Play time | play in Browser; copy only when Browser is about to be rewritten while playing |
| Invariant | Browser never plays; Now Playing always does | playing playlist changes identity mid-listen |
| Cost | one handle copy per Play (cheap) | none until browsing |
| Highlight | SimPlaylist v2 "echo" highlight: if Now Playing's origin generation equals Browser's, highlight the same row in Browser | native |

### 4.4 Migration

Existing users keep **classic** behaviour: TIDAL and Cloud double-click append to the active playlist. A preference switches it: *When I play something from a browser: ◉ play it in Now Playing (your playlists stay untouched) ○ add it to the current playlist*. New installs and the shell default to Now Playing. SimPlaylist's guard stays for core ReFacets in classic layouts.

## 5. Verbs — one vocabulary

| Verb | Key | Effect | Sink |
|---|---|---|---|
| **Play** | Enter, double-click | the item in its *natural context* replaces Now Playing and starts | Now Playing |
| **Play next** | ⇧Enter | insert at queue front (flush + re-add, as Queue Manager reorders today) | Queue |
| **Add to queue** | Q | append to queue | Queue |
| **Show** | ⌥Enter, single click on a facet | project into Browser | Browser |
| **Open** | →, double-click on a container | drill into album / artist / playlist; ← goes back | — |
| **Add to target** | ⌘→ (⌥⌘→ inserts after target focus) | Build workspace | Target |
| **Add to…** | ⌘⇧A, menu | picker: recent playlists, plorg tree, New playlist… | user playlist |
| **Add to current playlist** | menu | the classic behaviour, kept as an explicit verb | active playlist |
| **Save** | ⌘S | Browser / Now Playing / results → new playlist | user |
| **Save as autoplaylist** | ⌘⇧S | Library queries only | auto |
| **Like** | L | ♡ (TIDAL favourite and/or Liked playlist, §13) | provider / Liked |
| **Reveal** | ⌘R | Finder (local), web page (remote) | — |

Keys are proposals: Enter, Space (play/pause) and Q (queue) match SimPlaylist today; the modifier combinations must be checked against the core's menu shortcuts before they ship.

**Natural context** is declared by the source per list: `list` (play the visible list from the row — Library and TIDAL tracks) or `single` (just this item — a two-hour Mixcloud mix shouldn't roll into the next search hit). Albums play the album, artists play the artist (Library: by date/album; TIDAL: provider decides).

**Implementation**: a header-only router in `shared/` (`JLPlayRouter.h`) compiled into every component, the same way `UIStyles.h` is. No central service owner is needed, because roles live in playlist properties.

## 6. Unified search

### 6.1 Options

| Option | Precedent | Verdict |
|---|---|---|
| S1 One merged, ranked list | Clementine 1.0 global search | ✗ ranking across sources isn't comparable; provenance blurs. Clementine's reviewer also found its three search fields confusing — keep *one*. |
| S2 Pick a scope first | Apple Music (Apple Music \| Library) | ✗ alone: forces a choice before you know where the music is |
| **S3 One field, sectioned results, scope chips** | Spotify/TIDAL kind tabs + Apple Music scope | **✓** Library section first and instant; remote sections stream in; chips narrow |

### 6.2 What the field accepts

| Input | Library | TIDAL / Cloud |
|---|---|---|
| plain words | through `search_filter` as typed | provider search string |
| foobar query (`artist HAS coltrane AND %date% GREATER 1960`) | as is | not sent; scope auto-narrows to Library with a hint |
| prefixes `artist:` `album:` `title:` `year:` | rewritten to query clauses | mapped to provider search types where they exist |

### 6.3 Timing

- **Library on every keystroke**: obtain `search_index_manager::get_library_index()` once on the main thread; per the SDK, the index object can then be searched from any thread (`search(filter, nullptr, flag_sort, abort)`, since 2.0). Abort on the next keystroke.
- **TIDAL debounced at 400 ms**, as its browser does today. **Mixcloud** (GraphQL) the same.
- **SoundCloud on Enter only**: its search spawns yt-dlp (`scsearch`) per query.
- Sections render as they arrive; a section never reorders after showing, it only appends.

### 6.4 "In library" and prefer-local

- TIDAL hits matching a local recording get an **In library** badge. Matching uses ISRC through the library index (`%isrc% IS …`), falling back to `jl_tidal_lookup`'s artist + title + length matcher (`Core/TrackMatcher`).
- Preference *Prefer local copies when playing*: Play and Add substitute the local handles.
- Never merge entries silently. In Roon, local and streaming copies of one album need manual "versions" grouping, and users report grouped local albums vanishing from filtered views — badge, don't fold.

### 6.5 Facets and focus (Library)

- **Facet columns**: Genre · Album artist · Album · Year (configurable titleformat), computed from the current result set on a background thread. This is ReFacets reimplemented on our side, because the shell can't host the core one.
- **Focus chips**: Lossless · Hi-res · Added this month · Never played (if foo_playcount is present) · Format. Each chip is a query fragment; chips and text combine via `search_filter_manager_v3::combine(…, combine_and)`.

### 6.6 Saving a search

- **Library search → autoplaylist** via `autoplaylist_manager::add_client_simple(query, sort, playlist, flags)`. It stays live — something Spotify can't do.
- **Remote search → pinned saved search** in the sidebar (re-runs on open).

### 6.7 Spotify — catalogue only

- **No Spotify API hands audio to a third-party player's pipeline**, so Spotify can't be a foobar2000 input, only a catalogue.
- **Developer-mode limits since February 2026**: the app owner needs Premium; 5 users per app; extended quota only for registered businesses with 250k+ MAU; search capped at 10 results for new development-mode apps; refresh tokens now expire after six months.
- **Realistic value**: import your Spotify playlists and likes, resolve each track to Library or TIDAL by ISRC, and save the result as a normal playlist. Search as a scope is possible but thin at 10 results.
- **Model**: bring-your-own client ID per user. Phase E.

## 7. Source provider API — `shared/jl_source_api.h` (sketch)

Header-only service, following `jl_decorator_api.h`: inline GUID, frozen v1 structs, off-main calls, cancellable.

**Superseded:** the current draft of `jl_source_api.h` is `docs/design/2026-11-17-unified-search.md` section 5.4 with its corrections (S14, S23). The struct shown here is superseded.

```cpp
enum jl_entity_kind : uint32_t { jl_kind_track, jl_kind_album, jl_kind_artist, jl_kind_playlist, jl_kind_mix };

struct jl_entity_ref {            // identity, cheap to copy, goes on the pasteboard
    GUID          source;         // provider GUID
    jl_entity_kind kind;
    pfc::string8  id;             // provider id, or fb2k location for tracks
};

struct jl_entity {                // display
    jl_entity_ref ref;
    pfc::string8  title, subtitle, year, location;   // location: playable fb2k path for tracks
    double        duration = 0;
    pfc::string8  artwork_key, isrc, quality_badge;  // e.g. "MAX", "HI-RES", "320"
    pfc::string8  quality_note;   // the badge's tooltip, e.g. "Dolby Atmos mix on TIDAL. Plays here in stereo."; empty = none
    uint32_t      flags = 0;      // in_library, explicit, unavailable …
};

class jl_source_provider : public service_base {
public:
    virtual GUID  source_guid() = 0;
    virtual const char* display_name() = 0;
    virtual uint32_t capabilities() = 0;                 // search | browse | resolve | playable | collection | radio
    virtual uint32_t natural_context(jl_entity_kind) = 0; // list | single
    // Off-main, streaming, cancellable. Pages arrive through the sink.
    virtual void search(const char* text, uint32_t kinds, jl_search_sink::ptr sink, abort_callback& abort) = 0;
    virtual void browse(const jl_entity_ref* node, jl_search_sink::ptr sink, abort_callback& abort) = 0;  // null = roots
    // Containers → playable locations, in order. Main thread receives the result.
    virtual void resolve(const jl_entity_ref& ref, jl_resolve_notify::ptr done) = 0;
    FB2K_MAKE_SERVICE_INTERFACE_ENTRYPOINT(jl_source_provider);
};
```

| Provider | Lives in | Backed by |
|---|---|---|
| Library | new `foo_jl_search_mac` | `search_index_manager`, titleformat facets |
| TIDAL | `foo_jl_tidal_mac` | existing API client, album track store, lookup |
| SoundCloud, Mixcloud | `foo_jl_cloud_streamer_mac` | existing `CloudSearchService` |
| Spotify | later | Web API, catalogue only |

## 8. Drag & drop contract — `shared/jl_pasteboard.h`

Every source writes, **per dragged item**:

1. **`public.url`** — the fb2k location (`file://`, `tidal://`, …). SimPlaylist already reads it (TIDAL's drag code relies on this). Containers are **promised** (`setDataProvider`), as TIDAL album rows do now. Core views don't take part in cross-component drags (KB 09 §3.2).
2. **`com.foobar2000.jl.entities`** — `{ref, ordinal}`. Lets a target keep **drag order**, show "Adding 3 albums…", and resolve containers itself.
3. **`public.utf8-plain-text`** — locations joined by newlines.

Reading rule: if `com.foobar2000.jl.entities` is present, keep drag order; otherwise sort like a Finder drop. This replaces SimPlaylist's TIDAL special case.

Readers: SimPlaylist (insert at index), plorg playlist node (append), Queue Manager (enqueue), shell sidebar "Browser" (Show), transport "Now Playing" pill (Play next).

## 9. Workspaces (shell) — also buildable as layouts

All three are compositions of the same parts. Switch with ⌘1 / ⌘2 / ⌘3; ⌘F focuses search in any of them.

### 9.1 Listen (default)

The shell's §4.2 composition: sidebar (system playlists + plorg), main pages, inspector, transport.

- **Up next** merges the queue and the rest of Now Playing, Spotify-style: "Next in queue …", then "Next from: Library · Coltrane".
- The transport shows the origin.

### 9.2 Browse — search-first (your idea: filter into a Browser playlist and play)

```
┌ ⌘F [ coltrane                         ]  All · Library · TIDAL · SoundCloud · Mixcloud ┐
│ Focus: [Lossless] [Hi-res] [Added ≤30d]                                                 │
├──────────────┬──────────────┬──────────────┬────────────────────────────────────────────┤
│ Genre        │ Album artist │ Album        │ TIDAL: Albums ▸ Tracks ▸ Artists (sections) │
│  Jazz    412 │  J. Coltrane │  Blue Train  │  A Love Supreme  MAX  ✓ in library         │
├──────────────┴──────────────┴──────────────┴────────────────────────────────────────────┤
│ BROWSER  · Library · Jazz › John Coltrane              [Save] [Save as autoplaylist]   │
│ SimPlaylist bound to role:browser — grouped, sortable, draggable                        │
│ Enter = Play (forks into Now Playing) · ⇧Enter Play next · Q queue                      │
└─────────────────────────────────────────────────────────────────────────────────────────┘
```

- **Keystrokes** update facets and remote sections.
- **Facet clicks and Enter in the field** write Browser, debounced ~250 ms with a generation counter. This is how ReFacets already behaves, minus the hijack.
- **Playing never touches Browser.**

### 9.3 Build — dual pane (your idea: pick from library/TIDAL into playlists)

```
┌ SOURCE ───────────────────────────────────┐ ┌ TARGET ▾ "Road trip 2026"  (+ New) ──────┐
│ ⌘F [ search all sources ] chips           │ │ SimPlaylist bound to playlist GUID        │
│ Miller columns: Artist ▸ Album ▸ Tracks   │ │ Delete removes · drag reorders            │
│ (NSBrowser; works for Library and TIDAL)  │ │ Tab switches pane                         │
│ ✓ on rows the target already holds        │ │                                           │
│ ⌘→ add to end · ⌥⌘→ insert after focus   │ │                                           │
└───────────────────────────────────────────┘ └───────────────────────────────────────────┘
```

- **Precedents**: Norton Commander's keyboard transfer, Traktor and rekordbox prep crates, Finder column view.
- **Target picker**: recent playlists first, then the plorg tree.
- **Already-in-target marks**: a ✓ on source rows the target already holds. The Build view's columns draw it; a SimPlaylist v2 source list (§10) gets it from a decorator provider through `jl_decorator_api.h`, which already exists for the intake review (intake doc 04).

### 9.4 Focus and the active playlist

- **Focusing a playlist-bound pane makes its playlist active**, so core menu commands (Edit › Remove, Sort, Undo) act on what you're looking at.
- **Result lists aren't playlists**, so focusing them leaves the active playlist alone.

### 9.5 Selection follows browsing

- Selecting results sets a `ui_selection_holder`, so album art, biography and properties follow what you browse.
- TIDAL tracks become handles cheaply from their location.
- TIDAL albums use the first prefetched track; the browser already prefetches on select.

## 10. What SimPlaylist v2 must become

1. **Binding modes from layout params** (`jl_bind=active | role:browser | role:nowplaying | guid:{…}`). Today it ignores params entirely, and dual-pane needs two instances bound to different playlists.
2. **List-source abstraction**: render a *playlist* or an *ephemeral handle list*. Search results then use the same grouped, cover-art renderer without creating playlists.
3. **Role headers**:
   - Now Playing: "Playing from …", with Save.
   - Browser: origin, with Save / Save as autoplaylist.
   - Target: the target picker.
4. **Fast full replace** — Browser rewrites at click speed. Targets to measure: 10k items replaced and regrouped in < 50 ms; a 200k Browser scrolling at 60 fps.
5. **Echo highlight** (§4.3).
6. **Drag contract** (§8), dropping the TIDAL special case. When bound to Browser, Q enqueues handles, not playlist positions (§4.2) — today it calls `queue_add_item_playlist`.
7. **Decorator badges**: source (TIDAL / SoundCloud), quality tier, in library, in target.
8. **Shell readiness** (`knowledge_base/15_SHELL_READINESS.md`): params, transparent background, palette roles.
9. **Album and tile views** (Gatefold's covers/tiles/compact) on the same model.
   - **Inline album expansion** (single click opens the track list under the cover, iTunes-11 style) is worth taking from PR #17's AlbumViewVanced.

## 11. Steering existing work (Phase A needs no shell)

| Component | Change |
|---|---|
| TIDAL | Double-click → router (classic stays available); Play next / Add to queue / Add to… / Show in the context menu; write `com.foobar2000.jl.entities`; register `jl_source_provider`; the "Tidal Auto-Playlist" backlog idea is subsumed by Now Playing; synced playlists should link by GUID, with the TIDAL playlist id as a property back-pointer (today they link by name, so a rename breaks the link; in the TIDAL backlog) |
| Cloud Streamer | same router and verbs; `natural_context = single` for mixes; SoundCloud search on Enter; provider registration |
| SimPlaylist | v2 list above; v1 meanwhile reads `com.foobar2000.jl.entities` order |
| plorg | "System" group (Now Playing, Browser, Inbox); synced badge + lock icon; accept entity drops |
| Queue Manager | "Up next" view: queue, then the rest of Now Playing with origin |
| PR #17 (Vanced: AlbumView, LibVanced, PlayVanced) | overlaps with Library browsing and the shell; harvest the album-grid + inline-expand interaction; don't land three more standalone browsers — invite the contributor onto `jl_source` and the pasteboard contract |
| Core ReFacets in classic layouts | untouched; SimPlaylist's guard stays |

## 12. Phases

| Phase | Deliverable | Exit criteria |
|---|---|---|
| **A. Contracts** | `jl_pasteboard.h`, `JLPlayRouter.h` with roles and fork-on-play, verbs in TIDAL and Cloud, classic/now-playing preference | TIDAL/Cloud double-click never modifies a user playlist (in the new mode); drag order kept everywhere; Undo on Now Playing restores what a Play replaced |
| **B. SimPlaylist v2 foundations** | binding modes, list sources, role headers, fast replace | two SimPlaylists bound to different playlists side by side; perf targets from §10 |
| **C. Unified search** | `jl_source_api.h`; `foo_jl_search_mac` with the `jl_search` element and Library provider; TIDAL and Cloud providers | Library results < 30 ms per keystroke on a 100k library; remote sections stream in without reflow |
| **D. Workspaces** | Browse and Build in the shell (and as layout recipes) | daily-drivable without the layout editor |
| **E. Extras** | Spotify catalogue import, radio where a provider supports it, recent Now Playing contexts, Liked | — |

**C:** the current draft of `jl_source_api.h` is `docs/design/2026-11-17-unified-search.md` section 5.4 with its corrections (S14, S23); the struct shown in section 7 is superseded.

## 13. Open questions — and how to settle them

1. **Is `search_index_manager` available on the Mac core?** Declared since 2.0; check with `tryGet` in the shell spike.
2. **Bare words in `search_filter`.** Does plain text behave as a simple all-fields search, as in the Windows search dialog? Test, or wrap words as `"%artist% %album% %title%" HAS word` clauses.
3. **Browser vs the core's Library Viewer Selection.** Reuse the core's hidden playlist (one projection system-wide, but core-controlled and the hijack source) or keep our own Browser (chosen)? Revisit after the spike.
4. **Now Playing replaced on every Play** (Spotify semantics, with undo plus Phase E history) **vs appended**. Chosen: replace.
5. **Likes**: a Liked playlist, `%rating%`, or provider favourites — or all three behind one ♡?
6. **ReFacets hostability** — *answered 2026-11-04 by the shell census:* ReFacets and the core's Album List, Playlist Picker and Selection Properties are `ui_element_mac` services, so a shell slot can host them (`docs/design/2026-10-30-jl-shell.md` §10).
7. **Spotify**: worth building at five users per app and 10 search results? Import-only is cheap; a search scope probably isn't worth it.

## 14. Ideas ledger — what each UI contributes

| Feature | From | Lands as |
|---|---|---|
| "Playing from …", context replaced on play | Spotify | Now Playing role + origin property |
| Queue panel: "Next in queue" then "Next from" | Spotify | Queue Manager "Up next" |
| Same verbs on every item (Play now / Add next / Queue / Radio) | Roon, TIDAL, Apple Music ("Play Next") | §5 router |
| Scope toggle Apple Music \| Library | Apple Music | scope chips |
| Kind tabs, quality badges | TIDAL, Spotify | result sections, decorators |
| Focus filters | Roon | focus chips → query fragments |
| One search across sources (and the three-box lesson) | Clementine | §6, single field |
| Facets + selection playlist | foobar2000 (Facets / ReFacets) | Browse workspace + Browser role |
| Autoplaylists, query syntax, titleformat grouping | foobar2000 | Save as autoplaylist, Library scope |
| Column browser | iTunes, Finder column view (NSBrowser) | Build source pane |
| Dual pane with keyboard transfer | Norton Commander, Traktor/rekordbox crates | Build workspace |
| Album grid with inline expansion | iTunes 11, PR #17 AlbumViewVanced | SimPlaylist v2 album view |
| Likes stored as a playlist | Gatefold | Liked candidate role |

## Sources

- SDK headers (`SDK-2026-10-01`): `playlist.h` (`playlist_lock::execute_default_action`, `playlist_manager_v2` properties, `playlist_manager_v5` GUIDs), `search_tools.h` (`search_index_manager`, `search_filter_manager_v3::combine`), `autoplaylist.h` (`add_client_simple`)
- [TechCrunch: Spotify changes developer mode API (Feb 2026)](https://techcrunch.com/2026/02/06/spotify-changes-developer-mode-api-to-require-premium-accounts-limits-test-users/); [vorplabs: Spotify API changes 2026](https://vorplabs.com/agent-tools/spotify-api-changes) (secondary — re-check Spotify's own changelog before building)
- [Clementine 1.0 global search](https://blog.desdelinux.net/en/clementine-1-0-and-her-global-search/)
- [Roon community: duplicate local and TIDAL album](https://community.roonlabs.com/t/duplicate-local-library-and-tidal-album/275164); [local albums disappear when grouped with Qobuz versions](https://community.roonlabs.com/t/local-albums-disappear-when-grouped-with-qobuz-versions/318450)
- PRs: #17 (Vanced suite), #26 (grouping pattern), #53 (library selection auto-sort)
