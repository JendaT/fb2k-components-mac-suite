# intake-mock

A fake `intake` CLI for testing foo_jl_intake_mac without the real tool or
real music. It prints the doc 03 envelope (`{ok, data, errors}`, contract
v1.2) with the data shapes of CLI 0.3.0 (branch `feature/intake-cli`) for
`version`, `status`, `collections`, `income`, `scan`, `propose`, `assign`,
`approve`, `reject`, `execute` (with `--dry-run` and `--resume`) and `gc`,
and of CLI 0.4.0 (doc 03 v1.3) for `tags` and `tag-apply` (scenario `tags`,
see "Tag review"), of CLI 0.5.0 for `status`, `scan` and `gc --dry-run`
(scenario `cli-0.5`, see "CLI 0.5.0"), and of CLI 0.6.0 (doc 03 v1.4) for
`init`, `bootstrap`, `doctor` and the E_NO_RULES members (scenario `setup`,
see "Setup").
The `cli-0.2.1` scenario switches to what CLI 0.2.1 does, for testing the
consumer's fallbacks.

Plain bash 3.2 (`/bin/bash` on macOS) plus `find`, `cp`, `mkdir`, `mv`, `rm`
and `sleep`. All fixtures are synthetic.

## Use

```bash
export INTAKE_MOCK_STATE=/abs/path/to/empty/dir   # required
Tests/mock-cli/intake-mock --mock-setup default    # build $STATE/root and $STATE/responses
Tests/mock-cli/intake-mock status --json
```

`INTAKE_MOCK_STATE` must be an absolute path to an existing directory, with no
quotes, backslashes or control characters in it. The mock refuses to run
otherwise (exit 64). Every file it writes is inside that directory, and every
path in its output is under `$INTAKE_MOCK_STATE/root`.

The first `--mock-setup` needs an empty directory and writes the marker
`.intake-mock-state` into it. Every later run, setup or command, refuses
(exit 64, nothing written) in a directory without that marker, so a
misconfigured wrapper cannot delete another directory's `root/` or
`responses/`.

foobar2000 does not pass this variable on. To point the component at the
mock, write a small wrapper in your scratch folder (never in the repo) that
exports `INTAKE_MOCK_STATE` and runs `exec .../intake-mock "$@"`.

`--mock-setup <scenario>` throws away `root/`, `responses/`, every `*.mode`,
`*.next` and `*.start` file, `hang.pid`, `stale.applied` and the saved
`tag-apply*.choices.json` copies, then copies the scenario in.
`calls.log`, `gc.trace` and the marker are kept.

## Scenarios (`scenarios/<name>/`)

| Scenario | CLI | What it is |
|---|---|---|
| `default` | 0.3.0 | 16 roots in `income/dump` and `income/shop`: every status (`new`, `resolved`, `proposed`, `approved`, `placing`, `placed`, `gc_done`, `rejected`); `needs_review` on a new (virtual) root, two resolved roots, an engine proposal and a user override; `ranked` on every engine proposal and `[]` on a user-only one; `assigned_by` `"user"` on the override (`itk_0000000f`: confidence 1, `needs_review` still set) and on the user-only proposal, `"engine"` elsewhere; `target_path` on every proposal but the single: the Various Artists root (`itk_00000015`) has a `<Collection>/[Compilations]/...` target (amendment 003), the single (`itk_00000019`, `singles: true`, resolved with `needs_review`) a null one, and propose refuses it with `E_NO_TARGET` "cannot propose: singles slot pending"; three virtual roots sharing one folder (two albums and the single); library copies of the placed and gc_done roots under `root/library/`; income folders `dump`, `shop` and `offline` (configured, missing) |
| `cli-0.2.1` | 0.2.1 | `default` as CLI 0.2.1 shows it, without the single (15 roots): `version` without `commands`, summaries without `assigned_by` and `target_path`, no `income` command, assign accepted from any status, `gc` without roots collects every placed root and skips a named root that is not placed without an error, the Various Artists root has no target (its sidecar and a user assign give `target_path: null`, propose refuses it with `E_NO_TARGET` "cannot propose: compilations slot pending"), and `--filter` is parsed leniently |
| `no-ranked` | 0.2.1 | `cli-0.2.1` with `proposal.ranked` absent from the `status` summaries (sidecars keep it, as with the real CLI) |
| `cli-0.1` | 0.1.0 | `cli-0.2.1` as CLI 0.1.0 would show it: `version` reports 0.1.0, `reject` is an unknown command, no rejected root, `ranked` absent from the `status` summaries (sidecars keep it) |
| `schema2` | 0.3.0 | `default` with `"schema": 2` in `version` |
| `schema-string` | 0.3.0 | `default` with `"schema": "1"` (a string) in `version` |
| `perf-200` | 0.3.0 | 200 generated roots in `income/perf`, statuses cycling through the lifecycle. Status and income only: it has no reply files, so a mutating command on a root in a status the CLI accepts exits 64 (see below) |
| `placed-unverified` | 0.3.0 | `default` with the placed root `itk_00000012` at `placed.verified: false` (summary and sidecar), for B9: Swap and Delete local copy must not qualify, and the library index leaves it out. Its gc replies are kept (the CLI would re-verify; the component never asks) |
| `uat` | 0.3.0 | The user acceptance checklist (PLAN.md): 15 whole-folder roots in `income/uat`, one per row below, standalone (no `base`). Each income folder holds its sidecar and two tracks (the shadow album three; the gc_done root none); the placed, verified roots and the gc_done root have their library copies under `root/library/music.hq/`. Reply files for every command and status the CLI accepts, so a stray click never exits 64; no state changes without a `.next` file (see "States in `uat`") |
| `tags` | 0.4.0 | The tag review (tag plan Part 1): `uat` (its `base`) with `version` 0.4.0 listing `tags` and `tag-apply`, a `tags` reply per root (online and offline) and `tag-apply` replies per form; states for a placement meanwhile, a library write and its undo, the issues `recovery_pending` and `write_in_progress`, stored choices (see "Tag review") |
| `autoscan` | 0.3.0 | B12, the automatic income scan: `uat` (its `base`) plus three folders in `income/uat` with two tracks each and no sidecar yet, `UAT Artist - 16 Arrival Resolved`, `17 Arrival Review` and `18 Arrival New`. The state `scan-arrivals` writes their sidecars (two `resolved`, one `new`), `arrivals-proposed` proposes the two resolved ones, the one that needs review too (see "Scan (B12)") |
| `setup` | 0.6.0 | The first-run setup (doc 04 "Setup"): `default` (its `base`) with `version` 0.6.0 listing `init` and `doctor` and `features: ["bootstrap-safe"]`, `doctor` replies, and the flag file `responses/no-rules-members`, so `status`, `income` and `scan` fail with E_NO_RULES and its members until `INTAKE_RULES_DIR` holds a non-empty `income.yaml` (see "Setup") |
| `setup-old` | 0.5.0 | `setup` (its `base`) as CLI 0.5.0 shows it: `version` 0.5.0 without `init`, `doctor` or `features`, and no members flag (`delete`), so `status` answers as in `default`; use `status.mode` `exit2 E_NO_RULES` for an E_NO_RULES without members |
| `cli-0.5` | 0.5.0 | amendment 004's component items: `tags` (its `base`) with `version` 0.5.0, the `status` summaries in the 0.5.0 shape, `gc --dry-run` replies with `paths`, seven more roots (one per `placement_blocker`, a flagged and a grown `new` one), seven arrivals, and scan states that leave archives (see "CLI 0.5.0") |

The `default` ids are `itk_0000000a` to `itk_00000019`; `status --json` lists
them with their states.

The `uat` roots (folder `income/uat/UAT Artist - <album>`, album artist `UAT Artist`):

| Id | Album | Status | For |
|---|---|---|---|
| `itk_000a0001` | 01 New | `new` | Reject without confirmation (`uat-01-rejected`) |
| `itk_000a0002` | 02 New Flagged | `new`, `needs_review` | the "needs review" tooltip on a new root (not amber) |
| `itk_000a0003` | 03 Resolved | `resolved` | Reject… with a reason (`uat-03-rejected`) |
| `itk_000a0004` | 04 Resolved Review | `resolved`, `needs_review` | amber; the picker first in the menu |
| `itk_000a0005` | 05 Proposed | `proposed` → Test Collection A 0.91 | two "Assign to X" alternates |
| `itk_000a0006` | 06 Proposed Review | `proposed`, `needs_review` → Test Collection B 0.61 | amber badge with an alt; Assign to other collection… (`uat-06-assigned`) |
| `itk_000a0007` | 07 Approved | `approved` → Test Collection A | Execute placement… (`uat-07-placed`) |
| `itk_000a0008` | 08 Placing | `placing` | Resume placement enabled |
| `itk_000a0009` | 09 Placed | `placed`, verified | Delete local copy… (`uat-09-gc_done`) |
| `itk_000a000a` | 10 Placed Two Playlists | `placed`, verified | an album in two playlists: Swap, then delete (`uat-10-gc_done`) |
| `itk_000a000b` | 11 Placed Quick | `placed`, verified | Swap to library paths, then Delete without confirmation (`uat-11-gc_done`) |
| `itk_000a000c` | 12 Placed Shadow | `placed`, verified | a third file, `02 - Test Track Two (shadow).wav`, with `quality_shadow: true` and no library copy: Swap, then delete is not offered (`uat-12-gc_done`) |
| `itk_000a000d` | 13 Placed Unverified | `placed`, `verified: false` | no visual; Swap and Delete do not qualify |
| `itk_000a000e` | 14 Rejected | `rejected` | grey, struck through |
| `itk_000a000f` | 15 Collected | `gc_done` | no local audio (tombstone sidecar only); library copy under `Test Collection C` |

### CLI 0.3.0 and 0.2.1 differences

`responses/cli-rules` (one line, `0.3.0` when the file is missing) picks the
status, gc and `--filter` rules; `version.json`, `commands`, `income`, the
summaries in `status.d/` and the reply files carry the rest.

| | 0.3.0 (contract v1.2) | 0.2.1 |
|---|---|---|
| `version` data | `{cli, schema, engine, commands}` | `{cli, schema, engine}` |
| `status` summary `proposal` | adds `assigned_by`, `target_path` | without them |
| `income` | `[{name, path, exists}]` | unknown command (`E_BAD_ARGS`) |
| `assign` | `E_BAD_STATUS` on `rejected`, `placing`, `placed`, `gc_done` | any status |
| `gc` without roots | `E_BAD_ARGS` unless `--all`; `--all` collects every placed root | collects every placed root |
| `gc` on a named root that is not placed | `E_BAD_STATUS` | skipped without an error |
| Various Artists root | `[Compilations]` target; propose accepts it | `target_path: null`; propose: `E_NO_TARGET` "compilations slot pending" |
| `--filter` | keys `id`, `status`, `needs_review`, `root_path`, `albumartist`, `album` answered; a malformed (`k`, `=v`, missing) or repeated filter is `E_BAD_ARGS` exit 2 for any command; an unknown key is `E_BAD_ARGS` exit 2 | keys `status`, `needs_review`, `root_path`, `albumartist`, `album`; a filter without `=` is ignored; a repeat overwrites |

## Modes: `$INTAKE_MOCK_STATE/<command>.mode`

The file holds a mode name (`exit2` takes an error code, `slow`,
`slow-real` and `slow-dry-run` a number of seconds, `per-root` seconds and
root ids) and applies to every call of that command until you delete it.
Modes never apply `.start` or `.next` states, except `slow` and
`slow-real`, which end as a normal call, and `per-root` and `slow-dry-run`,
whose real execute applies `.next` (never `.start`: it writes the states
itself).

| Mode | Output |
|---|---|
| `exit2 [CODE]` | exit 2, `data: null`, one error (`E_INTERNAL` unless CODE is given, e.g. `exit2 E_NO_RULES`, `exit2 E_TAG_CONFLICT`) |
| `stale [STATE]` | `tag-apply` only: the first call applies STATE (`tags-07-placed` unless given) once, then every call runs normally. A call that states `files_from: "income"` (the choices file) or `--files-from income` for a root that is placed now gets `E_BAD_STATUS` "placed meanwhile (status placed): the release is in the library now; reopen the comparison", as CLI 0.4.0 does, and later `tags` replies show the album placed. See "Tag review" |
| `partial` | exit 1, `ok: false`, the normal data plus an `E_PARSE` error |
| `garbage` | text that is not JSON, exit 0 |
| `empty` | nothing on stdout, exit 0 |
| `bare-array` | the data array alone (`[]` for object data), exit 0 |
| `noise` | about 140 KB of warnings on stderr, then the normal envelope wrapped in blank lines |
| `hang` | starts `sleep` as a child (not exec) and waits for it. Writes `<shell pid> <child pid>` to `hang.pid`. Killing only the shell leaves the child holding stdout open, so the caller has to kill the process group. If the child returns, the call ends with empty stdout and exit 0 without running the command |
| `slow [SECONDS]` | applies `.start` (not for `--dry-run`), sleeps in a child (2 s unless SECONDS or `INTAKE_MOCK_SLOW_SECONDS` is given), then runs the command normally: applies `.next` and prints the usual envelope and exit code. For a call that outlives the caller's budget and still completes |
| `slow-real [SECONDS]` | `slow` for a call without `--dry-run` (a real `execute`, `execute --resume`); a `--dry-run` call answers at once, as with no mode file. For a detached execute that runs long while its dry run answers in time (B8) |
| `per-root [SECONDS] [ID...]` | for `execute.mode` (B14, the status bar's n/m): a real `execute` walks its roots one by one in the order named, as the CLI does: the root goes `placing` (summary row and sidecar), the mock sleeps SECONDS in a child (4 s unless given, or `INTAKE_MOCK_ROOT_SECONDS`), then its `*.wav` files are copied under its `target_path` (whole-folder roots, inside `root/` only) and it goes `placed` (with `placed: {verified: true, target_path}`); a listed ID fails instead (`E_VERIFY`, back to `approved`, no library copy), as does a root whose reply file holds an `E_VERIFY` error. `execute --resume` writes no `placing`: each root waits, then goes `placed`, or `approved` when it is listed or its reply says `reverted_to_approved`. A root refused before anything is written (another error, a status the CLI does not accept) is not walked. Then the reply, as a normal call; `execute --approved` and `execute --resume` without ids reply for the roots they walked (those `approved`, or `placing`, at the start), as the CLI does. A `--dry-run` answers at once. Replies missing from the scenario are made up (see below) |
| `slow-dry-run [SECONDS]` | for `execute.mode` (B14) and `gc.mode`: an `execute --dry-run` or `gc --dry-run` sleeps in a child (15 s, longer than the component's 10 s budget, unless SECONDS or `INTAKE_MOCK_DRY_SECONDS` is given), then answers normally; a real `execute` or resume walks its roots as `per-root` does with its default pause, a real `gc` runs as with no mode file. `execute` replies missing from the scenario are made up |
| `big` | about 1 MB of valid status-shaped rows, written row by row, exit 0 |
| `unknown-code` | exit 2 with the error code `E_MOCK_UNKNOWN_CODE` |
| `fds` | `{"ok":true,"data":{"fds":[0,1,2]},"errors":[]}`: the descriptors open in the spawned process, read from `/dev/fd` after an exec, so bash's own script descriptor is not listed |

For `tags` and `tag-apply` a mode file for the call's form comes first,
the first that exists of `<cmd>.dry-run.mode` (with `--dry-run`),
`<cmd>.offline.mode` (with `--offline`) and `<cmd>.online.mode` (without
`--offline`), then `<cmd>.mode`. So `tags.offline.mode` can hang or fail the
offline read while the lookup answers, and `tag-apply.dry-run.mode` Preview
and Pick all better while Apply answers. A real `tag-apply` has no
`--offline`, so `tag-apply.online.mode` covers it.

An unknown mode word, or a `per-root` / `slow-dry-run` argument that is not
seconds or a root id, makes the mock exit 64.

In `per-root` and `slow-dry-run`, an `execute` root in a status the CLI
accepts (`approved`; `placing` for `--resume`) without a reply file gets one
made from its summary row, in the CLI's shapes: the dry-run row (`files: 1`),
the execute row (`journal_seq` as its sidecar gets it), the resume row
(`completed`), or `E_NO_TARGET` when the summary has no `target_path`. So the
generated `perf-200` roots (25 of them `approved`) can run them; other
commands keep the scenario rules.

## State changes at the start: `$INTAKE_MOCK_STATE/<command>.start`

The same format as `.next` (one state name per line, the first is
consumed), for `propose`, `assign`, `approve`, `reject`, `execute` and `gc`
without `--dry-run`: the state is applied at the START of the call, before a
`slow`/`slow-real` sleep and before the reply is computed, whatever the
call's outcome. The real `execute` writes `placing` to each sidecar before it
copies anything (commands-p3.ts), so `execute.start` lets a file watcher see
the root go `placing` while the call runs. Because the reply is read after
it, a `.start` state can also change the reply of its own call
(`placing-reverted`). Other modes ignore it.

## State changes: `$INTAKE_MOCK_STATE/<command>.next`

Each line names a state under `scenarios/<scenario>/states/`. After a
successful `scan`, `propose`, `assign`, `approve`, `reject`, `execute`, `gc`
or `tag-apply` (exit 0 or 1, not `--dry-run`) the mock removes the first
line and applies that state before it prints its reply, the same order the
real CLI writes sidecars in. `tags.next` is a mock device (`tags` writes
nothing): its state is applied before the reply is read, so the call that
takes the line already shows it. Applying a state rewrites the affected sidecars in `root/`, so
file watchers see the change.

States in `default` (`cli-0.2.1`, `no-ranked` and `cli-0.1` keep their own
copies in their shapes; a state is taken whole from the last scenario in the
`base` chain that has it):

| State | Change |
|---|---|
| `b-proposed`, `b-approved`, `b-placed`, `b-gc_done` | walk `itk_0000000b` through the lifecycle; `b-placed` adds the library copy (and, under the 0.3.0 rules, drops b's assign replies) and `b-gc_done` deletes the local audio the way gc does (a `gc` file, see "How replies are built") |
| `e-rejected` | rejects `itk_0000000e` (0.3.0: drops its assign replies) |
| `e-assigned` | user-assigns `itk_0000000e` to the `--collection` of the call that applied it: `assigned_by` `"user"`, confidence 1, the engine's `ranked` kept, `needs_review` still set, as with the real CLI |
| `approved-placing` | `itk_00000010` (approved) goes `placing`, as execute writes it first (for `execute.start`); its execute reply stays (the running call answers from it), its dry-run, assign and reject replies go (0.3.0 refuses them), and a `resumed: "completed"` resume reply is added |
| `approved-placed` | `itk_00000010` goes `placed` (`verified`, `journal_seq` 42) with its library copy under `root/library/music.hq/Test Collection A/`; its execute, dry-run, resume, assign and reject replies go, gc replies are added |
| `placing-placed` | `itk_00000011` (placing) goes `placed` (`journal_seq` 45) with its library copy under `Test Collection B/`, as a completed resume leaves it; its resume reply goes, gc replies are added |
| `placing-reverted` | `itk_00000011` goes back to `approved` (history `execute_reverted`) and its resume reply becomes `{"id", "root_path", "resumed": "reverted_to_approved"}`; execute and dry-run replies are added. Use it through `execute.start`: the resume call that applies it answers with the reverted row. The reverted reply stays until the next `--mock-setup` (assign and reject on the reverted root are not modelled) |
| `placed-gc_done` | B9, for `gc.next`: the placed root `itk_00000012` goes `gc_done` as the real gc leaves it: its local audio (`income/dump/Fixture Artist - Placed Album/01 - Test Track One.wav`, `02 - Test Track Two.wav`) is renamed into `.intake-gc-itk_00000012/` and deleted, the sidecar stays as a `gc_done` tombstone (history `gc_done`), the library copy under `library/music.hq/Test Collection A/` stays, and its gc and gc dry-run replies go (a second gc gets `E_BAD_STATUS`) |
| `gc-e_verify` | B9, for `gc.start`: `gc itk_00000012` answers `E_VERIFY` "target re-verification failed: missing: 01 - Test Track One.wav" with `path` = its `placed.target_path` (exit 2 for that root alone, so `gc.next` is not applied); nothing is deleted. Stays until the next `--mock-setup` |
| `gc-e_no_journal` | B9, for `gc.start`: the same with `E_NO_JOURNAL` "journal record missing or mismatched", `path` = the root folder, as the CLI reports a journal mismatch |

For example, for the whole flow on one root:

```bash
cd "$INTAKE_MOCK_STATE"
echo b-proposed > propose.next; echo b-approved > approve.next
echo b-placed > execute.next;   echo b-gc_done > gc.next
```

A detached execute that a watcher sees go `placing`, then `placed` (B8):

```bash
cd "$INTAKE_MOCK_STATE"
echo approved-placing > execute.start   # at the start of `execute itk_00000010 --json`
echo 'slow-real 8' > execute.mode       # the real call runs 8 s; its dry run answers at once
echo approved-placed > execute.next     # at its end, before the reply is printed
```

Delete local copy (B9), done and failing:

```bash
echo placed-gc_done > gc.next           # gc itk_00000012: done, then gc_done, local audio gone
echo gc-e_verify > gc.start             # gc itk_00000012: E_VERIFY, still placed
echo gc-e_no_journal > gc.start         # gc itk_00000012: E_NO_JOURNAL, still placed
```

Execute of five roots, one failing, that a watcher sees walk root by root
(B14), and a dry run that outlives the component's 10 s budget:

```bash
intake-mock --mock-setup perf-200       # approved: itk_c0000004, itk_c000000c, itk_c0000014, ...
cd "$INTAKE_MOCK_STATE"
echo 'per-root 4 itk_c000000c' > execute.mode   # 4 s per root; itk_c000000c fails (E_VERIFY)
echo 'slow-dry-run 15' > execute.mode           # or: the dry run answers after 15 s
```

Resume, completed and reverted:

```bash
echo placing-placed > execute.next      # resume itk_00000011: completed, then placed
echo placing-reverted > execute.start   # resume itk_00000011: answers reverted_to_approved
```

### States in `uat`

One state per root it changes, so each checklist step writes its own line
just before the click that needs it (a `.next` file is a queue: a line
written early is taken by the next successful call of that command,
whichever root it names):

| State | For | Change |
|---|---|---|
| `uat-03-rejected` | `reject.next` | `itk_000a0003` goes `rejected` (history `rejected` with a fixed fixture reason, not the one typed); its reject, assign and propose replies go |
| `uat-01-rejected` | `reject.next` | the same for `itk_000a0001` |
| `uat-06-assigned` | `assign.next` | `itk_000a0006` user-assigned to the call's `--collection` (`assigned_by` `"user"`, confidence 1, the engine's `ranked` kept, `needs_review` still set) |
| `uat-07-placed` | `execute.next` | `itk_000a0007` goes `placed` (verified, `journal_seq` 42) with its library copy under `Test Collection A/`; its execute, dry-run, assign and reject replies go, gc replies are added |
| `uat-09-gc_done`, `uat-10-gc_done`, `uat-11-gc_done` | `gc.next` | that root goes `gc_done` as gc leaves it: its two local tracks are renamed into `.intake-gc-<id>/` in its folder, then deleted (a `gc` file), the sidecar stays as a tombstone, the library copy stays, its gc replies go |
| `uat-12-gc_done` | `gc.next` | the same for `itk_000a000c`, its shadow file included (gc deletes every local copy) |

```bash
cd "$INTAKE_MOCK_STATE"
echo uat-03-rejected > reject.next   # Reject… on itk_000a0003
echo uat-06-assigned > assign.next   # Assign to other collection… on itk_000a0006
echo uat-07-placed > execute.next    # Execute placement… on itk_000a0007 (the dry run leaves it)
echo uat-09-gc_done > gc.next        # Delete local copy… on itk_000a0009
```

## Scan (B12)

`scan <income>|--all --json` as CLI 0.3.0 `cmdScan` has it, in every
scenario whose `commands` lists `scan` (all but `cli-0.1`). The component
also needs `scan` in the `commands` array of `version.json`, which
`default`, `uat`, `perf-200` and the scenarios built on them list, so it
scans automatically only there; `cli-0.2.1` and `no-ranked` (built on it)
have no `commands` array in `version.json`, so the component never scans
them automatically. The income is matched by name, or by its path resolved
lexically (an absolute path, or one relative to the current directory),
the first income in `responses/income` order that matches either. Errors,
as in the CLI: no income given (`E_BAD_ARGS`), no income configured
(`E_NO_RULES`), an unknown income (`E_NOT_FOUND "unknown income folder:
<x>"`), all exit 2; an income folder missing on disk is
`E_NOT_FOUND "income path missing: <name>"` with its path (exit 2 for one
income, exit 1 next to the blocks of `--all`).

The reply's `data` is one ScanBlock per income: `{income, path, dry_run,
archives: [], written, kept}`. The real scan writes a sidecar for every
root it finds without one; the mock writes only what the next line of
`scan.next` names, so with no `.next` file a scan writes nothing. After
that state is applied:

- `written`: one WrittenRoot row (`id`, `root_path`, `sidecar_path`,
  `status`, `needs_review`, `confidence`, `tier_eligible`, `virtual`,
  `singles`, `albumartist`, `album`) per root the state added under that
  income, made from its summary row and its new sidecar;
- `kept`: each folder under that income that already had a sidecar, once.

A `--dry-run` applies no state, so it lists nothing as written. Archives
are not modelled (`archives` is always `[]`), except as the ones a scan left
for the next one (`deferred`, see "CLI 0.5.0").

A scan state may write only sidecars (`.intake*.json`), into folders that
already exist under `root/`, plus `responses/` files: a track or a new
folder under an income folder would itself be an arrival and make the
component scan again. The mock refuses (exit 64, nothing applied, the
`.next` line used up) a scan state that would write anything else, holds a
`gc` file, or names a folder that is no longer there.

Delay and failure use the generic modes: `slow N` in `scan.mode` keeps
every scan running N seconds before it answers (and applies `scan.next`
at its end); `exit2 [CODE]`, `garbage`, `partial` etc. as for any command.

To make the component scan, copy a track into the income folder. A plain
`cp` arrives as created and modified; a clone (`cp -c`, `ditto`, or a
Finder copy within one APFS volume) as created and cloned, with no
content-change event after it, which the component also takes as a
complete file (unit-tested, not checked in the app):

```bash
S="$INTAKE_MOCK_STATE/root"
mkdir "$S/income/uat/UAT Artist - 19 Dropped"
cp "$S/library/music.hq/Test Collection A/UAT Artist/UAT Artist - 2026 - 09 Placed/01 - Test Track One.wav" \
   "$S/income/uat/UAT Artist - 19 Dropped/"
```

### States in `autoscan`

| State | For | Change |
|---|---|---|
| `scan-arrivals` | `scan.next` | sidecars and summary rows for the three arrivals: `itk_000a0010` (`16 Arrival Resolved`, `resolved`, confidence 0.92), `itk_000a0011` (`17 Arrival Review`, `resolved` with `needs_review`, 0.7) and `itk_000a0012` (`18 Arrival New`, `new` with `needs_review`, 0.41); the scan's `written` lists all three. Reply files for `propose` (the two resolved ones, Test Collection A 0.88 and Test Collection B 0.6), `assign` (`E_NO_EVIDENCE` for the new one), `assign --collection` and `reject` |
| `arrivals-proposed` | `propose.next` | `itk_000a0010` and `itk_000a0011` go `proposed` (sidecars and summaries, engine proposals; `itk_000a0011` keeps `needs_review`); their propose replies go, approve replies are added |

The in-app checks of PLAN-B12 with the `autoscan` scenario (the income is
`uat`, local, under the state's `root/`):

| Check | Before it, in `$INTAKE_MOCK_STATE` |
|---|---|
| 1. Startup scan | nothing: the first load scans `uat` (`0 new roots, 15 kept`) |
| 2. Copy a track, one scan 60 s later | nothing; copy as above, further tracks into the same folder |
| 3. No scan for `.part`, `.DS_Store`, a sidecar edit, a removal | nothing |
| 4. `(scan running)` in the menu | `echo 'slow 20' > scan.mode`, then copy a track |
| 5. Checkbox off and on | nothing |
| 6. A failing scan | `echo 'exit2 E_INTERNAL' > scan.mode` (or `exit2 E_NO_RULES`), then copy a track |
| 7. gc mutes its own renames | `echo uat-09-gc_done > gc.next`, then Delete local copy… on `09 Placed` (`uat-10`/`11`/`12` likewise) |
| 8. Auto-propose after the scan | `echo scan-arrivals > scan.next; echo arrivals-proposed > propose.next`, before the start (check 1) or before a copy: the scan writes three roots, the component proposes `itk_000a0010` and `itk_000a0011` (the one that needs review too; `itk_000a0012` is new, so never), then reloads once |
| 9. The status bar pill | as 8, with `slow 20` for a longer look |

Remove `scan.mode` after checks 4, 6 and 9.

## Tag review

`tags` and `tag-apply` as CLI 0.4.0 has them (doc 03 v1.3 "Tag command
data"), in scenario `tags`. The replies are canned per root; the mock
models only the refusals that need no tag reading.

`tags (<id|root>... | --release-dir <abs>) [--offline] [--refresh] [--mb <id>]
[--discogs <id>] --json` answers an array, one entry per release, from
`tags.offline.d/<id>.json` with `--offline` (when the scenario has it) or
`tags.d/<id>.json`. A `placing` root is `E_BAD_STATUS`; an unknown id
`E_NOT_FOUND`; no release, or refs next to `--release-dir`, `E_BAD_ARGS`.
`--release-dir` selects the root whose `placed.target_path` is the folder
(resolved lexically); a relative folder or one at or under an income folder
is `E_BAD_ARGS`, a folder with no placed root `E_NOT_FOUND` "no intake
record for this folder" (the mock has no journal and no audio hashes, so it
never answers `E_NOT_FOUND_OFFLINE` by itself: use `exit2`). `--mb`,
`--discogs` and `--refresh` only show in `calls.log`.

`tag-apply (<id|root> | --release-dir <abs>) (--choices <file> [--remember-artist]
| --all-better [--files-from income|library] | --clear | --undo <id> |
--recover) [--dry-run] [--offline] [--mb <id>] [--discogs <id>] --json`
answers one object:

- **Refused first** (exit 2, `data: null`): not exactly one form, not
  exactly one release, a bad `--files-from`, `--files-from` without
  `--all-better`, `--remember-artist` without `--choices`, a choices file
  that can't be read or has no `changes` array (`E_BAD_ARGS`); a root in
  `new`, `rejected` or `placing` (`E_BAD_STATUS` "cannot apply tags from
  status <s>"); a stated `files_from` (the choices file's, or
  `--files-from`) that no longer matches the root (`income` on a placed or
  gc_done root, `library` before placement: `E_BAD_STATUS`, the stale
  comparison of amendment 004 Q10 a); `--clear` after placement, `--undo`
  and `--recover` before it (`E_BAD_STATUS`).
- **The reply**, by form: `tag-apply.d/` (`--choices`: `stored` before
  placement, `written` after), `tag-apply.dry-run.d/` (Preview),
  `tag-apply.all-better.dry-run.d/` (Pick all better), `tag-apply.clear.d/`,
  `tag-apply.undo.d/`, `tag-apply.recover.d/`; a `--choices` or
  `--all-better` call falls back to `tag-apply.d/` or
  `tag-apply.dry-run.d/`. `<id>.error` answers that error, exit 2. A root
  with neither file is a gap: exit 64.
- **The choices file** is copied to `$INTAKE_MOCK_STATE/tag-apply.choices.json`
  (`tag-apply.dry-run.choices.json` for a dry run), each call replacing the
  last, so a test can read what the component sent after it deleted its
  file.

The fixtures follow the `uat` roots: every root but the placing one has a
`tags` entry, online (MusicBrainz full, Discogs partial: only track 1, the
spelling list) and offline (no lookup sources, issues `mb_offline_miss`
and `discogs_offline_miss`). Current values are what the fixture WAVs carry
(album = folder name, title = file name); the candidates cover every hint
(better fills, a worse title, a neutral typography change, a different
album title) and the IDs. `05 Proposed` lists a third, unwritable track
`03 - Test Track Three.m4a` (`fsha1_key`, not on disk) for the greyed row.
`tag-apply` replies exist for `resolved`, `proposed` and `approved` roots
(store, Preview, Pick all better with DATE `ambiguous`, clear; the approved
root's store and Preview carry a `target_path` change) and for the placed
and gc_done roots (write with undo id `u_<the id's 8 hex digits>0001`, in
doc 03's `u_` + 12 hex form, Preview, Pick all better, undo, recover).

A state may hold `retitle`: lines `<path under root/><TAB><title>`. Each
rewrites that fixture WAV with the new INFO title and puts its mtime back
(`touch -r`), as a library tag write leaves a file: only a forced re-read
shows the new title.

### States in `tags`

| State | For | Change |
|---|---|---|
| `tags-07-placed` | `tag-apply.mode stale` (its default) | `uat-07-placed` (the approved root placed, its library copy) plus its `tags` replies in library form and its library `tag-apply` replies; its clear reply goes |
| `tags-09-written` | `tag-apply.next` | the write on `itk_000a0009`: its library track 1 retitled `Test Track One` (mtime kept); its `tags` replies show that title and the undo record `u_000a00090001` |
| `tags-09-undone` | `tag-apply.next` | the undo: track 1 back to `01 - Test Track One` (mtime kept); undo records `u_000a00090002` (the undo's own), then `u_000a00090001` |
| `tags-09-recovery-pending` | `tags.next` | `itk_000a0009`'s `tags` replies add the issue `recovery_pending` |
| `tags-09-write-in-progress` | `tags.next` | the same with `write_in_progress` |
| `tags-09-clean` | `tags.next`, `tag-apply.next` | `itk_000a0009`'s `tags` replies as at setup (after Finish) |
| `tags-03-stored` | `tag-apply.next`, `tags.next` | `itk_000a0003`'s `tags` replies carry stored choices (ARTIST of track 1, ALBUMARTIST) |
| `tags-03-cleared` | `tag-apply.next` | `itk_000a0003`'s `tags` replies without choices |

```bash
cd "$INTAKE_MOCK_STATE"
echo 'slow 15' > tags.online.mode         # the lookup answers after 15 s; the offline read at once
echo hang > tags.offline.mode             # the offline read hangs (the window's 60 s line, the 5 min kill)
echo 'exit2 E_NO_CHANGES' > tag-apply.dry-run.mode   # Pick all better: nothing better
echo stale > tag-apply.mode               # itk_000a0007 placed meanwhile: Apply gets E_BAD_STATUS
echo tags-09-written > tag-apply.next     # Write tags on itk_000a0009 retitles track 1
printf '%s\n' tags-09-recovery-pending > tags.next   # the next tags call shows recovery_pending
```

## CLI 0.5.0

What amendment 004 changes for the component, in scenario `cli-0.5`
(`tags` is its `base`, so everything there works here too).

**`status`:** every summary has `cluster.confidence`,
`proposal.structure_slot` and `margin`, `quality {tier_eligible, issues,
summary}`, `identification` and `review_signals`. Seven roots more than
`uat`; a click on one (`propose`, `assign --collection`, `reject`) never
exits 64, but they have no `tags` replies:

| Id | Album | Status | For |
|---|---|---|---|
| `itk_000a0020` | 20 No Collection | `resolved`, no proposal | `placement_blocker` `no_collection` |
| `itk_000a0021` | 21 Singles | `resolved`, `needs_review`, null target, a virtual singles root | `singles_slot` |
| `itk_000a0022` | 22 Low Quality | `resolved`, `needs_review`, no proposal, tier `reject` | `tier_reject`, with the summary "MP3 128 kbps, below the lossy tolerance": no Propose, no Assign |
| `itk_000a0023` | 23 No Tier | `resolved`, null target, tier `uhq` | `tier_unconfigured` |
| `itk_000a0024` | 24 No Name | `resolved`, `needs_review`, null target, no album name | `naming_failed` (not a singles root) |
| `itk_000a0025` | 25 Files Changed | `new`, `needs_review`, identified | `review_signals` `files_changed`: a scan keeps and flags it |
| `itk_000a0026` | 26 Grown | `new`, its sidecar lists one of its two tracks | the state `scan-grown` rebuilds it |

`itk_000a0004` needs review with no signal left (a sticky flag).

**`gc --dry-run`:** the placed roots' replies list `paths`; `09 Placed` has
a `cover.jpg` (kind `artifact`), `12 Placed Shadow` a `shadow`. The state
`uat-09-gc_done` here deletes the cover too. `uat-07-placed`'s dry-run reply
has no `paths`, as from an older CLI.

**`scan`:** with a `cli` of 0.5.x in `version.json` every ScanBlock has
`deferred`, `[]` unless the state says otherwise. Two more files a scan
state may hold (in any scenario; one entry per line, `#` comments):

- `deferred`: paths under `root/` of the archives the scan did not start,
  listed in their income's block (they need not exist). With an older `cli`
  the member is there only then;
- `rebuilt`: ids of known roots the scan rebuilt, listed in `written` again
  instead of `kept`. An id that is not known yet makes the mock exit 64.

Seven folders `30 Arrival` to `35 Arrival` and `36 Low Quality Arrival`, one
track each, have no sidecar until a state writes it:

| State | For | Change |
|---|---|---|
| `scan-deferred-one` | `scan.next` | `itk_000a0030` resolved; two archives left |
| `scan-rest` | `scan.next` | `itk_000a0031` resolved; none left |
| `scan-deferred-six` | `scan.next` | `itk_000a0030` to `35` resolved; two archives left: a propose in chunks of 4 and 2 |
| `scan-low-quality` | `scan.next` | `itk_000a0030` resolved, and `itk_000a0036` resolved with tier `reject`, which is not proposed |
| `scan-grown` | `scan.next` | `itk_000a0026` rebuilt: resolved, both tracks, `written` under its id; `itk_000a0030` resolved |
| `proposed-30`, `proposed-31`, `proposed-30-33`, `proposed-34-35`, `proposed-26-30` | `propose.next` | those roots go `proposed`; approve replies are added |
| `scan-deferred` (in `tags`) | `scan.next` | writes nothing; two archives left. Queued twice: no progress. In scenario `tags` (CLI 0.4.0) a reply that should start no rescan |

```bash
cd "$INTAKE_MOCK_STATE"
echo 'slow-dry-run 15' > gc.mode                              # the Delete sheet's list comes after 15 s
printf '%s\n' scan-deferred-one scan-rest > scan.next         # a scan leaves 2 archives, the next none
printf '%s\n' proposed-30 proposed-31 > propose.next          # what the propose after each leaves
printf '%s\n' scan-deferred scan-deferred > scan.next         # no progress
printf '%s\n' scan-deferred-six > scan.next; echo 'slow 5' > propose.mode   # a chunked propose
printf '%s\n' scan-grown > scan.next; echo proposed-26-30 > propose.next    # 1 new, 1 updated
```

## Setup

CLI 0.6.0's setup commands (doc 03 v1.4 "Setup commands"), in scenario
`setup`. `init`, `bootstrap` and `doctor` read their options as the CLI's
`setupargs.ts` does, from the arguments after the command (which must come
first): each takes only its own options (`init`: `--rules-dir`, `--spec`,
`--dry-run`, `--json`; `bootstrap`: `--tree` (repeated), `--out`,
`--force`, `--dry-run`, `--json`; `doctor`: `--dry-run`, `--json`).
Anything else, `--force` on `init` among them, is E_BAD_ARGS ("unknown
option for init: --force"), and so is a missing or repeated value. The
mock has no `--prior-weight`.

**Writes stay in the state folder.** An `init --rules-dir` or a `bootstrap
--out` that is not inside `$INTAKE_MOCK_STATE` (after resolving `.` and
`..`) makes the mock exit 64 with nothing written. `bootstrap` also needs
`--out` (the CLI would fall back to its rules folder). So a test makes its
rules folders under the state folder.

**E_NO_RULES members** (`responses/no-rules-members`): before their normal
reply, `status`, `income` and `scan` look at `INTAKE_RULES_DIR`, as CLI
0.6.0 does:

| `INTAKE_RULES_DIR` | Reply (exit 2) |
|---|---|
| unset or empty | E_NO_RULES, `path: null`, `path_exists: false`, `found: []`, msg "no income folders configured: no rules folder is configured (...)" |
| not a folder | E_NO_RULES, `path` the folder, `path_exists: false`, `found: []` |
| a folder without a non-empty `income.yaml` | E_NO_RULES, `path_exists: true`, `found` the rules files there in the CLI's order (income.yaml, structure.yaml, styles.yaml, genre-map.yaml, label-map.yaml; any entry counts, a dangling symlink too) |
| a folder with a non-empty `income.yaml` | the scenario's normal reply |

`error_json` takes the members as an optional fourth argument (raw JSON,
`,"k":v...`).

**`init`** checks in the CLI's order: options, `--rules-dir` and `--spec`
present ("`--rules-dir` is missing; usage: intake init --rules-dir <abs>
--spec <file> [--dry-run]"), `--rules-dir` normalized, inside the state
folder (else exit 64), not a file; then the spec file readable (else
E_NOT_FOUND "cannot read the spec file: ...", path the spec), copied to
`$INTAKE_MOCK_STATE/init-spec.<n>.json` (n = 1, 2, ...) byte for byte; then
E_EXISTS "<name> already exists" for each of structure.yaml, styles.yaml
and income.yaml already there (a dry run too). A dry run writes nothing; a
real run writes the three files (one comment line each, income.yaml
last). Data `{rules_dir, dry_run, files, found}`, `found` as on disk
before the call. `$INTAKE_MOCK_STATE/init.reply` holds one word and stays
until changed:

| Word | Reply |
|---|---|
| `ok` (or no file) | as above |
| `bad-spec` | E_BAD_ARGS "income[0].path: not an existing folder: <the spec's first path>" (after the copy) |
| `volume` | E_NOT_FOUND "this volume is not mounted", path `/Volumes/music` (before the spec is read) |
| `io` | a real run: E_IO "cannot write structure.yaml: permission denied", path `<rules>/structure.yaml`, nothing written; a dry run answers as `ok` |

**`bootstrap`** needs one `--tree` or more (else E_BAD_ARGS with the CLI's
usage line) and `--out`. A map already in `--out` gives E_EXISTS per map
before anything else (not with `--force`). `$INTAKE_MOCK_STATE/bootstrap.reply`:

| Word | Reply |
|---|---|
| `ok` (or no file) | a real run writes `genre-map.yaml`, `label-map.yaml` and `docs/naming-variants-report.md` under `--out`; data with fixed counts (23 collections, 410 artists, 95 labels, 1200 releases, nothing unparsed or unread) and `report` the report's path (null for a dry run) |
| `io` | E_IO "3 library folders could not be read; no map was written", path the first tree |
| `exists` | E_EXISTS per map |
| `none` | E_NOT_FOUND "no release found under the trees", path the first tree |

**`doctor`:** `$INTAKE_MOCK_STATE/doctor.reply` picks
`responses/doctor-<word>.json`: `all-found` (default), `no-beets` (beets
and mutagen null, no 7-Zip or unar, no token), `token-mode` (token file
readable by others), `placeholder` (macOS's placeholder Python, nothing
found), `unknown-keys` (an extra tool `zstd`, the python error
`sandboxed`, `shim_override` and an unknown member).

The usual modes work for all three: `init.mode` `slow 12` (a dry run or
real init past the component's 10 s report that still answers),
`bootstrap.mode` `slow N` (sleeps in a child first, so a SIGTERM to the
group ends it with nothing written) or `hang`, `doctor.mode` `hang`,
`exit2 E_...`.

```bash
cd "$INTAKE_MOCK_STATE"
echo 'slow 12' > init.mode            # Create reports at 10 s, then finishes
echo volume > init.reply              # the dry run names an unmounted volume
echo 'slow 30' > bootstrap.mode       # a build to stop by turning Intake off
echo io > bootstrap.reply             # the build fails; Later and Build
echo no-beets > doctor.reply          # Requirements lists beets missing
```

## calls.log

`$INTAKE_MOCK_STATE/calls.log` gets one line per invocation, `--mock-setup`
included, with the arguments joined by tabs. A backslash, tab or newline
inside an argument is written as `\\`, `\t` or `\n`.

`$INTAKE_MOCK_STATE/gc.trace` gets one line per file a `gc` state stages,
`mv`, the old path and the new path inside `.intake-gc-<id>/`, joined by
tabs, before the stage folder is deleted. Like `calls.log`, `--mock-setup`
keeps it.

## Other environment variables

| Variable | Default | Effect |
|---|---|---|
| `INTAKE_MOCK_HANG_SECONDS` | 300 | how long the `hang` child sleeps |
| `INTAKE_MOCK_SLOW_SECONDS` | 2 | how long `slow` sleeps when its mode file gives no seconds |
| `INTAKE_MOCK_ROOT_SECONDS` | 4 | the pause per root of `per-root` (no seconds in its mode file) and of `slow-dry-run`'s real execute |
| `INTAKE_MOCK_DRY_SECONDS` | 15 | how long `slow-dry-run`'s dry run sleeps when its mode file gives no seconds |
| `INTAKE_MOCK_BIG_BYTES` | 1048576 | output size for `big` |
| `INTAKE_MOCK_FD_MAX` | 1024 | highest descriptor number `fds` checks, exclusive |

## How replies are built

`$INTAKE_MOCK_STATE/responses/`, copied from the scenario at setup:

- `commands`: the commands this CLI knows; anything else is
  `E_BAD_ARGS "unknown command: <name>"`, exit 2. A listed command the mock
  does not model (`resolve`, `identify`, `bootstrap`) needs a
  `<name>.json` or `<name>.envelope` reply; without one the mock exits 64.
  `scan` is modelled (see "Scan (B12)"); a `scan.envelope` still replaces
  its reply.
- `version.json`, `collections.json`: the `data` member. `default` lists the
  real CLI's command names in `version.json` `commands`; keep it in step
  with `commands`.
- `income`: one line per income folder, `<name><TAB><path under root/>`, in
  `income.yaml` order. `exists` is checked at call time, so creating or
  deleting the folder under `root/` changes it. A file with no entry gives
  `E_NO_RULES`, as the CLI does with no income folder configured.
- `cli-rules`: `0.3.0` or `0.2.1`, see above.
- `status.d/<id>.json`: one summary row per root, listed in id order. The
  real CLI sorts by sidecar path with `localeCompare`, so the order is
  unspecified and consumers must not rely on it. `--filter` follows the
  table above; a key the CLI knows but the summaries cannot answer
  (`income_folder`, `source_type`, `tier`, `virtual`, `singles`; and `id`
  under the 0.2.1 rules) makes the mock exit 64.
- `<key>.d/<id>.json` or `<key>.d/<id>.error`: the reply row, or the error
  object, for one root. The key is the command name, with a variant for
  `assign.user` (with `--collection`), `execute.dry-run`, `execute.resume`
  and `gc.dry-run`. Other `--dry-run` calls use the plain key, and `reject`
  rows then get `"dry_run": true`, as in the CLI.
- `<key>.envelope` (optional, plus `<key>.exit`): a complete stdout printed
  as is, for odd cases a test sets up itself. It skips the `.next` handling.
- `tags.d`, `tags.offline.d` and the `tag-apply.*.d` keys: see "Tag review".

Roots are named by id or by directory. A directory is resolved lexically
like the CLI's `path.resolve` (`//`, `.` and `..`, relative to the current
directory) and selects every root whose `root_path` is spelled exactly like
the result. `--batch` is read by `approve` and `reject` only, as in the CLI.

A root with no reply file gets the CLI's
`E_BAD_STATUS "cannot <command> from status <s>"` when the CLI refuses that
status for the command, as doc 03 v1.2 "Legal source statuses" has it:

| Command | Legal source status |
|---|---|
| `assign` | `new`, `resolved`, `proposed`, `approved` (0.2.1 rules: any) |
| `propose` | `resolved` |
| `approve` | `proposed` |
| `reject` | `new`, `resolved`, `proposed`, `approved` |
| `execute` | `approved` |
| `execute --resume` | `placing` |
| `gc` | `placed` (0.2.1 rules: others skipped without an error) |

`identify` is not modelled. The all-roots forms (`propose --all-resolved`,
`execute --approved`, `execute --resume` without roots, `gc --all`) select
roots in a legal status and skip the rest without an error. A root in an
accepted status with no reply file is a gap in the scenario: the mock exits
64 instead of inventing a refusal. Unknown ids and other refs get the CLI's
`E_NOT_FOUND` messages. Exit codes and `data` follow the CLI's `finish()`:
0 with rows, 1 with rows and errors, 2 with `data: null`.

A root named twice is answered once per occurrence, except by `reject`,
which skips the repeat like the CLI. The real CLI answers a repeat from the
status the first occurrence left behind (`approve` and `propose` refuse it
with `E_BAD_STATUS`, for example). Consumers should pass each id once.

A fixture directory (a scenario or a state) may hold `responses/`, `tree/`
(copied into `root/`), `delete` (paths under the state directory to remove,
starting with `responses/` or `root/`), `base` (the scenario it extends) and
`generate` (`roots <n>`). A state may also hold `retitle` (see "Tag
review"), `deferred` and `rebuilt` (see "CLI 0.5.0") and `gc`: root ids, one
per line, whose local files go the way the real gc disposes of them, before
anything else of the state is applied: every file the root's sidecar lists
is renamed into `.intake-gc-<id>/` in the root's folder (keeping its
relative path), then that folder is deleted. A file watcher sees renames at
the old paths, as with the CLI. In text fixtures `@ROOT@` becomes
`$INTAKE_MOCK_STATE/root`; in state files, and in `assign.user.d` replies,
`@COLLECTION@` becomes the call's `--collection` and `@COLLECTION_DIR@`
(used in `target_path`) the same name as the CLI's `sanitizeComponent` makes
it a folder name (`/`, `\` and `:` become `-`, control characters are
dropped, leading and trailing spaces and dots trimmed). Every `*.wav` is written as
a 0.1 s silent WAV (PCM, mono, 8 kHz, 8 bit), so foobar2000 can list the
tracks. A RIFF `LIST`/`INFO` chunk after the audio tags it with `IPRD`
(album) = its parent folder's name and `INAM` (title) = its file name without
the extension, so SimPlaylist's default header pattern puts each folder in
its own group (the five loose tracks share one). The mock refuses to
apply a state when it finds a symlink under `root/` or `responses/`.
