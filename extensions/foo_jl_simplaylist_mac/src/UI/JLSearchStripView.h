//
//  JLSearchStripView.h
//  foo_simplaylist_mac
//
//  The jl_search element's strip (unified-search design 2.3, 3.5; U2-1): one line per source as the host words it
//  ("Local — 1,204 tracks ↵"), then at most one notice (what Return came to), each with an optional button after its
//  text, and a spinner on the first line while a Show's resolve runs. U3 adds the sections below the lines.
//
//  Its height is its content's (preferredHeight), which the element reads when it places the strip; the strip itself
//  sets no constraint, so it never sizes the element (S19). Frames only.
//
//  SDK-free: checked by Scripts/check_sdk_free.sh. Main thread only.
//

#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

@interface JLSearchStripLine : NSObject
@property (nonatomic, copy) NSString *text;
@property (nonatomic, copy, nullable) NSString *actionTitle;  // a button after the text; nil for none
@property (nonatomic) NSInteger tag;                          // given back to onAction
+ (instancetype)lineWithText:(NSString *)text action:(nullable NSString *)actionTitle tag:(NSInteger)tag;
@end

@interface JLSearchStripView : NSView

@property (nonatomic, copy) NSArray<JLSearchStripLine *> *lines;
@property (nonatomic) BOOL spinning;
@property (nonatomic) BOOL showsBorder;  // a separator under the strip (jl_chrome, SearchHostParams.h)
@property (nonatomic, copy, nullable) void (^onAction)(NSInteger tag);

// The height its lines need: 0 with none.
- (CGFloat)preferredHeight;

// The lines' texts as shown, one per line, for the probe.
- (NSArray<NSString *> *)shownTexts;

@end

NS_ASSUME_NONNULL_END
