# NSView visibleRect isn't limited to the view's bounds (clipsToBounds NO)

**Last Updated:** 2026-12-17 (SimPlaylist 2.1, the review of U2's Cmd+F and Show in Browser)

## The rule

To ask "can the user see any of this view", intersect `visibleRect` with `bounds`:

```objc
bool viewHasVisibleArea(NSView *view) {
    return !NSIsEmptyRect(NSIntersectionRect(view.bounds, view.visibleRect));
}
```

Combine it with `view.window.isVisible` and `!view.isHiddenOrHasHiddenAncestor`; `visibleRect` doesn't look at hidden
flags, window visibility or overlapping windows.

## What it looked like

For a view with `clipsToBounds = NO`, `visibleRect` is the area the ancestors leave visible, in the view's coordinates,
**not** clipped to the view's own bounds. `NO` is the default for views built against the macOS 14 SDK or later; measured
on macOS 27.2, where setting `clipsToBounds = YES` on the same view gives {0, 0, 200, 100} (and empty at height 0). Older
releases weren't tried. Measured with a borderless 400x300 window, a 400x300 page and a 200x100 view in it:

| Case | `visibleRect` | `bounds` ∩ `visibleRect` |
|---|---|---|
| The view as it is | {0, 0, 400, 300} | {0, 0, 200, 100} |
| Its height set to 0 (a pane dragged shut) | {0, 0, 400, 300} | empty |
| Moved to x = 500, out of the window | {-500, 0, 400, 300} | empty |
| Outside a parent with `clipsToBounds = YES` | | empty |
| Outside a parent with `clipsToBounds = NO` | | {0, 0, 200, 100}: it does draw there |
| A row scrolled out of an `NSScrollView`'s clip view | | empty |
| Not in any window | a huge rect | (don't ask: check `view.window` first) |

So `NSIsEmptyRect(view.visibleRect)` alone never fires for a collapsed or moved-away view. SimPlaylist's Cmd+F registry
(`src/UI/SimPlaylistMenuSearch.h`) and its Browser panel check (`isVisibleBrowserPanel`) use the intersection; their
unit tests (`SimPlaylistMenuSearchTests.mm`) cover the collapsed and the clipped cases.

## Drawing code

Code that takes a row range from `visibleRect` (a document view in a scroll view) gets the clip view's area, which
reaches past a short document's bounds: measured, a 300x50 document in a 300x200 scroll view reports {0, 0, 300, 200}.
Clamp the range to the row count, or intersect with `bounds` there too. (SimPlaylistView's uses weren't audited for this.)
