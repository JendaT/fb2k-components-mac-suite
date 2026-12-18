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
//  - Return with text: while Browsing is off the strip shows Browsing's prompt (design 3.2, U2-2) and nothing is resolved
//    or written; its [Turn On Browsing] writes jl.browsing.enabled = 1 alone, as Preferences' checkbox does, and once the
//    router has applied it the same Return goes on, if the field still holds its text; [Not Now] clears the prompt.
//    Otherwise the host resolves the marked source's full result and shows it in the Browser (PlayRouterService's
//    showFound), every match (no cap since W18b, D455), and focus moves to the embedded Browser at its first row. No
//    matches or a failure are said on the strip. Return on an empty field does nothing.
//  - Esc clears the text; on an empty field, and Down at any time, it focuses the embedded Browser.
//  - Cmd+Shift+F anywhere in its window while it shows there focuses the field with the text selected (design S37, H5;
//    SimPlaylistMenuSearch.h's registry, Integration/SearchPageShortcut.h). Cmd+F in the field selects its text; in the
//    embedded Browser it finds in that playlist, as in any panel (H4).
//  - jl_browser=none: no embedded panel. A Show with no visible Browser panel in the process says so, with
//    [Copy Browser Panel Line].
//  - The strip's List, Rows and Grid icons (display-profiles design A.5, H6) light the search view's style and a click
//    stores another in search_display_style; they follow SettingsChanged. Hidden when the layout pins jl_style. Shown with
//    jl_browser=none too: the style is the search view's wherever it shows.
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
