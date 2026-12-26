# Album art loading

How a cover gets from the track to the screen. Code, in `core/simplaylist`: `ArtCacheEngine.{h,cpp}`,
`ArtFetch.{h,cpp}`, `ArtRequestQueue.h`, `ArtBudget.h`, `ArtSize.h`, `ArtNegatives.h`, and `fb2k/ArtHostTracks.cpp`, which asks
the host. On the Mac `Core/AlbumArtCache.mm` puts them behind the class the panels use, with the Album Art part of
`core/simplaylist/PanelCovers.h`, the panel's side: its plan, the hold of a new size and the redraws. `core/simplaylist/fb2k/PanelControllerList.cpp` hands it the Mac's view. The local store has
`docs/ART_STORE.md`. What the Rows and Grid display styles ask for is under "Sizes per display style".

## The flow

1. **The view says what it needs.** Every draw, before any art is looked up, it passes the groups in
   `visibleRect`, and those plus one screen each way, to `-prepareArtForGroupRange:`. Not the dirty rect,
   which on a scroll is only the newly exposed strip.
2. **The panel makes a plan** when that changes: the playlist, the layout generation (every
   `-reloadData`), the decode size, the two ranges, or the cache's generation (a mount or a clear). Otherwise
   it returns at once, and that's what most draws cost. The plan leaves out what's in memory and up to date,
   and what's known to have none. A new decode size waits until it has held: see Sizes.
3. **The queue merges the panels' plans.** The art cache is one per process, so each panel has its own
   lists. Everything in view comes before anything that's only near the view, and each panel's keys come
   in its own order, panels taking turns.
4. **The store's lane reads each key first,** up to 8 out at once, with nothing touching the network. A hit is done
   here. A worker can be stuck in a host call and hold no read up.
5. **Only what the store hasn't got is fetched,** up to 8 at once, and what's fetched goes into the store. A key
   in view takes any free slot; overscan starts only while fewer than 4 of the loads out are background (overscan,
   or a key that left the view while its load ran: `kArtLoadSlots` in `Core/ArtRequestQueue.h`, D242). That holds
   overscan back and caps nothing else: a started load keeps its slot to its end (D64), so after a far flick all 8
   can be background. Before G2 it was 4 at once, whatever they were for.
6. **A draw only looks up.** Image at the panel's size, or the same cover at another size, or nil if
   there's none, or the placeholder while it's coming.
7. **An answer goes out to every panel** as `SimPlaylistArtChangedNotification`, image or not, by cover. A panel
   showing that cover at any size redraws within 16 ms, in common modes so it works while the
   scroll knob is held. It redraws only `-artColumnRectInView`: see Redraw. A cover not in view draws nothing now, and shows
   when its rows come back: see "What comes back into view".

## Redraw

An answer redraws the group column in view, on whole device pixels, and nothing else (`-artColumnRectInView`). A burst of answers
can ask for about 60 redraws a second, and a full panel's text would be most of what that costs. The rect's y is the visible rect's,
so a draw of it goes through the same rows and groups as a full draw and paints the same pixels inside it. What's inside it by style:

| Style | In the column | Outside it |
|---|---|---|
| 0, above tracks | Art, under its header row | Header text and line, all rows |
| 1, art aligned | Art, and the start of the header text, at the art's left edge, which may run on past the column | The rest of that text and its line, all other rows |
| 2, inline | Art, beside the rows | All rows, header text too |
| 3, under art | Art, and the title under it | All rows |

These are List's header styles. The Rows and Grid display styles redraw rects of their own: see "Sizes per display style".

A draw that stays in the column lays out no row but style 1's headers: laying out every cell for a clip that holds none of them is
most of a full draw. Those headers are clipped at the column's edge, a whole device pixel, so nothing at the edge is blended in twice.
Selection, the playing row, a decorator's tint and icon, the focus ring and the drop line all start at the column's right edge or later.
So the rect never passes that edge: a width on no whole pixel stops at the pixel before it (`artColumnRightEdge`). Rounding out would clear
a selected row's first pixel, with no row drawn to put it back, and it would cost the row skip for as long as the width stays.

Nothing keeps a cover inside its column, as the two are separate settings. One wider than its column runs on from the 6 pt gap, so the
rect reaches as far as a cover at this size can (`artColumnReach`), and that draw lays the rows out as a full one does.

A hidden panel has no visible rect, and coming back brings no draw of its own, as with the shell's pages. So an answer there marks all of
the column, which is all outside the view (see below): nothing draws until it's back, and then the column once, which looks up what's owed.
A panel hidden in the 16 ms before the redraw is marked then, as what was in view wasn't marked by the answer. A column scrolled out
sideways gives an empty rect and no draw now, and what follows covers it.

### What comes back into view

A layer keeps what it drew. A list scrolled away and back gets no draw at all, whatever the distance, and a plan is only made in a
draw. So a cover answered while its rows were away would stay a placeholder, and one whose plan was withdrawn would never be asked
for again. So the part of the column outside the view is always marked (`-markArtColumnOutsideView`, `ArtColumnMarks.h`): above the view,
below it, and in the rows it shows, left of it when it's scrolled sideways and right of it in a panel narrower than the column.

- **When it's set.** On every change of the clip view's bounds, as a place that comes into view uses up its mark, and of its frame, as no
  bounds notification comes for a size the frame brought. By every answer as well, in case AppKit has painted rows past the view:
  `# prepared_content` in the probe says if it does.
- **What it costs.** Nothing while it's out of view: a mark there draws nothing. A place that comes back draws the column there, with the rows
  left out, and rows never drawn draw in full as ever. A list with no groups marks nothing. In the panel, `--return` and `--flick` give the
  draws and the mark's time. Neither scrolls by ticks over rows already drawn, so the strip of the column such a tick draws has only a
  standalone's number (`DEVLOG.md`, AF6), and is a hand check.
- **What that draw does.** It looks up what it has, so a cover that landed shows. And it makes the plan, for all that's in view, as a plan
  goes by the visible rect and not the dirty one, so what was withdrawn is asked for again.
- **Whole device pixels.** Each edge that faces the view goes away from it, so a mark takes in no pixel in view, which would be a draw
  per scroll tick. A pixel the view's edge cuts is in view until the next scroll marks it.
- **Hidden.** No visible rect means all of the column is outside the view, so it draws when the panel's back.

`--return` in `docs/OPEN_PATH_PROBE.md` is the trial. No archive from before fab0367 can finish one, so the red build was the trial's commit plus
that fix, 7df7117 and fab0367, built in a temporary worktree as e625c4c: 0 draws after the return and a flag in every sample at 10k and 50k
(D87). Green at 26a5247: 1 or 2 draws after the return, all of the column, and every cover shown.

## Sizes

A panel draws its covers at one size, so a cover is decoded to exactly the device pixels it's drawn at, from the store's one
copy of at most 512 px: resampled once, then drawn 1:1, with no resample per draw. `-artPixels` on the view gives it: the
configured art size in points, with inline style's whole rows and the 32 pt floor, times the window's backing scale, rounded,
between 32 and 512 (`artDecodePixels` in `ArtSize.h`). At the default 64 pt at 2x it's 128 px and 64 KB, against 512 px and 1 MB
before S26. At 154 pt at 2x it's 308 px and 379 KB. Above 256 pt at 2x a cover is 512 px and drawn up, as it always was.

Each side is capped on its own: a 1500 x 750 cover at 128 is 128 x 128, and a 300 x 100 one is 128 x 100. A
draw stretches every cover to a square, so this doesn't change its shape on screen, and it never blows the
short side up. These images aren't for anything that keeps a cover's shape. The store's copy does keep it. So a 2:1 cover at
308 is 308 x 256, from the store's 512 x 256, and only its long side is 1:1. A cover whose source is smaller than the size stays
that small and is drawn up.

- **A 1:1 draw needs a rect on whole device pixels.** `artBox` (`core/simplaylist/ListGeometry.h`) puts the corner on the nearest device pixel,
  in the view's own coordinates, and makes the side a whole number of them. An odd gap in the group column centres a cover on half a
  point, which at 1x is half a pixel. Off a whole pixel, every pixel of a cover is resampled. A cover moves by at most half a device
  pixel for this. The layer's raster is the view's own and a scroll only moves it, so the rect doesn't depend on the scroll, and strips
  drawn at different scrolls agree. That's 1:1 into the layer: what the compositor does with a layer scrolled to no whole pixel, which
  a programmatic scroll can leave, isn't ours. At 2x with whole-point metrics, which is every reference shot, the
  rect doesn't move at all, so the shots' art rects stay as they were. A group too short for its art draws it smaller, and that one
  resamples at draw.
- **The key is `<cover>#<pixels>`,** where a cover is `artStoreKey` of the track's path and subsong. Images, wanted keys
  and running loads go by it. Two panels on displays of different scale read one cover twice, from the one copy.
- **One fetch for a cover, at any number of sizes.** The store holds one copy, so `ArtRequestQueue` lets one load per cover out. Another
  size that misses waits for it. An image sends that size back to the store, where the row now is. No image answers it as well, as
  that goes for every size, and an error waits its 60 s with no second fetch. If the disk refused the row, the read misses again and
  that size is fetched, as nothing else has the pixels.
- **What's missing goes by the cover.** A track with no art has none at any size, and a retry waits for all of
  them. So a plan and a draw ask `CoverSource::hasNoImage`, and an answer is announced by cover.
- **Another size stands in** while the panel's own comes, larger ones first, or if it can't come: with the
  volume away, a cover held at another size stays up rather than going blank.
- **Every size in memory is on one list,** `_sizes` in the cache, smallest first. A stand-in and a change of a cover's bytes walk it to
  reach a cover at each size. Nothing bounds it but how many sizes a panel has held for 150 ms in a session, and at most 481 exist. A
  size stays on it after its images age out. A stand-in lookup costs about 100 ns a group with 2 sizes on it, 360 ns with 8 and 11.5 us with
  241, on all of them missing, in a scratch measurement off the panel.
- **The size changes** with Album Art Size, with Header Style and Display Size (inline sizes to rows), and with
  the window's display (`-viewDidChangeBackingProperties`). Each ends in a draw, and a draw looks first.
- **A size that's still changing asks for nothing** (`ArtSizeHold`). A panel's first size asks at once, so opening a list doesn't wait. A
  later change withdraws the plan and draws what's held at any size, scaled, until the size has held for 150 ms, and one redraw then
  makes the plan. So a drag of the slider previews live, and reads covers only where it stops. A cover with nothing held at any size
  stays on the placeholder for that time. For a cover in the store the plan is then a read, with no network.
- **Sizes left behind** age out of the budget. Nothing removes them early, because another panel may be using
  them.
- **The budget** is 128 MB and 4,096 covers, and whichever binds first drives eviction, least recently used first. The bytes
  bind from 91 px up: 2,048 at 128 px, 353 at 308 px, 128 at 512 px. One that's evicted is a read from the store, not a fetch.

## Sizes per display style

Phase 6 (`docs/DISPLAY_STYLES.md`). Every style draws the group's cover, by the group's first track (D174): no per-track keys,
no change to the store's format, key or caps. A panel still has one decode size, `-artPixels` from `-configuredArtSize`, which
in Rows and Grid is the style's own and ignores Album Art Size and Header Style.

| Style | Drawn at | At 2x | At 1x | Plan: groups wanted | A cover's arrival redraws |
|---|---|---|---|---|---|
| List | Album Art Size (inline: whole rows) | as before (308 px in the probe profile) | as before | in view and a screen each way, behind the group column's gate | the group column in view (`ArtColumnMarks`) |
| Rows | `rowsArtSide`: 32, 40, 48 pt by display size | 64, 80, 96 px | 32, 40, 48 px | List's, without the gate: in view and a screen each way | the covers' cell column, `rowsArtSide` + 2 × 6 pt wide, through the same `ArtColumnMarks` functions; outside the view it stays marked |
| Grid | `gridCoverSide`: 120, 160, 200 pt by tile size | 240, 320, 400 px | 120, 160, 200 px | `GridLayout::artGroupWindow`: in view and half a screen each way, within 48 MiB | the visible rect; outside it the full width above and below stays marked (per-tile marks deferred) |

- **Every size is within the store's 512 px copy,** so covers already in the store need no network after a switch, and a Grid
  resize never changes the decode size (D175): no 150 ms hold and no decode while resizing.
- **A switch changes the panel's decode size.** The 150 ms hold shows covers held at other sizes as stand-ins, then the plan
  reads the new size from the store, about 2.8 ms a cover on the serial lane. Measured in the sandbox at the P6-C tip (D195):
  Grid's covers in view after a switch were all drawn 0.16-0.2 s after the post when the store had them; when many groups'
  covers had never been fetched, 1-11 s. That was the host's fetches, not the lane: they ran 4 at a time, 0.3-4 s each over
  the share, and were 96-99% of the time, while the serial lane's reads and writes cost 22-56 ms a switch (D242,
  `code-reviews/2026-11-05-v2/grid-art-design.md`). From G2 8 go at once; the A/B is in `docs/DEVLOG.md`, 2026-11-17. A
  cover never fetched can't be on screen sooner than its own fetch, so a cold Grid can't meet 300 ms over the share; from
  the store it does.
- **Rows looks a group's cover up once a draw**, however many of its track rows show it, and never for an estimated group or
  an ungrouped playlist, which has no cells. One key per group in view (the design counted 2-3 a screen at 48 pt rows). At
  64 and 80 px the
  4,096-count budget binds before the bytes; at 96 px the bytes do, as above.
- **Grid looks a cover up only for a detected tile whose cover the draw meets.** An estimated tile is an outline and plans
  nothing. The design counted 16 tiles a screen in the sandbox panel and about 77 at full screen with medium tiles.
- **Grid's 48 MiB cap** (`kGridArtMaxBytes`, 48 × 1024 × 1024 bytes, D175). The wanted groups are those in view and half a
  screen each way, detected only, as many as keep `pixels² × 4` bytes each within the cap: 122 covers at 320 px (medium at 2x),
  78 at 400 px, 218 at 240 px. What's in view comes first and is always wanted. The room left over goes to the overscan,
  the larger half below the view and the rest above, and what one side can't use goes to the other. The design estimated
  full screen with a whole screen of overscan at about 89-94 MB of the shared 128 MB, hence half a screen and the cap.
- **Over the cap** (D193): when what's in view alone is over 48 MiB, all of it is still wanted, and the overscan is dropped:
  the wanted bytes are then the view's own, over the cap, rather than placeholders on screen. Large tiles on a 6K panel at 2x
  are 104 tiles, 66.6 MB. `GridLayoutTests` holds both cases; the styles trial logs each Grid step's `grid_wanted_bytes`, at
  most 14.1 MiB in the sandbox panel (D195).
- **Grid's open group** draws no cover (D174): its rows are List's rows with no group column.

## Rules worth knowing

- **Nothing is planned until a scroll restore has run**, as the view isn't where it will be and that art
  isn't what's wanted (`PlaylistViewportSession::restorePending`). So every way out of the session's
  `performRestore` asks for a plan and a redraw, through `PanelHooks::restoreEnded`. A new place that clears
  `m_restoreRef` has to as well. A path that has its layout restores inline, so on
  a switch the plan is made before the first draw, at the right rows, with no second run. Only a panel with
  no window yet has one, for its real frame: it sets the marker again, and a draw in between asks for nothing
  new. So a cold start's plan comes from that second run.
- **A draw can find a key that's neither held nor wanted**: a retry that's now due, an evicted image, a
  track swapped under the same number. That marks the plan stale and hops to make a new one. The hop
  doesn't draw, so it can't loop. It's also how the "try again after 60 s, on the next draw" rule of
  `ArtNegatives` still works with a plan that hasn't changed. A size still holding doesn't do this, as it isn't asking yet.
- **A key that leaves every panel's lists:** not started, it's just gone, and nothing is recorded. Started, it runs to its
  end, as what it finds is kept for next time. A panel that wants it again while it runs waits for that one.
- **An abort isn't "no image"**: it goes out only at quit and on a clear. `answerGivenAbort` turns any answer but an image
  into `Aborted` once it has, whatever exception the host happened to throw, and nothing's recorded for that. An
  `exception_aborted` with no abort sent is the host's own, and counts as an error, with its 60 s wait. As an abort it would
  leave no trace, and the next draw would start the key again, and again.
- **A switch withdraws the plan**, so the old playlist's keys that haven't started stop, even if a restore holds off the
  next plan for a while.
- **Closing a panel removes its keys.** What's running runs on.
- **Only main touches the queue, the budget, the image store and the negatives.** There's no lock. Only the lane touches
  the store, `m_checked`, `m_coversRead`, `m_seenThisSession` and `m_rechecksWaiting`.

## When a track changes

`on_changed_sorted` reports a tag edit, and also the host reading a track for the first time, which can't
be told apart from it. `+tracksDidChange:` takes it from there, on the lane, with the list in a `GateHeld`.

- **What counts.** `fromhook` false: with it true the file is as it was, and only what a title formats to has
  changed. At most 2,000 tracks: a longer change is skipped, and the next launch's recheck catches it.
- **Which tracks count.** Those whose cover is in `m_coversRead`, as every cover read or fetched this session is. A cover held
  in memory isn't read again, so `m_checked` can't say: a mount empties it, and a read with the queue full never gets in it.
  One not read yet will be rechecked at its first read anyway. Only a group's first track is ever asked about, so editing
  another track in the album changes nothing here.
- **What happens.** A recheck: the host is asked in the background, and the same bytes end there, so a first read costs one
  fetch and shows nothing. `art_stale` marks it. A change has 64 places behind the 64 a read can fill, so a backlog doesn't
  cost it its turn. Past those, it waits for the next launch, as a longer change does. A mount doesn't lose it: see "A mount"
  in `docs/ART_STORE.md`.
- **Other bytes.** The lane writes the row. On main, every size held goes out of date in `ArtBudget` and stays on screen, as
  a stand-in for its own new image, and what's known about missing art goes. A draw finds the key neither up to date nor
  wanted, which makes a new plan as for an evicted image, and the plan's read gets the row just written, or, with the disk
  refusing, gets no row, and a load brings the image. So only what's in
  view is decoded at once, what's near it goes with the next plan, and a cover nobody's showing costs nothing. No panel, no
  decode.
- **No art now, or an error.** `docs/ART_STORE.md` has the table. An image stays until a not-found in another launch. A wrong
  "no art" costing a good cover is the risk that matters, and answers with no image that take under 2 ms aren't explained yet.
- **A load out at the change** lands what it read. The recheck waits for running loads, and has the last word.
- **What this can't see.** A change with no event: a sidecar replaced in Finder, say. A new launch's recheck gets that.

## Quit

`stopLoadsForHostShutdown` drops what's queued, loads and rechecks, empties the queue, and aborts everything out, off main.
Each load's abort lives with its track in a `GateHeld`, owned by the worker's task. Main has only a weak
pointer, so no hop to main holds a place in the gate. The task doing the aborts holds strong ones, so
on_quit's wait covers it. A task on the lane returns at once on the flag, which gives up its ticket.

## Album colors (P13 S1, experimental)

With the option on, each decoded cover carries the wash its group is tinted with (`src/Core/ArtWashImage.h`):
- **Where it's worked out.** In `artDecode` (`ArtImage.mm`), the one producer for a store hit and a miss, off main, after the
  resize: `ArtPalette.h` (a copy of Album Art's unit) samples the decoded pixels at 32 x 32 in sRGB. A valid palette's dark and
  light washes ride on the NSImage as an associated object, attached before the image is handed over; no pixel changes. A hit
  and a miss decode the same bytes, so they get the same colour; a stand-in carries its own decode's.
- **Only while it's on.** `washWanted()` is one relaxed atomic, which the cache sets from the stored key when it's made,
  and again from the stored key on every `SimPlaylistSettingsChanged` it observes itself. Not through a panel: the cache
  can exist with no panel (the Preferences page's size readout makes it), and a panel made after the change sees no
  change, so a flag set only by panels stayed off for the session. Off, a decode pays that one load. The change that
  turns it on clears the memory cache once (`followWashWanted` says so; `clearCache`: memory, what's on its way and the
  known-missing covers; the store stays), so covers come back from the store with washes after a moment on
  placeholders. Off again leaves the washes on the images, undrawn.
- **Grid's open block.** Its wash comes from the open group's cover, which deep in a long block no tile row in view
  would plan for. With the option on, `GridLayout::artGroupWindow` (`openCover`) puts the open group in view while its
  block meets the view, and in the wanted run while the block meets the overscan; else every block draw found the cover
  unwanted and marked the plan stale for a rebuild that changed nothing.
- **Its lifetime is the image's.** Budget evictions, clears and recheck invalidations need nothing of their own, and the view
  asks the data source for nothing new: `washOf` on the cover it already looked up.
- **What a cover's arrival redraws.** While washes are drawn, List and Rows redraw the visible rect and mark all of the full
  width outside it (`outsideViewUpTo` in `ArtColumnMarks.h`), so a group's wash appears with its cover: above and below the
  view, as Grid always has, and in a List scrolled sideways the rows in view left and right of it, as the column's marks
  have them. With the option off, the art column as before.
- **Probe runs.** `pin_settings` pins `album_colors` to 0 unless a plan gives it, so a daily profile with the option on can't
  wash the shots ("Plan file" in `docs/OPEN_PATH_PROBE.md`).

## What it costs

- **A load can't be stopped once it's started** (D64). It keeps its slot until it's back, so a fast flick over a slow mount can
  delay the first sight of what's in view. Once its key has left the view it counts as background, as overscan does, and with 4
  or more background no overscan starts; its slot is one of the 8 all the same. After a far flick up to 8 such loads can still fill every slot,
  for up to one fetch: the same kind of wait as with 4 slots, and twice as many start once they're back. Store hits don't use a
  slot. The flick trial shows how much.
- **Overscan is real network reads** the first time: up to two more screens of covers, last in line, and never more than 4
  at a time, as before G2. Nothing here keeps them away from playback on a slow route, and that hasn't been checked. After
  that they're store reads.
- **A recheck is a network read**, once a cover per session, for what's been read from the store. One at a time, after
  any load. Nothing here keeps it from waking a NAS, and that hasn't been checked.
- **A change of size is store reads**, for every cover in view and near it, once the size has held. What's held at
  another size is what shows until then, so it doesn't blink. On the way down it's memory the read saves, and the read isn't
  skipped: if a larger size could stay, what a shot shows would depend on what came before it.
- **Overscan leaves the next view room** (G2, D242). It starts only once everything in view has, and never holds more
  than 4 of the 8 slots, so a switch or a scroll while only overscan runs has at least 4 free for its keys in view. Before
  G2 overscan could hold all four slots, and the new view's keys waited for up to the rest of a load (`docs/DEVLOG.md`,
  2026-11-06, the choice that was open then). Up to 8 at once is also up to 8 host calls at quit: see "Quit" in
  `docs/ART_STORE.md`.

## Estimated groups

An estimated group (`GroupLayout.h`, S17) has no real first track, so a plan skips it, as it would otherwise load art for
whichever track happens to be at that number. The view gives its data source only the detected part of what's in reach
(`-detectedPartOfGroupRange:`). That part is empty at the nearest detected end, not at `NSIntersectionRange`'s `{0, 0}`, as
the plan's walk goes from the end of what's in view to the end of the overscan. A draw skips such a group in the art loop,
so no look-up and no placeholder. `artPlaceForGroup` isn't asked. `ArtColumnMarks` reads no groups: what's marked is the
column, with or without covers in it. The probe's art rects leave them out, so a blank band isn't a cover waiting.

A window's real groups go by the same rules, from S18 on: the plan reads what's committed, and a cover in memory or the store
answers by key whichever layout asked. The whole list's landing moves the layout generation, so the next draw plans again,
with the same keys in view and more overscan, and nothing in view is withdrawn. The flick and return trials run after a revisit that has
settled, so they only ever see a full layout, and a miss's art is what `--matrix miss` reads. Read through by hand: neither
trial's art rects or places depend on a group being real, as `probeEachArtRectInView:` gives detected groups only.
