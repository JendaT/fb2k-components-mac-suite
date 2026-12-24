//
//  JLShellPages.h
//  foo_jl_shell
//
//  One hosted component per page, a segmented control to switch: the
//  content area, a side's elements (one page, or the inspector's list, B2)
//  and a drawer's tabs. Pages are hidden, never destroyed, so they keep
//  their state and well-behaved components pause while hidden (readiness
//  contract, section 3).
//
//  A 36 pt header holds the switcher, centred, and an optional trailing
//  accessory. It is there when there are two or more pages or an accessory
//  (or forced, below); otherwise the page fills the view. Right-clicking
//  its empty space shows the shell menu.
//
//  The Compact titlebar (P13c): a top-row column's header is forced, so the
//  hosted page starts below the titlebar strip; the first column's keeps
//  room for the window buttons at its leading edge, the last column's holds
//  the shell's corner button at its trailing edge (the accessory moves left
//  of it), and empty header space drags the window. With Compact's notches
//  in the panel (P15) the switcher and the accessory keep clear of them, and
//  the page area's top corner rounds where a notch's curve reaches it.
//
//  An overlay (P12-5: the Spectrogram over the playlist) is one more slot
//  that covers the page area, below the header, while it is shown; the
//  selected page is hidden meanwhile and no segment is selected.
//

#pragma once

#import <Cocoa/Cocoa.h>

#import "JLShellSlot.h"

NS_ASSUME_NONNULL_BEGIN

/// The labels pages show for `elements`: each non-empty given title, or a
/// short built-in label, then the element's own name, then the layout name.
NSArray<NSString*>* JLShellPageTitles(NSArray<NSString*>* elements, NSArray<NSString*>* titles);

@interface JLShellPagesViewController : NSViewController
/// Content pages: slot "page", eager.
- (instancetype)initWithPageElements:(NSArray<NSString*>*)elements
                              titles:(NSArray<NSString*>*)titles
                         diagnostics:(BOOL)diagnostics;
/// `titles` are optional page labels in page order; a missing or empty one
/// falls back to a short built-in label, then the element's own name.
/// `slot` is the jl_slot each page's element gets. Eager pages instantiate
/// every element when the view loads; lazy pages (drawer tabs) create a
/// slot per page then, and instantiate a page's element only once the pages
/// are active and that page is selected. `diagnostics` (meter=1) adds the
/// page CPU sampler and the safe-area line.
- (instancetype)initWithPageElements:(NSArray<NSString*>*)elements
                              titles:(NSArray<NSString*>*)titles
                                slot:(NSString*)slot
                                lazy:(BOOL)lazy
                         diagnostics:(BOOL)diagnostics NS_DESIGNATED_INITIALIZER;
- (instancetype)initWithNibName:(nullable NSNibName)nibNameOrNil bundle:(nullable NSBundle*)nibBundleOrNil NS_UNAVAILABLE;
- (nullable instancetype)initWithCoder:(NSCoder*)coder NS_UNAVAILABLE;

/// A view at the header's trailing edge, 8 pt in (left of the corner
/// accessory when there is one), centred vertically; it keeps its own size.
/// Setting one brings the header in, nil takes it out again with a single
/// page.
@property (nonatomic, strong, nullable) NSView* trailingAccessory;
/// Window mode (P13c): the header and the page area are pinned to the
/// view's bounds instead of its safe area; the shell keeps its columns
/// clear of the titlebar itself (the top-row guide, forced headers). Tabs
/// mode keeps the safe area. Set before the view loads.
@property (nonatomic) BOOL pinsToBounds;
/// The header shows even with one page and no accessory (Compact's top row).
@property (nonatomic) BOOL forcesHeader;
/// The owning panel passes its effective finish, including accessibility overrides.
@property (nonatomic) BOOL glassHeader;
/// A mouse-down on the header's empty space drags the window (Compact's top
/// row); a double-click follows the system's titlebar setting.
@property (nonatomic) BOOL dragsWindow;
/// Room kept at the header's leading edge (the window buttons, or the
/// panel's leading notch, P15): the switcher stays at least max(8, this)
/// from it. 0 for none.
@property (nonatomic) CGFloat leadingReserve;
/// Room kept at the header's trailing edge (the panel's trailing notch,
/// P15): the switcher and the trailing accessory stay at least this far
/// from it. 0 for none.
@property (nonatomic) CGFloat trailingReserve;
/// Rounds the page area's top-leading and top-trailing corners by these
/// radii (0: square), so no page shows past the panel's notched outline
/// (P15 R1, core/shell/ShellGeometry.h, notchedContentCorners). Kept for when the
/// view loads.
- (void)setPageCornerRadiusLeading:(CGFloat)leading trailing:(CGFloat)trailing;
/// A view at the header's trailing edge, kGap in, centred vertically (the
/// shell's corner button); the trailing accessory moves left by
/// kCompactButtonReserve. Setting one brings the header in; nil takes it
/// out (only from this header: a view that moved on stays where it is).
@property (nonatomic, strong, nullable) NSView* cornerAccessory;
/// Lazy pages only (eager pages ignore it): YES instantiates the selected
/// page's element, now or when the view loads, and from then on each page's
/// on its first selection. Loaded pages are kept, hidden, until tearDown.
@property (nonatomic, getter=isActive) BOOL active;
/// A state key holding the selected page's element name: the first
/// selection is that page (the first when absent), and a click on the
/// switcher saves it. Set before the view loads; nil for content pages.
@property (nonatomic, copy, nullable) NSString* selectionKey;
/// How each page's element is pinned; set before the view loads. Default Fit.
@property (nonatomic) JLShellSlotPinning elementPinning;
/// The resolved labels, in page order.
@property (nonatomic, readonly) NSArray<NSString*>* titles;
/// The pages' elements, in page order, as given.
@property (nonatomic, readonly) NSArray<NSString*>* elements;
/// The selected page, -1 before the view loads (or with no pages).
@property (nonatomic, readonly) NSInteger selectedIndex;
/// The selected page's element; nil with none selected.
@property (nonatomic, readonly, nullable) NSString* selectedElement;
/// The overlay covers the pages now, so the selected page isn't showing.
@property (nonatomic, readonly) BOOL overlayCovers;
/// Shows page `index` as a click on its segment would, without remembering
/// it: an overlay that covers the pages is dismissed first (the owner's
/// handler), then the page is selected. Returns NO for an index out of range
/// or before the view loads.
- (BOOL)showPageAtIndex:(NSInteger)index;
/// Called after the selection moves to another page, the first selection
/// included (when the view loads), with that page's element. The content
/// column follows it with the pane's fold (S2).
@property (nonatomic, copy, nullable) void (^pageSelectionHandler)(NSString* element);
/// The slot created for page `index`, or nil (before the view loads, or out of range).
- (nullable JLShellSlotViewController*)slotAtIndex:(NSUInteger)index;
/// A slot covering the page area, above every page and below the header.
/// Setting one adds it as a child; its view (which instantiates its element)
/// is pinned into the page area at once, or as the last step when the view
/// loads, hidden unless overlayShown. nil removes it as a child and takes
/// its view out; it is not torn down, which is the owner's job.
@property (nonatomic, strong, nullable) JLShellSlotViewController* overlay;
/// YES shows the overlay and hides the selected page, with no segment
/// selected; NO hides the overlay and shows the selected page again. Kept
/// for when the view loads or an overlay is set.
@property (nonatomic) BOOL overlayShown;
/// Called when the switcher is clicked while the overlay is shown, before
/// the clicked page is selected; the owner hides the overlay (overlayShown NO).
@property (nonatomic, copy, nullable) void (^overlayDismissHandler)(void);
/// Removes every instantiated element, each view leaving the window first.
/// Call before the pages themselves are removed.
- (void)tearDown;
@end

NS_ASSUME_NONNULL_END
