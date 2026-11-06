# Album art loading

How a cover gets from the track to the screen. Code: `Core/AlbumArtCache.mm`, `Core/ArtRequestQueue.h`,
`Core/ArtBudget.h`, `Core/ArtBucket.h`, `Core/ArtNegatives.h`, and the Album Art part of
`UI/SimPlaylistController.mm`.

## The flow

1. **The view says what it needs.** Every draw, before any art is looked up, it passes the groups in
   `visibleRect`, and those plus one screen each way, to `-prepareArtForGroupRange:`. Not the dirty rect,
   which on a scroll is only the newly exposed strip.
2. **The panel makes a plan** when that changes: the playlist, the layout generation (every
   `-reloadData`), the decode size, the two ranges, or the cache's generation (a mount or a clear). Otherwise
   it returns at once, and that's what most draws cost. The plan leaves out what's in memory and up to date,
   and what's known to have none.
3. **The queue merges the panels' plans.** The art cache is one per process, so each panel has its own
   lists. Everything in view starts before anything that's only near the view, and each panel's keys start
   in its own order, panels taking turns. Up to 4 run.
4. **A draw only looks up.** Image at the panel's size, or the same cover at another size, or nil if
   there's none, or the placeholder while it's coming.
5. **An answer goes out to every panel** as `SimPlaylistArtChangedNotification`, image or not, by the track's
   path. A panel showing that cover at any size redraws within 16 ms, in common modes so it works while the
   scroll knob is held. A redraw is a full `setNeedsDisplay:`, not the group column's rect: a column rect
   wouldn't be `draw_full_visible`, which is how the report finds Visible art.

## Sizes

A panel draws its covers at one size, so a cover is decoded to that size and no larger. `-artBucket` on the
view gives it: the configured art size in points, with inline style's whole rows and the 32 pt floor, at the
window's backing scale, rounded up to one of `kArtBuckets` in `ArtBucket.h`. At the default 64 pt at 2x it's
128 px and 64 KB, against 512 px and 1 MB before.

Each side is capped on its own: a 1500 x 750 cover at 128 is 128 x 128, and a 300 x 100 one is 128 x 100. A
draw stretches every cover to a square, so this doesn't change its shape on screen, and it never blows the
short side up. These images aren't for anything that keeps a cover's shape.

- **The key is `<path>#<bucket>`.** Images, wanted keys and running loads go by it. Two panels on displays of
  different scale load one cover twice, and a load one of them gives up doesn't touch the other's.
- **What's missing goes by the path.** A track with no art has none at any size, and a retry waits for all of
  them. So a plan and a draw ask `-hasNoImageForPath:`, and an answer is announced by path.
- **Another size stands in** while the panel's own comes, larger ones first, or if it can't come: with the
  volume away, a cover held at another size stays up rather than going blank. Lookups for a stand-in cost about
  240 ns a group, as measured with all eight sizes missing.
- **The size changes** with Album Art Size, with Header Style and Display Size (inline sizes to rows), and with
  the window's display (`-viewDidChangeBackingProperties`). Each ends in a draw, and a draw asks first, so that's
  all it takes.
- **Sizes left behind** age out of the budget. Nothing removes them early, because another panel may be using
  them.

## Rules worth knowing

- **Nothing is planned until a scroll restore has run**, as the view isn't where it will be and that art
  isn't what's wanted. So every way out of `-performScrollRestore` asks for a plan and a redraw. A new
  place that clears `_scrollRestoreRef` has to as well.
- **A draw can find a key that's neither held nor wanted**: a retry that's now due, an evicted image, a
  track swapped under the same number. That marks the plan stale and hops to make a new one. The hop
  doesn't draw, so it can't loop. It's also how the "try again after 60 s, on the next draw" rule of
  `ArtNegatives` still works with a plan that hasn't changed.
- **A key that leaves every panel's lists:** not started, it's just gone, and nothing is recorded. Started,
  its abort goes out, off main because `abort()` runs other code's notifications. If a panel wants it again
  first, the abort can't be recalled: the load comes back aborted and starts over.
- **An abort isn't "no image"**: `answerGivenAbort` turns any answer but an image into `Aborted` once the
  abort has gone out, whatever exception the host happened to throw, and `ArtNegatives` records nothing
  for that. Otherwise a load cut short during its reachability check would look like a volume that's away.
- **A switch withdraws the plan**, so the old playlist's loads stop, even if a restore holds off the next
  plan for a while.
- **Closing a panel removes its keys**, and a load another panel wants keeps running.
- **Only main touches the queue, the budget, the image store and the negatives.** There's no lock.

## When a track changes

`on_changed_sorted` reports a tag edit, and also the host reading a track for the first time, which can't
be told apart from it. `+tracksDidChange:` takes it from there, a hop later on main.

- **What counts.** `fromhook` false: with it true the file is as it was, and only what a title formats to has
  changed. At most 2,000 tracks: a longer change is skipped, and what's in memory stays until it's evicted or
  the next launch.
- **Which tracks count.** Those the cache holds an image for at any size, knows something about missing art
  for, or has a load out for. For the rest it's only the lookup: 2,000 tracks take about 1 ms. Only a group's
  first track is ever asked about, so editing another track in the album changes nothing here.
- **What's held stays on screen.** `ArtBudget` marks it out of date. A draw still shows it, as a stand-in for
  its own new image, and finds its key neither up to date nor wanted, which makes a new plan as for an evicted
  image. A plan asks for a key out of date as for one that isn't held. So only what's in view goes back to the
  host at once, what's near the view goes with the next plan, and a track nobody's showing costs nothing until
  it's shown. No panel, no load.
- **What the new answer does to it.** An image replaces it. An error or a volume that's away leaves it up, and
  it's asked about again after the retry wait. An abort leaves it up and out of date. A believed not-found leaves
  it up too, and ends the reload with nothing recorded against the track: a wrong "no art" costing a good cover is
  the risk that matters, and answers with no image that take under 2 ms aren't explained yet. A negative goes by
  the path, so it would outlast this image: once that's evicted the track would stay blank, and no other size
  would load. A key that isn't held asks as usual, and its not-found counts as on a first load. So a cover taken
  out of the tags stays until it's evicted or the next launch, and the store's two-launch rule takes over from
  there.
- **A load out at the change doesn't land.** `RunningLoad.trackChanged` is its token. It gets its abort, keeps
  its slot until it's back, and comes back as an aborted load does, whatever it read, and whoever still wants
  the key gets a new load. A load whose hop reached main before the change's landed first, and went out of date
  with everything else held.
- **What's known about missing art goes**, so a cover that an edit embedded shows. A generation isn't moved,
  so what panels know about other tracks stands, and loads for them record their answers.
- **What a first read costs here.** A shown cover goes back to the host once, whether its art changed or not.
  The same bytes make the same pixels, so nothing shows.
- **What this can't see.** A change with no event: a sidecar replaced in Finder, say. A new launch gets that.

### Where the store comes in

The local art store's design has this on its lane, for keys in `_checked`, with a recheck that compares a hash.
None of that exists yet, so this is the same rule on main and in memory, with two places for the store to take
over:

- `+tracksDidChange:` already gives the list a hop of its own. That hop becomes the post to the lane, with the
  list in a `GateHeld`, and the walk becomes "for each key in `_checked`, queue a recheck".
- `-artIsOutOfDateForPath:tickets:` is what a recheck calls when the hash differs: every size held goes out of
  date, and what's out loads again, from the row just written. On the same hash nothing is called, and that's
  what saves a first read its network load. A not-found goes by the decision table.

## Quit

`stopLoadsForHostShutdown` cancels what's queued, empties the queue, and aborts everything out, off main.
Each load's abort lives with its track in a `GateHeld`, owned by the worker's block. Main has only a weak
pointer, so no hop to main holds a place in the gate. The block doing the aborts holds strong ones, so
on_quit's wait covers it.

## What it costs

- **An abort can't cut a kernel wait.** A load stuck in a read keeps its slot until the read returns, so a
  fast flick over a slow mount can delay what's in view. The flick trial shows how much.
- **Overscan is real network reads**: up to two more screens of covers, last in line. Nothing here keeps
  them away from playback on a slow route, and that hasn't been checked.
- **A change of size is network reads.** Every cover in view and near it loads again when the size crosses a
  bucket, up to six times in one drag of the Album Art Size slider at 2x (96 to 768 px). The load before is
  aborted each time, and one that can't be cut keeps its slot. What's held at the old size is what shows until
  then, so it doesn't blink. On the way down it's memory the reload saves, and the reload isn't skipped: if a
  larger size could stay, what a shot shows would depend on what came before it.
- **Overscan can delay the next view.** Once what's in view has started it can hold all four slots, and
  none frees until its load is back, abort or not. Switching or scrolling while it runs makes the new
  view's keys beyond the free slots wait, each for up to the rest of a host call. No slot is kept back for
  keys in view, and that choice is still open. In a probe run this lands in the next trial's art rows:
  `docs/DEVLOG.md`, 2026-11-06.

## When estimated groups arrive

S17's estimated groups have no real first track. A plan has to skip them, as it would otherwise load art for
whichever track happens to be at that number.
