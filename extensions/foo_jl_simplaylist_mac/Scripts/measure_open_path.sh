#!/bin/bash
#
# measure_open_path.sh - Run the open-path timing matrix against the sandbox, through
# probe_sandbox.sh, and write the table with probe_report.py.
#
# Usage:
#   ./Scripts/measure_open_path.sh --fixtures [--dry-run] [--no-daily-ok]
#   ./Scripts/measure_open_path.sh --matrix full|hit|reduced|miss|cold-hit --label <name>
#       [--reuse-run | --component <archived .component>] [--rows <row,row>] [--no-volume] [--no-art-store]
#       [--art-fault <fault>] [--art-slots <loads>,<background>] [--flick] [--return] [--edits] [--sample-load-view]
#       [--dry-run] [--no-daily-ok]
#   ./Scripts/measure_open_path.sh --shadow --label <name> [--dry-run] [--no-daily-ok]
#   ./Scripts/measure_open_path.sh --inflight --label <name> [--dry-run] [--no-daily-ok]
#   ./Scripts/measure_open_path.sh --estimated --label <name> [--dry-run] [--no-daily-ok]
#   ./Scripts/measure_open_path.sh --knob --label <name> [--dry-run] [--no-daily-ok]
#   ./Scripts/measure_open_path.sh --listops --label <name> [--dry-run] [--no-daily-ok]
#   ./Scripts/measure_open_path.sh --background-builder --label <name> [--dry-run] [--no-daily-ok]
#   ./Scripts/measure_open_path.sh --builder-switch --label <name> [--dry-run] [--no-daily-ok]
#   ./Scripts/measure_open_path.sh --builder-inflight --label <name> [--dry-run] [--no-daily-ok]
#   ./Scripts/measure_open_path.sh --panels --layout <file> --label <name> [--add-component <name>] [--no-art-store]
#       [--hold <seconds>] [--menu-preview] [--role-steps] [--component <archived .component>] [--dry-run] [--no-daily-ok]
#   ./Scripts/measure_open_path.sh --styles --label <name> [--first-visit] [--no-art-store] [--art-slots <loads>,<background>]
#       [--component <archived .component>] [--dry-run] [--no-daily-ok]
#   ./Scripts/measure_open_path.sh --edits --bound --label <name> [--component <archived .component>] [--dry-run]
#       [--no-daily-ok]
#   ./Scripts/measure_open_path.sh --router --label <name> [--component <archived .component>] [--dry-run] [--no-daily-ok]
#   ./Scripts/measure_open_path.sh --roles --label <name> [--component <archived .component>] [--dry-run] [--no-daily-ok]
#   ./Scripts/measure_open_path.sh --browser --label <name> [--component <archived .component>] [--dry-run] [--no-daily-ok]
#   ./Scripts/measure_open_path.sh --welcome <run> --label <name> [--welcome-fault pinned|extra_write]
#       [--component <archived .component>] [--dry-run] [--no-daily-ok]
#   ./Scripts/measure_open_path.sh --browsing-hidden <run> --label <name> [--component <archived .component>] [--dry-run]
#       [--no-daily-ok]
#   ./Scripts/measure_open_path.sh --prefs --label <name> [--component <archived .component>] [--dry-run] [--no-daily-ok]
#   ./Scripts/measure_open_path.sh --group-pattern --label <name> [--component <archived .component>] [--dry-run] [--no-daily-ok]
#   ./Scripts/measure_open_path.sh --sort [--bound | --quit] [--own-window on|off] --label <name>
#       [--component <archived .component>] [--dry-run] [--no-daily-ok]
#   ./Scripts/measure_open_path.sh --shell-trial <run> --label <name> [--component <archived .component>] [--dry-run]
#       [--no-daily-ok]
#   ./Scripts/measure_open_path.sh --status --label <name> [--layout <file>] [--status-fault nocoalesce|noguard]
#       [--no-provider] [--component <archived .component>] [--dry-run] [--no-daily-ok]
#   ./Scripts/measure_open_path.sh --decorated --label <name> [--component <archived .component>] [--dry-run] [--no-daily-ok]
#   ./Scripts/measure_open_path.sh --fields --label <name> [--component <archived .component>] [--dry-run] [--no-daily-ok]
#   ./Scripts/measure_open_path.sh --search --label <name> [--component <archived .component>] [--dry-run] [--no-daily-ok]
#   ./Scripts/measure_open_path.sh --search-host [--engine own|core] [--split-local] --label <name>
#       [--component <archived .component>] [--dry-run] [--no-daily-ok]
#   ./Scripts/measure_open_path.sh --search-flow --label <name> [--rows <launch,...>] [--component <archived .component>]
#       [--dry-run] [--no-daily-ok]
#   ./Scripts/measure_open_path.sh --search-stream --label <name> [--component <archived .component>] [--dry-run]
#       [--no-daily-ok]
#   ./Scripts/measure_open_path.sh --kinds --label <name> [--component <archived .component>] [--dry-run] [--no-daily-ok]
#   ./Scripts/measure_open_path.sh --fileinfo --label <name> [--component <archived .component>] [--dry-run]
#       [--no-daily-ok]
#   ./Scripts/measure_open_path.sh --tag-edit --label <name> [--component <archived .component>] [--dry-run]
#       [--no-daily-ok]
#   ./Scripts/measure_open_path.sh --tag-links --label <name> [--component <archived .component>] [--dry-run]
#       [--no-daily-ok]
#   ./Scripts/measure_open_path.sh --notes --label <name> [--component <archived .component>] [--dry-run] [--no-daily-ok]
#
#   Every mode but --fixtures, --styles, --status, --decorated, --fields, --search, --search-host, --search-flow,
#   --search-stream, --kinds, --fileinfo, --tag-edit, --tag-links and --notes also takes --style list|rows|grid.
#
#   --fixtures     Create the 10k and 50k fixtures in one launch and move them into base. Once,
#                  before any matrix. Needs no label.
#   --shadow       The shadow check, S18's gate: one launch on a fresh run copy, which makes the fixtures and
#                  the real rows' playlists active in turn and compares detection's reads with format_title
#                  over each. See "Shadow check" in docs/OPEN_PATH_PROBE.md.
#   --inflight     The in-flight shutdown trial, S18's other gate: quits with a worker inside queryMultiParallel
#                  on the 50k fixture. A try that shows no overlap runs again, up to 3. See "In-flight
#                  shutdown" in docs/OPEN_PATH_PROBE.md.
#   --estimated    What the estimated groups around a window draw and do with a click, with detection's worker held
#                  so the window stays up, and what the correction holds when it lets go. Then a second launch that
#                  quits with the worker still held. Not a timing trial. Its PNGs show the library, and stay in the first
#                  launch's folder, out/<label>.estimated.r1.app.a<n>/. See "Estimated groups, held" in
#                  docs/OPEN_PATH_PROBE.md.
#   --knob         What a correction does while the scroller's knob is held (S23): one launch on a fresh run copy that holds
#                  a window up as --estimated does, holds the knob through the probe's stand-in for a drag, lets the worker go
#                  so the correction comes back while it's held, and lets go. Not a timing trial. See "Knob held" in
#                  docs/OPEN_PATH_PROBE.md.
#   --listops      List operations through the panel's own entry points (BT3): one launch, always on a fresh run copy, so
#                  no --reuse-run. Three scratch playlists from the 10k fixture's first tracks, in the run copy only, then
#                  clicks, keys, the queue, delete, undo and redo, drag starts and drops in a playlist, across playlists, with
#                  the source edited, tabs moved or the source removed mid-drag, and a foobar2000 locations drop; then the
#                  three removed and the queue cleared. Each step's state once settled, with no time in it. Not a timing
#                  trial: hold a label against another with probe_report.py <out> --label <name> --compare <label>. See
#                  "List operations" in docs/OPEN_PATH_PROBE.md.
#   --background-builder
#                  What the background builder (N1) costs on the whole profile: two launches on one run copy with its
#                  layout files taken out, the first on a fresh copy, so its reads are first reads, the second with the
#                  OS cache warm. Each waits for the builder's pass to end, up to 15 min, and the report adds up what it
#                  read, what that took and what it wrote. See "Background builder" in docs/OPEN_PATH_PROBE.md.
#   --builder-switch
#                  What an open costs while a build is running: a launch that warms the OS cache, then three pairs on
#                  that copy, each with no layout files, the cached playlist opening and both fixtures at their deep
#                  anchors. In one of a pair the builder builds the 10k fixture first and the 50k fixture is opened in
#                  the middle of that build; in the other there's no builder and the same open. The report holds first
#                  paint with the build against first paint without it.
#   --builder-inflight
#                  A quit while the builder is inside one of its reads: up to 3 tries, each on a fresh copy with no
#                  layout files, judged as the in-flight trial is.
#   --panels       Every panel of a layout in the real window, with what each shows at four steps: one launch on a
#                  fresh run copy that prepare-run gave --layout, and --add-component's component and --no-art-store if
#                  given, then the panels trial. glass0, glass1 and header set settings through the probe's config
#                  overlay, resize drags a column of the first visible shell panel 40 pt, and after each a line per panel
#                  and the window's image, panels-<step>.png, in the launch's folder: it shows the library. Every check of
#                  a launch applies, and its quit is checked. Not a timing trial: the run copy is marked as this label's,
#                  and no --reuse-run runs on it. See "Panels" in docs/OPEN_PATH_PROBE.md.
#                  A bound layout (Scripts/layouts/bound-pair.txt, bound-mixed.txt, bound-one.txt: placeholders for the
#                  fixtures' GUIDs, which prepare-run fills in from base) adds the bound steps after the four (W2): a
#                  scratch playlist S made active, edits, selections, an undo and a queue through the bound panels, first
#                  responder moved, two drags read back (W5), then all put back. The driver then prints the verdict, bound
#                  for bound-pair and mixed for bound-mixed (probe_report.py --bound-verdict, --mixed-verdict), and exits 2
#                  if it fails. See "Bound panels" in docs/OPEN_PATH_PROBE.md.
#                  A role layout (Scripts/layouts/role-pair.txt: jl_bind=role:browser beside role:nowplaying, W14) runs
#                  with Browsing off, as every run is pinned unless its plan says otherwise (D230): both panels must say
#                  "Browsing is off" over an empty list, and the census must read untouched. With --role-steps, after the
#                  four steps, the mode is pinned to 1, 0 and 1 again, each with browsingChanged (K4): the panels make and
#                  show Browser and Now Playing (2 new playlists, our lock on the Browser), go back to "Browsing is off",
#                  and show the same two again. That run makes two playlists, so its copy is this label's and its census
#                  reads changed. The driver prints probe_report.py --role-panels-verdict and exits 2 if it fails. See
#                  "Role panels" in docs/OPEN_PATH_PROBE.md.
#                  A pinned style layout (Scripts/layouts/styles-pinned.txt: jl_style=grid beside a plain panel, W8) adds a
#                  fifth step, global_rows, which writes display_style 1 through the overlay: the pinned panel must keep
#                  Grid at every step, the plain one List (the run-wide pin) until global_rows and Rows from it. The driver
#                  prints probe_report.py --styles-pinned-verdict and exits 2 if it fails. See "Pinned style" in
#                  docs/OPEN_PATH_PROBE.md.
#   --layout       --panels: the run copy's UI-Layout.txt, one of Scripts/layouts/. prepare-run checks it.
#   --add-component
#                  --panels: a component prepare-run clones from the daily profile into the run copy only, foo_jl_shell.
#   --hold         --panels: seconds, up to 600, the window stays up after the last step, for a capture from outside.
#                  The probe notes "# panels_hold window=<number> s=<seconds>" as it starts. Default 0.
#   --role-steps   --panels with a role layout: the role steps above (W14, K4).
#   --menu-preview --panels: after the four steps, the live style preview in a real menu (Y14): the track menu popped on
#                  the right-click path of the resize step's panel, Grid highlighted in its Display Style menu 300 ms in,
#                  the tracking cancelled 700 ms later. The probe's "# menu_preview" line says whether the panel drew
#                  while the menu tracked, came back as it was, and left the other panels alone; menu_preview-first,
#                  -tracking and -final.png land in the launch's folder. Its verdict is probe_report.py
#                  --menu-preview-verdict, and the driver exits 2 if it fails. A menu shows on screen for a second.
#   --styles       Phase 6's exit, styles switch without re-detection: settings steps that change the layout and nothing
#                  else, on the 10k and 50k fixtures at their deep anchors. A first visiting launch on a fresh run copy
#                  saves both fixtures' layout files, then one launch per fixture on that copy: a quiet trial on the other
#                  fixture, then the styles trial, which switches to this one and runs each step of STYLES_STEPS below
#                  through the probe's config overlay, or for a width step (Y10) the panel's scroll view that many points
#                  wider or narrower, or for an open step (Y11) a click on a Grid tile beside the anchor's, which opens
#                  its group under its row of tiles. Each step's line says what it cost (its classes, its opens of the
#                  list and detection jobs, tracks read, detection's events, the apply span, post to first draw and
#                  to art settled) and where it left the view, and a 2x render follows it, styles-<step>-<name>.png in the
#                  launch's folder: it shows the library. Not a timing matrix. Each launch's verdict is probe_report.py
#                  --styles-verdict, and the driver exits 2 if one fails. See "Trial kind styles" in docs/OPEN_PATH_PROBE.md.
#   --first-visit  --styles with no layout file, as the miss matrix: before each launch the copy loses the files in
#                  simplaylist_layout/, so the styles trial's switch is a first visit, whose detection job is the only one
#                  the whole trial may have. Its launches' rows are first-10k and first-50k, the others' styles-10k and
#                  styles-50k, so the two can share a label; a label of its own reads more easily. With --no-art-store each
#                  styles launch's copy loses simplaylist_layout/art first, so the covers its Grid steps show are fetched
#                  again (G1's cold Grid), and the first visiting launch keeps its own.
#   --matrix       Which rows. See docs/OPEN_PATH_PROBE.md for what each one is for.
#                    full     10k and 50k at none, mid and deep, and three real playlists at
#                             their saved positions. Each sample is two launches on one fresh
#                             run copy: OS-cold, then app-cold (D28).
#                    hit      10k and 50k at deep, and the cached playlist. One launch per sample
#                             on one run copy, after a launch that visits them all, which saves
#                             their layouts. The label says hit, so a miss is flagged.
#                    reduced  The same way, with 50k at none as well.
#                    miss     10k and 50k at deep. A launch that visits them both warms the OS cache, then
#                             before each sample, with the process down, the run copy loses the files in
#                             simplaylist_layout/, so its cold trial and first visit are app-cold misses at
#                             that anchor. Its anchors, migrations and art store stay. Three per fixture.
#                    cold-hit 10k and 50k at deep, and the cached playlist: a saved layout opened with a cold OS
#                             cache, for N2's condition. Each sample takes a fresh run copy, a launch that visits
#                             the target at its anchor until its layout is saved, then with the process down the
#                             run copy replaced by a fresh clone of itself (probe_sandbox.sh reclone), so every file
#                             in it is new to the OS cache as a fresh clone of base is. Then an OS-cold launch and
#                             an app-cold one on that copy, each the cold trial alone, each expecting a hit. Three
#                             launches per sample. Takes none of the options that change a sample's copy or add
#                             trials, and no --reuse-run.
#   --label        Names this run: its folders are out/<label>.<row>.r<n>.<phase>.a<attempt>/,
#                  its report out/<label>.report.md. Rerun with the same label to finish what's
#                  missing. Letters, digits, '_' and '-'.
#   --reuse-run    Use the run copy as it is: no reset and no first visiting launch, one launch
#                  per sample, app-cold rows only. Refuses if there's no run copy. Its launches record the
#                  build the copy's last reset put in, an archived one too, or unknown from a reset before
#                  resets noted it.
#   --component    Every reset of this run puts this archived probe build in the run copy, instead of the tree's
#                  build/probe: a .component in components/ under the probe root, from build_probe.sh --archive. For
#                  an old build against the tip, label against label. Not with --reuse-run, which has no reset. The
#                  report says which build each label ran. A build from before a trial kind has no such trial: see
#                  "An old build" in docs/OPEN_PATH_PROBE.md.
#   --rows         Only these rows of the matrix. For a control build, or to rerun an outlier
#                  under a new label.
#   --no-volume    The second process can't reach the music volume: its run copy loses the host's
#                  bookmark rows before every launch. Against a normal label on the same commit, the
#                  difference is the remote share. Give it its own label. The real mount and the
#                  daily profile stay as they are. See "Volume cut" in docs/OPEN_PATH_PROBE.md.
#   --no-art-store The run copy loses simplaylist_layout/art before every sample, so the rows are the
#                  store-empty ones, with layouts still hitting. Give it its own label. With --panels, before its launch;
#                  with --styles, before each styles launch.
#   --art-fault    What a fetch does in the samples, not in a first visiting launch. A comma list of
#                  delay_ms=<n>, answer=io|noart|hang and recheck=false. See "Art store" in
#                  docs/OPEN_PATH_PROBE.md.
#   --art-slots    <loads>,<background>: how many cover loads go out at once, and how many background loads (keys no
#                  panel has in view) hold further overscan back (G1), for every launch of the run, its first visiting
#                  one too: the plans' art_slots. Whole
#                  numbers, 1 <= background <= loads <= 16. Without it the build's own slots run. With --matrix or
#                  --styles. For an A/B of slots on one build: give each arm its own label. See "Art store" in
#                  docs/OPEN_PATH_PROBE.md.
#   --flick        On an app-cold launch of a fixture row, a flick trial follows the last revisit: the
#                  list scrolls by steps from where it is, and the report says what art did. See
#                  "Flick" in docs/OPEN_PATH_PROBE.md.
#   --return       On an app-cold launch of a fixture row, a return trial follows the last revisit: the list
#                  goes to rows nothing has asked for, leaves before their covers come, and comes back, and the
#                  report says what's on the layer. Needs --no-art-store, which is what keeps those covers new in
#                  a rerun on the same copy. Adds delay_ms=1000 to --art-fault unless it has a delay. Not with
#                  --flick, which would start from where this ends, or --no-volume. See "Art after a return" in
#                  docs/OPEN_PATH_PROBE.md.
#   --edits        On an app-cold launch of a fixture row, an edits trial follows the last revisit: in the run copy
#                  only, a track added at the end and removed, one added in the middle and removed, and a tag-style
#                  update of the track at the top of the view through dispatch_refresh, which writes no file. Then a full
#                  replace, the whole list for the other fixture's tracks, and the list put back as it was. The report
#                  says what each took on main from the edit to the next draw, whether the whole list was read, and for
#                  the replace when the rows in view were grouped against D11's 50 ms. Not with --flick or --return, which
#                  start from the anchor too. A probe from before the edits trial (S20) can't run it. See "Edits on a
#                  large list" in docs/OPEN_PATH_PROBE.md.
#   --bound        With --edits and a label, and nothing else (W2): one launch on a fresh run copy with
#                  Scripts/layouts/bound-one.txt, one panel bound to the 10k fixture, and the 50k fixture active. X1's full
#                  replace and its put back run on the 10k fixture by GUID, then the same through playlist_update_content
#                  and with as many tracks as it has, each put back. The verdict is probe_report.py --bound-edits-verdict:
#                  the panel showed the 10k fixture throughout with the 50k fixture active, the replace held X1's rule
#                  (judged), the other two are reported, and every put back left the list as it was. Exits 2 if it fails.
#                  See "Bound panels" in docs/OPEN_PATH_PROBE.md.
#   --router       The play router with no playback (W12): one launch on a fresh run copy with the 10k fixture active, whose
#                  plan pins jl.browsing.enabled to 1 (pin_settings; every other plan leaves the probe's pin at 0, D230). The
#                  router trial makes Browser and Now Playing (ensure), fills the Browser (show), forks it into Now Playing
#                  through the router's own lock (K2: the lock's execute_default_action, never the core's default action, and
#                  the start a recorder), checks Show's and the fork's undo points, Cmd+Z in a panel showing the Browser
#                  (K18), from W16 Option+Return's Show in Browser through a panel showing the fixture (its selection into
#                  the Browser, one undo point, the Browser not made active, no main-menu item on the key), the Finder-open
#                  policy against both (gated from W13: it keeps off the role playlists; on W12's
#                  archive it acts, the negative control), the queue verbs and mode 0, then removes what it made. From W15 a
#                  second launch on its own fresh copy with Scripts/layouts/role-trio.txt (since S21, U2-2: role-pair's
#                  two role panels and a plain one): its role panels make Browser and Now Playing, then Return and Space
#                  in the Browser panel play through SimPlaylist's own fork (recorded), Cmd+Z and Cmd+Shift+Z go back and
#                  forth in each panel, Q queues by handle, and Option+Return in the plain panel shows in the Browser. S21
#                  splits Option+Return: launch 1 has no Browser panel in view, so there it is taken and shows nothing.
#                  From S43's K1 Backspace in the plain panel removes and Cmd+Z gives back, and in launch 2 no key takes a track out of
#                  the Browser and a drop between the two panels copies either way. The run copy keeps the
#                  owner keys, so the copy is this label's and no --reuse-run runs on it; its census reads changed. The
#                  verdict is probe_report.py --router-verdict on each launch, and the driver exits 2 if either fails. A
#                  label, --component, --dry-run and --no-daily-ok, nothing else. See "Router" in docs/OPEN_PATH_PROBE.md.
#   --roles        The router's role playlists across a restart (W13), with no playback: two launches on one run copy, the
#                  first on a fresh one, each with the 10k fixture active and jl.browsing.enabled pinned to 1, then a third on a
#                  fresh copy with Browsing off (W14). Part 1 makes
#                  Browser and Now Playing, a copy of the Browser as a user's duplicate is made, removes the Browser and
#                  restores it from the recycler (K3's re-link), and quits with all of it in the copy. Part 2 checks what
#                  the router's startup scan found, K3's copy made with Browsing off (no re-link, a new Browser on the next
#                  Show), K15's Finder rule (a tagged copy keeps the Finder-open override, the Browser doesn't), and
#                  removes what the trial made; from W14 it runs with role-pair.txt, and its role panels must show what the
#                  startup scan found. Launch 3, on a fresh copy with role-pair.txt and Browsing off, is the panels trial:
#                  both panels say "Browsing is off" and the census reads untouched. The run copy keeps the owner keys, so
#                  it is this label's and no --reuse-run runs on it. The verdict is probe_report.py --roles-verdict on the
#                  three launches, with the census between the first two, and the driver exits 2 if it fails. A failed
#                  launch of the pair runs both again; a failed launch 3 runs again on its own. A label,
#                  --component, --dry-run and --no-daily-ok, nothing else. See "Roles" in docs/OPEN_PATH_PROBE.md.
#   --browser      The Browser's replace and a 200k Browser, measured (W18), with no playback: three launches, each on a
#                  fresh run copy with Scripts/layouts/roles-browser.txt (one role:browser panel) and the 10k fixture
#                  active, jl.browsing.enabled pinned to 1. Each makes the same Shows through the play router into the
#                  Browser, timed as X1's full replace: the 50k fixture with its tags unread (cold, reported), the 10k over
#                  it and the 50k over a 10k (each judged as X1, D11's 50 ms), a same-count Show (reported) and its undo
#                  and redo with the band read after each (W18b), and the 50k
#                  fixture's tracks four times over, the scratch 200k Browser; then the flick trial on that Browser, the fork
#                  at 200k through the router's lock (the start a recorder), and the cleanup. The run copy keeps the owner
#                  keys, so it is this label's and no --reuse-run runs on it. The verdict is probe_report.py
#                  --browser-verdict on each launch, against p7-design section 6's targets, and the driver exits 2 if one
#                  fails. A label, --component, --dry-run and --no-daily-ok, nothing else. See "Browser replace and the
#                  200k Browser" in docs/OPEN_PATH_PROBE.md.
#   --welcome      The welcome sheet driven in the sandbox (Z6), with no playback: three launches on one fresh run copy. Launch
#                  0 primes it (smoke, the sheet pinned answered, so the first-launch migrations come before the judged
#                  launch); prepare-run --unanswered takes welcome_seen out of it; launch 1 has the welcome trial with
#                  welcome_seen unpinned, which waits for the sheet, draws it into welcome-<action>.png, sets its controls
#                  relative to what the copy's real store holds (base: List, Normal) and answers it; launch 2 has smoke
#                  with it still unpinned (plus listops in skip and done). After launches 0 and 2 the driver runs
#                  probe_sandbox.sh smoke-check. The sheet asks only about the look (P9-2): no run writes Browsing's
#                  switch. The panels preview each change live (D310): a run that changes a control has them draw it
#                  before the answer with nothing written. The run, and what launch 1 must write:
#                    skip             another style and row size previewed, Escape: only welcome_seen, the panel back
#                                     as it was
#                    done             Return with nothing changed, nothing previewed: only welcome_seen
#                    style            another style and row size (Rows and Large on base) previewed, Return:
#                                     display_style, display_size and welcome_seen, kept with nothing drawn again and no
#                                     detection job
#                    quit             another style previewed, then the quit with the sheet up: nothing, the preview
#                                     reverted; launch 2 shows it again and its quit closes it again
#                    pair             welcome-pair.txt, two panels: one sheet, another style previewed on both, Escape:
#                                     only welcome_seen, both back as they were
#                    mode-one         prepare-run --seed-browsing 1 before launch 0, the switch unpinned in launches 1 and
#                                     2, another style previewed, Return: display_style and welcome_seen, never the
#                                     switch, which the store still holds at 1 and the router reads as off
#                  Every run keeps Browsing off (pinned to 0, or in mode-one left to a store this build never reads), and its
#                  verdict holds the router's lock and property marks at 0 (L2), jl.browsing.enabled as the store held it
#                  at the trial's start, and no jl: census delta. The copy is the label's: no --reuse-run runs on it. The
#                  verdict is probe_report.py --welcome-verdict on the three launches, and the driver exits 2 if it fails.
#                  A label, --welcome-fault, --component, --dry-run and --no-daily-ok, nothing else. See "Welcome trial" in
#                  docs/OPEN_PATH_PROBE.md.
#   --browsing-hidden
#                  Browsing can't be turned on (P9-1, D250, N11, N16), with no playback: one launch on a fresh run copy with
#                  Scripts/layouts/browsing-hidden.txt (a plain panel beside role:browser and role:nowplaying), the 10k
#                  fixture active, and pin_settings {"jl.browsing.enabled": null}, so no pin holds the switch. The run says
#                  what prepare-run seeds and whether the plan has the probe-only browsing_offered:
#                    legacy           --seed-legacy-browsing 1 (the old key, jl.browsing.mode): it doesn't count
#                    new              --seed-browsing 1: a build that doesn't offer Browsing (2.0) doesn't count it
#                                     either; one that does (2.1 on, U2-2) reads it, so there it is a negative
#                                     control too and must fail
#                    offered-legacy   the old key at 1 with browsing_offered: still off
#                    offered-new      the switch at 1 with browsing_offered: the negative control, which reads 1, turns
#                                     Browsing on and must fail the verdict (the driver exits 2)
#                  The browsing_hidden trial reads the switch as the store holds it and as the router reads it, the role
#                  bands, Show in Browser's menu item and Option+Return through the plain panel (K2's recorder). The verdict
#                  is probe_report.py --browsing-hidden-verdict: read 0, Browsing off, both bands browsing_off with no
#                  button, no Show item, Option+Return played, nothing made, locked or marked, the census untouched, nothing
#                  played. The copy is the label's: no --reuse-run runs on it. A run, a label, --component, --dry-run and
#                  --no-daily-ok, nothing else. See "Browsing hidden" in docs/OPEN_PATH_PROBE.md.
#   --prefs        The Preferences pages in cards (P9-4, P9-D7, P9-D8, N14), with no playback: one launch on a fresh run
#                  copy with the 10k fixture active. Once the launch has settled (no panel's work out, no host note
#                  waiting, the panel quiet: D309), the prefs trial opens SimPlaylist's, the Behavior, the Custom Columns
#                  and the Columns page in borderless windows off screen, makes the header pattern field and Behavior's
#                  library sort field first responder and lets them go, and takes each page's layout report and its
#                  renders, prefs-main-light.png and -dark.png, prefs-behavior-light.png and -dark.png,
#                  prefs-columns-light.png and prefs-columns-page-light.png and -dark.png in the launch's folder: they
#                  show the clone's playlist names, so they stay there.
#                  Before the pages go, Try JL Shell (P9-10): the card as it opened, then laid out through the controller's
#                  probe override in each of the probe's cases (every mode of the shell trial, LayoutChanged included, and
#                  the notes the page's own switch or restore leaves, RecordNotRemoved included), each with its layout
#                  report and prefs-shell-<case>-light.png and -dark.png (they show the profile's path), then back as it
#                  opened; then (P10-2) the header pattern field focused and SimPlaylist's window widened to 3 and 4 columns
#                  and back to 2, each step with its layout report, prefs-cols3-light.png and prefs-cols4-light.png (they
#                  show the clone's playlist names), then the field let go. Then, through the probe's config overlay, it sets every control of core/simplaylist/PrefsControls.h to
#                  another value and back by its own action (all but sort_library_selection, which sorts the library
#                  selection playlist), ticks and unticks "Use different pattern for the group" (P9-6), and sets Header
#                  display to Inline and back. The verdict is probe_report.py --prefs-verdict: the launch settled before
#                  the count, opening wrote nothing (the fields' end of editing included) and the census reads
#                  untouched; the four pages lay out with no overlap, nothing outside a card or the page and no text cut; the renders are there; the card opens as its inputs
#                  give, is clean in every case with its row and gate as its inputs give and both renders, and goes back
#                  as it opened; the page shows 3 and 4 columns as wide as they are and clean, the same views moved and
#                  back where they were, the field keeping its editor, a shorter page from its top; jl_dependency's keys (names and values) and install folder (entries by name and size)
#                  are as before the open; each control wrote
#                  exactly its key (Album Art's size also group_column_width when the fit changed it); the tick stored the
#                  group pattern on and the panels detected again, the untick stored it off with the pattern kept; Inline
#                  showed Album spacing and back Group header spacing; nothing played. The copy is the label's: no
#                  --reuse-run runs on it. A label, --component, --dry-run and --no-daily-ok, nothing else. See
#                  "Preferences" in docs/OPEN_PATH_PROBE.md.
#   --group-pattern
#                  A group pattern decides where groups break (P9-5, N6), with no playback: two launches on one run copy,
#                  the first fresh, each with the 10k fixture active. First Scripts/fixtures/make_group_fixture.py makes
#                  the fixture under the probe root, once (never written after): a silent WAV and three cue sheets with no
#                  personal data. Launch 1's group_pattern trial loads them, split, next, tagged, into a scratch playlist,
#                  checks their tags, and through the probe's config overlay installs its own preset with the group
#                  pattern off and on, in List, Rows and Grid; then the invariant on the 10k and 50k fixtures through
#                  detection itself (A's starts are B's, B's headers its first tracks'); then B through the overlay and both
#                  fixtures opened under it, so their layout files are written under B's key. Launch 2's plan pins B
#                  (group_preset: invariant): a cold 10k and a switch to 50k must hit those files, then an edits trial on
#                  10k and the shadow check on both. The verdict is probe_report.py --group-pattern-verdict: N6's gate on
#                  split and next (off 0,2,4,6; on 0,6) in each style, or the fixture unsupported and the gate on the
#                  invariant alone; the invariant on both; the hits; the edits with no flag, put back; shadow keys equal;
#                  nothing played.
#                  The copy is the label's: no --reuse-run runs on it. A label, --component, --dry-run and --no-daily-ok,
#                  nothing else. See "Group pattern" in docs/OPEN_PATH_PROBE.md.
#   --sort         A click on a column header sorts the playlist and Cmd+Z undoes it (P9-7, N3, N13, N14), with no playback:
#                  one launch on a fresh run copy with the 10k fixture active. The sort trial (variant main) opens the 10k
#                  and 50k fixtures and a 200k scratch playlist (the 50k fixture's tracks four times over, made and removed in
#                  the run copy only), scrolls each to three quarters of its tracks, and sorts it by a real click on its
#                  title column's cell (artist, else the first that can sort), clicks again, undoes both with Cmd+Z, sorts by
#                  the header menu's Sort Descending and undoes it with Undo Sort; on 10k a click on Playing and a double
#                  click; on 200k a probe lock against reordering and a click under it, and a click with one track added
#                  right after it. The verdict is probe_report.py --sort-verdict: each sort verified in its direction by the
#                  host's own sort, each undo back to the order before, the mark and the chevron where they should be, the
#                  menu's items, the lock refusing with the undo history as it was, the change dropped, Playing doing
#                  nothing and the double click sorting once, the lists back as they started, the scratch playlist gone,
#                  nothing played and the Finder policy idle. The main-thread numbers (sort_snapshot, sort_apply,
#                  sort_reorder, sort_flush, the longest gap while an order was out), sort_order off main, groups before and
#                  after, the first grouped paint and the stale header draws are reported, not gated; the 200k ones are on
#                  repeated items, so its cold reads undercount. The copy is the label's: no --reuse-run runs on it. See
#                  "Header sort" in docs/OPEN_PATH_PROBE.md.
#   --sort --bound One launch with Scripts/layouts/bound-pair.txt and the 10k fixture active: the panel bound to the 50k fixture
#                  sorts it by its own header, and its Cmd+Z undoes it, while the 10k fixture stays as it was and active.
#                  probe_report.py --sort-bound-verdict.
#   --sort --quit  Two launches on one run copy: the first makes and opens the 200k scratch playlist, waits for the art loads
#                  and rechecks out to end (P9-F2), clicks its header and quits as soon as the sort's work is in the host (N3),
#                  checked as an in-flight quit is (quit-check); the second runs smoke, then reads the scratch playlist's
#                  order and removes it. probe_report.py --sort-quit-verdict: no art out at the click, the sort's work ended
#                  at the quit's abort, the quit's wait for workers under 1000 ms with none left in it, and the playlist's
#                  order the same after the quit.
#   --sort --own-window on|off
#                  P9-8's A/B (N15): the plan's probe-only "own_window", true or false. off leaves a header sort and its undo
#                  as P9-7 built them, the old groups up until validation; on is the shipped behaviour, a window with the new
#                  groups at once (also what a plan without the field gets). Run the arms ABBA, each under its own label, and
#                  hold them with probe_report.py --sort-ab <launch folder>...: each sort and undo step's stale header draws
#                  and how long they lasted, the first grouped paint, the row on top kept and the own windows, by arm.
#   --shell-trial  The shell trial's switch and restore in the real host (P9-9, N7, N14), with no playback: one fresh run copy
#                  that prepare-run --add-component foo_jl_shell gives JL Shell (the daily install's, into the run copy
#                  only), with its own classic layout, over two or three launches, one shell_trial action each. The probe
#                  writes the copy's UI-Layout.txt and simplaylist_shell/ through Core/ShellTrialFiles, as the Try JL Shell
#                  card will, and never restarts: the restart is only counted (P9-D19, N14). Every launch's prefs-diff takes
#                  --allow-added-tabs and --fail-removed (N14), and its census and manifest-diff apply as ever: the copy's
#                  layout and the trial's files by hash, the daily UI-Layout.txt and user-components untouched. The run:
#                    main             launch 1 switch, then a normal quit (R2: the file the switch wrote survives it, and the
#                                     saved copy is the layout before the run); launch 2 back, with SimPlaylist hosted by the
#                                     shell (host=1 slot=page); launch 3 mode, then listops on the 10k fixture and smoke
#                                     (smoke-check after it): the layout byte for byte as before the run, mode ready, the
#                                     panels as in launch 1, the census untouched
#                    edited           main, with Scripts/layouts/shell-trial-edited.txt written over the copy's layout between
#                                     launches 1 and 2 (prepare-run --layout): Back keeps it as UI-Layout.shell-edited.txt
#                    after_saved, after_state, after_layout
#                                     launch 1 switch, stopped at that point by an exit there (70, as a crash), which wait
#                                     takes with --fault-exit; launch 2 mode: ready with the layout as before, own_layout
#                                     (the switch never wrote it), in_shell with the shell showing
#                    corrupt_saved    launch 1 switch; launch 2 back with one byte of the saved copy flipped: refused, the
#                                     file unchanged; launch 3 mode: backup_damaged
#                    back_after_edited_copy
#                                     launch 1 switch; edited's edit between launches 1 and 2; launch 2 back, stopped once
#                                     the edit's copy is written, the layout not yet restored (N7); launch 3 back: it reads
#                                     in_shell_edited with the edit in place and its copy kept, then runs to its end
#                    back_after_restore
#                                     launch 1 switch; launch 2 back, stopped once the layout is restored (N7); launch 3
#                                     mode: own_layout with the layout as before
#                    skip_restore     main with a Back that writes nothing and says done: the negative control, whose verdict
#                                     must fail (the driver exits 2)
#                  The verdict is probe_report.py --shell-trial-verdict on the run's launches, and the driver exits 2 if it
#                  fails. In a run whose launch 1 is a whole switch, probe_report.py --shell-trial-r2 then says what the
#                  launches show of R2: only when launch 1's switch is shown to have written the line (its line read it
#                  back and the census after launch 1 holds its files) and the layout its quit left for launch 2 is
#                  another does the driver say R2 doesn't hold: P9-10 doesn't start (p9-design P9-9, the stop condition).
#                  Otherwise a failed run says R2 was not measured, and why. The copy is the label's: no --reuse-run runs
#                  on it. A run, a label,
#                  --component, --dry-run and --no-daily-ok, nothing else. See "Shell trial" in docs/OPEN_PATH_PROBE.md.
#   --status       The status line host (p9s-design S6, with C4, C5 and C8), with no playback: one launch on a fresh run copy
#                  with the 10k fixture active and the probe's own status provider registered (probe_sandbox.sh launch
#                  --status). The status trial waits for the launch to settle, shows a line ("Probe 3/10") and reads where
#                  the pill went and that nothing under it moved, fires the provider's callback at 50 Hz for 3 s and counts
#                  the host's reads, the pill's draws and the list's draws under the pill, hit-tests the pill and a corner of
#                  its frame, sends it a wheel event, opens its popover as VoiceOver presses it and changes an item while it
#                  is open, hides the line while it is open and closes it, hides the line, takes status-aqua.png,
#                  status-dark.png, status-glass.png and status-popover.png in the launch's folder (they show the list:
#                  look, don't publish), switches to the 50k fixture and back, and last stops the host as the quit does
#                  while the run loop still runs and fires the provider's saved callback 20 times (C4). The verdict is
#                  probe_report.py --status-verdict: one provider, enumerated once after the first draw and asked nothing
#                  before it; the pill shown with nothing moved; the storm's reads at most one per 250 ms and one more, the
#                  pill's draws at most its reads and one more, no list draw under the pill and no provider call off main;
#                  the hit tests, the wheel reaching the list's scroll handling (and scrolling it, judged only with the
#                  display on: sandbox runs may find it off, P9S-G) and the drag types; the popover's rows read again,
#                  stale on a hide, gone on close; the images (the window's own with the display on, drawn again from the
#                  panel with it off); no provider call and no pill draw after the stop, unregistered once at exit, the
#                  real quit's own stop counted after the trial's; the launch quit clean; nothing played. The copy is the
#                  label's: no --reuse-run runs on it. See "Status line" in docs/OPEN_PATH_PROBE.md.
#   --status --layout <file>
#                  The panel rule (D6) on Scripts/layouts/status-panels.txt (a jl_chrome=none panel, one bound to the 10k
#                  fixture, one to the 50k fixture): a scratch playlist active (the pill on a bound panel, the fallback),
#                  then the 50k fixture (its panel), then the 10k fixture (its panel), never the chrome-none panel, one pill
#                  at a time and every scroll frame unmoved; the active playlist put back and the scratch playlist removed.
#                  Or on Scripts/layouts/bound-mixed.txt (a plain panel and one bound to the 10k fixture): the plain panel
#                  keeps the pill, then C3's step: its popover open and its root hidden, so within one hop the popover is
#                  closed and the pill on the bound panel, and back on the plain panel once it shows again.
#   --status-fault The status trial's negative controls, each a probe-only plan field that must fail exactly its own
#                  checks (probe_report.py's STATUS_FAULT_FAILS, the one place they are kept): nocoalesce reads every change
#                  at once, so the storm's reads break their bound, and only the storm fails (not with --layout); noguard
#                  stops the host without its guard, so the late callbacks reach the provider (C4): only the stop while the
#                  run loop runs and the at-exit check fail, never the real quit's own stop. Exactly that set is a pass of
#                  the control: "Status line (fault <name>): control ok, failed as expected: <checks>", exit 0. Any other
#                  set (one missing, or one more) prints "fail: control wrong: " and the difference, and exits 2.
#   --no-provider  The status trial with no provider registered: nothing is added to the panel, no hop is queued on any
#                  hook, no line is read (D3, C7). Not with --layout or --status-fault.
#   --decorated    A decorator provider's row icons where each style draws them (p9s-design S7 G1, S8 G2, C9), with no
#                  playback: one launch on a fresh run copy with the 10k fixture active and the probe's own decorator
#                  registered (probe_sandbox.sh launch --decorator), which tints and marks every track and badges every
#                  group. Once the launch has settled, three steps through the config overlay: List (display_style 0), the
#                  control, then Rows with light headers (display_style 1), then List with header style 3, the header under
#                  the cover (header_display_style 3). Each waits for its style, its decorations in view and a draw that has
#                  stood, then renders what's in view and reads each track row wholly in it: List's gutter column, or Rows'
#                  slot just left of the length's gap, must not be one colour where the row has an icon, and must be where
#                  it has none. The render's draw is watched for the groups it asks to be prepared: in the header style 3
#                  step exactly the detected groups the rows in view and 32 rows each way meet, and each group in view has
#                  its badge. decorated-list.png, decorated-rows.png and decorated-list3.png land in the launch's folder
#                  (they show the list: look, don't publish). The verdict is probe_report.py --decorated-verdict: the
#                  provider registered and the 16 pt gutter taken, every step in its style and settled, every track row in
#                  view with its icon drawn in each step, groups asked for only where visible in the header style 3 step,
#                  the launch quit clean. A label, --component, --dry-run and --no-daily-ok, nothing else. See "Decorated
#                  rows" in docs/OPEN_PATH_PROBE.md.
#   --fields       What a component's title-formatting field refresh costs SimPlaylist, as Intake refreshes its fields
#                  (P9S-F), and C10, with no playback: one launch on a fresh run copy with the 10k fixture active and the
#                  probe's own field provider registered (probe_sandbox.sh launch --fields), which answers %spl_probe_field%
#                  from values the trial sets. The trial makes the 10k fixture active, installs a group header with the
#                  field in it through the config overlay, and waits for the launch to settle. Then rounds at least 1 s apart,
#                  each giving K rows a new value and calling dispatch_refresh for those tracks alone, on main, as Intake
#                  does: K 1, 50, 256, 257 and 2000 from the top row in view, 50 to 2000 spread over the list too, and all
#                  10,000; then a storm of 10 rounds of 100 scattered rows, one a second. Each round's line has the main
#                  thread's time in SimPlaylist (its callback, the flush, the lookup's answer, a job's landing), the lookup
#                  off main, what was read again (an inline span, a span off main, a window, a validation) and how many
#                  tracks, and the time from the refresh to the headers in the view's model showing the value. Then C10: the
#                  50k fixture active, 16 rows of the 10k fixture given a value (the 50k fixture holds them too), the 10k
#                  fixture active again: whether its cache entry was clean or validated, and whether its headers show the
#                  value. The verdict is probe_report.py --fields-verdict, correctness only: every round's and C10's
#                  headers showed the value within the cap, nothing of SimPlaylist's main-thread work marked off main, the
#                  launch quit clean, nothing played. The numbers are in the report's "Fields refresh" section, never
#                  judged. Nothing in it waits on a draw, a window capture or an animation, so the display may be off. The
#                  copy is the label's: no --reuse-run runs on it. A label, --component, --dry-run and --no-daily-ok,
#                  nothing else. See "Fields refresh" in docs/OPEN_PATH_PROBE.md.
#   --search       U1-0, the search census and what a keystroke costs (docs/design/2026-11-17-unified-search.md,
#                  sections 5.2 and 6): four launches on one copy with the 10k fixture active, the first three as a
#                  cold-hit sample's. A quiet first launch on a fresh copy, a fresh clone of it (reclone), the OS-cold
#                  search launch on the clone, then the app-cold one. Each search launch takes the census (which search
#                  services the core has, the library's state, and Shape U's snapshot on main, timed whole: the library's
#                  items and the playlists' union), builds Shape U's custom index over that snapshot on main in one go
#                  (cold, then warm), the launch's first search on it, then again on main in slices (create_index over no
#                  tracks, add_tracks 4096 tracks a run-loop turn) and a first search on that; a custom index over each
#                  fixture's tracks on main, then each fixture's playlist index, the library index, every playlist's
#                  (Shape P) and plan B's test_multi over the snapshot. Every custom index is made and let go on main:
#                  on the Mac core 2.26 create_index bugchecks off main. It measures flag_sort against a sort by the
#                  library selection pattern on the two fixtures' custom indexes; types 12 seeded picks' text a character
#                  every 80 ms into each, aborting the keystroke before, a full pass and a narrowing one (the OS-cold
#                  launch the full pass first, the app-cold one the narrowing pass first); then the fixed queries, the
#                  bare-word rule, quoting through an album query, whether a custom index sees a tag edit, and how soon
#                  an abort lands. The fourth, the off-main launch, last on the same clone: create_index over no tracks
#                  on main, add_tracks off main 4096 at a time, one search off main, the release on main, each step's
#                  begin line written before it runs. A crash there is its answer: wait takes --crash-ok, the launch is
#                  never retried, the run doesn't fail for it, and the driver names the step it crashed in and the crash
#                  report. Custom indexes only, no playlist or config write; the tag-edit check hints one location
#                  nowhere into the copy's metadb. Only the lengths of the text typed and the picks' numbers reach the
#                  events, never the text nor a hash of it. The report is probe_report.py --search-report over the two
#                  search launches, with --search-offmain over the off-main one's folder, written to <label>.search.md
#                  beside the label's report, its exit verdicts printed. The copy is the label's: no --reuse-run runs
#                  on it. A label, --component, --dry-run and --no-daily-ok, nothing else. See "Search trial" in
#                  docs/OPEN_PATH_PROBE.md.
#   --search-host  U1-4, the source host driven through Local and the probe's fake sources (docs/design/
#                  2026-11-17-unified-search.md, 5.5 and section 6): one launch on a fresh copy with the 10k fixture
#                  active, the engine pinned (own unless --engine says core: search_engine 1 or 0, and the same in the
#                  trial's plan) and the three fake sources registered (probe_sandbox.sh launch --fake-source 1). The
#                  trial opens one host session, as a jl_search element would, lets Local build its corpus, types the
#                  search trial's picks through the host a character every 80 ms, then a cancel storm (300 keys 2 ms
#                  apart, one fake a racy provider), a flood past the limit, a hang to the 15 s deadline and two throws
#                  (C++ and Objective-C). Nothing is written to the profile. The verdict is probe_report.py
#                  --search-host-verdict over the launch's folder, Local judged by the pinned engine's rule (own: every
#                  key's p95 under 30 ms; core: each pick's last key's p95 under 600 ms, the debounce included). With
#                  --split-local (U3-1 P6) search_split_local is pinned 1 too, in the overlay and the trial's plan:
#                  Local is two sources, Library and Elsewhere, and each one's keys are judged by that rule, told apart
#                  by source=. The copy is the label's: no --reuse-run runs on it. A label, --engine, --split-local,
#                  --component, --dry-run and --no-daily-ok, nothing else. See "Search host trial" in
#                  docs/OPEN_PATH_PROBE.md.
#   --search-flow  U2-1, the jl_search element typed into through its field and Return pressed (docs/design/
#                  2026-11-17-unified-search.md, U2): seven launches, each on a fresh copy with the 10k fixture active and
#                  the own engine pinned (search_engine 1). Launch 1, Scripts/layouts/search-browser.txt with Browsing
#                  pinned on: the strip's counts against the index's, the result sections (U3-1 P3) and their PNGs,
#                  focus and the cover, Shows into the Browser, Cmd+Z, Backspace in the Browser back to the results (S43),
#                  its tracks' artist and album links (S43, K6), an empty Return, Return in the Browser (recorded, nothing plays) and a drag. Launch 2, the same
#                  layout with Browsing pinned off: typing, then Return says Browsing isn't available and writes nothing. Launch 3, search-split.txt (jl_browser=none beside a
#                  role:browser panel) with Browsing on, the steps of launch 1. Launch 4, search-browser.txt with
#                  Browsing on and search_split_local pinned 1 (U3-1 P6): each pick's Library and Elsewhere lines against
#                  the index's hits split by Local's rule, each source's Show all, the strip's menu, a navigation to an
#                  album. Launch 5,
#                  search-browser.txt with Browsing on and search_mode pinned 1 (S43, Instant): texts that fill the
#                  Browser as they are typed, and ones that must not; what a Show near the ceiling costs. Every other
#                  launch has search_mode 0. Launch 6, search-plain.txt (jl_search beside a plain panel) with Browsing on:
#                  the plain panel's links (K6), nothing typed. Launch 7,
#                  search-shell.txt (jl_search and a playlist panel as JL Shell pages; prepare-run --add-component
#                  foo_jl_shell gives the run copy the daily install's) with Browsing on, in the store too, where the shell
#                  reads it: one pick, its sections, search-shell.png and a link from the shell's Playlist page.
#                  Only the run copy's playlists are written. Each verdict is probe_report.py --search-flow-verdict over
#                  its launch's folder. --rows runs some of the launches: search_flow, _off, _split, _splitlocal,
#                  _instant, _plain and _shell, in that order above. The copy is the label's: no --reuse-run runs on it.
#                  A label, --rows, --component, --dry-run and --no-daily-ok, nothing else. See "Search flow trial" in docs/OPEN_PATH_PROBE.md.
#   --search-stream
#                  U3-2, the result sections while sources stream (docs/design/2026-11-17-unified-search.md, U3-2): one
#                  launch on a fresh copy with Scripts/layouts/search-browser.txt, the 10k fixture active, Browsing
#                  pinned on, the own engine and Preview pinned (search_engine 1, search_mode 0), and the three fake
#                  sources of the stream spec (probe_sandbox.sh launch --fake-source stream): one with albums, one
#                  Enter-only, one Single with a 400 ms debounce. The search_flow trial's stream steps: pages every 50,
#                  200 and 1000 ms, a cancel mid-stream, an error after a page, a source that ends part-filled before
#                  and after a later one's first page, Return with an Enter-only source. At every redraw each drawn
#                  row's place on screen is read. The verdict is probe_report.py --search-stream-verdict over the
#                  launch's folder. The copy is the label's: no --reuse-run runs on it. A label, --component, --dry-run
#                  and --no-daily-ok, nothing else. See "Search stream trial" in docs/OPEN_PATH_PROBE.md.
#   --kinds        A2a, the display style by playlist kind (docs/design/2026-12-18-display-profiles-and-file-info.md,
#                  A.9): two launches, each on a fresh copy. Launch 1, Scripts/layouts/kinds-pair.txt (a panel that
#                  follows the active playlist beside one bound to the 10k fixture), Browsing off: K1-K8 (K5: A2b's
#                  menu writes, held in the overlay) on three scratch playlists the trial makes and removes, its marks
#                  pinned through the overlay. Launch 2,
#                  kinds-search.txt (jl_search, a classic panel and a jl_style=list one), with Browsing and
#                  search_display_style pinned 1 and the playlist the host goes back to at launch (base's active one,
#                  D46) named the Browser by the owner key, pinned through the overlay from its GUID in base's
#                  index.txt: K11's first draws, K9 and K10. Nothing reaches the store. The verdict is probe_report.py --kinds-verdict over the two folders. The copy is the
#                  label's: no --reuse-run runs on it. A label, --component, --dry-run and --no-daily-ok, nothing else.
#                  See "Kinds trial" in docs/OPEN_PATH_PROBE.md.
#   --fileinfo     B1, the File Info panel (docs/design/2026-12-18-display-profiles-and-file-info.md, B.5): one launch on
#                  a fresh copy, Scripts/layouts/fileinfo-pair.txt (a panel that follows the active playlist beside a
#                  jl_fileinfo element), Browsing off. The trial makes the 10k fixture active, sets its selection and
#                  focus step by step (none, one, three with the focus in and out, all 10,000, a display hook's refresh)
#                  and puts them back. Nothing reaches the store. The verdict is probe_report.py --fileinfo-verdict over
#                  the launch's folder. The copy is the label's: no --reuse-run runs on it. A label, --component, --dry-run
#                  and --no-daily-ok, nothing else. See "File Info trial (B1)" in docs/OPEN_PATH_PROBE.md.
#   --tag-edit     S47, in-place tag editing: one launch on a fresh copy with no volume bookmarks and the probe's field
#                  provider. The only trial that writes media files, and only generated ones: make_tag_fixture.py makes the
#                  fixture under fixtures/tag-edit once, and copies for this launch in its own out folder, one a case, the only
#                  files the probe lets the writer touch. The verdict is probe_report.py --tag-edit-verdict over the
#                  launch's folder, which reads the files too. The copy is the label's: no --reuse-run runs on it. A label,
#                  --component, --dry-run and --no-daily-ok, nothing else. See "Tag editing" in docs/OPEN_PATH_PROBE.md.
#   --tag-links    S48, the year, genre and BPM links, typed genre: and bpm:, and what Local's table of these values costs on
#                  the whole library: one launch on a fresh copy with no volume bookmarks, search-plain.txt, Browsing on and
#                  the own engine. make_link_fixture.py generates its few files in the launch's own out folder, the only ones
#                  the probe lets the writer touch; two of them are edited. The verdict is probe_report.py --tag-links-verdict
#                  over the launch's folder, which reads the files too. The copy is the label's: no --reuse-run runs on it. A
#                  label, --component, --dry-run and --no-daily-ok, nothing else. See "Tag links" in docs/OPEN_PATH_PROBE.md.
#   --notes        Note rows on the host's real edits, undo, recycler, locks and quit: two launches on one fresh run copy,
#                  the second to find what the first's quit saved. The verdict is probe_report.py --notes-verdict over
#                  both folders. A label, --component, --dry-run and --no-daily-ok, nothing else. See
#                  "Notes" in docs/OPEN_PATH_PROBE.md.
#   --welcome-fault
#                  With --welcome skip, a negative control whose verdict must fail (L5): pinned keeps welcome_seen pinned
#                  answered in launch 1, so no sheet shows; extra_write gives launch 1's plan the probe's welcome_fault, so
#                  Skip writes display_size too (unpinned, so it reads back and welcome_seen follows). pinned's launch 2
#                  listops is also the reference skip's and done's are held against (D292): the same three launches.
#   --style        The display style every launch of the run draws in (D183, Y7): list, the default, rows (light group
#                  headers) or grid (medium tiles), which a build from before Y9 reads as list. Each plan gets pin_settings
#                  {"display_style": 0|1|2, "rows_group_headers": 1}, and grid's "grid_tile_size": 1 too (Y10), the
#                  probe's run-wide pin of the style keys; without --style a plan has none, so the probe pins List as
#                  before. For flick, return, hit and the other trials per style: give each style its own label. The
#                  report names the style in its header. Not with
#                  --fixtures, which draws nothing worth a style, or --styles, whose steps set the style themselves.
#   --rows-columns With --style rows: every launch's plan names five columns for Rows (K3, unified-search S44), the document in
#                  Scripts/fixtures/rows_columns_five.json, which the probe pins as the stored rows_columns. Without it the
#                  probe pins that key to nothing stored: Duration alone. For --flick, whose table in the report says how
#                  many columns the rows drew and whether the longest draw stayed under 8.3 ms. Its own label.
#   --sample-load-view
#                  Perturbed on purpose: as loadView starts, a sample's process runs /usr/bin/sample on itself,
#                  into sample-load-view.txt in its folder. The report uses none of its timings, so give it
#                  its own label. Not in a first visiting launch. See "The gap before the first draw" in
#                  docs/OPEN_PATH_PROBE.md.
#   --dry-run      Print every command it would run, and start nothing. Writes nothing.
#   --no-daily-ok  Passed to launch: no daily instance needs to be running.
#
# Rows: 10k-none 10k-mid 10k-deep 50k-none 50k-mid 50k-deep p4-saved p2-saved cached-saved.
#
# Before each launch it writes the anchors and the active playlist with the process down, and
# after each it checks prefs and the daily files. It stops at once on exit 3 from anything it
# calls, and exits 1 on a refusal. A crash or hang gets one retry, then exits 2 (the two-attempt
# rule). A launch the host's own switch got ahead of doesn't count and runs again, up to a limit
# per sample (D46). A launch counts once its checks have passed, and only then gets its measure.done.
#
# Every launch, of every mode, is wrapped in the profile census (W1): probe_sandbox.sh census <name> before, once
# prepare-run is done, and after, once its process is down, whatever happened to it. Its verdict, from probe_report.py
# --census-verdict, goes into measure.done as census=untouched|changed|incomplete and onto the launch's line; it fails no
# launch, and the report's "Profile census" holds the details ("Census" in docs/OPEN_PATH_PROBE.md).
#
# Every launch also has probe_sandbox.sh's mount census (K19): the music share's smbfs mounts before the launch and after
# its process has gone, by one filter the launch picks before it. Its mounts.status goes into measure.done as
# mounts=same|new:<point>|unknown, and onto the launch's line when it isn't same: mounts=new:<point> for a mount that wasn't
# there before, on a failed launch's line too, and on the line or the FAILED message of one check_trials rejects (BC-F). It
# fails no launch, and nothing is unmounted.
#
# Every launch, of every mode, fails on the playback guard (K2, D233): a "# guard" line in its events, a stop at arming or
# of a later start, prints that line and exits 2 before any verdict, and the launch doesn't count. That holds for a launch
# that failed too (a crash, a hang, a wait timeout, a prefs or manifest diff): its guard line ends the run with exit 2
# before the two-attempt rule could retry it, so a second attempt that doesn't repeat the start can't hide it (BC-F). Each
# pass-or-fail verdict of probe_report.py holds a launch to the same, for a folder read on its own.
#
# Exit codes: 0 ok; 1 refused; 2 the test failed; 3 stop launches.
#
# Personal mapping comes from <probe root>/local.conf. See docs/OPEN_PATH_PROBE.md for the keys.
# Reports hold labels and counts only.

set -u
set -o pipefail
export LC_ALL=C
export PATH="/usr/bin:/bin:/usr/sbin:/sbin:$PATH"

readonly EXIT_REFUSED=1
readonly EXIT_FAILED=2
readonly EXIT_STOP=3
# From check_trials to with_retry. It never leaves this script.
readonly STATUS_HOST_FIRST=4

readonly REPS=3
readonly MAX_ATTEMPTS=2
# Launches a sample may lose to the host's switch. How often that happens isn't known yet: 1 of the
# 2 seeded launches so far. At that rate a sample of two launches reaching this limit is unlikely,
# and hitting it costs a rerun with the same label.
readonly MAX_HOST_FIRST=12
# Nine waits of 60 s: five trials, and a --return's four where a --flick has one. The same again after a cold
# trial the host switched away from, the same again for art loads at the plan's end, startup and quit. An
# --edits trial has seven steps of its own, each with its wait, and the put back's own, which EDITS_WAIT_SECONDS adds.
WAIT_SECONDS=720
EDITS_WAIT_SECONDS=480
# How long a check of the music mount waits for its answer. A stat there read 0.01 ms in every report so far, and one
# on a mount that has stopped answering doesn't come back.
MOUNT_STAT_SECONDS=5
# The self-test's seam, so a hang there takes seconds. probe_sandbox.sh refuses this mode under the real HOME.
if [ "${SPL_PROBE_SELF_TEST:-}" = 1 ]; then
    WAIT_SECONDS="${SPL_PROBE_TEST_WAIT_SECONDS:-$WAIT_SECONDS}"
    MOUNT_STAT_SECONDS="${SPL_PROBE_TEST_MOUNT_STAT_SECONDS:-$MOUNT_STAT_SECONDS}"
fi
readonly WAIT_SECONDS MOUNT_STAT_SECONDS
readonly ANCHOR_MID=2249
readonly ANCHOR_DEEP_10K=8000
readonly ANCHOR_DEEP_50K=40000
readonly FIXTURE_10K_ITEMS=10000
readonly FIXTURE_50K_ITEMS=50000
# Estimates, from the two smoke launches and the design's numbers. See the docs.
readonly EST_COLD_ONLY_SECONDS=15
readonly EST_FIVE_TRIALS_SECONDS=30
# On top of those: first sights through the delay, the wait before it, the return's own, and a last wait for overscan.
readonly EST_RETURN_SECONDS=60
# Seven steps of an edit, a settle and a pause each, and the put back's: 5-7 s for the first five in d3-edits, and the
# full replace's two a guess.
readonly EST_EDITS_SECONDS=20
# Much longer than leaving a place takes, and it's what makes a return's covers land while it's away.
readonly RETURN_DELAY_MS=1000
# What overscan from the visits before it gets to finish in before a return starts, with that delay: 4 at a
# time, as overscan starts only while fewer than 4 loads are background (kArtLoadSlots' background, and under
# --art-slots 4,4), so 60 keys. At {8, 4}, with up to 5 of R's covers in view, one of them is withdrawn and doesn't
# land only with 4 or more slots still held when it starts; fewer held leave less of R's overscan to start in the
# hold. Under --art-slots 4,4 each slot still held withdraws one more of R's covers.
readonly RETURN_SETTLE_MS=15000
# How many launches an in-flight trial may take to show a quit overlapping a query.
readonly INFLIGHT_TRIES=3
# What a launch with a builder trial waits on top: the probe gives the builder's pass 15 min.
readonly BUILDER_WAIT_SECONDS=900
# The longest --hold, as the probe takes it (kPanelsHoldMaxS).
readonly PANELS_HOLD_MAX=600
# What a styles launch waits on top for each of its steps: the probe gives a step 60 s to settle.
readonly STYLES_STEP_WAIT_SECONDS=60
# The most loads --art-slots asks for, as the probe takes it (kArtSlotsMax).
readonly ART_SLOTS_MAX=16
readonly BUILDER_SWITCH_REPS=3

readonly PROFILE_REL="Library/foobar2000-v2"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SANDBOX="$SCRIPT_DIR/probe_sandbox.sh"
REPORT="$SCRIPT_DIR/probe_report.py"

say() { printf '%s\n' "$*"; }
die() { printf 'REFUSED: %s\n' "$*" >&2; exit "$EXIT_REFUSED"; }
# LAUNCH_NOTE, set around a launch's checks, goes on the message: a new mount of the music share (K19, BC-F).
LAUNCH_NOTE=""
fail_exit() { printf 'FAILED: %s%s\n' "$*" "${LAUNCH_NOTE:+ (${LAUNCH_NOTE#, })}" >&2; exit "$EXIT_FAILED"; }

[ -n "${HOME:-}" ] || die "HOME is not set"
ROOT="$HOME/Projects/Foobar2000-probe"
RUN="$ROOT/run"
OUTS="$ROOT/out"
LOCAL_CONF="$ROOT/local.conf"
BASE_INDEX="$ROOT/base/$PROFILE_REL/playlists-v2.0/index.txt"
case "$RUN" in "$HOME/Projects/Foobar2000-probe/"*) ;; *) die "the run copy isn't under the probe root: $RUN" ;; esac

MATRIX=""
LABEL=""
REUSE=0
# --component's: what every reset of this run is given, or nothing for the tree's build.
COMPONENT_ARGS=()
COMPONENT_NAME=build
ROWS_FILTER=""
DRY_RUN=0
FIXTURES=0
SHADOW=0
INFLIGHT=0
ESTIMATED=0
KNOB=0
LISTOPS=0
BUILDER=0
BUILDER_SWITCH=0
BUILDER_INFLIGHT=0
PANELS=0
PANELS_LAYOUT=""
PANELS_ADD=()
PANELS_HOLD=""
PANELS_MENU_PREVIEW=0
# A bound layout's (W2): pair, mixed or one, from its name, empty for any other layout.
PANELS_BOUND=""
# A role layout's (W14): pair, from its name, empty for any other layout; and --role-steps.
PANELS_ROLE=""
PANELS_ROLE_STEPS=0
# A pinned style layout's (W8): 1 for styles-pinned.txt, from its name; 0 for any other layout.
PANELS_PINNED=0
# --edits --bound (W2).
BOUND_EDITS=0
# --router (W12).
ROUTER=0
# --roles (W13).
ROLES=0
# --browser (W18).
BROWSER=0
# --welcome (Z6): the run, and --welcome-fault's negative control; the plan's welcome_fault for the next launch.
WELCOME=""
WELCOME_FAULT=""
WELCOME_PLAN_FAULT=""
# --browsing-hidden (P9-1): the run; and the plan's probe-only browsing_offered for the next launch (N11), 0 for none.
BROWSING_HIDDEN=""
BROWSING_OFFERED_PLAN=0
# --prefs (P9-4).
PREFS=0
# --group-pattern (P9-5); the fixture's folder, from make_group_fixture.py; and a launch's plan group_preset (step 7), "" for
# none.
GROUP_PATTERN=0
GROUP_FIXTURE=""
GROUP_PRESET_PLAN=""
# --sort (P9-7), and its variant: main, bound (with --bound) or quit (with --quit).
SORT=0
SORT_QUIT=0
SORT_VARIANT=main
# --own-window (P9-8's A/B, N15): on, off or "" for none; and the plan's own_window from it, true, false or "" for no field.
OWN_WINDOW=""
OWN_WINDOW_PLAN=""
# --status (p9s-design S6): its fault, no provider, and its layout's rule (panels, mixed or "" for none); and what the next
# launch takes: --status for the provider, and the plan's status_fault.
STATUS=0
STATUS_FAULT=""
STATUS_NO_PROVIDER=0
STATUS_RULE=""
STATUS_PROVIDER=()
STATUS_FAULT_PLAN=""
# --decorated (p9s-design S7, C9).
DECORATED=0
# --fields (P9S-F), and what the next launch takes for its provider.
FIELDS=0
FIELDS_PROVIDER=()
# --search (U1-0).
SEARCH=0
# --search-host (U1-4), its --engine (U3-1 P0: own or core, own when not given), its --split-local (U3-1 P6), and what
# the next launch takes for its fake sources.
SEARCH_HOST=0
SEARCH_HOST_ENGINE=""
SEARCH_HOST_SPLIT=0
FAKE_SOURCE_PROVIDER=()
# --search-flow (U2-1).
SEARCH_FLOW=0
# --search-stream (U3-2).
SEARCH_STREAM=0
# --kinds (A2a).
KINDS=0
# --fileinfo (B1).
FILEINFO=0
# --tag-edit (S47).
TAG_EDIT=0
# --tag-links (S48).
TAG_LINKS=0
# --notes.
NOTES=0
# --shell-trial (P9-9): the run; and what the next launch's prefs-diff and wait take beside the usual (the shell trial's).
SHELL_TRIAL=""
PREFS_DIFF_ARGS=()
WAIT_ARGS=()
# Its launches, each on a fresh copy: X1's 3 of 3 (p7-design section 5's exit item 4).
readonly BROWSER_SAMPLES=3
STYLES=0
FIRST_VISIT=0
# The plan's background_builder field for the next launch, empty for none: the probe keeps the builder off without it.
BUILDER_PLAN=""
LAUNCH_EXTRA_WAIT=0
# A launch that quits with work out, which wait can't judge: see quit-check.
QUIT_CHECK=0
NO_VOLUME=0
NO_ART_STORE=0
ART_FAULT=""
ART_FAULT_JSON=""
# --art-slots (G1): what was given, and the plans' art_slots for it.
ART_SLOTS=""
ART_SLOTS_JSON=""
ART_EXPECT=any
FLICK=0
RETURN_TRIAL=0
EDITS_TRIAL=0
SAMPLE_LOAD_VIEW=0
# --style: list, rows or grid, empty for none; and the plans' pin_settings for it.
STYLE=""
STYLE_PIN_JSON=""
# --rows-columns (K3): 1 when given; and the plans' rows_columns, for it and for the styles trial, a JSON string that holds the
# document.
ROWS_COLUMNS=0
ROWS_COLUMNS_PLAN=""
DAILY_OK=()
DECORATOR=()
LOG=/dev/null
LAUNCH_NUMBER=0
LAUNCHES_LEFT=0
SEED=()
TRIALS_JSON=""
TRIALS_TEXT=""

usage() {
    sed -n '3,/^# Reports hold/p' "${BASH_SOURCE[0]}" | sed -e 's/^# \{0,1\}//'
    exit "${1:-0}"
}

# ------------------------------------------------------------------- the personal mapping

conf_value() {
    [ -f "$LOCAL_CONF" ] || return 0
    sed -n "s/^$1=//p" "$LOCAL_CONF" | head -1
}

# The 0-based position of a line of index.txt, by its GUID at the start, or empty.
guid_index() {
    [ -f "$BASE_INDEX" ] && [ -n "$1" ] || return 0
    grep -n -F "$1:" "$BASE_INDEX" | head -1 | awk -F: '{ print $1 - 1 }'
}

# The same by its name at the end, for the playlists the probe owns.
name_index() {
    [ -f "$BASE_INDEX" ] || return 0
    awk -v want=":$1" '{ sub(/\r$/, ""); if (substr($0, length($0) - length(want) + 1) == want) { print NR - 1; exit } }' "$BASE_INDEX"
}

# The GUID a playlist has in base's index.txt, by its name.
name_guid() {
    [ -f "$BASE_INDEX" ] || return 0
    awk -v want=":$1" '{ sub(/\r$/, ""); sub(/^\357\273\277/, ""); if (substr($0, length($0) - length(want) + 1) == want) { print substr($0, 1, length($0) - length(want)); exit } }' "$BASE_INDEX"
}

# The playlist the host goes back to at launch (D46): the one at base's core.activePlaylistIndex, whatever a run copy's
# config.sqlite holds by then. Its 0-based index, or empty when base's config.sqlite can't be read (a journal beside it, no
# row, not a number).
base_active_index() {
    local db="$ROOT/base/$PROFILE_REL/config.sqlite" value
    [ -f "$db" ] && [ ! -L "$db" ] && [ ! -e "$db-journal" ] || return 0
    value="$(/usr/bin/sqlite3 -readonly "$db" "SELECT value FROM configInts WHERE name='core.activePlaylistIndex';" 2>/dev/null)"
    case "$value" in ''|*[!0-9]*) return 0 ;; esac
    printf '%s\n' "$value"
}

# The GUID on a 0-based line of base's index.txt, or empty.
index_guid() {
    [ -f "$BASE_INDEX" ] && [ -n "$1" ] || return 0
    awk -v line="$(( $1 + 1 ))" 'NR == line { sub(/\r$/, ""); sub(/^\357\273\277/, ""); if (index($0, ":") == 37) print substr($0, 1, 36); exit }' "$BASE_INDEX"
}

base_has_fixtures() {
    [ -n "$(name_index "probe 10k")" ] && [ -n "$(name_index "probe 50k")" ]
}

target_guid() {
    case "$1" in
        p4) conf_value guid_p4 ;;
        p2) conf_value guid_p2 ;;
        cached) conf_value guid_cached ;;
    esac
}

target_index() {
    case "$1" in
        10k) name_index "probe 10k" ;;
        50k) name_index "probe 50k" ;;
        *) guid_index "$(target_guid "$1")" ;;
    esac
}

# What a plan says to find a playlist by. Nothing but a GUID and a count for a real one.
source_fields() {
    printf '"guid": "%s", "index": %s' "$1" "$(guid_index "$1" | grep . || echo -1)"
}

target_fields() {
    case "$1" in
        10k) printf '"name": "probe 10k"' ;;
        50k) printf '"name": "probe 50k"' ;;
        *) source_fields "$(target_guid "$1")" ;;
    esac
}

# Refuses, or in a dry run only says so, unless all of it is there.
preflight() {
    local key value problems=0
    for key in guid_p1 guid_p2 guid_p3 guid_p4 guid_fill guid_cached; do
        value="$(conf_value "$key")"
        if [ -z "$value" ]; then
            say "local.conf: $key is not set"
            problems=1
        elif ! grep -Eq '^[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}$' <<< "$value"; then
            say "local.conf: $key isn't a GUID"
            problems=1
        elif [ -z "$(guid_index "$value")" ]; then
            say "local.conf: $key isn't in base's index.txt"
            problems=1
        fi
    done
    case "$(stat_latency_ms)" in
        absent)
            say "the music mount in local.conf isn't there, so the art rows would mean nothing"
            problems=1
            ;;
        timeout)
            say "the music mount in local.conf didn't answer in $MOUNT_STAT_SECONDS s, so the art rows would mean nothing"
            problems=1
            ;;
    esac
    value="$(conf_value music_mount)"
    if [ -z "$value" ] && [ "$NO_VOLUME" = 1 ]; then
        say "--no-volume with no music_mount in local.conf: nothing could show the cut failed"
        problems=1
    fi
    if [ "$FIXTURES" = 0 ] && ! base_has_fixtures; then
        say "base has no fixtures; run: measure_open_path.sh --fixtures"
        problems=1
    fi
    if [ "$REUSE" = 1 ] && [ ! -d "$RUN/$PROFILE_REL" ]; then
        say "--reuse-run with no run copy"
        problems=1
    fi
    if [ "$REUSE" = 1 ] && run_holds_panels_layout; then
        say "--reuse-run on a run copy a --panels launch had (or --edits --bound, --router, --roles, --browser, --welcome, --browsing-hidden, --prefs, --group-pattern, --sort, --shell-trial, --status, --fields, --search, --search-host, --search-flow, --search-stream, --kinds, --fileinfo, --tag-edit, --tag-links or --notes): no timing runs on its layout or with its keys. A run without --reuse-run resets it."
        problems=1
    fi
    [ "$problems" = 0 ] && return 0
    if [ "$DRY_RUN" = 1 ]; then
        say "A real run would refuse for the reasons above. Going on with blanks."
        return 0
    fi
    die "see the lines above; docs/OPEN_PATH_PROBE.md has the local.conf keys"
}

# --------------------------------------------------------------------------- the matrix

matrix_rows() {
    case "$1" in
        full) say "10k-none 10k-mid 10k-deep 50k-none 50k-mid 50k-deep p4-saved p2-saved cached-saved" ;;
        hit) say "10k-deep 50k-deep cached-saved" ;;
        reduced) say "10k-deep 50k-deep 50k-none cached-saved" ;;
        miss) say "10k-deep 50k-deep" ;;
        cold-hit) say "10k-deep 50k-deep cached-saved" ;;
    esac
}

selected_rows() {
    local row
    if [ -z "$ROWS_FILTER" ]; then
        matrix_rows "$MATRIX"
        return
    fi
    for row in $(tr ',' ' ' <<< "$ROWS_FILTER"); do
        say "$row"
    done
}

check_rows() {
    local row all
    all=" $(matrix_rows "$MATRIX") "
    for row in $(selected_rows); do
        case "$all" in
            *" $row "*) ;;
            *) die "no row '$row' in the $MATRIX matrix" ;;
        esac
    done
}

# Two launches per sample only with a fresh copy per sample, or a fresh clone of one. Everywhere else the run copy is
# already warm, so there is no OS-cold launch to have.
phases() {
    if { [ "$MATRIX" = full ] || [ "$MATRIX" = cold-hit ]; } && [ "$REUSE" = 0 ]; then
        say "os app"
    else
        say "app"
    fi
}

# One first visiting launch for the label's copy. cold-hit's are one per sample, on a copy of its own: see run_cold_hit.
uses_prime() {
    [ "$MATRIX" != full ] && [ "$MATRIX" != cold-hit ] && [ "$REUSE" = 0 ]
}

# The cache outcome a trial should show (D21): the report flags any other, and "any" is neither.
# A layout is saved once a playlist's full detection has finished, and from then on it hits. So
# with a first visiting launch everything hits. On a fresh copy nothing has been saved yet, and
# after that it depends: the host's own switch can cut a first detection short (D46), in the
# OS-cold launch or on the row's target in the app-cold one.
expected_cache() {
    local trial="$1" phase="$2"
    if [ "$MATRIX" = miss ]; then
        # What a sample took out of the copy, and what its own launch has by then.
        case "$trial" in
            cold|first) say miss ;;
            back) say any ;;
            *) say hit ;;
        esac
    elif [ "$MATRIX" != full ]; then
        say hit
    elif [ "$REUSE" = 1 ]; then
        say any
    else
        case "$trial/$phase" in
            cold/os|first/*) say miss ;;
            revisit/*) say hit ;;
            *) say any ;;
        esac
    fi
}

# What the art store should do for a trial: the report flags any other, and "any" is neither. A first
# visiting launch saves what it shows, at the anchor its row has, so after one a key in view hits. So
# it does on a copy someone primed before, unless it was primed with the volume cut.
expected_art() {
    if [ "$MATRIX" = full ]; then
        say any
    elif [ "$NO_ART_STORE" = 1 ]; then
        say miss
    elif [ "$NO_VOLUME" = 1 ] && [ "$REUSE" = 0 ]; then
        say any
    else
        say hit
    fi
}

# Blank for a position this script doesn't set.
seed_index() {
    case "$2" in
        none) say -1 ;;
        mid) say "$ANCHOR_MID" ;;
        deep)
            case "$1" in
                10k) say "$ANCHOR_DEEP_10K" ;;
                50k) say "$ANCHOR_DEEP_50K" ;;
            esac
            ;;
    esac
}

add_trial() {
    local kind="$1" target="$2" anchor="$3" visit="$4" expect="$5" seed="${6:-}" extra="${7:-}" fields
    fields="$(target_fields "$target")"
    TRIALS_JSON="$TRIALS_JSON${TRIALS_JSON:+, }{\"kind\": \"$kind\", \"label\": \"$target\", \"anchor\": \"$anchor\", \"visit\": \"$visit\", \"expect\": \"$expect\", \"expect_art\": \"$ART_EXPECT\", $fields${seed:+, \"anchor_seed\": $seed}$extra}"
    TRIALS_TEXT="$TRIALS_TEXT${TRIALS_TEXT:+, }$kind $target $anchor $visit"
}

# A cold sample of the row's target. On an app-cold launch of a fixture row: a first visit of
# the other fixture and three revisits as well, because the OS-cold launch stays clean. cold-hit
# keeps both launches the cold trial alone, so the two compare part for part.
build_row_trials() {
    local row="$1" phase="$2" target="${1%-*}" anchor="${1##*-}" other=""
    TRIALS_JSON=""
    TRIALS_TEXT=""
    add_trial cold "$target" "$anchor" cold "$(expected_cache cold "$phase")" "$(seed_index "$target" "$anchor")"
    [ "$phase" = app ] && [ "$MATRIX" != cold-hit ] || return 0
    case "$target" in
        10k) other=50k ;;
        50k) other=10k ;;
        *) return 0 ;;
    esac
    add_trial switch "$other" "$anchor" first "$(expected_cache first "$phase")" "$(seed_index "$other" "$anchor")"
    # The first time back on the target, its cold trial may not have got to the end.
    add_trial switch "$target" "$anchor" revisit "$(expected_cache back "$phase")"
    add_trial switch "$other" "$anchor" revisit "$(expected_cache revisit "$phase")"
    add_trial switch "$target" "$anchor" revisit "$(expected_cache revisit "$phase")"
    # On the target, which the last switch just opened, and starting from its anchor.
    [ "$FLICK" = 0 ] || add_trial flick "$target" "$anchor" flick any
    # The same place: its R and S count from there. A flick that goes nowhere is the wait before it, as what's left
    # of overscan would otherwise hold the load slots that R's covers need.
    [ "$RETURN_TRIAL" = 0 ] || add_trial flick "$target" "$anchor" settle any "" ", \"steps\": 1, \"step_ms\": $RETURN_SETTLE_MS, \"step_points\": 0"
    [ "$RETURN_TRIAL" = 0 ] || add_trial return "$target" "$anchor" return any
    # On the target, at its anchor. Its edits put the list back as it was. Its full replace puts in the other fixture's
    # tracks, and puts the list back after.
    [ "$EDITS_TRIAL" = 0 ] || add_trial edits "$target" "$anchor" edits any "" ", \"replace_with\": {$(target_fields "$other")}"
}

# Visits the targets given and switches away again, so each one has been saved before the samples. One
# already active is skipped, which is why the first comes round again.
build_prime_trials() {
    local target first="$1" away
    TRIALS_JSON=""
    TRIALS_TEXT=""
    ART_EXPECT=any
    # The host's own switch and the focus change it brings land on what's on screen by then (D46). A
    # switch straight away has the target there, the focus takes it off its anchor, and that's what it
    # saves, so its covers at the anchor never get visited.
    add_trial quiet "$first" prime prime any
    for target in "$@"; do
        add_trial switch "$target" prime prime any
    done
    case "$first" in 10k) away=50k ;; *) away=10k ;; esac
    add_trial switch "$away" prime prime any
    add_trial switch "$first" prime prime any
    ART_EXPECT="$(expected_art)"
}

# Each fixture anchor among the selected rows, once. A visit saves the art of where it opens, so a row's
# keys only hit from a visit at its own anchor, and 50k-none and 50k-deep can't share one launch. Rows on
# a real playlist open where its saved position is, so they go along with the first.
prime_anchors() {
    local row target anchor seen=" "
    for row in $(selected_rows); do
        target="${row%-*}"
        anchor="${row##*-}"
        case "$target" in 10k|50k) ;; *) continue ;; esac
        case "$seen" in *" $anchor "*) continue ;; esac
        seen="$seen$anchor "
        say "$anchor"
    done
}

# The targets a first visit at this anchor has to see: a fixture row's at that anchor, and with first
# set, every other row's as well.
prime_targets() {
    local anchor="$1" first="$2" row target seen=" "
    for row in $(selected_rows); do
        target="${row%-*}"
        case "$target" in
            10k|50k) [ "${row##*-}" = "$anchor" ] || continue ;;
            *) [ "$first" = 1 ] || continue ;;
        esac
        case "$seen" in *" $target "*) continue ;; esac
        seen="$seen$target "
        say "$target"
    done
}

build_fixture_trials() {
    local p1 p2 p3 p4 fill
    p1="$(source_fields "$(conf_value guid_p1)")"
    p2="$(source_fields "$(conf_value guid_p2)")"
    p3="$(source_fields "$(conf_value guid_p3)")"
    p4="$(source_fields "$(conf_value guid_p4)")"
    fill="$(source_fields "$(conf_value guid_fill)")"
    TRIALS_JSON="{\"kind\": \"fixtures\", \"fixtures\": [
  {\"label\": \"10k\", \"name\": \"probe 10k\", \"items\": $FIXTURE_10K_ITEMS, \"sources\": [{$p2}, {$p4}]},
  {\"label\": \"50k\", \"name\": \"probe 50k\", \"items\": $FIXTURE_50K_ITEMS, \"sources\": [{$p1}, {$p2}, {$p3}, {$p4}, {$fill}]}]}"
    TRIALS_TEXT="fixtures 10k 50k"
}

# Sets ART_FAULT_JSON from a comma list of what a fetch does, and refuses what isn't one.
parse_art_fault() {
    local item key value json=""
    local -a items
    [ -n "$ART_FAULT" ] || return 0
    IFS=',' read -r -a items <<< "$ART_FAULT"
    for item in "${items[@]}"; do
        key="${item%%=*}"
        value="${item#*=}"
        case "$key" in
            delay_ms)
                case "$value" in ""|*[!0-9]*) die "--art-fault: delay_ms is a whole number of ms: '$value'" ;; esac
                json="$json${json:+, }\"delay_ms\": $value"
                ;;
            answer)
                case "$value" in io|noart|hang) ;; *) die "--art-fault: answer is io, noart or hang: '$value'" ;; esac
                json="$json${json:+, }\"answer\": \"$value\""
                ;;
            recheck)
                [ "$value" = false ] || die "--art-fault: recheck can only be false: '$value'"
                json="$json${json:+, }\"recheck\": false"
                ;;
            *) die "--art-fault: delay_ms, answer or recheck, not '$key'" ;;
        esac
    done
    ART_FAULT_JSON="{$json}"
}

# Sets ART_SLOTS_JSON from <loads>,<background>, and refuses what isn't that (G1).
parse_art_slots() {
    local loads background
    [ -n "$ART_SLOTS" ] || return 0
    loads="${ART_SLOTS%%,*}"
    background="${ART_SLOTS#*,}"
    case "$ART_SLOTS" in *,*) ;; *) loads="" ;; esac
    case "$loads" in ""|*[!0-9]*) die "--art-slots is <loads>,<background>, two whole numbers: '$ART_SLOTS'" ;; esac
    case "$background" in ""|*[!0-9]*) die "--art-slots is <loads>,<background>, two whole numbers: '$ART_SLOTS'" ;; esac
    loads=$((10#$loads))
    background=$((10#$background))
    [ "$background" -ge 1 ] && [ "$background" -le "$loads" ] && [ "$loads" -le "$ART_SLOTS_MAX" ] ||
        die "--art-slots: 1 <= background <= loads <= $ART_SLOTS_MAX: '$ART_SLOTS'"
    ART_SLOTS_JSON="{\"loads\": $loads, \"background\": $background}"
    say "Art load slots: $loads at once, overscan held back at $background background, in every launch's plan as art_slots."
}

# Sets SEED: what prepare-run gets for a row.
build_seed() {
    local target="${1%-*}" anchor="${1##*-}" index guid_10k guid_50k
    index="$(target_index "$target")"
    guid_10k="$(name_guid "probe 10k")"
    guid_50k="$(name_guid "probe 50k")"
    SEED=(--active "${index:-0}")
    case "$anchor" in
        # The v1 rows too: a copy that hasn't migrated yet would make a position from them.
        none) SEED+=(--no-anchor "$guid_10k" --no-anchor "$guid_50k" --no-v1-anchor probe_10k --no-v1-anchor probe_50k) ;;
        mid|deep)
            SEED+=(--anchor "$guid_10k" "$(seed_index 10k "$anchor")" 0.0)
            SEED+=(--anchor "$guid_50k" "$(seed_index 50k "$anchor")" 0.0)
            # And the rows 1.6.x keeps under the name, which a build from before S10 reads, such as an archived one
            # through --component. From S10 on only the migration reads them, for a playlist with no GUID row, and
            # these two have one now, so the tip opens where it did without them.
            SEED+=(--v1-anchor probe_10k "$(seed_index 10k "$anchor")" 0.0)
            SEED+=(--v1-anchor probe_50k "$(seed_index 50k "$anchor")" 0.0)
            ;;
    esac
    [ "$NO_VOLUME" = 0 ] || SEED+=(--no-volume-bookmarks)
}

# What a row's own seed says, but for a first visiting launch, which keeps the art store.
build_prime_seed() {
    local anchor="$1" target="$2"
    SEED=()
    if [ -n "$anchor" ]; then
        build_seed "$target-$anchor"
    elif [ "$NO_VOLUME" = 1 ]; then
        SEED=(--no-volume-bookmarks)
    fi
}

# -------------------------------------------------------------------------- one launch

# A fresh run copy of base, with --component's build in it if there's one.
reset_run() {
    sandbox reset ${COMPONENT_ARGS[@]+"${COMPONENT_ARGS[@]}"}
}

# Exit 3 from probe_sandbox.sh ends everything, here, whatever the caller wanted to do next.
sandbox() {
    if [ "$DRY_RUN" = 1 ]; then
        printf '    probe_sandbox.sh %s\n' "$*"
        return 0
    fi
    "$SANDBOX" "$@" >> "$LOG" 2>&1
    local status=$?
    if [ "$status" = "$EXIT_STOP" ]; then
        say "STOP: probe_sandbox.sh $1 said to stop launches. No retry. See $LOG"
        tail -20 "$LOG"
        exit "$EXIT_STOP"
    fi
    if [ "$status" != 0 ]; then
        printf 'probe_sandbox.sh %s exited %s:\n' "$1" "$status" >&2
        tail -5 "$LOG" >&2
    fi
    return "$status"
}

launch_done() {
    local dir
    for dir in "$OUTS/$1".a*/; do
        [ -f "${dir}measure.done" ] && return 0
    done
    return 1
}

# A new attempt's name: a launch's folder is never used twice.
next_name() {
    local attempt=1
    while [ -e "$OUTS/$1.a$attempt" ]; do
        attempt=$((attempt + 1))
    done
    printf '%s.a%s' "$1" "$attempt"
}

load_now() {
    sysctl -n vm.loadavg | tr -d '{}' | awk '{ print $1, $2, $3 }'
}

# How long a stat of the mount takes right now, for the art rows (risks to the numbers): none, absent, a number
# of ms, or timeout. A look at a mount that has stopped answering doesn't come back, and a launch's own timeout hasn't
# started yet here. So the whole check is a process of its own, and only the wait for its line has a limit. It's
# left behind past that, and ends when its stat does: a kill may not reach it there, and it holds nothing of ours
# but the pipe that's closed by then. That's one left per check for as long as the mount isn't answering.
stat_latency_ms() {
    local mount_path line
    mount_path="$(conf_value music_mount)"
    if [ -z "$mount_path" ]; then
        say none
    elif read -r -t "$MOUNT_STAT_SECONDS" line < <(mount_stat "$mount_path"); then
        say "$line"
    else
        say timeout
    fi
}

# The check's process. With exec, as a redirection on the call would leave it holding the originals, and whatever reads
# this script's stderr would wait for it.
mount_stat() {
    exec </dev/null 2>/dev/null
    # The self-test's stat that doesn't come back.
    [ "${SPL_PROBE_SELF_TEST:-}" != 1 ] || [ ! -e "${SPL_FAKE:-}/mount_hang" ] || sleep "$(cat "$SPL_FAKE/mount_hang")"
    python3 -I -c 'import os, sys, time
if not os.path.isdir(sys.argv[1]):
    print("absent")
    sys.exit()
start = time.perf_counter()
try:
    os.stat(sys.argv[1])
except OSError:
    print("absent")
    sys.exit()
print("%.2f" % ((time.perf_counter() - start) * 1000))' "$1"
}

# K2 (D233): nothing in the sandbox plays, so a launch the playback guard had to step in on ends the run, with or without a
# verdict of its own. The probe writes a "# guard" line for each stop, at arming or a later start, and for a guard that
# couldn't check or stop. Called for every launch that started, the failed ones included, before the two-attempt rule or a
# host-first rerun could hide it (BC-F); nothing for one with no pid or no events, which never ran.
guard_gate() {
    local name="$1" pid events
    pid="$(cat "$OUTS/$name/launch.pid" 2>/dev/null)"
    [ -n "$pid" ] || return 0
    events="$OUTS/$name/events-$pid.tsv"
    [ -f "$events" ] || return 0
    if grep -q $'^# guard\t' "$events"; then
        grep $'^# guard\t' "$events"
        fail_exit "the playback guard stopped playback in the sandbox: $name. Nothing in a probe build may start it (K2)."
    fi
}

# Stops here for what a retry wouldn't change: the host not doing what the plan rests on. A cold
# trial's active_ok=0 isn't that, because the host switching away by itself is normal (D46), and
# nor is its switch getting ahead of the panel, which a rerun may well not repeat.
check_trials() {
    local name="$1" events pid timed
    pid="$(cat "$OUTS/$name/launch.pid")"
    events="$OUTS/$name/events-$pid.tsv"
    guard_gate "$name"
    if grep -q '^# trial_error' "$events"; then
        grep '^# trial_error' "$events"
        fail_exit "a trial couldn't run: $name. Check local.conf and the plan."
    fi
    # The end lines of timed trials. A fixtures trial's has none of these fields.
    timed="$(grep '^# trial_end.* active_ok=' "$events")"
    if [ -n "$timed" ] && grep -qv ' kind=' <<< "$timed"; then
        fail_exit "the probe build is older than this script: $name. Run ./Scripts/build_probe.sh."
    fi
    if grep -Eq ' kind=cold .* first_rebuild_ok=0' <<< "$timed"; then
        if grep -Eq ' kind=cold .* switch_first=1' <<< "$timed"; then
            say "$name: the host's own switch came before the panel's first rebuild, so it opened another playlist. This launch doesn't count."
            return "$STATUS_HOST_FIRST"
        fi
        fail_exit "the panel's first rebuild was on another playlist than the config edit said, with no switch from the host before it: $name. See \"Cold start\" in the design for the fallback, a launch that switches and quits first."
    fi
    if grep -Eq ' kind=switch .* active_ok=0' <<< "$timed"; then
        fail_exit "a switch trial ended on another playlist than it asked for: $name."
    fi
    if grep -q 'anchor_ok=0' "$events"; then
        fail_exit "the panel didn't get the seeded anchor: $name. The configStrings edit isn't doing what the design assumed."
    fi
    # A copy whose fixture isn't what it was would give every later launch on it another list.
    if grep -Eq '^# edits_put_back.* same=0' "$events"; then
        grep '^# edits_put_back' "$events"
        fail_exit "the edits trial didn't put its list back as it was after the full replace: $name. The run copy's fixture is changed: a new label, or anything that resets the copy, before another launch on it."
    fi
}

# What the run copy really had at launch, not what was asked for: a --reuse-run can carry a cut on
# into a label that didn't ask for one, and the report goes by this.
launch_bookmarks() {
    sed -n 's/^volume_bookmarks //p' "$OUTS/$1/launch.log"
}

# A launch with no bookmarks that still had a file open on the mount means the cut didn't hold. The
# poll runs at 1 Hz and saw the mount in 9 of 106 normal launches, so a hit proves that and no hit
# proves nothing: the report's art line is the other half.
check_volume_cut() {
    local name="$1" bookmarks mount_path hits
    bookmarks="$(launch_bookmarks "$name")"
    if [ "$NO_VOLUME" = 1 ] && [ "$bookmarks" != 0 ]; then
        fail_exit "--no-volume, but the run copy had '$bookmarks' volume bookmarks at launch: $name"
    fi
    [ "$bookmarks" = 0 ] || return 0
    mount_path="$(conf_value music_mount)"
    [ -n "$mount_path" ] || return 0
    hits="$(awk -F'\t' -v mount="${mount_path%/}/" 'index($4, mount) == 1 { n++ } END { print n + 0 }' "$OUTS/$name/lsof-poll.tsv" 2>/dev/null)"
    [ "${hits:-0}" = 0 ] || fail_exit "the second process had $hits files open on the music mount with no volume bookmarks, so the cut didn't hold: $name. See lsof-poll.tsv there."
}

# run_launch <name prefix> <row or "-"> <rep or 0> <phase>, with TRIALS_JSON and TRIALS_TEXT set.
run_launch() {
    local prefix="$1" row="$2" rep="$3" phase="$4" name started load stat_ms status=0 check prefs manifest elapsed bookmarks stat_text
    local census mounts failed_mounts=""
    name="$(next_name "$prefix")"
    LAUNCH_NUMBER=$((LAUNCH_NUMBER + 1))
    if [ "$DRY_RUN" = 1 ]; then
        say "  [$LAUNCH_NUMBER/$LAUNCHES_LEFT] $name: $TRIALS_TEXT"
    fi

    started="$(date +%s)"
    load="$(load_now)"
    # A dry run starts nothing, and has no use for it.
    [ "$DRY_RUN" = 1 ] || stat_ms="$(stat_latency_ms)"
    sandbox manifest-before "$name" || return $?
    sandbox prefs-before "$name" || return $?
    # The profile census (W1): what the copy holds once prepare-run is done, with its process down.
    sandbox census "$name" before || return $?
    # Its files are this launch's own, so they wait for its folder.
    [ "$row" != tag_edit ] || tag_edit_copies "$name"
    [ "$row" != tag_links ] || tag_links_files "$name"
    if [ "$DRY_RUN" = 0 ]; then
        printf '{"matrix": "%s", "label": "%s", "row": "%s", "rep": %s, "phase": "%s", "reuse_run": %s, "launch": %s,%s%s\n "trials": [%s],\n "then": "quit"}\n' \
            "${MATRIX:-fixtures}" "${LABEL:-fixtures}" "$row" "$rep" "$phase" \
            "$([ "$REUSE" = 1 ] && say true || say false)" "$LAUNCH_NUMBER" \
            "$([ "$row" = prime ] || [ -z "$ART_FAULT_JSON" ] || printf '\n "art_fault": %s,' "$ART_FAULT_JSON")$([ -z "$STYLE_PIN_JSON" ] || printf '\n "pin_settings": %s,' "$STYLE_PIN_JSON")$([ -z "$ART_SLOTS_JSON" ] || printf '\n "art_slots": %s,' "$ART_SLOTS_JSON")" \
            "$([ "$row" = prime ] || [ "$SAMPLE_LOAD_VIEW" = 0 ] || printf '\n "sample_load_view": true,')$([ -z "$BUILDER_PLAN" ] || printf '\n "background_builder": %s,' "$BUILDER_PLAN")$([ -z "$WELCOME_PLAN_FAULT" ] || printf '\n "welcome_fault": "%s",' "$WELCOME_PLAN_FAULT")$([ "$BROWSING_OFFERED_PLAN" = 0 ] || printf '\n "browsing_offered": true,')$([ -z "$GROUP_PRESET_PLAN" ] || printf '\n "group_preset": "%s",' "$GROUP_PRESET_PLAN")$([ -z "$ROWS_COLUMNS_PLAN" ] || printf '\n "rows_columns": %s,' "$ROWS_COLUMNS_PLAN")$([ -z "$OWN_WINDOW_PLAN" ] || printf '\n "own_window": %s,' "$OWN_WINDOW_PLAN")$([ -z "$STATUS_FAULT_PLAN" ] || printf '\n "status_fault": "%s",' "$STATUS_FAULT_PLAN")" \
            "$TRIALS_JSON" \
            > "$OUTS/$name/plan-input.json" || fail_exit "can't write the plan: $name"
    fi
    if sandbox launch "$name" --plan-file "$OUTS/$name/plan-input.json" ${DAILY_OK[@]+"${DAILY_OK[@]}"} ${DECORATOR[@]+"${DECORATOR[@]}"} \
        ${STATUS_PROVIDER[@]+"${STATUS_PROVIDER[@]}"} ${FIELDS_PROVIDER[@]+"${FIELDS_PROVIDER[@]}"} \
        ${FAKE_SOURCE_PROVIDER[@]+"${FAKE_SOURCE_PROVIDER[@]}"}; then
        sandbox wait "$name" --timeout "$((WAIT_SECONDS + EDITS_TRIAL * EDITS_WAIT_SECONDS + LAUNCH_EXTRA_WAIT))" \
            ${WAIT_ARGS[@]+"${WAIT_ARGS[@]}"} || status=$?
    else
        status=$?
    fi
    # Whatever happened to the launch. A restore applies only to what D24 allows. Exit 3 from either
    # beats a failure already in status, as sandbox() has exited with it, so there's no retry.
    sandbox prefs-diff "$name" --restore ${PREFS_DIFF_ARGS[@]+"${PREFS_DIFF_ARGS[@]}"}
    check=$?
    [ "$status" != 0 ] || status="$check"
    sandbox manifest-diff "$name"
    check=$?
    [ "$status" != 0 ] || status="$check"
    # What wait can't judge in a launch that quits with work out: see quit-check. A launch wait let end early (--crash-ok)
    # has its crash report in crashed.txt already, and no quit to check.
    if [ "$QUIT_CHECK" = 1 ] && [ "$status" = 0 ] && [ ! -f "$OUTS/$name/crashed.txt" ]; then
        sandbox quit-check "$name"
        status=$?
    fi
    # And what it holds after, whatever happened to the launch, so one that failed says what it left too. A census that
    # can't be taken leaves the launch's census incomplete, which the report flags, and doesn't fail the launch.
    sandbox census "$name" after || say "  $name: no census after the launch, so its census is incomplete. See $LOG"

    if [ "$DRY_RUN" = 1 ]; then
        return 0
    fi
    elapsed=$(($(date +%s) - started))
    # The mount census (K19), from wait: whatever happened to the launch.
    mounts="$(cat "$OUTS/$name/mounts.status" 2>/dev/null)"
    mounts="${mounts:-unknown}"
    # A launch refused before it started has no census, so only a new mount goes on a line that isn't ok's.
    [ "${mounts#new:}" = "$mounts" ] || failed_mounts=", mounts=$mounts"
    if [ "$status" != 0 ]; then
        say "[$LAUNCH_NUMBER/$LAUNCHES_LEFT] $name: FAILED with exit $status, after $elapsed s$failed_mounts. See $LOG"
        # A guard line in a failed launch ends the run here, before with_retry gives it a second go (K2, BC-F).
        guard_gate "$name"
        return "$status"
    fi
    # One check_trials rejects carries the new mount too (K19, BC-F): on fail_exit's message, or on the line of a launch
    # that doesn't count (the host's switch first), which with_retry runs again.
    LAUNCH_NOTE="$failed_mounts"
    check_trials "$name"
    check=$?
    if [ "$check" != 0 ]; then
        LAUNCH_NOTE=""
        say "[$LAUNCH_NUMBER/$LAUNCHES_LEFT] $name: doesn't count, after $elapsed s$failed_mounts. See $LOG"
        return "$check"
    fi
    check_volume_cut "$name"
    LAUNCH_NOTE=""
    bookmarks="$(launch_bookmarks "$name")"
    prefs="$(cat "$OUTS/$name/prefs-diff.status")"
    manifest="$(cat "$OUTS/$name/manifest-diff.status")"
    census="$(census_verdict "$name")"
    {
        say "elapsed_s=$elapsed"
        say "loadavg_before=$load"
        say "stat_ms=$stat_ms"
        say "prefs=$prefs"
        say "manifest=$manifest"
        say "volume_bookmarks=$bookmarks"
        say "component=$(launch_component)"
        say "census=${census%%[ :]*}"
        say "mounts=$mounts"
        if [ -f "$OUTS/$name/crashed.txt" ]; then
            say "crashed=1"
            [ "$QUIT_CHECK" = 0 ] || say "quit=crashed"
        else
            [ "$QUIT_CHECK" = 0 ] || say "quit=clean"
        fi
    } > "$OUTS/$name/measure.done" || fail_exit "can't write measure.done: $name"
    case "$stat_ms" in
        [0-9]*) stat_text="$stat_ms ms" ;;
        *) stat_text="$stat_ms" ;;
    esac
    say "[$LAUNCH_NUMBER/$LAUNCHES_LEFT] $name: ok$([ ! -f "$OUTS/$name/crashed.txt" ] || say ", ended early as --crash-ok allows"), $elapsed s, load $load, mount stat $stat_text, prefs $prefs, manifest $manifest, census ${census%%[ :]*}$([ "$bookmarks" = 0 ] && say ", volume cut")$([ "$mounts" = same ] || printf ', mounts=%s' "$mounts")"
    [ "${census%%[ :]*}" = untouched ] || say "  census: $census"
}

# The launch's profile census (W1): untouched, changed or incomplete, and what. It doesn't fail the launch: the report flags
# it, and a control run is what tells the host's own deltas from the rest ("Census" in docs/OPEN_PATH_PROBE.md).
census_verdict() {
    "$REPORT" --census-verdict "$OUTS/$1" 2>/dev/null || say "incomplete: the report couldn't read the census"
}

# The build the launch's run copy held, as with the volume cut: what it had, not what was asked for. This run's resets
# put --component's in, or the tree's, and a copy it carries on with has an owner with that build. A reused copy keeps
# whatever its last reset put in, which reset notes in it, and unknown is a copy from a reset before that note.
launch_component() {
    local noted=""
    if [ "$REUSE" = 0 ]; then
        say "$COMPONENT_NAME"
        return 0
    fi
    IFS= read -r noted 2>/dev/null < "$RUN/.probe_component"
    case "$noted" in
        build|?*.component) say "$noted" ;;
        *) say unknown ;;
    esac
}

# The build a copy holds, beside its owner: none for the tree's, the archived one's name for --component's.
owner_suffix() {
    [ "$COMPONENT_NAME" = build ] || printf ' %s' "$COMPONENT_NAME"
}

# Whose the run copy is, if it holds this run's build: one reset for another --component, or for none, is nobody's
# here, so a rerun under another build starts on a copy of its own. Labels and rows have no spaces.
run_owner() {
    local owner tag
    owner="$(cat "$RUN/.measure_owner" 2>/dev/null)"
    tag="${owner%% *}"
    [ "${owner#"$tag"}" != "$(owner_suffix)" ] || say "$tag"
    return 0
}

# Who a run copy is for, so a rerun can tell it may carry on with it. In the run copy itself, so
# that any reset takes it away.
set_run_owner() {
    [ "$DRY_RUN" = 1 ] && return 0
    say "$1$(owner_suffix)" > "$RUN/.measure_owner" || fail_exit "can't write in the run copy"
}

# A copy a --panels launch had holds that layout, and maybe the shell, till a reset; so does one --edits --bound had (W2), and
# one --router (W12) or --roles (W13) had holds the router's owner keys; one --browser had (W18), both; one --welcome had
# (Z6), welcome_seen and what the sheet wrote; one --prefs had (P9-4), the layout files of settings its drive tried; one
# --group-pattern had (P9-5), the 10k and 50k fixtures' layout files under the invariant's B; one --sort had (P9-7), the
# fixtures sorted and undone, and with --bound bound-pair's layout, with --quit the scratch playlist till its second launch;
# one --shell-trial had (P9-9), JL Shell and the trial's files, and maybe the shell's layout; one --status had (S6), its layout
# and the settings its glass step tried; one --fields had (P9S-F), the 10k and 50k fixtures' layout files under its header; one
# --search had (U1-0), the metadb row of the location its tag-edit check hints. One --search-host had (U1-4) holds nothing
# of its own, but is the label's all the same; one --search-flow had (U2-1), its layout and the playlists its Shows made,
# and after its shell launch (U3-1 P3) JL Shell, as one --search-stream had (U3-2) but the shell; one --kinds had (A2a), its layout; one --fileinfo had (B1), its layout;
# one --tag-edit had (S47), its metadb rows of the launch's files; one --tag-links had (S48), those and its layout;
# one --notes had, a playlist with notes till its second launch.
run_holds_panels_layout() {
    local owner
    owner="$(cat "$RUN/.measure_owner" 2>/dev/null)"
    case "${owner%% *}" in
        *.panels|*.bound-10k|*.router|*.roles|*.browser|*.welcome|*.browsing_hidden|*.prefs|*.group_pattern) return 0 ;;
        *.sort|*.sort_bound|*.sort_quit|*.shell_trial|*.status|*.fields|*.search|*.search.spent|*.search_host) return 0 ;;
        *.search_flow|*.search_flow_off|*.search_flow_split|*.search_flow_splitlocal|*.search_flow_shell) return 0 ;;
        *.search_flow_instant|*.search_flow_plain|*.search_stream) return 0 ;;
        *.kinds|*.kinds_search|*.fileinfo|*.tag_edit|*.tag_links|*.notes) return 0 ;;
    esac
    return 1
}

run_row_launch() {
    local row="$1" rep="$2" phase="$3"
    build_row_trials "$row" "$phase"
    build_seed "$row"
    [ "$NO_ART_STORE" = 0 ] || SEED+=(--no-art-store)
    [ "$MATRIX" != miss ] || SEED+=(--no-layouts)
    sandbox prepare-run "${SEED[@]}" || return $?
    run_launch "$LABEL.$row.r$rep.$phase" "$row" "$rep" "$phase"
}

# ----------------------------------------------------------------------------- a sample

# OS-cold, then app-cold, on one run copy. If only the app-cold one is missing and the copy is
# still this sample's, it carries on there.
run_pair() {
    local row="$1" rep="$2" tag="$LABEL.$1.r$2"
    if launch_done "$tag.os" && launch_done "$tag.app"; then
        return 0
    fi
    if ! launch_done "$tag.os" || [ "$(run_owner)" != "$tag" ]; then
        reset_run || return $?
        run_row_launch "$row" "$rep" os || return $?
        set_run_owner "$tag"
    fi
    run_row_launch "$row" "$rep" app
}

run_single() {
    local row="$1" rep="$2"
    launch_done "$LABEL.$row.r$rep.app" && return 0
    run_row_launch "$row" "$rep" app
}

# A cold-hit sample's copy: a fresh one, and a launch that visits the target at the row's anchor and switches away and
# back, so its layout is saved, as the hit matrix's first visiting launch does for its rows (D46's quiet trial first).
cold_hit_prime() {
    local row="$1" rep="$2"
    reset_run || return $?
    build_seed "$row"
    sandbox prepare-run "${SEED[@]}" || return $?
    build_prime_trials "${row%-*}"
    run_launch "$LABEL.prime.$row.r$rep" prime "$rep" prime || return $?
    set_run_owner "$LABEL.$row.r$rep.primed"
}

# A primed copy, a fresh clone of it with its process down, then OS-cold and app-cold on that clone, as run_pair does on
# a fresh clone of base. A clone is new to the OS cache whatever was cached for the copy it came from ("OS-cold hit" in
# docs/OPEN_PATH_PROBE.md), and keeps the layout the first visit saved, so the OS-cold launch is a hit. The host's switch
# first leaves the primed copy as it was, its target never opened, so a fresh clone of it serves again. A crash or a hang
# may not have, so its retry starts from a fresh copy and visits again.
run_cold_hit() {
    local row="$1" rep="$2" tag="$LABEL.$1.r$2" status
    if launch_done "$tag.os" && launch_done "$tag.app"; then
        return 0
    fi
    if ! launch_done "$tag.os" || [ "$(run_owner)" != "$tag" ]; then
        if [ "$(run_owner)" != "$tag.primed" ]; then
            cold_hit_prime "$row" "$rep" || return $?
        fi
        sandbox reclone || return $?
        run_row_launch "$row" "$rep" os
        status=$?
        if [ "$status" != 0 ]; then
            [ "$status" = "$STATUS_HOST_FIRST" ] || set_run_owner "$tag.spent"
            return "$status"
        fi
        set_run_owner "$tag"
    fi
    run_row_launch "$row" "$rep" app
}

run_prime() {
    local anchor anchors first=1 name target
    local -a targets
    [ "$(run_owner)" != "$LABEL.prime" ] || return 0
    reset_run || return $?
    anchors="$(prime_anchors)"
    # One launch per fixture anchor, or one with none if there are only real playlists.
    for anchor in ${anchors:-""}; do
        targets=()
        while IFS= read -r target; do
            [ -z "$target" ] || targets+=("$target")
        done < <(prime_targets "$anchor" "$first")
        name="$LABEL.prime"
        [ "$first" = 1 ] || name="$LABEL.prime.$anchor"
        # Every launch of a cut label is cut, so nothing in this copy ever came over the network.
        build_prime_seed "$anchor" "${targets[0]}"
        if [ "${#SEED[@]}" -gt 0 ]; then
            sandbox prepare-run "${SEED[@]}" || return $?
        fi
        build_prime_trials "${targets[@]}"
        run_launch "$name" prime 0 prime || return $?
        first=0
    done
    set_run_owner "$LABEL.prime"
}

# The two-attempt rule. A refusal isn't a failed test, and doesn't get a second go.
with_retry() {
    local tries=0 host_first=0 status
    while :; do
        "$@"
        status=$?
        [ "$status" != 0 ] || return 0
        if [ "$status" = "$STATUS_HOST_FIRST" ]; then
            host_first=$((host_first + 1))
            if [ "$host_first" -ge "$MAX_HOST_FIRST" ]; then
                fail_exit "the host's switch came before the panel's first rebuild $host_first times on one sample: $*. See \"Cold rows\" in docs/OPEN_PATH_PROBE.md. A rerun with the same label carries on."
            fi
            LAUNCHES_LEFT=$((LAUNCHES_LEFT + 1))
            continue
        fi
        [ "$status" = "$EXIT_FAILED" ] || exit "$status"
        tries=$((tries + 1))
        if [ "$tries" -ge "$MAX_ATTEMPTS" ]; then
            fail_exit "failed twice: $*. A crash or hang counts under the two-attempt rule. See $LOG"
        fi
        say "Retrying once."
    done
}

# Launches to go for a cold-hit sample, by what run_cold_hit would do: 3 with its first visit.
cold_hit_launches_left() {
    local tag="$LABEL.$1.r$2"
    if launch_done "$tag.os" && launch_done "$tag.app"; then
        say 0
    elif launch_done "$tag.os" && [ "$(run_owner)" = "$tag" ]; then
        say 1
    elif [ "$(run_owner)" = "$tag.primed" ]; then
        say 2
    else
        say 3
    fi
}

# Launches to go for the sample, by what run_pair would do.
pair_launches_left() {
    local tag="$LABEL.$1.r$2"
    if launch_done "$tag.os" && launch_done "$tag.app"; then
        say 0
    elif launch_done "$tag.os" && [ "$(run_owner)" = "$tag" ]; then
        say 1
    else
        say 2
    fi
}

# Sets LAUNCHES_LEFT, and prints what's ahead.
print_estimate() {
    local row rep total=0 left=0 seconds=0 prime=0 target extra=0
    local count_phases
    count_phases="$(phases | wc -w | tr -d ' ')"
    [ "$RETURN_TRIAL" = 0 ] || extra="$EST_RETURN_SECONDS"
    [ "$EDITS_TRIAL" = 0 ] || extra=$((extra + EST_EDITS_SECONDS))
    for row in $(selected_rows); do
        target="${row%-*}"
        rep=1
        while [ "$rep" -le "$REPS" ]; do
            total=$((total + count_phases))
            if [ "$MATRIX" = cold-hit ]; then
                local n
                total=$((total + 1))
                n="$(cold_hit_launches_left "$row" "$rep")"
                left=$((left + n))
                if [ "$n" = 3 ]; then
                    prime=$((prime + 1))
                    seconds=$((seconds + EST_FIVE_TRIALS_SECONDS + 2 * EST_COLD_ONLY_SECONDS))
                else
                    seconds=$((seconds + n * EST_COLD_ONLY_SECONDS))
                fi
            elif [ "$count_phases" = 2 ]; then
                local n
                n="$(pair_launches_left "$row" "$rep")"
                left=$((left + n))
                case "$target" in
                    10k|50k)
                        [ "$n" = 0 ] || seconds=$((seconds + EST_FIVE_TRIALS_SECONDS + extra))
                        [ "$n" != 2 ] || seconds=$((seconds + EST_COLD_ONLY_SECONDS))
                        ;;
                    *) seconds=$((seconds + n * EST_COLD_ONLY_SECONDS)) ;;
                esac
            elif ! launch_done "$LABEL.$row.r$rep.app"; then
                left=$((left + 1))
                case "$target" in
                    10k|50k) seconds=$((seconds + EST_FIVE_TRIALS_SECONDS + extra)) ;;
                    *) seconds=$((seconds + EST_COLD_ONLY_SECONDS)) ;;
                esac
            fi
            rep=$((rep + 1))
        done
    done
    if uses_prime; then
        local prime_launches
        prime_launches="$(prime_anchors | wc -l | tr -d ' ')"
        [ "$prime_launches" -gt 0 ] || prime_launches=1
        total=$((total + prime_launches))
        if [ "$left" -gt 0 ] && [ "$(run_owner)" != "$LABEL.prime" ]; then
            prime="$prime_launches"
            left=$((left + prime_launches))
            seconds=$((seconds + prime_launches * EST_FIVE_TRIALS_SECONDS))
        fi
    fi
    LAUNCHES_LEFT="$left"
    local prime_text=""
    [ "$prime" != 1 ] || prime_text=", one of them the first visiting launch"
    [ "$prime" -le 1 ] || prime_text=", $prime of them first visiting launches"
    say "Matrix $MATRIX, label $LABEL: $left launches to run, of $total$prime_text."
    say "Estimate: about $(((seconds + 59) / 60)) min, at about $EST_COLD_ONLY_SECONDS s for a launch with one trial and $EST_FIVE_TRIALS_SECONDS s for one with five. Not measured yet: art over the network and 50k detection decide it."
    say "Load now: $(load_now). Another build during a run means a rerun."
    if [ "$NO_VOLUME" = 1 ]; then
        say "Volume cut: the second process can't reach the music volume. With no covers drawn, from the art store or memory, Visible art has no number and Last art answer is what compares."
    fi
    if [ "$SAMPLE_LOAD_VIEW" = 1 ]; then
        say "Sampled: each sample runs /usr/bin/sample on itself from loadView on, so the report uses none of its timings. Each takes 2 s or more longer."
    fi
    if [ "$MATRIX" = cold-hit ]; then
        say "Each sample: a first visit on a fresh copy, the copy cloned with its process down, then OS-cold and app-cold on the clone. The clones aren't in the estimate: not measured."
    fi
}

run_matrix() {
    local row rep
    check_rows
    preflight
    print_estimate
    if [ "$DRY_RUN" = 0 ]; then
        mkdir -p "$OUTS" || die "can't create $OUTS"
        LOG="$OUTS/$LABEL.log"
    fi
    [ "$LAUNCHES_LEFT" -gt 0 ] || say "Nothing to run."

    if [ "$LAUNCHES_LEFT" -gt 0 ] && uses_prime; then
        with_retry run_prime
    fi
    for row in $(selected_rows); do
        rep=1
        while [ "$rep" -le "$REPS" ]; do
            if [ "$MATRIX" = cold-hit ]; then
                with_retry run_cold_hit "$row" "$rep"
            elif [ "$(phases)" = "os app" ]; then
                with_retry run_pair "$row" "$rep"
            else
                with_retry run_single "$row" "$rep"
            fi
            rep=$((rep + 1))
        done
    done

    run_report
}

# ----------------------------------------------------------------------------- fixtures

fixtures_attempt() {
    local name events created
    reset_run || return $?
    build_fixture_trials
    name="$(next_name fixtures)"
    run_launch fixtures - 0 fixtures || return $?
    if [ "$DRY_RUN" = 0 ]; then
        events="$OUTS/$name/events-$(cat "$OUTS/$name/launch.pid").tsv"
        created="$(grep -c '^# fixture.*status=created' "$events")"
        if [ "$created" != 2 ]; then
            grep '^# fixture' "$events"
            fail_exit "$created of 2 fixtures were created. See the lines above: a short or missing source needs local.conf looked at."
        fi
    fi
    sandbox promote-fixtures
}

run_fixtures() {
    preflight
    if base_has_fixtures; then
        say "base already has the fixtures."
        return 0
    fi
    LAUNCHES_LEFT=1
    say "One launch, on a fresh run copy. Estimate: under a minute."
    if [ "$DRY_RUN" = 0 ]; then
        mkdir -p "$OUTS" || die "can't create $OUTS"
        LOG="$OUTS/fixtures.log"
    fi
    with_retry fixtures_attempt
    if [ "$DRY_RUN" = 0 ]; then
        say "Fixtures are in base."
    fi
}

# ------------------------------------------------------------------------- the shadow check

# The fixtures hold what's in the real rows and more, and the real rows are what the fixtures don't reach.
build_shadow_trials() {
    local target
    TRIALS_JSON=""
    TRIALS_TEXT=""
    ART_EXPECT=any
    # The host's own switch and what it brings land first (D46).
    add_trial quiet 10k shadow shadow any
    for target in 50k 10k p4 p2 cached; do
        add_trial shadow "$target" shadow shadow any
    done
}

shadow_attempt() {
    reset_run || return $?
    build_shadow_trials
    run_launch "$LABEL.shadow.r1.app" shadow 1 app
}

run_report() {
    if [ "$DRY_RUN" = 1 ]; then
        say "  probe_report.py $OUTS --label $LABEL"
        return 0
    fi
    "$REPORT" "$OUTS" --label "$LABEL" || fail_exit "the report failed. The launches are saved; rerun: $REPORT $OUTS --label $LABEL"
    say "Report: $OUTS/$LABEL.report.md"
}

run_shadow() {
    preflight
    LAUNCHES_LEFT=1
    if [ "$DRY_RUN" = 0 ]; then
        mkdir -p "$OUTS" || die "can't create $OUTS"
        LOG="$OUTS/$LABEL.log"
    fi
    if launch_done "$LABEL.shadow.r1.app"; then
        say "Nothing to run."
    else
        say "One launch, on a fresh run copy. Estimate: under a minute, not measured yet."
        with_retry shadow_attempt
    fi
    run_report
}

# ------------------------------------------------------------------------ the in-flight trial

build_inflight_trials() {
    TRIALS_JSON=""
    TRIALS_TEXT=""
    ART_EXPECT=any
    # The host's own switch and what it brings land first (D46), and it's the 10k fixture that opens.
    add_trial quiet 10k inflight inflight any
    add_trial inflight 50k none inflight miss
}

# A try starts from nothing: no layout file and no anchor on the 50k fixture. Its window is read on main, and the whole
# list on the worker, which is the read this quits in.
inflight_attempt() {
    reset_run || return $?
    build_seed 10k-none
    sandbox prepare-run "${SEED[@]}" || return $?
    build_inflight_trials
    run_launch "$LABEL.inflight.r$1.app" inflight "$1" app
}

# What a finished try's events show: overlap, no_overlap or no_quit.
inflight_verdict() {
    local dir verdict=no_quit
    for dir in "$OUTS/$1".a*/; do
        [ -f "${dir}measure.done" ] || continue
        verdict="$("$REPORT" --inflight-verdict "${dir%/}")" || fail_exit "the report couldn't read $dir"
    done
    say "$verdict"
}

run_inflight() {
    local try=1 tag verdict=""
    preflight
    LAUNCHES_LEFT="$INFLIGHT_TRIES"
    if [ "$DRY_RUN" = 0 ]; then
        mkdir -p "$OUTS" || die "can't create $OUTS"
        LOG="$OUTS/$LABEL.log"
    fi
    say "Up to $INFLIGHT_TRIES launches, each on a fresh run copy. Estimate: under a minute each, a little over if no hop finds its query out, not measured yet."
    while [ "$try" -le "$INFLIGHT_TRIES" ]; do
        tag="$LABEL.inflight.r$try.app"
        launch_done "$tag" || with_retry inflight_attempt "$try"
        if [ "$DRY_RUN" = 1 ]; then
            say "  A try that shows no overlap runs again, up to $INFLIGHT_TRIES."
            break
        fi
        verdict="$(inflight_verdict "$tag")"
        case "$verdict" in
            overlap)
                say "Try $try: the quit overlapped a query, and it quit clean."
                break
                ;;
            no_overlap) say "Try $try: its query had come back before the quit was asked for, so no overlap." ;;
            *) fail_exit "try $try has no quit_requested in its events: $tag." ;;
        esac
        try=$((try + 1))
    done
    run_report
    [ "$DRY_RUN" = 1 ] || [ "$verdict" = overlap ] || fail_exit "no overlap in $INFLIGHT_TRIES tries. That's a test failure, and S18 waits on a pass."
}

# ------------------------------------------------------------------------ the estimated trial

# Each style, the shot panel's way, with glass off so what's drawn has a background. Or it quits where it's held.
build_estimated_trials() {
    local rep="$1" extra=', "styles": [0, 1, 2, 3], "settings": {"glass_background": 0}'
    TRIALS_JSON=""
    TRIALS_TEXT=""
    ART_EXPECT=any
    [ "$rep" != 2 ] || extra=', "quit_held": true'
    # The host's own switch and what it brings land first (D46), and it's the 10k fixture that opens.
    add_trial quiet 10k estimated estimated any
    add_trial estimated 50k deep estimated miss "$ANCHOR_DEEP_50K" "$extra"
}

# A fresh copy has no layout file, and this gives it the anchors, so the window lands deep with estimated groups each side.
estimated_attempt() {
    reset_run || return $?
    build_seed 10k-deep
    sandbox prepare-run "${SEED[@]}" || return $?
    build_estimated_trials "$1"
    QUIT_CHECK=0
    [ "$1" != 2 ] || QUIT_CHECK=1
    run_launch "$LABEL.estimated.r$1.app" estimated "$1" app
}

# What a finished launch's checks came to: pass, or fail and which.
estimated_verdict() {
    local dir
    for dir in "$OUTS/$1".a*/; do
        [ -f "${dir}measure.done" ] || continue
        "$REPORT" --estimated-verdict "${dir%/}" || fail_exit "the report couldn't read $dir"
    done
}

run_estimated() {
    local rep verdict failed=0
    preflight
    LAUNCHES_LEFT=2
    DECORATOR=(--decorator)
    if [ "$DRY_RUN" = 0 ]; then
        mkdir -p "$OUTS" || die "can't create $OUTS"
        LOG="$OUTS/$LABEL.log"
    fi
    say "Two launches, each on a fresh run copy: the trial, then a quit with the worker held. Estimate: a few minutes for the first, under a minute for the second, not measured yet."
    for rep in 1 2; do
        launch_done "$LABEL.estimated.r$rep.app" || with_retry estimated_attempt "$rep"
    done
    run_report
    if [ "$DRY_RUN" = 1 ]; then
        say "  The images land in $OUTS/$LABEL.estimated.r1.app.a<n>/estimated-*.png"
        return
    fi
    for rep in 1 2; do
        verdict="$(estimated_verdict "$LABEL.estimated.r$rep.app")"
        say "Launch $rep: $verdict"
        [ "${verdict%%:*}" = pass ] || failed=1
    done
    say "The images: $(ls -d "$OUTS/$LABEL".estimated.r1.app.a*/ | tail -1)estimated-*.png"
    [ "$failed" = 0 ] || fail_exit "a check of the estimated state failed. See the report's \"Estimated groups, held\"."
}

# ------------------------------------------------------------------------------ the knob trial

build_knob_trials() {
    TRIALS_JSON=""
    TRIALS_TEXT=""
    ART_EXPECT=any
    # The host's own switch and what it brings land first (D46), and it's the 10k fixture that opens.
    add_trial quiet 10k knob knob any
    add_trial knob 50k deep knob miss "$ANCHOR_DEEP_50K"
}

# As the estimated trial's: a fresh copy has no layout file, and this gives it the anchors, so the window lands deep.
knob_attempt() {
    reset_run || return $?
    build_seed 10k-deep
    sandbox prepare-run "${SEED[@]}" || return $?
    build_knob_trials
    QUIT_CHECK=0
    run_launch "$LABEL.knob.r1.app" knob 1 app
}

# What a finished launch's checks came to: pass, or fail and which.
knob_verdict() {
    local dir
    for dir in "$OUTS/$1".a*/; do
        [ -f "${dir}measure.done" ] || continue
        "$REPORT" --knob-verdict "${dir%/}" || fail_exit "the report couldn't read $dir"
    done
}

run_knob() {
    local verdict
    preflight
    LAUNCHES_LEFT=1
    if [ "$DRY_RUN" = 0 ]; then
        mkdir -p "$OUTS" || die "can't create $OUTS"
        LOG="$OUTS/$LABEL.log"
    fi
    say "One launch on a fresh run copy. Estimate: under a minute, not measured yet."
    launch_done "$LABEL.knob.r1.app" || with_retry knob_attempt
    run_report
    [ "$DRY_RUN" = 0 ] || return 0
    verdict="$(knob_verdict "$LABEL.knob.r1.app")"
    say "Knob held: $verdict"
    [ "${verdict%%:*}" = pass ] || fail_exit "a check of the knob trial failed. See the report's \"Knob held\"."
}

# ----------------------------------------------------------------------------- list operations

# The host's own switch and what it brings land first (D46), on the 10k fixture, whose first tracks the scratch playlists
# are made from.
build_listops_trials() {
    TRIALS_JSON=""
    TRIALS_TEXT=""
    ART_EXPECT=any
    add_trial quiet 10k listops listops any
    add_trial listops 10k listops listops any
}

# Always a fresh copy, so every label starts from base's lists, queue and undo history, which each step's state rests on.
listops_attempt() {
    local index
    reset_run || return $?
    index="$(target_index 10k)"
    sandbox prepare-run --active "${index:-0}" || return $?
    build_listops_trials
    QUIT_CHECK=0
    run_launch "$LABEL.listops.r1.app" listops 1 app
}

listops_summary() {
    local dir
    for dir in "$OUTS/$1".a*/; do
        [ -f "${dir}measure.done" ] || continue
        "$REPORT" --listops-summary "${dir%/}" || fail_exit "the report couldn't read $dir"
    done
}

run_listops() {
    preflight
    LAUNCHES_LEFT=1
    if [ "$DRY_RUN" = 0 ]; then
        mkdir -p "$OUTS" || die "can't create $OUTS"
        LOG="$OUTS/$LABEL.log"
    fi
    say "One launch on a fresh run copy. Estimate: under a minute, not measured yet."
    launch_done "$LABEL.listops.r1.app" || with_retry listops_attempt
    run_report
    [ "$DRY_RUN" = 0 ] || return 0
    say "List operations: $(listops_summary "$LABEL.listops.r1.app")"
    say "To hold it against another label: $REPORT $OUTS --label $LABEL --compare <label>"
}

# ---------------------------------------------------------------------- the background builder

# Its pass, waited out after the host's own switch. Nothing is opened: the host's active playlist is what opens.
build_builder_trials() {
    TRIALS_JSON=""
    TRIALS_TEXT=""
    ART_EXPECT=any
    add_trial quiet 10k builder builder any
    add_trial builder 10k builder builder any
}

# r1 on a fresh copy, r2 on the same one with the OS cache warm. Both with no layout file, so every playlist the
# builder's rules allow is built.
builder_attempt() {
    local rep="$1"
    if [ "$rep" = 1 ] || [ "$(run_owner)" != "$LABEL.builder" ]; then
        reset_run || return $?
        set_run_owner "$LABEL.builder"
    fi
    sandbox prepare-run --no-layouts || return $?
    build_builder_trials
    BUILDER_PLAN=true
    LAUNCH_EXTRA_WAIT="$BUILDER_WAIT_SECONDS"
    run_launch "$LABEL.builder.r$rep.$([ "$rep" = 1 ] && say os || say app)" builder "$rep" "$([ "$rep" = 1 ] && say os || say app)"
}

run_background_builder() {
    local rep
    preflight
    LAUNCHES_LEFT=2
    if [ "$DRY_RUN" = 0 ]; then
        mkdir -p "$OUTS" || die "can't create $OUTS"
        LOG="$OUTS/$LABEL.log"
    fi
    say "Two launches on one run copy, the first fresh. Each waits for the builder's pass, up to $((BUILDER_WAIT_SECONDS / 60)) min. Estimate: a few minutes each, not measured yet."
    for rep in 1 2; do
        launch_done "$LABEL.builder.r$rep.$([ "$rep" = 1 ] && say os || say app)" || with_retry builder_attempt "$rep"
    done
    run_report
}

# A sample of --builder-switch: the cached playlist opens, both fixtures have their deep anchors, and no layout file is
# left, so the 50k open is a miss at 40,000. With the builder, it builds the 10k fixture first, and the open comes once a
# chunk of that is read.
build_builder_switch_trials() {
    local with="$1"
    TRIALS_JSON=""
    TRIALS_TEXT=""
    ART_EXPECT=any
    add_trial quiet cached builder builder any
    if [ "$with" = 1 ]; then
        add_trial switch 50k deep-build first miss "$ANCHOR_DEEP_50K" ', "during_build": true'
    else
        add_trial switch 50k deep first miss "$ANCHOR_DEEP_50K"
    fi
}

builder_switch_seed() {
    build_seed 10k-deep
    SEED=(--active "$(target_index cached)" "${SEED[@]:2}" --no-layouts)
}

builder_switch_attempt() {
    local rep="$1" with="$2" row
    row="$([ "$with" = 1 ] && say build || say nobuild)"
    builder_switch_seed
    sandbox prepare-run "${SEED[@]}" || return $?
    build_builder_switch_trials "$with"
    BUILDER_PLAN=""
    [ "$with" = 0 ] || BUILDER_PLAN='{"first": "probe 10k"}'
    LAUNCH_EXTRA_WAIT=0
    run_launch "$LABEL.$row.r$rep.app" "$row" "$rep" app
}

# Warms the OS cache for both fixtures, as --matrix miss's first launch does, on a fresh copy.
builder_switch_prime() {
    [ "$(run_owner)" != "$LABEL.prime" ] || return 0
    reset_run || return $?
    builder_switch_seed
    sandbox prepare-run "${SEED[@]}" || return $?
    build_prime_trials cached 10k 50k
    BUILDER_PLAN=""
    LAUNCH_EXTRA_WAIT=0
    run_launch "$LABEL.prime" prime 0 prime || return $?
    set_run_owner "$LABEL.prime"
}

run_builder_switch() {
    local rep with left=0
    preflight
    for rep in $(seq 1 "$BUILDER_SWITCH_REPS"); do
        launch_done "$LABEL.build.r$rep.app" || left=$((left + 1))
        launch_done "$LABEL.nobuild.r$rep.app" || left=$((left + 1))
    done
    [ "$left" = 0 ] || [ "$(run_owner)" = "$LABEL.prime" ] || left=$((left + 1))
    LAUNCHES_LEFT="$left"
    if [ "$DRY_RUN" = 0 ]; then
        mkdir -p "$OUTS" || die "can't create $OUTS"
        LOG="$OUTS/$LABEL.log"
    fi
    say "$left launches: a warming one if the copy isn't this label's, then $BUILDER_SWITCH_REPS pairs, with the builder and without. Estimate: about a minute each, not measured yet."
    if [ "$left" -gt 0 ]; then
        with_retry builder_switch_prime
    fi
    for rep in $(seq 1 "$BUILDER_SWITCH_REPS"); do
        for with in 1 0; do
            launch_done "$LABEL.$([ "$with" = 1 ] && say build || say nobuild).r$rep.app" || with_retry builder_switch_attempt "$rep" "$with"
        done
    done
    run_report
}

# Up to three tries, as --inflight, each on a fresh copy with no layout file, and nothing opened: the first hop from the
# builder's reads with its read still out quits.
builder_inflight_attempt() {
    reset_run || return $?
    sandbox prepare-run --no-layouts || return $?
    TRIALS_JSON=""
    TRIALS_TEXT=""
    ART_EXPECT=any
    add_trial quiet 10k inflight inflight any
    add_trial inflight 10k builder inflight any "" ', "reads": "builder"'
    BUILDER_PLAN=true
    LAUNCH_EXTRA_WAIT=0
    run_launch "$LABEL.inflight.r$1.app" inflight "$1" app
}

run_builder_inflight() {
    local try=1 tag verdict=""
    preflight
    LAUNCHES_LEFT="$INFLIGHT_TRIES"
    if [ "$DRY_RUN" = 0 ]; then
        mkdir -p "$OUTS" || die "can't create $OUTS"
        LOG="$OUTS/$LABEL.log"
    fi
    say "Up to $INFLIGHT_TRIES launches, each on a fresh run copy. Estimate: under a minute each, as the builder starts some seconds after the first open, not measured yet."
    while [ "$try" -le "$INFLIGHT_TRIES" ]; do
        tag="$LABEL.inflight.r$try.app"
        launch_done "$tag" || with_retry builder_inflight_attempt "$try"
        if [ "$DRY_RUN" = 1 ]; then
            say "  A try that shows no overlap runs again, up to $INFLIGHT_TRIES."
            break
        fi
        verdict="$(inflight_verdict "$tag")"
        case "$verdict" in
            overlap)
                say "Try $try: the quit overlapped one of the builder's reads, and it quit clean."
                break
                ;;
            no_overlap) say "Try $try: its read had come back before the quit was asked for, so no overlap." ;;
            *) fail_exit "try $try has no quit_requested in its events: $tag." ;;
        esac
        try=$((try + 1))
    done
    run_report
    [ "$DRY_RUN" = 1 ] || [ "$verdict" = overlap ] || fail_exit "no overlap with the builder's reads in $INFLIGHT_TRIES tries. That's a test failure."
}

# ---------------------------------------------------------------------------------- the panels

# A fresh copy given the layout, and the component if asked, then the panels trial: no quiet first, as the trial waits for
# the first draw and the panels' quiet itself. Owned at once: the copy holds the layout from here, whatever the launch does.
panels_attempt() {
    local -a prepare=(--layout "$PANELS_LAYOUT")
    reset_run || return $?
    prepare+=(${PANELS_ADD[@]+"${PANELS_ADD[@]}"})
    [ "$NO_ART_STORE" = 0 ] || prepare+=(--no-art-store)
    sandbox prepare-run "${prepare[@]}" || return $?
    set_run_owner "$LABEL.panels"
    # The fixtures by name, for every panel line's ref (W2), and the bound steps for a bound layout.
    TRIALS_JSON="{\"kind\": \"panels\", \"hold_s\": $PANELS_HOLD$([ "$PANELS_MENU_PREVIEW" = 0 ] || printf ', \"menu_preview\": 1'), \"f10k\": {$(target_fields 10k)}, \"f50k\": {$(target_fields 50k)}$([ -z "$PANELS_BOUND" ] || printf ', \"bound_steps\": 1, \"bound_layout\": \"%s\"' "$PANELS_BOUND")$([ -z "$PANELS_ROLE" ] || printf ', \"role_panels\": 1')$([ "$PANELS_ROLE_STEPS" = 0 ] || printf ', \"role_steps\": 1')$([ "$PANELS_PINNED" = 0 ] || printf ', \"global_rows\": 1')}"
    TRIALS_TEXT="panels, held $PANELS_HOLD s$([ "$PANELS_PINNED" = 0 ] || printf ', then global_rows (display_style 1)')$([ -z "$PANELS_BOUND" ] || printf ', then the bound steps')$([ -z "$PANELS_ROLE" ] || printf ', role panels with Browsing off')$([ "$PANELS_ROLE_STEPS" = 0 ] || printf ', then the role steps (mode 1, 0, 1)')$([ "$PANELS_MENU_PREVIEW" = 0 ] || printf ', then the menu preview')"
    ART_EXPECT=any
    QUIT_CHECK=1
    LAUNCH_EXTRA_WAIT="$PANELS_HOLD"
    run_launch "$LABEL.panels.r1.app" panels 1 app
}

panels_summary() {
    local dir
    for dir in "$OUTS/$1".a*/; do
        [ -f "${dir}measure.done" ] || continue
        "$REPORT" --panels-summary "${dir%/}" || fail_exit "the report couldn't read $dir"
    done
}

# What a finished launch's bound steps came to (W2): the bound verdict for bound-pair, mixed for bound-mixed.
bound_verdict() {
    local dir
    for dir in "$OUTS/$1".a*/; do
        [ -f "${dir}measure.done" ] || continue
        "$REPORT" "--$2-verdict" "${dir%/}" || fail_exit "the report couldn't read $dir"
    done
}

# What a finished launch's role panels came to (W14): pass, or fail and which checks.
role_panels_verdict() {
    local dir
    for dir in "$OUTS/$1".a*/; do
        [ -f "${dir}measure.done" ] || continue
        "$REPORT" --role-panels-verdict "${dir%/}" || fail_exit "the report couldn't read $dir"
    done
}

# What a finished launch's pinned style came to (W8): pass, or fail and which checks.
styles_pinned_verdict() {
    local dir
    for dir in "$OUTS/$1".a*/; do
        [ -f "${dir}measure.done" ] || continue
        "$REPORT" --styles-pinned-verdict "${dir%/}" || fail_exit "the report couldn't read $dir"
    done
}

# What a finished launch's menu preview came to: pass, or fail and which checks.
menu_preview_verdict() {
    local dir
    for dir in "$OUTS/$1".a*/; do
        [ -f "${dir}measure.done" ] || continue
        "$REPORT" --menu-preview-verdict "${dir%/}" || fail_exit "the report couldn't read $dir"
    done
}

run_panels() {
    preflight
    LAUNCHES_LEFT=1
    if [ "$DRY_RUN" = 0 ]; then
        mkdir -p "$OUTS" || die "can't create $OUTS"
        LOG="$OUTS/$LABEL.log"
    fi
    if launch_done "$LABEL.panels.r1.app"; then
        say "Nothing to run."
    else
        say "One launch on a fresh run copy with the layout $(basename "$PANELS_LAYOUT")$([ "${#PANELS_ADD[@]}" = 0 ] || printf ' and %s' "${PANELS_ADD[1]}"). Estimate: about 2 min$([ "$PANELS_HOLD" = 0 ] || printf ' and the %s s hold' "$PANELS_HOLD"), not measured yet."
        with_retry panels_attempt
    fi
    run_report
    if [ "$DRY_RUN" = 1 ]; then
        say "  The window's images land in $OUTS/$LABEL.panels.r1.app.a<n>/panels-<step>.png"
        [ -z "$PANELS_ROLE" ] || say "  probe_report.py --role-panels-verdict $OUTS/$LABEL.panels.r1.app.a<n>"
        [ "$PANELS_PINNED" = 0 ] || say "  probe_report.py --styles-pinned-verdict $OUTS/$LABEL.panels.r1.app.a<n>"
        return 0
    fi
    say "Panels: $(panels_summary "$LABEL.panels.r1.app")"
    say "The window's images: $(ls -d "$OUTS/$LABEL".panels.r1.app.a*/ | tail -1)panels-*.png"
    local failed=""
    if [ "$PANELS_MENU_PREVIEW" = 1 ]; then
        local verdict
        verdict="$(menu_preview_verdict "$LABEL.panels.r1.app")"
        say "Menu preview: $verdict"
        say "Its renders: $(ls -d "$OUTS/$LABEL".panels.r1.app.a*/ | tail -1)menu_preview-*.png"
        [ "${verdict%%:*}" = pass ] || failed="a check of the menu preview failed. See the report's \"Panels\"."
    fi
    case "$PANELS_BOUND" in
        pair|mixed)
            local which bound
            which="$([ "$PANELS_BOUND" = pair ] && say bound || say mixed)"
            bound="$(bound_verdict "$LABEL.panels.r1.app" "$which")"
            say "Bound panels, the $which verdict: $bound"
            [ "${bound%%:*}" = pass ] || failed="${failed:+$failed }a check of the $which verdict failed. See the report's \"Bound panels\"."
            ;;
    esac
    if [ -n "$PANELS_ROLE" ]; then
        local roles
        roles="$(role_panels_verdict "$LABEL.panels.r1.app")"
        say "Role panels: $roles"
        [ "${roles%%:*}" = pass ] || failed="${failed:+$failed }a check of the role panels failed. See the report's \"Role panels\"."
    fi
    if [ "$PANELS_PINNED" = 1 ]; then
        local pinned
        pinned="$(styles_pinned_verdict "$LABEL.panels.r1.app")"
        say "Pinned style: $pinned"
        [ "${pinned%%:*}" = pass ] || failed="${failed:+$failed }a check of the pinned style failed. See the report's \"Pinned style\"."
    fi
    [ -z "$failed" ] || fail_exit "$failed"
}

# ------------------------------------------------------------------------------ the bound edits

# W2: X1's replace on a playlist a bound panel shows while another is active. One launch on a fresh copy with bound-one.txt,
# the 50k fixture active and both fixtures at their deep anchors; a quiet trial, then the edits trial's bound variant, which
# makes the 50k fixture active itself if the host's own switch went elsewhere.
bound_edits_attempt() {
    local guid_10k guid_50k
    reset_run || return $?
    guid_10k="$(name_guid "probe 10k")"
    guid_50k="$(name_guid "probe 50k")"
    sandbox prepare-run --layout "$SCRIPT_DIR/layouts/bound-one.txt" --active "$(target_index 50k | grep . || echo 0)" \
        --anchor "${guid_10k:-00000000-0000-0000-0000-000000000000}" "$ANCHOR_DEEP_10K" 0.0 \
        --anchor "${guid_50k:-00000000-0000-0000-0000-000000000000}" "$ANCHOR_DEEP_50K" 0.0 || return $?
    set_run_owner "$LABEL.bound-10k"
    ART_EXPECT=any
    TRIALS_JSON="{\"kind\": \"quiet\", \"label\": \"50k\", \"anchor\": \"deep\", \"visit\": \"quiet\", \"expect\": \"any\", \"expect_art\": \"any\", $(target_fields 50k)}, {\"kind\": \"edits\", \"label\": \"bound-10k\", \"anchor\": \"deep\", \"visit\": \"edits\", \"expect\": \"any\", \"expect_art\": \"any\", $(target_fields 10k), \"bound\": 1, \"active\": {$(target_fields 50k)}, \"replace_with\": {$(target_fields 50k)}}"
    TRIALS_TEXT="quiet 50k, edits bound-10k: replace, update_content and same count, each put back"
    run_launch "$LABEL.bound-10k.r1.app" bound-10k 1 app
}

run_bound_edits() {
    local dir verdict
    preflight
    LAUNCHES_LEFT=1
    if [ "$DRY_RUN" = 0 ]; then
        mkdir -p "$OUTS" || die "can't create $OUTS"
        LOG="$OUTS/$LABEL.log"
    fi
    if launch_done "$LABEL.bound-10k.r1.app"; then
        say "Nothing to run."
    else
        say "One launch on a fresh run copy with bound-one.txt and the 50k fixture active. Estimate: about 4 min, not measured yet."
        with_retry bound_edits_attempt
    fi
    run_report
    if [ "$DRY_RUN" = 1 ]; then
        say "  probe_report.py --bound-edits-verdict $OUTS/$LABEL.bound-10k.r1.app.a<n>"
        return 0
    fi
    for dir in "$OUTS/$LABEL".bound-10k.r1.app.a*/; do
        [ -f "${dir}measure.done" ] || continue
        verdict="$("$REPORT" --bound-edits-verdict "${dir%/}")" || fail_exit "the report couldn't read $dir"
    done
    say "Bound edits: $verdict"
    [ "${verdict%%:*}" = pass ] || fail_exit "a check of the bound edits failed. See the report's \"Bound panels\"."
}

# ---------------------------------------------------------------------------------- the router

# W12: the play router in mode 1 with no playback, one launch on a fresh copy with the 10k fixture active. The plan pins
# jl.browsing.enabled to 1 through pin_settings, the probe's run-wide pin (D230), which every other plan leaves at 0. Owned at
# once: the trial writes the router's owner keys into the copy's config.
router_attempt() {
    local index
    reset_run || return $?
    index="$(target_index 10k)"
    sandbox prepare-run --active "${index:-0}" || return $?
    set_run_owner "$LABEL.router"
    ART_EXPECT=any
    STYLE_PIN_JSON='{"jl.browsing.enabled": 1}'
    TRIALS_JSON="{\"kind\": \"router\", \"f10k\": {$(target_fields 10k)}, \"f50k\": {$(target_fields 50k)}}"
    TRIALS_TEXT="router: ensure, show, forks through the lock, undo, Option+Return with no Browser panel in view, the Finder step, the queue verbs, mode 0, cleanup"
    run_launch "$LABEL.router.r1.app" router 1 app
}

# W15: the second launch, on its own fresh copy with role-trio.txt and the 10k fixture active, Browsing pinned on. Its role
# panels make Browser and Now Playing at their open, and the trial's steps go through them (the plan's "panels": 1): Return
# and Space in the Browser panel, Cmd+Z in both, Q by handle; then Option+Return in the plain panel, the Browser panel in
# view (S21). Nothing starts playback.
router_panels_attempt() {
    local index
    reset_run || return $?
    index="$(target_index 10k)"
    sandbox prepare-run --layout "$SCRIPT_DIR/layouts/role-trio.txt" --active "${index:-0}" || return $?
    set_run_owner "$LABEL.router"
    ART_EXPECT=any
    STYLE_PIN_JSON='{"jl.browsing.enabled": 1}'
    TRIALS_JSON="{\"kind\": \"router\", \"panels\": 1, \"f10k\": {$(target_fields 10k)}, \"f50k\": {$(target_fields 50k)}}"
    TRIALS_TEXT="router with role-trio.txt: the panels' playlists, Return and Space in the Browser panel, Cmd+Z in both panels, Q by handle, Option+Return's Show in the plain panel, Backspace there and in the Browser panel, a drop each way between them, cleanup"
    run_launch "$LABEL.router.r2.app" router 2 app
}

# The newest finished attempt's verdict of one router launch into ROUTER_VERDICT, empty for none. Not in a command
# substitution, so a report that can't read a folder stops the driver.
router_launch_verdict() {
    local dir
    ROUTER_VERDICT=""
    for dir in "$OUTS/$1".a*/; do
        [ -f "${dir}measure.done" ] || continue
        ROUTER_VERDICT="$("$REPORT" --router-verdict "${dir%/}")" || fail_exit "the report couldn't read $dir"
    done
}

run_router() {
    local verdict panels
    preflight
    LAUNCHES_LEFT=2
    if [ "$DRY_RUN" = 0 ]; then
        mkdir -p "$OUTS" || die "can't create $OUTS"
        LOG="$OUTS/$LABEL.log"
    fi
    if launch_done "$LABEL.router.r1.app"; then
        say "Launch 1: nothing to run."
    else
        say "Launch 1 on a fresh run copy with the 10k fixture active and Browsing pinned on. Estimate: about 2 min, not measured yet."
        with_retry router_attempt
    fi
    if launch_done "$LABEL.router.r2.app"; then
        say "Launch 2: nothing to run."
    else
        say "Launch 2 on a fresh run copy with role-trio.txt, the 10k fixture active and Browsing pinned on. Estimate: about 2 min, not measured yet."
        with_retry router_panels_attempt
    fi
    run_report
    if [ "$DRY_RUN" = 1 ]; then
        say "  probe_report.py --router-verdict $OUTS/$LABEL.router.r1.app.a<n>"
        say "  probe_report.py --router-verdict $OUTS/$LABEL.router.r2.app.a<n>"
        return 0
    fi
    router_launch_verdict "$LABEL.router.r1.app"
    verdict="$ROUTER_VERDICT"
    router_launch_verdict "$LABEL.router.r2.app"
    panels="$ROUTER_VERDICT"
    say "Router: $verdict"
    say "Router with role-trio.txt: $panels"
    [ "${verdict%%:*}" = pass ] && [ "${panels%%:*}" = pass ] ||
        fail_exit "a check of the router trial failed. See the report's \"Router\"."
}

# ---------------------------------------------------------------------------------- the roles

# W13: the router's role playlists across a restart, with no playback. Each launch has the 10k fixture active and pins
# jl.browsing.enabled to 1 through pin_settings (D230); the plan's part says which half of the trial it runs. From W14 part 2
# has role-pair.txt as its layout, so its role panels show what the startup scan found.
roles_launch() {
    local part="$1" index
    local -a prepare=()
    index="$(target_index 10k)"
    [ "$part" = 1 ] || prepare=(--layout "$SCRIPT_DIR/layouts/role-pair.txt")
    sandbox prepare-run ${prepare[@]+"${prepare[@]}"} --active "${index:-0}" || return $?
    ART_EXPECT=any
    STYLE_PIN_JSON='{"jl.browsing.enabled": 1}'
    TRIALS_JSON="{\"kind\": \"roles\", \"part\": $part, \"f10k\": {$(target_fields 10k)}, \"f50k\": {$(target_fields 50k)}}"
    if [ "$part" = 1 ]; then
        TRIALS_TEXT="roles, part 1: ensure, show, a copy of the Browser, the Browser removed and restored from the recycler, then quit with them"
    else
        TRIALS_TEXT="roles, part 2 with role-pair.txt: the startup scan and its panels, K3's copy made with Browsing off, K15's Finder rule, cleanup"
    fi
    run_launch "$LABEL.roles.r$part.app" roles "$part" app
}

# W14: launch 3, on a fresh copy with role-pair.txt and nothing pinned but what every run pins, so Browsing is off: the
# panels trial, whose role panels must say "Browsing is off", and the census, which must read untouched.
roles_third_attempt() {
    reset_run || return $?
    sandbox prepare-run --layout "$SCRIPT_DIR/layouts/role-pair.txt" || return $?
    set_run_owner "$LABEL.roles"
    STYLE_PIN_JSON=""
    TRIALS_JSON="{\"kind\": \"panels\", \"hold_s\": 0, \"f10k\": {$(target_fields 10k)}, \"f50k\": {$(target_fields 50k)}, \"role_panels\": 1}"
    TRIALS_TEXT="roles, launch 3: a fresh copy with role-pair.txt and Browsing off, the panels trial"
    ART_EXPECT=any
    QUIT_CHECK=1
    LAUNCH_EXTRA_WAIT=0
    run_launch "$LABEL.roles.r3.app" panels 3 app
}

# Both launches, the first on a fresh copy, owned at once: part 2 reads what part 1 left in it, so a failed launch of
# either runs the pair again from a fresh copy.
roles_attempt() {
    reset_run || return $?
    set_run_owner "$LABEL.roles"
    roles_launch 1 || return $?
    roles_launch 2
}

# A launch's newest attempt that finished (measure.done), or nothing.
roles_latest() {
    local dir found=""
    for dir in "$OUTS/$1".a*/; do
        [ -f "${dir}measure.done" ] && found="${dir%/}"
    done
    say "$found"
}

run_roles() {
    local first second third verdict
    preflight
    LAUNCHES_LEFT=3
    if [ "$DRY_RUN" = 0 ]; then
        mkdir -p "$OUTS" || die "can't create $OUTS"
        LOG="$OUTS/$LABEL.log"
    fi
    if launch_done "$LABEL.roles.r1.app" && launch_done "$LABEL.roles.r2.app"; then
        say "The pair: nothing to run."
    else
        say "Two launches on one run copy, the first fresh, each with the 10k fixture active and Browsing pinned on. Estimate: about 2 min each, not measured yet."
        with_retry roles_attempt
    fi
    if launch_done "$LABEL.roles.r3.app"; then
        say "Launch 3: nothing to run."
    else
        say "Launch 3 on a fresh run copy with role-pair.txt and Browsing off. Estimate: about 2 min, not measured yet."
        with_retry roles_third_attempt
    fi
    run_report
    if [ "$DRY_RUN" = 1 ]; then
        say "  probe_report.py --roles-verdict $OUTS/$LABEL.roles.r1.app.a<n> $OUTS/$LABEL.roles.r2.app.a<n> $OUTS/$LABEL.roles.r3.app.a<n>"
        return 0
    fi
    first="$(roles_latest "$LABEL.roles.r1.app")"
    second="$(roles_latest "$LABEL.roles.r2.app")"
    third="$(roles_latest "$LABEL.roles.r3.app")"
    [ -n "$first" ] && [ -n "$second" ] && [ -n "$third" ] || fail_exit "no finished set of three roles launches for $LABEL"
    verdict="$("$REPORT" --roles-verdict "$first" "$second" "$third")" || fail_exit "the report couldn't read $first, $second and $third"
    say "Roles: $verdict"
    [ "${verdict%%:*}" = pass ] || fail_exit "a check of the roles trial failed. See the report's \"Roles\"."
}

# ---------------------------------------------------------------------------------- the browser

# W18: the Browser's replace and a 200k Browser, with no playback. Each launch on a fresh copy with roles-browser.txt, its one
# role:browser panel making the Browser at its open, and the 10k fixture active; the plan pins jl.browsing.enabled to 1
# (D230). Three trials: the edits trial's browser variant (the Shows, each timed as X1's replace), the flick on the 200k
# Browser it leaves, and the browser trial (the fork at 200k through the router's lock, then the cleanup). Owned at once:
# the router writes its owner keys into the copy.
browser_attempt() {
    local rep="$1" index
    reset_run || return $?
    index="$(target_index 10k)"
    sandbox prepare-run --layout "$SCRIPT_DIR/layouts/roles-browser.txt" --active "${index:-0}" || return $?
    set_run_owner "$LABEL.browser"
    ART_EXPECT=any
    STYLE_PIN_JSON='{"jl.browsing.enabled": 1}'
    TRIALS_JSON="{\"kind\": \"edits\", \"label\": \"browser\", \"anchor\": \"top\", \"visit\": \"edits\", \"expect\": \"any\", \"expect_art\": \"any\", \"browser\": 1, \"f10k\": {$(target_fields 10k)}, \"f50k\": {$(target_fields 50k)}}, {\"kind\": \"flick\", \"label\": \"browser-200k\", \"anchor\": \"top\", \"visit\": \"flick\", \"expect\": \"any\", \"expect_art\": \"any\", \"browser\": 1, \"steps\": 40, \"step_ms\": 16, \"step_points\": 400}, {\"kind\": \"browser\", \"f10k\": {$(target_fields 10k)}, \"f50k\": {$(target_fields 50k)}}"
    TRIALS_TEXT="browser with roles-browser.txt: Shows cold 50k, 10k, same count (its undo and redo), 50k, 200k; the flick on the 200k Browser; the fork at 200k, cleanup"
    # Five Shows at their 60 s timeouts, the flick's and the fork's, beyond a launch's usual wait.
    LAUNCH_EXTRA_WAIT=480
    run_launch "$LABEL.browser.r$rep.app" browser "$rep" app
}

# The newest finished attempt's verdict of one browser launch into BROWSER_VERDICT, empty for none. Not in a command
# substitution, so a report that can't read a folder stops the driver.
browser_launch_verdict() {
    local dir
    BROWSER_VERDICT=""
    for dir in "$OUTS/$1".a*/; do
        [ -f "${dir}measure.done" ] || continue
        BROWSER_VERDICT="$("$REPORT" --browser-verdict "${dir%/}")" || fail_exit "the report couldn't read $dir"
    done
}

run_browser() {
    local rep failed=""
    preflight
    LAUNCHES_LEFT="$BROWSER_SAMPLES"
    if [ "$DRY_RUN" = 0 ]; then
        mkdir -p "$OUTS" || die "can't create $OUTS"
        LOG="$OUTS/$LABEL.log"
    fi
    for rep in $(seq 1 "$BROWSER_SAMPLES"); do
        if launch_done "$LABEL.browser.r$rep.app"; then
            say "Launch $rep: nothing to run."
        else
            say "Launch $rep of $BROWSER_SAMPLES on a fresh run copy with roles-browser.txt, the 10k fixture active and Browsing pinned on. Estimate: about 4 min, not measured yet."
            with_retry browser_attempt "$rep"
        fi
    done
    run_report
    if [ "$DRY_RUN" = 1 ]; then
        say "  probe_report.py --browser-verdict $OUTS/$LABEL.browser.r<n>.app.a<n>, for each launch"
        return 0
    fi
    for rep in $(seq 1 "$BROWSER_SAMPLES"); do
        browser_launch_verdict "$LABEL.browser.r$rep.app"
        say "Browser r$rep: ${BROWSER_VERDICT:-fail: no finished launch}"
        [ "${BROWSER_VERDICT%%:*}" = pass ] || failed=1
    done
    [ -z "$failed" ] || fail_exit "a check of the browser trial failed. See the report's \"Browser replace and the 200k Browser\"."
}

# ---------------------------------------------------------------------------------- the welcome sheet

# Z6 (p8-design section 6, with L1-L5 and L8): the welcome sheet driven in the sandbox, with no playback. A run is three
# launches on one fresh copy, with base's layout unless the run names one. Launch 0 primes the copy: smoke, with the sheet
# pinned answered as in every run, so the first-launch migrations are done before the welcome launch is judged (L3). Then
# prepare-run --unanswered takes welcome_seen out of the copy (L4), and launch 1 has the welcome trial with welcome_seen
# unpinned. Launch 2 has smoke with it still unpinned, so an answer is read back as the next launch reads it (L6): listops
# too in skip and done, the runs whose listops the orchestrator holds against launch 2 of a run with the same three
# launches, --welcome skip --welcome-fault pinned (L8, D292), not p4-base: every launch adds the host's file://YES (the YES
# of -ApplePersistenceIgnoreState YES, taken as a file) to the playlist active at launch, so on this copy's third launch
# listops' cleanup shows it two items longer than p4-base's one launch did. In quit, a welcome trial that only waits for
# the sheet again and leaves it up. The copy holds welcome_seen and what the sheet wrote, so it is the label's, and no
# --reuse-run runs on it.
#
# Each run: the layout, the switch prepare-run seeds, launch 1's and 2's pin_settings (null unpins; every key the run
# expects written is unpinned, as the sheet reads each write back through the pins, L8), the welcome trial (what it sets,
# how it answers, and what the verdict expects), and launch 2's trials. The trial chooses relative to the copy's real
# values (L4), so expect.writes names keys, and pre_* "real" means what the real store held at the trial's start. P9-2: the
# sheet asks only about the look, so no run writes Browsing's switch, and the verdict wants it as the store held it. D310:
# the panels preview each change live, so every run that changes a control expects the preview (expect.preview 1: drawn
# before the answer with nothing written), and with applied what the answer leaves: Done keeps it, Skip puts the panel
# back; done, which changes nothing, expects none (0). quit's preview is reverted at the quit.
readonly WELCOME_RUNS="skip done style quit pair mode-one"
readonly WELCOME_PIN_WELCOME='{"welcome_seen": null}'

# WELCOME_LAYOUT, WELCOME_SEED, WELCOME_PIN, WELCOME_TRIAL, WELCOME_TEXT and WELCOME_RETURN (smoke, smoke-listops or
# smoke-sheet) for the run, with --welcome-fault's changes.
welcome_run_plan() {
    local run="$1" fields expect
    WELCOME_LAYOUT=""
    WELCOME_SEED=""
    WELCOME_PIN="$WELCOME_PIN_WELCOME"
    WELCOME_RETURN=smoke
    case "$run" in
        skip)
            fields='"action": "skip", "via": "key", "style": "other", "size": "other", "applied": 1'
            expect='"writes": ["welcome_seen"], "outcome": "skip", "via": "key", "pre_style": 0, "pre_size": 1, "router_marks": 0, "preview": 1'
            WELCOME_TEXT="another style and row size (Rows and Large on base) previewed on the panel with nothing written, then Escape on the sheet: Skip, the panel back as it was"
            WELCOME_RETURN=smoke-listops
            ;;
        done)
            fields='"action": "done", "via": "key"'
            expect='"writes": ["welcome_seen"], "outcome": "done", "via": "key", "pre_style": 0, "pre_size": 1, "router_marks": 0, "preview": 0'
            WELCOME_TEXT="Return on the sheet with nothing changed, so nothing previewed: Done"
            WELCOME_RETURN=smoke-listops
            ;;
        style)
            WELCOME_PIN='{"welcome_seen": null, "display_style": null, "display_size": null}'
            fields='"action": "done", "via": "key", "style": "other", "size": "other", "applied": 1'
            expect='"writes": ["display_style", "display_size", "welcome_seen"], "outcome": "done", "via": "key", "pre_style": "real", "pre_size": "real", "router_marks": 0, "preview": 1'
            WELCOME_TEXT="another style and row size (Rows and Large on base) previewed on the panel with nothing written, Return; the panel keeps them, drawing nothing again, with no detection job"
            ;;
        quit)
            fields='"action": "quit", "via": "key", "style": "other"'
            expect='"writes": [], "outcome": "closed", "via": "quit", "pre_style": 0, "pre_size": 1, "router_marks": 0, "sheet_again": 1, "preview": 1'
            WELCOME_TEXT="another style chosen and previewed, then the quit with the sheet up: the preview reverted, nothing written, and the sheet again in launch 2"
            WELCOME_RETURN=smoke-sheet
            ;;
        pair)
            WELCOME_LAYOUT="$SCRIPT_DIR/layouts/welcome-pair.txt"
            fields='"action": "skip", "via": "key", "style": "other", "applied": 1'
            expect='"writes": ["welcome_seen"], "outcome": "skip", "via": "key", "pre_style": 0, "pre_size": 1, "router_marks": 0, "panels": 2, "preview": 1'
            WELCOME_TEXT="welcome-pair.txt, two panels: one sheet, another style previewed on both, then Escape: both back as they were"
            ;;
        mode-one)
            # A profile from testing holds the switch at 1 (D250). Seeded before launch 0 and left unpinned in launches 1
            # and 2, so the store holds 1 and the router reads it as off (P9-1); Done with another style writes the style
            # and welcome_seen, never the switch.
            WELCOME_SEED=1
            WELCOME_PIN='{"welcome_seen": null, "display_style": null, "jl.browsing.enabled": null}'
            fields='"action": "done", "via": "key", "style": "other", "applied": 1'
            expect='"writes": ["display_style", "welcome_seen"], "outcome": "done", "via": "key", "pre_style": "real", "pre_size": "real", "router_marks": 0, "real_mode": 1, "preview": 1'
            WELCOME_TEXT="jl.browsing.enabled seeded at 1 and unpinned, another style (Rows on base) previewed, Return: the style and welcome_seen, never the switch, and the panel keeps the style"
            ;;
    esac
    case "$WELCOME_FAULT" in
        pinned)
            # The negative control (L5): launch 1 keeps the default pin, so the sheet reads as answered and never shows.
            WELCOME_PIN1=""
            WELCOME_TEXT="$WELCOME_TEXT; the negative control: welcome_seen left pinned answered"
            ;;
        extra_write)
            # The negative control (L5): Skip writes display_size too, unpinned here so the write reads back and
            # welcome_seen follows; the census and the writes seen must fail the verdict.
            WELCOME_PIN="${WELCOME_PIN%\}}, \"display_size\": null}"
            WELCOME_PIN1="$WELCOME_PIN"
            WELCOME_TEXT="$WELCOME_TEXT; the negative control: the probe's welcome_fault extra_write"
            ;;
        *) WELCOME_PIN1="$WELCOME_PIN" ;;
    esac
    WELCOME_TRIAL="{\"kind\": \"welcome\", \"run\": \"$run\", $fields, \"expect\": {$expect}}"
}

# The smoke-check of a finished launch (probe_sandbox.sh smoke-check), its output in the log: 0, or 2 for a failure, which
# the two-attempt rule takes as a failed attempt.
welcome_smoke_check() {
    local name
    if [ "$DRY_RUN" = 1 ]; then
        sandbox smoke-check "$1.a<n>"
        return 0
    fi
    name="$(roles_latest "$1")"
    [ -n "$name" ] || return "$EXIT_FAILED"
    sandbox smoke-check "$(basename "$name")" && return 0
    say "  $(basename "$name"): smoke-check failed. See $LOG"
    return "$EXIT_FAILED"
}

# The three launches, the first on a fresh copy, owned at once: each reads what the one before left in it, so a failed
# launch runs all three again from a fresh copy.
welcome_attempt() {
    local index
    local -a prepare=()
    reset_run || return $?
    set_run_owner "$LABEL.welcome"
    [ -z "$WELCOME_LAYOUT" ] || prepare=(--layout "$WELCOME_LAYOUT")
    [ -z "$WELCOME_SEED" ] || prepare+=(--seed-browsing "$WELCOME_SEED")
    if [ "${#prepare[@]}" -gt 0 ]; then
        sandbox prepare-run "${prepare[@]}" || return $?
    fi
    ART_EXPECT=any
    LAUNCH_EXTRA_WAIT=0
    QUIT_CHECK=0
    WELCOME_PLAN_FAULT=""
    STYLE_PIN_JSON=""
    TRIALS_JSON='{"kind": "smoke"}'
    TRIALS_TEXT="welcome, launch 0: smoke, the sheet pinned answered (L3)"
    run_launch "$LABEL.welcome.r0.app" welcome 0 app || return $?
    welcome_smoke_check "$LABEL.welcome.r0.app" || return $?

    sandbox prepare-run --unanswered || return $?
    STYLE_PIN_JSON="$WELCOME_PIN1"
    [ "$WELCOME_FAULT" != extra_write ] || WELCOME_PLAN_FAULT=extra_write
    TRIALS_JSON="$WELCOME_TRIAL"
    TRIALS_TEXT="welcome, launch 1: $WELCOME_TEXT"
    [ "$WELCOME" != quit ] || QUIT_CHECK=1
    run_launch "$LABEL.welcome.r1.app" welcome 1 app || return $?

    WELCOME_PLAN_FAULT=""
    STYLE_PIN_JSON="$WELCOME_PIN"
    case "$WELCOME_RETURN" in
        smoke-listops)
            index="$(target_index 10k)"
            sandbox prepare-run --active "${index:-0}" || return $?
            # As --listops runs it, the host's own switch first (quiet), then smoke, once listops has put back what it made.
            build_listops_trials
            TRIALS_JSON="$TRIALS_JSON, {\"kind\": \"smoke\"}"
            TRIALS_TEXT="welcome, launch 2: $TRIALS_TEXT, then smoke, the answer read back"
            ;;
        smoke-sheet)
            TRIALS_JSON='{"kind": "smoke"}, {"kind": "welcome", "run": "quit", "action": "quit", "via": "key", "expect": {"writes": []}}'
            TRIALS_TEXT="welcome, launch 2: smoke, then the sheet again, left up for the quit"
            ;;
        *)
            TRIALS_JSON='{"kind": "smoke"}'
            TRIALS_TEXT="welcome, launch 2: smoke, the answer read back"
            ;;
    esac
    run_launch "$LABEL.welcome.r2.app" welcome 2 app || return $?
    QUIT_CHECK=0
    welcome_smoke_check "$LABEL.welcome.r2.app"
}

run_welcome() {
    local first second third verdict
    preflight
    LAUNCHES_LEFT=3
    welcome_run_plan "$WELCOME"
    if [ "$DRY_RUN" = 0 ]; then
        mkdir -p "$OUTS" || die "can't create $OUTS"
        LOG="$OUTS/$LABEL.log"
    fi
    if launch_done "$LABEL.welcome.r0.app" && launch_done "$LABEL.welcome.r1.app" && launch_done "$LABEL.welcome.r2.app"; then
        say "Nothing to run."
    else
        say "The welcome run $WELCOME$([ -z "$WELCOME_FAULT" ] || printf ' with the fault %s' "$WELCOME_FAULT"): three launches on one fresh run copy$([ -z "$WELCOME_LAYOUT" ] || printf ' with %s' "$(basename "$WELCOME_LAYOUT")")$([ -z "$WELCOME_SEED" ] || printf ', jl.browsing.enabled seeded at %s' "$WELCOME_SEED"). Estimate: about 1-2 min each, not measured yet."
        with_retry welcome_attempt
    fi
    run_report
    if [ "$DRY_RUN" = 1 ]; then
        say "  probe_report.py --welcome-verdict $OUTS/$LABEL.welcome.r0.app.a<n> $OUTS/$LABEL.welcome.r1.app.a<n> $OUTS/$LABEL.welcome.r2.app.a<n>"
        return 0
    fi
    first="$(roles_latest "$LABEL.welcome.r0.app")"
    second="$(roles_latest "$LABEL.welcome.r1.app")"
    third="$(roles_latest "$LABEL.welcome.r2.app")"
    [ -n "$first" ] && [ -n "$second" ] && [ -n "$third" ] || fail_exit "no finished set of three welcome launches for $LABEL"
    verdict="$("$REPORT" --welcome-verdict "$first" "$second" "$third")" || fail_exit "the report couldn't read $first, $second and $third"
    say "Welcome ($WELCOME): $verdict"
    if [ "$WELCOME_RETURN" = smoke-listops ] && [ "$WELCOME_FAULT" = pinned ]; then
        say "Launch 2's listops is the reference for the welcome runs' (D292): hold skip's and done's against it with $REPORT $OUTS --label <that run's label> --compare $LABEL"
    elif [ "$WELCOME_RETURN" = smoke-listops ]; then
        say "Launch 2's listops against a run with the same three launches (--welcome skip --welcome-fault pinned): $REPORT $OUTS --label $LABEL --compare <that label>"
        say "  (not p4-base: each launch adds the host's file://YES to the playlist active at launch, so cleanup's view_count and view_focus are 2 more)"
    fi
    [ "${verdict%%:*}" = pass ] || fail_exit "a check of the welcome trial failed. See the report's \"Welcome sheet\"."
}

# ---------------------------------------------------------------------------------- Browsing hidden

# P9-1 (D250, N11, N16): Browsing can't be turned on. Each run: what prepare-run seeds (the switch or its old key, at 1)
# and whether the plan has the probe-only browsing_offered. offered-new is the negative control, whose verdict must fail.
readonly BROWSING_HIDDEN_RUNS="legacy new offered-legacy offered-new"

# BROWSING_HIDDEN_SEED (prepare-run's option), BROWSING_HIDDEN_SEEDED (new or legacy, for the trial), BROWSING_OFFERED_PLAN
# and BROWSING_HIDDEN_TEXT for the run.
browsing_hidden_run_plan() {
    case "$1" in
        legacy|offered-legacy)
            BROWSING_HIDDEN_SEED=--seed-legacy-browsing
            BROWSING_HIDDEN_SEEDED=legacy
            ;;
        *)
            BROWSING_HIDDEN_SEED=--seed-browsing
            BROWSING_HIDDEN_SEEDED=new
            ;;
    esac
    case "$1" in
        offered-*) BROWSING_OFFERED_PLAN=1 ;;
        *) BROWSING_OFFERED_PLAN=0 ;;
    esac
    BROWSING_HIDDEN_TEXT="browsing_hidden: $([ "$BROWSING_HIDDEN_SEEDED" = legacy ] && say "the old key" || say "the switch") at 1$([ "$BROWSING_OFFERED_PLAN" = 0 ] || say ", browsing_offered (the build reads the store)")$([ "$1" != offered-new ] || say "; the negative control, whose verdict must fail")"
}

# One launch on a fresh copy, owned at once: the seed and the layout are the label's.
browsing_hidden_attempt() {
    local index
    reset_run || return $?
    index="$(target_index 10k)"
    sandbox prepare-run --layout "$SCRIPT_DIR/layouts/browsing-hidden.txt" --active "${index:-0}" "$BROWSING_HIDDEN_SEED" 1 ||
        return $?
    set_run_owner "$LABEL.browsing_hidden"
    ART_EXPECT=any
    STYLE_PIN_JSON='{"jl.browsing.enabled": null}'
    TRIALS_JSON="{\"kind\": \"browsing_hidden\", \"run\": \"$BROWSING_HIDDEN\", \"seeded\": \"$BROWSING_HIDDEN_SEEDED\", \"value\": 1}"
    TRIALS_TEXT="$BROWSING_HIDDEN_TEXT"
    run_launch "$LABEL.browsing_hidden.r1.app" browsing_hidden 1 app
}

run_browsing_hidden() {
    local verdict latest
    preflight
    LAUNCHES_LEFT=1
    browsing_hidden_run_plan "$BROWSING_HIDDEN"
    if [ "$DRY_RUN" = 0 ]; then
        mkdir -p "$OUTS" || die "can't create $OUTS"
        LOG="$OUTS/$LABEL.log"
    fi
    if launch_done "$LABEL.browsing_hidden.r1.app"; then
        say "Nothing to run."
    else
        say "The browsing-hidden run $BROWSING_HIDDEN: one launch on a fresh run copy with browsing-hidden.txt and the 10k fixture active. Estimate: about 1 min, not measured yet."
        with_retry browsing_hidden_attempt
    fi
    run_report
    if [ "$DRY_RUN" = 1 ]; then
        say "  probe_report.py --browsing-hidden-verdict $OUTS/$LABEL.browsing_hidden.r1.app.a<n>"
        return 0
    fi
    latest="$(roles_latest "$LABEL.browsing_hidden.r1.app")"
    [ -n "$latest" ] || fail_exit "no finished browsing-hidden launch for $LABEL"
    verdict="$("$REPORT" --browsing-hidden-verdict "$latest")" || fail_exit "the report couldn't read $latest"
    say "Browsing hidden ($BROWSING_HIDDEN): $verdict"
    [ "$BROWSING_HIDDEN" != offered-new ] || say "offered-new is the negative control: its verdict must fail."
    [ "$BROWSING_HIDDEN" != new ] ||
        say "In a build that offers Browsing (2.1 on), new reads the switch: a negative control too, whose verdict must fail."
    [ "${verdict%%:*}" = pass ] || fail_exit "a check of the browsing_hidden trial failed. See the report's \"Browsing hidden\"."
}

# ---------------------------------------------------------------------------------- Preferences

# P9-4: one launch on a fresh copy, owned at once, with the 10k fixture active so the pattern previews have a track.
prefs_attempt() {
    local index
    reset_run || return $?
    index="$(target_index 10k)"
    sandbox prepare-run --active "${index:-0}" || return $?
    set_run_owner "$LABEL.prefs"
    ART_EXPECT=any
    STYLE_PIN_JSON=""
    TRIALS_JSON='{"kind": "prefs", "drive": true}'
    TRIALS_TEXT="prefs: the four pages opened, the header field and the library sort field focused and let go, rendered, Try JL Shell in every mode, the page widened to 3 and 4 columns and back with a field being edited, every control driven"
    run_launch "$LABEL.prefs.r1.app" prefs 1 app
}

run_prefs() {
    local verdict latest
    preflight
    LAUNCHES_LEFT=1
    if [ "$DRY_RUN" = 0 ]; then
        mkdir -p "$OUTS" || die "can't create $OUTS"
        LOG="$OUTS/$LABEL.log"
    fi
    if launch_done "$LABEL.prefs.r1.app"; then
        say "Nothing to run."
    else
        say "The prefs run: one launch on a fresh run copy with the 10k fixture active. Estimate: about 1 min, not measured yet."
        with_retry prefs_attempt
    fi
    run_report
    if [ "$DRY_RUN" = 1 ]; then
        say "  The renders land in $OUTS/$LABEL.prefs.r1.app.a<n>/prefs-*.png"
        say "  probe_report.py --prefs-verdict $OUTS/$LABEL.prefs.r1.app.a<n>"
        return 0
    fi
    latest="$(roles_latest "$LABEL.prefs.r1.app")"
    [ -n "$latest" ] || fail_exit "no finished prefs launch for $LABEL"
    verdict="$("$REPORT" --prefs-verdict "$latest")" || fail_exit "the report couldn't read $latest"
    say "Preferences: $verdict"
    say "The renders: $latest/prefs-*.png (they show the clone's playlist names and the profile's path: look, don't publish)"
    [ "${verdict%%:*}" = pass ] || fail_exit "a check of the prefs trial failed. See the report's \"Preferences\"."
}

# ---------------------------------------------------------------------------------- the status line

# What the status run is, for its lines: its layout's rule, no provider, or its fault.
status_run_text() {
    case "$STATUS_RULE" in
        panels) printf ' (the panel rule, status-panels.txt)' ;;
        mixed) printf ' (the panel rule, bound-mixed.txt)' ;;
    esac
    [ "$STATUS_NO_PROVIDER" = 0 ] || printf ' (no provider)'
    [ -z "$STATUS_FAULT" ] || printf ' (fault %s)' "$STATUS_FAULT"
}

status_trials_text() {
    if [ "$STATUS_NO_PROVIDER" = 1 ]; then
        say "status with no provider: each step's line with nothing to drive, the hooks, the quit"
        return 0
    fi
    case "$STATUS_RULE" in
        panels) say "status: the line shown, the panel rule (S, the 50k fixture, the 10k fixture, put back), hidden, the quit check$([ -z "$STATUS_FAULT" ] || printf ', fault %s' "$STATUS_FAULT")" ;;
        mixed) say "status: the line shown, the plain panel keeping it, the popover's panel hidden and shown again (C3), hidden, the quit check$([ -z "$STATUS_FAULT" ] || printf ', fault %s' "$STATUS_FAULT")" ;;
        *) say "status: the line shown, a 50 Hz storm, hit tests, the popover, hidden, the images, the hooks, the quit check$([ -z "$STATUS_FAULT" ] || printf ', fault %s' "$STATUS_FAULT")" ;;
    esac
}

# S6: one launch on a fresh copy, owned at once, with the 10k fixture active (and the layout, for the rule's runs), the probe's
# status provider registered unless --no-provider, and a quit-check: no crash at the quit.
status_attempt() {
    local index result
    local -a prepare
    reset_run || return $?
    index="$(target_index 10k)"
    prepare=(--active "${index:-0}")
    [ -z "$PANELS_LAYOUT" ] || prepare+=(--layout "$PANELS_LAYOUT")
    sandbox prepare-run "${prepare[@]}" || return $?
    set_run_owner "$LABEL.status"
    ART_EXPECT=any
    STYLE_PIN_JSON=""
    QUIT_CHECK=1
    STATUS_FAULT_PLAN="$STATUS_FAULT"
    STATUS_PROVIDER=()
    [ "$STATUS_NO_PROVIDER" = 1 ] || STATUS_PROVIDER=(--status)
    TRIALS_JSON="{\"kind\": \"status\", \"provider\": $([ "$STATUS_NO_PROVIDER" = 1 ] && say false || say true), \"f10k\": {$(target_fields 10k)}, \"f50k\": {$(target_fields 50k)}$([ -z "$STATUS_RULE" ] || printf ', \"rule\": \"%s\"' "$STATUS_RULE")}"
    TRIALS_TEXT="$(status_trials_text)"
    run_launch "$LABEL.status.r1.app" status 1 app
    result=$?
    STATUS_PROVIDER=()
    STATUS_FAULT_PLAN=""
    return "$result"
}

run_status() {
    local verdict latest code
    preflight
    LAUNCHES_LEFT=1
    if [ "$DRY_RUN" = 0 ]; then
        mkdir -p "$OUTS" || die "can't create $OUTS"
        LOG="$OUTS/$LABEL.log"
    fi
    if launch_done "$LABEL.status.r1.app"; then
        say "Nothing to run."
    else
        say "The status run$(status_run_text): one launch on a fresh run copy with the 10k fixture active. Estimate: about 1 min, not measured yet."
        with_retry status_attempt
    fi
    run_report
    if [ "$DRY_RUN" = 1 ]; then
        [ -n "$STATUS_RULE" ] || [ "$STATUS_NO_PROVIDER" = 1 ] || say "  The images land in $OUTS/$LABEL.status.r1.app.a<n>/status-*.png"
        say "  probe_report.py --status-verdict $OUTS/$LABEL.status.r1.app.a<n>"
        return 0
    fi
    latest="$(roles_latest "$LABEL.status.r1.app")"
    [ -n "$latest" ] || fail_exit "no finished status launch for $LABEL"
    # The report judges a negative control against its own failure set (STATUS_FAULT_FAILS) and exits by it: 0 for a pass
    # or a control that failed exactly as expected, 2 for anything else.
    verdict="$("$REPORT" --status-verdict "$latest")"
    code=$?
    [ "$code" = 0 ] || [ "$code" = 2 ] || fail_exit "the report couldn't read $latest"
    say "Status line$(status_run_text): $verdict"
    [ -n "$STATUS_RULE" ] || [ "$STATUS_NO_PROVIDER" = 1 ] ||
        say "The images: $latest/status-*.png (they show the list: look, don't publish)"
    [ "$code" = 0 ] && return 0
    [ -z "$STATUS_FAULT" ] || fail_exit "the --status-fault $STATUS_FAULT negative control didn't fail exactly its own checks. See the report's \"Status line\"."
    fail_exit "a check of the status trial failed. See the report's \"Status line\"."
}

# ---------------------------------------------------------------------------------- decorated rows

# p9s-design S7, S8 and C9: the steps, each a name and the settings it writes through the config overlay. list is the control
# (List's gutter column, from before 2.0), rows is G1 (Rows' slot left of the length), list3 is G2 (List's header style 3
# asks for the groups its rows meet), with "groups" asking the verdict for its group checks.
DECORATED_STEPS_JSON='[{"name": "list", "settings": {"display_style": 0}}, {"name": "rows", "settings": {"display_style": 1, "rows_group_headers": 1}}, {"name": "list3", "settings": {"display_style": 0, "header_display_style": 3}, "groups": 1}]'

# One launch on a fresh copy with the 10k fixture active, the probe's decorator registered, and a quit-check: no crash at the
# quit. No owner: the trial's settings stay in the overlay, as the estimated trial's do.
decorated_attempt() {
    local index result
    reset_run || return $?
    index="$(target_index 10k)"
    sandbox prepare-run --active "${index:-0}" || return $?
    ART_EXPECT=any
    STYLE_PIN_JSON=""
    QUIT_CHECK=1
    DECORATOR=(--decorator)
    TRIALS_JSON="{\"kind\": \"decorated\", \"steps\": $DECORATED_STEPS_JSON}"
    TRIALS_TEXT="decorated: the probe's decorator, then List (the control), Rows and List with header style 3 through the config overlay, each step's icons and groups in view read from a render"
    run_launch "$LABEL.decorated.r1.app" decorated 1 app
    result=$?
    DECORATOR=()
    return "$result"
}

run_decorated() {
    local verdict latest code
    preflight
    LAUNCHES_LEFT=1
    if [ "$DRY_RUN" = 0 ]; then
        mkdir -p "$OUTS" || die "can't create $OUTS"
        LOG="$OUTS/$LABEL.log"
    fi
    if launch_done "$LABEL.decorated.r1.app"; then
        say "Nothing to run."
    else
        say "The decorated run: one launch on a fresh run copy with the 10k fixture active and the probe's decorator. Estimate: about 1 min, not measured yet."
        with_retry decorated_attempt
    fi
    run_report
    if [ "$DRY_RUN" = 1 ]; then
        say "  The renders land in $OUTS/$LABEL.decorated.r1.app.a<n>/decorated-*.png"
        say "  probe_report.py --decorated-verdict $OUTS/$LABEL.decorated.r1.app.a<n>"
        return 0
    fi
    latest="$(roles_latest "$LABEL.decorated.r1.app")"
    [ -n "$latest" ] || fail_exit "no finished decorated launch for $LABEL"
    verdict="$("$REPORT" --decorated-verdict "$latest")"
    code=$?
    [ "$code" = 0 ] || [ "$code" = 2 ] || fail_exit "the report couldn't read $latest"
    say "Decorated rows: $verdict"
    say "The renders: $latest/decorated-*.png (they show the list: look, don't publish)"
    [ "$code" = 0 ] || fail_exit "a check of the decorated trial failed. See the report's \"Decorated rows\"."
}

# ---------------------------------------------------------------------------------- fields refresh

# P9S-F: the rounds, each K rows and how they lie (contiguous from the top row in view, scattered over the list, or all), and
# the storm, as the probe reads them. 256 and 257 sit either side of kInlineSpanTracks (PlaylistDelta.h), though what decides
# inline or off main is the span a lookup's tracks make, which the report shows.
FIELDS_ROUNDS_JSON='[{"k": 1, "layout": "contiguous"}, {"k": 50, "layout": "contiguous"}, {"k": 50, "layout": "scattered"}, {"k": 256, "layout": "contiguous"}, {"k": 256, "layout": "scattered"}, {"k": 257, "layout": "contiguous"}, {"k": 257, "layout": "scattered"}, {"k": 2000, "layout": "contiguous"}, {"k": 2000, "layout": "scattered"}, {"layout": "all"}]'
FIELDS_STORM_JSON='{"rounds": 10, "k": 100, "gap_ms": 1000}'

# One launch on a fresh copy, owned at once (it leaves the fixtures' layout files under its header), with the 10k fixture
# active, the probe's field provider registered, and a quit-check: no crash at the quit.
fields_attempt() {
    local index result
    reset_run || return $?
    index="$(target_index 10k)"
    sandbox prepare-run --active "${index:-0}" || return $?
    set_run_owner "$LABEL.fields"
    ART_EXPECT=any
    STYLE_PIN_JSON=""
    QUIT_CHECK=1
    FIELDS_PROVIDER=(--fields)
    TRIALS_JSON="{\"kind\": \"fields\", \"f10k\": {$(target_fields 10k)}, \"f50k\": {$(target_fields 50k)}, \"gap_ms\": 1000, \"rounds\": $FIELDS_ROUNDS_JSON, \"storm\": $FIELDS_STORM_JSON}"
    TRIALS_TEXT="fields: the probe's field provider, a header with its field, 10 refresh rounds 1 s apart (K 1 to all, contiguous and scattered), a storm of 10, C10's switch back"
    run_launch "$LABEL.fields.r1.app" fields 1 app
    result=$?
    FIELDS_PROVIDER=()
    return "$result"
}

run_fields() {
    local verdict latest code
    preflight
    LAUNCHES_LEFT=1
    if [ "$DRY_RUN" = 0 ]; then
        mkdir -p "$OUTS" || die "can't create $OUTS"
        LOG="$OUTS/$LABEL.log"
    fi
    if launch_done "$LABEL.fields.r1.app"; then
        say "Nothing to run."
    else
        say "The fields run: one launch on a fresh run copy with the 10k fixture active and the probe's field provider. Estimate: about 2 min, not measured yet."
        with_retry fields_attempt
    fi
    run_report
    if [ "$DRY_RUN" = 1 ]; then
        say "  probe_report.py --fields-verdict $OUTS/$LABEL.fields.r1.app.a<n>"
        return 0
    fi
    latest="$(roles_latest "$LABEL.fields.r1.app")"
    [ -n "$latest" ] || fail_exit "no finished fields launch for $LABEL"
    verdict="$("$REPORT" --fields-verdict "$latest")"
    code=$?
    [ "$code" = 0 ] || [ "$code" = 2 ] || fail_exit "the report couldn't read $latest"
    say "Fields refresh: $verdict"
    say "The numbers: the report's \"Fields refresh\" section, $OUTS/$LABEL.report.md"
    [ "$code" = 0 ] || fail_exit "a check of the fields trial failed. See the report's \"Fields refresh\"."
}

# ---------------------------------------------------------------------------------- search flow

# U2-1 (docs/design/2026-11-17-unified-search.md, U2): one launch on a fresh copy, owned at once, with a jl_search layout,
# the 10k fixture active (the picks come from it), the own engine pinned and Browsing pinned as asked, and a quit-check.
# $1 the row, $2 the layout file, $3 jl.browsing.enabled, $4 "shell" for the shell launch (U3-1 P3): JL Shell added to
# the run copy, Browsing on in its store too (K6: the shell reads it there, not the probe's pin), and the trial's one pick;
# "plain" for the launch of a plain panel's links (S43, K6), said in the trial's plan; or "splitlocal" for the split launch (U3-1 P6): search_split_local pinned 1,
# in the overlay and the trial's plan; or "instant" for the Instant launch (S43): search_mode pinned 1 in the overlay, and
# "instant" in the trial's plan.
search_flow_attempt() {
    local row="$1" layout="$2" browsing="$3" shell="${4:-}" index result
    reset_run || return $?
    index="$(target_index 10k)"
    # Browsing off is U2's first use (U2-2, D497): the switch absent and unpinned, the old key seeded at 1 (it never
    # counts), so the prompt's [Turn On Browsing] writes the real store. The base has no role playlists; the trial's
    # turn_on step checks that rather than a clean-up.
    if [ "$shell" = shell ]; then
        sandbox prepare-run --add-component foo_jl_shell --layout "$SCRIPT_DIR/layouts/$layout" --active "${index:-0}" \
            --seed-browsing 1 || return $?
    elif [ "$browsing" = 1 ]; then
        sandbox prepare-run --layout "$SCRIPT_DIR/layouts/$layout" --active "${index:-0}" || return $?
    else
        sandbox prepare-run --layout "$SCRIPT_DIR/layouts/$layout" --active "${index:-0}" --seed-legacy-browsing 1 ||
            return $?
    fi
    set_run_owner "$LABEL.$row"
    ART_EXPECT=any
    if [ "$shell" = splitlocal ]; then
        STYLE_PIN_JSON="{\"search_engine\": 1, \"jl.browsing.enabled\": 1, \"search_split_local\": 1}"
    elif [ "$shell" = instant ]; then
        STYLE_PIN_JSON="{\"search_engine\": 1, \"jl.browsing.enabled\": 1, \"search_mode\": 1}"
    elif [ "$browsing" = 1 ]; then
        STYLE_PIN_JSON="{\"search_engine\": 1, \"jl.browsing.enabled\": 1}"
    else
        STYLE_PIN_JSON="{\"search_engine\": 1, \"jl.browsing.enabled\": null}"
    fi
    QUIT_CHECK=1
    TRIALS_JSON="{\"kind\": \"search_flow\", \"f10k\": {$(target_fields 10k)}}"
    if [ "$shell" = shell ]; then
        TRIALS_JSON="{\"kind\": \"search_flow\", \"f10k\": {$(target_fields 10k)}, \"shell\": 1}"
        TRIALS_TEXT="search_flow with $layout, JL Shell added, Browsing on: one pick typed at 80 ms a key, its sections and a PNG, links from the shell's Playlist page"
    elif [ "$shell" = plain ]; then
        TRIALS_JSON="{\"kind\": \"search_flow\", \"f10k\": {$(target_fields 10k)}, \"plain\": 1}"
        TRIALS_TEXT="search_flow with $layout, Browsing on, a plain panel on the 10k fixture: its artist links, headings, a drag, a double-click, a key during the resolve, Rows' Album column and a track just added, in List and Rows"
    elif [ "$shell" = splitlocal ]; then
        TRIALS_JSON="{\"kind\": \"search_flow\", \"f10k\": {$(target_fields 10k)}, \"split_local\": 1}"
        TRIALS_TEXT="search_flow with $layout, Browsing on, Local split: 8 picks typed at 80 ms a key, Library and Elsewhere against a reference index split by Local's rule, each one's Show all, the strip's menu, a navigation to an album"
    elif [ "$shell" = instant ]; then
        TRIALS_JSON="{\"kind\": \"search_flow\", \"f10k\": {$(target_fields 10k)}, \"instant\": 1}"
        TRIALS_TEXT="search_flow with $layout, Browsing on, the search mode Instant: a text fills the Browser 300 ms after its last key, then an edit and back, Return, Backspace, Down, Esc, a text over the ceiling, three near it, an input method's text and a click in the Browser"
    elif [ "$browsing" = 1 ]; then
        TRIALS_TEXT="search_flow with $layout, Browsing on: 8 picks typed at 80 ms a key against a reference index, 14 Shows (the 10k pair alternating, then 50k and the largest), Cmd+Z, Backspace in the Browser, its artist and album links, an empty Return, Return in the Browser, a drag"
    else
        TRIALS_TEXT="search_flow with $layout, Browsing off (the switch absent and unpinned, the old key at 1): 8 picks typed at 80 ms a key against a reference index, Return and the prompt, [Turn On Browsing] and its Show, then Return in the Browser"
    fi
    run_launch "$LABEL.$row.r1.app" "$row" 1 app
    result=$?
    STYLE_PIN_JSON=""
    return "$result"
}

search_flow_on() { search_flow_attempt search_flow search-browser.txt 1; }
search_flow_off() { search_flow_attempt search_flow_off search-browser.txt 0; }
search_flow_split() { search_flow_attempt search_flow_split search-split.txt 1; }
search_flow_splitlocal() { search_flow_attempt search_flow_splitlocal search-browser.txt 1 splitlocal; }
search_flow_shell() { search_flow_attempt search_flow_shell search-shell.txt 1 shell; }
search_flow_instant() { search_flow_attempt search_flow_instant search-browser.txt 1 instant; }
search_flow_plain() { search_flow_attempt search_flow_plain search-plain.txt 1 plain; }

# The search flow's launches; --rows names some of them.
SEARCH_FLOW_ROWS="search_flow search_flow_off search_flow_split search_flow_splitlocal search_flow_instant search_flow_plain search_flow_shell"

run_search_flow() {
    local verdict latest code row rows="$SEARCH_FLOW_ROWS" failed=0
    [ -z "$ROWS_FILTER" ] || rows="$(tr ',' ' ' <<< "$ROWS_FILTER")"
    preflight
    LAUNCHES_LEFT="$(wc -w <<< "$rows" | tr -d ' ')"
    if [ "$DRY_RUN" = 0 ]; then
        mkdir -p "$OUTS" || die "can't create $OUTS"
        LOG="$OUTS/$LABEL.log"
    fi
    say "The search flow run: $([ "$LAUNCHES_LEFT" = 7 ] && say seven || say "$LAUNCHES_LEFT") launches, each on a fresh run copy with the 10k fixture active and the own engine pinned. Estimate: about 15 min, not measured yet."
    for row in $rows; do
        if launch_done "$LABEL.$row.r1.app"; then
            say "$row: nothing to run."
            continue
        fi
        case "$row" in
            search_flow) with_retry search_flow_on ;;
            search_flow_off) with_retry search_flow_off ;;
            search_flow_split) with_retry search_flow_split ;;
            search_flow_splitlocal) with_retry search_flow_splitlocal ;;
            search_flow_instant) with_retry search_flow_instant ;;
            search_flow_plain) with_retry search_flow_plain ;;
            search_flow_shell) with_retry search_flow_shell ;;
        esac
    done
    run_report
    if [ "$DRY_RUN" = 1 ]; then
        say "  probe_report.py --search-flow-verdict $OUTS/$LABEL.<search_flow|search_flow_off|search_flow_split|search_flow_splitlocal|search_flow_instant|search_flow_plain|search_flow_shell>.r1.app.a<n>"
        return 0
    fi
    : > "$OUTS/$LABEL.search_flow.md"
    for row in $rows; do
        latest="$(roles_latest "$LABEL.$row.r1.app")"
        [ -n "$latest" ] || fail_exit "no finished $row launch for $LABEL"
        verdict="$("$REPORT" --search-flow-verdict "$latest")"
        code=$?
        [ "$code" = 0 ] || [ "$code" = 2 ] || fail_exit "the report couldn't read $latest"
        say "Search flow, $row: $verdict"
        "$REPORT" --search-flow-report "$latest" >> "$OUTS/$LABEL.search_flow.md"
        [ "$code" = 0 ] || failed=1
    done
    say "The numbers: $OUTS/$LABEL.search_flow.md"
    [ "$failed" = 0 ] || fail_exit "a check of the search flow trial failed. See the verdicts above."
}

# ---------------------------------------------------------------------------------- search stream

# U3-2 (docs/design/2026-11-17-unified-search.md): one launch on a fresh copy, owned at once, with search-browser.txt, the
# 10k fixture active (the picks and the fakes' tracks come from it), Browsing, the own engine and Preview pinned, the fake
# sources of the stream spec registered, and a quit-check.
search_stream_attempt() {
    local index result
    reset_run || return $?
    index="$(target_index 10k)"
    sandbox prepare-run --layout "$SCRIPT_DIR/layouts/search-browser.txt" --active "${index:-0}" || return $?
    set_run_owner "$LABEL.search_stream"
    ART_EXPECT=any
    STYLE_PIN_JSON="{\"search_engine\": 1, \"jl.browsing.enabled\": 1, \"search_mode\": 0}"
    QUIT_CHECK=1
    FAKE_SOURCE_PROVIDER=(--fake-source stream)
    TRIALS_JSON="{\"kind\": \"search_flow\", \"f10k\": {$(target_fields 10k)}, \"stream\": 1}"
    TRIALS_TEXT="search_flow with search-browser.txt, Browsing on, the three fake sources of the stream spec: texts typed at 80 ms a key while pages come every 50, 200 and 1000 ms, a cancel mid-stream, an error after a page, a source ended part-filled after and before a later one's first page, Return with an Enter-only source"
    run_launch "$LABEL.search_stream.r1.app" search_stream 1 app
    result=$?
    FAKE_SOURCE_PROVIDER=()
    STYLE_PIN_JSON=""
    return "$result"
}

run_search_stream() {
    local verdict latest code
    preflight
    LAUNCHES_LEFT=1
    if [ "$DRY_RUN" = 0 ]; then
        mkdir -p "$OUTS" || die "can't create $OUTS"
        LOG="$OUTS/$LABEL.log"
    fi
    if launch_done "$LABEL.search_stream.r1.app"; then
        say "Nothing to run."
    else
        say "The search stream run: one launch on a fresh run copy with the 10k fixture active, the own engine pinned and the probe's streaming fake sources. Estimate: about 2 min."
        with_retry search_stream_attempt
    fi
    run_report
    if [ "$DRY_RUN" = 1 ]; then
        say "  probe_report.py --search-stream-verdict $OUTS/$LABEL.search_stream.r1.app.a<n>"
        return 0
    fi
    latest="$(roles_latest "$LABEL.search_stream.r1.app")"
    [ -n "$latest" ] || fail_exit "no finished search_stream launch for $LABEL"
    verdict="$("$REPORT" --search-stream-verdict "$latest")"
    code=$?
    [ "$code" = 0 ] || [ "$code" = 2 ] || fail_exit "the report couldn't read $latest"
    say "Search stream: $verdict"
    "$REPORT" --search-stream-report "$latest" > "$OUTS/$LABEL.search_stream.md"
    [ "$?" = "$code" ] || fail_exit "the numbers couldn't be written to $OUTS/$LABEL.search_stream.md"
    say "The numbers: $OUTS/$LABEL.search_stream.md"
    [ "$code" = 0 ] || fail_exit "a check of the search stream trial failed. See the verdict above."
}

# ---------------------------------------------------------------------------------- kinds

# A2a (docs/design/2026-12-18-display-profiles-and-file-info.md, A.9): one launch on a fresh copy, owned at once, with a
# quit-check. $1 the row: kinds (kinds-pair.txt, the main variant, whose steps make each playlist active) or kinds_search
# (kinds-search.txt, Browsing and search_display_style pinned 1, base's active playlist named the Browser by the owner key).
kinds_attempt() {
    local row="$1" index owner result
    reset_run || return $?
    index="$(target_index 10k)"
    if [ "$row" = kinds ]; then
        sandbox prepare-run --layout "$SCRIPT_DIR/layouts/kinds-pair.txt" --active "${index:-0}" || return $?
        STYLE_PIN_JSON=""
        TRIALS_JSON="{\"kind\": \"kinds\", \"variant\": \"main\", \"f10k\": {$(target_fields 10k)}}"
        TRIALS_TEXT="kinds with kinds-pair.txt, Browsing off: K1-K8 on scratch playlists A, B and C, the marks and K5's menu writes in the overlay"
    else
        # The Browser is the playlist the host goes back to at launch (D46), seeded as the active one too, so the first
        # draws are on it: the 10k fixture seeded with --active isn't active by then (a2akinds1).
        index="$(base_active_index)"
        owner="$(index_guid "$index")"
        [ -n "$owner" ] || [ "$DRY_RUN" = 1 ] || { say "no playlist active in base to make the Browser (core.activePlaylistIndex '$index')"; return 1; }
        sandbox prepare-run --layout "$SCRIPT_DIR/layouts/kinds-search.txt" --active "${index:-0}" || return $?
        STYLE_PIN_JSON="{\"jl.browsing.enabled\": 1, \"search_display_style\": 1}"
        TRIALS_JSON="{\"kind\": \"kinds\", \"variant\": \"search\", \"f10k\": {$(target_fields 10k)}, \"browser_owner\": \"${owner:-00000000-0000-0000-0000-000000000000}\"}"
        TRIALS_TEXT="kinds with kinds-search.txt, Browsing and search_display_style pinned 1, base's active playlist the Browser by the owner key: K11, K9, K10"
    fi
    set_run_owner "$LABEL.$row"
    ART_EXPECT=any
    QUIT_CHECK=1
    run_launch "$LABEL.$row.r1.app" "$row" 1 app
    result=$?
    STYLE_PIN_JSON=""
    return "$result"
}

kinds_main() { kinds_attempt kinds; }
kinds_search() { kinds_attempt kinds_search; }

run_kinds() {
    local verdict main search code row
    preflight
    LAUNCHES_LEFT=2
    if [ "$DRY_RUN" = 0 ]; then
        mkdir -p "$OUTS" || die "can't create $OUTS"
        LOG="$OUTS/$LABEL.log"
    fi
    say "The kinds run: two launches, each on a fresh run copy, the search one with base's active playlist the Browser. Estimate: about 4 min, not measured yet."
    for row in kinds kinds_search; do
        if launch_done "$LABEL.$row.r1.app"; then
            say "$row: nothing to run."
            continue
        fi
        case "$row" in
            kinds) with_retry kinds_main ;;
            kinds_search) with_retry kinds_search ;;
        esac
    done
    run_report
    if [ "$DRY_RUN" = 1 ]; then
        say "  probe_report.py --kinds-verdict $OUTS/$LABEL.kinds.r1.app.a<n> $OUTS/$LABEL.kinds_search.r1.app.a<n>"
        return 0
    fi
    main="$(roles_latest "$LABEL.kinds.r1.app")"
    search="$(roles_latest "$LABEL.kinds_search.r1.app")"
    [ -n "$main" ] && [ -n "$search" ] || fail_exit "no finished pair of kinds launches for $LABEL"
    verdict="$("$REPORT" --kinds-verdict "$main" "$search")"
    code=$?
    [ "$code" = 0 ] || [ "$code" = 2 ] || fail_exit "the report couldn't read $main and $search"
    say "Kinds: $verdict"
    say "The numbers: the report's \"Kinds\" section, $OUTS/$LABEL.report.md"
    [ "$code" = 0 ] || fail_exit "a check of the kinds trial failed. See the report's \"Kinds\"."
}

# ---------------------------------------------------------------------------------- fileinfo

# B1 (docs/design/2026-12-18-display-profiles-and-file-info.md, B.5): one launch on a fresh copy, owned at once, with a
# quit-check: fileinfo-pair.txt, the 10k fixture seeded active (the trial makes it active itself: seeded, it isn't by the
# first draw, D46).
fileinfo_attempt() {
    local index result
    reset_run || return $?
    index="$(target_index 10k)"
    sandbox prepare-run --layout "$SCRIPT_DIR/layouts/fileinfo-pair.txt" --active "${index:-0}" || return $?
    STYLE_PIN_JSON=""
    TRIALS_JSON="{\"kind\": \"fileinfo\", \"f10k\": {$(target_fields 10k)}}"
    TRIALS_TEXT="fileinfo with fileinfo-pair.txt, Browsing off: the 10k fixture's selection and focus step by step, then put back"
    set_run_owner "$LABEL.fileinfo"
    ART_EXPECT=any
    QUIT_CHECK=1
    run_launch "$LABEL.fileinfo.r1.app" fileinfo 1 app
    result=$?
    return "$result"
}

run_fileinfo() {
    local verdict folder code
    preflight
    LAUNCHES_LEFT=1
    if [ "$DRY_RUN" = 0 ]; then
        mkdir -p "$OUTS" || die "can't create $OUTS"
        LOG="$OUTS/$LABEL.log"
    fi
    say "The File Info run: one launch on a fresh run copy. Estimate: about 2 min, not measured yet."
    if launch_done "$LABEL.fileinfo.r1.app"; then
        say "fileinfo: nothing to run."
    else
        with_retry fileinfo_attempt
    fi
    run_report
    if [ "$DRY_RUN" = 1 ]; then
        say "  probe_report.py --fileinfo-verdict $OUTS/$LABEL.fileinfo.r1.app.a<n>"
        return 0
    fi
    folder="$(roles_latest "$LABEL.fileinfo.r1.app")"
    [ -n "$folder" ] || fail_exit "no finished fileinfo launch for $LABEL"
    verdict="$("$REPORT" --fileinfo-verdict "$folder")"
    code=$?
    [ "$code" = 0 ] || [ "$code" = 2 ] || fail_exit "the report couldn't read $folder"
    say "File Info: $verdict"
    say "The numbers: the report's \"File Info\" section, $OUTS/$LABEL.report.md"
    [ "$code" = 0 ] || fail_exit "a check of the File Info trial failed. See the report's \"File Info\"."
}

# ---------------------------------------------------------------------------------- tag editing

# S47: the fixture under the probe root, made once and never written after.
tag_fixture() {
    local made
    if [ "$DRY_RUN" = 1 ]; then
        say "  python3 -I $SCRIPT_DIR/fixtures/make_tag_fixture.py --root $ROOT"
        return 0
    fi
    made="$(python3 -I "$SCRIPT_DIR/fixtures/make_tag_fixture.py" --root "$ROOT")" || die "the tag fixture couldn't be made under $ROOT/fixtures"
    [ "$made" = "$ROOT/fixtures/tag-edit" ] || die "the tag fixture isn't where it should be: $made"
}

# The launch's own copies in its out folder, and the trial over them, as the generator prints it.
tag_edit_copies() {
    if [ "$DRY_RUN" = 1 ]; then
        say "  python3 -I $SCRIPT_DIR/fixtures/make_tag_fixture.py --root $ROOT --launch $OUTS/$1"
        return 0
    fi
    TRIALS_JSON="$(python3 -I "$SCRIPT_DIR/fixtures/make_tag_fixture.py" --root "$ROOT" --launch "$OUTS/$1")" ||
        fail_exit "the launch's copies of the tag fixture couldn't be made: $1"
}

# One launch on a fresh copy, owned at once, with no volume bookmarks (NO_VOLUME, which check_volume_cut holds it to), the
# 10k fixture active, the probe's field provider registered, and a quit-check.
tag_edit_attempt() {
    local index result
    reset_run || return $?
    index="$(target_index 10k)"
    sandbox prepare-run --active "${index:-0}" --no-volume-bookmarks || return $?
    set_run_owner "$LABEL.tag_edit"
    ART_EXPECT=any
    STYLE_PIN_JSON=""
    QUIT_CHECK=1
    FIELDS_PROVIDER=(--fields)
    TRIALS_JSON=""
    TRIALS_TEXT="tag_edit: in-place edits in List and Rows and writes asked of the writer itself, each on a generated file of its own"
    run_launch "$LABEL.tag_edit.r1.app" tag_edit 1 app
    result=$?
    FIELDS_PROVIDER=()
    return "$result"
}

run_tag_edit() {
    local verdict folder code
    preflight
    LAUNCHES_LEFT=1
    if [ "$DRY_RUN" = 0 ]; then
        mkdir -p "$OUTS" || die "can't create $OUTS"
        LOG="$OUTS/$LABEL.log"
    fi
    say "The tag editing run: one launch on a fresh run copy with no volume bookmarks. Estimate: about 4 min, not measured yet."
    if launch_done "$LABEL.tag_edit.r1.app"; then
        say "tag_edit: nothing to run."
    else
        tag_fixture
        with_retry tag_edit_attempt
    fi
    run_report
    if [ "$DRY_RUN" = 1 ]; then
        say "  probe_report.py --tag-edit-verdict $OUTS/$LABEL.tag_edit.r1.app.a<n>"
        return 0
    fi
    folder="$(roles_latest "$LABEL.tag_edit.r1.app")"
    [ -n "$folder" ] || fail_exit "no finished tag_edit launch for $LABEL"
    verdict="$("$REPORT" --tag-edit-verdict "$folder")"
    code=$?
    [ "$code" = 0 ] || [ "$code" = 2 ] || fail_exit "the report couldn't read $folder"
    say "Tag editing: $verdict"
    say "The cases: the report's \"Tag editing\" section, $OUTS/$LABEL.report.md"
    [ "$code" = 0 ] || fail_exit "a check of the tag editing trial failed. See the report's \"Tag editing\"."
}

# ---------------------------------------------------------------------------------- notes

# Part 1 on a fresh copy and part 2 on what its quit left, each with the 10k fixture active and a quit-check.
notes_attempt() {
    local index part
    reset_run || return $?
    set_run_owner "$LABEL.notes"
    index="$(target_index 10k)"
    ART_EXPECT=any
    STYLE_PIN_JSON=""
    QUIT_CHECK=1
    for part in 1 2; do
        sandbox prepare-run --active "${index:-0}" || return $?
        TRIALS_JSON="{\"kind\": \"notes\", \"part\": $part, \"f10k\": {$(target_fields 10k)}}"
        TRIALS_TEXT="notes part $part: $([ "$part" = 1 ] && say "every edit with its undo, then a note and an edit right before the quit" || say "what the quit saved")"
        run_launch "$LABEL.notes.r$part.app" notes "$part" app || return $?
    done
}

run_notes() {
    local verdict first second code
    preflight
    LAUNCHES_LEFT=2
    if [ "$DRY_RUN" = 0 ]; then
        mkdir -p "$OUTS" || die "can't create $OUTS"
        LOG="$OUTS/$LABEL.log"
    fi
    say "The notes run: two launches on one run copy, the first fresh. Estimate: about 4 min, not measured yet."
    if launch_done "$LABEL.notes.r1.app" && launch_done "$LABEL.notes.r2.app"; then
        say "notes: nothing to run."
    else
        with_retry notes_attempt
    fi
    run_report
    if [ "$DRY_RUN" = 1 ]; then
        say "  probe_report.py --notes-verdict $OUTS/$LABEL.notes.r1.app.a<n> $OUTS/$LABEL.notes.r2.app.a<n>"
        return 0
    fi
    first="$(roles_latest "$LABEL.notes.r1.app")"
    second="$(roles_latest "$LABEL.notes.r2.app")"
    [ -n "$first" ] && [ -n "$second" ] || fail_exit "no finished pair of notes launches for $LABEL"
    verdict="$("$REPORT" --notes-verdict "$first" "$second")"
    code=$?
    [ "$code" = 0 ] || [ "$code" = 2 ] || fail_exit "the report couldn't read $first and $second"
    say "Notes: $verdict"
    say "Every check: the report's \"Notes\" section, $OUTS/$LABEL.report.md"
    [ "$code" = 0 ] || fail_exit "a check of the notes trial failed. See the report's \"Notes\"."
}

# ---------------------------------------------------------------------------------- tag links

# S48: the launch's own files in its out folder, and the trial over them, as the generator prints it.
tag_links_files() {
    if [ "$DRY_RUN" = 1 ]; then
        say "  python3 -I $SCRIPT_DIR/fixtures/make_link_fixture.py --root $ROOT --launch $OUTS/$1"
        return 0
    fi
    TRIALS_JSON="$(python3 -I "$SCRIPT_DIR/fixtures/make_link_fixture.py" --root "$ROOT" --launch "$OUTS/$1")" ||
        fail_exit "the launch's files for the tag links couldn't be made: $1"
}

# One launch on a fresh copy, owned at once, with no volume bookmarks (NO_VOLUME, which check_volume_cut holds it to), the
# search element above a plain panel, Browsing on, the own engine, the 10k fixture active, and a quit-check.
tag_links_attempt() {
    local index
    reset_run || return $?
    index="$(target_index 10k)"
    sandbox prepare-run --layout "$SCRIPT_DIR/layouts/search-plain.txt" --active "${index:-0}" --no-volume-bookmarks || return $?
    set_run_owner "$LABEL.tag_links"
    ART_EXPECT=any
    STYLE_PIN_JSON='{"search_engine": 1, "jl.browsing.enabled": 1, "search_mode": 0}'
    QUIT_CHECK=1
    TRIALS_JSON=""
    TRIALS_TEXT="tag_links: bpm: typed right after the launch, Local's table on the whole library, both engines, and the links on generated files"
    run_launch "$LABEL.tag_links.r1.app" tag_links 1 app
}

run_tag_links() {
    local verdict folder code
    preflight
    LAUNCHES_LEFT=1
    if [ "$DRY_RUN" = 0 ]; then
        mkdir -p "$OUTS" || die "can't create $OUTS"
        LOG="$OUTS/$LABEL.log"
    fi
    say "The tag links run: one launch on a fresh run copy with no volume bookmarks. Estimate: about 3 min, not measured yet."
    if launch_done "$LABEL.tag_links.r1.app"; then
        say "tag_links: nothing to run."
    else
        with_retry tag_links_attempt
    fi
    run_report
    if [ "$DRY_RUN" = 1 ]; then
        say "  probe_report.py --tag-links-verdict $OUTS/$LABEL.tag_links.r1.app.a<n>"
        return 0
    fi
    folder="$(roles_latest "$LABEL.tag_links.r1.app")"
    [ -n "$folder" ] || fail_exit "no finished tag_links launch for $LABEL"
    verdict="$("$REPORT" --tag-links-verdict "$folder")"
    code=$?
    [ "$code" = 0 ] || [ "$code" = 2 ] || fail_exit "the report couldn't read $folder"
    say "Tag links: $verdict"
    say "The numbers: the report's \"Tag links\" section, $OUTS/$LABEL.report.md"
    [ "$code" = 0 ] || fail_exit "a check of the tag links trial failed. See the report's \"Tag links\"."
}

# ---------------------------------------------------------------------------------- search host

# The engine --search-host pins: its name (own unless --engine core) and its search_engine value (1 own, 0 core).
search_host_engine() { printf '%s' "${SEARCH_HOST_ENGINE:-own}"; }
search_host_engine_value() { if [ "$(search_host_engine)" = core ]; then printf 0; else printf 1; fi; }

# U1-4 (docs/design/2026-11-17-unified-search.md, section 6): one launch on a fresh copy, owned at once, with the 10k fixture
# active (the picks come from it), the engine pinned (U3-1 P0: in the config overlay and in the trial's plan, which the
# trial echoes as engine_pinned) and the probe's fake sources registered, and a quit-check.
search_host_attempt() {
    local index result engine
    reset_run || return $?
    index="$(target_index 10k)"
    sandbox prepare-run --active "${index:-0}" || return $?
    set_run_owner "$LABEL.search_host"
    ART_EXPECT=any
    engine="$(search_host_engine_value)"
    QUIT_CHECK=1
    FAKE_SOURCE_PROVIDER=(--fake-source 1)
    if [ "$SEARCH_HOST_SPLIT" = 1 ]; then
        STYLE_PIN_JSON="{\"search_engine\": $engine, \"search_split_local\": 1}"
        TRIALS_JSON="{\"kind\": \"search_host\", \"engine\": $engine, \"split_local\": 1, \"f10k\": {$(target_fields 10k)}}"
        TRIALS_TEXT="search_host: one host session over Local ($(search_host_engine) engine, split into Library and Elsewhere) and the three fake sources; Local's corpus, the search trial's 12 picks typed through the host at 80 ms a key, a storm of 300 keys 2 ms apart, a flood of 500 pages, a hang to the 15 s deadline, a C++ and an Objective-C throw"
    else
        STYLE_PIN_JSON="{\"search_engine\": $engine}"
        TRIALS_JSON="{\"kind\": \"search_host\", \"engine\": $engine, \"f10k\": {$(target_fields 10k)}}"
        TRIALS_TEXT="search_host: one host session over Local ($(search_host_engine) engine) and the three fake sources; Local's corpus, the search trial's 12 picks typed through the host at 80 ms a key, a storm of 300 keys 2 ms apart, a flood of 500 pages, a hang to the 15 s deadline, a C++ and an Objective-C throw"
    fi
    run_launch "$LABEL.search_host.r1.app" search_host 1 app
    result=$?
    FAKE_SOURCE_PROVIDER=()
    STYLE_PIN_JSON=""
    return "$result"
}

run_search_host() {
    local verdict latest code
    preflight
    LAUNCHES_LEFT=1
    if [ "$DRY_RUN" = 0 ]; then
        mkdir -p "$OUTS" || die "can't create $OUTS"
        LOG="$OUTS/$LABEL.log"
    fi
    if launch_done "$LABEL.search_host.r1.app"; then
        say "Nothing to run."
    else
        say "The search host run: one launch on a fresh run copy with the 10k fixture active, the $(search_host_engine) engine pinned$([ "$SEARCH_HOST_SPLIT" = 1 ] && printf ', Local split') and the probe's fake sources. Estimate: about 3 min, not measured yet."
        with_retry search_host_attempt
    fi
    run_report
    if [ "$DRY_RUN" = 1 ]; then
        say "  probe_report.py --search-host-verdict $OUTS/$LABEL.search_host.r1.app.a<n>"
        return 0
    fi
    latest="$(roles_latest "$LABEL.search_host.r1.app")"
    [ -n "$latest" ] || fail_exit "no finished search_host launch for $LABEL"
    verdict="$("$REPORT" --search-host-verdict "$latest")"
    code=$?
    [ "$code" = 0 ] || [ "$code" = 2 ] || fail_exit "the report couldn't read $latest"
    say "Search host: $verdict"
    "$REPORT" --search-host-report "$latest" > "$OUTS/$LABEL.search_host.md"
    say "The numbers: $OUTS/$LABEL.search_host.md"
    [ "$code" = 0 ] || fail_exit "a check of the search host trial failed. See the verdict above."
}

# ---------------------------------------------------------------------------------- search

# U1-0 (docs/design/2026-11-17-unified-search.md, section 6): a search launch's plan, os or app its cold. The trial reads both
# fixtures; the 10k one is active.
search_trials() {
    local cold="$1" first=full
    [ "$cold" != app ] || first=narrowing
    ART_EXPECT=any
    STYLE_PIN_JSON=""
    QUIT_CHECK=1
    TRIALS_JSON="{\"kind\": \"search\", \"cold\": \"$cold\", \"f10k\": {$(target_fields 10k)}, \"f50k\": {$(target_fields 50k)}}"
    TRIALS_TEXT="search, $cold-cold: the census and Shape U's snapshot, Shape U's index built on main in one go and in slices of 4096 a run-loop turn, a first search on each, the fixtures' custom and playlist indexes, the library's, every playlist's and plan B, flag_sort, 12 picks typed at 80 ms a key (full and narrowing, $first first), the fixed queries, the bare word, quoting, a tag edit, aborts"
}

search_launch() {
    local phase="$1" index
    index="$(target_index 10k)"
    sandbox prepare-run --active "${index:-0}" || return $?
    search_trials "$phase"
    run_launch "$LABEL.search.r1.$phase" search 1 "$phase"
}

# The copy's first launch, quiet: the host's own first-launch work (its saves, the layout it writes) lands here, not in a
# timed one.
search_prime() {
    local index
    reset_run || return $?
    index="$(target_index 10k)"
    sandbox prepare-run --active "${index:-0}" || return $?
    ART_EXPECT=any
    STYLE_PIN_JSON=""
    QUIT_CHECK=0
    TRIALS_JSON='{"kind": "quiet"}'
    TRIALS_TEXT="quiet: the copy's first launch, nothing timed"
    run_launch "$LABEL.search.r1.prime" search 1 prime || return $?
    set_run_owner "$LABEL.search.primed"
}

# As run_cold_hit: a primed copy, a fresh clone of it for the OS-cold launch, the app-cold one on that clone. An OS-cold
# launch may hint its locations however it ends, so the copy is barred (.search.spent) before it starts, and one that
# didn't finish has its retry start from a fresh copy and prime again.
search_attempt() {
    local tag="$LABEL.search.r1" status
    if ! launch_done "$tag.os" || [ "$(run_owner)" != "$LABEL.search" ]; then
        if [ "$(run_owner)" != "$LABEL.search.primed" ]; then
            search_prime || return $?
        fi
        sandbox reclone || return $?
        set_run_owner "$LABEL.search.spent"
        search_launch os
        status=$?
        [ "$status" = 0 ] || return "$status"
        set_run_owner "$LABEL.search"
    fi
    search_launch app
}

# The run's last launch, on the search launches' copy: whether a custom index made on main takes its tracks off main
# (add_tracks on a worker, 4096 at a time). On the Mac core 2.26 create_index bugchecks off main; a crash here is the
# answer this launch is for, so wait takes --crash-ok, and the launch is neither retried nor the run failed for it.
search_offmain_launch() {
    local index status=0
    index="$(target_index 10k)"
    sandbox prepare-run --active "${index:-0}" || return $?
    ART_EXPECT=any
    STYLE_PIN_JSON=""
    QUIT_CHECK=1
    TRIALS_JSON='{"kind": "search_offmain"}'
    TRIALS_TEXT="search_offmain: create_index over no tracks on main, add_tracks off main 4096 tracks a step, one search off main, the release on main; a crash is its answer, never retried"
    WAIT_ARGS=(--crash-ok)
    run_launch "$LABEL.search.r1.offmain" search 1 offmain || status=$?
    WAIT_ARGS=()
    return "$status"
}

# The off-main launch's latest attempt folder, by number, or nothing.
search_offmain_folder() {
    local dir n best=0 found=""
    for dir in "$OUTS/$LABEL.search.r1.offmain".a*/; do
        [ -d "$dir" ] || continue
        n="${dir%/}"
        n="${n##*.a}"
        case "$n" in ""|*[!0-9]*) continue ;; esac
        [ "$n" -gt "$best" ] || continue
        best="$n"
        found="${dir%/}"
    done
    say "$found"
}

# Where the off-main launch was when it ended, by its last search_offmain line: a step begun and never ended is the one a
# crash came in.
search_offmain_step() {
    local folder="$1" pid events
    pid="$(cat "$folder/launch.pid" 2>/dev/null)"
    events="$folder/events-$pid.tsv"
    if [ -z "$pid" ] || [ ! -f "$events" ]; then
        say "no step: the launch left no events"
        return 0
    fi
    awk -F'\t' '$1 == "# search_offmain" { line = $3 }
        END {
            if (line == "") { print "no step: none begun"; exit }
            n = split(line, parts, " ")
            step = ""; phase = ""; chunk = ""; chunks = ""
            for (i = 1; i <= n; i++) {
                split(parts[i], kv, "=")
                if (kv[1] == "step") step = kv[2]
                else if (kv[1] == "phase") phase = kv[2]
                else if (kv[1] == "chunk") chunk = kv[2]
                else if (kv[1] == "chunks") chunks = kv[2]
            }
            where = "step " step (chunk != "" ? ", chunk " chunk " of " chunks : "")
            if (phase == "begin") print where ", begun and never ended"
            else print where ", " phase
        }' "$events"
}

# The off-main launch, once, on the copy the search launches had. Never retried, and the run goes on whatever it does: a
# crash, a hang or a failure is reported, and the search report is written from the two search launches all the same.
search_offmain_run() {
    local status=0 folder report trial
    launch_done "$LABEL.search.r1.offmain" && return 0
    if [ "$DRY_RUN" = 0 ] && [ "$(run_owner)" != "$LABEL.search" ]; then
        say "The off-main launch: not run, as the run copy isn't the search launches' any more (its owner: $(run_owner)). The report says so."
        return 0
    fi
    search_offmain_launch || status=$?
    [ "$DRY_RUN" = 0 ] || return 0
    folder="$(search_offmain_folder)"
    if [ -n "$folder" ] && [ -f "$folder/crashed.txt" ]; then
        report="$(sed -n 's/^report=//p' "$folder/crashed.txt")"
        say "The off-main launch ended early, in $(search_offmain_step "$folder"): that is its answer, not retried. Crash report: ${report:-none}"
    elif [ "$status" = 0 ]; then
        trial="$(grep -o 'kind=search_offmain status=[a-z_]*' "$folder"/events-*.tsv 2>/dev/null | tail -1)"
        say "The off-main launch ran its plan: ${trial:-no trial_end}, last $(search_offmain_step "$folder")."
    else
        say "The off-main launch failed with exit $status, not retried: in ${folder:+$(search_offmain_step "$folder")}${folder:-no folder}. See $LOG"
    fi
    return 0
}

# Launches to go, by what search_attempt and search_offmain_run would do.
search_launches_left() {
    local tag="$LABEL.search.r1" left
    if launch_done "$tag.os" && launch_done "$tag.app"; then
        left=0
    elif launch_done "$tag.os" && [ "$(run_owner)" = "$LABEL.search" ]; then
        left=1
    elif [ "$(run_owner)" = "$LABEL.search.primed" ]; then
        left=2
    else
        left=3
    fi
    if ! launch_done "$tag.offmain" && { [ "$left" != 0 ] || [ "$(run_owner)" = "$LABEL.search" ]; }; then
        left=$((left + 1))
    fi
    say "$left"
}

run_search() {
    local os app offmain code out offmain_args=()
    preflight
    LAUNCHES_LEFT="$(search_launches_left)"
    if [ "$DRY_RUN" = 0 ]; then
        mkdir -p "$OUTS" || die "can't create $OUTS"
        LOG="$OUTS/$LABEL.log"
    fi
    if [ "$LAUNCHES_LEFT" = 0 ]; then
        say "Nothing to run."
    else
        if launch_done "$LABEL.search.r1.os" && launch_done "$LABEL.search.r1.app"; then
            say "The search run: the off-main launch, once, on the search launches' copy. A crash there is its answer: not retried, and the run goes on."
        else
            say "The search run: $LAUNCHES_LEFT launches on one run copy with the 10k fixture active, a quiet first one, then OS-cold and app-cold search launches on a fresh clone of it, then the off-main launch on that clone, once: a crash there is its answer, not retried. Estimate: about 13 min, not measured yet."
            with_retry search_attempt
        fi
        search_offmain_run
    fi
    run_report
    out="$OUTS/$LABEL.search.md"
    if [ "$DRY_RUN" = 1 ]; then
        say "  probe_report.py --search-report $OUTS/$LABEL.search.r1.os.a<n> $OUTS/$LABEL.search.r1.app.a<n> --search-offmain $OUTS/$LABEL.search.r1.offmain.a<n> > $out"
        return 0
    fi
    os="$(roles_latest "$LABEL.search.r1.os")"
    app="$(roles_latest "$LABEL.search.r1.app")"
    [ -n "$os" ] && [ -n "$app" ] || fail_exit "no finished search launches for $LABEL"
    offmain="$(search_offmain_folder)"
    [ -z "$offmain" ] || offmain_args=(--search-offmain "$offmain")
    # Exit 0 when both search launches' trials ended ok, 2 when one didn't: the report says which. The off-main launch's
    # outcome is an answer either way, never a failure.
    "$REPORT" --search-report "$os" "$app" ${offmain_args[@]+"${offmain_args[@]}"} > "$out"
    code=$?
    [ "$code" = 0 ] || [ "$code" = 2 ] || fail_exit "the report couldn't read $os and $app"
    sed -n '/^## Exit/,$p' "$out"
    say "The search report: $out"
    [ "$code" = 0 ] || fail_exit "a search launch's trial didn't end ok. See $out."
}

# ---------------------------------------------------------------------------------- the group pattern

# P9-5: the fixture's folder under the probe root, made once and never written after (make_group_fixture.py refuses a folder
# that differs). A dry run only says what it would run.
group_fixture() {
    local made
    if [ "$DRY_RUN" = 1 ]; then
        GROUP_FIXTURE="$ROOT/fixtures/group"
        say "  python3 -I $SCRIPT_DIR/fixtures/make_group_fixture.py --root $ROOT"
        return 0
    fi
    made="$(python3 -I "$SCRIPT_DIR/fixtures/make_group_fixture.py" --root "$ROOT")" || die "the group fixture couldn't be made under $ROOT/fixtures"
    [ "$made" = "$ROOT/fixtures/group" ] || die "the group fixture isn't where it should be: $made"
    case "$made" in *'"'*|*'\'*) die "the group fixture's path can't go in a plan: $made" ;; esac
    GROUP_FIXTURE="$made"
}

# One of the pair, with the 10k fixture active. Part 1 is the trial; part 2 pins B and reads what part 1 left: the hits under
# B's key, then the edits trial and the shadow check under it (step 7).
group_pattern_launch() {
    local part="$1" index status=0
    index="$(target_index 10k)"
    sandbox prepare-run --active "${index:-0}" || return $?
    ART_EXPECT=any
    STYLE_PIN_JSON=""
    TRIALS_JSON=""
    TRIALS_TEXT=""
    if [ "$part" = 1 ]; then
        GROUP_PRESET_PLAN=""
        TRIALS_JSON="{\"kind\": \"group_pattern\", \"fixture\": \"$GROUP_FIXTURE\", \"f10k\": {$(target_fields 10k)}, \"f50k\": {$(target_fields 50k)}}"
        TRIALS_TEXT="group_pattern: the fixture off and on in List, Rows and Grid, the invariant on 10k and 50k, B opened on both"
    else
        GROUP_PRESET_PLAN=invariant
        add_trial cold 10k top cold hit
        add_trial switch 50k top first hit
        add_trial switch 10k top revisit hit
        add_trial edits 10k top edits any "" ", \"replace_with\": {$(target_fields 50k)}"
        add_trial shadow 10k shadow shadow any
        add_trial shadow 50k shadow shadow any
        TRIALS_TEXT="group_preset invariant: $TRIALS_TEXT"
    fi
    run_launch "$LABEL.group_pattern.r$part.app" group_pattern "$part" app || status=$?
    GROUP_PRESET_PLAN=""
    return "$status"
}

# Both launches, the first on a fresh copy, owned at once: part 2 reads what part 1 left in it, so a failed launch of either
# runs the pair again from a fresh copy.
group_pattern_attempt() {
    reset_run || return $?
    set_run_owner "$LABEL.group_pattern"
    group_pattern_launch 1 || return $?
    group_pattern_launch 2
}

run_group_pattern() {
    local first second verdict
    preflight
    LAUNCHES_LEFT=2
    if [ "$DRY_RUN" = 0 ]; then
        mkdir -p "$OUTS" || die "can't create $OUTS"
        LOG="$OUTS/$LABEL.log"
    fi
    group_fixture
    if launch_done "$LABEL.group_pattern.r1.app" && launch_done "$LABEL.group_pattern.r2.app"; then
        say "Nothing to run."
    else
        say "Two launches on one run copy, the first fresh, each with the 10k fixture active. Estimate: about 3 min in all, not measured yet."
        EDITS_TRIAL=1
        with_retry group_pattern_attempt
        EDITS_TRIAL=0
    fi
    run_report
    if [ "$DRY_RUN" = 1 ]; then
        say "  probe_report.py --group-pattern-verdict $OUTS/$LABEL.group_pattern.r1.app.a<n> $OUTS/$LABEL.group_pattern.r2.app.a<n>"
        return 0
    fi
    first="$(roles_latest "$LABEL.group_pattern.r1.app")"
    second="$(roles_latest "$LABEL.group_pattern.r2.app")"
    [ -n "$first" ] && [ -n "$second" ] || fail_exit "no finished pair of group_pattern launches for $LABEL"
    verdict="$("$REPORT" --group-pattern-verdict "$first" "$second")" || fail_exit "the report couldn't read $first and $second"
    say "Group pattern: $verdict"
    [ "${verdict%%:*}" = pass ] || fail_exit "a check of the group_pattern trial failed. See the report's \"Group pattern\"."
}

# ---------------------------------------------------------------------------------- the header sort

# P9-7: the variant's launch, part 1 or 2 (only quit has a second), each with the 10k fixture active. main and bound are one
# launch on a fresh copy; quit's part 2 reads what part 1 left in the same copy.
sort_launch() {
    local part="$1" index status=0 fixtures
    index="$(target_index 10k)"
    fixtures="\"f10k\": {$(target_fields 10k)}, \"f50k\": {$(target_fields 50k)}"
    ART_EXPECT=any
    STYLE_PIN_JSON=""
    case "$SORT_VARIANT" in
        main)
            sandbox prepare-run --active "${index:-0}" || return $?
            TRIALS_JSON="{\"kind\": \"sort\", \"variant\": \"main\", $fixtures}"
            TRIALS_TEXT="sort main: 10k and 50k by a header click, again, Cmd+Z twice, Sort Descending and Undo Sort; Playing, a double click; 200k scratch: a click, Cmd+Z, a lock, a change mid-sort"
            sort_trials_text
            run_launch "$LABEL.sort.r1.app" sort 1 app || status=$?
            ;;
        bound)
            sandbox prepare-run --layout "$SCRIPT_DIR/layouts/bound-pair.txt" --active "${index:-0}" || return $?
            TRIALS_JSON="{\"kind\": \"sort\", \"variant\": \"bound\", $fixtures}"
            TRIALS_TEXT="sort bound: the panel bound to 50k sorts it by its own header and undoes it, with 10k active"
            sort_trials_text
            run_launch "$LABEL.sort_bound.r1.app" sort_bound 1 app || status=$?
            ;;
        quit)
            sandbox prepare-run --active "${index:-0}" || return $?
            if [ "$part" = 1 ]; then
                QUIT_CHECK=1
                TRIALS_JSON="{\"kind\": \"sort\", \"variant\": \"quit\", $fixtures}"
                TRIALS_TEXT="sort quit: the 200k scratch playlist made and opened, the art loads out waited for, a header click, the quit with its sort out"
                sort_trials_text
                run_launch "$LABEL.sort_quit.r1.app" sort_quit 1 app || status=$?
                QUIT_CHECK=0
            else
                TRIALS_JSON="{\"kind\": \"smoke\"}, {\"kind\": \"sort\", \"variant\": \"quit_check\", $fixtures}"
                TRIALS_TEXT="smoke, then sort quit_check: the scratch playlist's order read and the playlist removed"
                run_launch "$LABEL.sort_quit.r2.app" sort_quit 2 app || status=$?
            fi
            ;;
    esac
    return "$status"
}

# P9-8's A/B: the arm, on the launch's line.
sort_trials_text() {
    [ -z "$OWN_WINDOW" ] || TRIALS_TEXT="$TRIALS_TEXT; own_window $OWN_WINDOW (P9-8's A/B)"
}

sort_attempt() {
    reset_run || return $?
    case "$SORT_VARIANT" in
        main) set_run_owner "$LABEL.sort" ;;
        bound) set_run_owner "$LABEL.sort_bound" ;;
        quit) set_run_owner "$LABEL.sort_quit" ;;
    esac
    sort_launch 1 || return $?
    [ "$SORT_VARIANT" != quit ] || sort_launch 2
}

# The launches' folders: one, or quit's two.
sort_rows() {
    case "$SORT_VARIANT" in
        main) say "sort.r1.app" ;;
        bound) say "sort_bound.r1.app" ;;
        quit) say "sort_quit.r1.app sort_quit.r2.app" ;;
    esac
}

run_sort() {
    local row rows done_all=1 dirs=() verdict flag
    preflight
    rows="$(sort_rows)"
    LAUNCHES_LEFT=$(wc -w <<< "$rows" | tr -d ' ')
    if [ "$DRY_RUN" = 0 ]; then
        mkdir -p "$OUTS" || die "can't create $OUTS"
        LOG="$OUTS/$LABEL.log"
    fi
    for row in $rows; do
        launch_done "$LABEL.$row" || done_all=0
    done
    if [ "$done_all" = 1 ]; then
        say "Nothing to run."
    else
        case "$SORT_VARIANT" in
            main) say "The sort run: one launch on a fresh run copy with the 10k fixture active. Estimate: about 5 min, not measured yet." ;;
            bound) say "The bound sort run: one launch on a fresh run copy with bound-pair.txt and the 10k fixture active. Estimate: about 2 min, not measured yet." ;;
            quit) say "The quit sort run: two launches on one run copy, the first fresh. Estimate: about 3 min, not measured yet." ;;
        esac
        with_retry sort_attempt
    fi
    run_report
    case "$SORT_VARIANT" in
        main) flag=--sort-verdict ;;
        bound) flag=--sort-bound-verdict ;;
        quit) flag=--sort-quit-verdict ;;
    esac
    if [ "$DRY_RUN" = 1 ]; then
        say "  probe_report.py $flag $(for row in $rows; do printf '%s ' "$OUTS/$LABEL.$row.a<n>"; done)"
        return 0
    fi
    for row in $rows; do
        dirs+=("$(roles_latest "$LABEL.$row")")
        [ -n "${dirs[${#dirs[@]}-1]}" ] || fail_exit "no finished $row launch for $LABEL"
    done
    verdict="$("$REPORT" "$flag" "${dirs[@]}")" || fail_exit "the report couldn't read ${dirs[*]}"
    say "Header sort ($SORT_VARIANT): $verdict"
    [ "${verdict%%:*}" = pass ] || fail_exit "a check of the sort trial failed. See the report's \"Header sort\"."
}

# ---------------------------------------------------------------------------------- the shell trial

# P9-9 (N7): each run's launches, one shell_trial action each, in order, and the fault the run gives its faulty launch.
readonly SHELL_TRIAL_RUNS="main edited after_saved after_state after_layout corrupt_saved back_after_edited_copy back_after_restore skip_restore"

# The run's actions, in launch order.
shell_trial_actions() {
    case "$1" in
        after_saved|after_state|after_layout) say "switch mode" ;;
        back_after_edited_copy) say "switch back back" ;;
        *) say "switch back mode" ;;
    esac
}

# shell_trial_launch <rep> <action> [<fault>]: one launch of the run, owned with the copy. A step fault exits at its point, which
# wait takes with --fault-exit; launch 3 of main, edited and skip_restore adds listops on the 10k fixture and smoke, with the
# smoke-check after it.
shell_trial_launch() {
    local rep="$1" action="$2" fault="${3:-}" status=0 index smoke=0
    ART_EXPECT=any
    STYLE_PIN_JSON=""
    LAUNCH_EXTRA_WAIT=0
    QUIT_CHECK=0
    PREFS_DIFF_ARGS=(--allow-added-tabs --fail-removed)
    WAIT_ARGS=()
    TRIALS_JSON="{\"kind\": \"shell_trial\", \"run\": \"$SHELL_TRIAL\", \"action\": \"$action\"$([ -z "$fault" ] || printf ', "fault": "%s"' "$fault")}"
    TRIALS_TEXT="shell_trial $action$([ -z "$fault" ] || printf ' with the fault %s' "$fault")"
    case "$fault" in
        after_saved|after_state|after_layout|back_after_edited_copy|back_after_restore)
            WAIT_ARGS=(--fault-exit)
            TRIALS_TEXT="$TRIALS_TEXT, which exits there (70) as a crash would"
            ;;
    esac
    case "$SHELL_TRIAL:$rep" in
        main:3|edited:3|skip_restore:3) smoke=1 ;;
    esac
    if [ "$smoke" = 1 ]; then
        index="$(target_index 10k)"
        sandbox prepare-run --active "${index:-0}" || return $?
        local shell="$TRIALS_JSON" shell_text="$TRIALS_TEXT"
        build_listops_trials
        TRIALS_JSON="$shell, $TRIALS_JSON, {\"kind\": \"smoke\"}"
        TRIALS_TEXT="$shell_text, then $TRIALS_TEXT, then smoke"
    fi
    run_launch "$LABEL.shell_trial.r$rep.app" shell_trial "$rep" app || status=$?
    PREFS_DIFF_ARGS=()
    WAIT_ARGS=()
    [ "$status" = 0 ] || return "$status"
    [ "$smoke" = 0 ] || welcome_smoke_check "$LABEL.shell_trial.r$rep.app"
}

# The run's launches, the first on a fresh copy with JL Shell added, owned at once: each reads what the one before left in
# the copy, so a failed launch runs them all again from a fresh copy.
shell_trial_attempt() {
    reset_run || return $?
    set_run_owner "$LABEL.shell_trial"
    sandbox prepare-run --add-component foo_jl_shell || return $?
    case "$SHELL_TRIAL" in
        after_saved|after_state|after_layout)
            shell_trial_launch 1 switch "$SHELL_TRIAL" || return $?
            shell_trial_launch 2 mode
            ;;
        *)
            shell_trial_launch 1 switch || return $?
            # The edit (p9-design P9-9's negative control, and N7's back_after_edited_copy state): another JL Shell layout
            # over the one the switch wrote, so launch 2's Back has an edit to keep.
            case "$SHELL_TRIAL" in
                edited|back_after_edited_copy)
                    sandbox prepare-run --layout "$SCRIPT_DIR/layouts/shell-trial-edited.txt" || return $? ;;
            esac
            case "$SHELL_TRIAL" in
                main|edited) shell_trial_launch 2 back || return $? ;;
                *) shell_trial_launch 2 back "$SHELL_TRIAL" || return $? ;;
            esac
            # back_after_edited_copy: a Back from what the fault left, which must run to its end.
            if [ "$SHELL_TRIAL" = back_after_edited_copy ]; then
                shell_trial_launch 3 back
            else
                shell_trial_launch 3 mode
            fi
            ;;
    esac
}

run_shell_trial() {
    local actions count rep done_all=1 verdict r2
    local -a dirs=()
    preflight
    actions="$(shell_trial_actions "$SHELL_TRIAL")"
    count=$(wc -w <<< "$actions" | tr -d ' ')
    LAUNCHES_LEFT="$count"
    if [ "$DRY_RUN" = 0 ]; then
        mkdir -p "$OUTS" || die "can't create $OUTS"
        LOG="$OUTS/$LABEL.log"
    fi
    for rep in $(seq 1 "$count"); do
        launch_done "$LABEL.shell_trial.r$rep.app" || done_all=0
    done
    if [ "$done_all" = 1 ]; then
        say "Nothing to run."
    else
        say "The shell trial run $SHELL_TRIAL: $count launches on one fresh run copy with JL Shell added ($actions). Estimate: about 1 min each, not measured yet."
        with_retry shell_trial_attempt
    fi
    run_report
    if [ "$DRY_RUN" = 1 ]; then
        say "  probe_report.py --shell-trial-verdict $(for rep in $(seq 1 "$count"); do printf '%s ' "$OUTS/$LABEL.shell_trial.r$rep.app.a<n>"; done)"
        case "$SHELL_TRIAL" in
            after_saved|after_state|after_layout) ;;
            *) say "  probe_report.py --shell-trial-r2 on the same launches" ;;
        esac
        return 0
    fi
    for rep in $(seq 1 "$count"); do
        dirs+=("$(roles_latest "$LABEL.shell_trial.r$rep.app")")
        [ -n "${dirs[${#dirs[@]}-1]}" ] || fail_exit "no finished set of shell_trial launches for $LABEL"
    done
    verdict="$("$REPORT" --shell-trial-verdict "${dirs[@]}")" || fail_exit "the report couldn't read ${dirs[*]}"
    say "Shell trial ($SHELL_TRIAL): $verdict"
    # R2, the stop condition, said only where it was measured: launch 1's switch shown to have written the line, and the
    # layout its quit left for launch 2 another. A run whose launch 1 stops at its fault doesn't take it.
    case "$SHELL_TRIAL" in
        after_saved|after_state|after_layout) ;;
        *)
            r2="$("$REPORT" --shell-trial-r2 "${dirs[@]}")" || fail_exit "the report couldn't read ${dirs[*]}"
            case "$r2" in
                "rewritten: "*)
                    say "R2 doesn't hold: the host rewrote UI-Layout.txt at launch 1's quit (${r2#rewritten: }). P9-10 doesn't start; report to the user (p9-design P9-9, the stop condition)." ;;
                "held: "*) ;;
                "not measured: "*)
                    say "R2 was not measured: ${r2#not measured: }. This run says nothing of the stop condition." ;;
                *) fail_exit "the report said of R2: $r2" ;;
            esac
            ;;
    esac
    [ "$SHELL_TRIAL" != skip_restore ] || say "skip_restore is the negative control: its verdict must fail."
    [ "${verdict%%:*}" = pass ] || fail_exit "a check of the shell trial failed. See the report's \"Shell trial\"."
}

# ---------------------------------------------------------------------------------- the styles

# The styles trial's steps, in order: a name, then the settings the step writes through the probe's config overlay, as
# key=value with whole-number values, under the key without foo_simplaylist_mac. The last step puts back what the first
# set, so round_trip_equal holds the same settings drawn twice against each other: List at both ends, whatever the steps
# between draw. Later commits add steps here, and only here: the probe takes whatever the plan lists.
# List's header styles, above tracks and inline; then Rows (Y4) with light group headers and with none, and back to List.
# Then Grid (Y10): medium tiles, the panel 200 pt narrower and back (each a column fewer and more at medium, 176 pt a
# column), large tiles, Rows, small tiles, a group opened beside the anchor's, List, back to Grid with it still open (Y11),
# and back to List. Every key is a kLayout setting, so every settings step after
# the first changes the layout and nothing else; grid_tile_size is in the first and last steps so both have every style
# key, whatever the steps between set.
# A step whose only pair is width=<points> is a width step (Y10): no settings, the panel's scroll view that many points
# wider, or narrower with a minus, so the clip's width changes and nothing else (the probe's stylesStartWidthStep). It
# can't be the first or the last, which the round trip compares as settings.
# A step whose only pair is grid_open=1 is an open step (Y11): no settings, a plain click on the Grid tile beside the
# anchor's in its tile row (the probe's stylesStartOpenStep), so that group opens under the row and neither the viewport's
# top nor the anchor's item moves. 1 is the only value. Then List and back to Grid: the group is still open, at the same
# anchor track, and nothing else moved, so the last step's List is still the first's. Not first or last either.
# A step whose pairs are preview=<choices> and maybe commit=<choice> is a preview step (Y14): the live style preview as the
# Display Style menu drives it, with no menu and no delay (the probe's stylesStartPreviewStep). A session pinned at a track
# in the middle of the view, each choice shown in turn (kDisplayStyleChoices' indices, 0 to STYLES_CHOICE_MAX), then a
# revert, or with commit= that choice committed as the item's action does. preview: Rows with group headers, Grid medium
# and List under the art, then the revert: the panel back as it was, nothing written. preview-commit: Grid medium, then
# List above tracks chosen, the first step's own List, so the panel ends as it began and the round trip still compares:
# its two keys written once, and this panel's own settings_applied finds nothing. Not first or last either.
STYLES_STEPS=(
    "list header_display_style=0 display_style=0 rows_group_headers=1 grid_tile_size=1"
    "preview preview=4,7,3"
    "preview-commit preview=7 commit=0"
    "header2 header_display_style=2"
    "header0 header_display_style=0"
    "rows-light display_style=1 rows_group_headers=1"
    "rows-none display_style=1 rows_group_headers=0"
    "list header_display_style=0 display_style=0 rows_group_headers=1"
    "grid-m display_style=2 grid_tile_size=1"
    "grid-m-narrower width=-200"
    "grid-m-wider width=200"
    "grid-l grid_tile_size=2"
    "rows-light display_style=1 rows_group_headers=1"
    "grid-s display_style=2 grid_tile_size=0"
    "grid-s-open grid_open=1"
    "list-open display_style=0"
    "grid-s-back display_style=2"
    "list header_display_style=0 display_style=0 rows_group_headers=1 grid_tile_size=1"
)
# The most a width step may change the scroll view by, either way, in points (the probe's kStylesWidthMaxPt).
readonly STYLES_WIDTH_MAX=4000
# The last of kDisplayStyleChoices' indices (core/simplaylist/DisplayStyleOptions.h: nine choices), for a preview step.
readonly STYLES_CHOICE_MAX=8

# Whether a step is a preview step: preview=<n>[,<n>...], then maybe commit=<n>, and nothing else.
is_preview_step() {
    [[ "${1#* }" =~ ^preview=[0-9]+(,[0-9]+)*(\ commit=[0-9]+)?$ ]]
}

# Whether a step is a width step: its only pair is width=<points>.
is_width_step() {
    [[ "${1#* }" =~ ^width=-?[0-9]+$ ]]
}

# Whether a step is an open step: its only pair is grid_open=<n>, which check_styles_steps holds to 1.
is_open_step() {
    [[ "${1#* }" =~ ^grid_open=-?[0-9]+$ ]]
}

# Refuses steps the probe or the round trip couldn't use: a bad name or setting, fewer than two, a width step that's
# first, last, 0 or more than STYLES_WIDTH_MAX either way, or with settings beside it, an open step that's first, last,
# with settings beside it or another value than 1, a preview step that's first, last, malformed or with a choice past
# STYLES_CHOICE_MAX, or a last step that doesn't put back what the first set.
check_styles_steps() {
    local step pair first last points pattern='^[a-z_]+=-?[0-9]+$' count="${#STYLES_STEPS[@]}" number=0
    [ "$count" -ge 2 ] || die "STYLES_STEPS: the styles trial needs two steps or more"
    for step in "${STYLES_STEPS[@]}"; do
        case "${step%% *}" in
            ""|*[!A-Za-z0-9_-]*) die "STYLES_STEPS: a step's name is letters, digits, '_' and '-': '$step'" ;;
        esac
        [ "${step#* }" != "$step" ] || die "STYLES_STEPS: a step with no settings: '$step'"
        if [[ "${step#* }" == preview=* || "${step#* }" == *" commit="* ]]; then
            is_preview_step "$step" || die "STYLES_STEPS: a preview step is preview=<n>[,<n>...] [commit=<n>]: '$step'"
            [ "$number" != 0 ] && [ "$number" != $((count - 1)) ] \
                || die "STYLES_STEPS: the first and last steps are settings, for round_trip_equal: '$step'"
            for pair in $(tr ', ' '  ' <<< "${step#* preview=}"); do
                pair="${pair#commit=}"
                [ "$pair" -le "$STYLES_CHOICE_MAX" ] || die "STYLES_STEPS: a choice is 0 to $STYLES_CHOICE_MAX: '$step'"
            done
            number=$((number + 1))
            continue
        fi
        for pair in ${step#* }; do
            [[ "$pair" =~ $pattern ]] || die "STYLES_STEPS: a setting is key=<whole number>: '$pair'"
            [ "${pair%%=*}" != width ] || is_width_step "$step" || die "STYLES_STEPS: width= is a step of its own: '$step'"
            [ "${pair%%=*}" != grid_open ] || is_open_step "$step" || die "STYLES_STEPS: grid_open= is a step of its own: '$step'"
        done
        if is_open_step "$step"; then
            [ "$number" != 0 ] && [ "$number" != $((count - 1)) ] \
                || die "STYLES_STEPS: the first and last steps are settings, for round_trip_equal: '$step'"
            [ "${step#* }" = grid_open=1 ] || die "STYLES_STEPS: an open step is grid_open=1, a tile beside the anchor's: '$step'"
        fi
        if is_width_step "$step"; then
            [ "$number" != 0 ] && [ "$number" != $((count - 1)) ] \
                || die "STYLES_STEPS: the first and last steps are settings, for round_trip_equal: '$step'"
            points="${step#* width=}"
            points="${points#-}"
            [[ "$points" =~ ^[1-9][0-9]*$ ]] && [ "$points" -le "$STYLES_WIDTH_MAX" ] \
                || die "STYLES_STEPS: a width step changes the width by 1 to $STYLES_WIDTH_MAX points: '$step'"
        fi
        number=$((number + 1))
    done
    first="${STYLES_STEPS[0]#* }"
    last="${STYLES_STEPS[${#STYLES_STEPS[@]}-1]#* }"
    [ "$first" = "$last" ] || die "STYLES_STEPS: the last step puts back what the first set, for round_trip_equal: '$first', '$last'"
}

# The plan's steps: [{"name": ..., "settings": {key: number, ...}}, ...], a width step {"name": ..., "width": points}, an
# open step {"name": ..., "grid_open": 1}, a preview step {"name": ..., "preview": [choice, ...]} with "commit": choice for
# the commit variant.
styles_steps_json() {
    local step pair settings points json=""
    for step in "${STYLES_STEPS[@]}"; do
        if is_width_step "$step"; then
            points="${step#* width=}"
            json="$json${json:+, }{\"name\": \"${step%% *}\", \"width\": $points}"
            continue
        fi
        if is_open_step "$step"; then
            json="$json${json:+, }{\"name\": \"${step%% *}\", \"grid_open\": ${step#* grid_open=}}"
            continue
        fi
        if is_preview_step "$step"; then
            settings="${step#* preview=}"
            points=""
            if [[ "$settings" == *" commit="* ]]; then
                points=", \"commit\": ${settings#* commit=}"
                settings="${settings%% *}"
            fi
            json="$json${json:+, }{\"name\": \"${step%% *}\", \"preview\": [${settings//,/, }]$points}"
            continue
        fi
        settings=""
        for pair in ${step#* }; do
            settings="$settings${settings:+, }\"${pair%%=*}\": ${pair#*=}"
        done
        json="$json${json:+, }{\"name\": \"${step%% *}\", \"settings\": {$settings}}"
    done
    printf '[%s]' "$json"
}

# The steps in words: header0 (header_display_style=0), ...
styles_steps_text() {
    local step text=""
    for step in "${STYLES_STEPS[@]}"; do
        text="$text${text:+, }${step%% *} ($(tr ' ' ',' <<< "${step#* }"))"
    done
    say "$text"
}

styles_row() {
    if [ "$FIRST_VISIT" = 1 ]; then
        say "first-$1"
    else
        say "styles-$1"
    fi
}

# The quiet trial on the other fixture, for the host's own switch (D46), then the styles trial on this one. Its switch is
# what opens it: a hit with the layout file the first visiting launch saved, a first visit with --first-visit.
build_styles_trials() {
    local target="$1" other="$2" visit=styles expect=hit step names=""
    if [ "$FIRST_VISIT" = 1 ]; then
        visit=first
        expect=miss
    fi
    TRIALS_JSON=""
    TRIALS_TEXT=""
    ART_EXPECT=any
    add_trial quiet "$other" deep quiet any
    add_trial styles "$target" deep "$visit" "$expect" "$(seed_index "$target" deep)" ", \"steps\": $(styles_steps_json)"
    for step in "${STYLES_STEPS[@]}"; do
        names="$names${names:+ }${step%% *}"
    done
    TRIALS_TEXT="$TRIALS_TEXT, steps $names"
}

# A fresh copy, and a launch that visits both fixtures at their deep anchors and switches away and back, so each has its
# layout file, as the hit matrix's first visiting launch does. It warms the OS cache for --first-visit too, as the miss
# matrix's does. Once per label: a rerun on its copy carries on.
styles_prime() {
    [ "$(run_owner)" != "$LABEL.prime" ] || return 0
    reset_run || return $?
    build_seed 10k-deep
    sandbox prepare-run "${SEED[@]}" || return $?
    build_prime_trials 10k 50k
    LAUNCH_EXTRA_WAIT=0
    run_launch "$LABEL.prime" prime 0 prime || return $?
    set_run_owner "$LABEL.prime"
}

# A launch on the label's copy: both deep anchors seeded and the other fixture active, so the styles trial's switch is
# what opens this one, and with --first-visit no layout file at all.
styles_attempt() {
    local target="$1" other row
    case "$target" in
        10k) other=50k ;;
        *) other=10k ;;
    esac
    row="$(styles_row "$target")"
    build_seed "$other-deep"
    [ "$FIRST_VISIT" = 0 ] || SEED+=(--no-layouts)
    [ "$NO_ART_STORE" = 0 ] || SEED+=(--no-art-store)
    sandbox prepare-run "${SEED[@]}" || return $?
    build_styles_trials "$target" "$other"
    # Rows' stored columns (S44): Duration, which draws as nothing stored does, and an entry that can't be read. An ordinary
    # load copies such a document aside, so a preview step that wrote would show. The fixture's name makes each launch's its own:
    # a copy that's there already isn't written again.
    ROWS_COLUMNS_PLAN='"{\"columns\": [{\"id\": \"builtin.duration\", \"name\": \"Duration\", \"pattern\": \"[%length%]\", \"width\": 50, \"alignment\": \"right\"}, \"not a column, '"$row"'\"]}"'
    LAUNCH_EXTRA_WAIT=$((${#STYLES_STEPS[@]} * STYLES_STEP_WAIT_SECONDS))
    run_launch "$LABEL.$row.r1.app" "$row" 1 app
}

# What a finished launch's checks came to: pass, or fail and which.
styles_verdict() {
    local dir
    for dir in "$OUTS/$1".a*/; do
        [ -f "${dir}measure.done" ] || continue
        "$REPORT" --styles-verdict "${dir%/}" || fail_exit "the report couldn't read $dir"
    done
}

run_styles() {
    local target row left=0 verdict failed=0
    check_styles_steps
    preflight
    for target in 10k 50k; do
        launch_done "$LABEL.$(styles_row "$target").r1.app" || left=$((left + 1))
    done
    [ "$left" = 0 ] || [ "$(run_owner)" = "$LABEL.prime" ] || left=$((left + 1))
    LAUNCHES_LEFT="$left"
    if [ "$DRY_RUN" = 0 ]; then
        mkdir -p "$OUTS" || die "can't create $OUTS"
        LOG="$OUTS/$LABEL.log"
    fi
    say "$left launches to run: a first visiting launch if the run copy isn't this label's, then one per fixture$([ "$FIRST_VISIT" = 0 ] || printf ', each after its copy has lost its layout files'). Estimate: about 2 min each, not measured yet."
    say "Steps: $(styles_steps_text)."
    [ "$left" = 0 ] || with_retry styles_prime
    for target in 10k 50k; do
        launch_done "$LABEL.$(styles_row "$target").r1.app" || with_retry styles_attempt "$target"
    done
    run_report
    if [ "$DRY_RUN" = 1 ]; then
        say "  The renders land in $OUTS/$LABEL.<row>.r1.app.a<n>/styles-<step>-<name>.png"
        say "  probe_report.py --styles-verdict $OUTS/$LABEL.<row>.r1.app.a<n>, for each launch"
        return 0
    fi
    for target in 10k 50k; do
        row="$(styles_row "$target")"
        verdict="$(styles_verdict "$LABEL.$row.r1.app")"
        say "Styles $row: $verdict"
        [ "${verdict%%:*}" = pass ] || failed=1
    done
    say "The renders: $OUTS/$LABEL.<row>.r1.app.a<n>/styles-<step>-<name>.png"
    [ "$failed" = 0 ] || fail_exit "a check of the styles trial failed. See the report's \"Styles\"."
}

# --------------------------------------------------------------------------------- main

main() {
    while [ $# -gt 0 ]; do
        case "$1" in
            --fixtures) FIXTURES=1 ;;
            --shadow) SHADOW=1 ;;
            --inflight) INFLIGHT=1; QUIT_CHECK=1 ;;
            --estimated) ESTIMATED=1 ;;
            --knob) KNOB=1 ;;
            --listops) LISTOPS=1 ;;
            --background-builder) BUILDER=1 ;;
            --builder-switch) BUILDER_SWITCH=1 ;;
            --builder-inflight) BUILDER_INFLIGHT=1; QUIT_CHECK=1 ;;
            --panels) PANELS=1 ;;
            --styles) STYLES=1 ;;
            --first-visit) FIRST_VISIT=1 ;;
            --layout) [ $# -ge 2 ] || die "--layout needs a file"; PANELS_LAYOUT="$2"; shift ;;
            --add-component)
                [ $# -ge 2 ] || die "--add-component needs a name"
                [ "${#PANELS_ADD[@]}" = 0 ] || die "one --add-component"
                PANELS_ADD=(--add-component "$2")
                shift
                ;;
            --hold) [ $# -ge 2 ] || die "--hold needs seconds"; PANELS_HOLD="$2"; shift ;;
            --menu-preview) PANELS_MENU_PREVIEW=1 ;;
            --role-steps) PANELS_ROLE_STEPS=1 ;;
            --bound) BOUND_EDITS=1 ;;
            --router) ROUTER=1 ;;
            --roles) ROLES=1 ;;
            --browser) BROWSER=1 ;;
            --welcome) [ $# -ge 2 ] || die "--welcome needs a run: $WELCOME_RUNS"; WELCOME="$2"; shift ;;
            --welcome-fault) [ $# -ge 2 ] || die "--welcome-fault needs pinned or extra_write"; WELCOME_FAULT="$2"; shift ;;
            --prefs) PREFS=1 ;;
            --status) STATUS=1 ;;
            --status-fault) [ $# -ge 2 ] || die "--status-fault needs nocoalesce or noguard"; STATUS_FAULT="$2"; shift ;;
            --no-provider) STATUS_NO_PROVIDER=1 ;;
            --decorated) DECORATED=1 ;;
            --fields) FIELDS=1 ;;
            --search) SEARCH=1 ;;
            --search-host) SEARCH_HOST=1 ;;
            --engine) [ $# -ge 2 ] || die "--engine needs own or core"; SEARCH_HOST_ENGINE="$2"; shift ;;
            --split-local) SEARCH_HOST_SPLIT=1 ;;
            --search-flow) SEARCH_FLOW=1 ;;
            --search-stream) SEARCH_STREAM=1 ;;
            --kinds) KINDS=1 ;;
            --fileinfo) FILEINFO=1 ;;
            --tag-edit) TAG_EDIT=1 ;;
            --tag-links) TAG_LINKS=1 ;;
            --notes) NOTES=1 ;;
            --group-pattern) GROUP_PATTERN=1 ;;
            --sort) SORT=1 ;;
            --quit) SORT_QUIT=1 ;;
            --own-window) [ $# -ge 2 ] || die "--own-window needs on or off"; OWN_WINDOW="$2"; shift ;;
            --shell-trial)
                [ $# -ge 2 ] || die "--shell-trial needs a run: $SHELL_TRIAL_RUNS"
                SHELL_TRIAL="$2"
                shift
                ;;
            --browsing-hidden)
                [ $# -ge 2 ] || die "--browsing-hidden needs a run: $BROWSING_HIDDEN_RUNS"
                BROWSING_HIDDEN="$2"
                shift
                ;;
            --matrix) [ $# -ge 2 ] || die "--matrix needs a value"; MATRIX="$2"; shift ;;
            --label) [ $# -ge 2 ] || die "--label needs a value"; LABEL="$2"; shift ;;
            --rows) [ $# -ge 2 ] || die "--rows needs a value"; ROWS_FILTER="$2"; shift ;;
            --reuse-run) REUSE=1 ;;
            --component)
                [ $# -ge 2 ] || die "--component needs a path"
                case "$2" in
                    "$ROOT/components/"*.component) ;;
                    *) die "--component takes an archived build, a .component in $ROOT/components: '$2'" ;;
                esac
                case "$2" in */../*|*/./*) die "--component: no '.' or '..' in the path: '$2'" ;; esac
                COMPONENT_ARGS=(--component "$2")
                COMPONENT_NAME="$(basename "$2")"
                shift
                ;;
            --no-volume) NO_VOLUME=1 ;;
            --no-art-store) NO_ART_STORE=1 ;;
            --art-fault) [ $# -ge 2 ] || die "--art-fault needs a value"; ART_FAULT="$2"; shift ;;
            --art-slots) [ $# -ge 2 ] || die "--art-slots needs <loads>,<background>"; ART_SLOTS="$2"; shift ;;
            --flick) FLICK=1 ;;
            --return) RETURN_TRIAL=1 ;;
            --edits) EDITS_TRIAL=1 ;;
            --sample-load-view) SAMPLE_LOAD_VIEW=1 ;;
            --style) [ $# -ge 2 ] || die "--style needs list, rows or grid"; STYLE="$2"; shift ;;
            --rows-columns) ROWS_COLUMNS=1 ;;
            --dry-run) DRY_RUN=1 ;;
            --no-daily-ok) DAILY_OK=(--no-daily-ok) ;;
            --help|-h|help) usage 0 ;;
            *) die "unknown option: $1" ;;
        esac
        shift
    done

    local own_modes=$((SHADOW + INFLIGHT + ESTIMATED + KNOB + LISTOPS + BUILDER + BUILDER_SWITCH + BUILDER_INFLIGHT + PANELS + STYLES))
    [ "$SORT_QUIT" = 0 ] || [ "$SORT" = 1 ] || die "--quit goes with --sort"
    # Before the modes: one that takes no --style refuses it with this.
    [ "$ROWS_COLUMNS" = 0 ] || [ "$STYLE" = rows ] || die "--rows-columns goes with --style rows"
    [ -z "$SEARCH_HOST_ENGINE" ] || [ "$SEARCH_HOST" = 1 ] || die "--engine goes with --search-host"
    [ "$SEARCH_HOST_SPLIT" = 0 ] || [ "$SEARCH_HOST" = 1 ] || die "--split-local goes with --search-host"
    case "$SEARCH_HOST_ENGINE" in
        ""|own|core) ;;
        *) die "--engine takes own or core: '$SEARCH_HOST_ENGINE'" ;;
    esac
    [ -z "$OWN_WINDOW" ] || [ "$SORT" = 1 ] || die "--own-window goes with --sort"
    case "$OWN_WINDOW" in
        "") ;;
        on) OWN_WINDOW_PLAN=true ;;
        off) OWN_WINDOW_PLAN=false ;;
        *) die "--own-window takes on or off: '$OWN_WINDOW'" ;;
    esac
    # --notes is a mode of its own: a label and nothing else. First, so no other mode takes a call that has it.
    if [ "$NOTES" = 1 ]; then
        [ "$own_modes" = 0 ] && [ "$FIXTURES" = 0 ] && [ "$BOUND_EDITS" = 0 ] && [ "$EDITS_TRIAL" = 0 ] && [ "$ROUTER" = 0 ] &&
            [ "$ROLES" = 0 ] && [ "$BROWSER" = 0 ] && [ "$PREFS" = 0 ] && [ "$GROUP_PATTERN" = 0 ] && [ "$SORT" = 0 ] &&
            [ "$SORT_QUIT" = 0 ] && [ "$STATUS" = 0 ] && [ "$STATUS_NO_PROVIDER" = 0 ] && [ "$DECORATED" = 0 ] && [ "$FIELDS" = 0 ] &&
            [ "$SEARCH" = 0 ] && [ "$SEARCH_HOST" = 0 ] && [ "$SEARCH_FLOW" = 0 ] && [ "$KINDS" = 0 ] && [ "$FILEINFO" = 0 ] && [ "$SEARCH_STREAM" = 0 ] && [ "$TAG_EDIT" = 0 ] && [ "$TAG_LINKS" = 0 ] &&
            [ -z "$WELCOME$WELCOME_FAULT$BROWSING_HIDDEN$OWN_WINDOW$SHELL_TRIAL$STATUS_FAULT" ] &&
            [ -z "$MATRIX$ROWS_FILTER$ART_FAULT$ART_SLOTS$STYLE$PANELS_LAYOUT$PANELS_HOLD" ] &&
            [ "$REUSE" = 0 ] && [ "$NO_VOLUME" = 0 ] && [ "$NO_ART_STORE" = 0 ] && [ "$FLICK" = 0 ] && [ "$RETURN_TRIAL" = 0 ] &&
            [ "$SAMPLE_LOAD_VIEW" = 0 ] && [ "${#PANELS_ADD[@]}" = 0 ] && [ "$PANELS_MENU_PREVIEW" = 0 ] && [ "$PANELS_ROLE_STEPS" = 0 ] && [ "$FIRST_VISIT" = 0 ] ||
            die "--notes takes a label, --component, --dry-run and --no-daily-ok, and nothing else"
        case "$LABEL" in
            ""|*[!A-Za-z0-9_-]*) die "--label is required: letters, digits, '_' and '-'" ;;
        esac
        if [ "${#COMPONENT_ARGS[@]}" -gt 0 ]; then
            [ "$DRY_RUN" = 1 ] || [ -d "${COMPONENT_ARGS[1]}" ] || die "no archived build at ${COMPONENT_ARGS[1]}; run ./Scripts/build_probe.sh --archive on that commit"
        fi
        MATRIX=notes
        run_notes
        return
    fi
    # --tag-links (S48) is a mode of its own: a label and nothing else. As --notes before the others.
    if [ "$TAG_LINKS" = 1 ]; then
        [ "$own_modes" = 0 ] && [ "$FIXTURES" = 0 ] && [ "$BOUND_EDITS" = 0 ] && [ "$EDITS_TRIAL" = 0 ] && [ "$ROUTER" = 0 ] &&
            [ "$ROLES" = 0 ] && [ "$BROWSER" = 0 ] && [ "$PREFS" = 0 ] && [ "$GROUP_PATTERN" = 0 ] && [ "$SORT" = 0 ] &&
            [ "$SORT_QUIT" = 0 ] && [ "$STATUS" = 0 ] && [ "$STATUS_NO_PROVIDER" = 0 ] && [ "$DECORATED" = 0 ] && [ "$FIELDS" = 0 ] &&
            [ "$SEARCH" = 0 ] && [ "$SEARCH_HOST" = 0 ] && [ "$SEARCH_FLOW" = 0 ] && [ "$KINDS" = 0 ] && [ "$FILEINFO" = 0 ] && [ "$SEARCH_STREAM" = 0 ] && [ "$TAG_EDIT" = 0 ] &&
            [ -z "$WELCOME$WELCOME_FAULT$BROWSING_HIDDEN$OWN_WINDOW$SHELL_TRIAL$STATUS_FAULT" ] &&
            [ -z "$MATRIX$ROWS_FILTER$ART_FAULT$ART_SLOTS$STYLE$PANELS_LAYOUT$PANELS_HOLD" ] &&
            [ "$REUSE" = 0 ] && [ "$NO_VOLUME" = 0 ] && [ "$NO_ART_STORE" = 0 ] && [ "$FLICK" = 0 ] && [ "$RETURN_TRIAL" = 0 ] &&
            [ "$SAMPLE_LOAD_VIEW" = 0 ] && [ "${#PANELS_ADD[@]}" = 0 ] && [ "$PANELS_MENU_PREVIEW" = 0 ] && [ "$PANELS_ROLE_STEPS" = 0 ] && [ "$FIRST_VISIT" = 0 ] ||
            die "--tag-links takes a label, --component, --dry-run and --no-daily-ok, and nothing else"
        case "$LABEL" in
            ""|*[!A-Za-z0-9_-]*) die "--label is required: letters, digits, '_' and '-'" ;;
        esac
        if [ "${#COMPONENT_ARGS[@]}" -gt 0 ]; then
            [ "$DRY_RUN" = 1 ] || [ -d "${COMPONENT_ARGS[1]}" ] || die "no archived build at ${COMPONENT_ARGS[1]}; run ./Scripts/build_probe.sh --archive on that commit"
        fi
        MATRIX=tag_links
        NO_VOLUME=1
        run_tag_links
        return
    fi
    # --tag-edit (S47) is a mode of its own: a label and nothing else, and as --tag-links before the others.
    if [ "$TAG_EDIT" = 1 ]; then
        [ "$own_modes" = 0 ] && [ "$FIXTURES" = 0 ] && [ "$BOUND_EDITS" = 0 ] && [ "$EDITS_TRIAL" = 0 ] && [ "$ROUTER" = 0 ] &&
            [ "$ROLES" = 0 ] && [ "$BROWSER" = 0 ] && [ "$PREFS" = 0 ] && [ "$GROUP_PATTERN" = 0 ] && [ "$SORT" = 0 ] &&
            [ "$SORT_QUIT" = 0 ] && [ "$STATUS" = 0 ] && [ "$STATUS_NO_PROVIDER" = 0 ] && [ "$DECORATED" = 0 ] && [ "$FIELDS" = 0 ] &&
            [ "$SEARCH" = 0 ] && [ "$SEARCH_HOST" = 0 ] && [ "$SEARCH_FLOW" = 0 ] && [ "$KINDS" = 0 ] && [ "$FILEINFO" = 0 ] && [ "$SEARCH_STREAM" = 0 ] &&
            [ -z "$WELCOME$WELCOME_FAULT$BROWSING_HIDDEN$OWN_WINDOW$SHELL_TRIAL$STATUS_FAULT" ] &&
            [ -z "$MATRIX$ROWS_FILTER$ART_FAULT$ART_SLOTS$STYLE$PANELS_LAYOUT$PANELS_HOLD" ] &&
            [ "$REUSE" = 0 ] && [ "$NO_VOLUME" = 0 ] && [ "$NO_ART_STORE" = 0 ] && [ "$FLICK" = 0 ] && [ "$RETURN_TRIAL" = 0 ] &&
            [ "$SAMPLE_LOAD_VIEW" = 0 ] && [ "${#PANELS_ADD[@]}" = 0 ] && [ "$PANELS_MENU_PREVIEW" = 0 ] && [ "$PANELS_ROLE_STEPS" = 0 ] && [ "$FIRST_VISIT" = 0 ] ||
            die "--tag-edit takes a label, --component, --dry-run and --no-daily-ok, and nothing else"
        case "$LABEL" in
            ""|*[!A-Za-z0-9_-]*) die "--label is required: letters, digits, '_' and '-'" ;;
        esac
        if [ "${#COMPONENT_ARGS[@]}" -gt 0 ]; then
            [ "$DRY_RUN" = 1 ] || [ -d "${COMPONENT_ARGS[1]}" ] || die "no archived build at ${COMPONENT_ARGS[1]}; run ./Scripts/build_probe.sh --archive on that commit"
        fi
        MATRIX=tag_edit
        NO_VOLUME=1
        run_tag_edit
        return
    fi
    # --search-stream (U3-2) is a mode of its own: a label and nothing else.
    if [ "$SEARCH_STREAM" = 1 ]; then
        [ "$own_modes" = 0 ] && [ "$FIXTURES" = 0 ] && [ "$BOUND_EDITS" = 0 ] && [ "$EDITS_TRIAL" = 0 ] && [ "$ROUTER" = 0 ] &&
            [ "$ROLES" = 0 ] && [ "$BROWSER" = 0 ] && [ "$PREFS" = 0 ] && [ "$GROUP_PATTERN" = 0 ] && [ "$SORT" = 0 ] &&
            [ "$SORT_QUIT" = 0 ] && [ "$STATUS" = 0 ] && [ "$STATUS_NO_PROVIDER" = 0 ] && [ "$DECORATED" = 0 ] && [ "$FIELDS" = 0 ] &&
            [ "$SEARCH" = 0 ] && [ "$SEARCH_HOST" = 0 ] && [ "$SEARCH_FLOW" = 0 ] && [ "$KINDS" = 0 ] && [ "$FILEINFO" = 0 ] &&
            [ -z "$WELCOME$WELCOME_FAULT$BROWSING_HIDDEN$OWN_WINDOW$SHELL_TRIAL$STATUS_FAULT" ] &&
            [ -z "$MATRIX$ROWS_FILTER$ART_FAULT$ART_SLOTS$STYLE$PANELS_LAYOUT$PANELS_HOLD" ] &&
            [ "$REUSE" = 0 ] && [ "$NO_VOLUME" = 0 ] && [ "$NO_ART_STORE" = 0 ] && [ "$FLICK" = 0 ] && [ "$RETURN_TRIAL" = 0 ] &&
            [ "$SAMPLE_LOAD_VIEW" = 0 ] && [ "${#PANELS_ADD[@]}" = 0 ] && [ "$PANELS_MENU_PREVIEW" = 0 ] && [ "$PANELS_ROLE_STEPS" = 0 ] && [ "$FIRST_VISIT" = 0 ] ||
            die "--search-stream takes a label, --component, --dry-run and --no-daily-ok, and nothing else"
        case "$LABEL" in
            ""|*[!A-Za-z0-9_-]*) die "--label is required: letters, digits, '_' and '-'" ;;
        esac
        if [ "${#COMPONENT_ARGS[@]}" -gt 0 ]; then
            [ "$DRY_RUN" = 1 ] || [ -d "${COMPONENT_ARGS[1]}" ] || die "no archived build at ${COMPONENT_ARGS[1]}; run ./Scripts/build_probe.sh --archive on that commit"
        fi
        MATRIX=search_stream
        run_search_stream
        return
    fi
    # --fileinfo (B1) is a mode of its own: a label and nothing else.
    if [ "$FILEINFO" = 1 ]; then
        [ "$own_modes" = 0 ] && [ "$FIXTURES" = 0 ] && [ "$BOUND_EDITS" = 0 ] && [ "$EDITS_TRIAL" = 0 ] && [ "$ROUTER" = 0 ] &&
            [ "$ROLES" = 0 ] && [ "$BROWSER" = 0 ] && [ "$PREFS" = 0 ] && [ "$GROUP_PATTERN" = 0 ] && [ "$SORT" = 0 ] &&
            [ "$SORT_QUIT" = 0 ] && [ "$STATUS" = 0 ] && [ "$STATUS_NO_PROVIDER" = 0 ] && [ "$DECORATED" = 0 ] && [ "$FIELDS" = 0 ] &&
            [ "$SEARCH" = 0 ] && [ "$SEARCH_HOST" = 0 ] && [ "$SEARCH_FLOW" = 0 ] && [ "$KINDS" = 0 ] &&
            [ -z "$WELCOME$WELCOME_FAULT$BROWSING_HIDDEN$OWN_WINDOW$SHELL_TRIAL$STATUS_FAULT" ] &&
            [ -z "$MATRIX$ROWS_FILTER$ART_FAULT$ART_SLOTS$STYLE$PANELS_LAYOUT$PANELS_HOLD" ] &&
            [ "$REUSE" = 0 ] && [ "$NO_VOLUME" = 0 ] && [ "$NO_ART_STORE" = 0 ] && [ "$FLICK" = 0 ] && [ "$RETURN_TRIAL" = 0 ] &&
            [ "$SAMPLE_LOAD_VIEW" = 0 ] && [ "${#PANELS_ADD[@]}" = 0 ] && [ "$PANELS_MENU_PREVIEW" = 0 ] && [ "$PANELS_ROLE_STEPS" = 0 ] && [ "$FIRST_VISIT" = 0 ] ||
            die "--fileinfo takes a label, --component, --dry-run and --no-daily-ok, and nothing else"
        case "$LABEL" in
            ""|*[!A-Za-z0-9_-]*) die "--label is required: letters, digits, '_' and '-'" ;;
        esac
        if [ "${#COMPONENT_ARGS[@]}" -gt 0 ]; then
            [ "$DRY_RUN" = 1 ] || [ -d "${COMPONENT_ARGS[1]}" ] || die "no archived build at ${COMPONENT_ARGS[1]}; run ./Scripts/build_probe.sh --archive on that commit"
        fi
        MATRIX=fileinfo
        run_fileinfo
        return
    fi
    # --kinds (A2a) is a mode of its own: a label and nothing else.
    if [ "$KINDS" = 1 ]; then
        [ "$own_modes" = 0 ] && [ "$FIXTURES" = 0 ] && [ "$BOUND_EDITS" = 0 ] && [ "$EDITS_TRIAL" = 0 ] && [ "$ROUTER" = 0 ] &&
            [ "$ROLES" = 0 ] && [ "$BROWSER" = 0 ] && [ "$PREFS" = 0 ] && [ "$GROUP_PATTERN" = 0 ] && [ "$SORT" = 0 ] &&
            [ "$SORT_QUIT" = 0 ] && [ "$STATUS" = 0 ] && [ "$STATUS_NO_PROVIDER" = 0 ] && [ "$DECORATED" = 0 ] && [ "$FIELDS" = 0 ] &&
            [ "$SEARCH" = 0 ] && [ "$SEARCH_HOST" = 0 ] && [ "$SEARCH_FLOW" = 0 ] &&
            [ -z "$WELCOME$WELCOME_FAULT$BROWSING_HIDDEN$OWN_WINDOW$SHELL_TRIAL$STATUS_FAULT" ] &&
            [ -z "$MATRIX$ROWS_FILTER$ART_FAULT$ART_SLOTS$STYLE$PANELS_LAYOUT$PANELS_HOLD" ] &&
            [ "$REUSE" = 0 ] && [ "$NO_VOLUME" = 0 ] && [ "$NO_ART_STORE" = 0 ] && [ "$FLICK" = 0 ] && [ "$RETURN_TRIAL" = 0 ] &&
            [ "$SAMPLE_LOAD_VIEW" = 0 ] && [ "${#PANELS_ADD[@]}" = 0 ] && [ "$PANELS_MENU_PREVIEW" = 0 ] && [ "$PANELS_ROLE_STEPS" = 0 ] && [ "$FIRST_VISIT" = 0 ] ||
            die "--kinds takes a label, --component, --dry-run and --no-daily-ok, and nothing else"
        case "$LABEL" in
            ""|*[!A-Za-z0-9_-]*) die "--label is required: letters, digits, '_' and '-'" ;;
        esac
        if [ "${#COMPONENT_ARGS[@]}" -gt 0 ]; then
            [ "$DRY_RUN" = 1 ] || [ -d "${COMPONENT_ARGS[1]}" ] || die "no archived build at ${COMPONENT_ARGS[1]}; run ./Scripts/build_probe.sh --archive on that commit"
        fi
        MATRIX=kinds
        run_kinds
        return
    fi
    # --search-flow (U2-1) is a mode of its own: a label and nothing else.
    if [ "$SEARCH_FLOW" = 1 ]; then
        [ "$own_modes" = 0 ] && [ "$FIXTURES" = 0 ] && [ "$BOUND_EDITS" = 0 ] && [ "$EDITS_TRIAL" = 0 ] && [ "$ROUTER" = 0 ] &&
            [ "$ROLES" = 0 ] && [ "$BROWSER" = 0 ] && [ "$PREFS" = 0 ] && [ "$GROUP_PATTERN" = 0 ] && [ "$SORT" = 0 ] &&
            [ "$SORT_QUIT" = 0 ] && [ "$STATUS" = 0 ] && [ "$STATUS_NO_PROVIDER" = 0 ] && [ "$DECORATED" = 0 ] && [ "$FIELDS" = 0 ] &&
            [ "$SEARCH" = 0 ] && [ "$SEARCH_HOST" = 0 ] && [ -z "$WELCOME$WELCOME_FAULT$BROWSING_HIDDEN$OWN_WINDOW$SHELL_TRIAL$STATUS_FAULT" ] &&
            [ -z "$MATRIX$ART_FAULT$ART_SLOTS$STYLE$PANELS_LAYOUT$PANELS_HOLD" ] &&
            [ "$REUSE" = 0 ] && [ "$NO_VOLUME" = 0 ] && [ "$NO_ART_STORE" = 0 ] && [ "$FLICK" = 0 ] && [ "$RETURN_TRIAL" = 0 ] &&
            [ "$SAMPLE_LOAD_VIEW" = 0 ] && [ "${#PANELS_ADD[@]}" = 0 ] && [ "$PANELS_MENU_PREVIEW" = 0 ] && [ "$PANELS_ROLE_STEPS" = 0 ] && [ "$FIRST_VISIT" = 0 ] ||
            die "--search-flow takes a label, --rows, --component, --dry-run and --no-daily-ok, and nothing else"
        local flow_row
        for flow_row in $(tr ',' ' ' <<< "$ROWS_FILTER"); do
            case " $SEARCH_FLOW_ROWS " in
                *" $flow_row "*) ;;
                *) die "no launch '$flow_row' in the search flow; it has $SEARCH_FLOW_ROWS" ;;
            esac
        done
        case "$LABEL" in
            ""|*[!A-Za-z0-9_-]*) die "--label is required: letters, digits, '_' and '-'" ;;
        esac
        if [ "${#COMPONENT_ARGS[@]}" -gt 0 ]; then
            [ "$DRY_RUN" = 1 ] || [ -d "${COMPONENT_ARGS[1]}" ] || die "no archived build at ${COMPONENT_ARGS[1]}; run ./Scripts/build_probe.sh --archive on that commit"
        fi
        MATRIX=search_flow
        run_search_flow
        return
    fi
    # --search-host (U1-4) is a mode of its own: a label and nothing else.
    if [ "$SEARCH_HOST" = 1 ]; then
        [ "$own_modes" = 0 ] && [ "$FIXTURES" = 0 ] && [ "$BOUND_EDITS" = 0 ] && [ "$EDITS_TRIAL" = 0 ] && [ "$ROUTER" = 0 ] &&
            [ "$ROLES" = 0 ] && [ "$BROWSER" = 0 ] && [ "$PREFS" = 0 ] && [ "$GROUP_PATTERN" = 0 ] && [ "$SORT" = 0 ] &&
            [ "$SORT_QUIT" = 0 ] && [ "$STATUS" = 0 ] && [ "$STATUS_NO_PROVIDER" = 0 ] && [ "$DECORATED" = 0 ] && [ "$FIELDS" = 0 ] &&
            [ "$SEARCH" = 0 ] && [ -z "$WELCOME$WELCOME_FAULT$BROWSING_HIDDEN$OWN_WINDOW$SHELL_TRIAL$STATUS_FAULT" ] &&
            [ -z "$MATRIX$ROWS_FILTER$ART_FAULT$ART_SLOTS$STYLE$PANELS_LAYOUT$PANELS_HOLD" ] &&
            [ "$REUSE" = 0 ] && [ "$NO_VOLUME" = 0 ] && [ "$NO_ART_STORE" = 0 ] && [ "$FLICK" = 0 ] && [ "$RETURN_TRIAL" = 0 ] &&
            [ "$SAMPLE_LOAD_VIEW" = 0 ] && [ "${#PANELS_ADD[@]}" = 0 ] && [ "$PANELS_MENU_PREVIEW" = 0 ] && [ "$PANELS_ROLE_STEPS" = 0 ] && [ "$FIRST_VISIT" = 0 ] ||
            die "--search-host takes a label, --engine, --split-local, --component, --dry-run and --no-daily-ok, and nothing else"
        case "$LABEL" in
            ""|*[!A-Za-z0-9_-]*) die "--label is required: letters, digits, '_' and '-'" ;;
        esac
        if [ "${#COMPONENT_ARGS[@]}" -gt 0 ]; then
            [ "$DRY_RUN" = 1 ] || [ -d "${COMPONENT_ARGS[1]}" ] || die "no archived build at ${COMPONENT_ARGS[1]}; run ./Scripts/build_probe.sh --archive on that commit"
        fi
        MATRIX=search_host
        run_search_host
        return
    fi
    # --search (U1-0) is a mode of its own: a label and nothing else.
    if [ "$SEARCH" = 1 ]; then
        [ "$own_modes" = 0 ] && [ "$FIXTURES" = 0 ] && [ "$BOUND_EDITS" = 0 ] && [ "$EDITS_TRIAL" = 0 ] && [ "$ROUTER" = 0 ] &&
            [ "$ROLES" = 0 ] && [ "$BROWSER" = 0 ] && [ "$PREFS" = 0 ] && [ "$GROUP_PATTERN" = 0 ] && [ "$SORT" = 0 ] &&
            [ "$SORT_QUIT" = 0 ] && [ "$STATUS" = 0 ] && [ "$STATUS_NO_PROVIDER" = 0 ] && [ "$DECORATED" = 0 ] && [ "$FIELDS" = 0 ] &&
            [ -z "$WELCOME$WELCOME_FAULT$BROWSING_HIDDEN$OWN_WINDOW$SHELL_TRIAL$STATUS_FAULT" ] &&
            [ -z "$MATRIX$ROWS_FILTER$ART_FAULT$ART_SLOTS$STYLE$PANELS_LAYOUT$PANELS_HOLD" ] &&
            [ "$REUSE" = 0 ] && [ "$NO_VOLUME" = 0 ] && [ "$NO_ART_STORE" = 0 ] && [ "$FLICK" = 0 ] && [ "$RETURN_TRIAL" = 0 ] &&
            [ "$SAMPLE_LOAD_VIEW" = 0 ] && [ "${#PANELS_ADD[@]}" = 0 ] && [ "$PANELS_MENU_PREVIEW" = 0 ] && [ "$PANELS_ROLE_STEPS" = 0 ] && [ "$FIRST_VISIT" = 0 ] ||
            die "--search takes a label, --component, --dry-run and --no-daily-ok, and nothing else"
        case "$LABEL" in
            ""|*[!A-Za-z0-9_-]*) die "--label is required: letters, digits, '_' and '-'" ;;
        esac
        if [ "${#COMPONENT_ARGS[@]}" -gt 0 ]; then
            [ "$DRY_RUN" = 1 ] || [ -d "${COMPONENT_ARGS[1]}" ] || die "no archived build at ${COMPONENT_ARGS[1]}; run ./Scripts/build_probe.sh --archive on that commit"
        fi
        MATRIX=search
        run_search
        return
    fi
    # --fields (P9S-F) is a mode of its own: a label and nothing else.
    if [ "$FIELDS" = 1 ]; then
        [ "$own_modes" = 0 ] && [ "$FIXTURES" = 0 ] && [ "$BOUND_EDITS" = 0 ] && [ "$EDITS_TRIAL" = 0 ] && [ "$ROUTER" = 0 ] &&
            [ "$ROLES" = 0 ] && [ "$BROWSER" = 0 ] && [ "$PREFS" = 0 ] && [ "$GROUP_PATTERN" = 0 ] && [ "$SORT" = 0 ] &&
            [ "$SORT_QUIT" = 0 ] && [ "$STATUS" = 0 ] && [ "$STATUS_NO_PROVIDER" = 0 ] && [ "$DECORATED" = 0 ] &&
            [ -z "$WELCOME$WELCOME_FAULT$BROWSING_HIDDEN$OWN_WINDOW$SHELL_TRIAL$STATUS_FAULT" ] &&
            [ -z "$MATRIX$ROWS_FILTER$ART_FAULT$ART_SLOTS$STYLE$PANELS_LAYOUT$PANELS_HOLD" ] &&
            [ "$REUSE" = 0 ] && [ "$NO_VOLUME" = 0 ] && [ "$NO_ART_STORE" = 0 ] && [ "$FLICK" = 0 ] && [ "$RETURN_TRIAL" = 0 ] &&
            [ "$SAMPLE_LOAD_VIEW" = 0 ] && [ "${#PANELS_ADD[@]}" = 0 ] && [ "$PANELS_MENU_PREVIEW" = 0 ] && [ "$PANELS_ROLE_STEPS" = 0 ] && [ "$FIRST_VISIT" = 0 ] ||
            die "--fields takes a label, --component, --dry-run and --no-daily-ok, and nothing else"
        case "$LABEL" in
            ""|*[!A-Za-z0-9_-]*) die "--label is required: letters, digits, '_' and '-'" ;;
        esac
        if [ "${#COMPONENT_ARGS[@]}" -gt 0 ]; then
            [ "$DRY_RUN" = 1 ] || [ -d "${COMPONENT_ARGS[1]}" ] || die "no archived build at ${COMPONENT_ARGS[1]}; run ./Scripts/build_probe.sh --archive on that commit"
        fi
        MATRIX=fields
        run_fields
        return
    fi
    # --decorated (p9s-design S7, C9) is a mode of its own: a label and nothing else.
    if [ "$DECORATED" = 1 ]; then
        [ "$own_modes" = 0 ] && [ "$FIXTURES" = 0 ] && [ "$BOUND_EDITS" = 0 ] && [ "$EDITS_TRIAL" = 0 ] && [ "$ROUTER" = 0 ] &&
            [ "$ROLES" = 0 ] && [ "$BROWSER" = 0 ] && [ "$PREFS" = 0 ] && [ "$GROUP_PATTERN" = 0 ] && [ "$SORT" = 0 ] &&
            [ "$SORT_QUIT" = 0 ] && [ "$STATUS" = 0 ] && [ "$STATUS_NO_PROVIDER" = 0 ] &&
            [ -z "$WELCOME$WELCOME_FAULT$BROWSING_HIDDEN$OWN_WINDOW$SHELL_TRIAL$STATUS_FAULT" ] &&
            [ -z "$MATRIX$ROWS_FILTER$ART_FAULT$ART_SLOTS$STYLE$PANELS_LAYOUT$PANELS_HOLD" ] &&
            [ "$REUSE" = 0 ] && [ "$NO_VOLUME" = 0 ] && [ "$NO_ART_STORE" = 0 ] && [ "$FLICK" = 0 ] && [ "$RETURN_TRIAL" = 0 ] &&
            [ "$SAMPLE_LOAD_VIEW" = 0 ] && [ "${#PANELS_ADD[@]}" = 0 ] && [ "$PANELS_MENU_PREVIEW" = 0 ] && [ "$PANELS_ROLE_STEPS" = 0 ] && [ "$FIRST_VISIT" = 0 ] ||
            die "--decorated takes a label, --component, --dry-run and --no-daily-ok, and nothing else"
        case "$LABEL" in
            ""|*[!A-Za-z0-9_-]*) die "--label is required: letters, digits, '_' and '-'" ;;
        esac
        if [ "${#COMPONENT_ARGS[@]}" -gt 0 ]; then
            [ "$DRY_RUN" = 1 ] || [ -d "${COMPONENT_ARGS[1]}" ] || die "no archived build at ${COMPONENT_ARGS[1]}; run ./Scripts/build_probe.sh --archive on that commit"
        fi
        MATRIX=decorated
        run_decorated
        return
    fi
    # --status (p9s-design S6) is a mode of its own: a label, and --layout, --status-fault or --no-provider for its runs.
    [ "$STATUS" = 1 ] || [ -z "$STATUS_FAULT" ] || die "--status-fault goes with --status"
    [ "$STATUS" = 1 ] || [ "$STATUS_NO_PROVIDER" = 0 ] || die "--no-provider goes with --status"
    if [ "$STATUS" = 1 ]; then
        [ "$own_modes" = 0 ] && [ "$FIXTURES" = 0 ] && [ "$BOUND_EDITS" = 0 ] && [ "$EDITS_TRIAL" = 0 ] && [ "$ROUTER" = 0 ] &&
            [ "$ROLES" = 0 ] && [ "$BROWSER" = 0 ] && [ "$PREFS" = 0 ] && [ "$GROUP_PATTERN" = 0 ] && [ "$SORT" = 0 ] &&
            [ "$SORT_QUIT" = 0 ] && [ -z "$WELCOME$WELCOME_FAULT$BROWSING_HIDDEN$OWN_WINDOW$SHELL_TRIAL" ] &&
            [ -z "$MATRIX$ROWS_FILTER$ART_FAULT$ART_SLOTS$STYLE$PANELS_HOLD" ] &&
            [ "$REUSE" = 0 ] && [ "$NO_VOLUME" = 0 ] && [ "$NO_ART_STORE" = 0 ] && [ "$FLICK" = 0 ] && [ "$RETURN_TRIAL" = 0 ] &&
            [ "$SAMPLE_LOAD_VIEW" = 0 ] && [ "${#PANELS_ADD[@]}" = 0 ] && [ "$PANELS_MENU_PREVIEW" = 0 ] && [ "$PANELS_ROLE_STEPS" = 0 ] && [ "$FIRST_VISIT" = 0 ] ||
            die "--status takes a label, --layout, --status-fault, --no-provider, --component, --dry-run and --no-daily-ok, and nothing else"
        case "$STATUS_FAULT" in
            ""|nocoalesce|noguard) ;;
            *) die "--status-fault takes nocoalesce or noguard: '$STATUS_FAULT'" ;;
        esac
        if [ -n "$PANELS_LAYOUT" ]; then
            case "$(basename "$PANELS_LAYOUT")" in
                status-panels.txt) STATUS_RULE=panels ;;
                bound-mixed.txt) STATUS_RULE=mixed ;;
                *) die "--status takes --layout Scripts/layouts/status-panels.txt or bound-mixed.txt: '$PANELS_LAYOUT'" ;;
            esac
            [ -f "$PANELS_LAYOUT" ] || die "no such layout: $PANELS_LAYOUT"
        fi
        [ "$STATUS_FAULT" != nocoalesce ] || [ -z "$STATUS_RULE" ] || die "--status-fault nocoalesce needs the storm, which runs without --layout"
        [ "$STATUS_NO_PROVIDER" = 0 ] || [ -z "$STATUS_FAULT$STATUS_RULE" ] || die "--no-provider takes no --layout and no --status-fault"
        case "$LABEL" in
            ""|*[!A-Za-z0-9_-]*) die "--label is required: letters, digits, '_' and '-'" ;;
        esac
        if [ "${#COMPONENT_ARGS[@]}" -gt 0 ]; then
            [ "$DRY_RUN" = 1 ] || [ -d "${COMPONENT_ARGS[1]}" ] || die "no archived build at ${COMPONENT_ARGS[1]}; run ./Scripts/build_probe.sh --archive on that commit"
        fi
        MATRIX=status
        run_status
        return
    fi
    # --shell-trial (P9-9) is a mode of its own: a run and a label.
    if [ -n "$SHELL_TRIAL" ]; then
        [ "$own_modes" = 0 ] && [ "$FIXTURES" = 0 ] && [ "$BOUND_EDITS" = 0 ] && [ "$EDITS_TRIAL" = 0 ] && [ "$ROUTER" = 0 ] &&
            [ "$ROLES" = 0 ] && [ "$BROWSER" = 0 ] && [ "$PREFS" = 0 ] && [ "$GROUP_PATTERN" = 0 ] && [ "$SORT" = 0 ] &&
            [ "$SORT_QUIT" = 0 ] && [ -z "$WELCOME$WELCOME_FAULT$BROWSING_HIDDEN$OWN_WINDOW" ] &&
            [ -z "$MATRIX$ROWS_FILTER$ART_FAULT$ART_SLOTS$STYLE$PANELS_LAYOUT$PANELS_HOLD" ] &&
            [ "$REUSE" = 0 ] && [ "$NO_VOLUME" = 0 ] && [ "$NO_ART_STORE" = 0 ] && [ "$FLICK" = 0 ] && [ "$RETURN_TRIAL" = 0 ] &&
            [ "$SAMPLE_LOAD_VIEW" = 0 ] && [ "${#PANELS_ADD[@]}" = 0 ] && [ "$PANELS_MENU_PREVIEW" = 0 ] && [ "$PANELS_ROLE_STEPS" = 0 ] && [ "$FIRST_VISIT" = 0 ] ||
            die "--shell-trial takes a run, a label, --component, --dry-run and --no-daily-ok, and nothing else"
        case " $SHELL_TRIAL_RUNS " in
            *" $SHELL_TRIAL "*) ;;
            *) die "--shell-trial takes one of: $SHELL_TRIAL_RUNS. '$SHELL_TRIAL' isn't one" ;;
        esac
        case "$LABEL" in
            ""|*[!A-Za-z0-9_-]*) die "--label is required: letters, digits, '_' and '-'" ;;
        esac
        if [ "${#COMPONENT_ARGS[@]}" -gt 0 ]; then
            [ "$DRY_RUN" = 1 ] || [ -d "${COMPONENT_ARGS[1]}" ] || die "no archived build at ${COMPONENT_ARGS[1]}; run ./Scripts/build_probe.sh --archive on that commit"
        fi
        MATRIX=shell_trial
        run_shell_trial
        return
    fi
    # --sort (P9-7) is a mode of its own: a label, and --bound or --quit for those variants.
    if [ "$SORT" = 1 ]; then
        [ "$own_modes" = 0 ] && [ "$FIXTURES" = 0 ] && [ "$EDITS_TRIAL" = 0 ] && [ "$ROUTER" = 0 ] && [ "$ROLES" = 0 ] &&
            [ "$BROWSER" = 0 ] && [ "$PREFS" = 0 ] && [ "$GROUP_PATTERN" = 0 ] && [ -z "$WELCOME$WELCOME_FAULT$BROWSING_HIDDEN" ] &&
            [ -z "$MATRIX$ROWS_FILTER$ART_FAULT$ART_SLOTS$STYLE$PANELS_LAYOUT$PANELS_HOLD" ] &&
            [ "$REUSE" = 0 ] && [ "$NO_VOLUME" = 0 ] && [ "$NO_ART_STORE" = 0 ] && [ "$FLICK" = 0 ] && [ "$RETURN_TRIAL" = 0 ] &&
            [ "$SAMPLE_LOAD_VIEW" = 0 ] && [ "${#PANELS_ADD[@]}" = 0 ] && [ "$PANELS_MENU_PREVIEW" = 0 ] && [ "$PANELS_ROLE_STEPS" = 0 ] && [ "$FIRST_VISIT" = 0 ] ||
            die "--sort takes a label, --bound or --quit, --own-window, --component, --dry-run and --no-daily-ok, and nothing else"
        [ "$BOUND_EDITS" = 0 ] || [ "$SORT_QUIT" = 0 ] || die "--sort takes --bound or --quit, not both"
        [ "$BOUND_EDITS" = 0 ] || SORT_VARIANT=bound
        [ "$SORT_QUIT" = 0 ] || SORT_VARIANT=quit
        case "$LABEL" in
            ""|*[!A-Za-z0-9_-]*) die "--label is required: letters, digits, '_' and '-'" ;;
        esac
        if [ "${#COMPONENT_ARGS[@]}" -gt 0 ]; then
            [ "$DRY_RUN" = 1 ] || [ -d "${COMPONENT_ARGS[1]}" ] || die "no archived build at ${COMPONENT_ARGS[1]}; run ./Scripts/build_probe.sh --archive on that commit"
        fi
        MATRIX=sort
        run_sort
        return
    fi
    # --group-pattern (P9-5) is a mode of its own: a label and nothing else.
    if [ "$GROUP_PATTERN" = 1 ]; then
        [ "$own_modes" = 0 ] && [ "$FIXTURES" = 0 ] && [ "$BOUND_EDITS" = 0 ] && [ "$EDITS_TRIAL" = 0 ] && [ "$ROUTER" = 0 ] &&
            [ "$ROLES" = 0 ] && [ "$BROWSER" = 0 ] && [ "$PREFS" = 0 ] && [ -z "$WELCOME$WELCOME_FAULT$BROWSING_HIDDEN" ] &&
            [ -z "$MATRIX$ROWS_FILTER$ART_FAULT$ART_SLOTS$STYLE$PANELS_LAYOUT$PANELS_HOLD" ] &&
            [ "$REUSE" = 0 ] && [ "$NO_VOLUME" = 0 ] && [ "$NO_ART_STORE" = 0 ] && [ "$FLICK" = 0 ] && [ "$RETURN_TRIAL" = 0 ] &&
            [ "$SAMPLE_LOAD_VIEW" = 0 ] && [ "${#PANELS_ADD[@]}" = 0 ] && [ "$PANELS_MENU_PREVIEW" = 0 ] && [ "$PANELS_ROLE_STEPS" = 0 ] && [ "$FIRST_VISIT" = 0 ] ||
            die "--group-pattern takes a label, --component, --dry-run and --no-daily-ok, and nothing else"
        case "$LABEL" in
            ""|*[!A-Za-z0-9_-]*) die "--label is required: letters, digits, '_' and '-'" ;;
        esac
        if [ "${#COMPONENT_ARGS[@]}" -gt 0 ]; then
            [ "$DRY_RUN" = 1 ] || [ -d "${COMPONENT_ARGS[1]}" ] || die "no archived build at ${COMPONENT_ARGS[1]}; run ./Scripts/build_probe.sh --archive on that commit"
        fi
        MATRIX=group_pattern
        run_group_pattern
        return
    fi
    # --prefs (P9-4) is a mode of its own: a label and nothing else.
    if [ "$PREFS" = 1 ]; then
        [ "$own_modes" = 0 ] && [ "$FIXTURES" = 0 ] && [ "$BOUND_EDITS" = 0 ] && [ "$EDITS_TRIAL" = 0 ] && [ "$ROUTER" = 0 ] &&
            [ "$ROLES" = 0 ] && [ "$BROWSER" = 0 ] && [ -z "$WELCOME$WELCOME_FAULT$BROWSING_HIDDEN" ] &&
            [ -z "$MATRIX$ROWS_FILTER$ART_FAULT$ART_SLOTS$STYLE$PANELS_LAYOUT$PANELS_HOLD" ] &&
            [ "$REUSE" = 0 ] && [ "$NO_VOLUME" = 0 ] && [ "$NO_ART_STORE" = 0 ] && [ "$FLICK" = 0 ] && [ "$RETURN_TRIAL" = 0 ] &&
            [ "$SAMPLE_LOAD_VIEW" = 0 ] && [ "${#PANELS_ADD[@]}" = 0 ] && [ "$PANELS_MENU_PREVIEW" = 0 ] && [ "$PANELS_ROLE_STEPS" = 0 ] && [ "$FIRST_VISIT" = 0 ] ||
            die "--prefs takes a label, --component, --dry-run and --no-daily-ok, and nothing else"
        case "$LABEL" in
            ""|*[!A-Za-z0-9_-]*) die "--label is required: letters, digits, '_' and '-'" ;;
        esac
        if [ "${#COMPONENT_ARGS[@]}" -gt 0 ]; then
            [ "$DRY_RUN" = 1 ] || [ -d "${COMPONENT_ARGS[1]}" ] || die "no archived build at ${COMPONENT_ARGS[1]}; run ./Scripts/build_probe.sh --archive on that commit"
        fi
        MATRIX=prefs
        run_prefs
        return
    fi
    # --browsing-hidden (P9-1) is a mode of its own: a run and a label.
    if [ -n "$BROWSING_HIDDEN" ]; then
        [ "$own_modes" = 0 ] && [ "$FIXTURES" = 0 ] && [ "$BOUND_EDITS" = 0 ] && [ "$EDITS_TRIAL" = 0 ] && [ "$ROUTER" = 0 ] &&
            [ "$ROLES" = 0 ] && [ "$BROWSER" = 0 ] && [ -z "$WELCOME$WELCOME_FAULT" ] &&
            [ -z "$MATRIX$ROWS_FILTER$ART_FAULT$ART_SLOTS$STYLE$PANELS_LAYOUT$PANELS_HOLD" ] &&
            [ "$REUSE" = 0 ] && [ "$NO_VOLUME" = 0 ] && [ "$NO_ART_STORE" = 0 ] && [ "$FLICK" = 0 ] && [ "$RETURN_TRIAL" = 0 ] &&
            [ "$SAMPLE_LOAD_VIEW" = 0 ] && [ "${#PANELS_ADD[@]}" = 0 ] && [ "$PANELS_MENU_PREVIEW" = 0 ] && [ "$PANELS_ROLE_STEPS" = 0 ] && [ "$FIRST_VISIT" = 0 ] ||
            die "--browsing-hidden takes a run, a label, --component, --dry-run and --no-daily-ok, and nothing else"
        case " $BROWSING_HIDDEN_RUNS " in
            *" $BROWSING_HIDDEN "*) ;;
            *) die "--browsing-hidden takes one of: $BROWSING_HIDDEN_RUNS. '$BROWSING_HIDDEN' isn't one" ;;
        esac
        case "$LABEL" in
            ""|*[!A-Za-z0-9_-]*) die "--label is required: letters, digits, '_' and '-'" ;;
        esac
        if [ "${#COMPONENT_ARGS[@]}" -gt 0 ]; then
            [ "$DRY_RUN" = 1 ] || [ -d "${COMPONENT_ARGS[1]}" ] || die "no archived build at ${COMPONENT_ARGS[1]}; run ./Scripts/build_probe.sh --archive on that commit"
        fi
        MATRIX=browsing_hidden
        run_browsing_hidden
        return
    fi
    # --welcome (Z6) is a mode of its own: a run, a label, and --welcome-fault with skip.
    if [ -n "$WELCOME$WELCOME_FAULT" ]; then
        [ -n "$WELCOME" ] || die "--welcome-fault goes with --welcome skip"
        [ "$own_modes" = 0 ] && [ "$FIXTURES" = 0 ] && [ "$BOUND_EDITS" = 0 ] && [ "$EDITS_TRIAL" = 0 ] && [ "$ROUTER" = 0 ] &&
            [ "$ROLES" = 0 ] && [ "$BROWSER" = 0 ] && [ -z "$MATRIX$ROWS_FILTER$ART_FAULT$ART_SLOTS$STYLE$PANELS_LAYOUT$PANELS_HOLD" ] &&
            [ "$REUSE" = 0 ] && [ "$NO_VOLUME" = 0 ] && [ "$NO_ART_STORE" = 0 ] && [ "$FLICK" = 0 ] && [ "$RETURN_TRIAL" = 0 ] &&
            [ "$SAMPLE_LOAD_VIEW" = 0 ] && [ "${#PANELS_ADD[@]}" = 0 ] && [ "$PANELS_MENU_PREVIEW" = 0 ] && [ "$PANELS_ROLE_STEPS" = 0 ] && [ "$FIRST_VISIT" = 0 ] ||
            die "--welcome takes a run, a label, --welcome-fault, --component, --dry-run and --no-daily-ok, and nothing else"
        case " $WELCOME_RUNS " in
            *" $WELCOME "*) ;;
            *) die "--welcome takes one of: $WELCOME_RUNS. '$WELCOME' isn't one" ;;
        esac
        case "$WELCOME_FAULT" in
            ""|pinned|extra_write) ;;
            *) die "--welcome-fault is pinned or extra_write: '$WELCOME_FAULT'" ;;
        esac
        [ -z "$WELCOME_FAULT" ] || [ "$WELCOME" = skip ] || die "--welcome-fault goes with --welcome skip, whose verdict it must fail"
        case "$LABEL" in
            ""|*[!A-Za-z0-9_-]*) die "--label is required: letters, digits, '_' and '-'" ;;
        esac
        if [ "${#COMPONENT_ARGS[@]}" -gt 0 ]; then
            [ "$DRY_RUN" = 1 ] || [ -d "${COMPONENT_ARGS[1]}" ] || die "no archived build at ${COMPONENT_ARGS[1]}; run ./Scripts/build_probe.sh --archive on that commit"
        fi
        MATRIX=welcome
        run_welcome
        return
    fi
    # --browser (W18) is a mode of its own: a label and nothing else.
    if [ "$BROWSER" = 1 ]; then
        [ "$own_modes" = 0 ] && [ "$FIXTURES" = 0 ] && [ "$BOUND_EDITS" = 0 ] && [ "$EDITS_TRIAL" = 0 ] && [ "$ROUTER" = 0 ] &&
            [ "$ROLES" = 0 ] && [ -z "$MATRIX$ROWS_FILTER$ART_FAULT$ART_SLOTS$STYLE$PANELS_LAYOUT$PANELS_HOLD" ] &&
            [ "$REUSE" = 0 ] && [ "$NO_VOLUME" = 0 ] && [ "$NO_ART_STORE" = 0 ] && [ "$FLICK" = 0 ] && [ "$RETURN_TRIAL" = 0 ] &&
            [ "$SAMPLE_LOAD_VIEW" = 0 ] && [ "${#PANELS_ADD[@]}" = 0 ] && [ "$PANELS_MENU_PREVIEW" = 0 ] && [ "$PANELS_ROLE_STEPS" = 0 ] && [ "$FIRST_VISIT" = 0 ] ||
            die "--browser takes a label, --component, --dry-run and --no-daily-ok, and nothing else"
        case "$LABEL" in
            ""|*[!A-Za-z0-9_-]*) die "--label is required: letters, digits, '_' and '-'" ;;
        esac
        if [ "${#COMPONENT_ARGS[@]}" -gt 0 ]; then
            [ "$DRY_RUN" = 1 ] || [ -d "${COMPONENT_ARGS[1]}" ] || die "no archived build at ${COMPONENT_ARGS[1]}; run ./Scripts/build_probe.sh --archive on that commit"
        fi
        MATRIX=browser
        run_browser
        return
    fi
    # --roles (W13) is a mode of its own: a label and nothing else.
    if [ "$ROLES" = 1 ]; then
        [ "$own_modes" = 0 ] && [ "$FIXTURES" = 0 ] && [ "$BOUND_EDITS" = 0 ] && [ "$EDITS_TRIAL" = 0 ] && [ "$ROUTER" = 0 ] &&
            [ -z "$MATRIX$ROWS_FILTER$ART_FAULT$ART_SLOTS$STYLE$PANELS_LAYOUT$PANELS_HOLD" ] &&
            [ "$REUSE" = 0 ] && [ "$NO_VOLUME" = 0 ] && [ "$NO_ART_STORE" = 0 ] && [ "$FLICK" = 0 ] && [ "$RETURN_TRIAL" = 0 ] &&
            [ "$SAMPLE_LOAD_VIEW" = 0 ] && [ "${#PANELS_ADD[@]}" = 0 ] && [ "$PANELS_MENU_PREVIEW" = 0 ] && [ "$PANELS_ROLE_STEPS" = 0 ] && [ "$FIRST_VISIT" = 0 ] ||
            die "--roles takes a label, --component, --dry-run and --no-daily-ok, and nothing else"
        case "$LABEL" in
            ""|*[!A-Za-z0-9_-]*) die "--label is required: letters, digits, '_' and '-'" ;;
        esac
        if [ "${#COMPONENT_ARGS[@]}" -gt 0 ]; then
            [ "$DRY_RUN" = 1 ] || [ -d "${COMPONENT_ARGS[1]}" ] || die "no archived build at ${COMPONENT_ARGS[1]}; run ./Scripts/build_probe.sh --archive on that commit"
        fi
        MATRIX=roles
        run_roles
        return
    fi
    # --router (W12) is a mode of its own: a label and nothing else.
    if [ "$ROUTER" = 1 ]; then
        [ "$own_modes" = 0 ] && [ "$FIXTURES" = 0 ] && [ "$BOUND_EDITS" = 0 ] && [ "$EDITS_TRIAL" = 0 ] &&
            [ -z "$MATRIX$ROWS_FILTER$ART_FAULT$ART_SLOTS$STYLE$PANELS_LAYOUT$PANELS_HOLD" ] &&
            [ "$REUSE" = 0 ] && [ "$NO_VOLUME" = 0 ] && [ "$NO_ART_STORE" = 0 ] && [ "$FLICK" = 0 ] && [ "$RETURN_TRIAL" = 0 ] &&
            [ "$SAMPLE_LOAD_VIEW" = 0 ] && [ "${#PANELS_ADD[@]}" = 0 ] && [ "$PANELS_MENU_PREVIEW" = 0 ] && [ "$PANELS_ROLE_STEPS" = 0 ] && [ "$FIRST_VISIT" = 0 ] ||
            die "--router takes a label, --component, --dry-run and --no-daily-ok, and nothing else"
        case "$LABEL" in
            ""|*[!A-Za-z0-9_-]*) die "--label is required: letters, digits, '_' and '-'" ;;
        esac
        if [ "${#COMPONENT_ARGS[@]}" -gt 0 ]; then
            [ "$DRY_RUN" = 1 ] || [ -d "${COMPONENT_ARGS[1]}" ] || die "no archived build at ${COMPONENT_ARGS[1]}; run ./Scripts/build_probe.sh --archive on that commit"
        fi
        MATRIX=router
        run_router
        return
    fi
    # --edits --bound (W2) is a mode of its own: a label and nothing else.
    if [ "$BOUND_EDITS" = 1 ]; then
        [ "$EDITS_TRIAL" = 1 ] || die "--bound goes with --edits"
        [ "$own_modes" = 0 ] && [ "$FIXTURES" = 0 ] && [ -z "$MATRIX$ROWS_FILTER$ART_FAULT$ART_SLOTS$STYLE$PANELS_LAYOUT$PANELS_HOLD" ] &&
            [ "$REUSE" = 0 ] && [ "$NO_VOLUME" = 0 ] && [ "$NO_ART_STORE" = 0 ] && [ "$FLICK" = 0 ] && [ "$RETURN_TRIAL" = 0 ] &&
            [ "$SAMPLE_LOAD_VIEW" = 0 ] && [ "${#PANELS_ADD[@]}" = 0 ] && [ "$PANELS_MENU_PREVIEW" = 0 ] && [ "$PANELS_ROLE_STEPS" = 0 ] && [ "$FIRST_VISIT" = 0 ] ||
            die "--edits --bound takes a label, --component, --dry-run and --no-daily-ok, and nothing else"
        case "$LABEL" in
            ""|*[!A-Za-z0-9_-]*) die "--label is required: letters, digits, '_' and '-'" ;;
        esac
        if [ "${#COMPONENT_ARGS[@]}" -gt 0 ]; then
            [ "$DRY_RUN" = 1 ] || [ -d "${COMPONENT_ARGS[1]}" ] || die "no archived build at ${COMPONENT_ARGS[1]}; run ./Scripts/build_probe.sh --archive on that commit"
        fi
        MATRIX=bound-edits
        run_bound_edits
        return
    fi
    [ "$FIRST_VISIT" = 0 ] || [ "$STYLES" = 1 ] || die "--first-visit goes with --styles"
    # Every launch of the run in one display style, through the probe's pin (D183): the plans' pin_settings.
    if [ -n "$STYLE" ]; then
        case "$STYLE" in
            list) STYLE_PIN_JSON='{"display_style": 0, "rows_group_headers": 1}' ;;
            rows) STYLE_PIN_JSON='{"display_style": 1, "rows_group_headers": 1}' ;;
            grid) STYLE_PIN_JSON='{"display_style": 2, "rows_group_headers": 1, "grid_tile_size": 1}' ;;
            *) die "--style is list, rows or grid: '$STYLE'" ;;
        esac
        [ "$FIXTURES" = 0 ] || die "--fixtures takes no --style: it makes the fixtures, and draws nothing worth a style"
        [ "$STYLES" = 0 ] || die "--styles takes no --style: its steps set the style themselves"
        say "Display style: $STYLE, in every launch's plan as pin_settings $STYLE_PIN_JSON."
        if [ "$ROWS_COLUMNS" = 1 ]; then
            ROWS_COLUMNS_PLAN="$(python3 -I -c 'import json, sys; print(json.dumps(open(sys.argv[1], encoding="utf-8").read().strip()))' \
                "$SCRIPT_DIR/fixtures/rows_columns_five.json")" || die "Rows' five columns couldn't be read"
            say "Rows' columns: five, in every launch's plan as rows_columns."
        fi
    fi
    if [ "$PANELS" = 0 ]; then
        [ -z "$PANELS_LAYOUT$PANELS_HOLD" ] && [ "${#PANELS_ADD[@]}" = 0 ] && [ "$PANELS_MENU_PREVIEW" = 0 ] && [ "$PANELS_ROLE_STEPS" = 0 ] \
            || die "--layout, --add-component, --hold, --menu-preview and --role-steps go with --panels"
    fi
    if [ "${#COMPONENT_ARGS[@]}" -gt 0 ]; then
        [ "$FIXTURES" = 0 ] || die "--fixtures takes no --component: the fixtures come from the tree's build"
        [ "$REUSE" = 0 ] || die "--component with --reuse-run: a reused copy keeps the build it has, so there's nothing to put in"
        [ "$DRY_RUN" = 1 ] || [ -d "${COMPONENT_ARGS[1]}" ] || die "no archived build at ${COMPONENT_ARGS[1]}; run ./Scripts/build_probe.sh --archive on that commit"
    fi
    if [ "$FIXTURES" = 1 ]; then
        [ -z "$MATRIX$LABEL$ROWS_FILTER$ART_FAULT$ART_SLOTS" ] && [ "$REUSE" = 0 ] && [ "$NO_VOLUME" = 0 ] && [ "$NO_ART_STORE" = 0 ] && [ "$FLICK" = 0 ] && [ "$RETURN_TRIAL" = 0 ] && [ "$EDITS_TRIAL" = 0 ] && [ "$SAMPLE_LOAD_VIEW" = 0 ] && [ "$own_modes" = 0 ] ||
            die "--fixtures takes no matrix, label, rows, --reuse-run, --no-volume, --no-art-store, --art-fault, --art-slots, --flick, --return, --edits, --sample-load-view, --shadow, --inflight, --estimated, --knob, --listops, --background-builder, --builder-switch, --builder-inflight or --panels, and no --styles"
        run_fixtures
        return
    fi
    if [ "$own_modes" -gt 0 ]; then
        [ "$own_modes" = 1 ] || die "--shadow, --inflight, --estimated, --knob, --listops, --background-builder, --builder-switch, --builder-inflight, --panels or --styles, not both: give each its own label"
        [ "$LISTOPS" = 0 ] || [ "$REUSE" = 0 ] || die "--listops with --reuse-run: it always runs on a fresh copy, as each step's state rests on base's lists, queue and undo history"
        if [ "$PANELS" = 1 ]; then
            [ -z "$MATRIX$ROWS_FILTER$ART_FAULT$ART_SLOTS" ] && [ "$REUSE" = 0 ] && [ "$NO_VOLUME" = 0 ] && [ "$FLICK" = 0 ] && [ "$RETURN_TRIAL" = 0 ] && [ "$EDITS_TRIAL" = 0 ] && [ "$SAMPLE_LOAD_VIEW" = 0 ] ||
                die "--panels takes a label, --layout, --add-component, --no-art-store and --hold, and no matrix, rows, --reuse-run, --no-volume, --art-fault, --art-slots, --flick, --return, --edits or --sample-load-view"
            [ -n "$PANELS_LAYOUT" ] || die "--panels needs --layout <file>: one of Scripts/layouts/"
            # A layout with the fixtures' placeholders is one of the bound layouts, by its name (W2).
            if [ -f "$PANELS_LAYOUT" ] && grep -q -e '@F10K@' -e '@F50K@' "$PANELS_LAYOUT"; then
                case "$(basename "$PANELS_LAYOUT")" in
                    bound-pair.txt) PANELS_BOUND=pair ;;
                    bound-mixed.txt) PANELS_BOUND=mixed ;;
                    bound-one.txt) PANELS_BOUND=one ;;
                    *) die "a layout with the fixtures' placeholders is bound-pair.txt, bound-mixed.txt or bound-one.txt: '$PANELS_LAYOUT'" ;;
                esac
            fi
            # A layout with role binds is the role layout, by its name (W14).
            if [ -f "$PANELS_LAYOUT" ] && grep -qi 'jl_bind=role:' "$PANELS_LAYOUT"; then
                case "$(basename "$PANELS_LAYOUT")" in
                    role-pair.txt) PANELS_ROLE=pair ;;
                    *) die "a layout with role binds is role-pair.txt: '$PANELS_LAYOUT'" ;;
                esac
            fi
            # A layout with jl_style is the pinned style layout, by its name (W8).
            if [ -f "$PANELS_LAYOUT" ] && grep -qi 'jl_style=' "$PANELS_LAYOUT"; then
                case "$(basename "$PANELS_LAYOUT")" in
                    styles-pinned.txt) PANELS_PINNED=1 ;;
                    *) die "a layout with jl_style is styles-pinned.txt: '$PANELS_LAYOUT'" ;;
                esac
            fi
            [ "$PANELS_ROLE_STEPS" = 0 ] || [ -n "$PANELS_ROLE" ] || die "--role-steps goes with a role layout: Scripts/layouts/role-pair.txt"
            [ -z "$PANELS_ROLE" ] || [ -z "$PANELS_BOUND" ] || die "a layout is a bound layout or a role layout, not both"
            [ "$PANELS_PINNED" = 0 ] || [ -z "$PANELS_ROLE$PANELS_BOUND" ] || die "a layout is a pinned style layout or a bound or role layout, not both"
            # The menu preview runs on the first visible panel, which in styles-pinned.txt has no preview (D221).
            [ "$PANELS_PINNED" = 0 ] || [ "$PANELS_MENU_PREVIEW" = 0 ] || die "--menu-preview with styles-pinned.txt: give each its own label"
            [ "$PANELS_ROLE_STEPS" = 0 ] || [ "$PANELS_MENU_PREVIEW" = 0 ] || die "--role-steps with --menu-preview: give each its own label"
            case "${PANELS_HOLD:-0}" in
                *[!0-9]*) die "--hold takes whole seconds: '$PANELS_HOLD'" ;;
            esac
            PANELS_HOLD=$((10#${PANELS_HOLD:-0}))
            [ "$PANELS_HOLD" -le "$PANELS_HOLD_MAX" ] || die "--hold is at most $PANELS_HOLD_MAX s: '$PANELS_HOLD'"
        else
            # --styles takes --no-art-store and --art-slots (G1); the others neither.
            [ -z "$MATRIX$ROWS_FILTER$ART_FAULT" ] && [ "$REUSE" = 0 ] && [ "$NO_VOLUME" = 0 ] && [ "$FLICK" = 0 ] && [ "$RETURN_TRIAL" = 0 ] && [ "$EDITS_TRIAL" = 0 ] && [ "$SAMPLE_LOAD_VIEW" = 0 ] &&
                { [ "$STYLES" = 1 ] || { [ "$NO_ART_STORE" = 0 ] && [ -z "$ART_SLOTS" ]; }; } ||
                die "--shadow, --inflight, --estimated, --knob, --listops, --styles and the builder's modes take a label and no matrix, rows, --reuse-run, --no-volume, --art-fault, --flick, --return, --edits or --sample-load-view, and only --styles takes --no-art-store or --art-slots"
        fi
        case "$LABEL" in
            ""|*[!A-Za-z0-9_-]*) die "--label is required: letters, digits, '_' and '-'" ;;
        esac
        if [ "$PANELS" = 1 ]; then
            MATRIX=panels
            run_panels
        elif [ "$SHADOW" = 1 ]; then
            MATRIX=shadow
            run_shadow
        elif [ "$INFLIGHT" = 1 ]; then
            MATRIX=inflight
            run_inflight
        elif [ "$ESTIMATED" = 1 ]; then
            MATRIX=estimated
            run_estimated
        elif [ "$KNOB" = 1 ]; then
            MATRIX=knob
            run_knob
        elif [ "$LISTOPS" = 1 ]; then
            MATRIX=listops
            run_listops
        elif [ "$BUILDER" = 1 ]; then
            MATRIX=builder
            run_background_builder
        elif [ "$BUILDER_SWITCH" = 1 ]; then
            MATRIX=builder-switch
            run_builder_switch
        elif [ "$STYLES" = 1 ]; then
            MATRIX=styles
            parse_art_slots
            run_styles
        else
            MATRIX=builder-inflight
            run_builder_inflight
        fi
        return
    fi
    case "$MATRIX" in
        full|hit|reduced|miss|cold-hit) ;;
        "") die "--matrix is required: full, hit, reduced, miss or cold-hit" ;;
        *) die "no matrix '$MATRIX': full, hit, reduced, miss or cold-hit" ;;
    esac
    case "$LABEL" in
        ""|*[!A-Za-z0-9_-]*) die "--label is required: letters, digits, '_' and '-'" ;;
    esac
    if [ "$MATRIX" = cold-hit ]; then
        [ "$REUSE" = 0 ] || die "--matrix cold-hit with --reuse-run: each sample primes a fresh copy and clones it"
        [ "$NO_VOLUME" = 0 ] && [ "$NO_ART_STORE" = 0 ] && [ -z "$ART_FAULT" ] && [ "$FLICK" = 0 ] && [ "$RETURN_TRIAL" = 0 ] && [ "$EDITS_TRIAL" = 0 ] && [ "$SAMPLE_LOAD_VIEW" = 0 ] ||
            die "--matrix cold-hit times the cold trial alone on the copy its first visit left: no --no-volume, --no-art-store, --art-fault, --flick, --return, --edits or --sample-load-view"
    fi
    if [ "$EDITS_TRIAL" = 1 ]; then
        [ "$FLICK" = 0 ] && [ "$RETURN_TRIAL" = 0 ] || die "--edits with --flick or --return: each starts from the anchor. Give each its own label."
    fi
    if [ "$RETURN_TRIAL" = 1 ]; then
        [ "$NO_ART_STORE" = 1 ] || die "--return needs --no-art-store: the covers it goes to have to be new to the store in every sample, a rerun on this copy too"
        [ "$FLICK" = 0 ] || die "--return and --flick each start from the anchor, and neither ends there. Give each its own label."
        [ "$NO_VOLUME" = 0 ] || die "--return with --no-volume: no cover would come, so there would be nothing to come back to"
        case ",$ART_FAULT," in
            *,delay_ms=*) ;;
            *) ART_FAULT="${ART_FAULT:+$ART_FAULT,}delay_ms=$RETURN_DELAY_MS" ;;
        esac
    fi
    parse_art_fault
    parse_art_slots
    ART_EXPECT="$(expected_art)"
    run_matrix
}

main "$@"
