//
//  SimPlaylistViewGeometryTests.mm
//  foo_simplaylist_mac
//
//  Where the view puts List's covers, headings and washes and where it scrolls to, over
//  core/simplaylist/tests/fixtures/list-geometry.txt; and what a heading says and in which parts, over heading-text.tsv.
//
// TEST_DEPS: src/UI/SimPlaylistView.mm src/UI/SimPlaylistView+Rows.mm src/UI/SimPlaylistView+Grid.mm
// TEST_DEPS: src/UI/SimPlaylistView+Links.mm src/UI/SimPlaylistView+Edit.mm
// TEST_DEPS: src/UI/SimPlaylistDragItem.mm src/UI/SimPlaylistDropPayload.mm
// TEST_DEPS: src/UI/AlbumArtPlaceholder.mm src/Core/PlaylistLayoutModel.mm src/Core/PlaylistSelectionModel.mm
// TEST_DEPS: src/Core/DecorationStore.mm src/Core/ColumnDefinition.mm
// TEST_DEPS: src/Core/SimPlaylistNotifications.mm
// TEST_FRAMEWORKS: AppKit QuartzCore
// TEST_DEPS: src/Core/GroupLists.mm ../../shared/mac/MacBridge.mm
// TEST_CFLAGS: -DJL_OBJC_PREFIX=foo_jl_simplaylist

#import "ViewFixtures.h"
#import "../src/Core/DecorationStore.h"
#import "../src/Core/GroupLists.h"
#import "../src/UI/SimPlaylistViewDrawing.h"
#import "../src/UI/SimPlaylistView+Links.h"
#include "Bridge.h"
#include "TestHarness.h"
#include "common/Numbers.h"
#include "simplaylist/tests/FixtureFile.h"
#include "simplaylist/tests/ListGeometryCases.h"

struct GroupArtPlace {
    CGFloat groupTop;
    CGFloat groupHeight;
    CGFloat artBottom;
    NSRect rect;
};

// The view's own, not in its header.
@interface SimPlaylistView (GeometryAccess)
- (GroupArtPlace)artPlaceForGroup:(NSInteger)group;
- (CGFloat)albumGapForGroup:(NSInteger)group;
- (NSRect)washBandForGroup:(NSInteger)group;
- (CGFloat)headingLeftForGroup:(NSInteger)group;
- (NSRect)inlineHeadingRectAtGroupTop:(CGFloat)groupTop artBottom:(CGFloat)artBottom groupHeight:(CGFloat)groupHeight;
- (NSSize)calculatedContentSize;
- (CGFloat)configuredArtSize;
- (void)prepareArtForDraw;
- (NSAttributedString *)headerAttributedStringForGroup:(NSInteger)group titleAttrs:(NSDictionary *)attrs;
- (NSAttributedString *)attributedString:(NSString *)text
                                    font:(NSFont *)font
                               textColor:(NSColor *)textColor
                             dimmedColor:(NSColor *)dimmedColor
                          paragraphStyle:(NSParagraphStyle *)style;
- (NSString *)artCaptionForRow:(NSInteger)row;
@end

@interface ScaledPlaylistView : CountingPlaylistView
@property (nonatomic) CGFloat scale;
@end
@implementation ScaledPlaylistView
- (CGFloat)artScale {
    return _scale > 0 ? _scale : 1;
}
@end

@interface AskedViewDataSource : FakeViewDataSource
@property (nonatomic) NSRange wanted, visible;
@property (nonatomic, strong) GroupDecoration *decoration;
@end
@implementation AskedViewDataSource
- (void)playlistView:(SimPlaylistView *)view
    prepareArtForGroupRange:(NSRange)groups
          visibleGroupRange:(NSRange)visibleGroups
           layoutGeneration:(uint64_t)layoutGeneration {
    _wanted = groups;
    _visible = visibleGroups;
}
- (GroupDecoration *)playlistView:(SimPlaylistView *)view groupDecorationForGroup:(NSInteger)groupIndex {
    return _decoration;
}
@end

namespace {

using namespace fixtures;

struct ViewAnswers : list_cases::Answers {
    HostedView host;
    AskedViewDataSource *source = [[AskedViewDataSource alloc] init];
    list_cases::Case c;

    explicit ViewAnswers(const list_cases::Case &given) : c(given) {
        host = hostedView(NSMakeSize(list_cases::kViewWidth, list_cases::kViewHeight), c.settings, ScaledPlaylistView.class);
        ((ScaledPlaylistView *)host.view).scale = c.scale;
        host.view.dataSource = source;
        NSMutableArray<ColumnDefinition *> *columns = [NSMutableArray array];
        for (const double width : list_cases::kColumnWidths) {
            [columns addObject:[ColumnDefinition columnWithName:@"C" pattern:@"%title%" width:width alignment:ColumnAlignmentLeft]];
        }
        host.view.columns = columns;
        host.view.groupColumnWidth = c.groupWidth;
        host.view.decorationGutterWidth = c.gutter;
        [host.view applyDisplayLayout:c.display];
    }
    jl::Size content() override { return jl::size([host.view calculatedContentSize]); }
    double coverSide() override { return [host.view configuredArtSize]; }
    int coverPixels() override { return host.view.artPixels; }
    list_cases::GroupAnswer group(int64_t group) override {
        const GroupArtPlace place = [host.view artPlaceForGroup:group];
        return {place.groupTop, place.groupHeight, place.artBottom, [host.view albumGapForGroup:group], jl::rect(place.rect),
                jl::rect([host.view washBandForGroup:group]), [host.view headingLeftForGroup:group],
                jl::rect([host.view inlineHeadingRectAtGroupTop:place.groupTop
                                                      artBottom:place.artBottom
                                                    groupHeight:place.groupHeight])};
    }
    list_cases::ViewAnswer at(double y) override {
        list_cases::ViewAnswer v;
        SimPlaylistView *view = host.view;
        [view scrollViewportToY:y];
        v.artColumn = jl::rect(view.artColumnRectInView);
        simplaylist::SimPlaylistSettings colors = c.settings;
        colors.albumColors = true;
        [view applySettings:colors];
        v.artColumnWithColors = jl::rect(view.artColumnRectInView);
        [view applySettings:c.settings];
        [view prepareArtForDraw];
        v.wanted = simplaylist::indexRange(source.wanted);
        v.visible = simplaylist::indexRange(source.visible);
        NSInteger index = -1;
        v.anchored = [view anchorIndex:&index offset:&v.anchorOffset];
        v.anchorIndex = index;
        [view offsetOfPlaylistIndex:7 offset:&v.offsetOfSeven];
        [view scrollPlaylistIndexToCenter:7];
        v.centred = clipOriginY(host);
        [view scrollViewportToY:y];
        [view revealPlaylistIndex:7];
        v.revealed = clipOriginY(host);
        [view scrollToPlaylistIndex:7 pixelOffset:-13.5];
        v.applied = clipOriginY(host);
        return v;
    }
};

std::string fontName(NSFont *font) {
    const CGFloat size = font.pointSize;
    const char *kind = [font isEqual:[NSFont systemFontOfSize:size]]                                                   ? "regular"
                       : [font isEqual:[NSFont systemFontOfSize:size weight:NSFontWeightSemibold]]                     ? "semibold"
                       : [font isEqual:[NSFont monospacedDigitSystemFontOfSize:size weight:NSFontWeightRegular]] ? "digits"
                                                                                                                 : "other";
    return std::string(kind) + " " + list_cases::text(size);
}

std::string inkName(NSColor *color) {
    if ([color isEqual:fb2k_ui::textColor()]) return "text";
    if ([color isEqual:simplaylist::drawing::metadataText()]) return "metadata";
    if ([color isEqual:fb2k_ui::secondaryTextColor()]) return "secondary";
    char hex[16];
    const auto byte = [](CGFloat v) { return (unsigned)std::lround(v * 255); };
    std::snprintf(hex, sizeof hex, "%02X%02X%02X%02X", byte(color.redComponent), byte(color.greenComponent),
                  byte(color.blueComponent), byte(color.alphaComponent));
    return hex;
}

// Its parts as "length font ink", and the text.
fixture::Fields partsOf(NSAttributedString *text) {
    std::string parts;
    bool underlined = true;
    for (NSUInteger at = 0; at < text.length;) {
        NSRange range;
        NSDictionary *attrs = [text attributesAtIndex:at effectiveRange:&range];
        parts += (at ? "|" : "") + std::to_string(range.length) + " " + fontName(attrs[NSFontAttributeName]) + " " +
                 inkName(attrs[NSForegroundColorAttributeName]);
        underlined = underlined && attrs[NSUnderlineStyleAttributeName];
        at = NSMaxRange(range);
    }
    return {jl::str(text.string), parts, underlined ? "underlined" : ""};
}

fixture::Fields textAnswer(const fixture::Fields &in) {
    const std::string &kind = in[0];
    const HostedView host = hostedView(NSMakeSize(300, 200), settings(3));
    SimPlaylistView *view = host.view;
    if (kind == "dim") {
        NSAttributedString *text = [view attributedString:jl::ns(in[1])
                                                     font:[NSFont systemFontOfSize:13]
                                                textColor:NSColor.blackColor
                                              dimmedColor:NSColor.redColor
                                           paragraphStyle:NSParagraphStyle.defaultParagraphStyle];
        std::string runs;
        [text enumerateAttribute:NSForegroundColorAttributeName
                         inRange:NSMakeRange(0, text.length)
                         options:0
                      usingBlock:[&](NSColor *color, NSRange range, BOOL *) {
                          if ([color isEqual:NSColor.redColor]) runs += (runs.empty() ? "" : ",") + std::to_string(range.location) + "+" + std::to_string(range.length);
                      }];
        return {runs};
    }
    // title, seconds, badge, icon, colour, title size, "tile" or "hover"
    simplaylist::DisplayLayout layout = groupedLayout(4, 4);
    layout.groupHeaders = {in[1]};
    AskedViewDataSource *source = [[AskedViewDataSource alloc] init];
    view.dataSource = source;
    simplaylist::SimPlaylistSettings s = settings(3);
    s.showGroupDuration = in[2] != "off";
    if (in[7] == "tile") {
        s.displayStyle = simplaylist::kDisplayStyleGrid;
        s = simplaylist::styledViewSettings(s);
    }
    [view applySettings:s];
    view.groupDurations = @[@(in[2] == "nan" ? NAN : in[2] == "inf" ? INFINITY : atof(in[2].c_str()))];
    [view applyDisplayLayout:layout];
    if (kind == "caption") return {jl::str([view artCaptionForRow:0])};
    if (!in[3].empty()) {
        source.decoration = [[GroupDecoration alloc] init];
        source.decoration.badgeText = jl::ns(in[3]);
        source.decoration.iconId = (uint32_t)atoi(in[4].c_str());
        source.decoration.badgeRGBA = (uint32_t)strtoul(in[5].c_str(), nullptr, 16);
        view.decorationsEnabled = YES;
    }
    if (in[7] == "hover") {
        view->_links.hover.kind = BrowserLinks::LinkKind::Album;
        view->_links.hover.place = BrowserLinks::kHeaderPlace;
        view->_links.hover.index = 0;
    }
    NSMutableDictionary *attrs = [@{
        NSFontAttributeName: [NSFont systemFontOfSize:atof(in[6].c_str()) weight:NSFontWeightSemibold],
        NSForegroundColorAttributeName: fb2k_ui::textColor()
    } mutableCopy];
    if (in[7] == "tile") attrs[NSParagraphStyleAttributeName] = NSParagraphStyle.defaultParagraphStyle;
    return partsOf([view headerAttributedStringForGroup:0 titleAttrs:attrs]);
}

}  // namespace

int main() {
    @autoreleasepool {
        startAppKitWithNoWindow();
        g_context = "geometry";
        fixture::checkLines("list-geometry.txt",
                            list_cases::lines([](const list_cases::Case &c) { return std::make_unique<ViewAnswers>(c); }));
        g_context = "text";
        fixture::checkTable("heading-text.tsv", 8, textAnswer);
    }
    TEST_MAIN_END();
}
