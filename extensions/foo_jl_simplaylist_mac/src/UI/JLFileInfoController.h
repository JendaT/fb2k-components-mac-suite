//
//  JLFileInfoController.h
//  foo_simplaylist_mac
//
//  The jl_fileinfo element (display-profiles design B, the File Info panel): every tag, the technical info and the
//  location of one track, in any layout (Integration/FileInfoElement.mm) and later as a JL Shell inspector tab (B.6).
//
//  Which track (B.2): the active playlist's focus track when it is selected, else the first selected; with nothing selected
//  the playing track; else "No track selected or playing". The caption says which: "Selected", "Selected: 3 of 12",
//  "Playing". The panel only reads the selection: it never acquires a ui_selection_holder and never changes what is
//  selected.
//
//  Updates (B.5): the selection, the focus, a new track or a stop, and a metadb change of the track shown (not a display
//  hook's) each mark the panel and queue one pass on the main queue; whatever comes before it runs is that one pass. A pass
//  whose track is the one shown and whose info hasn't changed only sets the caption. While the view is hidden (a JL Shell
//  tab not selected, or no window) a pass only marks the panel, and the next show runs it.
//
//  Its look: SimPlaylist's background by panelBackground (jl_host=shell leaves the shell's card showing; the Glass
//  background setting blurs), the row font of display_size; both follow Preferences. It reads glass_background and
//  display_size and writes no key. Layout keys other than jl_host and jl_chrome are ignored.
//
//  SDK-free header; the .mm is the SDK side.
//

#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

@class JLFileInfoView;

@interface JLFileInfoController : NSViewController

// params: the layout's, as foobar2000 hands them (core/simplaylist/PanelHostParams.h: jl_host, jl_chrome).
- (instancetype)initWithParameters:(nullable NSDictionary *)params NS_DESIGNATED_INITIALIZER;
- (instancetype)initWithNibName:(nullable NSNibName)nibNameOrNil
                         bundle:(nullable NSBundle *)nibBundleOrNil NS_UNAVAILABLE;
- (instancetype)initWithCoder:(NSCoder *)coder NS_UNAVAILABLE;

@property (nonatomic, readonly) JLFileInfoView *infoView;

#if SIMPLAYLIST_PROBE
// The probe's view of the panel (the fileinfo trial): source (selection, playing, none), index, count, the rows shown per
// section (meta, info, loc), the facts' raw counts (meta_fields, info_fields), loaded, path_ok (Show in Finder enabled),
// caption, and its counters: events, passes, renders (passes that rebuilt the text), queued and dirty.
- (NSDictionary *)probeState;
// The track shown, as its metadb_handle's address, for the probe to compare; NULL for none.
- (const void *_Nullable)probeShownTrack;
#endif

@end

NS_ASSUME_NONNULL_END
