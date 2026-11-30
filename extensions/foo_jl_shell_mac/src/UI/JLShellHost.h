//
//  JLShellHost.h
//  foo_jl_shell
//
//  Finds and instantiates other components' UI elements the same way the
//  layout editor does: ui_element_mac::enumerate() -> match_name -> instantiate.
//

#pragma once

#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

/// Instantiates the ui_element_mac that answers to `name` (the name a layout
/// uses, e.g. "simplaylist"), passing `params` as its layout parameters.
/// The returned controller's view is already loaded. Returns nil and sets
/// `error` when nothing matches, the element throws (also while loading its
/// view), or the match is the shell itself.
NSViewController* _Nullable JLShellInstantiateElement(NSString* name,
                                                      NSDictionary<NSString*, NSString*>* params,
                                                      NSString* _Nullable* _Nullable error);

/// Writes one line to the foobar2000 console, prefixed with "[JL Shell] ".
/// Once JLShellEnableFileLog has run, the line is also appended, timestamped,
/// to ~/Library/Logs/foobar2000/jl_shell.log so test runs can be read back.
void JLShellLog(NSString* message);

/// Turns the log file on for the rest of the process. A shell with meter=1
/// calls it; without one, the shell writes no file.
void JLShellEnableFileLog(void);

/// Logs every registered ui_element_mac by name, then which layout names
/// (core panes from a real UI-Layout.txt included) resolve to one, i.e.
/// what a shell slot could host. Diagnostics: the first shell with meter=1
/// runs it, once per process.
void JLShellLogElementCensus(void);

/// True when some ui_element_mac other than the shell itself answers to
/// `name`, i.e. a slot asking for it would host something.
BOOL JLShellElementResolves(NSString* name);

/// What `name` instantiates, so that a component's aliases count as one
/// element: the GUID, as text, of the ui_element_mac that
/// JLShellElementResolves finds for `name`; nil when none answers to it.
NSString* _Nullable JLShellElementIdentity(NSString* name);

/// The user-readable name (get_name) of the element that answers to `name`,
/// or nil when nothing matches or the element has no name.
NSString* _Nullable JLShellElementDisplayName(NSString* name);

/// Sets hugging and compression resistance to 1 on both axes: the view
/// fills whatever it is given and never pushes back.
void JLShellMakeFlexible(NSView* view);

/// Adds `view` to `container` and pins all four edges at priority 999, so
/// the container's size always wins over anything the view prefers.
void JLShellPinView(NSView* view, NSView* container);

/// Pins `view`'s edges to `target`'s edges at priority 999 without changing
/// the view hierarchy. `target` must share an ancestor with `view` (e.g. a
/// glass view whose content view sits in an internal container).
void JLShellPinEdges(NSView* view, NSView* target);

NS_ASSUME_NONNULL_END
