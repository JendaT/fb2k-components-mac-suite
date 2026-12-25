//
//  SimPlaylistController+Private.h
//  foo_simplaylist_mac
//
//  What the controller's OpenPathProbe category (SimPlaylistController+Probe.mm, compiled only by
//  Scripts/build_probe.sh) reads beyond SimPlaylistController.h: these ivars, and nothing else.
//  The rest of the controller's state stays in SimPlaylistController.mm's own class extension. The
//  display style category (SimPlaylistController+Styles.mm) reads the view through these too; the
//  state its live preview shares with the controller is SimPlaylistController+Styles.h's.
//
//  SDK-free, as SimPlaylistController.h is: check_sdk_free compiles it alone, plain and as the probe build. The
//  host is only forward-declared here; both .mm files include its header. The binding category
//  (SimPlaylistController+Binding.mm) sets the band and asks a role panel's target through these too, the header sort
//  category (SimPlaylistController+HeaderSort.mm, P9-7) keeps its mark here, and the status line's
//  (SimPlaylistController+Status.mm, p9s-design S5) its draw order and its pill, and the find category
//  (SimPlaylistController+Find.mm, H4) its bar and state, and the links category
//  (SimPlaylistController+Links.mm, K6) its count of the list's changes, and the tag edit category
//  (SimPlaylistController+TagEdit.mm, S47) its request and the edit it gave out.
//
//  Import order matters. SimPlaylistController.mm imports this before its own class extension, and clang lays a
//  later extension's ivars out first, so these come after the .mm's and are destroyed before them: the session goes
//  before the stores, the detector and the panel side it holds references to (BX2, docs/DEVLOG.md). The knob watcher
//  is here since BX1, as the probe's knob trial drives it.
//

#pragma once

#import "SimPlaylistController.h"
#include "simplaylist/ColumnSort.h"
#include "simplaylist/KindStyle.h"
#include "simplaylist/PanelHostParams.h"
#include "simplaylist/PlaylistFind.h"
#include "simplaylist/PlaylistRef.h"
#include "simplaylist/RoleBandText.h"
#include "simplaylist/RolePanelPlan.h"
#include "../Core/CoreNames.h"

#include <atomic>
#include <cstdint>
#include <memory>
#include <optional>
#include <string>

JL_COMPONENT_BEGIN(simplaylist)
class PlaylistViewportSession;
class RoleTarget;
JL_COMPONENT_END
namespace simplaylist {
class SdkPlaylistHost;
}  // namespace simplaylist

@class SimPlaylistColumnsController;
@class SimPlaylistFindBar;
@class SimPlaylistHeaderBar;
@class SimPlaylistKnobWatcher;
@class SimPlaylistRoleBand;
@class SimPlaylistRowProvider;
@class SimPlaylistStatusPill;
@class SimPlaylistTagEditRequest;
@class SimPlaylistTagEditToken;

@interface SimPlaylistController () {
    // The column list, the header bar's delegate, and row formatting.
    SimPlaylistColumnsController *_columnsController;
    // Stateless, and how every number in the controller is looked up. Shared with the commands. Made in
    // -initWithParameters:, never null after.
    std::shared_ptr<simplaylist::SdkPlaylistHost> _host;
    // The list on screen: which playlist, its groups, the work out for it and where its viewport lands. Made in
    // -initWithParameters:, never null after.
    std::unique_ptr<simplaylist::PlaylistViewportSession> _session;
    // The layout parameters, parsed once in -initWithParameters:. jl_host decides the background (-applyViewSettings), jl_chrome the column header (-layoutHeaderAndScrollView, headerAccent).
    simplaylist::PanelHostParams _hostParams;
    // The scroll view's live scroll and whether its knob is held (SimPlaylistPanelSide.h), which the session asks
    // through the panel side. Made in -initWithParameters:, after the session it tells, never nil after. The knob
    // trial's -probeSetKnobHeld: forwards to it.
    SimPlaylistKnobWatcher *_knobWatcher;
    // The storage of the properties of the same names, which SimPlaylistController.mm's class extension declares.
    SimPlaylistView *_playlistView;
    SimPlaylistHeaderBar *_headerBar;
    NSScrollView *_scrollView;
    SimPlaylistRowProvider *_rows;
    // The band above the column header (W7, D224): made in -loadView for a panel that shows a playlist by jl_bind=guid or
    // a role (W14), unless jl_chrome=none (core/simplaylist/PanelHostParams.h, showsBand), and never changed; nil for every other
    // panel, whose frames are as before. _bandState is what it says (-refreshBand), which the probe's "# panel" line names:
    // none until -refreshBand first sets it (BC-F), so a band never refreshed reads band=- there, never a state.
    SimPlaylistRoleBand *_band;
    std::optional<simplaylist::RoleBandState> _bandState;
    // A role panel's (jl_bind=role:browser, role:nowplaying, W14): its target, the router's playlist for the role
    // (core/simplaylist/PanelTargets.h), which the binding category invalidates; null for every other panel. Not owned: the
    // controller's _target holds it, set in -initWithParameters: and never changed. _panelRole is which role.
    simplaylist::RoleTarget *_roleTarget;
    simplaylist::PanelRole _panelRole;
    // What the panel last resolved for the playlist it shows (display-profiles design A.2, A.3; core/simplaylist/KindStyle.h): its
    // kind and the style its settings take over display_style, jl_style first. Set in -loadView, by -panelStoredSettings
    // and by an open's adopt (-adoptStyleForOpen:); the welcome sheet's rule and the probe's "# kind_style" read it.
    simplaylist::KindPin _kindPin;
    // The band's note after [Save] (W17): the new playlist's name, which the band says as "Saved as ..." until the timer
    // that _bandNoteSerial names clears it 3 s later; empty for none. A later Save's note takes its place and its timer.
    std::string _bandNote;
    unsigned _bandNoteSerial;
    // The panel's header sort (P9-7, P9-D14, N4): its mark while it still describes the list on screen, none for none.
    // Set by the header sort category after a sort's own flush, ended by what SimPlaylistController+HeaderSort.h names
    // (core/simplaylist/ColumnSort.h's SortMarkKeeper).
    simplaylist::SortMarkKeeper _sortMark;
    // The status line's (p9s-design S5, SimPlaylistController+Status.h): the panel's draw order, set at its view's first
    // draw from a process-wide counter, 0 before; and its status pill, made at the first line the host shows on it (D3),
    // nil before and in every panel while no provider has shown a line here.
    uint64_t _statusDrawOrder;
    SimPlaylistStatusPill *_statusPill;
    // Find in the playlist (H4, SimPlaylistController+Find.h): the bar while open, nil closed; its text, kept across
    // openings; the matcher and the matches; the playlist the last build read; the build in flight's cancel flag (null
    // for none) and the generation its result must carry; the debounced rebuild's serial; and whether the next index
    // brings the current match into view.
    SimPlaylistFindBar *_findBar;
    NSString *_findText;
    simplaylist::find::PlaylistFind _find;
    std::optional<simplaylist::PlaylistRef> _findBuiltFor;
    std::shared_ptr<std::atomic<bool>> _findCancel;
    uint64_t _findGeneration;
    uint64_t _findRebuildSerial;
    BOOL _findRevealOnReady;
    // The links' (K6, SimPlaylistController+Links.h): moves on with each open and each flush that moved the tracks of the
    // playlist on screen, after which an index no longer names the track that was clicked.
    uint64_t _linkListSerial;
    // Tag editing's (S47, SimPlaylistController+TagEdit.h): the request in flight, nil for none, with the serial its answer
    // must carry; and the last edit's state, which the edit owns. Both hold a track of the host's, let go of at quit.
    SimPlaylistTagEditRequest *_tagEditRequest;
    uint64_t _tagEditSerial;
    __weak SimPlaylistTagEditToken *_tagEditToken;
}

@end
