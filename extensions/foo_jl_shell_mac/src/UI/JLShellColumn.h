//
//  JLShellColumn.h
//  foo_jl_shell
//
//  The content column (window mode, P11-10): the pages panel over the
//  visualisation pane. The fold itself (the split, the toggle, sizes,
//  remembered state, never growing the window) is JLShellFoldViewController's
//  (UI/JLShellFold.h), under pane_open and pane_height.
//
//  The toggle sits in the pages header (top right). The pane and its toggle
//  are there only while the pane mode has something to show. Folded, the
//  visualisers stay in the window, hidden, so they pause. Whether one keeps
//  its stream while hidden is the component's: versions recent enough for
//  the shell (README, versions table) do; an older one drops it at each
//  hide and waits about 3 s on its next show.
//
//  Pane modes (P12-5, core/shell/ShellPlan.h): the pane shows Spectrum and
//  Vectorscope or Spectrogram; in the third mode an overlay (the
//  Spectrogram, jl_slot=page) covers the pages exactly while the pane is
//  open, and a click on the page switcher folds the pane and shows the page
//  clicked. Visualisers a mode switch takes out of the pane are parked in
//  it, hidden, so only each one's first show waits for its stream (one
//  that keeps it while hidden; an older one waits on every show). That
//  lasts while the pane has elements: a mode that leaves it empty (with
//  neither Spectrum nor Vectorscope enabled: Spectrogram over the pages, or
//  the first mode) removes the pane item, parked visualisers included, so
//  the pane's Spectrogram is created again on the next switch back to it.
//  The overlay is kept, hidden, after its mode is left, until the shell
//  closes; new pages take it out of the window and back (showPages:).
//
//  The fold per page (S2, core/shell/ShellPages.h): in a layout with a Browser
//  page (jl_search) and a pane mode without the overlay, each content page
//  keeps its own fold under pane_open_pages ("simplaylist=1,jl_search=0"),
//  written by a toggle on that page; selecting a page opens or folds the
//  pane as it wants, without writing anything. A page with no fold of its
//  own uses pane_open, which every toggle still writes; the Browser page
//  starts folded. A toggle first gives every page of the layout without a
//  fold the one it showed (core/shell/ShellPages.h, foldsAfterToggle), so it
//  never moves another page. Without a Browser page, or under Spectrogram
//  over the Playlist, the pane has the one state pane_open, as before.
//

#pragma once

#import "JLShellFold.h"

#include "shell/ShellLook.h"

@class JLShellPagesViewController;
@class JLShellPanelViewController;

NS_ASSUME_NONNULL_BEGIN

@interface JLShellColumnViewController : JLShellFoldViewController
/// `paneElements`: the plan's pane; `keep`: the plan's paneKeep (pane
/// elements kept, hidden, when they leave the pane); `overlay`: the plan's
/// overlay element, nil or empty for none. No pane elements and no overlay
/// means no pane and no toggle.
- (instancetype)initWithLook:(const jl::shell::EffectiveLook&)look
                paneElements:(NSArray<NSString*>*)paneElements
                        keep:(NSArray<NSString*>*)keep
                     overlay:(nullable NSString*)overlay;
/// The content panel and the pane's panels; kept for panels added later.
@property (nonatomic) jl::shell::EffectiveLook look;
/// Shows `pages` in the content panel, replacing the previous pages; the
/// toggle and the overlay move to the new pages.
- (void)showPages:(JLShellPagesViewController*)pages;
/// Another list rebuilds the pane's panels (kept ones parked or reused);
/// no elements removes the pane item, parked panels too; from none to some
/// the pane is created folded, then sized as preparePane says (at once if
/// the shell's window point has passed), and it comes back open if it was
/// left open (pane_open is kept meanwhile). An overlay name creates the
/// overlay the first time; none hides it, kept for the next time.
- (void)setPaneElements:(NSArray<NSString*>*)paneElements
                   keep:(NSArray<NSString*>*)keep
                overlay:(nullable NSString*)overlay;
/// Call once the shell has been in its window for a run loop turn: sizes the
/// pane to its remembered height (or half the column), fitted to the column,
/// and leaves it open if it was left open, folded otherwise. Waits for the
/// column's first layout with a height if there is none yet.
- (void)preparePane;
/// The toggle is there: pane elements or an overlay.
@property (nonatomic, readonly) BOOL hasPane;
/// The pages shown (showPages:), whose header holds the toggle (and, under
/// the Compact titlebar, what the top row needs, P13c).
@property (nonatomic, readonly, nullable) JLShellPagesViewController* pages;
/// The panel holding the pages, once the column has loaded (Compact's
/// notches go on it, P15).
@property (nonatomic, readonly, nullable) JLShellPanelViewController* contentPanel;
@property (nonatomic, readonly, getter=isPaneOpen) BOOL paneOpen;
/// Folds the pane open or shut (the toggle and the shell menu).
- (IBAction)togglePane:(nullable id)sender;
@end

NS_ASSUME_NONNULL_END
