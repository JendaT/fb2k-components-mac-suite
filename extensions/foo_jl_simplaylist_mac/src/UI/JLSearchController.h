//
//  JLSearchController.h
//  foo_simplaylist_mac
//
//  The jl_search element (unified-search design 2.3, 3.2, 3.3; U2-1): a search field, a strip with one line per source,
//  and below them an embedded SimPlaylist panel bound to the Browser (jl_browser=embedded, the default), in a vertical
//  stack: the field at its own height, the strip at its content's, the Browser the rest. The root has no intrinsic
//  size, hugs at 1 and holds its children by frames alone, so nothing inside sizes the element (S19).
//
//  - Typing reads: each change goes to the element's source-host session (Integration/SourceHost.h), opened at the first
//    character typed, and the strip shows the lines the host words. In Preview, the default search mode, it only reads.
//  - Instant (S43, K2; search_mode 1): the Browser fills as the user types. It applies while Browsing is on, a Browser
//    panel is visible, the marked source is Local's and its exact track total is at most 15,000
//    (core/simplaylist/SearchElementPolicy.h's instantApplies); otherwise the element is as in Preview, and over that ceiling the
//    marked line ends in "↵ to show" and the results come once the typing pauses. While the focus is in the result rows
//    it waits, as a row selected marks its source. While it applies the results never cover the Browser. A settle comes 300 ms after
//    the last edit, from 2 characters: the marked source's tracks shown by Return's key and hold (a held key writes
//    nothing), the focus left in the field, no notice. None while an input method composes; the commit asks for it.
//    Down and Return run a pending one now and wait for a running one; Down's focus goes to the Browser as it lands only
//    while the field still has it, and at once while the source isn't ready. The user acting in a panel showing the
//    Browser (a click, a key, the focus moved there) cancels a pending settle and drops a running one's write.
//    A text whose settle or Show came is not shown again without an edit or another source marked.
//  - Return with text: while Browsing is off the strip shows Browsing's prompt (design 3.2, U2-2) and nothing is resolved
//    or written; its [Turn On Browsing] writes jl.browsing.enabled = 1 alone, as Preferences' checkbox does, and once the
//    router has applied it the same Return goes on, if the field still holds its text; [Not Now] clears the prompt.
//    Otherwise the host resolves the marked source's full result and shows it in the Browser (PlayRouterService's
//    showFound), every match (no cap since W18b, D455), and focus moves to the embedded Browser at its first row. No
//    matches or a failure are said on the strip. Return on an empty field does nothing. While the Browser still holds that
//    Show (S43), Return, Show all or the same row's Show again writes nothing: the results are dismissed and the Browser
//    takes focus where its focus is, or at its first row when it has none.
//  - Back to the results (S43): Backspace in the embedded Browser, or in another Browser panel of the window, while the
//    Browser holds this element's Show. The results cover again, the Browser untouched, and the focus goes to the row the
//    Show came from, or to the field, the caret at its end: after Return or Show all, after an edit, or with the row gone.
//    The key's repeats are swallowed until it is let go.
//  - Go to the album or artist (S43, K6): a link or a Go to item in any panel shows that album's or artist's tracks in the
//    Browser through the element the registry picks (SimPlaylistMenuSearch.h's navigationOwner), as a container row's Show
//    over all of Local whatever the split, with the Browser's focus on the track it came from and the focus on screen in
//    the embedded Browser, or left in a clicked panel that shows the Browser. The field, its text and its results stay;
//    Back goes to the field. With no Browser panel on screen the shell is asked for the element's page before anything is
//    written. Nothing found beeps.
//  - Esc clears the text; on an empty field it focuses the embedded Browser.
//  - The results (U3-1 P3, JLSearchResultsView): while the field holds text whose results weren't dismissed, the focus
//    is in the field or the rows and there is something to show (core/simplaylist/SearchElementPolicy.h's resultsShown; never while
//    Instant fills the Browser), they
//    cover the embedded Browser: its root at alpha 0 (never hidden, so the status pill and S21 see it as before, D8)
//    and out of the accessibility tree, the results above it with its frame. With jl_browser=none they show under the
//    strip. Every Return outcome dismisses its text (D6; Browsing's prompt isn't one); an edit that changes the text
//    brings them back. Focus moves are learned from the field and the rows and read again a hop later (M3). The
//    session's changes are coalesced into one refresh a main-queue pass.
//  - Down in the field: into the first usable row while the results show (none yet: the field keeps focus), else the
//    embedded Browser. In the rows, Up on the first and Esc go back to the field, text kept; selecting a row marks its
//    source, as does a click on a source's line in the strip or its header in the results.
//  - The rows' verbs (U3-1 P4, core/simplaylist/SearchRowVerbs.h, through the session's verbPlan and rowVerb): Return, Shift+Return
//    and a double-click on a track play its section's loaded rows from it into Now Playing, Option+Return shows them in
//    the Browser, Q queues the track; on an album or artist Return and Option+Return show its tracks in the Browser, Q
//    queues them; Show all is Return in the field for its source. A Show ends as Return's does (focus to the Browser at
//    its first row, the results uncovered, or the notice when no panel shows the Browser); Play and Queue leave focus
//    and the cover as they are. Nothing to do beeps. With Browsing off any verb shows the prompt, and [Turn On Browsing]
//    replays it once Browsing is on, if the text and the row are the same.
//  - Cmd+Shift+F anywhere in its window while it shows there focuses the field with the text selected (design S37, H5;
//    SimPlaylistMenuSearch.h's registry, Integration/SearchPageShortcut.h). Cmd+F in the field or the result rows
//    selects the field's text (U3-1 D15); in the embedded Browser it finds in that playlist, as in any panel (H4).
//  - jl_browser=none: no embedded panel. A Show with no visible Browser panel in the process says so, with
//    [Copy Browser Panel Line].
//  - The strip's List, Rows and Grid icons (display-profiles design A.5, H6) light the search view's style and a click
//    stores another in search_display_style, or in radio_display_style while the Browser holds a radio (S50); they follow
//    SettingsChanged. Hidden when the layout pins jl_style. Shown with
//    jl_browser=none too: the style is the search view's wherever it shows.
//  - The strip's right-click menu, anywhere on it (S43, K5; U3-1 P6, D17): the search mode, "Preview while typing" or
//    "Fill the Browser as you type", and "Split Local Results (Test)", checked while search_split_local is 1, a test
//    setting off by default. Preferences has the same two; either place stores through SimPlaylistSettingsLoader.h, which
//    posts SettingsChanged. On a change of the split the element opens a new session with the value and gives it the
//    field's text before the old one closes, so Local's corpus stays; Local then lists as Library and Elsewhere, or as
//    Local again.
//
//  The embedded panel gets its own instantiate mark, so the probe counts it as a panel. SDK-free header; the .mm is the
//  SDK side.
//

#import <Cocoa/Cocoa.h>

#if SIMPLAYLIST_PROBE
#include "simplaylist/SearchSession.h"
#include "../Core/CoreNames.h"

#include <string>
#include <vector>
#endif

NS_ASSUME_NONNULL_BEGIN

@class JLSearchBar;
@class JLSearchResultsView;
@class JLSearchStripView;
@class SimPlaylistController;

#if SIMPLAYLIST_PROBE
// U3-2 P3: the results as they are on screen: each line of the layout, its row's id ("" for none; never logged) and its
// frame in window coordinates, so a strip that grows, a notice or a scroll moves it as the user sees it. Beside them
// whether the results show, where the rows are scrolled to and the strip's height.
struct JLSearchProbeRows {
    struct Line {
        SearchSession::LayoutItem item;
        std::string rowId;
        NSRect frame;
    };
    std::vector<Line> lines;
    bool shown = false;
    NSPoint clipOrigin = NSZeroPoint;
    CGFloat stripHeight = 0;
};
#endif

@interface JLSearchController : NSViewController

// params: the layout's, as foobar2000 hands them (core/simplaylist/SearchHostParams.h).
- (instancetype)initWithParameters:(nullable NSDictionary *)params NS_DESIGNATED_INITIALIZER;
- (instancetype)initWithNibName:(nullable NSNibName)nibNameOrNil
                         bundle:(nullable NSBundle *)nibBundleOrNil NS_UNAVAILABLE;
- (instancetype)initWithCoder:(NSCoder *)coder NS_UNAVAILABLE;

@property (nonatomic, readonly) JLSearchBar *searchBar;
@property (nonatomic, readonly) JLSearchStripView *strip;
// The embedded Browser panel; nil for jl_browser=none.
@property (nonatomic, readonly, nullable) SimPlaylistController *browserController;
// The result sections (U3-1), and whether they show now (covering the embedded Browser, when there is one).
@property (nonatomic, readonly) JLSearchResultsView *resultsView;
@property (nonatomic, readonly) BOOL resultsCover;

// The field takes focus with its text selected.
- (void)focusField;

#if SIMPLAYLIST_PROBE
// The probe's view of the element: its parameters' describe line, whether a Show's resolve is running.
- (NSString *)probeHostParams;
- (BOOL)probeShowing;
// U3-1 P4: the row at a results index: its id ("" for none; never logged), and how many rows of its kind its source
// holds (the rows a track's Play or Show takes; 0 for none).
- (NSString *)probeRowIdAt:(NSInteger)index;
- (NSInteger)probeHeldRowsAt:(NSInteger)index;
// U3-1 P5: a row's playable location and its subsong ("" and 0 for a container or none; never logged).
- (NSString *)probeRowLocationAt:(NSInteger)index subsong:(uint32_t *)subsong;
// K4: whether a row's drag carries the host's stats of the track's file (HostFileStats::known); NO for none.
- (BOOL)probeDragStatsKnownAt:(NSInteger)index;
// S43: how many Delete repeats the key monitor has swallowed.
- (NSUInteger)probeDeleteRepeatsSwallowed;
// S43 (K2): the settle's phase (InstantSettle::Phase's number) and whether one is owed to the end of a composition; how
// often the results came to show, however briefly; the Browser input counted; when the last settle's resolve was asked for
// and when its outcome came (CLOCK_UPTIME_RAW, 0 before the first). The block is called as a settle's resolve has begun.
- (NSInteger)probeSettlePhase;
- (BOOL)probeSettleOwed;
- (NSUInteger)probeCovers;
- (uint64_t)probeBrowserInputs;
- (uint64_t)probeSettleRanNs;
- (uint64_t)probeSettleLandedNs;
@property (nonatomic, copy, nullable) dispatch_block_t probeSettleRuns;
// S43 (K6): whether a navigation's outcome is awaited. The block is called as a navigation's resolve has begun.
- (BOOL)probeNavigating;
@property (nonatomic, copy, nullable) dispatch_block_t probeNavigationRuns;
// U3-1 P6 review: every element's refreshes since launch, their count and time on main (the busy watch's attribution).
+ (uint64_t)probeRefreshCount;
+ (uint64_t)probeRefreshTotalNs;
// U3-2 P3: the results' lines now, and a block called after every refresh of the element, its time in none of the two above.
- (JLSearchProbeRows)probeRows;
@property (nonatomic, copy, nullable) dispatch_block_t probeRefresh;
#endif

@end

NS_ASSUME_NONNULL_END
