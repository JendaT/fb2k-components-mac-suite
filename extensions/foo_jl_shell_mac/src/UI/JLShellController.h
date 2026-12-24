//
//  JLShellController.h
//  foo_jl_shell
//
//  Root of the shell: sidebar | pages | inspector in one NSSplitViewController
//  with 8 pt gaps for dividers, and fixed-height bands: the bottom bar, and
//  under "Waveform on top" a waveform band across the top. The shell owns
//  every size (core/shell/ShellGeometry.h); hosted components only fill the slot
//  they are given. Side widths are remembered after a divider drag.
//
//  Window mode draws a canvas behind everything and each region as a rounded
//  panel on it (UI/JLShellPanel.h): Glass (a behind-window blur, translucent
//  panels, Liquid Glass on the bands from macOS 26) or Solid; Reduce
//  Transparency gives Solid (core/shell/ShellLook.h).
//
//  Window mode's content column holds the pages over a foldable
//  visualisation pane (UI/JLShellColumn.h): a toggle at the top right of the
//  pages, or the shell menu, folds it open at half the column; the gap above
//  it drags; open state and height are remembered. The sidebar and the
//  inspector each hold their element over a foldable drawer with tabs
//  (UI/JLShellSide.h), with the same rules and a toggle at their top right.
//
//  The Compact titlebar (P13c, UI/JLShellWindowChrome.h) hides foobar2000's
//  toolbar: the top row starts kGap from the window top, the window buttons
//  sit over the first column's top-left corner (its header forced and
//  keeping room for them), the last column's header holds a button with
//  Output Device and DSP Preset (UI/JLShellOutputButton.h), and under
//  "Waveform on top" the top band gets a strip holding both instead. The
//  gaps, those headers and the strip drag the window.
//
//  What it shows comes from core/shell/ShellPlan (precedence in ShellPlan.h):
//  - window mode: the Preferences page (Display > JL Shell) picks the layout
//    preset, where Playback Controls sits under "Waveform on top" (the bar,
//    or a footer at the bottom of a column, P13b), the sides, the sidebar's
//    and the Playlist page's elements, the look, the titlebar (Standard,
//    Full-bleed or Compact, UI/JLShellWindowChrome.h), the
//    visualisations and the drawers' tabs; the layout
//    line's region parameters count only under "From the layout line".
//    Changes apply live; only the parts that changed are rebuilt.
//  - mode=tabs: the shell as a tab manager inside a classic layout; reads
//    the line as 0.2.0 did and, of the Preferences, only the Playlist page's
//    element (live too).
//
//  The Browser page (jl_search, core/shell/ShellPages.h), in either mode:
//  SimPlaylist's Cmd+Shift+F request (shared/jl_search_page.h) shows it in
//  the window it names (S4); while the shell is in a window with one, the
//  active playlist's changes move between it and the Playlist page (S5,
//  Integration/ActivePlaylistWatch.h).
//
//  Layout parameters (all optional):
//    mode=window|tabs            default window
//    sidebar=<element|none>      default plorg or the Preferences choice (tabs: none)
//    pages=<element,element,...> default simplaylist,albumart_ext (tabs: simplaylist,albumart_ext,spectrum),
//                                with the Preferences choice for the first page in place of simplaylist
//    titles=<label,label,...>    default built-in labels
//    inspector=<element,...|none> default biography,jl_fileinfo, the defaults
//                                that resolve (tabs: none); two or more are
//                                pages with a switcher
//    controls=<element|none>     default playback_controls (tabs: none)
//    seekbar=<element|none>      default waveform-seekbar (tabs: none)
//    sidebar_drawer=<element,...|none>    default the Preferences list (tabs: ignored)
//    inspector_drawer=<element,...|none>  default the Preferences list (tabs: ignored)
//    meter=1|0                   default 0; 1 turns on the diagnostics (frame
//                                meter, page CPU, census, log file)
//    chrome=                     retired: ignored, the titlebar is in Preferences
//

#pragma once

#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

@interface JLShellController : NSViewController
- (instancetype)initWithParameters:(nullable NSDictionary<NSString*, NSString*>*)parameters;
@end

NS_ASSUME_NONNULL_END
