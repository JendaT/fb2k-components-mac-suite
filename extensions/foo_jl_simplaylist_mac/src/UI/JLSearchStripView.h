//
//  JLSearchStripView.h
//  foo_simplaylist_mac
//
//  The jl_search element's strip (unified-search design 2.3, 3.5; U2-1): one line per source as the host words it
//  ("Local — 1,204 tracks ↵"), then at most one notice (what Return came to), each with an optional button after its
//  text, and a spinner on the first line while a Show's resolve runs. U3 adds the sections below the lines.
//
//  A prompt line (U2-2, design 3.2: Browsing's prompt) wraps its text over as many lines as the strip's width needs, and
//  puts its buttons on a row of their own under it, at the right: the second action left of the first, so the first is
//  where macOS puts the default button.
//
//  The search view's style icons (display-profiles design A.5, H6): List, Rows and Grid as one small segmented control at
//  the right end of the first line, the spinner and the line's button left of them; on a first line that is a prompt,
//  its text wraps short of them. One segment is lit (litStyle); a click on a segment hands its style to onStyleClick and
//  lights the one the element says next. Hidden unless styleIconsShown.
//
//  A left-click on a line that isn't a prompt and whose tag is a source's (0 or more) hands that tag to onLineClick
//  (U3-1 M4: the element marks that source); a click on a button or the icons is theirs, anywhere else nothing.
//
//  A right-click anywhere on the strip opens its menu (U3-1 P6, D17; S43, K5): menuItems, each with its title, its tooltip
//  and a check mark while it is on, and separators between; choosing one hands its tag to onMenuItem. No menu with no
//  items.
//
//  Its height is its content's at a width (preferredHeightForWidth:), which the element reads when it places the strip;
//  the strip itself sets no constraint, so it never sizes the element (S19). Frames only.
//
//  SDK-free: checked by Scripts/check_sdk_free.sh. Main thread only.
//

#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

@interface JLSearchStripLine : NSObject
@property (nonatomic, copy) NSString *text;
@property (nonatomic, copy, nullable) NSString *actionTitle;  // a button after the text; nil for none
@property (nonatomic) NSInteger tag;                          // given back to onAction
@property (nonatomic, copy, nullable) NSString *secondActionTitle;  // a prompt's second button; nil for none
@property (nonatomic) NSInteger secondTag;
@property (nonatomic) BOOL prompt;  // wraps, its buttons on a row under the text
@property (nonatomic) BOOL lit;     // drawn stronger: the source Return shows, among several (S46)
@property (nonatomic, copy, nullable) NSString *toolTip;
+ (instancetype)lineWithText:(NSString *)text action:(nullable NSString *)actionTitle tag:(NSInteger)tag;
+ (instancetype)promptWithText:(NSString *)text
                        action:(NSString *)actionTitle
                           tag:(NSInteger)tag
                  secondAction:(nullable NSString *)secondTitle
                     secondTag:(NSInteger)secondTag;
@end

// An item of the strip's right-click menu, or a separator.
@interface JLSearchStripMenuItem : NSObject
@property (nonatomic, copy, readonly) NSString *title;  // "" for a separator
@property (nonatomic, copy, readonly, nullable) NSString *toolTip;
@property (nonatomic, readonly) NSInteger tag;  // given back to onMenuItem
@property (nonatomic, readonly) BOOL on;        // its check mark
@property (nonatomic, readonly) BOOL separator;
+ (instancetype)itemWithTitle:(NSString *)title toolTip:(nullable NSString *)toolTip tag:(NSInteger)tag on:(BOOL)on;
+ (instancetype)separatorItem;
@end

@interface JLSearchStripView : NSView

@property (nonatomic, copy) NSArray<JLSearchStripLine *> *lines;
@property (nonatomic) BOOL spinning;
@property (nonatomic) BOOL showsBorder;  // a separator under the strip (jl_chrome, SearchHostParams.h)
@property (nonatomic, copy, nullable) void (^onAction)(NSInteger tag);
// A left-click on a source's line (a tag of 0 or more, not a prompt), outside its button: the line's tag.
@property (nonatomic, copy, nullable) void (^onLineClick)(NSInteger tag);

// The style icons: shown or not, the style lit (a DisplayStyle value, 0-2; another lights none), and what a click on one
// hands over: its style. The element relights from the stored value after the click's write; until then the clicked
// segment stays lit.
@property (nonatomic) BOOL styleIconsShown;
@property (nonatomic) NSInteger litStyle;
@property (nonatomic, copy, nullable) void (^onStyleClick)(NSInteger style);

// The icons' control, for the probe and the tests: its segments are List, Rows, Grid.
@property (nonatomic, readonly) NSSegmentedControl *styleIcons;

// The height its lines need at this width: 0 with none.
- (CGFloat)preferredHeightForWidth:(CGFloat)width;

// The lines' texts as shown, one per line, for the probe.
- (NSArray<NSString *> *)shownTexts;

// The lit line in words, without its Return sign; nil with none lit. announceLitLine has VoiceOver say it (S49).
- (nullable NSString *)litLineSpoken;
- (void)announceLitLine;

// The line a point in the strip's coordinates falls on, by the strip's layout: its index, or -1 for none.
- (NSInteger)lineIndexAtPoint:(NSPoint)point;

// The buttons shown, by title, for the probe: nil for none with that title.
- (nullable NSButton *)buttonTitled:(NSString *)title;

// The right-click menu's items, in order, and what choosing one does, by its tag. The element sets them; the menu is made
// at each right-click from what they are then.
@property (nonatomic, copy) NSArray<JLSearchStripMenuItem *> *menuItems;
@property (nonatomic, copy, nullable) void (^onMenuItem)(NSInteger tag);

// The menu a right-click at a point in the strip's coordinates opens: nil outside the strip or with no items. For
// menuForEvent:, the probe and the tests.
- (nullable NSMenu *)menuAtPoint:(NSPoint)point;

@end

NS_ASSUME_NONNULL_END
