//
//  JLSearchController.h
//  foo_simplaylist_mac
//
//  The jl_search element (unified-search design 2.3, 3.2, 3.3; U2-1): a search field, a strip with one line per source,
//  and below them an embedded SimPlaylist panel bound to the Browser (jl_browser=embedded, the default), in a vertical
//  stack: the field at its own height, the strip at its content's, the Browser the rest. The root has no intrinsic
//  size, hugs at 1 and holds its children by frames alone, so nothing inside sizes the element (S19).
//
//  - Typing only reads: each change goes to the element's source-host session (Integration/SourceHost.h), opened at
//    the first character typed, and the strip shows the lines the host words.
//  - Return with text: while Browsing is off the strip reads "Browsing isn't available yet" and nothing is resolved;
//    otherwise the host resolves the marked source's full result and shows it in the Browser (PlayRouterService's
//    showFound), and focus moves to the embedded Browser at its first row. No matches, a failure or a cap (the first
//    50,000) are said on the strip. Return on an empty field does nothing.
//  - Esc clears the text; on an empty field, and Down at any time, it focuses the embedded Browser.
//  - jl_browser=none: no embedded panel. A Show with no visible Browser panel in the process says so, with
//    [Copy Browser Panel Line].
//
//  The embedded panel gets its own instantiate mark, so the probe counts it as a panel. SDK-free header; the .mm is the
//  SDK side.
//

#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

@class JLSearchBar;
@class JLSearchStripView;
@class SimPlaylistController;

@interface JLSearchController : NSViewController

// params: the layout's, as foobar2000 hands them (Core/SearchHostParams.h).
- (instancetype)initWithParameters:(nullable NSDictionary *)params NS_DESIGNATED_INITIALIZER;
- (instancetype)initWithNibName:(nullable NSNibName)nibNameOrNil
                         bundle:(nullable NSBundle *)nibBundleOrNil NS_UNAVAILABLE;
- (instancetype)initWithCoder:(NSCoder *)coder NS_UNAVAILABLE;

@property (nonatomic, readonly) JLSearchBar *searchBar;
@property (nonatomic, readonly) JLSearchStripView *strip;
// The embedded Browser panel; nil for jl_browser=none.
@property (nonatomic, readonly, nullable) SimPlaylistController *browserController;

// The field takes focus with its text selected.
- (void)focusField;

#if SIMPLAYLIST_PROBE
// The probe's view of the element: its parameters' describe line, whether a Show's resolve is running.
- (NSString *)probeHostParams;
- (BOOL)probeShowing;
#endif

@end

NS_ASSUME_NONNULL_END
