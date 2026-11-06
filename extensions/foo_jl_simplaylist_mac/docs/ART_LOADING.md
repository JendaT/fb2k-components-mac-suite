# Album art loading

How a cover gets from the track to the screen. Code: `Core/AlbumArtCache.mm`, `Core/ArtRequestQueue.h`,
`Core/ArtBudget.h`, `Core/ArtNegatives.h`, and the Album Art part of `UI/SimPlaylistController.mm`.

## The flow

1. **The view says what it needs.** Every draw, before any art is looked up, it passes the groups in
   `visibleRect`, and those plus one screen each way, to `-prepareArtForGroupRange:`. Not the dirty rect,
   which on a scroll is only the newly exposed strip.
2. **The panel makes a plan** when that changes: the playlist, the layout generation (every
   `-reloadData`), the two ranges, or the cache's generation (a mount or a clear). Otherwise it returns at
   once, and that's what most draws cost. The plan leaves out what's in memory or known to have none.
3. **The queue merges the panels' plans.** The art cache is one per process, so each panel has its own
   lists. Everything in view starts before anything that's only near the view, and each panel's keys start
   in its own order, panels taking turns. Up to 4 run.
4. **A draw only looks up.** Image, or nil if there's none, or the placeholder while it's coming.
5. **An answer goes out to every panel** as `SimPlaylistArtChangedNotification`, image or not. A panel
   showing that key redraws within 16 ms, in common modes so it works while the scroll knob is held. A
   redraw is a full `setNeedsDisplay:`, not the group column's rect: a column rect wouldn't be
   `draw_full_visible`, which is how the report finds Visible art.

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
- **Overscan can delay the next view.** Once what's in view has started it can hold all four slots, and
  none frees until its load is back, abort or not. Switching or scrolling while it runs makes the new
  view's keys beyond the free slots wait, each for up to the rest of a host call. No slot is kept back for
  keys in view, and that choice is still open. In a probe run this lands in the next trial's art rows:
  `docs/DEVLOG.md`, 2026-11-06.

## When estimated groups arrive

S17's estimated groups have no real first track. A plan has to skip them, as it would otherwise load art for
whichever track happens to be at that number.
