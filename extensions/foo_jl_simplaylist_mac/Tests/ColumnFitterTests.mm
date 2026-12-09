//
//  ColumnFitterTests.mm
//  foo_simplaylist_mac
//
//  ColumnFitter's invariants, with no SDK and no AppKit. Classic (forceFill NO): the display list is the stored array
//  itself, there is no fill column, and every fit gives the widths and the answer +[ColumnDefinition
//  fitStretchColumns:toWidth:undrawn:] gives on the same input, which is what the columns controller called before
//  the fitter. Forced: only the fill entry is a copy, the stored fill width never moves through it, the display
//  list stays one object, the copy takes the slack floored to the device pixel and no more, and its moves count
//  toward the redraw. A Display Style preview's hold puts back the widths, the copy's and the redraw sum a fit to a wider
//  room and back changed (fixed columns past the room, stretch columns a drag left short), at the held room only, and a
//  column change lets it go. In the welcome sheet's session (D313) the hold follows what changed between its steps: the
//  user's drag, another panel's change reaching the panel (a new list, or the same one set again), a new room; with no
//  step noted (a menu's session), after a release or with no hold, nothing follows, and a restore undoes the drag (the
//  control). Then the fill column's table. Run by Scripts/build.sh.
//
// TEST_DEPS: src/Core/ColumnDefinition.mm

#import <Foundation/Foundation.h>
#import "../src/Core/ColumnDefinition.h"
#import "../src/Core/ColumnFitter.h"
#import "TestHarness.h"

#include <cmath>
#include <initializer_list>
#include <string>
#include <utility>
#include <vector>

namespace {

ColumnDefinition *column(NSString *name, CGFloat width, ColumnAlignment alignment, BOOL autoResize = NO) {
    ColumnDefinition *c = [ColumnDefinition columnWithName:name
                                                   pattern:[NSString stringWithFormat:@"%%%@%%", name.lowercaseString]
                                                     width:width
                                                 alignment:alignment
                                                autoResize:autoResize];
    c.identifier = [@"custom." stringByAppendingString:name];
    return c;
}

// Distinct objects with the same fields, so two fits can run side by side on equal input.
NSArray<ColumnDefinition *> *copies(NSArray<ColumnDefinition *> *columns) {
    NSMutableArray<ColumnDefinition *> *out = [NSMutableArray array];
    for (ColumnDefinition *c in columns) [out addObject:[c copy]];
    return out;
}

CGFloat sumOf(NSArray<ColumnDefinition *> *columns) {
    CGFloat sum = 0;
    for (ColumnDefinition *c in columns) sum += c.width;
    return sum;
}

// The default layout, as getDefaultColumnsJSON() in Core/ConfigHelper.h has it: that header includes the SDK.
NSArray<ColumnDefinition *> *defaultLayout() {
    NSString *json = @"{\"columns\": ["
                      "{\"id\": \"builtin.playing\", \"name\": \"Playing\", \"pattern\": \"\", \"width\": 24, \"alignment\": \"center\"},"
                      "{\"id\": \"builtin.tracknumber\", \"name\": \"#\", \"pattern\": \"%tracknumber%\", \"width\": 32, \"alignment\": \"right\"},"
                      "{\"id\": \"builtin.title\", \"name\": \"Title\", \"pattern\": \"%title%\", \"width\": 250, \"alignment\": \"left\", \"auto_resize\": true},"
                      "{\"id\": \"builtin.artist\", \"name\": \"Artist\", \"pattern\": \"%artist%\", \"width\": 150, \"alignment\": \"left\", \"auto_resize\": true},"
                      "{\"id\": \"builtin.duration\", \"name\": \"Duration\", \"pattern\": \"%length%\", \"width\": 50, \"alignment\": \"right\"}"
                      "]}";
    return [ColumnDefinition parseColumnsJSON:json] ?: @[];
}

// A wide layout of 11 columns with no stretch column, the title-like one the widest left-aligned (index 3), and a
// right-aligned column wider than it.
const NSInteger kElevenFill = 3;
NSArray<ColumnDefinition *> *elevenColumns() {
    return @[
        column(@"Playing", 24, ColumnAlignmentCenter), column(@"Number", 32, ColumnAlignmentRight),
        column(@"Artist", 163, ColumnAlignmentLeft),   column(@"Title", 529.09, ColumnAlignmentLeft),
        column(@"Album", 200, ColumnAlignmentLeft),    column(@"Date", 40, ColumnAlignmentRight),
        column(@"Path", 600, ColumnAlignmentRight),    column(@"Genre", 120, ColumnAlignmentLeft),
        column(@"Codec", 60, ColumnAlignmentCenter),   column(@"Rating", 70, ColumnAlignmentCenter),
        column(@"Length", 50, ColumnAlignmentRight)
    ];
}

ColumnFitter *fitterWith(BOOL forceFill, NSArray<ColumnDefinition *> *stored) {
    ColumnFitter *fitter = [[ColumnFitter alloc] initWithForceFill:forceFill];
    [fitter setColumns:stored];
    return fitter;
}

#pragma mark - Classic

void testClassicDisplayIsStored() {
    g_context = "classic, the display list";
    ColumnFitter *fitter = [[ColumnFitter alloc] initWithForceFill:NO];
    CHECK(!fitter.forceFill, "forceFill as made");
    CHECK_EQ(fitter.displayColumns.count, 0, "nothing shown before setColumns:");
    CHECK_EQ(fitter.fillIndex, -1, "and no fill column");

    NSArray<ColumnDefinition *> *stored = defaultLayout();
    [fitter setColumns:stored];
    CHECK(fitter.displayColumns == stored, "displayColumns is the stored array itself");
    CHECK_EQ(fitter.fillIndex, -1, "fillIndex is -1 with a left-aligned column there");

    [fitter fitToWidth:1280 scale:2];
    [fitter refillToWidth:900 scale:2];
    CHECK(fitter.displayColumns == stored, "and still after a fit and a refill");

    NSArray<ColumnDefinition *> *other = elevenColumns();
    [fitter setColumns:other];
    CHECK(fitter.displayColumns == other, "a new stored array is the new display list");
    CHECK_EQ(fitter.fillIndex, -1, "with no fill column");

    [fitter setColumns:@[]];
    CHECK_EQ(fitter.displayColumns.count, 0, "an empty layout shows nothing");
    CHECK_EQ(fitter.fillIndex, -1, "and fills nothing");
}

// Each fit in a sequence of widths: the fitter on one set, fitStretchColumns with its own undrawn sum on an equal
// set. Before step kSwap both get fresh arrays of the same widths, as an applyColumns: does, and the sum carries on
// over it as the controller's did. With a stretch column that has room at 2,056 pt, the sum is under way there: 2,056
// starts it over and 2,056.3 moves the stretch columns 0.3 pt. Step kSwap, 2,057.2, moves them 0.9 pt more: a redraw
// only with the 0.3 carried over, so a fitter that started its sum over in setColumns: answers NO where
// fitStretchColumns says YES (a scratch copy of the fitter that did failed every such layout, at that step and the
// next). carriesSum says the layout is one of those, and the case checks that it is: every layout here with a stretch
// column, the one whose fixed columns are wider than the panel up to 1,500 pt included.
void checkClassicAsStretchFit(const char *label, NSArray<ColumnDefinition *> *layout, CGFloat scale, bool carriesSum) {
    g_context = std::string("classic as fitStretchColumns, ") + label + ", scale " + std::to_string((int)scale);
    NSArray<ColumnDefinition *> *mine = copies(layout);
    NSArray<ColumnDefinition *> *theirs = copies(layout);
    ColumnFitter *fitter = fitterWith(NO, mine);
    CGFloat undrawn = 0;
    const std::vector<CGFloat> widths = {1280, 1280, 1279.5, 1279.2, 1278.4, 1278.1, 900, 300, 2056, 2056.3,
                                         2057.2, 2056.6, 1280.7, 1029.09, 1440.75, 1440.75};
    const size_t kSwap = 10;
    for (size_t step = 0; step < widths.size(); step++) {
        const std::string at = " at step " + std::to_string(step);
        CGFloat carried = 0;
        NSArray<ColumnDefinition *> *beforeSwapStep = nil;
        if (step == kSwap) {
            mine = copies(mine);
            theirs = copies(theirs);
            [fitter setColumns:mine];
            carried = undrawn;
            beforeSwapStep = copies(theirs);
            if (carriesSum) CHECK(carried > 0 && carried <= 1.0, ("the sum is under way at the swap" + at).c_str());
        }
        const CGFloat available = widths[step];
        const BOOL fitted = [fitter fitToWidth:available scale:scale];
        const BOOL expected = [ColumnDefinition fitStretchColumns:theirs toWidth:available undrawn:&undrawn];
        CHECK_EQ(fitted, expected, ("the same answer" + at).c_str());
        if (step == kSwap && carriesSum) {
            CGFloat moved = 0;
            for (NSUInteger i = 0; i < theirs.count; i++) {
                moved += std::fabs(theirs[i].width - beforeSwapStep[i].width);
            }
            CHECK(moved <= 1.0 && carried + moved > 1.0,
                  ("a move of 1 pt or less alone, over 1 pt with the carried sum" + at).c_str());
            CHECK(expected, ("so fitStretchColumns asks for a redraw" + at).c_str());
        }
        for (NSUInteger i = 0; i < theirs.count; i++) {
            CHECK_DOUBLE_EQ(mine[i].width, theirs[i].width, ("the same width" + at).c_str());
        }
        CHECK(fitter.displayColumns == mine, ("the display list is the stored one" + at).c_str());
    }

    NSArray<ColumnDefinition *> *before = copies(mine);
    [fitter refillToWidth:2400 scale:scale];
    for (NSUInteger i = 0; i < mine.count; i++) {
        CHECK_DOUBLE_EQ(mine[i].width, before[i].width, "a refill changes nothing in classic");
    }
}

void testClassicFitsAsStretchFit() {
    NSArray<ColumnDefinition *> *oneStretch = elevenColumns();
    oneStretch[4].autoResize = YES;
    NSArray<ColumnDefinition *> *overflowing = @[
        column(@"Title", 900, ColumnAlignmentLeft, YES), column(@"Artist", 700, ColumnAlignmentLeft),
        column(@"Album", 800, ColumnAlignmentLeft)
    ];
    for (CGFloat scale : {(CGFloat)1, (CGFloat)2, (CGFloat)3}) {
        checkClassicAsStretchFit("the default layout", defaultLayout(), scale, true);
        checkClassicAsStretchFit("11 columns, no stretch", elevenColumns(), scale, false);
        checkClassicAsStretchFit("11 columns, one stretch", oneStretch, scale, true);
        checkClassicAsStretchFit("fixed columns wider than the panel", overflowing, scale, true);
        checkClassicAsStretchFit("no columns", @[], scale, false);
    }
}

#pragma mark - Forced

void checkCopyFields(ColumnDefinition *copy, ColumnDefinition *stored) {
    CHECK(copy != stored, "the fill entry is a different object");
    CHECK([copy.identifier isEqualToString:stored.identifier], "with the stored identifier");
    CHECK([copy.name isEqualToString:stored.name], "name");
    CHECK([copy.pattern isEqualToString:stored.pattern], "pattern");
    CHECK_EQ(copy.alignment, stored.alignment, "alignment");
    CHECK_EQ(copy.autoResize, stored.autoResize, "and autoResize");
}

void testForcedDisplayList() {
    g_context = "forced, the display list";
    NSArray<ColumnDefinition *> *stored = elevenColumns();
    ColumnFitter *fitter = fitterWith(YES, stored);
    CHECK(fitter.forceFill, "forceFill as made");
    CHECK_EQ(fitter.fillIndex, kElevenFill, "the fill column is the widest left-aligned one");
    NSArray<ColumnDefinition *> *display = fitter.displayColumns;
    CHECK(display != stored, "the display list is its own array");
    CHECK_EQ(display.count, stored.count, "with the stored count");
    for (NSUInteger i = 0; i < stored.count; i++) {
        if ((NSInteger)i == kElevenFill) continue;
        CHECK(display[i] == stored[i], ("entry " + std::to_string(i) + " is the stored object").c_str());
    }
    checkCopyFields(display[kElevenFill], stored[kElevenFill]);

    const CGFloat storedFill = stored[kElevenFill].width;
    const std::vector<std::pair<bool, CGFloat>> calls = {{true, 2056}, {false, 2100}, {true, 1280}, {false, 900},
                                                         {true, 4000}, {true, 4000}, {false, 2056.3}};
    for (size_t step = 0; step < calls.size(); step++) {
        if (calls[step].first) {
            [fitter fitToWidth:calls[step].second scale:2];
        } else {
            [fitter refillToWidth:calls[step].second scale:2];
        }
        const std::string at = std::string(calls[step].first ? " after a fit" : " after a refill") + " to " +
                               std::to_string(calls[step].second);
        CHECK_DOUBLE_EQ(stored[kElevenFill].width, storedFill, ("the stored fill width is unchanged" + at).c_str());
        CHECK(fitter.displayColumns == display, ("the display list is the same object" + at).c_str());
        CHECK(fitter.displayColumns[kElevenFill] == display[kElevenFill], ("and so is its copy" + at).c_str());
    }

    g_context = "forced, a stretch fill column's copy";
    NSArray<ColumnDefinition *> *defaults = defaultLayout();
    ColumnFitter *withStretch = fitterWith(YES, defaults);
    CHECK_EQ(withStretch.fillIndex, 2, "Title fills the default layout");
    checkCopyFields(withStretch.displayColumns[2], defaults[2]);

    g_context = "forced, setColumns: again";
    NSArray<ColumnDefinition *> *reordered = @[stored[kElevenFill], stored[0], stored[1]];
    [fitter setColumns:reordered];
    CHECK(fitter.displayColumns != display, "a new stored array gives a new display list");
    CHECK_EQ(fitter.fillIndex, 0, "with the fill column picked again");
    CHECK(fitter.displayColumns[1] == stored[0], "the others the stored objects");
    checkCopyFields(fitter.displayColumns[0], stored[kElevenFill]);
    CHECK_DOUBLE_EQ(fitter.displayColumns[0].width, storedFill, "the new copy starts at the stored width");
}

struct SlackRow {
    const char *label;
    std::vector<CGFloat> widths;
    std::vector<ColumnAlignment> alignments;
    CGFloat available;
    CGFloat scale;
};

// With room left over, the display list sums to no more than the room, short of it by under a device pixel, and the
// copy is no narrower than the stored width.
void checkSlack(ColumnFitter *fitter, NSArray<ColumnDefinition *> *stored, const SlackRow &row, CGFloat available,
                const char *what) {
    const NSInteger fill = fitter.fillIndex;
    const CGFloat sum = sumOf(fitter.displayColumns);
    const std::string at = std::string(what) + " on " + std::to_string(available);
    CHECK(sum <= available, ("the display sum is within the room " + at).c_str());
    CHECK(available - sum < 1.0 / row.scale, ("short of it by under a device pixel " + at).c_str());
    CHECK(fitter.displayColumns[fill].width >= stored[fill].width, ("the copy is no narrower than stored " + at).c_str());
    CHECK(fitter.displayColumns[fill].width > stored[fill].width, ("it took the slack " + at).c_str());
}

void testForcedSlack() {
    const ColumnAlignment L = ColumnAlignmentLeft, R = ColumnAlignmentRight, C = ColumnAlignmentCenter;
    const std::vector<SlackRow> rows = {
        {"1029.09 + 163", {1029.09, 163}, {L, R}, 1280, 2},
        {"1029.09 + 163, scale 1", {1029.09, 163}, {L, R}, 1280, 1},
        {"1029.09 + 163, scale 3", {1029.09, 163}, {L, R}, 1280, 3},
        {"fractional others", {24.5, 1029.09, 163.37}, {C, L, R}, 1280.3, 2},
        {"fractional others, scale 3", {24.5, 1029.09, 163.37}, {C, L, R}, 1280.3, 3},
        {"fill column last", {50.25, 120.125, 300.33}, {R, C, L}, 2056.6, 2},
        {"no left-aligned column", {80.4, 120.6, 33.3}, {R, C, R}, 999.99, 2},
        {"one column", {640.7}, {L}, 1440.75, 2},
    };
    for (const SlackRow &row : rows) {
        g_context = std::string("forced slack, ") + row.label;
        NSMutableArray<ColumnDefinition *> *stored = [NSMutableArray array];
        for (size_t i = 0; i < row.widths.size(); i++) {
            [stored addObject:column([NSString stringWithFormat:@"C%zu", i], row.widths[i], row.alignments[i])];
        }
        ColumnFitter *fitter = fitterWith(YES, stored);
        CHECK(fitter.fillIndex >= 0, "a fill column");
        if (fitter.fillIndex < 0) continue;
        const CGFloat storedFill = stored[fitter.fillIndex].width;
        [fitter fitToWidth:row.available scale:row.scale];
        checkSlack(fitter, stored, row, row.available, "after a fit");
        [fitter refillToWidth:row.available + 33.7 scale:row.scale];
        checkSlack(fitter, stored, row, row.available + 33.7, "after a refill");
        CHECK_DOUBLE_EQ(stored[fitter.fillIndex].width, storedFill, "the stored fill width is unchanged");
    }

    g_context = "forced slack, 1029.09 + 163 on 1280";
    ColumnFitter *fitter = fitterWith(YES, @[column(@"Title", 1029.09, L), column(@"Time", 163, R)]);
    [fitter fitToWidth:1280 scale:2];
    CHECK_DOUBLE_EQ(fitter.displayColumns[0].width, 1117, "the copy takes the whole slack: 1280 - 163");
}

void testForcedOverflow() {
    g_context = "forced overflow";
    NSArray<ColumnDefinition *> *stored = @[
        column(@"Title", 900.5, ColumnAlignmentLeft), column(@"Artist", 400, ColumnAlignmentLeft),
        column(@"Time", 50, ColumnAlignmentRight)
    ];
    ColumnFitter *fitter = fitterWith(YES, stored);
    CHECK_EQ(fitter.fillIndex, 0, "Title fills");
    for (CGFloat available : {(CGFloat)1350.5, (CGFloat)1280, (CGFloat)600, (CGFloat)0, (CGFloat)-20}) {
        const std::string at = " on " + std::to_string(available);
        [fitter fitToWidth:available scale:2];
        CHECK_DOUBLE_EQ(fitter.displayColumns[0].width, 900.5, ("a fit leaves the copy at the stored width" + at).c_str());
        [fitter refillToWidth:available scale:2];
        CHECK_DOUBLE_EQ(fitter.displayColumns[0].width, 900.5, ("and so does a refill" + at).c_str());
    }
    [fitter fitToWidth:1351.25 scale:2];
    CHECK_DOUBLE_EQ(fitter.displayColumns[0].width, 901, "a little room: the copy takes it to the pixel");
    [fitter fitToWidth:1200 scale:2];
    CHECK_DOUBLE_EQ(fitter.displayColumns[0].width, 900.5, "and gives it back at the stored width, no narrower");
}

void checkStretchCopy(const char *label, NSArray<ColumnDefinition *> *stored, CGFloat scale) {
    g_context = std::string("forced with a stretch column, ") + label;
    ColumnFitter *fitter = fitterWith(YES, stored);
    const NSInteger fill = fitter.fillIndex;
    CHECK(fill >= 0, "a fill column");
    if (fill < 0) return;
    for (CGFloat available : {(CGFloat)1280, (CGFloat)2056.3, (CGFloat)1029.09, (CGFloat)1440.75, (CGFloat)1700}) {
        const std::string at = " on " + std::to_string(available);
        [fitter fitToWidth:available scale:scale];
        CHECK_DOUBLE_EQ(fitter.displayColumns[fill].width, stored[fill].width, ("the copy equals stored" + at).c_str());
    }
}

void testForcedWithStretch() {
    checkStretchCopy("the default layout, the fill column stretches", defaultLayout(), 2);
    checkStretchCopy("the default layout, scale 3", defaultLayout(), 3);
    NSArray<ColumnDefinition *> *oneStretch = elevenColumns();
    oneStretch[4].autoResize = YES;
    checkStretchCopy("11 columns, another column stretches", oneStretch, 2);

    g_context = "forced with a stretch column, the stretch fit runs on stored";
    NSArray<ColumnDefinition *> *mine = defaultLayout();
    NSArray<ColumnDefinition *> *theirs = defaultLayout();
    ColumnFitter *fitter = fitterWith(YES, mine);
    CGFloat undrawn = 0;
    [fitter fitToWidth:1280 scale:2];
    [ColumnDefinition fitStretchColumns:theirs toWidth:1280 undrawn:&undrawn];
    for (NSUInteger i = 0; i < mine.count; i++) {
        CHECK_DOUBLE_EQ(mine[i].width, theirs[i].width, "the stored widths are the stretch fit's");
    }
}

// A drag tick: the stored width of another column moves, then the copy alone follows.
void testRefill() {
    g_context = "forced refill";
    NSArray<ColumnDefinition *> *stored = @[
        column(@"Artist", 150, ColumnAlignmentLeft), column(@"Title", 400, ColumnAlignmentLeft),
        column(@"Album", 200, ColumnAlignmentLeft, YES), column(@"Time", 50, ColumnAlignmentRight)
    ];
    ColumnFitter *fitter = fitterWith(YES, stored);
    CHECK_EQ(fitter.fillIndex, 1, "Title fills");
    [fitter fitToWidth:1000 scale:2];
    CHECK_DOUBLE_EQ(stored[2].width, 400, "the stretch column took the slack on stored");
    CHECK_DOUBLE_EQ(fitter.displayColumns[1].width, 400, "so the copy is at the stored width");

    stored[0].width = 110;
    NSArray<ColumnDefinition *> *before = copies(stored);
    [fitter refillToWidth:1000 scale:2];
    for (NSUInteger i = 0; i < stored.count; i++) {
        CHECK_DOUBLE_EQ(stored[i].width, before[i].width, "a refill touches no stored width, the stretch one's included");
    }
    CHECK_DOUBLE_EQ(fitter.displayColumns[1].width, 440, "the copy takes the 40 points another column gave up");
    CHECK(sumOf(fitter.displayColumns) <= 1000, "and the display list fits the room");

    stored[0].width = 190.3;
    [fitter refillToWidth:1000 scale:2];
    CHECK_DOUBLE_EQ(fitter.displayColumns[1].width, 400, "a wider neighbour takes the copy back to stored, no narrower");
}

// The copy's moves count toward the redraw, as the stretch fit's do.
void testForcedUndrawn() {
    g_context = "forced undrawn";
    ColumnFitter *fitter = fitterWith(YES, @[column(@"Title", 500, ColumnAlignmentLeft),
                                             column(@"Time", 50, ColumnAlignmentRight)]);
    CHECK([fitter fitToWidth:600 scale:2], "the copy moves 50 points: a redraw");
    CHECK(![fitter fitToWidth:600 scale:2], "no move is none");
    CHECK(![fitter fitToWidth:600.5 scale:2], "0.5 pt");
    CHECK(![fitter fitToWidth:601 scale:2], "1 pt in all");
    CHECK([fitter fitToWidth:601.5 scale:2], "1.5 pt in all");
    CHECK(![fitter fitToWidth:601.5 scale:2], "counted from the redraw on");
    CHECK(![fitter fitToWidth:601.7 scale:2], "under a device pixel moves nothing");
    CHECK_DOUBLE_EQ(fitter.displayColumns[0].width, 551.5, "the copy stayed on the pixel");

    g_context = "forced undrawn, with a stretch redraw";
    NSArray<ColumnDefinition *> *stored = defaultLayout();
    ColumnFitter *stretching = fitterWith(YES, stored);
    CHECK([stretching fitToWidth:1280 scale:2], "the stretch fit's move is a redraw");
    CHECK(![stretching fitToWidth:1280 scale:2], "and the copy's move went with it");
    CHECK(![stretching fitToWidth:1280.4 scale:2], "0.4 pt on stored, 0.25 on the copy: 0.65 in all");
    CHECK([stretching fitToWidth:1281 scale:2], "then 0.6 more on stored: over 1 in all");
}

void testForcedEmpty() {
    g_context = "forced, no columns";
    NSArray<ColumnDefinition *> *stored = @[];
    ColumnFitter *fitter = fitterWith(YES, stored);
    CHECK_EQ(fitter.fillIndex, -1, "no fill column");
    CHECK(fitter.displayColumns == stored, "the display list is the stored array");
    CHECK(![fitter fitToWidth:1280 scale:2], "a fit has nothing to move");
    [fitter refillToWidth:1280 scale:2];
    CHECK_EQ(fitter.displayColumns.count, 0, "nor a refill");
}

#pragma mark - A Display Style preview's hold

// The group column, which a preview step into Rows or Grid hides and the step back shows (D173).
const CGFloat kGroupColumn = 80;

// The widths, each column's and the copy's, as two fitters show them.
void checkSameWidths(ColumnFitter *mine, ColumnFitter *theirs, const char *what) {
    CHECK_EQ(mine.displayColumns.count, theirs.displayColumns.count, what);
    for (NSUInteger i = 0; i < mine.displayColumns.count && i < theirs.displayColumns.count; i++) {
        CHECK_DOUBLE_EQ(mine.displayColumns[i].width, theirs.displayColumns[i].width, what);
    }
}

// Fixed columns past the room: the step into Grid gives the stretch column room past them, the step back has none, so
// the fit back leaves it as the wider fit made it. The hold puts back what the preview found.
void testHoldFixedPastTheRoom() {
    for (BOOL forced : {NO, YES}) {
        g_context = std::string("preview hold, fixed columns past the room") + (forced ? ", forced" : "");
        NSArray<ColumnDefinition *> *stored = @[
            column(@"Playing", 24, ColumnAlignmentCenter), column(@"Number", 32, ColumnAlignmentRight),
            column(@"Path", 344, ColumnAlignmentLeft), column(@"Title", 200, ColumnAlignmentLeft, YES)
        ];
        ColumnFitter *fitter = fitterWith(forced, stored);
        // The same columns and fits, with no preview.
        ColumnFitter *untouched = fitterWith(forced, copies(stored));
        const CGFloat room = 340;
        [fitter fitToWidth:room scale:2];
        [untouched fitToWidth:room scale:2];
        CHECK_DOUBLE_EQ(stored[3].width, 200, "no room past the fixed columns: the stretch column as stored");

        [fitter holdWidthsAtRoom:room];
        [fitter fitToWidth:room + kGroupColumn scale:2];
        CHECK_DOUBLE_EQ(stored[3].width, 20, "Grid's room: the stretch column takes the 20 points past the fixed ones");
        [fitter fitToWidth:room scale:2];
        CHECK_DOUBLE_EQ(stored[3].width, 20, "the fit back leaves it there: what the hold is for");

        CHECK(![fitter restoreHeldWidthsAtRoom:room + kGroupColumn], "at another room: nothing");
        CHECK_DOUBLE_EQ(stored[3].width, 20, "and nothing moved");
        CHECK([fitter restoreHeldWidthsAtRoom:room], "at the held room: a redraw due");
        CHECK_DOUBLE_EQ(stored[3].width, 200, "the width the preview found");
        checkSameWidths(fitter, untouched, "as if there had been no preview");
        CHECK(![fitter restoreHeldWidthsAtRoom:room], "again: nothing moves");
    }
}

// Stretch columns a drag left short of the room (D148): the step back fits them to it. The hold puts back the drag's.
void testHoldAfterADrag() {
    for (BOOL forced : {NO, YES}) {
        g_context = std::string("preview hold, after a drag") + (forced ? ", forced" : "");
        NSArray<ColumnDefinition *> *stored = defaultLayout();
        ColumnFitter *fitter = fitterWith(forced, stored);
        ColumnFitter *untouched = fitterWith(forced, copies(stored));
        const CGFloat room = 506;  // 106 fixed, Title 250 and Artist 150 fill it as they are
        [fitter fitToWidth:room scale:2];
        [untouched fitToWidth:room scale:2];
        // The drag, as -headerBar:didResizeColumn:toWidth: makes it: Artist 100 and fixed, nothing refits.
        for (NSArray<ColumnDefinition *> *columns : {stored, untouched.displayColumns}) {
            columns[3].width = 100;
            columns[3].autoResize = NO;
        }
        if (forced) {
            [fitter refillToWidth:room scale:2];
            [untouched refillToWidth:room scale:2];
        }
        CHECK_DOUBLE_EQ(stored[2].width, 250, "Title as it was, 50 points short of the room");

        [fitter holdWidthsAtRoom:room];
        [fitter fitToWidth:room + kGroupColumn scale:2];
        [fitter fitToWidth:room scale:2];
        CHECK_DOUBLE_EQ(stored[2].width, 300, "the fit back fills the room: not the drag's width");
        CHECK([fitter restoreHeldWidthsAtRoom:room], "restored");
        CHECK_DOUBLE_EQ(stored[2].width, 250, "the drag's width");
        checkSameWidths(fitter, untouched, "as if there had been no preview");
    }
}

// The redraw sum as it was: the next fit answers as it would have with no preview.
void testHoldKeepsTheRedrawSum() {
    g_context = "preview hold, the redraw sum";
    NSArray<ColumnDefinition *> *stored = defaultLayout();
    ColumnFitter *fitter = fitterWith(NO, stored);
    ColumnFitter *untouched = fitterWith(NO, copies(stored));
    for (ColumnFitter *f : {fitter, untouched}) {
        [f fitToWidth:506 scale:2];
        CHECK(![f fitToWidth:506.4 scale:2], "0.4 pt: no redraw yet");
    }
    [fitter holdWidthsAtRoom:506.4];
    CHECK([fitter fitToWidth:586.4 scale:2], "Grid's room: a redraw, the sum starts over");
    CHECK([fitter fitToWidth:506.4 scale:2], "and back");
    // The stretch widths come back by themselves here, to the last bit or so; the sum doesn't.
    [fitter restoreHeldWidthsAtRoom:506.4];
    checkSameWidths(fitter, untouched, "the same widths");
    CHECK([untouched fitToWidth:507.1 scale:2], "with no preview, 0.7 pt more is over 1 in all");
    CHECK([fitter fitToWidth:507.1 scale:2], "and after the hold too: the 0.4 pt are counted again");
}

// A column change lets the hold go, and so does the preview's end.
void testHoldLetGo() {
    g_context = "preview hold, let go";
    NSArray<ColumnDefinition *> *stored = @[
        column(@"Path", 400, ColumnAlignmentLeft), column(@"Title", 200, ColumnAlignmentLeft, YES)
    ];
    ColumnFitter *fitter = fitterWith(NO, stored);
    [fitter holdWidthsAtRoom:340];
    [fitter fitToWidth:420 scale:2];
    [fitter setColumns:stored];
    CHECK(![fitter restoreHeldWidthsAtRoom:340], "a column change: no hold, even of the same list");
    CHECK_DOUBLE_EQ(stored[1].width, 20, "the widths as the fit left them");
    [fitter holdWidthsAtRoom:340];
    [fitter fitToWidth:430 scale:2];
    [fitter releaseHeldWidths];
    CHECK(![fitter restoreHeldWidthsAtRoom:340], "released: nothing");
    CHECK_DOUBLE_EQ(stored[1].width, 30, "unchanged");
    CHECK(![fitterWith(NO, stored) restoreHeldWidthsAtRoom:340], "never held: nothing");
}

// The welcome sheet's session (D313) leaves the panel in use: a change between its steps that no step made takes the hold
// again, so the next step back at the room and the revert keep it. The menu's session notes nothing: its hold never moves.
void testHoldFollowsTheUser() {
    for (BOOL forced : {NO, YES}) {
        const std::string mode = forced ? ", forced" : "";
        const CGFloat room = 506;  // 106 fixed, Title 250 and Artist 150 fill it as they are

        g_context = "welcome hold, the user's drag between two steps" + mode;
        {
            NSArray<ColumnDefinition *> *stored = defaultLayout();
            ColumnFitter *fitter = fitterWith(forced, stored);
            [fitter fitToWidth:room scale:2];
            [fitter holdWidthsAtRoom:room];
            [fitter noteHeldStepAtRoom:room];  // a step in List, its room the same: a row size
            CHECK(![fitter holdAgainIfMovedAtRoom:room], "nothing moved since the step: the hold as it was");
            // The drag, as -headerBar:didResizeColumn:toWidth: makes it: Artist 100 and fixed, nothing refits.
            stored[3].width = 100;
            stored[3].autoResize = NO;
            if (forced) [fitter refillToWidth:room scale:2];
            CHECK([fitter holdAgainIfMovedAtRoom:room], "the drag since: the hold taken again");
            CHECK(![fitter holdAgainIfMovedAtRoom:room], "and again: nothing new");
            // The next step into Grid's room and the revert back to List's.
            [fitter fitToWidth:room + kGroupColumn scale:2];
            [fitter noteHeldStepAtRoom:room + kGroupColumn];
            CHECK(![fitter holdAgainIfMovedAtRoom:room + kGroupColumn], "nothing between the steps: nothing taken");
            [fitter fitToWidth:room scale:2];
            [fitter restoreHeldWidthsAtRoom:room];
            CHECK_DOUBLE_EQ(stored[3].width, 100, "the revert keeps the user's Artist");
            CHECK_DOUBLE_EQ(stored[2].width, 250, "and Title as the drag left it, not the fit back's");
        }

        g_context = "welcome hold, the user's drag, no follow (control)" + mode;
        {
            NSArray<ColumnDefinition *> *stored = defaultLayout();
            ColumnFitter *fitter = fitterWith(forced, stored);
            [fitter fitToWidth:room scale:2];
            [fitter holdWidthsAtRoom:room];
            stored[3].width = 100;
            stored[3].autoResize = NO;
            if (forced) [fitter refillToWidth:room scale:2];
            CHECK(![fitter holdAgainIfMovedAtRoom:room], "no step noted, as in a menu's session: the hold never moves");
            [fitter fitToWidth:room + kGroupColumn scale:2];
            [fitter fitToWidth:room scale:2];
            [fitter restoreHeldWidthsAtRoom:room];
            CHECK_DOUBLE_EQ(stored[3].width, 150, "the restore undoes the drag: what the follow is for");
        }

        g_context = "welcome hold, another panel's change reaching this one" + mode;
        {
            NSArray<ColumnDefinition *> *stored = defaultLayout();
            ColumnFitter *fitter = fitterWith(forced, stored);
            [fitter fitToWidth:room scale:2];
            [fitter holdWidthsAtRoom:room];
            [fitter noteHeldStepAtRoom:room];
            // The layout reloaded from what the other panel saved: new objects, Artist 120 and fixed.
            NSArray<ColumnDefinition *> *reloaded = copies(stored);
            reloaded[3].width = 120;
            reloaded[3].autoResize = NO;
            [fitter setColumns:reloaded];
            [fitter fitToWidth:room scale:2];
            CHECK(![fitter restoreHeldWidthsAtRoom:room], "the reload let the hold go");
            CHECK([fitter holdAgainIfMovedAtRoom:room], "the next step finds a new list: the hold taken again");
            [fitter fitToWidth:room + kGroupColumn scale:2];
            [fitter fitToWidth:room scale:2];
            [fitter restoreHeldWidthsAtRoom:room];
            CHECK_DOUBLE_EQ(reloaded[3].width, 120, "the revert keeps the other panel's Artist");
            CHECK_DOUBLE_EQ(reloaded[2].width, 280, "and Title as the reload's fit left it");
        }

        g_context = "welcome hold, the same list set again" + mode;
        {
            NSArray<ColumnDefinition *> *stored = defaultLayout();
            ColumnFitter *fitter = fitterWith(forced, stored);
            [fitter fitToWidth:room scale:2];
            [fitter holdWidthsAtRoom:room];
            [fitter noteHeldStepAtRoom:room];
            [fitter setColumns:stored];
            CHECK([fitter holdAgainIfMovedAtRoom:room], "a hold let go counts as moved, even for the same list");
            CHECK(![fitter holdAgainIfMovedAtRoom:room], "then held again");
        }

        g_context = "welcome hold, a new room between two steps" + mode;
        {
            NSArray<ColumnDefinition *> *stored = defaultLayout();
            ColumnFitter *fitter = fitterWith(forced, stored);
            [fitter fitToWidth:room scale:2];
            [fitter holdWidthsAtRoom:room];
            [fitter noteHeldStepAtRoom:room];
            [fitter fitToWidth:room + 40 scale:2];  // the panel widened, or the group column narrowed
            const CGFloat title = stored[2].width, artist = stored[3].width;
            CHECK([fitter holdAgainIfMovedAtRoom:room + 40], "held again at the room the panel has now");
            [fitter fitToWidth:room + 40 + kGroupColumn scale:2];
            [fitter fitToWidth:room + 40 scale:2];
            [fitter restoreHeldWidthsAtRoom:room + 40];
            CHECK_DOUBLE_EQ(stored[2].width, title, "Title as the new room's fit left it before the step");
            CHECK_DOUBLE_EQ(stored[3].width, artist, "and Artist");
            CHECK(![fitter restoreHeldWidthsAtRoom:room], "the old room's hold is gone");
        }

        g_context = "welcome hold, no hold or released" + mode;
        {
            NSArray<ColumnDefinition *> *stored = defaultLayout();
            ColumnFitter *fitter = fitterWith(forced, stored);
            [fitter fitToWidth:room scale:2];
            [fitter noteHeldStepAtRoom:room];
            stored[3].width = 90;
            CHECK(![fitter holdAgainIfMovedAtRoom:room], "a note with no hold kept is no note");
            [fitter holdWidthsAtRoom:room];
            [fitter noteHeldStepAtRoom:room];
            [fitter releaseHeldWidths];
            stored[3].width = 80;
            CHECK(![fitter holdAgainIfMovedAtRoom:room], "released: the note went with the hold");
            CHECK(![fitter restoreHeldWidthsAtRoom:room], "and nothing is held");
        }
    }
}

#pragma mark - The fill column

struct FillRow {
    const char *label;
    std::vector<std::pair<CGFloat, ColumnAlignment>> columns;
    NSInteger expected;
};

void testFillColumnIndex() {
    const ColumnAlignment L = ColumnAlignmentLeft, R = ColumnAlignmentRight, C = ColumnAlignmentCenter;
    g_context = "fillColumnIndexIn, 11 columns";
    CHECK_EQ([ColumnFitter fillColumnIndexIn:elevenColumns()], kElevenFill,
             "the widest left-aligned, not the wider right-aligned one");
    g_context = "fillColumnIndexIn, the default layout";
    CHECK_EQ([ColumnFitter fillColumnIndexIn:defaultLayout()], 2, "Title");

    const std::vector<FillRow> rows = {
        {"all right-aligned", {{100, R}, {300, R}, {50, R}}, 2},
        {"centre and right only", {{80, C}, {300, R}, {60, C}}, 2},
        {"a tie, first", {{200, L}, {300, R}, {200, L}}, 0},
        {"a tie, later", {{50, R}, {120, L}, {120, L}, {90, L}}, 1},
        {"a wider right-aligned column", {{100, L}, {900, R}, {150, L}}, 2},
        {"fractional widths", {{163.37, L}, {163.38, L}, {163.36, L}}, 1},
        {"one column", {{40, R}}, 0},
        {"empty", {}, -1},
    };
    for (const FillRow &row : rows) {
        g_context = std::string("fillColumnIndexIn, ") + row.label;
        NSMutableArray<ColumnDefinition *> *columns = [NSMutableArray array];
        for (size_t i = 0; i < row.columns.size(); i++) {
            [columns addObject:column([NSString stringWithFormat:@"C%zu", i], row.columns[i].first,
                                      row.columns[i].second)];
        }
        CHECK_EQ([ColumnFitter fillColumnIndexIn:columns], row.expected, "the fill column");
        CHECK_EQ(fitterWith(YES, columns).fillIndex, row.expected, "and a forced fitter's fillIndex");
        CHECK_EQ(fitterWith(NO, columns).fillIndex, -1, "and none in classic");
    }
}

}  // namespace

int main() {
    @autoreleasepool {
        testClassicDisplayIsStored();
        testClassicFitsAsStretchFit();
        testForcedDisplayList();
        testForcedSlack();
        testForcedOverflow();
        testForcedWithStretch();
        testRefill();
        testForcedUndrawn();
        testForcedEmpty();
        testHoldFixedPastTheRoom();
        testHoldAfterADrag();
        testHoldKeepsTheRedrawSum();
        testHoldLetGo();
        testHoldFollowsTheUser();
        testFillColumnIndex();
    }
    TEST_MAIN_END();
}
