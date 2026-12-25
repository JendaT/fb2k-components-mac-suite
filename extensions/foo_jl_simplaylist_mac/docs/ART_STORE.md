# The local art store

Covers on the local disk, so that one seen before reaches the screen with nothing touching the network. Code:
`core/simplaylist/ArtStore.{h,cpp}`, the lane in `core/simplaylist/ArtCacheEngine.{h,cpp}`, and `Core/ArtImage.{h,mm}` for the pixels.
`docs/ART_LOADING.md` has the way from a draw to the store.

It's the component's second persistent store, after the layout files beside it, and it's a cache: anything wrong with a
file is a miss, and a miss costs a fetch. 1.6.x ignores it ("Going back to 1.6.x"). Nothing else reads it.

## What's where

`<profile>/simplaylist_layout/art/<32 hex>.art`, flat, one file per cover. The name is the first 16 bytes of the SHA-256 of
the key. The layout sweep leaves the directory alone, as its name isn't a GUID. The directory is excluded from backups each
time it's made. A temp file is `.jl-<random>.tmp`, or `<hex>.tmp` from an older version, and the sweep removes both. A clear leaves `art.trash.<pid>.<n>` beside the directory until it's deleted.

| Offset | Size | Field |
|---|---|---|
| 0 | 4 | `SPA1` |
| 4 | 1 | kind: 0 no art, 1 JPEG, 2 PNG |
| 5 | 1 | flags: bit 0 `noArtSeen`, outside both hashes |
| 6 | 2 | zero |
| 8 | 8 | source hash: first 8 bytes of SHA-256 of the host's raw bytes, 0 for no art |
| 16 | 8 | payload hash: first 8 bytes of SHA-256, which catches a torn file, as there's no fsync |
| 24 | n | payload, empty for no art |

Anything unsound, a failed decode included, is a miss and the file goes. A format change means a new magic, and old files age out.

**The key** is `artStoreKey(path, subsong)`, of raw bytes with nothing normalized, so NFD names stay as they are:

- `mac-volume://<uuid>/<rest>`: `v:<rest>#<subsong>`, with no UUID, as the host hands out several for one share
- `file://<rest>`: `f:<rest>#<subsong>`
- anything else: `o:<path>#<subsong>`

There's no album key and no dedupe. 11,025 keys against 9,935 directories, so about 10% could be saved, against wrong art in
the 86 directories that hold over 5 first tracks. Two volumes with the same relative path share a cover until a recheck.

**The pixels.** One copy per cover, at most 512 px on its longer side and in its own shape, JPEG at quality 0.9, or PNG if any
alpha is below 255. A panel's image is this copy resampled once, to the exact device pixels the panel draws at (`docs/ART_LOADING.md`,
"Sizes"), up to 512. A fetch shows the decode of what it encoded, through the same call a hit makes, so a hit and a miss draw the same
pixels.

## The budget

| Limit | Value |
|---|---|
| Cap | min(1 GiB, 10% of free space plus what the store holds), at least 128 MB |
| Writes | None under 2 GiB free, or if the disk can't say what's free. The first refusal logs one console line, and the panel goes on in memory |
| Entries | At most 100,000 |
| Eviction | Oldest mtime first, down to 90% of the cap. A hit touches the mtime at most once a day. None in a sweep that can't read the free space |
| When | 30 s after a launch, with the orphan sweep. The walk and temp files are on the lane, and what it evicts is deleted off it. Sizes go by blocks on disk |

The cap isn't checked between sweeps: a session can go over it by what it fetches, until the next launch, and never under the
2 GiB floor. Estimated for the whole library: about 750 MB, from about 7,000 covers at the 106 KB measured ("Numbers") and 17 MB of no-art rows.

**Clearing it:** Album Art Cache in preferences shows the size and has a Clear button. A clear renames the directory first and
deletes off the lane, polling the quit flag, and a sweep finishes what a quit cuts short. Everything in memory goes too, and what's in
view comes over the network again. With the volume away those stay on placeholders until it's back, which the tooltip says.

## Threads

| Queue | Width, QoS | Work | Can the volume block it? |
|---|---|---|---|
| Main | n/a | Memory lookups, the request queue, delivery, the notification | No |
| Store lane: serial | 1, user-initiated | Every `ArtStore` call, hit decode, `decideArtAction`, `m_checked`, `m_coversRead`, `m_seenThisSession`, `m_rechecksWaiting` | No. It never calls the host for art |
| Load lane | 8, user-initiated (`kArtLoadSlots.total`; overscan starts only while fewer than 4 are for keys not in view, and all 8 can be once a view is left) | First-sight fetch, encode, decode | Yes |
| Recheck lane | 1, utility | Recheck | Yes |
| `ArtStore`'s deletes: serial | 1, utility | A clear's trash, a sweep's trash and evictions, polling the quit flag | No. It has no host call |

Rules for whoever changes this:

- **No hop to main captures a ticket.** A read's ticket is made on main, and the lane's block moves it to a recheck or lets it go. A
  recheck's answer keeps its ticket on the way to the lane, in case a mount means asking again, and gives it up there. A load's answer has none.
- **A task takes copies.** A reference dangles once the caller's gone.
- **Dropping what's queued destroys it at once,** and its place in the gate with it, which the wait at quit counts on. `ArtCacheEngineTests.cpp`
  has a quit between any two steps. On the Mac each task runs in an autorelease pool of its own; `Tests/ShutdownGateTests.mm` shows why.
- **Writes, flags, sweeps, clears and their deletes hold a `ShutdownGate::Entry`.** A refused entry skips the disk work.

## What happens

**A hit.** Main marks the key and posts to the lane, at most 8 at once. The lane reads and decodes, and hops to main with no ticket,
and main holds the image and tells the panels. If this session hasn't checked this cover, its ticket moves to a recheck.

**A miss.** The lane adds the cover to `m_checked`, and main lets it go to the workers, in view first. A worker fetches, hashes the bytes,
encodes and decodes, then posts to the lane, which asks `decideArtAction` and writes, then hops to main. A failed write still
delivers. Going through the lane means a read after it sees the write. There's one fetch out per cover: another size that misses waits for
it, and is read again once it's back. A read that missed before the write is back on main before the load is, as the lane is serial and its
hops keep their order, so a waiting size can't miss that.

**A recheck.** Once a cover per session, one at a time, with at most 64 queued and suspended while a load runs. It's the same fetch.
A cover waits at most once: a read's and a change's are one recheck. One that has started may have read the old bytes, so a change after that queues another.
The same bytes end there. Other bytes that the disk refuses take the old row with them, so the read after it misses and the fetch delivers: a changed cover still shows, at one fetch per launch until there's room. A directory that refuses the delete as well keeps the old cover until there's a launch that can write. With the queue full a cover stays unchecked, for a later read or the next launch. A change of tags in the session
(`on_changed_sorted`, at most 2,000 tracks) queues one for each cover read this session, with up to 64 more places of its own. A first read
reports the same way, and costs that one fetch. Rechecks are the only way a store ever notices anything: no stats, as `get_filestats` can't see a sidecar and can be invalid after
a remount.

**What an answer does**, `decideArtAction`:

| Answer | Stored | Write | Show |
|---|---|---|---|
| Image | none | image | Image |
| Image | image, same hash, flag clear | none | Keep |
| Image | image, same hash, flag set | clear flag | Keep |
| Image | image, other hash | image | Image (swap) |
| Image | no art | image | Image |
| Not found, reachable | none | no art | Negative |
| Not found, reachable | no art | none | Keep |
| Not found, reachable | image, flag clear | set flag | Keep |
| Not found, reachable | image, flag set this session | none | Keep |
| Not found, reachable | image, flag set in an earlier launch | no art | Negative |
| Not found unreachable, or Failed | none | none | RetryLater: 60 s, no timer, the next draw asks |
| Not found unreachable, or Failed | any stored | none | Keep |
| Aborted | any | none | Keep |

A false "no art" is the risk that matters, hence the reachability check and the two launches. So a cover taken out of the tags stays until
the second launch after, and Clear is the way out. A cover replaced shows the old one for seconds at first view, by design.

**Which folder.** A cover file is looked for beside the track, in `trackDirectory`: the path as it is first, which is how the host reads it,
and read as encoded only if that directory isn't there. So a folder really named `a%20b` never borrows from `a b`.

**What won't render.** `NSImage` reads a file lazily, and one cut short passes that, so a cover file is rendered while it's chosen and the
result is what gets encoded. One that won't render, or can't be read, gives way to the next name and then the manager, as does one over
128 MiB, which isn't read, and says so on the console once. If nothing else has an
image that's Failed, not Not found, since a cover is there and can't be used, and so is the host's own image that won't render. Bytes that
aren't an image at all are the same as none from that source, so they're Not found only if the other source has nothing wrong either. A draw that leaves nothing counts as won't render, as a PNG cut in its first data chunk draws nothing with no error.
So a cover like that costs a host call a minute while it's in view, as any error does, and a recheck of the same bytes as the row renders nothing.

**A mount** forgets what's known about missing art in memory, and clears `m_checked`. The store refills what it knows with no network, and
what it doesn't gets asked. What's held stays, and a change of tags still reaches it: a recheck counts from when it starts, so one queued at
a mount goes on as if nothing happened, and one in the host then is asked again, as a held cover won't be read again. A load from before a mount
delivers and doesn't write.

**A clear** stays gone, and it has a count of its own for that (`m_clearEpoch`), which a read and a change of tags take when they're asked for, and a
recheck gets from them and keeps through a mount. From before a clear, a read or a change of tags queues no recheck, a recheck stops at its start, and
nothing it found is written or asked again. A load carries no count: the clear moves the generation, so it doesn't write, and empties `m_loads`, so it
doesn't deliver. An abort isn't what decides: one that had finished and was waiting on the lane doesn't get one.

**The volume gone.** Hits and stored no-art rows are unaffected, whatever UUID the playlist holds. A not-found with the track out of reach
never changes a row. Unseen covers wait 60 s between tries while they're drawn.

**Quit.** Queued loads and rechecks are dropped, and the running ones get their aborts. Lane blocks return at once on the flag, giving up
their tickets. There's no flush: a cut-off write leaves a temp file, which the sweep removes. `on_quit` then waits up to 1 s for whoever is still in
the host. The wait ends when the last one is out, so a quit with nothing out pays nothing. After the layout store's own wait of up to 300 ms, that's about 1.3 s on main at worst.

A worker stuck in the kernel past that 1 s is the same risk as before, with at most 9 threads in the host: 8 loads (G2; 4 before it) plus 1 recheck,
as suspending the recheck lane when a load starts doesn't stop the one running. A host call leaves at its next abort check, so only a kernel wait
outlives the abort, and a stalled share stalls them all alike. It's also a wider risk than before the store: a settled panel used to have no worker
out, and now has one in the host for as long as rechecks are queued. That backlog is about 18 s after unchecked covers come into view, and can reach
about 36 s after a tag edit, with the 64 places a change has of its own. A recheck takes 143 ms on average and up to 547 ms at p90, hence the 1 s
(D70). How often a quit in that window outlasts the wait, or crashes, isn't measured: 8 clean quit trials of 8 say little at a crash rate of 1 in
about 70.

The `quit_wait` span has how long the wait took and how many were still in. `smoke-check` prints it, and a label's report has a line, with a flag for any left. A
label or shot launch stops its rechecks at the plan's end (`docs/OPEN_PATH_PROBE.md`). A smoke launch doesn't, so one after `reset --keep-art-store` is how
to look for this crash, as `smoke-check` reads crash reports.

## What it doesn't do

- **The first sight of a cover** is what it was. After an install the store is empty, so the first pass through each playlist looks as it
  did. No idle fill: a full one is an estimated 17-58 min of NAS reads competing with playback. Overscan fills one screen ahead.
- **A playlist with no layout file** asks for what's in view as soon as its window is up, and for overscan past the window when the whole list lands.
- **One placeholder frame** stays on a switch.

## Going back to 1.6.x

1.6.x doesn't know the store, so it doesn't read it and doesn't clean it up. What a rollback leaves behind:

- **The directory stays at its size,** up to the 1 GiB cap, as nothing sweeps it any more.
- **No in-app Clear.** The button is on this build's preferences page, and 1.6.x's has none.
- **Excluded from backups,** so it costs nothing there, and a restore won't bring it back.

To get the space back, quit and delete `<profile>/simplaylist_layout/art` by hand, with any `art.trash.*` beside it. The layout files in
`simplaylist_layout/` can stay, as 1.6.x ignores them too. A later update finds whatever is left and goes on using it: its covers are
rechecked as they're read, as in any session.

## Reusing it

`ArtStore` has no SDK in it, takes its directory as a parameter and holds one size, so Grid (N4) can read it up to 512 px, in the shape the
source has. Another component would need the fetch and the key code moved to `shared/`.

## Numbers

Measured on this machine, on one library over SMB, in the sandbox, before the fix round (D67 at c2fef0d, and D68 for what the network costs). So they say
what this machine and share did, and nothing about another's.

First-visit Visible art with the layout hitting, medians over 3 samples, in ms:

| Store | 10k | 50k |
|---|---|---|
| Before the store existed | 326 | 532 |
| Empty | 226 | 315 |
| Hit, volume reachable | 29 | 30 |
| Hit, fetch delayed 5 s (fault) | 55 | 36 |
| Hit, volume cut | 35 | 31 |
| Hit, fetch hangs (fault) | 35 | 38 |
| Hit, fetch fails with an I/O error (fault) | 45 | 42 |

The delay row is 26 ms over the plain hit at 10k, on 3 samples and 0 art requests. The store's listing was identical across the slow, cut and I/O rows, and
rechecks found other bytes 0 times on a library nobody touched. Under the no-art fault, rows flipped only from the second launch, and images came back on a
clean launch. Draw p99 was 7.4 ms, against 10.2. On disk, 53 rows took 4.5 MB, about 106 KB per image against the 64-96 KB estimated. 8 quit trials of 8 on a
primed store with real rechecks were clean, at the old 300 ms wait, with no new crash report over about 200 launches.

What the network costs, normal against volume cut on one commit, medians in ms:

| | 10k normal | 10k cut | 50k normal | 50k cut |
|---|---|---|---|---|
| First paint, OS-cold | 2,032 | 2,084 | 3,394 | 3,444 |
| First visit, no layout file | 182 | 184 | 1,365 | 1,386 |
| Last art answer, covers at first sight | 723 | 207 | 1,859 | 1,423 |

So opening a list isn't slowed by the network: that's local metadata reads. Covers are, by 0.4-0.5 s, and the store removes that for covers seen before.

From before the store, in the same sandbox: a call with an image 245 ms median, 547 ms at p90, up to 1.7 s. Calls with no image cost nearly as much, and are
35-39% of first-visit calls.

Not measured: what `g_exists` does on a volume really gone, as a cut takes away its bookmark rows and ejects nothing, whether a sidecar's replacement shows
in-session, and the store's size for the whole library. `docs/DEVLOG.md` gets them.
