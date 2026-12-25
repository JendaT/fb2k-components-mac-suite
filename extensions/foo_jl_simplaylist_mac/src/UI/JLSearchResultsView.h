//
//  JLSearchResultsView.h
//  foo_simplaylist_mac
//
//  The jl_search element's result sections (unified-search design 3.2, U3-1 P3): what SearchSession's layout() says,
//  one item a line, each line the same height, so an item's place is its index (y = index x lineHeight, under a small
//  top padding). The element shows it over its embedded Browser while the results show (the Browser's root at alpha 0,
//  D8), or under the strip with jl_browser=none.
//
//  - Items: a source's header (two or more sources), a section's title ("Tracks"), a row and Show all. A row draws its
//    title, "subtitle · detail", a badge when it has one (its note the tooltip) and the duration at the right; a stale row
//    the same, dimmed; a placeholder grey bars; a blank nothing. Show all its text, or a grey bar while its count isn't
//    known. One drawRect: draws them all, no subview per row; a scroll view holds them when they are taller than the view.
//  - Usable items (a filled row, Show all with its count; SearchSession's usable()) can be selected. The rest are inert:
//    no selection, verb or click (D21).
//  - Keys, as first responder: Up and Down over the usable items, Up on the first one to the field (onMoveToField); Esc to
//    the field; Return and Enter (Shift too: U3-1 D9), Option+Return and Q handed to onVerb. A click on a usable item
//    selects it and takes focus, a double-click is Return; a click on a source's header hands its source to
//    onMarkSource; anything else does nothing. Each selection move goes to onSelect, so the element marks its source.
//  - Accessibility (M11): the rows view is a list; its children are the usable items, each labelled "title, subtitle,
//    section" (Show all its text); stale rows and placeholders aren't there. A selection move posts the focused-element
//    and selected-children changes.
//  - Drops (I5): the types refuseDragTypes: names (the covered Browser's) are registered and refused, so nothing passing
//    over the cover lands in the Browser below it.
//  - Drags (U3-1 P5): a usable row dragged past a few points starts a drag of one item, the element's writer for it
//    (dragWriter, so the view stays SDK-free); none when that is nil (a container row, Show all). Copy only, inside the
//    app and out of it.
//  - Background: fill draws SimPlaylist's background, ownBlur adds the panels' glass behind the rows, both as the
//    element's panelBackground says (core/simplaylist/PanelHostParams.h); neither, under the shell or with the window's own glass.
//
//  Frames only, no intrinsic size, so it never sizes the element (S19). SDK-free: checked by Scripts/check_sdk_free.sh.
//  Main thread only.
//

#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, JLSearchResultItemType) {
    JLSearchResultItemSourceHeader = 0,
    JLSearchResultItemSectionTitle,
    JLSearchResultItemRow,
    JLSearchResultItemShowAll,
};

// SearchSession's RowState: a row's, and Show all's (Filled with its count, Placeholder while it isn't known).
typedef NS_ENUM(NSInteger, JLSearchResultRowState) {
    JLSearchResultRowFilled = 0,
    JLSearchResultRowStale,
    JLSearchResultRowPlaceholder,
    JLSearchResultRowBlank,
};

// What a key or double-click on a usable item asks for; the element acts on them (core/simplaylist/SearchRowVerbs.h, U3-1 P4).
typedef NS_ENUM(NSInteger, JLSearchResultVerb) {
    JLSearchResultVerbReturn = 0,  // Return, Enter, Shift+Return, a double-click
    JLSearchResultVerbShow,        // Option+Return
    JLSearchResultVerbQueue,       // Q
};

@interface JLSearchResultItem : NSObject
@property (nonatomic) JLSearchResultItemType type;
@property (nonatomic) JLSearchResultRowState state;
@property (nonatomic) NSInteger source;           // the session's source
@property (nonatomic, copy) NSString *section;    // a title's or row's section, "Tracks"; "" for none
@property (nonatomic, copy) NSString *title;      // a row's title; a header's source name; a title's; Show all's text
@property (nonatomic, copy) NSString *subtitle;   // the artist
@property (nonatomic, copy) NSString *detail;     // album, year or "12 tracks"
@property (nonatomic) double duration;            // seconds; 0 unknown
@property (nonatomic, copy) NSString *badge;      // "" none
@property (nonatomic, copy) NSString *badgeNote;  // the badge's tooltip; "" none
@property (nonatomic) BOOL usable;
@end

@interface JLSearchResultsView : NSView

// Every line's height, and the padding above the first.
+ (CGFloat)lineHeight;
+ (CGFloat)topPadding;

// The items, one a line. Setting them keeps the selection's index when the item there is still usable, else clears it.
@property (nonatomic, copy) NSArray<JLSearchResultItem *> *items;
// The selected item's index, -1 for none. Setting an index that isn't a usable item clears it.
@property (nonatomic) NSInteger selectedIndex;
// Selects the first usable item and shows it: NO when there is none.
- (BOOL)selectFirstUsable;
// The same of a source's items; the first of all when it has none (S46).
- (BOOL)selectFirstUsableOfSource:(NSInteger)source;

@property (nonatomic) BOOL fill;
@property (nonatomic) BOOL ownBlur;

// The view that draws the rows and takes focus (in a scroll view inside this one).
@property (nonatomic, readonly) NSView *rowsView;
// Whether the window's first responder is the rows view.
@property (nonatomic, readonly) BOOL hasFocus;
// An item's frame in the rows view's coordinates (flipped, top-down).
- (NSRect)frameOfItemAtIndex:(NSInteger)index;
// The item at a point in the rows view's coordinates; -1 for none.
- (NSInteger)itemIndexAtPoint:(NSPoint)point;

// Registers these drag types and refuses every drag of them (NSDragOperationNone).
- (void)refuseDragTypes:(NSArray<NSPasteboardType> *)types;

// A usable item's drag writer (U3-1 P5); nil starts no drag. Asked when a drag starts, not before.
@property (nonatomic, copy, nullable) id<NSPasteboardWriting> _Nullable (^dragWriter)(NSInteger index);
// What a drag of item index starts with: its writer at the item's line, the line as drawn its image. nil for an item that
// isn't usable, without asking dragWriter, or whose writer is nil.
- (nullable NSDraggingItem *)draggingItemAtIndex:(NSInteger)index;
// What a drag from the rows allows in a context: Copy, in both.
- (NSDragOperation)dragOperationMaskForContext:(NSDraggingContext)context;

@property (nonatomic, copy, nullable) void (^onMoveToField)(void);
@property (nonatomic, copy, nullable) void (^onSelect)(NSInteger index);
@property (nonatomic, copy, nullable) void (^onVerb)(JLSearchResultVerb verb, NSInteger index);
@property (nonatomic, copy, nullable) void (^onMarkSource)(NSInteger source);
// The rows view became or resigned first responder.
@property (nonatomic, copy, nullable) void (^onFocusChanged)(void);

// "3:07", "1:02:03"; "" for 0 or less.
+ (NSString *)durationText:(double)seconds;
// The accessibility label of an item: "title, subtitle, section"; Show all's text; "" for an item that isn't usable.
+ (NSString *)accessibilityLabelOf:(JLSearchResultItem *)item;

@end

NS_ASSUME_NONNULL_END
