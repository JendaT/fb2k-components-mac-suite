# Intake 04 — SimPlaylist Decorator API & foo_jl_intake_mac

**Repo destination:** `docs/intake/intake-04-extension-spec.md`
**Owner:** extension worker · **Depends on:** doc 3 v1.3 (contract, normative), schema 1
**Status:** v1.10 — 2026-12-15 (Part A implemented and review-hardened; Part B
built and accepted in-app on the mock, user acceptance pending; share links
built, in-app run pending; automatic income scan built, untested in the app;
tag review, the CLI 0.5.0 items and the bundled CLI built and unit-tested,
untested in the app; the first-run setup (flow, sheet and cards) built and
unit-tested on the mock and offscreen, untested in the app).
v1.10 (2026-12-15) adds the first-run setup with CLI 0.6.0 (Setup): the
E_NO_RULES members and `rulesError` (State acquisition), `init`,
`bootstrap` and `doctor` (CLI invocation, Failure behavior), the setup flow
with its lane, auto-scan hold, settings and quit rules, and the
requirements check.
v1.9 (2026-12-10) adds the bundled CLI: the component ships the intake
command-line tool and runs it when `use_bundled_cli` is on and no CLI path
is set (CLI invocation, Preferences page, Build/layout). The component needs
macOS 13.
v1.8 (2026-12-10) drops the library prefix pair (`swap_prefix_from`,
`swap_prefix_to`, Library mapping on the preferences page): the CLI runs on
this Mac and reports Mac paths, so a library path is `placed.target_path` +
`/` + `files[].path`.
v1.7 (2026-12-10) adds what the component does with CLI 0.5.0 (doc 03 v1.3,
amendment 004): gc's own file list in the Delete confirmation, the reasons
why a root cannot be placed or needs review, a scan that goes on with the
archives the one before left, and rebuilt roots counted as updated. With an
older CLI everything stays as in v1.6. v1.6 (2026-12-09) adds the tag review
window (Tag review: `tags`, `tag-apply`, CLI 0.4.0) and follows doc 03 v1.3
(amendment 004): `E_LOCKED`, `E_BAD_RULES`, the kill rule and the Timeouts
table. v1.5 (2026-11-25) adds the automatic income scan (B12):
`scan <income>` on new files in an income folder and at startup, the
propose after it, the `auto_scan` preference, a propose of more than 4
roots in chunks of 4 (Chunked propose), and Refresh clearing tooltips left by `E_CLI_TIMEOUT`. v1.4 (2026-11-20) adds share links (B11, the plorg shadow
link, `docs/shadow-link.md`): path matching, preferences page, Swap, Delete
local copy. v1.3 (2026-11-16) applies CR-EXT-002 (`docs/intake/CR-EXT-002-doc04.md`):
Swap, Delete local copy, row colours, confirmations, cache gate, reload
triggers, watch filter, sheet window. v1.2 (2026-11-15) aligns Part B with doc
03 v1.2 (amendment 003), the Part B plan and the S0 path probe
(`docs/intake-mac-paths.md`); Part A is unchanged.

## Part A — SimPlaylist row/group decorator provider (generic)

A new suite-level extension point so SimPlaylist stays intake-agnostic and
renders decorations from any registered provider. Lives in `shared/`.

### Service interface (as implemented in `shared/jl_decorator_api.h`, v1)

```cpp
// shared/jl_decorator_api.h (header-only; GUID is a C++17 inline variable)
class NOVTABLE jl_row_decorator_provider : public service_base {
public:
  // Batched, called off-main-thread; must be fast or answer from cache.
  // out must be resized to items.get_count(), index-aligned; default-
  // constructed entries mean "no decoration".
  virtual void decorate(metadb_handle_list_cref items,
                        pfc::list_t<jl_row_decoration> &out) = 0;
  // Group-level decoration for SimPlaylist group headers (off-main-thread).
  virtual bool decorate_group(const jl_group_key &key,
                              metadb_handle_list_cref members,
                              jl_group_decoration &out) = 0;
  // Context menu contributions for current selection (main thread).
  virtual void context_actions(metadb_handle_list_cref sel,
                               pfc::list_t<jl_context_action> &out) = 0;
  // Invoke an action returned by context_actions() (main thread).
  virtual void execute_context_action(uint32_t action_id,
                                      metadb_handle_list_cref sel) = 0;
  // Invalidation callbacks (register/unregister on main thread; providers
  // may fire from any thread and must support multiple concurrent
  // callbacks -- one per host panel instance).
  virtual void register_invalidate_callback(jl_decoration_invalidate_callback *cb) = 0;
  virtual void unregister_invalidate_callback(jl_decoration_invalidate_callback *cb) = 0;
  FB2K_MAKE_SERVICE_INTERFACE_ENTRYPOINT(jl_row_decorator_provider);
};

typedef uint32_t jl_rgba_t;  // packed 0xRRGGBBAA; 0 = none / host default

struct jl_row_decoration  { jl_rgba_t bg_tint = 0; jl_icon_id icon = jl_icon_none;
                            jl_rgba_t icon_color = 0; pfc::string8 tooltip;
                            bool strikethrough = false; bool pending = false; };
struct jl_group_decoration{ pfc::string8 badge_text; jl_rgba_t badge_color = 0;
                            jl_icon_id icon = jl_icon_none; };
struct jl_group_key       { pfc::string8 header_text;
                            metadb_handle_ptr first_member; };
struct jl_context_action  { pfc::string8 title; uint32_t action_id = 0;
                            bool enabled = true; };

class NOVTABLE jl_decoration_invalidate_callback {
public:
  // Empty list = everything from this provider changed. Any thread.
  virtual void on_decorations_invalidated(metadb_handle_list_cref affected) = 0;
};
```

Deviations from the draft v1 sketch (resolved during implementation):
- `COLORREF bg_tint` + `float tint_alpha` merged into one packed
  `jl_rgba_t` (0xRRGGBBAA); 0 means none — no Windows types on mac.
- `const char* tooltip` became owned `pfc::string8` (no lifetime issues
  across the async cache).
- `set_invalidate_cb(cb)` became a register/unregister pair: multiple
  SimPlaylist panel instances each observe invalidation.
- Added `execute_context_action()` — the sketch listed actions but had no
  invocation path.
- Added `strikethrough` (rejected-row rendering) and `pending` (provider
  will answer later; host renders undecorated and re-queries after the
  invalidate callback) to `jl_row_decoration`.
- `jl_icon_id` is a fixed generic glyph enum (circle open/left-half/
  right-half/filled, warning, cross, check, arrow); values are stable ABI,
  append-only. Hosts render them as text glyphs.

Contract clarifications (adopted after the Part A code review; normative,
mirrored in the header):
- `decorate()`/`decorate_group()` may be called **concurrently** from
  multiple threads — each host panel runs its own serial query queue.
  Providers must be thread-safe.
- `unregister_invalidate_callback()` does **not** synchronize with in-flight
  callback invocations. Hosts must keep the callback object valid after
  unregistering (SimPlaylist intentionally never frees its adapter);
  providers should stop invoking promptly but need not block on in-flight
  deliveries.
- Multi-provider merge is host-defined: first-registered-provider-wins per
  row/group, whole-decoration (no field-wise merging); enumeration order is
  unspecified. v1 targets a single active provider.
- Hosts may truncate the `decorate_group()` member list for very large
  groups (SimPlaylist passes at most the first 64; `first_member` is always
  `members[0]`).
- Struct layouts are **frozen** for v1 (they cross the dylib boundary by
  value). Extensions require `jl_row_decorator_provider_v2` with its own
  GUID and new struct types; `jl_icon_id` is the one append-only exception.

### SimPlaylist changes (implemented)
- Enumerate providers at panel init; query `decorate()` in the existing
  virtual-scroll fill path (batch = visible range + overscan of 32 rows),
  cache per handle, invalidate on provider callback or metadb change.
  Cache/index model is the pure `Core/DecorationStore` (unit-tested,
  benchmarked); SDK bridging lives in `Integration/DecorationCoordinator`.
  In-flight query batches are dropped on any invalidation (generation
  counter), so stale answers never enter the cache.
- The gutter is presence-based, not activity-based: any registered provider
  (including one that is inert, e.g. after failing its own init gate) makes
  the 16 pt gutter appear.
- Render: row background tint under selection layer; status icon in a new
  optional leading gutter column (16 pt, laid out in both the view and the
  header bar only when a provider exists); group badge appended to group
  header; tooltips via a dynamic tooltip owner; strikethrough on track text.
- Zero providers registered ⇒ zero overhead (guard before batching): the
  coordinator factory returns nil and the draw path adds only dead branches.
  Verified against the pre-change scroll-fill benchmark (see the SimPlaylist
  DEVLOG entries of 2026-07-11): post-change numbers inside the baseline
  noise band on a 5k-row playlist.
- Providers must never block: decorate()/decorate_group() run on a
  background queue and must answer from the provider's own cache or return
  "pending"; pending rows re-request after the provider's invalidate
  callback fires.
- Decorations render in the sparse group model path (the default); the flat
  fallback mode for very large playlists and the legacy node path are
  intentionally untouched in Part A.

## Part B — foo_jl_intake_mac (first provider)

### Responsibilities
Read-only view over intake state + command trigger, built to doc 03 v1.3
(schema 1) and checked against SimPlaylist v2 (`dev/simplaylist`, same API).
Reads sidecars and CLI `--json` output, mutates only through `intake`
commands, never writes files, tags, sidecars or the journal itself. Commands
run from the context menu or the tag review window, and one runs by itself:
`scan <income>` when new files land in an income folder, then `propose` for
the roots it resolved (B12, see Automatic income scan).

### State acquisition
- **Version gate:** `intake version --json` passes only when `data.schema` is
  the integer 1 (`"1"`, `1.0`, `true`, `2` or a missing value fail).
- **Feature detection** through `data.commands`, else the `cli` semver: Reject
  when `reject` is listed (fallback ≥ 0.2.0); Resume by id needs ≥ 0.2.1
  (0.2.0 ignores ids with `--resume`); income watch only when `income` is
  listed; the automatic scan only when `scan` is listed (no semver
  fallback) and income folders are known; the tag review items only when
  `tags` and `tag-apply` are both listed (no semver fallback).
  What CLI 0.5.0 changed adds no command, so the `cli` semver alone decides
  (≥ 0.5.0; a pre-release counts as older), with one check each for gc's
  list in the Delete confirmation, the `tier_reject` rule of the menu and
  the automatic propose, the scan after `deferred`, and rebuilt roots. The
  new summary fields (`placement_blocker`, `quality`, `review_signals`) are
  used wherever a row has them; a reply without a field reads as before.
  `proposal.ranked`,
  `assigned_by`, `target_path` by presence. When a
  CLI before 0.3.0 omits the last two they are unknown: no "· yours" mark
  and no slot-pending gating (execute's own refusal is shown instead). The
  component does not read sidecars to fill them in.
- **No rules** (CLI 0.6.0, doc 03 v1.4): `E_NO_RULES` from `status`,
  `income` or `scan` carries `path` (the rules folder in use, null when
  none is configured), `path_exists` and `found` (which of income.yaml,
  structure.yaml, styles.yaml, genre-map.yaml and label-map.yaml exist);
  the envelope keeps them (`CliError.noRules`, absent from an older CLI).
  The loader copies the first `E_NO_RULES` or `E_BAD_RULES` entry of a
  `status` envelope into `LoaderStatus.rulesError`; a `status` envelope
  without one clears it, and so does a reconfigure; a timeout or a spawn
  failure (no envelope) leaves it. The Rules card reads it (Setup). The
  inert reason stays "status: <error>".
- **Load:** one full `intake status --json` into an immutable snapshot, swapped
  in under a short lock. Rows lacking `id`, `root_path` or `status` are dropped
  and logged; unknown statuses render nothing. State follows `status`.
- **Income-folder guard:** a root whose `root_path` is an income folder
  itself (a loose audio file at the folder's top level made `scan` write
  `<income>/.intake.json`) is ignored: no members, decoration, tooltip,
  badge or menu action, so stray rows under the folder do not act on it.
  Compared with the root-matching key (normalisation, NFC, mount aliases)
  against `intake income --json`; no guard when income is not offered or
  its last call failed. One Info line per root per session.
- **Members:** virtual roots and singles (named sidecar
  `<root_path>/.intake.<id>.json`, doc 01) match only their `files[]`; other
  roots match every file under `root_path`. A named sidecar that fails to
  parse (non-atomic writes) is retried once, then the old list is kept.
- **Row paths:** `file://` is stripped by hand; `mac-volume://<UUID>/…`
  (foobar2000's form for network-share tracks) converts with
  `filesystem::g_get_native_path` inline in `decorate()`: about 1 µs, no I/O,
  thread-safe (`docs/intake-mac-paths.md`). Other schemes never match. A path
  under a network mount becomes a share-relative key (`smbfs:<share>/<rest>`)
  from `getmntinfo(MNT_NOWAIT)` (no network I/O; user and host ignored), so
  two mounts of one SMB share (`/Volumes/<share>`, `/Volumes/<share>-1`)
  match each other. CLI root paths get the same mapping, rebuilt on mount and
  unmount and, with share links configured, whenever the links are read
  (see Share links: also at the start of every load, so a mount whose
  notification has not come yet is mapped then). Then lexical
  normalisation and NFC; case-sensitive.
- **Share links** (path matching, B11; `docs/shadow-link.md`): after the
  plorg migration foobar2000 keeps share items as `file://<link>/<rel>`
  under a local symlink that a mount agent points at the share's current
  mount point (`/Volumes/music`, `/Volumes/music-1`), at `/Volumes/music`
  while unmounted, or at a local mirror. The CLI keeps reporting
  `/Volumes/...` roots. The `share_links` preference names the links.
  - **When read:** on the loader queue at the start of every load (before
    any CLI call), on a mount or unmount notification and again 2 s and
    10 s after it, on Refresh and Reload now, and when the preference
    changes. There is no watch on the link: a re-point with none of these
    is seen at the next one. With no link configured none of these reads
    runs, apart from the one that drops the old links when the preference
    is emptied (the alias table is read at the first load and on mount
    events only, as before share links).
  - **Read rules:** the path is cleaned lexically; its parent is resolved
    one component at a time (`lstat`/`readlink`), each component checked
    against the mount table first, and the walk must finish locally; the
    link itself must lie on a local filesystem by the mount table; only
    then is that one path read. A symlink's target is resolved the same
    way (a chain is followed, `..` is taken physically) and the walk stops
    where it enters a network mount, keeping the rest as written. Nothing
    inside a network mount is examined, the share's mount point included.
    Outcomes: a symlink (also when its target does not exist, as the
    unmounted placeholder), not a symlink, missing (the link or a folder
    above it), on a network volume, a loop (more than 32 links).
  - **Mapping:** only a link read as a symlink gets an entry. A link whose
    path is `/`, equals a mount point (ASCII case ignored) or lies on a
    network volume gets none, and neither does any other outcome: such a
    path matches as it did before. Each of these links, and each link off
    the share, gets one Info line when that state appears, not again
    while it stays. The entry rewrites the link path to its target's key,
    the target first mapped through the smbfs entries: a link to
    `/Volumes/music` or to `/Volumes/music-1` turns
    `/Users/x/Music/NAS/music/income/a.wav` into
    `/smbfs:music/income/a.wav`, the key `/Volumes/music/income/a.wav`
    gets. Link paths
    match after lexical normalisation and NFC (an NFD link text meets an
    NFC row), case-sensitively; one longest-prefix pass covers mount points
    and links. Rows outside every link are unaffected. A row that spells a
    link path in another letter case (`share_links` has
    `/Users/x/Music/NAS/music`, the items `/Users/x/music/NAS/music/…`)
    matches nothing, although on a case-insensitive volume it is the same
    link: Delete local copy counts it as unchecked and Swap skips rather
    than write a second spelling (see there). The page cannot see the
    items' spelling, so its hint asks for it.
  - **Off the share:** a link whose target does not lie under a mounted
    smbfs share maps to the target's own key, so its rows match only roots
    that lie there. A link to the unmounted placeholder `/Volumes/music`
    keeps matching the roots under `/Volumes/music`, which are unaliased
    while the share is unmounted, so its rows keep the last load's tint; a
    link to a mirror matches no `/Volumes` root (no tint).
  - **Limits:** CLI roots are normalised lexically only, while a link's
    target is resolved physically, so a root spelled through a local
    symlink (`/tmp/...` for `/private/tmp/...`) does not meet a link that
    leads to the physical path (roots under a share's `/Volumes` mount
    point are not affected: the walk stops at the mount point). A target
    through a symlink on the share, or with `..` past the share's mount
    point, keeps its lexical spelling, which need not be the CLI's.
    Archive items (`unpack://…|file://<link>/…`) match nothing, as before.
- **Decorate path:** in-memory lookups only; no CLI call, `stat`, `realpath`
  or other share access (share links included: the decorate path only
  reads the table). An unmounted share means no tint (except rows under a
  share link to the placeholder, see Share links), never a hang.

### Refresh and invalidation
- **Watch:** FSEvents on the income folders from `intake income --json` (when
  listed), the watched-folders preference and the parent of every known
  root. An event counts when it is a sidecar name (`.intake.json`,
  `.intake.<id>.json`, the CLI's `isSidecarName`), a folder renamed, moved
  or removed (its roots change without a sidecar event), or an FSEvents
  rescan, dropped-events, mount or unmount flag (everything counts as
  changed); other names are ignored.
- **Arrivals (B12):** the same stream also hands every event of each
  callback, before the filter above, to the automatic scan. It has its own
  rule: a file or folder created, renamed or modified under an income
  folder that is not a sidecar or other ignored name, or a rescan or
  dropped-events flag there, schedules a scan of that income; mount and
  unmount flags do not (see Automatic income scan). It never changes what
  reloads.
- **Reload:** an event batch (1 s debounce), the exit of a command the
  component started (an automatic scan: once, after the propose that
  follows it; with more than 4 roots to propose, the chunked propose's
  first reload, before its first chunk, then one after each chunk), a
  change of the CLI that runs (CLI path, `use_bundled_cli`), bun path or
  rules folder (with `version` first), a mount event, Refresh or the page's Reload now
  triggers one coalesced full `status --json` load, never a filtered one
  (doc 03 gives `--filter` no cost guarantee). After a mount event
  `income --json` runs before it, so the preferences list shows which income
  folders exist now. Other preference changes
  load nothing: watched folders rebuild the watch set, share links are
  read again (see Share links and Invalidation), colours rebuild from the
  last load (see Invalidation), the log level and the confirmations apply
  at once.
  FSEvents sees only changes made through this Mac (Terminal runs
  included); changes made on the NAS need Refresh. No polling.
  The one load retried on a timer: before the first good load, one that
  ended with `E_CLI_TIMEOUT` (a share still asleep at the start) runs again
  after 15 s, then 60 s, then every 5 min. The provider stays inert between
  the tries, only the first failure gets an Error line, any other load takes
  the place of the next try, and none starts while a killed call is still
  alive.
- **Invalidation:** per-root fingerprints (match key, members, row visual,
  group badge) are diffed; any change or the first successful load fires one
  invalidate-all, never from inside `decorate()`. A colour change rebuilds
  the visuals from the last successful load on the loader queue, with no CLI
  call, and fires one invalidate-all only when a row or badge now renders
  differently and the provider is not inert (none when no root uses the
  changed colour). The page writes a colour 0.25 s after the well's last
  change, so a drag rebuilds once.
  A share link read that changes the alias table (a re-point, a link
  added or removed) rebuilds the last load's keys on the loader queue,
  with no CLI call, and fires one invalidate-all only when a row can now
  decorate differently (the same diff as a mount change); an unchanged
  table publishes nothing.
  A CLI, bun or rules change clears the view first (one invalidate-all when
  rows were shown).

### Row decorations (status → visual)
Covers the doc 03 lifecycle (new → resolved → proposed → approved → placing
→ placed → gc_done, plus rejected). `needs_review` may accompany new,
resolved or proposed and is sticky until `approve`.

| status | tint | icon | note |
|---|---|---|---|
| new/resolved | intake blue | ○ | |
| new + needs_review | intake blue | ○ | tooltip "needs review" |
| resolved + needs_review | amber | ⚠ | tooltip "needs review" |
| proposed | teal | ◐ | |
| proposed + needs_review | amber | ◐ | tooltip "needs review"; also when user-assigned |
| approved | teal | ◑ | |
| placing (transient, during execute) | teal | → | tooltip "placing — see intake status" |
| placed, `verified: true` | green | ● | |
| placed `verified: false`, gc_done, unknown | none | none | |
| rejected | grey | ✕ | strikethrough |

- **Amber** = `needs_review` on a resolved or proposed root, with or without a
  proposal; a user-assigned proposal keeps it while the flag is set.
- **Colours** come from the `tint_*` settings; defaults blue `0x4A90D938`,
  amber `0xE5A50A38`, teal `0x2AA19838` (proposed and approved), green
  `0x3FB95038`, grey `0x80808028`. The icons that take a colour (⚠ and ◐ on
  amber, ● on placed) draw it at full opacity, except on a tint whose alpha
  is `0x99` (60%) or more, where they use the host's label colour, as every
  other icon does. A tint of 0 draws no background and leaves its icon in
  the label colour; a colour with alpha 0 draws no background but still
  colours those icons.
- **Row tooltip (B13):** every row that gets a visual has a tooltip, one
  line each (joined with `\n`; SimPlaylist shows a plain string), a line
  left out when it has nothing to say:
  1. `Intake: <Status>` (New, Resolved, Proposed, Approved, Placing,
     Placed, Rejected), plus ` · needs review` when `needs_review` is set
     on a new, resolved or proposed root. With CLI 0.5.0 the reasons
     follow, in the CLI's order: ` · needs review: files changed after the
     first scan, release not identified` (`review_signals`, see Words for
     the CLI's reasons). An empty list (a sticky flag whose reason is gone)
     or an older CLI: the flag alone.
  2. `placing — see intake status` on placing.
  3. The target: `Target: <tier>/<collection>/<rest>` from
     `proposal.target_path`, relative to the tier root's parent (e.g.
     `music.hq/[Psytrance & Goa]/Logic Bomb/Logic Bomb [2000] Headware`). The
     collection folder is found by `target_collection` (the folder name,
     bracketed or not; also the CLI's sanitized spelling), NFC on both
     sides; when it is not in the path, the last four components. No
     target on new, resolved, proposed or approved: the CLI's reason when
     it gives one (`placement_blocker`, CLI 0.5.0, see Words for the CLI's
     reasons), with or without a proposal. Without that word, for a null
     `target_path`: on a singles root `Target: <collection> · slot
     pending`; on any other root `Target: none, cannot be placed (see
     intake status)`, whoever assigned it (tier `reject`, no album name: a
     target that can never be built). No `target_path` member (CLI 0.2.1):
     `Target: <collection>`. A resolved root with no proposal:
     `No target yet: Propose (or Assign to a collection first)`.
  4. With a proposal: `Assigned by you` (`assigned_by` user), `Assigned by
     the engine (confidence 0.91)`, or `Confidence 0.91` when `assigned_by`
     is absent.
  5. The root's last per-command error, kept until its status changes (an
     `E_CLI_TIMEOUT` one also until Refresh, see Failure behavior).

  A root whose status renders nothing (placed unverified, gc_done,
  unknown) gets only its last error as a tooltip-only visual, if it has
  one; the inert state keeps its single line (see Failure behavior).
- **Words for the CLI's reasons** (CLI 0.5.0; both vocabularies are open,
  doc 03 v1.3). The target line for a `placement_blocker`:

  | `placement_blocker` | Tooltip line |
  |---|---|
  | `no_collection` | `Target: none, no matching collection (assign one)` |
  | `singles_slot` | `Target: <collection> · slot pending`; without a proposal `Target: slot pending` |
  | `tier_reject` | `Target: none, quality too low for the library`, then `: <quality.summary>` when given |
  | `tier_unconfigured` | `Target: none, no library folder configured for music.<quality.tier_eligible>` (`… for its quality` without that field) |
  | `naming_failed` | `Target: none, no folder name can be built (artist or album missing)` |
  | anything else | `Target: none, cannot be placed (<value>)` |

  The words for `review_signals`:

  | Signal | Words |
  |---|---|
  | `files_changed` | files changed after the first scan |
  | `low_confidence` | low confidence in the album |
  | `tier_reject` | quality too low |
  | `singles` | loose tracks, not identified |
  | `iso_needs_manual_unpack` | disc image to unpack by hand |
  | `flac_decoder_missing` | no FLAC decoder to check the audio |
  | `flac_decode_failed` | a FLAC file does not decode |
  | `archive_name_code_page_guessed` | file names in the archive may be garbled |
  | `identification_unconfirmed` | release not confirmed |
  | `unidentified` | release not identified |
  | `assign_low_confidence` | low confidence in the collection |
  | `assign_low_margin` | another collection fits almost as well |
  | anything else | as given, a space for each `_` |

  A root that has a target path shows it, whatever the blocker. The CLI
  gives no blocker for a null target that `propose` would build now (a tier
  added since); such a root still reads `cannot be placed`.
- `gc_done` renders nothing: the local copy is gone, and rows swapped to
  library paths match no income root (library rows are not intake rows).

Group header badge, when every mapped member (the host passes at most 64)
belongs to one `proposed` or `approved` root:
- `→ [Collection A] · 0.91` (target + confidence); user-assigned: `· yours`
  instead of the CLI's 1.00.
- Amber on the review rule or confidence below 0.6, with the first other
  `ranked` entry as a hint in the text (API v1 has no group tooltip), e.g.
  `→ [Collection A] · 0.61 (alt: [Collection B])`; no hint without `ranked`.
  The amber badge uses the review colour at full opacity at any tint alpha
  (the group header is not tinted); `tint_review` 0 gives the host's colour.
- Null `target_path`: on a singles root (with CLI 0.5.0: blocker
  `singles_slot`) `→ [Collection A] · slot pending`,
  on any other root `→ [Collection A] · cannot be placed`; amber, no hint,
  whoever assigned it. From CLI 0.3.0 compilations get a target (amendment
  003), leaving the singles slot; tier `reject`, a missing album name and
  an unconfigured tier are null for good.
- **Singles or not:** a `placement_blocker` (CLI 0.5.0) decides, `singles_slot`
  or another word. Without one the root's kind is the only signal: a singles
  root is one whose named sidecar (`.intake.<id>.json`, read for its
  `files[]` anyway) has `"singles": true` (doc 01); a lone root whose
  sidecar is not read counts as singles when its `cluster.album` is null
  (singles always have none).

### Title-formatting fields (B13)
Three global fields, usable in any title-formatting script (SimPlaylist
columns and group patterns included), from a
`metadb_display_field_provider_v2` (`process_field` and `process_field_v2`
answer alike):

| field | value | no value (false, nothing written) |
|---|---|---|
| `%intake_status%` | the doc 03 status id: `new`, `resolved`, `proposed`, `approved`, `placing`, `placed`, `rejected`, `gc_done`; an unknown status: the CLI's text | never, for a row under a known root |
| `%intake_target%` | `proposal.target_path` in the tooltip's form (from the tier folder on, see Row tooltip) | no proposal, a null target, or no `target_path` member (CLI 0.2.1) |
| `%intake_collection%` | `proposal.target_collection` | no proposal or no collection |

- **Which rows:** the same root mapping as the decorations (normalisation,
  NFC, mount aliases, members, deepest root). A row outside every known
  root, any row while the provider is inert or before the first load, and
  rows of other schemes have no value, so `[%intake_target%]` collapses.
  Roots that render nothing (placed unverified, gc_done, unknown) still
  give values where their rows map, i.e. whole-directory roots; a virtual
  one matches nothing, as its member list is not read (see Members).
- **Cost:** values are computed once per root when the snapshot is built;
  `process_field` does no I/O, takes no lock, makes no foobar2000 call but
  the handle's `get_path()`, and allocates nothing for an already-normal
  ASCII path. A path with a non-ASCII byte (names stored decomposed on an
  SMB share) goes through NFC only when its ASCII folder, the part before
  the segment with the first non-ASCII byte, is under a root or an ancestor
  of one; other rows are ruled out by that folder alone (also on the
  decorate path). The three fields of one row map it once: each thread
  remembers its last row.
- **mac-volume rows:** `process_field` may not call
  `filesystem::g_get_native_path`, so a volume table stands in for it:
  seeded per mount under `/Volumes` off the main thread
  (`g_get_canonical_path("<mount>/")` gives `mac-volume://<UUID>/`,
  `g_get_native_path` of that gives the root foobar2000 resolves it to),
  re-seeded on mount, unmount and Refresh, and learned from rows the
  decorate path converted, also before a field is first used (a stale
  volume id of a share that is still mounted is known only this way, once
  one of its rows was shown; SimPlaylist does not decorate rows again when
  a field comes into use). The
  remainder after `<UUID>/` is taken raw (S0, plorg). A row of a volume id
  the table does not know has no value.
- **Refresh:** foobar2000 caches field values until
  `metadb_io::dispatch_refresh`. Nothing is refreshed until a field was
  evaluated once. After that, each published view or volume table change
  marks the roots whose key, member list or values changed (all roots on an
  alias table change, a volume change or an inert switch), and at most once
  per second the main thread reads every playlist's items once, tests them
  off the main thread and refreshes the matching handles, each once
  (SimPlaylist re-lays out, and v2 regroups, on every refresh). Every row
  whose value a host may still hold differs is refreshed, also through
  states that came and went within the second; a few more may be. No call
  when nothing matched. Debug line: `fields: refreshed N of M playlist rows
  in X ms`.
- **Limits:** items in no playlist (a library viewer, the Properties
  dialog) are not refreshed: they show new values only when their host
  formats them again. Refresh lags a change by 0.25 to 1 s plus the time
  to read and test the playlist rows (tens of milliseconds for 80k rows);
  a change that arrives while a refresh runs waits for it to finish, then
  about 1 s, then a test of its own. Field names are fixed for the
  session.
- **Considered:** a `metadb_index` client, whose
  `dispatch_refresh(index, hashes)` also reaches library items, needs a
  registered index hashed from every track's record in the database and
  stored by foobar2000; not worth it for three display fields.

### Context actions (selection mapped to sidecar roots)
A flat `jl_context_action` list (API v1: no submenus, no tooltip);
`action_id` indexes a table captured at menu time.
- **Enable rule:** doc 03 v1.3's legal source statuses, narrowed as below. An
  action is enabled when at least one selected root qualifies, runs on those
  roots only, and shows "(n of m)" on a mixed selection. Roots go by `id`; no
  mutating command is spawned with zero ids or in an all-roots form
  (`--all-resolved`, `--approved`, `--all`).
- No items without a CLI to run, else **Refresh intake status** is always there.
  `resolve` and `identify` are not offered. `scan` has no item: it runs by
  itself (see Automatic income scan).

| Action | Enabled on roots in | Runs |
|---|---|---|
| Propose | `resolved`; not `tier_reject` (see below) | `propose <ids>`; more than 4 roots in chunks (see below) |
| Assign to X (≤ 4 alternates) | one root: `new`, `resolved`, `proposed`, `approved`; non-empty `ranked`; not `tier_reject` | `assign <id> --collection X --by user`, then `propose` (see below) |
| Assign to other collection… | `new`, `resolved`, `proposed`, `approved`; not `tier_reject` | picker, then `assign`, then `propose` (see below) |
| Approve | `proposed`, non-null `target_path` | `approve <ids>` |
| Reject… | `new`, `resolved`, `proposed`, `approved`; if detected | `reject <ids> [--reason]` |
| Execute placement… | `approved`, non-null `target_path` | dry run, sheet, `execute <ids>` |
| Resume placement | `placing`, CLI ≥ 0.2.1, no live run on the root | `execute <ids> --resume` |
| Swap to library paths | `placed` with `placed.verified` | playlist operation |
| Delete local copy… | `placed` with `placed.verified` | sheet (with CLI 0.5.0 after `gc <ids> --dry-run`), `gc <ids>` |
| Review tags… | one root: `resolved`, `proposed`, `approved` | the tag review window |
| Edit library tags… | one root: `placed` with `placed.verified`, or `gc_done` (see below) | the tag review window |
| Find intake record for this folder… | rows of one album folder that no root owns (see below) | `tags --release-dir <dir>`, then the window |

- **Quality too low (CLI 0.5.0):** a root whose `placement_blocker` is
  `tier_reject` qualifies for neither Propose nor an Assign. Neither can
  place it: the CLI targets `music.<tier_eligible>`, and no tier takes the
  album, whatever the collection. "(n of m)" leaves it out; Reject… stays.
- **Assign, then propose:** after a successful assign (either item),
  `propose <ids>` runs in the same lane run for the roots that were
  `resolved` at menu time and that the assign did not fail; new, proposed
  and approved roots are skipped (one Debug line), and an assign that fails
  entirely (exit 2) proposes nothing. The lane is held across both calls and
  released on every path; one reload after the last call. More than 4
  roots to propose go to the chunked propose instead: the assign's run ends
  as when nothing is proposed, and the chain's first reload shows it.
- **Chunked propose (B12):** a propose of more than 4 roots (Propose, the
  propose after an assign, the one after an automatic scan) runs as a chain
  of `propose <ids>` calls of up to 4 roots, each its own lane run. The CLI
  takes 18-114 s per root (identify, MusicBrainz): one call for 49 roots
  ran into the 15-minute cap (2026-11-25), every root got the timeout
  tooltip, and the lane was held the whole time. 4 or fewer roots keep
  their single call. The size is one constant (`kProposeChunkSize`). With
  a CLI that time-limits the beets shim per root (`assign.shim_timeout_s`,
  default 180 s; on `dev/intake-shim`, not in main yet), 4 times 180 s is
  720 s, under the cap, where 5 would reach it exactly; the bound holds
  only while that per-user setting is at most 225 s, and the component
  never reads it. With the CLI in main (no shim time limit) a stalled shim
  can still run a chunk into the cap; the chunking then limits the loss to
  that chunk. The constant follows that limit if it changes. One chain at
  a time; a propose of more than 4 roots asked for while it runs joins it,
  by id, against the roots still pending and those it already proposed or
  failed (the total grows; one Info line, also when none is new). A root
  the chain already failed does not join again: the line names it, to be
  proposed again after the chain ends. A root it skipped does join again
  (back to pending; its status is checked again). A propose of 4 or fewer
  roots does not join: it runs as its own call in a gap between chunks
  (the chain waits for it), a root the chain failed among them is proposed
  again at once, and one still pending in the chain is later skipped as
  `proposed`. Before each chunk a reload runs (also after a wait for the
  lane, and once more when a call held or took the lane while the reload
  ran) and every pending root's status is checked again: a root no longer
  `resolved`, or not in the view, is skipped (one Debug line). A reload
  that does not succeed stops the chain (the view kept is the old one),
  except that one that timed out (`E_CLI_TIMEOUT`) is asked for again after
  15 s and once more after 45 s, one Info line each.
  Each chunk holds the lane until it exits, so the menu's mutating items
  stay disabled while it runs; the lane is free only between chunks,
  during the reload, when a click may take it, and with a CLI before 0.5.0
  an automatic scan too (from 0.5.0 a running chain keeps every automatic
  scan waiting, see there: Lane). The chain then waits for it (retried every
  2 s, one Info line per wait, never a queued call), and also while an
  execute run's swap and delete are still to run. A chunk's root errors
  become tooltips like any propose's (baseline `resolved`); its result line
  is Info, Error only when the whole chunk failed. The chain stops when a
  chunk was killed at the 15-minute cap or ended with `E_NO_CLI`, when a
  chunk could not start, when the reload before a chunk failed, or when the
  provider is inert or the CLI path gone; per-root and other envelope
  errors do not stop it. After its last chunk the chain ends at once,
  without waiting for the lane. Lines: `propose: starting for 49 roots, in
  chunks of 4: <ids>` (or `starting after assign` / `after auto-scan of
  <name>`), `propose: chunk 2 of 13 starting for 4 roots: <ids>`, the
  chunk's result line with `(chunk 2 of 13)`, at the end `propose: done for
  46 of 49 roots in 13 chunks; failed: <ids>` (plus `; skipped: <id>
  (proposed), <id> (not in the view)`); a stop `propose: stopped after
  chunk k of n (<reason>); done for 34 of 40 roots; failed: <ids>; M roots
  not proposed: <ids>` (`stopped before the first chunk (<reason>)` when
  none ran). A quit drops the chain: a chunk running goes on, and the
  roots not started yet stay `resolved`, with one Info line `propose: M
  roots not proposed (quit): <ids>`.
- **Alternates** only from `ranked` minus the target (no sidecar fallback).
  **Assign to other collection…** (first when amber) opens a picker fed by
  `intake collections --json`: a search field over a list visible from
  the start, in sections "Suggested" (the selected roots' `ranked[0]`: one
  when they agree, else up to 3 distinct; omitted when none), "Recent"
  (last 5 chosen, hidden `recent_collections` key) and "All collections".
  Typing filters live into one ranked list (substring, ignoring case,
  diacritics and `[ ]`: "folk" finds `[Folktronica & Ezo techno]`; prefix
  and word-start matches first) and highlights the first match. Arrows or a
  click highlight a row and show its name in the field; the highlighted row
  is the choice, assigned by Return or a double-click; nothing is
  highlighted when the sheet opens. Assign is enabled while a name is
  highlighted or the field holds an exact listed name; Escape cancels.
  Approve over a multi-selection is the batch.
- **Execute**, describe then confirm: `execute <ids> --dry-run --json` (rows
  `{id, root_path, target_path, dry_run, files, artifacts, skipped_shadows}`,
  fields optional; refused roots only in `errors[]`); a sheet on the window
  the menu was opened in (the one under the pointer at the click; else the
  main, key or foobar2000 main window; else app-modal) lists up to 10
  "artist – album → target (n files, k shadows skipped)" and the excluded
  roots; on confirm `execute <ids> --json` runs detached, with its output
  and a run file (pid, start time, ids) in the cache folder. Progress comes
  from FSEvents; at init a live leftover run is adopted and a dead one
  finished. Confirm first leaves out roots that changed while the sheet was
  open (no longer `approved`, another target, or a null `target_path` now:
  "slot pending" on a singles root, "cannot be placed" on any other, the
  tooltip's rule, or with CLI 0.5.0 the tooltip's reason), one Error line
  each.
- **Execute follow-ups** (user request 2026-11-21): the sheet has two
  checkboxes, "Swap playlist rows to the library copies when done" (default
  on) and "Then delete the local copies" (enabled only while the first is
  ticked, shown unticked while disabled). Swap opens as last confirmed (the
  hidden configInt `execute_swap_after`); delete opens unticked every time
  and is never saved (user answer 2026-11-24). The choice goes into the run
  file when the run starts (`swap_after`, `delete_after`), so it applies
  when the run ends, whoever finishes it: this session, a later one that
  adopts the live run, or one that finds it ended at init (both log one
  Info line "run <stem>:
  swap/delete as chosen at its start"). A run file without the fields (an
  older build, a resume) gets no follow-ups. When the run ends: its result
  as above, then the reload that follows. One that timed out
  (`E_CLI_TIMEOUT`) is asked for again after 15 s and once more after 45 s;
  when none succeeds, or one fails in another way, the follow-ups stop: one
  Info line, and "Swap failed: ..." in the status bar, which says to swap
  (and delete) by hand. **Swap:** the run's roots now `placed` with
  `placed.verified`, their rows in every playlist, through the Swap path
  below (no lane). **Delete**, when ticked, after the swap: the lane is
  taken, the Delete census counts the playlist entries still on the income
  paths of those roots (swapped rows now count as library rows), and gc runs
  for the roots that pass the gc guard (re-checked against the reloaded
  records) and whose census is clear. The ticked checkbox is the
  `confirm_gc` confirmation for exactly those roots: no second sheet, and
  nothing modal appears. A root is kept, with one Info line and a tooltip
  (as a per-root error, baseline its status then), when it fails the guard,
  still has entries on its income paths (no library copy, a locked playlist,
  a swap that did not start), or when any entry anywhere could not be
  checked (slow volume: such entries cannot be attributed to a root, so
  every root is kept). A census that cannot run (inert, no data, the lane
  busy) keeps every root. The other roots go ahead. The lane is held only
  from the census to gc's exit and released on every path; one chain runs at
  a time. A quit between the run's end and its follow-ups drops them:
  nothing is deleted, and Swap and Delete local copy… stay in the menu. The
  run file is already gone then, so the next start cannot do them either:
  the quit logs one Info line per such run, waiting for its reload, queued
  or swapping ("execute: swap after run <stem> not finished: foobar2000 quit
  first (use Swap to library paths by hand)", or "swap, then delete … (nothing
  was deleted; use Swap to library paths, then Delete local copy… by
  hand)"). A gc already started gets no line: a quit never stops it.
- **Resume** on `placing` roots runs detached like execute (never killed,
  holds the lane). A root that ends `approved` (resume reverted it) counts as
  a per-root failure.
- **Swap to library paths** (files untouched; no CLI call and not on the
  mutation lane, so it stays enabled while an execute runs): the selected
  rows of the active playlist that map by income path to a qualifying root.
  Each root's sidecar is read afresh. A row is swapped only when its file is
  a `files[]` entry that is not a `quality_shadow` and has a library copy;
  shadow rows and rows the sidecar does not list (a whole-folder root's
  covers, cues, logs) are left alone. Library path = `placed.target_path` +
  `/` + `files[].path` (doc 03 layout), lexically cleaned; the CLI runs on
  this Mac, so it is a Mac path. The copy must exist as a regular
  file: the sidecar's spelling, then the other Unicode form, under each
  mount of the share. It is converted with `filesystem::g_get_canonical_path`
  on a mount whose volume form an item of the playlist already uses, else on
  the mount whose form foobar2000 resolves back to that mount, so no
  duplicate metadb entries; neither: the row is skipped ("no matching
  mount"). Main-thread conversions stop at 200 ms; later rows are skipped.
  **Share links** (B11): when items of the playlist lie under a share link
  of the alias table the menu matched with (noted at the click; the links
  are not read again), the volume form would be a second spelling of the
  file, so the link form is used instead. It takes the first path of the
  copy (the one found, then the same path under each other mount of the
  share where it exists) that lies under a noted link's target, the
  target prefix compared ignoring ASCII case (a path already spelled
  through the link also counts), and writes `file://` + the link
  (lexically clean) + that path's bytes past the target, as stat'ed, with
  no conversion and outside the 200 ms budget. An item of the playlist
  that already spells that path, in either Unicode form, lends its exact
  spelling. When no noted link leads to any path of the copy (e.g. the
  link points at a mirror, or the playlist's items spell the link only in
  another letter case, which one Info line names), the row is skipped
  ("the share link does not lead to the library copy"), never given a
  volume form. In a mixed
  playlist the link form wins; a playlist with no link-form item keeps the
  volume-form rule. A library on the unmounted share has no copy to find,
  so rows under a link to the placeholder are then skipped as missing or
  unreachable. A playlist locked against replacing items
  (`playlist_lock::filter_replace`) is refused whole. One undo backup,
  every occurrence of each handle replaced, one console line with the
  count and the skip reasons.
- **Delete local copy…** → `gc <ids> --json` on the mutation lane, only for
  roots captured as `placed` with `placed.verified` true and a non-empty
  `id`, each once: a permanent component-side guard that stays after
  CR-004.14. No mutating call is spawned with zero ids and there is no
  all-roots form (never `gc --all`, never a bare `gc`); never while inert. A
  library index (library path → root) adds rows already swapped, for Delete
  and Edit library tags… only. With `confirm_gc` on (default) the roots' sidecars are read afresh
  (no answer in 10 s: one Error line, nothing deleted) and the confirmation
  lists the local files: gc's own list with CLI 0.5.0 (see the next item),
  else each sidecar's `files[]` as `root_path/<files[].path>`, shadows
  included, up to 10 then "and N more". It then notes that a whole-folder
  root's other files go too, and names roots whose sidecar could not be
  read (user decision 2026-11-16: from `files[]`, as doc 03 pinned no
  `gc --dry-run` reply before v1.3). It counts the entries in
  every playlist that still play these files; a mac-volume entry whose path
  could not be converted counts as unchecked, never as clear. **Swap, then
  delete** is offered only when such entries exist and every one has a
  library copy, i.e. is a `files[]` entry that is not a shadow (rows of a
  root whose sidecar could not be read count as movable). With shadow or
  unlisted rows it is not offered: the sheet says Delete leaves them as dead
  entries, and plain Delete stays available (user decision 2026-11-16).
  An entry under a share link off the share, or under a link path spelled
  in another letter case (B11), counts as unchecked too, in any playlist
  and whatever it matches now: it could play an income copy once the link
  points at the share again (or through that same link). It is never
  counted as an income entry (the sheet adds it to the unconverted ones:
  "N playlist rows on a slow volume or under a share link could not be
  checked"), so when every income entry lies under such a
  link, Swap, then delete is not offered; Swap itself still treats a
  matching one as an income row and applies its share link rules.
  Swap, then delete swaps in the playlist the menu came from, then in every
  other playlist holding such rows, and runs gc only when afterwards no
  entry anywhere points at an income path and none is unchecked (slow
  volume, or under a share link as above); otherwise one Error line
  and nothing is deleted. On confirm the roots are rechecked against the
  current snapshot (still `placed` and verified). `confirm_gc` 0 skips the
  sheet: gc at once. The Execute follow-up's delete (above) has no sheet
  either: its checkbox confirms.
- **gc's own list in the Delete confirmation** (CLI 0.5.0):
  `gc <ids> --dry-run --json` runs on the lane next to the sidecar reads,
  which the count of playlist entries needs either way. The sheet waits for
  both, at most 10 s; without the sidecars by then there is no sheet, as
  above.
  - **The list:** each root's `paths` as given (absolute, the CLI's
    namespace), up to 10 over all roots, then "and N more". A `shadow` ends
    in "(lower-quality copy)", an `artifact` in "(other file)", a path with
    a `to` in "(moved to …)" (never, as `--relocate-dj` is not passed). The
    note about a whole-folder root's other files goes: they are listed. An
    empty list reads "Intake finds no local files left to delete."
  - **No list:** the records' `files[]` as above, with one line why:
    "Intake's exact list did not come within 10 s; this list comes from the
    album's record.", or "… could not be read: <error>; …". A root in
    `errors[]`, missing from the reply or without usable `paths` gets its
    record's list and a line of its own.
  - **A late reply** replaces the list while the sheet is open, and is
    dropped once it has closed. No other late dry-run result is used. It
    changes the text only: what is deleted is decided by the recheck on
    confirm, the guard above and gc's own verification.
  - **One dry run at a time:** like every mutating call it is not killed
    before the 15-minute cap. A later Delete whose roots it all names waits
    for it, 10 s again; for any other root none is started: "Intake is
    still checking another album; this list comes from the album's record."
  - **Cost:** the dry run verifies the library copy first, so it reads every
    placed file over the network, and the confirmed gc verifies it again. A
    big album often misses the 10 s. Where no sheet appears (`confirm_gc` 0,
    the Execute follow-up) there is no dry run.

- **Reject…** (with `confirm_reject` on) confirms in a sheet listing the
  albums, with a reason pop-up above the free-text field: "Already in
  library", "Lower quality than library copy", "Not wanted", "Other…". A
  preset's text is the reason (`reject --reason`, unchanged contract) and
  shows in the disabled field; "Other…" enables the field (empty: no
  reason). The first sheet of a session starts on "Already in library";
  each later one on the session's last confirmed choice (no setting; user
  answer 2026-11-24). `confirm_reject` 0 skips the sheet: no reason.

- **Tag items** (only with a CLI that lists `tags` and `tag-apply`; see Tag
  review). They differ from the others in four ways. They are listed only
  when a selected root qualifies, and hidden otherwise. They take one album:
  with more than one root selected the item is disabled and ends in " (one
  album at a time)", never "(n of m)". They are not mutating, so a busy lane
  doesn't disable them (Apply checks the lane). They always end in "…".
  - **Edit library tags…** finds its root by the income row or, for a row
    already swapped, by the library row (the library index, as for Delete).
    A `gc_done` root with a `placed` block has no income rows left; the
    index keeps it by its `files[]`. When several roots claim the same
    library files, a `placed` one wins over a `gc_done` one, else the lowest
    id.
  - **Find intake record for this folder…** is for an album placed and later
    moved by hand, or one whose sidecar is gone. It is offered when no
    selected row belongs to a root, all rows lie in one album folder (or in
    its CD, Disc or Disk n subfolders), and that folder is outside every
    income folder (`income --json` and the watched folders). It is not
    offered while intake is inert or knows no root at all.
- While a tag write holds the lane, the mutating items end in " (tag write
  running)", and after 30 min in " (tag write running 30+ min, pid N)".

The picker, Reject… and Delete local copy… sheets pick their window the same
way.

### Tag review
A window that compares an album's tags with MusicBrainz, Discogs and the
spelling list, and lets the user pick values (doc 03 v1.3: `tags`,
`tag-apply`). Before placement the picks are stored in the sidecar and
Execute writes them into the library copies; after placement they are
written into the library files at once. The download files are never
changed. The component only shows and sends: hints, the choice of release
and the rules of what may be written are the CLI's.

- **Window:** one resizable, non-modal window at a time; its size and
  position last until quit. Opening the same album brings it forward.
  Opening another one closes it, unless it has unapplied picks or a call
  running: then it stays, with the line "Another album was asked for: apply
  or close this one first". Closing with unapplied picks asks "Close without
  applying the picked changes?". While a write runs, the picks it writes
  don't count: it asks "Close without applying all picked changes?" only
  about the others. Quitting foobar2000 doesn't ask.
- **Header:** the status and where the values come from ("Read from the
  download files" / "…library files", the CLI's `files_from`); one line per
  source with its release, how many tracks matched and an "Other release"
  pull-down; the reply's issues; a progress line with the elapsed time and
  Stop during a lookup. `recovery_pending` shows "Finish the interrupted
  write" and turns picking off. `write_in_progress` shows "Read again" and
  turns Apply off; the picks stay.
- **Table:** a row per field, grouped Album, one group per track, and IDs
  (collapsed at first). Columns: Field, Current, MusicBrainz, Discogs,
  Spelling list, New value; a source the reply doesn't have gets no column.
  Each value carries the CLI's hint as a word in colour: better (green),
  worse (red), neutral (grey), different (orange), plus "+N" when other
  sources agree. An album field whose files disagree shows "N values", the
  files in its tooltip; its row expands into one line per value with its
  files, which takes no pick. A file the CLI can't write is grey, with the
  reason.
  Albums of more than 30 tracks start collapsed.
- **Picking:** a click picks a value, a click on Current takes the pick
  back, double-click or Return types one (empty: the tag is removed; "; "
  separates artists). A right-click picks a source's whole column, asking
  first when it doesn't cover every track. Pick all better fills the rows
  with no pick yet, as the CLI chooses. A new reply never replaces a pick;
  one whose values changed is marked. Album ID picks are offered as the
  reply gives them; how an ID is written into files that already have one is
  the CLI's rule.
- **Reads:** opening runs `tags <id> --offline`, shown at once, then the
  lookup `tags <id>`. "Other release" runs only the lookup, with `--mb` or
  `--discogs`; every later `tags` call of that window and Pick all better
  name that release too. A release the reply merely shows is never sent
  back: naming one turns off the CLI's search, its guard against weak
  matches and the list of other releases. An offline read replaces the
  lookup that runs. Preview is `tag-apply --choices <file> --dry-run --offline`,
  Pick all better `tag-apply --all-better --files-from <income|library>
  --dry-run --offline`. Two runners: one for lookups, one for offline reads
  and dry runs, so Stop ends only the lookup. Stopped shows at once; a late
  reply is dropped. Close and quit end both. Budgets: see Failure behavior,
  Timeouts.
- **Writes:** Apply sends `tag-apply --choices <file>`, with
  `--remember-artist` when the box is ticked; the other forms are `--clear`,
  `--undo <id>` and `--recover`. `--all-better` is never sent without
  `--dry-run`. The choices file always names `files_from`, the releases
  shown and the current values seen (`expect`). It lies in the cache folder
  (0600) and is deleted after the call. Before a library write the window
  asks "Stop playback and write tags?" when the playing track is one of the
  files to be written; undo and Finish ask likewise. A status that moved
  since the last reply stops the Apply and reads again. While the album is
  being placed, new or rejected, Apply is off; when the status leaves those
  the window reads again by itself.
- **The lane:** a write holds the mutation lane until it exits and is never
  killed (see CLI invocation). A busy lane at Apply: "Another intake command
  is running (<why>): try again when it ends"; nothing is queued. A hung
  write keeps the lane until foobar2000 quits; after 30 min one Info line
  and the menu titles name its pid (user decision). If it still runs at the
  next start, it is adopted and holds the lane again.
- **After a write:** exit 0 shows what was done, the skipped rows with their
  reasons, a changed target folder and replaced spellings, then reads again
  (`tags --offline`, then the lookup) and reloads the status. A lookup that
  runs when a write starts is dropped, as it began with the old tags; a new
  one follows the write. Exit 2 shows a
  line for the code, the CLI's `msg` under Details (never parsed), and reads
  again, except after `E_LOCKED`. `E_BAD_STATUS` is judged by that read: an
  album placed meanwhile shows "This album was placed after the comparison
  was opened. Nothing was stored or written." and "Reopen the comparison".
  The picks stay, marked for checking; Apply, Preview and Pick all better
  are off until Reopen has read the album again. No usable envelope, or one
  whose data is no `tag-apply` reply: "The CLI ended without a reply.
  The album may hold a half-done tag write." Closing the window doesn't stop
  a write; a write error's tooltip then tells.
- **Re-read in foobar2000:** a write keeps the files' modification time, so
  the component makes foobar2000 read the written files again
  (`load_info_async` with `load_info_force`): the applied paths after exit 0,
  every file of the album after an unclear end or a recovery. The files are
  found in every playlist by the match key (both mounts of a share, both
  Unicode forms, share links); a file in no playlist gets its one canonical
  form, and its share-link form where foobar2000 already has its tags. Slow
  path conversions on the main thread are capped, and what was not checked
  is logged.
- **An interrupted session:** the write's run file (`tagwrite-<token>.run`)
  lets the next start adopt a write still running, with the lane and the
  status bar entry, or finish one that ended and re-read its files.
- **Find intake record for this folder…** runs `tags --release-dir <dir>
  --offline`. `E_NOT_FOUND_OFFLINE` offers "Look up by audio", which runs
  it without `--offline` (it hashes the files). `E_NOT_FOUND` says "Intake
  has no record of this folder. Albums placed before intake are not
  covered." A window opened by audio stays with `--release-dir` (without
  `--offline`) until its first write has recorded the folder. The folder is
  sent in the CLI's namespace: a share link as its target, a second mount
  (`-1`) as the first; NFC, absolute, never at or under an income folder.
- **Not in v1:** a menu item that re-resolves a grown download (user
  decision); editing several albums at once; changing the
  download files' own tags.

### Automatic income scan (B12)
`intake scan <income>` runs by itself when new music lands in an income
folder (user go, relayed 2026-11-21: "go with the automatic option"). The
component still changes nothing itself: the scan, and the propose after it,
are CLI commands on the mutation lane.

- **Which folders:** the income folders from `intake income --json`, in the
  spelling FSEvents reports (the loader's watch set entry: a local symlink
  resolved, e.g. `/private/var/...` for `/var/...`; a share path as
  written), only while `version` lists `scan`. Without it nothing is
  counted or scanned, with one Info line per session while `auto_scan` is
  on. Nothing is counted or scanned either while a load leaves the
  provider inert (doc 03 "Inert state": nothing mutating goes to that CLI,
  as for the menu); the next load that is not inert brings the folders
  back. Folders that only the watched-folders preference names are never
  scanned.
- **What counts:** the watcher hands every event of each FSEvents callback
  (before the reload filter, rescans and markers included) to a pure
  matcher on its own queue, string work only, against an immutable snapshot
  of the income folders and gc mutes. An event belongs to the income with
  the longest folder holding it at a `/` boundary, ASCII case ignored (the
  folder itself included). It counts with Created, Renamed or Modified, on
  a file or a folder; removal only, or metadata only, does not.
  MustScanSubDirs, UserDropped and KernelDropped count for the income
  holding the path and every income under it, and for every income when
  the event has no path. Mount, Unmount, HistoryDone and EventIdsWrapped
  never count: a share mounting is no arrival.
- **Ignored,** with everything under them (any path component below the
  income folder, ASCII case ignored): `.intake*.json` (sidecars, doc 05's
  hint file), `.DS_Store`, `._*`, `.dat.nosync*`, `Thumbs.db`,
  `desktop.ini`, `@eaDir`, `.AppleDouble`, `__MACOSX`; names ending in
  `.part`, `.tmp`, `.download`, `.crdownload` or `.incomplete`; scan's own
  archive output `*.unpacked` and `*.unpacked.partial`; gc's staging
  folders `.intake-gc-*`. Without the last two, every scan that unpacks an
  archive and every gc would schedule the next scan.
- **gc mute:** gc renames a root's files into `.intake-gc-<id>/`, and the
  events at the old paths would look like arrivals. Right before any gc is
  dispatched (Delete local copy…, with or without its sheet, and the
  Execute follow-up's delete) its roots' folders, in the FSEvents spelling,
  are muted from the current FSEvents event id; when gc exits or is refused
  the mute gets its end id. Events under those folders with ids in between
  never count, however late the watcher's queue delivers them. The mute
  goes with the first callback that carries an id past its end id, or
  10 min after gc ended. Execute has no mute: it copies into the library
  and leaves the income files alone.
- **When:** 60 s after the latest counted event in that income; later
  events postpone it. A file created and not yet closed (FSEvents reports
  a content change when the writer closes the file) holds its income too,
  for at most 30 min from when it appeared. A clone (`cp -c`, `ditto`, a
  Finder copy within one APFS volume) arrives as Created and Cloned with no
  content change after it; it is complete when it appears and holds
  nothing. One scan at a time, the income pending longest first, and at
  most one pending scan per income; events during an income's scan give it
  exactly one more, 60 s after the latest (5 s after the run when it left
  archives, see Archives left). Only that income: `scan <name> --json`,
  never `--all` (a name starting with `-` is sent as the income's absolute
  path from `income --json`, which the CLI also matches, since it would
  parse the name as a flag).
- **Startup** (once per session): after the session's first successful
  load, with `auto_scan` on then, once the leftover execute-run check is
  done, each income folder on a local disk is due for one scan at once
  (later events postpone it like any other). One on a network volume is
  scanned on events only; a missing one gets no startup scan.
- **Presence check,** before every scan and at startup, on a utility queue
  (never the main thread or the watcher's queue): the mount table
  (`getmntinfo(MNT_NOWAIT)`) first, then the path walked with
  `lstat`/`readlink` only where the table puts it on a local filesystem,
  then one `lstat` for a directory on a local folder. Nothing at or under a
  network mount point is examined, the mount point included: a folder on a
  mounted share counts as present without a look. A missing folder or an
  unmounted share skips the scan (one Debug line) until the next event.
- **Lane:** a due scan waits until the mutation lane is free (nothing
  running, the leftover-run check done, no Execute follow-up waiting for
  its reload or running), checked every 5 s while it is busy; a user
  command that takes the lane first goes first. The lane is free between
  an execute run's end and its follow-up's delete step, which refuses
  while a scan holds the lane, so a scan never starts in that gap. With
  CLI 0.5.0 a running chunked propose, whoever started it, counts as busy
  from its start to its end: a scan that takes the lane between two chunks
  would hold up the rest for 10 minutes or more. So does an action that
  asks first (Delete local copy…, Execute placement…, Reject…, Assign to
  other collection…), from the click to the answer: the lane is free while
  its sheet is open, and a scan started then would refuse the confirmed
  action. A sheet left open holds every automatic scan. So does the setup
  sheet from Create until it has closed and no build runs (Setup: the
  hold), so the first load with the new rules cannot start a scan whose
  propose writes a genre map before Build. The scan holds the
  lane from its start until its exit, and on through the propose after it (a
  chunked one takes the lane per chunk). Meanwhile the menu's mutating items
  read "(scan running)", and a click that finds the lane taken logs "a
  background scan is running".
- **Timeouts:** class mutating. At 10 s one Info line (`E_CLI_TIMEOUT`,
  the scan goes on), with no tooltip and no reload. At the 15-minute cap
  the runner kills it, and that income is not scanned automatically again
  this session (one Info line). A slow network scan can hold the lane
  that long.
- **Propose after it** (PLAN-B12 scope addition 1): after a scan that
  exited 0 or 1, the same lane run proposes, by id, the roots its reply
  lists as newly written (`data[].written`) with `status` `resolved`, in
  the scan's order, each once. Never a `new` root, a row with another
  status or none, a root the scan kept (`kept`: without `--force` the CLI
  rewrites no folder that has a sidecar, except with CLI 0.5.0 a `new` root
  it rebuilds, see Rebuilt roots), a root that is the income folder itself
  (see Income-folder guard), or with CLI 0.5.0 a row whose `tier_eligible`
  is `reject` ("quality too low": it can get no target); those skipped get
  one Debug line. A resolved root that needs review (resolver confidence
  0.50-0.79) is proposed too, by id, unlike the CLI's own
  `propose --all-resolved`: the user's choice (2026-11-25), so its target
  shows early; propose approves nothing and the flag stays.
  The reply (doc 03 v1.3 pins its shape, older CLIs vary) is read
  leniently: a missing or mistyped member adds nothing. The propose's root
  errors become tooltips like any propose's; an `E_NO_TARGET` root stays
  resolved. Its 10 s report is one
  Info line like the scan's, and a cap kill of the propose disables
  nothing. Nothing to propose, no CLI configuration or an inert provider
  (one Info line) ends the run. More than 4 roots go to the chunked propose
  (see Context actions): the scan's run ends with the scan's own result, as
  when nothing is proposed, and the chain's first reload, before its first
  chunk, is the run's one reload.
- **Archives left (CLI 0.5.0):** a scan that has run for 10 minutes starts
  no new unpack and lists the archives it left in `deferred` (doc 03 v1.3
  "Scan budget"). No file event comes for those, so the component scans
  that income again by itself:
  - **When:** 5 s after the run ends, so that a click can take the lane
    first (an action that asks first keeps the scan waiting until it is
    answered, see Lane). The run ends with the propose after the scan: its
    one call, or the last chunk of the chunked propose; nothing is scanned
    between its chunks. New files during the run count only where their own
    60 s end sooner; later ones don't postpone it. A file still being written
    and a busy lane hold it like any scan.
  - **It stops** when a scan leaves no archive or fails; when one leaves
    the same archives as the scan before it, in any order (no progress: one Info
    line, and the income waits for its next new file); when `auto_scan` is
    turned off; when the income goes away or the provider becomes inert; at
    the 15-minute cap, which one long unpack can still reach; and at quit.
    New files during a run without progress get their scan 60 s later, then
    without that line.
- **Rebuilt roots (CLI 0.5.0):** scan rebuilds a `new` whole-folder root
  whose files changed and that has no identification and no proposal, under
  its old id, and lists it in `written` (doc 03 v1.3). A written root that
  the view had when the scan started counts as updated, not as new (not the
  view at its end: the scan's own sidecars reload it meanwhile). It is
  proposed like any written root, if it is resolved now. A `new` root that
  has either is kept and flagged: its tooltip reads "needs review: files
  changed after the first scan", and only `intake resolve --force
  "<album folder>"` in Terminal takes the new files in (it takes the folder,
  not the id, and discards the identification and the proposal).
- **End:** every path releases the lane once; a run in which a process
  ran is followed by one reload. Errors never open a sheet or alert.
- **Log,** all Info, never an Error line: `auto-scan: scanning income
  <name> (startup|new files|archives left)`; `auto-scan: <name> done in
  12.3 s: 2 new roots, 1 kept` (no counts when the reply has none; with CLI
  0.5.0 `2 new roots, 1 updated, 4 kept, 2 deferred; scanning again`, each
  part only when there is something to say), `auto-scan: <name>: 2 archives
  left after a scan that made no progress; scan it by hand`, `… done in 12.3 s
  with errors: …; <errors>`, `auto-scan: <name> failed: <errors>`,
  `auto-scan: <name> cancelled`, `auto-scan: <name> not started (…)`;
  `propose: starting after auto-scan of <name> for 2 roots: <ids>`, then
  the propose's own result line (more than 4 roots: the chunked propose's
  lines, Error only when a whole chunk failed). `<errors>` is up to three `CODE: msg
  (path)`, then `(+N more)`. Debug: an income that became pending, each
  income's startup classification, a missing folder, gc mutes, the roots
  not proposed. Errors from a scan stay per command: `E_NO_CLI`,
  `E_NO_RULES` or `E_CLI_TIMEOUT` from it never make the provider inert.
- **Setting:** `auto_scan` (see Preferences page), applied before the
  first load and at once on a change, with one Info line. Off: pending
  scans are dropped and events ignored; a running scan finishes, with the
  propose after it, and starts no further run. On: nothing starts until
  the next counted event.
- **Quit:** nothing is scheduled or started after `on_quit`. A running
  scan goes on (mutating calls are not killed before the cap); its result
  only releases the lane, and no propose follows.
- **Limits:**
  - FSEvents reports only changes made through this Mac. Files written into
    a network income folder by another machine (the NAS itself, another
    computer) start no scan: run `intake scan` by hand. FSEvents on SMB is
    untested.
  - Files that arrived in a network income folder while foobar2000 was not
    running wait for the next event there: only local folders get the
    startup scan.
  - The CLI keeps a folder's existing sidecar (doc 03). A scan in a gap
    between two slow downloads (a downloader that fetches the next track
    into memory, so no file is open meanwhile) writes the sidecar for half
    an album, and the later tracks are never scanned. With CLI 0.5.0 a root
    still `new` is rebuilt or flagged at the next scan (see Rebuilt roots);
    one the first scan resolved, or that was proposed since, keeps its half
    file list, and only a CLI change can fix it.
  - A file created and never written or closed (an empty `touch`) holds
    its income for the full 30 min.
  - The CLI locks one album at a time (doc 03 `E_LOCKED`; a root held by
    another intake process answers "Album busy"), `scan` included from CLI
    0.4.0 on. An older CLI's `scan` takes no lock: one run by hand in
    Terminal while the component scans can race.
  - Scans waiting for their turn are not shown in the status bar; only the
    running one is.

### Status bar (B14)
A `jl_status_provider` (`shared/jl_status_api.h`; user request: "a status
bar to see the list of ongoing operations ... bottom right in
simplaylist"). It reports what the component is doing; the host draws it.
SimPlaylist (status line host, c6ab4891) shows the line as a pill at the
bottom right of the panel with the active playlist, and the list in a
popover on click. Nothing shows while idle. Without a host the provider only
keeps its line up to date.

- **The line:** the operation begun last, plus " (+N more)" while N others
  run; when nothing runs, the newest result for 10 s (from its end); else no
  line (`status_line` false). Texts are UTF-8 with "…" (U+2026); one album
  shows its label "Artist – Album" in place of the count:

  | Operation | While it runs | Result |
  |---|---|---|
  | Propose | "Proposing 3 albums…", "Proposing Artist – Album…" | "Proposed 3 albums" |
  | Chunked propose (more than 4 roots: Propose, after an assign or a scan) | "Proposing 49 albums…" until the first chunk ends or roots are skipped, then "Proposing 10/49: Artist – Album" (10 handled, skipped ones included; the chunk running starts with that album) or "Proposing 10/49" between chunks | "Proposed 49 albums", "Propose failed: 3 of 49 albums" (counting the roots proposed or failed; skipped ones are left out), "Propose failed: all 49 albums skipped (not resolved now)", "Propose failed: <stop reason>", "Propose failed: chunk 3 hit the 15-min limit" (chunk 3 killed at the cap; the detail, the stop line, keeps "the chunk was terminated at the 15-minute cap") |
  | Assign to X, Assign to other collection… | "Assigning 3 albums…", then "Proposing 2 albums…" for the propose after it | "Assigned 3 albums", "Assigned and proposed 2 albums" |
  | Approve, Reject… | "Approving 3 albums…", "Rejecting 3 albums…" | "Approved 3 albums", "Rejected 3 albums" |
  | Execute placement… dry run | "Checking placement of 3 albums…" | "Checked placement of 3 albums" |
  | Execute (own or adopted at start) | "Placing 40 albums…", then "Placing 12/40: Artist – Album" (12 placed, that album placing now) or "Placing 12/40" | "Placed 40 albums" |
  | Resume placement | "Resuming placement of 5 albums…", then "Resuming placement 2/5" | "Resumed placement of 5 albums" |
  | Delete local copy… (`gc`, the Execute follow-up's too) | "Deleting local copies of 3 albums…" | "Deleted local copies of 3 albums" |
  | Delete local copy…'s sidecar reads (`confirm_gc` on) | "Counting playlist rows for 3 albums…" | "Counted playlist rows for 3 albums" |
  | The same with gc's own list on its way (CLI 0.5.0) | "Checking what Delete removes for 3 albums…" | "Checked what Delete removes for 3 albums" |
  | Swap to library paths (the Execute follow-up's too) | "Swapping 12 playlist rows…" | "Swapped 12 playlist rows" |
  | Tag review: Apply before placement | "Storing tag picks for Artist – Album…" | "Stored 12 tag picks for Artist – Album" |
  | Apply after placement | "Writing tags of Artist – Album…" | "Wrote 12 tag changes to Artist – Album" |
  | Undo | "Undoing tag changes on Artist – Album…" | "Undid 12 tag changes on Artist – Album" |
  | Clear stored picks | "Clearing tag picks for Artist – Album…" | "Cleared tag picks for Artist – Album" |
  | Finish the interrupted write | "Finishing the interrupted tag write on Artist – Album…" | "Finished the interrupted tag write on Artist – Album", "Rolled back …", "Nothing to finish on …" |
  | Automatic scan (B12) | "Scanning income local…" (the income's name, never a count), then "Proposing 2 albums…" for the propose after it (always the count) | "Scanned local", "Scanned local: 3 new albums" (the roots the scan wrote, `new` ones included), "Scanned local, proposed 2 albums"; with CLI 0.5.0 also what it rebuilt and left, "Scanned local: 1 new album, 1 updated, 2 archives left", "Scanned local: 1 album updated" (nothing new), "Scanned local, proposed 2 albums, 1 updated, 2 archives left" |

  A failure shows "Propose failed: <reason>" (Assign, Approve, Reject
  alike), "Placement check failed: …", "Execute failed: …", "Resume failed:
  …", "Delete failed: …", "Row count failed: …", "Delete check failed: …",
  "Swap failed: …", "Scan failed: …", "Tag store failed: …", "Tag write
  failed: …", "Tag undo failed: …", "Clear failed: …" or "Recovery failed:
  …". The reason is the first root's error without its "<command>: " prefix
  when no root succeeded, "<k> of <n> albums" when some did. A call killed
  at the 15-minute cap (propose of up to 4 roots, assign, approve, reject, gc; also after an assign or a scan) reads
  "<X> failed: hit the 15-min limit" ("Assign failed: hit the 15-min
  limit", gc "Delete failed: …"), short for the narrow pill and decided by
  the call's outcome (Timeout), never its text; its tooltips, console line
  and detail keep the full `E_CLI_TIMEOUT` text. An assign that failed
  for some roots ends its entry as "Assign failed: <k> of <n> albums" even
  when the propose after it succeeded; the Delete flow's sidecar reads end
  as "Row count failed: …" when a file list could not be read, and with gc's
  own list asked for as "Delete check failed: …" when an album's files came
  neither from gc nor from its record. A scan names
  no roots: its reason is its first error as "CODE: msg", "hit the 15-min
  limit" (killed at the cap: "Scan failed: hit the 15-min limit", short for
  the narrow pill; its console line and detail keep the full error),
  "cancelled" or "not started"; one that left the same archives as the scan
  before it, without errors, reads "Scan failed: 2 archives left, no
  progress". A scan that exited 1 ends
  its entry as "Scan failed: …" even when the propose after it succeeded
  (that propose's failure, if any, goes into the detail); a propose after a
  clean scan that fails shows "Propose failed: …". A result
  carries state succeeded with the check icon, or failed with the cross
  icon, and no progress. Labels are cut at 60 bytes and reasons at 120,
  never inside a character or a composed character sequence (a letter
  keeps every combining mark after it, kana its voicing mark, decomposed
  Hangul its jamo, as in NFD names from an SMB share), with "…".
  A tag write counts the changes applied, with " (N skipped)" after it when
  the CLI left some out; its reason on a failure is the code's short phrase,
  "nothing to change" or "the CLI ended without a reply".
  Loads, Refresh, Reload now, Test CLI, the picker's `collections` and the
  tag review's lookups and dry runs are not shown.
- **The list** (`status_items`, read only while the popover is open):
  running entries first, begun last first, then the results still inside
  their 10 s, newest first. Title: the line's text (an n/m entry: "Placing
  12/40"). Detail: the album placing now, else "<first album> and N more",
  empty for one album and for the automatic scan and the propose after it
  (their label is an income); a failure's detail is its console line. Ids are
  stable while the entry exists; started and ended are Unix epoch
  milliseconds (ended 0 while running).
- **Lifetimes:** an entry begins when its operation has what it needs (the
  mutation lane, the run, the swap) and ends on every path that lets it go:
  result, refusal, timeout. A dry run that outlives its 10 s report keeps
  showing "Checking placement…" until its late answer, though the lane is
  free again (user decision Q2); a refusal or quit ends it. The runner
  never kills a dry run, so an answer may never come (a hung share): the
  entry ends at the latest at the mutating calls' 15-minute cap, as
  "Placement check failed: no answer within 15 min", and an answer after
  that is ignored. The Delete flow's entry ends when its sheet opens, or
  after 10 s when the sidecars are not read by then ("Row count failed: no
  answer within 10 s", with gc's own list asked for "Delete check failed:
  …"); a dry run that runs on after that has no entry. The automatic scan's
  entry begins when the scan holds the lane and ends when the lane is released
  after it and the propose after it; the 10 s reports do not end it. A scan
  for archives left is an entry of its own, begun when it holds the lane.
  The chunked propose has one entry for the whole chain: it begins with the
  chain, its total grows when roots join, each chunk's end moves its n/m,
  and it ends with the chain's end (all chunks together: a partial failure
  shows the cross) or stop (failed, with the stop's reason). The automatic
  scan's entry ends before it, with the scan's own result. A tag write's
  entry begins when the write has the lane, or when a later start adopts it,
  and ends with the write's result. After 30 min it ends as "Tag write
  failed: no answer within 30 min", though the write goes on and holds the
  lane.
- **Execute progress:** not from the CLI's output (written only at exit)
  but from the statuses each published load shows: done = the run's roots
  now `placed`, the album = the root that turned `placing` since the last
  load; a root reverted to `approved` or still `placing` does not count as
  done. Resume writes no `placing`, so it shows no album. A load runs when
  FSEvents reports the CLI's sidecar rewrites (1 s debounce, at most 3 s
  after the first event; see Refresh and invalidation), so the count moves
  in steps. **SMB caveat:** FSEvents on SMB shares is untested; without its
  events the count stays 0/n until a reload (Refresh), or until the run's
  result replaces it.
- **Threading and cost:** `status_line` answers from a `jl_status_line`
  kept on the main thread, taken from the model after every change: no I/O,
  no lock, no CLI. `status_items` maps the model's few entries. The
  callbacks fire on the main thread once per model change (begin, progress,
  rename, end, expiry, quit), from a copy of the list outside its lock,
  skipping one unregistered since that round began; several callbacks at
  once, each once; unregistering an unknown one does nothing. Coalescing is
  the host's (SimPlaylist reads about 4 times a second at most). The host
  has no timer, so the provider fires when a result's 10 s run out or a
  dry run reaches its 15 minutes: one `dispatch_after` on the main queue at
  the earliest of them, re-armed on every change, none while no result is
  shown and no dry run is pending. It runs on the wall clock
  (`dispatch_walltime`), the clock of the times it compares, so a Mac that
  slept past an expiry clears the line on waking; a wall clock set back
  delays it by as much. With no host registered a change costs the line's
  update and one uncontended lock.
- **Quit:** `on_quit` empties the model and fires once, so the pill goes;
  afterwards no hook adds an entry, no timer acts, nothing fires, and the
  provider answers false and an empty list. Its state is never destroyed: a
  host may still unregister after `on_quit`.
- **Testing on the mock** (`Tests/mock-cli/README.md`): `execute.mode`
  `per-root [SECONDS] [ID...]` walks a real execute root by root (`placing`,
  a pause of 4 s, then `placed`; a listed id fails with `E_VERIFY` and goes
  back to `approved`), so the n/m and a failed result can be watched;
  `slow-dry-run [SECONDS]` answers the dry run after 15 s, past the 10 s
  report. The `perf-200` scenario has 25 `approved` roots for both. FSEvents
  sees the mock's sidecar writes when its state folder is on a local disk.

### CLI invocation
- **Which CLI** (`src/Core/IntakeCliChoice.h`), one rule for every call:
  the CLI path preference (`cli_path`) when it is set; else, with
  `use_bundled_cli` on (a configInt, default 0), the one in the component's
  own bundle, `Contents/Helpers/intake`; else none: nothing is spawned,
  nothing renders, and the reason shows as the state ("Not set up: …"). The
  bundled CLI is arm64 only, needs no bun or checkout, and finds its Python
  scripts in the bundle (`docs/intake-bundled-cli.md`); no environment
  variable is passed for it. When it is chosen and has lost its execute bit,
  the component sets that bit and logs one line. Started on an Intel Mac
  (`EBADARCH`), or stopped while quarantined, its `E_NO_CLI` says so;
  quarantine is never removed.
- **Executable:** that CLI (a CLI path ending in `.ts` runs as
  `<bun> <path>`); argv array, no shell; inherited environment plus bun and
  system bin directories on `PATH` and `INTAKE_RULES_DIR` from preferences.
  No API tokens are passed in v1. Own process group, only fds 0–2 inherited.
  Read-only calls (the tag review's reads and dry runs included) use pipes
  and are told to end on quit: SIGTERM goes to the group, and foobar2000
  doesn't wait for the SIGKILL. Mutating calls, execute and tag writes
  write output to files in `~/Library/Caches/foo_jl_intake/` and run on.
- **Mutation lane:** single-flight for every mutating call, dry runs
  included. A real mutating call holds the lane until it exits (or the
  15-minute cap). A dry run holds it until it exits or until its 10 s
  report, whichever comes first: a dry run writes nothing, so after the
  report the lane is released, the late result is discarded (the
  confirmation says the check did not finish in 10 s; an execute dry run
  raises no `E_CLI_TIMEOUT`, per doc 03) and the process runs on, unkilled.
  One late result is used: the Delete confirmation's `gc --dry-run` (CLI
  0.5.0) still fills its list in while the sheet is open.
  `tags` and `tag-apply --dry-run` are read-only and don't take the lane; a
  real `tag-apply` holds it as its own holder until it exits, with no cap.
  The automatic scan (B12) holds it as its own holder from the scan's
  start until its exit and the propose after it. The chunked propose takes
  it per chunk and releases it after each one; a busy lane, or an execute
  run's swap and delete still to run, is retried every 2 s. With CLI 0.5.0
  its gaps, and an open confirmation, are closed to the automatic scan (see
  Automatic income scan, Lane). Mutating actions are
  disabled while busy ("(execute running)" while an execute holds it,
  "(scan running)" while the automatic scan does, "(tag write running)"
  while a tag write does; a click that finds it taken by the scan logs "a
  background scan is running"). A due scan
  waits until the lane is free. The lane covers only this component's
  calls: Terminal runs are not in it. The CLI's own per-album lock (doc 03
  v1.3, CLI 0.4.0) makes a writing call on an album another intake process
  holds answer `E_LOCKED` for that root after 5 s ("Album busy", a per-root
  tooltip); reads and dry runs take no lock.
- **Setup calls** (CLI 0.6.0; Setup): `init --rules-dir <dir> --spec
  <file> [--dry-run] --json`, `bootstrap --tree <t1> [--tree <t2>] --out
  <dir> --json` and `doctor --json`. `init` and `doctor` need their word in
  `commands`, `bootstrap` also the `features` word `bootstrap-safe`; no
  semver fallback, so an older CLI's `bootstrap` never runs. Every value is
  a lexically clean absolute path (never "/", never starting with "-");
  `init`'s spec file must be named `setupspec-<pid>-<serial>.json` and lie
  in the directory given with it; `bootstrap` takes 1 or 2 trees, neither
  equal to nor inside the other, each one of the request's library roots.
  No other command takes these options ("<name> takes no setup options").
  `--force` is never sent. `init` (dry run included) is class mutating
  with file output; `bootstrap` has its own class: pipes, killed at its
  budget (15 minutes) and at quit; `doctor` is read-only. All of them run
  on the setup flow's own runner, so a reconfigure's read-lane cancel never
  reaches them. A real `init` holds the mutation lane as a mutating call,
  `bootstrap` as its own holder: meanwhile the menu's mutating items read
  "(building collection maps)" and a click logs "collection maps are being
  built". Dry runs take no lane.
- **Spec file:** `init` reads the setup answers from
  `setupspec-<pid>-<serial>.json` in the cache folder (folder 0700, file
  0600, `O_EXCL`, written on the flow's queue just before the spawn),
  deleted when the call ends or is refused. At startup, next to the tag
  flow's sweep, files of processes no longer alive (`kill(pid, 0)` gives
  `ESRCH`) are deleted; another running foobar2000 keeps its own.
- **Tag calls** address one release: its id, or `--release-dir <abs>` from
  Find intake record. `tag-apply` without `--dry-run` runs only as
  `--choices`, `--clear`, `--undo` or `--recover`; anything else is refused
  before a spawn. No `--refresh` is sent.
- **Envelope:** one object with a boolean `ok`, an `errors` array and `data`,
  matching the exit code (0 ok; 1 partial: apply `data`, report `errors`; 2
  error: `data` null). A root succeeded when its `id` is in `data`. Anything
  else is `E_NO_CLI`.

### Preferences page
Use the bundled CLI (`use_bundled_cli`, off by default), CLI path (empty by
default; set, it wins over the bundled CLI; a `.ts` path runs through bun),
bun path (auto-detected), rules folder, watched income folders (added to those from
`intake income`), share links (`share_links`, B11: one absolute symlink
path per line, see State acquisition; under the field a hint, then one flag
per line, up to 6 then "… and N more": `→ <target> (share <name>)` or
`→ <target> (not on a share)`, or
why the line is not used, such as "not a symlink", "missing" or "on a
network volume: ignored"; read off the main thread with the loader's rules
when the page loads or appears and after each edit), log level,
row colours: six configInts `tint_new` (new, resolved), `tint_review`
(amber), `tint_proposed`, `tint_approved` (approved, placing), `tint_placed`
(placed and verified) and `tint_rejected`, each a packed sRGB `0xRRGGBBAA`
(a colour well with opacity, a "No tint" checkbox, Reset colours); 0 = no
tint, absent = the default palette, a value outside 0..0xFFFFFFFF = the
default and one Debug line, confirmations: "Ask before Delete local copy"
(`confirm_gc`) and "Ask before Reject" (`confirm_reject`), configInts, on
unless 0, default on. Off runs the command at once with no sheet (Reject
then without a reason) and drops the item's ellipsis from the next menu.
Execute placement always asks (dry run, then its sheet). A Status card
(state, CLI version with "(bundled)" or "(your CLI)", root count, last
error) with Test CLI and Reload now,
and the income folders in use (a table, a note under it), headed by the
checkbox "Scan income folders automatically" (`auto_scan`, B12, a
configInt, on unless 0, default on;
the hint under it: "Runs intake scan on an income folder 60 s after new
files stop arriving there. Folders on this Mac are also scanned once at
startup."), applied at once (see Automatic income scan: Setting).
configStore (`foo_jl_intake.`), cached; never read on the decorate path.

Layout: the suite's card design (as SimPlaylist's and Waveform Seekbar's
pages); the pattern and its gotchas are in
`knowledge_base/08_SETTINGS_AND_UI_PATTERNS.md` (Card design).
- **Title row:** "Intake" (15 pt) at (20, 20), the (?) info button at the
  page's top right at every width, the intro line under the title.
- **Cards,** 302 pt wide (274 pt of content), each setting's name above its
  field (Browse… right-aligned on the name's row), hints and check results
  under it: 1 Command-line tool (the bundled CLI's checkbox with its
  version, and a warning beside a CLI path whose CLI is older, Requirements; behind the disclosure "Use another CLI
  (advanced)" the CLI path and bun, open at first when one of them is
  set), 2 Rules (rules folder, the setup section),
  3 Status (the four values, Test CLI with its spinner, Reload now, the
  result line), 4 Watched folders, 5 Share links, 6 Row colours,
  7 Behaviour (sections Confirmations, Logging), 8 Income folders (the
  checkbox and its hint, the table, the note). Cards 1 and 2 are each
  built by one method, so a setup sheet or a rules wizard replaces one
  card.
- **Columns:** 1 to 3; pageWidth(n) = 40 + 302n + 16(n − 1): 342, 660,
  978. From the scroll view's width less a legacy vertical scroller: one
  more column once it reaches pageWidth(n + 1) + 16, one fewer once it is
  under pageWidth(n); below 342 one column, and the pane scrolls sideways.
  1 column: cards 1-7; 2: 1, 2, 3, 6 | 4, 5, 7; 3: 1, 2, 3 | 4, 5 | 6, 7.
  Card 8 under the tallest column, 620 pt wide at 2 and 3 columns and 302
  at 1 (its table then scrolls sideways).
- **Changes in place:** a column switch moves whole cards, so a field being
  edited keeps its text; a text that changes height (path checks, folder
  problems, share-link flags, status values,
  the result line, hidden while empty, the income note), and the disclosure
  opened or closed, re-measures its
  card and moves the cards under it. Closing the disclosure ends and saves
  an edit in it. Tab order by card, 1 to 8, built once
  (the info button first, the income table last) and kept in the
  Preferences window's key view loop while the page is shown (the window
  would otherwise replace it with a geometric order). The window's own
  recalculation is given back, and the loop recalculated, when the page
  leaves the window or is hidden (foobar2000 may do either when another
  page is chosen, and may add that page first), and the order is
  joined again when the page is shown after a hide (unhidden, or moved out
  of a hidden view); each step writes a
  debug line ("prefs: page ...").
- **Code:** `src/UI/IntakePrefsPage.h` (page, scroll view),
  `src/UI/IntakePrefsCards.h` (cards, wrapping label),
  `src/Core/IntakePrefsLayout.h` (column rule and card frames).

### Setup (first run)
With CLI 0.6.0 the preferences page sets Intake up: a sheet writes new
rules with `init`, points `rules_dir` at them, turns on the bundled CLI when
no CLI path is set, and can build the collection maps with `bootstrap`.
Built in `src/Core/IntakeSetupState`, `IntakeSetupSpec`, `IntakeSetupModel`,
`IntakeDoctor`, `IntakeSetupController` and
`src/Integration/IntakeSetupFlow`; the window (`src/UI/IntakeSetupSheet`)
and the cards' sections (`src/UI/IntakePrefsSetup`) render what these give.
- **Cards:** card 1's Requirements sits under the bundled CLI's checkbox
  (heading "Requirements" with Check Again at its right, hidden while
  `doctor` is not run; the line; one line per missing program; a 12 pt
  gap). Card 2's section sits under the rules folder's hint after a row
  gap: the state's text (13 pt, wrapping, a path in it selectable) with
  its button at the right of the text's first line, then the hint. The
  text wraps beside the button, as the heading row would cut a long path.
  The page reads its fields again when the flow posts the settings
  notification with its object (at once while shown, else when shown
  again) and ignores its own posts.
- **Sheet window:** 560 × 440, titled per page ("Set Up Intake" or "Build
  Collection Maps" on Checking and its failure, then "Requirements",
  "Income folders", "Library", "Journal", "Rules folder", "Collection
  maps", "Done") with "Step n of m" at the right. The footer follows the
  footer table: the left button takes Escape, the right one Return; a page
  with only Close or Done closes on Escape; while a real init runs no
  button shows and Escape does nothing. A field's problem line shows once
  the field holds text; an empty required field only keeps Continue
  disabled ("Add at least one income folder." in the secondary colour).
  Inputs are filled when a page is built; later renders leave them alone.
  Tab: the page's controls, then Cancel, Back, the default button; the
  first field has the focus. Every control's accessibility label starts
  with "Intake setup"; a finding's symbol reads Found, Missing, Problem or
  Info. The income table's columns: Name, Folder (middle truncation, the
  path as tooltip), Type. The Rules page holds the summary, the dry-run
  line with Check Again and the error lines in one scroll box, the Create
  sentence under it. The Maps page shows the Done text first in Full mode,
  the intro, a scroll box with the layout lines and the build's line, and
  kMapsLaterText under the buttons.
- **Rules card states** (`rulesCardState`, first match): hidden while
  stopped; the flow's busy line ("Writing the rules to <folder>…",
  "Building collection maps…"); with no CLI chosen: the bundled CLI is
  missing, "Rules found in <rules_dir>" (its income.yaml exists: turn on
  the bundled CLI), else "Intake is not set up." with Set Up…; a CLI that
  cannot run; `rulesError` `E_NO_RULES` without the members or without
  `init` listed (no Set Up…); no rules folder configured, folder not
  found, empty (Set Up…); income.yaml without income folders, structure or
  styles without income.yaml (Show in Finder; Set Up never overwrites);
  maps only (Set Up…); Ready or Stale with neither map, `bootstrap-safe`
  listed (Build Maps…); "Checking the rules…" while loading; else hidden.
  Set Up's default folder: the saved `rules_dir`, else the `E_NO_RULES`
  `path` (folder not found, empty, maps only), else
  `~/.config/intake/rules`.
- **CLI used:** the service's configuration (environment snapshot, PATH,
  bun, `INTAKE_RULES_DIR`) with the CLI path when set, else the bundled
  CLI even while "Use the bundled CLI" is off ("The bundled CLI is missing
  from this copy of Intake: reinstall it." when it is not there).
- **Pages:** Full: Checking (`version`, the gate, `doctor` when listed) →
  Requirements (when `doctor` is listed) → Income → Library → Journal →
  Rules → Maps (when `bootstrap-safe` is listed and the dry run found no
  map) or Done. Maps only (Build Maps…): Checking (`version`) → Library →
  Maps, building into the saved `rules_dir`, Library and Hi-res prefilled
  from this session's last spec. A failed check (no usable CLI, `version`
  failed, the gate, `init` or `bootstrap-safe` not listed) ends on one
  page with Close.
- **Input checks:** lexical ones on every edit (names: present, at most 64
  code points, no "/", control character or leading "-", unique after NFC;
  paths clean and absolute; the rules folder not an income or library
  folder nor inside one); a disk check at Continue on a utility queue (the
  mount table, then one stat per path; an unmounted `/Volumes/<name>` is not
  stat'ed; no timeout, its result applies only while the page and its
  inputs are unchanged). The journal follows the library until edited:
  `music.meta/intake-journal.ndjson` in the library's parent, or in the
  library itself when that parent is `/` or a volumes folder. Paths go to the spec as typed, never NFC'd.
- **Dry run:** on entering Rules, 0.5 s after the rules folder stops
  changing, and on Check Again; one at a time, only the newest request
  waits; a reply for another spec or folder is dropped. Create is enabled
  only by an Ok dry run for the current spec and folder.
- **Create:** snapshot `rules_dir`, `cli_path` and `use_bundled_cli`; take
  the lane as a mutating call ("Intake is busy (<holder>). Try again when
  it ends."); spec file; `init`. On Ok with the sheet open: the auto-scan
  hold first when Maps follows, then one Info line when `rules_dir`
  changes ("setup: Rules folder changed from <old> to <new>"), `rules_dir`
  set, `use_bundled_cli` set to 1 when `cli_path` is empty, the settings
  notification (object: the flow's, so the page reads its fields again;
  the service reconfigures and reloads), "setup: rules written to <folder>
  (3 files)", then Maps or Done. The sheet cannot close until a real init
  ends or reports at 10 s. An Ok after the sheet closed applies the same
  settings steps only when the three settings still hold their snapshot
  values; otherwise "setup: rules written to <folder>; settings left as
  they are". A failed init writes no rules file; Create waits for the next
  Ok dry run.
- **Build:** only when nothing keeps it waiting ("Build waits: <reason>":
  the leftover-run check, the lane's holder, Execute follow-ups, a chunked
  propose, an open question; rechecked every second), then the lane as
  its own holder and `bootstrap --tree <library> [--tree <hires>] --out
  <rules folder>`. The status bar shows "Building collection maps…", then
  "Built collection maps: <n> collections" or the failure. Closing the
  sheet does not stop it. While it runs, a settings change that turns
  Intake off (no CLI path, bundled CLI off) or changes `rules_dir` away
  from `--out` SIGTERMs it ("Stopped: Intake was turned off." / "Stopped:
  the rules folder changed."); other changes do not. A stopped or capped
  build says which maps exist (lstat of `--out`). Ok, `E_EXISTS` and every
  stop reload; one Info or Error console line.
- **Auto-scan hold:** set by Create before any setting changes when Maps
  follows; released when the sheet has closed and no build runs, and at
  quit. The automatic scan waits for it; a propose chain does not.
- **Quit:** the sheet ends without a result; `version`, `doctor` and
  `bootstrap` get SIGTERM (a build in its write phase finishes both maps);
  a real `init` runs on, and its settings steps do not run; the hold is
  released.
  A quit while the sheet is attached is cancelled (the quit Apple event
  answers "User canceled"; foobar2000 has no quit handler of its own), so
  a quit comes after Close or Cancel: a build goes on behind a closed
  sheet, and the quit stops it as above.
- **Requirements** (`doctor`): run on Checking in Full mode and on Check
  Again in the sheet; on the Command-line tool card while a CLI is in use
  and lists `doctor`, through the Test CLI runner (killed at quit). One
  finding per key: Python (not found, macOS's placeholder, did not run, did
  not answer), beets, mutagen, the CLI's own scripts ("Part of the CLI is
  missing: … Reinstall Intake."), flac, metaflac, 7-Zip, unar, other tools,
  the Discogs token (missing, or readable by other users); Found, Missing,
  Problem or Info. The card lists only what is missing; a failed or timed
  out `doctor` reads "The requirements could not be checked: <error>." in
  the sheet and "Could not be checked: <error>." on the card, and stops
  nothing.

### Failure behavior
- **Codes:** CLI codes in `errors[]` are an open set, shown from `msg`/`path`
  as per-command errors (`E_BAD_ARGS`, `E_INTERNAL` included); handled
  specifically: `E_NO_RULES` and `E_BAD_RULES` (see inert), `E_NO_JOURNAL`,
  `E_BAD_STATUS`.
  Host-synthesised: `E_NO_CLI` (binary missing or not executable, spawn
  failure, no valid envelope) and `E_CLI_TIMEOUT`. A known code gets a
  short phrase before its `msg` ("Not allowed in the current state: …" for
  `E_BAD_STATUS`). The tag codes' phrases: `E_TAG_WRITER` "Tag helper
  failed", `E_TAG_CONFLICT` "Tags changed meanwhile", `E_UNDO_CONFLICT`
  "Tags changed since that write", `E_NO_CHANGES` "Nothing to change",
  `E_NOT_FOUND_OFFLINE` "Not found offline"; `E_BAD_RULES` "Rules file
  unusable"; `E_IO` (CLI 0.6.0) "File error". The tag review window shows its own lines instead (see there),
  and `E_NO_CHANGES` sets no tooltip. `E_LOCKED` (doc 03 v1.3): another
  intake process held that root's lock past a 5 s wait
  (Execute holds it for the whole copy); `path` is the root or release dir,
  `msg` names the holder's command, pid and host.
  It reads "Album busy: <msg>" (`propose: Album busy: root is busy:
  locked by "execute" (pid N on <host>); try again later`) and is per
  root like `E_BAD_STATUS`: that root's tooltip, the call's other roots
  unaffected, never inert.
- **Inert** only on a failed version gate, or while no `status` load has
  succeeded and `version` or `status` fails with `E_NO_CLI`, `E_NO_RULES`,
  `E_BAD_RULES` or `E_CLI_TIMEOUT` (doc 03 "Inert state"); the same code from
  `tags` (a broken spelling list) shows in the window only. Rows under
  last-known roots or
  watched folders get a tooltip naming the error, else a console line and the
  preferences page's Status card explain. Retried on Refresh, Reload now, a
  change of the CLI that runs, bun path or rules folder, an FSEvents batch or a mount
  (other preference changes load nothing, see Reload).
- **Everything else is per command:** console line + per-root tooltip; never
  modal, never inert. A per-root tooltip stays until the root's status
  changes or a command succeeds for the root (a tag write too). One from
  `E_CLI_TIMEOUT` (a mutating call's 10 s report, or a call terminated at
  the 15-minute cap) says nothing about the root, so Refresh also clears it
  (the menu item; the page's Reload now does not), with one Info line
  `refresh: cleared N timeout tooltips`. A failed refresh keeps the last
  data. The automatic
  scan names no roots, so its errors are an Info line and its status bar
  result only (the propose after it sets tooltips as usual).
- **Timeouts** (doc 03 v1.3), classified by command whatever its flags,
  except that `tag-apply --dry-run` is read-only:

  | Class | Report | Kill |
  |---|---|---|
  | read-only: `version`, `status`, `collections`, `income` | 10 s: `E_CLI_TIMEOUT` | at the report |
  | tag reads: `tags`, `tag-apply --dry-run` | an offline `tags` by an id `status` lists: a line in the window at 60 s; the others none before the kill | at 5 min, with a line in the window |
  | mutating: `propose`, `assign`, `approve`, `reject`, `gc`, `scan` (B12), dry runs included | 10 s: `E_CLI_TIMEOUT`, keeps running, reload on exit | not before the 15-minute cap; terminated at it |
  | tag writes: `tag-apply` without `--dry-run` | 10 s: one Info line, no tooltip; 30 min: one Info line with the pid | never; survives quitting foobar2000 |
  | `execute`, dry run and `--resume` included | none (doc 03 exception) | never; detached, survives quitting foobar2000 |
  | setup: `init`, dry run included | 10 s: a line in the sheet (a real init: Close becomes possible) | not before the 15-minute cap; never at quit |
  | setup: `doctor` | none | at 10 s, and at quit |
  | setup: `bootstrap` | none | at 15 minutes, at quit, and when Intake is turned off or the rules folder changes |

  Every kill (a budget, the cap, Stop, Close, quit) is SIGTERM to the process
  group, then SIGKILL 10 s later (doc 03 v1.3 "Killing a command"; the CLI
  uses that time to end its helpers). A process still alive 2 s after the
  SIGKILL is reported as abandoned.

  A dry run that outlives its 10 s report releases the mutation lane (see
  CLI invocation); the report of the Delete confirmation's `gc --dry-run`
  is one Info line, with no tooltip, and its exit brings no reload. The
  automatic scan's report, and that of the propose
  after it, is one Info line with no tooltip and no reload (the run
  reloads once, at its end); a scan terminated at the cap is not run
  automatically again for its income this session (see Automatic income
  scan). A chunk's report (chunked propose) is one Info line, `propose:
  chunk k of n still running (E_CLI_TIMEOUT: no reply after 10 s; the
  chunk continues)`, with no tooltip and no reload;
  the lane stays held until the chunk exits. A chunk terminated at the cap
  sets the timeout tooltip on its own roots only (Refresh clears it) and
  stops the chain.
- An inert provider still triggers SimPlaylist's 16 pt gutter (provider
  presence enables it, see Part A); accepted.

### Build/layout
New `extensions/foo_jl_intake_mac/` following suite conventions
(generate_xcode_project.rb, Scripts/build.sh, knowledge_base patterns).
macOS 13, as the bundled CLI needs; the component is universal, that CLI
arm64. `Scripts/build.sh` compiles the CLI from `tools/intake` with bun
(`Scripts/build_cli.sh`; not again while its inputs are unchanged); without
bun the build fails. In the bundle: `Contents/Helpers/intake`, and in
`Contents/Resources/intake/` the Python scripts (`shim/`), `cli-version` and
`THIRD-PARTY-NOTICES` (`docs/intake-bundled-cli.md`). No
layout element of its own in v1: it exists through SimPlaylist decorations
and the context menu. (v2 idea, out of scope: a dedicated intake queue panel.)

## Acceptance (P4 gate)
- SimPlaylist with no provider: rendering benchmarks unchanged.
- With the intake provider on a 5,000-row playlist holding intake rows (the
  synthetic corpus of
  `extensions/foo_jl_intake_mac/Tests/e2e/make_perf_corpus.sh`: 200 roots,
  175 rows, the rest filler): smooth scroll (no frame drops from the
  decoration path) and a host cache hit ≥99% in steady state. Measured
  provider-side with the hidden `decor_stats` option against SimPlaylist v2
  as it is (no SimPlaylist change, no Debug build): two full passes over the
  playlist with no invalidation between them (the `invalidations` figure
  unchanged); on pass 2 `since invalidation` grows by at most 1% of the
  rows, 50 items for 5,000. This counts host misses because v2 requests a
  row only when its store has no entry for it.
  Result 2026-11-16 (SimPlaylist v2 428f20c, foo_jl_intake eaaca27b): pass 1
  requested each of the 5,000 rows once, pass 2 requested 0; batch time max
  363 µs, average 5 µs. That run's passes were driven by a temporary sweep
  aid, no longer in the build; a re-run scrolls them by hand.
  The playlist must use the sparse group model (the default) — decorations
  intentionally do not render in the flat fallback mode for very large
  playlists (Part A scope note).
- Full flow demo on synthetic fixtures only (mock CLI, or the real CLI on a
  synthetic corpus): a release lands in an income folder → the automatic
  scan about 60 s later (B12; at launch for a local income folder) → rows
  tint, a resolved release already proposed by the same run (Propose by
  hand for one left resolved) → adjust one target via picker → approve → execute → green ● → swap to library paths
  → delete local.
- Automatic scan (B12), in the app on the mock CLI, pending: the startup
  scan, then one reload; a copy into the income folder scans once, about
  60 s after the last of several copies; no scan for a `.part` file,
  `.DS_Store`, a sidecar edit or a removal; "(scan running)" in the menu
  while it runs; the checkbox off and on again; a failing scan (exit 2)
  logs and opens nothing, and frees the lane; a gc in the income folder
  starts no scan; resolved roots the scan wrote are proposed in the same
  run with one reload, also one that needs review; the status bar shows
  the scan and its result.
  Network income folders, mount events, the open-file hold and the cap
  kill are covered by unit tests only.
- Tag review, in the app on the mock CLI, pending: the menu items per
  status; the offline read, then the lookup; picks kept across a reply,
  Stop, typing, Pick all better, Preview; store, write and undo with the
  status bar and the re-read titles; an album placed meanwhile and Reopen;
  every error line; a recovery; closing and quitting with picks and during a
  write, and its adoption at the next start; the playing-track question;
  Find intake record; a busy lane. Re-reads under `mac-volume://`, share
  links and decomposed names, SMB timings and the 30 min report are covered
  by unit tests only; the first real `tag-apply` is run on the test share.
- CLI 0.5.0 items, in the app on the mock CLI (scenario `cli-0.5`), pending:
  the Delete sheet with gc's list, the same when the list comes after the
  sheet has opened, and while another album's dry run is running; the
  tooltip of each `placement_blocker` and of `files_changed`; a
  `tier_reject` root in the menu and after a scan; two archives left, then
  none, then no progress; a click in the 5 s before such a scan; a Delete
  sheet open when such a scan is due; a chunked propose before it; a rebuilt
  root; none of it with CLI 0.4.0. Two of these are required before the
  merge, as no unit test covers how `IntakeActions` runs them: the Delete
  sheet with `gc.mode` `slow-dry-run 15` (the dry run, the sidecar reads and
  the 10 s limit), and the chunked propose with `scan.next`
  `scan-deferred-six` and `propose.mode` `slow 5` (a rescan only after the
  last chunk). With the real CLI only the Delete sheet and the tooltips can
  be checked cheaply: a scan leaves archives only after 10 minutes of
  unpacking.
