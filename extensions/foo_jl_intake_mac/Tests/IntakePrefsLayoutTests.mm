//
//  IntakePrefsLayoutTests.mm
//  foo_jl_intake_mac
//
//  The preferences page's card layout (Core/IntakePrefsLayout.h): the page
//  widths (342, 660, 978) and card 8's width (302 at 1 column, 620 at 2 and
//  3); the column rule at each threshold from each count (a column more 16 pt
//  past where it fits, one fewer once the page does not fit), clamped, NaN
//  and anything under 342 to one column, stable and never wider than the
//  width from 342 up, and the counts at the coordinator's pane widths; the
//  cards' frames at 1, 2 and 3 columns from the column table, card 8 under
//  the tallest column; a card that grows moves only the cards under it in
//  its column, and card 8 when its column is or becomes the tallest; bad
//  heights and tops; and over seeded random heights, no two cards overlap
//  and all stay inside the page's margins.
//

#import <Foundation/Foundation.h>

#include "../src/Core/IntakePrefsLayout.h"
#include "TestHarness.h"

#include <cmath>
#include <cstdint>
#include <limits>
#include <string>

using namespace intake::prefs_layout;

namespace {

const double kNaN = std::numeric_limits<double>::quiet_NaN();
const double kInf = std::numeric_limits<double>::infinity();

void checkFrame(const CardFrame &f, double x, double y, double width, double height, const std::string &what) {
    CHECK_FLOAT_EQ(f.x, x, (what + " x").c_str());
    CHECK_FLOAT_EQ(f.y, y, (what + " y").c_str());
    CHECK_FLOAT_EQ(f.width, width, (what + " width").c_str());
    CHECK_FLOAT_EQ(f.height, height, (what + " height").c_str());
}

std::string cardName(int card) {
    return "card " + std::to_string(card + 1);
}

// The heights the frame tables below are worked out from.
const CardHeights kHeights = {120, 90, 200, 150, 260, 210, 180, 170};
const double kTop = 70;

void testWidths() {
    g_context = "widths";
    CHECK_FLOAT_EQ(pageWidth(1), 342, "one column");
    CHECK_FLOAT_EQ(pageWidth(2), 660, "two columns");
    CHECK_FLOAT_EQ(pageWidth(3), 978, "three columns");
    CHECK_FLOAT_EQ(kInnerWidth, 274, "a card's content");
    struct Row {
        int columns;
        double wide;
    };
    const Row rows[] = {{1, 302}, {2, 620}, {3, 620}, {0, 302}, {-4, 302}, {4, 620}, {99, 620}};
    for (const Row &row : rows) {
        g_context = "wide card at " + std::to_string(row.columns);
        CHECK_FLOAT_EQ(wideCardWidth(row.columns), row.wide, "card 8's width");
    }
    g_context = "column x";
    CHECK_FLOAT_EQ(columnX(0), 20, "first column");
    CHECK_FLOAT_EQ(columnX(1), 338, "second column");
    CHECK_FLOAT_EQ(columnX(2), 656, "third column");
    CHECK_FLOAT_EQ(columnX(2) + kColumnWidth + kMargin, pageWidth(3), "the third column ends a margin from the edge");
}

void testColumnTable() {
    g_context = "column table";
    // The table as the plan's column table writes it, card by card.
    const int expected[3][7] = {
        {0, 0, 0, 0, 0, 0, 0},
        {0, 0, 0, 1, 1, 0, 1},
        {0, 0, 0, 1, 1, 2, 2},
    };
    for (int n = 1; n <= 3; n++) {
        for (int card = 0; card < kColumnCardCount; card++) {
            g_context = cardName(card) + " at " + std::to_string(n);
            CHECK_EQ(cardColumn(card, n), expected[n - 1][card], "its column");
        }
    }
    g_context = "column table, outside";
    CHECK_EQ(cardColumn(kIncomeCard, 3), 0, "card 8 has column 0's x");
    CHECK_EQ(cardColumn(-1, 2), 0, "no card: 0");
    CHECK_EQ(cardColumn(kColoursCard, 0), 0, "columns under 1 clamp to 1");
    CHECK_EQ(cardColumn(kColoursCard, 9), 2, "columns over 3 clamp to 3");
    CHECK(cardColumnsValid(), "the table is valid");
}

void testColumnsForWidth() {
    struct Row {
        double usable;
        int current;
        int expected;
        const char *what;
    };
    const double eps = 0.01;
    const Row rows[] = {
        // From one column: two at 660 + 16, three at 978 + 16.
        {pageWidth(2) + kColumnHysteresis, 1, 2, "1: two at exactly 676"},
        {pageWidth(2) + kColumnHysteresis - eps, 1, 1, "1: just under 676 stays"},
        {pageWidth(2), 1, 1, "1: 660 fits two but stays"},
        {pageWidth(3) + kColumnHysteresis, 1, 3, "1: three at exactly 994"},
        {pageWidth(3) + kColumnHysteresis - eps, 1, 2, "1: just under 994 gives two"},
        {pageWidth(1), 1, 1, "1: exactly 342"},
        {pageWidth(1) - eps, 1, 1, "1: under 342 stays at one"},
        // From two: one under 660, three at 994.
        {pageWidth(2), 2, 2, "2: exactly 660 stays"},
        {pageWidth(2) - eps, 2, 1, "2: just under 660 drops to one"},
        {pageWidth(3), 2, 2, "2: 978 fits three but stays"},
        {pageWidth(3) + kColumnHysteresis - eps, 2, 2, "2: just under 994 stays"},
        {pageWidth(3) + kColumnHysteresis, 2, 3, "2: three at exactly 994"},
        // From three: two under 978, one under 660.
        {pageWidth(3), 3, 3, "3: exactly 978 stays"},
        {pageWidth(3) - eps, 3, 2, "3: just under 978 drops to two"},
        {pageWidth(2), 3, 2, "3: exactly 660 gives two"},
        {pageWidth(2) - eps, 3, 1, "3: just under 660 drops to one"},
        {5000, 3, 3, "3: never more than three"},
        // Outside the range.
        {kNaN, 1, 1, "NaN from 1"},
        {kNaN, 2, 1, "NaN from 2"},
        {kNaN, 3, 1, "NaN from 3"},
        {kInf, 1, 3, "+inf"},
        {-kInf, 3, 1, "-inf"},
        {300, 3, 1, "below 342 from 3"},
        {0, 2, 1, "zero"},
        {-50, 2, 1, "negative"},
        {800, 0, 2, "current 0 clamps to 1"},
        {800, -7, 2, "current -7 clamps to 1"},
        {800, 9, 2, "current 9 clamps to 3"},
        // The coordinator's panes (2026-11-27), less a 15 pt legacy scroller.
        {622.5 - 15, 1, 1, "pane 622.5 from 1"},
        {622.5 - 15, 2, 1, "pane 622.5 from 2"},
        {622.5 - 15, 3, 1, "pane 622.5 from 3"},
        {983.5 - 15, 1, 2, "pane 983.5 from 1"},
        {983.5 - 15, 2, 2, "pane 983.5 from 2"},
        {983.5 - 15, 3, 2, "pane 983.5 from 3"},
        {1524.5 - 15, 1, 3, "pane 1524.5 from 1"},
        {1524.5 - 15, 2, 3, "pane 1524.5 from 2"},
        {1524.5 - 15, 3, 3, "pane 1524.5 from 3"},
    };
    for (const Row &row : rows) {
        g_context = std::string("columnsForWidth: ") + row.what;
        CHECK_EQ(columnsForWidth(row.usable, row.current), row.expected, "columns");
    }

    // Over every width: in range, stable, never wider than the width from
    // 342 up, never fewer for more width, and one more only past the
    // hysteresis.
    g_context = "columnsForWidth sweep";
    int bad = 0;
    for (int current = 1; current <= 3; current++) {
        int previous = 1;
        for (double usable = 0; usable <= 1400; usable += 0.5) {
            const int n = columnsForWidth(usable, current);
            if (n < 1 || n > 3) bad++;
            if (columnsForWidth(usable, n) != n) bad++;                     // stable
            if (usable >= pageWidth(1) && pageWidth(n) > usable) bad++;    // fits
            if (n < previous) bad++;                                        // monotonic
            if (n > current && usable < pageWidth(n) + kColumnHysteresis) bad++;  // hysteresis
            if (n < current && usable >= pageWidth(current)) bad++;         // drops only when it does not fit
            previous = n;
        }
    }
    CHECK_EQ(bad, 0, "violations");
}

void testFramesOneColumn() {
    g_context = "1 column";
    const PageLayout l = cardFrames(kHeights, 1, kTop);
    CHECK_EQ(l.columns, 1, "columns");
    const double y[8] = {70, 206, 312, 528, 694, 970, 1196, 1392};
    for (int card = 0; card < kCardCount; card++) {
        checkFrame(l.cards[card], 20, y[card], 302, kHeights[card], cardName(card));
    }
    CHECK_FLOAT_EQ(l.width, 342, "page width");
    CHECK_FLOAT_EQ(l.height, 1392 + 170 + 20, "page height: card 8's bottom + 20");
}

void testFramesTwoColumns() {
    g_context = "2 columns";
    const PageLayout l = cardFrames(kHeights, 2, kTop);
    CHECK_EQ(l.columns, 2, "columns");
    // Column 1: 1, 2, 3, 6; column 2: 4, 5, 7.
    checkFrame(l.cards[kToolCard], 20, 70, 302, 120, "card 1");
    checkFrame(l.cards[kRulesCard], 20, 206, 302, 90, "card 2");
    checkFrame(l.cards[kStatusCard], 20, 312, 302, 200, "card 3");
    checkFrame(l.cards[kColoursCard], 20, 528, 302, 210, "card 6");
    checkFrame(l.cards[kWatchedCard], 338, 70, 302, 150, "card 4");
    checkFrame(l.cards[kShareLibraryCard], 338, 236, 302, 260, "card 5");
    checkFrame(l.cards[kBehaviourCard], 338, 512, 302, 180, "card 7");
    // Column 1 ends at 738, column 2 at 692.
    checkFrame(l.cards[kIncomeCard], 20, 754, 620, 170, "card 8");
    CHECK_FLOAT_EQ(l.width, 660, "page width");
    CHECK_FLOAT_EQ(l.height, 944, "page height");
}

void testFramesThreeColumns() {
    g_context = "3 columns";
    const PageLayout l = cardFrames(kHeights, 3, kTop);
    CHECK_EQ(l.columns, 3, "columns");
    // Column 1: 1, 2, 3; column 2: 4, 5; column 3: 6, 7.
    checkFrame(l.cards[kToolCard], 20, 70, 302, 120, "card 1");
    checkFrame(l.cards[kRulesCard], 20, 206, 302, 90, "card 2");
    checkFrame(l.cards[kStatusCard], 20, 312, 302, 200, "card 3");
    checkFrame(l.cards[kWatchedCard], 338, 70, 302, 150, "card 4");
    checkFrame(l.cards[kShareLibraryCard], 338, 236, 302, 260, "card 5");
    checkFrame(l.cards[kColoursCard], 656, 70, 302, 210, "card 6");
    checkFrame(l.cards[kBehaviourCard], 656, 296, 302, 180, "card 7");
    // Columns end at 512, 496 and 476.
    checkFrame(l.cards[kIncomeCard], 20, 528, 620, 170, "card 8");
    CHECK_FLOAT_EQ(l.width, 978, "page width");
    CHECK_FLOAT_EQ(l.height, 718, "page height");
}

// Card 8 goes under whichever column is tallest.
void testWideCardUnderTallest() {
    struct Row {
        int columns;
        int grow;       // the card made tall
        double height;  // its height
        double wideY;   // card 8's y
        const char *what;
    };
    const Row rows[] = {
        // 3 columns: column 2 tallest through card 5 (236 + 600 = 836).
        {3, kShareLibraryCard, 600, 852, "3: column 2 tallest"},
        // 3 columns: column 3 tallest through card 7 (296 + 500 = 796).
        {3, kBehaviourCard, 500, 812, "3: column 3 tallest"},
        // 3 columns: column 1 tallest through card 1 (70 + 400 ends at 470,
        // so 2 and 3 move: 486 + 90 = 576, 592 + 200 = 792).
        {3, kToolCard, 400, 808, "3: column 1 tallest"},
        // 2 columns: column 2 tallest through card 7 (512 + 400 = 912).
        {2, kBehaviourCard, 400, 928, "2: column 2 tallest"},
        // 2 columns: column 1 already tallest; card 6 grows it (528 + 300).
        {2, kColoursCard, 300, 844, "2: column 1 tallest"},
    };
    for (const Row &row : rows) {
        g_context = std::string("wide card: ") + row.what;
        CardHeights heights = kHeights;
        heights[row.grow] = row.height;
        const PageLayout l = cardFrames(heights, row.columns, kTop);
        CHECK_FLOAT_EQ(l.cards[kIncomeCard].y, row.wideY, "card 8's y");
        CHECK_FLOAT_EQ(l.cards[kIncomeCard].x, kMargin, "card 8 at the margin");
        CHECK_FLOAT_EQ(l.height, row.wideY + 170 + kMargin, "page height");
        double tallest = 0;
        for (int card = 0; card < kColumnCardCount; card++) tallest = std::max(tallest, l.cards[card].bottom());
        CHECK_FLOAT_EQ(l.cards[kIncomeCard].y, tallest + kCardGap, "card 8 a gap under the tallest column");
    }
}

// A card that grows moves the cards under it in its own column by as much,
// nothing else, and card 8 by what the tallest column gained.
void testGrowingCard() {
    const double delta = 37;
    for (int n = 1; n <= 3; n++) {
        const PageLayout before = cardFrames(kHeights, n, kTop);
        double oldBottom[3] = {0, 0, 0};
        for (int card = 0; card < kColumnCardCount; card++) {
            const int column = cardColumn(card, n);
            oldBottom[column] = std::max(oldBottom[column], before.cards[card].bottom());
        }
        for (int grow = 0; grow < kColumnCardCount; grow++) {
            g_context = "grow " + cardName(grow) + " at " + std::to_string(n);
            CardHeights heights = kHeights;
            heights[grow] += delta;
            const PageLayout after = cardFrames(heights, n, kTop);
            const int growColumn = cardColumn(grow, n);
            for (int card = 0; card < kColumnCardCount; card++) {
                const bool below = card > grow && cardColumn(card, n) == growColumn;
                const std::string what = cardName(card);
                CHECK_FLOAT_EQ(after.cards[card].x, before.cards[card].x, (what + " keeps its x").c_str());
                CHECK_FLOAT_EQ(after.cards[card].y, before.cards[card].y + (below ? delta : 0),
                               (what + (below ? " moves down by the growth" : " stays")).c_str());
                CHECK_FLOAT_EQ(after.cards[card].height, kHeights[card] + (card == grow ? delta : 0),
                               (what + " height").c_str());
            }
            double newBottom[3] = {oldBottom[0], oldBottom[1], oldBottom[2]};
            newBottom[growColumn] += delta;
            const double oldTallest = std::max({oldBottom[0], oldBottom[1], oldBottom[2]});
            const double newTallest = std::max({newBottom[0], newBottom[1], newBottom[2]});
            CHECK_FLOAT_EQ(after.cards[kIncomeCard].y, before.cards[kIncomeCard].y + (newTallest - oldTallest),
                           "card 8 moves by what the tallest column gained");
            CHECK_FLOAT_EQ(after.height, before.height + (newTallest - oldTallest), "the page grows as card 8 moves");
        }
    }

    // The worked cases at 2 columns (column 1 ends at 738, column 2 at 692).
    struct Row {
        int grow;
        double by;
        double wideMove;
        const char *what;
    };
    const Row rows[] = {
        {kToolCard, 37, 37, "card 1 in the tallest column: card 8 follows"},
        {kWatchedCard, 37, 0, "card 4: column 2 still shorter (729), card 8 stays"},
        {kWatchedCard, 100, 54, "card 4 by 100: column 2 tallest (792), card 8 moves 54"},
    };
    const PageLayout before = cardFrames(kHeights, 2, kTop);
    for (const Row &row : rows) {
        g_context = std::string("grow at 2: ") + row.what;
        CardHeights heights = kHeights;
        heights[row.grow] += row.by;
        const PageLayout after = cardFrames(heights, 2, kTop);
        CHECK_FLOAT_EQ(after.cards[kIncomeCard].y - before.cards[kIncomeCard].y, row.wideMove, "card 8's move");
    }

    // Card 8 growing moves nothing but the page's bottom.
    g_context = "grow card 8";
    CardHeights heights = kHeights;
    heights[kIncomeCard] += delta;
    for (int n = 1; n <= 3; n++) {
        const PageLayout a = cardFrames(kHeights, n, kTop);
        const PageLayout b = cardFrames(heights, n, kTop);
        for (int card = 0; card < kCardCount; card++) {
            CHECK_FLOAT_EQ(b.cards[card].y, a.cards[card].y, (cardName(card) + " stays").c_str());
        }
        CHECK_FLOAT_EQ(b.height, a.height + delta, "page height");
    }
}

void testBadInputs() {
    g_context = "bad inputs";
    CardHeights heights = kHeights;
    heights[kToolCard] = kNaN;
    heights[kRulesCard] = -40;
    heights[kIncomeCard] = kInf;
    const PageLayout l = cardFrames(heights, 1, kTop);
    CHECK_FLOAT_EQ(l.cards[kToolCard].height, 0, "NaN height counts as 0");
    CHECK_FLOAT_EQ(l.cards[kRulesCard].height, 0, "negative height counts as 0");
    CHECK_FLOAT_EQ(l.cards[kRulesCard].y, 70 + 16, "card 2 a gap under the empty card 1");
    CHECK_FLOAT_EQ(l.cards[kIncomeCard].height, 0, "infinite height counts as 0");
    CHECK(std::isfinite(l.height), "the page's height stays finite");

    const PageLayout nanTop = cardFrames(kHeights, 2, kNaN);
    CHECK_FLOAT_EQ(nanTop.cards[kToolCard].y, kMargin, "NaN top: the cards start at the margin");
    CHECK_FLOAT_EQ(nanTop.cards[kWatchedCard].y, kMargin, "and so does column 2");

    const PageLayout low = cardFrames(kHeights, 0, kTop);
    CHECK_EQ(low.columns, 1, "0 columns clamp to 1");
    CHECK_FLOAT_EQ(low.width, 342, "page width at 1");
    CHECK_FLOAT_EQ(low.cards[kIncomeCard].width, 302, "card 8 one column wide");
    const PageLayout high = cardFrames(kHeights, 7, kTop);
    CHECK_EQ(high.columns, 3, "7 columns clamp to 3");
    CHECK_FLOAT_EQ(high.width, 978, "page width at 3");
}

// Over random heights: no two cards overlap (cards a column apart at least
// kCardGap apart), every card sits inside the page's margins, card 8 under
// every column card, and the page ends kMargin under card 8.
void testRandomHeights() {
    g_context = "random heights";
    uint64_t state = 0x9E3779B97F4A7C15ull;
    auto next = [&state]() {
        state ^= state << 13;
        state ^= state >> 7;
        state ^= state << 17;
        return state;
    };
    int bad = 0;
    for (int round = 0; round < 2000; round++) {
        CardHeights heights;
        for (double &h : heights) h = (double)(next() % 600);
        const int n = 1 + (int)(next() % 3);
        const double top = 40 + (double)(next() % 60);
        const PageLayout l = cardFrames(heights, n, top);
        for (int a = 0; a < kCardCount; a++) {
            const CardFrame &f = l.cards[a];
            if (f.x < kMargin || f.x + f.width > l.width - kMargin + 1e-9) bad++;
            if (f.y < top || f.bottom() > l.height - kMargin + 1e-9) bad++;
            for (int b = a + 1; b < kCardCount; b++) {
                const CardFrame &g = l.cards[b];
                const bool apartX = f.x + f.width + kColumnGap <= g.x + 1e-9 || g.x + g.width + kColumnGap <= f.x + 1e-9;
                const bool apartY = f.bottom() + kCardGap <= g.y + 1e-9 || g.bottom() + kCardGap <= f.y + 1e-9;
                if (!apartX && !apartY) bad++;
            }
            if (a < kColumnCardCount && l.cards[kIncomeCard].y < f.bottom() + kCardGap - 1e-9) bad++;
        }
        if (std::fabs(l.height - (l.cards[kIncomeCard].bottom() + kMargin)) > 1e-9) bad++;
        if (l.width != pageWidth(n)) bad++;
    }
    CHECK_EQ(bad, 0, "violations");
}

}  // namespace

int main() {
    @autoreleasepool {
        testWidths();
        testColumnTable();
        testColumnsForWidth();
        testFramesOneColumn();
        testFramesTwoColumns();
        testFramesThreeColumns();
        testWideCardUnderTallest();
        testGrowingCard();
        testBadInputs();
        testRandomHeights();
    }
    TEST_MAIN_END();
}
