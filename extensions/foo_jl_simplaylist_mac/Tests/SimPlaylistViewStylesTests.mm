//
//  SimPlaylistViewStylesTests.mm
//  foo_simplaylist_mac
//
//  What the view draws, asks for and does in Rows and Grid, over core/simplaylist/tests/fixtures/rows-view.txt and
//  grid-view.txt.
//
// TEST_DEPS: src/UI/SimPlaylistView.mm src/UI/SimPlaylistView+Rows.mm src/UI/SimPlaylistView+Grid.mm
// TEST_DEPS: src/UI/SimPlaylistView+Links.mm src/UI/SimPlaylistView+Edit.mm src/UI/SimPlaylistTagField.mm
// TEST_DEPS: src/UI/SimPlaylistDragItem.mm src/UI/SimPlaylistDropPayload.mm
// TEST_DEPS: src/UI/AlbumArtPlaceholder.mm src/Core/PlaylistLayoutModel.mm src/Core/PlaylistSelectionModel.mm
// TEST_DEPS: src/Core/DecorationStore.mm src/Core/ColumnDefinition.mm
// TEST_DEPS: src/Core/SimPlaylistNotifications.mm
// TEST_FRAMEWORKS: AppKit QuartzCore
// TEST_DEPS: src/Core/GroupLists.mm ../../shared/mac/MacBridge.mm
// TEST_CFLAGS: -DJL_OBJC_PREFIX=foo_jl_simplaylist

#import "ViewFixtures.h"
#import "../src/Core/GroupLists.h"
#import "../src/UI/SimPlaylistView+Styles.h"
#include "Bridge.h"
#include "TestHarness.h"
#include "simplaylist/tests/FixtureFile.h"
#include "simplaylist/tests/GridViewCases.h"
#include "simplaylist/RowPaintPlan.h"
#include "simplaylist/tests/RowsViewCases.h"

namespace simplaylist { class RowPainter; }

// The view's own, not in its header.
@interface SimPlaylistView (StylesAccess)
- (void)prepareArtForDraw;
- (void)markArtColumnOutsideView;
- (void)drawAlbumArtPlaceholderInRect:(NSRect)rect;
- (void)drawRow:(const simplaylist::PaintRow &)row with:(simplaylist::RowPainter &)painter;
- (NSInteger)dropRowForInfo:(id<NSDraggingInfo>)sender;
- (void)updateDropTargetRow:(NSInteger)row;
@end

// What a draw asks of the view's drawing, in order, at a scale of its own.
@interface StylesView : CountingPlaylistView {
@public
    std::vector<jl::Rect> covers, marks;
    std::vector<std::pair<jl::Rect, jl::Rect>> washes;
    std::vector<int64_t> rows;  // drawn as List's
}
@property (nonatomic) CGFloat scale;
- (void)forget;
@end

@implementation StylesView
- (CGFloat)artScale {
    return _scale > 0 ? _scale : 1;
}
- (void)drawAlbumArtPlaceholderInRect:(NSRect)rect {
    covers.push_back(jl::rect(rect));
}
- (void)fillWashOfCover:(NSImage *)cover band:(NSRect)band coverRect:(NSRect)coverRect dirtyRect:(NSRect)dirty dark:(BOOL)dark {
    washes.push_back({jl::rect(band), jl::rect(coverRect)});
}
- (void)drawRow:(const simplaylist::PaintRow &)row with:(simplaylist::RowPainter &)painter {
    rows.push_back(row.row);
}
- (simplaylist::GridMetrics)grid_metrics {
    simplaylist::GridMetrics metrics = [super grid_metrics];
    metrics.captionHeight = simplaylist::gridCaptionHeight(grid_cases::captionLine(self.displaySize));
    return metrics;
}
- (void)setNeedsDisplayInRect:(NSRect)rect {
    marks.push_back(jl::rect(rect));
    [super setNeedsDisplayInRect:rect];
}
- (void)forget {
    covers.clear();
    marks.clear();
    washes.clear();
    rows.clear();
}
@end

@interface StylesSource : FakeViewDataSource {
@public
    simplaylist::IndexRange wanted, visible, preparedRows, preparedGroups;
}
@end
@implementation StylesSource
- (void)playlistView:(SimPlaylistView *)view
    prepareArtForGroupRange:(NSRange)groups
          visibleGroupRange:(NSRange)visibleGroups
           layoutGeneration:(uint64_t)layoutGeneration {
    wanted = simplaylist::indexRange(groups);
    visible = simplaylist::indexRange(visibleGroups);
}
- (void)playlistView:(SimPlaylistView *)view prepareDecorationsForRowRange:(NSRange)range {
    preparedRows = simplaylist::indexRange(range);
}
- (void)playlistView:(SimPlaylistView *)view prepareDecorationsForGroupRange:(NSRange)range {
    preparedGroups = simplaylist::indexRange(range);
}
@end

// A track is its index and how far every track has moved. The last menu's and double-click's tracks, -1 for none.
@interface StylesDelegate : FakeViewDelegate {
@public
    int64_t shift, menu, played;
}
@end
@implementation StylesDelegate
- (id)playlistView:(SimPlaylistView *)view pressedTrackAtIndex:(NSInteger)playlistIndex {
    return @(playlistIndex + shift);
}
- (void)playlistView:(SimPlaylistView *)view activateIndex:(NSInteger)playlistIndex {
    played = playlistIndex;
}
- (void)playlistView:(SimPlaylistView *)view
    contextMenuForIndices:(NSIndexSet *)indices
             clickedIndex:(NSInteger)clickedIndex
                  atPoint:(NSPoint)point {
    menu = clickedIndex;
}
@end

namespace {

using namespace fixtures;

// A view of that size with a source that remembers.
HostedView stylesView(NSSize size, StylesSource *source) {
    HostedView host = hostedView(size, settings(), StylesView.class);
    source.columnCount = host.source.columnCount;
    host.source = source;
    host.view.dataSource = source;
    host.view.groupColumnWidth = 0;
    return host;
}

struct RowsAnswers : rows_cases::Answers {
    rows_cases::Case c;
    StylesSource *source = [[StylesSource alloc] init];
    HostedView host;
    StylesView *view;

    explicit RowsAnswers(const rows_cases::Case &given) : c(given), host(stylesView(NSMakeSize(c.width, rows_cases::kViewHeight), source)) {
        view = (StylesView *)host.view;
        view.scale = c.scale;
        NSMutableArray<ColumnDefinition *> *columns = [NSMutableArray array];
        for (const auto &column : c.columns) {
            [columns addObject:[ColumnDefinition columnWithName:@"C" pattern:@"%c%" width:column->width alignment:ColumnAlignmentLeft]];
        }
        view.rowsColumns = columns;
        view.decorationGutterWidth = c.icons ? 16 : 0;
        view.decorationsEnabled = YES;
        source.columnCount = columns.count;
        [view applySettings:c.settings];
        [view applyDisplayLayout:c.display];
    }
    double contentHeight() override { return NSHeight(view.frame); }
    int coverPixels() override { return view.artPixels; }
    rows_cases::Across cell(int64_t index, int place) {
        const NSRect cell = [view rows_cellForIndex:index place:place text:nil].cell;
        return {NSMinX(cell), NSWidth(cell)};
    }
    rows_cases::Across title(int64_t index) override { return cell(index, BrowserLinks::kTitleLinePlace); }
    rows_cases::Across column(int64_t index, size_t column) override { return cell(index, (int)column); }
    int64_t columnAt(int64_t index, double x) override { return [view rows_columnAtX:x index:index]; }
    void colors(bool on) {
        simplaylist::SimPlaylistSettings s = c.settings;
        s.albumColors = on;
        [view applySettings:s];
    }
    rows_cases::GroupAnswer group(int64_t group) override {
        rows_cases::GroupAnswer a;
        const NSRect heading = [view rows_headingTextRectForGroup:group];
        if (!NSIsEmptyRect(heading)) a.headingLeft = NSMinX(heading);
        if (!c.display.groupStarts.empty()) {
            colors(true);
            [view forget];
            const NSInteger row = [view rowForPlaylistIndex:c.display.groupStarts[(size_t)group]];
            NSRect dirty = [view rectForRow:row];
            dirty.origin.y += 1;
            dirty.size.height = 1;
            drawSlice(view, dirty, NSAppearanceNameAqua);
            if (!view->washes.empty()) {
                a.wash = view->washes.back().first;
                a.washCover = view->washes.back().second;
            }
            colors(false);
        }
        return a;
    }
    rows_cases::DrawAnswer at(double y) override {
        rows_cases::DrawAnswer d;
        [view scrollViewportToY:y];
        const NSRect visible = view.visibleRect;
        [view clearFormattedValuesCache];
        [view forget];
        [source.rowsAsked removeAllObjects];
        drawSlice(view, visible, NSAppearanceNameAqua);
        d.prepared = source->preparedRows;
        d.texts = (int64_t)source.rowsAsked.count;
        if (d.texts > 0) d.firstText = source.rowsAsked[0].longLongValue;
        d.covers = view->covers;
        [view clearFormattedValuesCache];
        [source.rowsAsked removeAllObjects];
        const NSRect column = [view artColumnRectInView];
        if (!NSIsEmptyRect(column)) drawSlice(view, column, NSAppearanceNameAqua);
        d.textsBesideCovers = (int64_t)source.rowsAsked.count;
        [view prepareArtForDraw];
        d.wanted = source->wanted;
        d.visible = source->visible;
        for (const bool on : {true, false}) {
            colors(on);
            [view forget];
            [view markArtColumnOutsideView];
            (on ? d.outsideWithColors : d.outside) = view->marks;
            (on ? d.redrawWithColors : d.redraw) = jl::rect([view artColumnRectInView]);
        }
        return d;
    }
};

NSEvent *keyEvent(jl::Key key, unsigned modifiers) {
    unichar c = 0;
    switch (key) {
        case jl::Key::Up: c = NSUpArrowFunctionKey; break;
        case jl::Key::Down: c = NSDownArrowFunctionKey; break;
        case jl::Key::Left: c = NSLeftArrowFunctionKey; break;
        case jl::Key::Right: c = NSRightArrowFunctionKey; break;
        case jl::Key::PageUp: c = NSPageUpFunctionKey; break;
        case jl::Key::PageDown: c = NSPageDownFunctionKey; break;
        case jl::Key::Home: c = NSHomeFunctionKey; break;
        case jl::Key::End: c = NSEndFunctionKey; break;
        default: c = 0x1B;
    }
    NSString *text = [NSString stringWithCharacters:&c length:1];
    return [NSEvent keyEventWithType:NSEventTypeKeyDown
                            location:NSZeroPoint
                       modifierFlags:(modifiers & jl::ModPrimary ? NSEventModifierFlagCommand : 0) |
                                     (modifiers & jl::ModShift ? NSEventModifierFlagShift : 0)
                           timestamp:0
                        windowNumber:0
                             context:nil
                          characters:text
         charactersIgnoringModifiers:text
                           isARepeat:NO
                             keyCode:0];
}

struct GridAnswers : grid_cases::View {
    StylesSource *source = [[StylesSource alloc] init];
    StylesDelegate *delegate = [[StylesDelegate alloc] init];
    HostedView host;
    StylesView *view;

    explicit GridAnswers(const grid_cases::Case &c) : host(stylesView(NSMakeSize(c.width, grid_cases::kViewHeight), source)) {
        view = (StylesView *)host.view;
        view.scale = c.scale;
        view.delegate = delegate;
        view.decorationsEnabled = YES;
        settings(c.settings);
        [view applyDisplayLayout:c.display];
    }
    void resize(double width) override { [host.scrollView setFrameSize:NSMakeSize(width, grid_cases::kViewHeight)]; }
    void scroll(double top) override { [view scrollViewportToY:top]; }
    void settings(const simplaylist::SimPlaylistSettings &settings) override { [view applySettings:settings]; }
    void scrollToItem(int64_t index, double offset) override { [view scrollToPlaylistIndex:index pixelOffset:offset]; }
    void push(const simplaylist::DisplayLayout &display, int64_t shift) override {
        NSInteger index = -1;
        double offset = 0;
        const BOOL anchored = [view anchorIndex:&index offset:&offset];
        if (shift != delegate->shift) {
            delegate->shift = shift;
            [view tracksMayHaveChanged];
        }
        [view applyDisplayLayout:display];
        if (anchored) [view scrollToPlaylistIndex:index pixelOffset:offset];
    }
    NSEvent *mouse(NSEventType type, jl::Point at, unsigned modifiers, int clicks) {
        return [NSEvent mouseEventWithType:type
                                  location:NSMakePoint(at.x, grid_cases::kViewHeight - at.y)
                             modifierFlags:(modifiers & jl::ModPrimary ? NSEventModifierFlagCommand : 0) |
                                           (modifiers & jl::ModShift ? NSEventModifierFlagShift : 0)
                                 timestamp:0
                              windowNumber:0
                                   context:nil
                               eventNumber:0
                                clickCount:clicks
                                  pressure:0];
    }
    void press(jl::Point at, unsigned modifiers, int clicks) override {
        [view mouseDown:mouse(NSEventTypeLeftMouseDown, at, modifiers, clicks)];
    }
    int64_t release(jl::Point at, int clicks) override {
        delegate->played = -1;
        [view mouseUp:mouse(NSEventTypeLeftMouseUp, at, 0, clicks)];
        return delegate->played;
    }
    int64_t rightPress(jl::Point at) override {
        delegate->menu = -1;
        [view rightMouseDown:mouse(NSEventTypeRightMouseDown, at, 0, 1)];
        return delegate->menu;
    }
    void key(jl::Key key, unsigned modifiers) override { [view keyDown:keyEvent(key, modifiers)]; }
    grid_cases::Drop drag(jl::Point at) override {
        FakeDraggingInfo *info = [[FakeDraggingInfo alloc] init];
        info.location = NSMakePoint(at.x, grid_cases::kViewHeight - at.y);
        [view forget];
        const NSInteger row = [view dropRowForInfo:info];
        [view updateDropTargetRow:row];
        return {row, view->marks};
    }
    void dragEnds() override { [view updateDropTargetRow:-1]; }
    grid_cases::Draw draw(const jl::Rect &dirty) override {
        [view forget];
        source->preparedRows = source->preparedGroups = {};
        drawSlice(view, jl::cg(dirty), NSAppearanceNameAqua);
        grid_cases::Draw d{source->preparedGroups, source->preparedRows, view->covers, view->rows, {}, source->wanted, source->visible};
        for (const auto &wash : view->washes) d.washes.push_back(wash.first);
        return d;
    }
    grid_cases::State state() override {
        grid_cases::State s;
        s.top = clipOriginY(host);
        s.height = NSHeight(view.frame);
        s.open = [view grid_layout]->openGroup();
        s.focus = view.focusIndex;
        s.anchor = [[view valueForKeyPath:@"selection.anchorIndex"] longLongValue];
        const jl::IndexSet selected = jl::indexSet(view.selectedIndices);
        s.selected.assign(selected.ranges().begin(), selected.ranges().end());
        NSInteger index = -1;
        s.anchored = [view anchorIndex:&index offset:&s.anchorOffset];
        s.anchorIndex = index;
        return s;
    }
};

}  // namespace

int main() {
    @autoreleasepool {
        startAppKitWithNoWindow();
        g_context = "rows";
        fixture::checkLines("rows-view.txt",
                            rows_cases::lines([](const rows_cases::Case &c) { return std::make_unique<RowsAnswers>(c); }));
        g_context = "grid";
        fixture::checkLines("grid-view.txt",
                            grid_cases::lines([](const grid_cases::Case &c) { return std::make_unique<GridAnswers>(c); }));
    }
    TEST_MAIN_END();
}
