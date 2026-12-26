//
//  JLSearchController.h
//  foo_simplaylist_mac
//
//  The jl_search element's views and what they need of AppKit; what the element does, and its rules, are
//  core/simplaylist/SearchElementModel.h's. The controller makes the field, the strip, the results and the embedded
//  Browser, hands their events to the model, and does what the model asks of them.
//
//  - The root has no intrinsic size, hugs at 1 and holds its children by frames alone (core/simplaylist/SearchElementLayout.h),
//    so nothing inside sizes the element (S19).
//  - The results lie above the embedded Browser with its frame. While they show, its root is at alpha 0 (never hidden, so
//    the status pill and S21 see it as before, D8) and out of the accessibility tree.
//  - Cmd+Shift+F anywhere in its window while it shows there focuses the field with the text selected (design S37, H5;
//    SimPlaylistMenuSearch.h's registry, Integration/SearchPageShortcut.h). Cmd+F in the field or the result rows
//    selects the field's text (U3-1 D15); in the embedded Browser it finds in that playlist, as in any panel (H4).
//  - Its settings follow SettingsChanged.
//
//  The embedded panel gets its own instantiate mark, so the probe counts it as a panel. SDK-free header; the .mm is the
//  SDK side.
//

#import <Cocoa/Cocoa.h>

#import "SimPlaylistPanels.h"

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
@property (nonatomic, readonly, nullable) SimPlaylistPanelViewController *browserController;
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
