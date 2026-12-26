//
//  JLFileInfoController.h
//  foo_simplaylist_mac
//
//  The jl_fileinfo element (display-profiles design B, the File Info panel): every tag, the technical info and the
//  location of one track, in any layout (Integration/FileInfoElement.mm) and later as a JL Shell inspector tab (B.6).
//
//  Which track, and when the panel reads again: core/simplaylist/FileInfoPanel.h. The panel only reads the selection: it
//  never acquires a ui_selection_holder and never changes what is selected.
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
