//
//  SortOrderTests.mm
//  core/bpm
//
//  The order of the review window's rows for each sorted column, as recorded
//  in fixtures/sort_order.txt: text by NSString's compare:, letters with
//  accents in one or two characters alike, equal rows in the order they had,
//  columns clicked earlier as secondary keys. This checks the recording against
//  Foundation, and the review model against Foundation on many invented titles;
//  ReviewModelTests has the model against the recording.
//
//  Lines, tab-separated: "row", title, tag, new, vs. tag, source; and "order",
//  the keys with + or -, the row numbers. A number that is missing is "-".
//
//  `SortOrderTests --record <file>` writes the file with the orders of today.
//

#import <Foundation/Foundation.h>

#include "bpm/ReviewModel.h"
#include "bpm/tests/TestHarness.h"

@interface Row : NSObject
@property (nonatomic) NSUInteger number;
@property (nonatomic, copy) NSString *title, *comparisonText, *sourceText;
@property (nonatomic) double currentSortKey, valueSortKey;
@end
@implementation Row
@end

static double number(NSString *text) { return [text isEqualToString:@"-"] ? -1.0 : text.doubleValue; }

// The window's columns make their descriptors the same way
static NSString *orderOf(NSArray<Row *> *rows, NSString *keys) {
    NSMutableArray<NSSortDescriptor *> *descriptors = [NSMutableArray array];
    for (NSString *key in [keys componentsSeparatedByString:@" "]) {
        [descriptors addObject:[NSSortDescriptor sortDescriptorWithKey:[key substringToIndex:key.length - 1] ascending:[key hasSuffix:@"+"]]];
    }
    return [[[rows sortedArrayUsingDescriptors:descriptors] valueForKeyPath:@"number.stringValue"] componentsJoinedByString:@" "];
}

static bool comesFirst(const char *a, const char *b) {
    jl::bpm::ReviewModel model({ { {}, b, "b" }, { {}, a, "a" } });
    const jl::bpm::ReviewSort key[] = { { jl::bpm::ReviewColumn::Track } };
    model.sort(key);
    return model.cell(0, jl::bpm::ReviewColumn::Track).help == "a";
}

// Titles of a few characters from groups that Foundation might treat in its
// own way. Left out: pairs that compare: puts in another order when they are
// swapped ("a\u00E1" and "\u00E1", each after the other). The pieces also
// leave out where the model differs from it: some titles whose letters carry
// combining marks that have no one-character form, as in Hindi, Thai, vocalised
// Arabic and pointed Hebrew, or a mark below after one above. There the model
// goes by the characters of the decomposed text; ReviewModelTests has examples.
static void testModelAgainstFoundation() {
    g_context = "model";
    NSArray<NSString *> *pieces = @[
        @"a", @"A", @"b", @"z", @" ", @"-", @"1", @"10", @"\u0301", @"\u0302", @"\u00E1", @"\u1EAD", @"\u00C5", @"\u212B", @"\u00DF",
        @"\u0130", @"\u0131", @"\uFF21", @"\uFB01", @"\u00AD", @"\u200B", @"\u200D", @"\uFEFF", @"\u3042", @"\u304C", @"\u304B\u3099", @"\uAC01",
        @"\u1100\u1161\u11A8", @"\u0416", @"\u0439", @"\u0438\u0306", @"\u0E40\u0E01", @"\u0915\u093C", @"\uFF5E", @"\U0001D504", @"\U0001F319",
        @"\U0001F468\u200D\U0001F469", @"\u2126", @"\u03A9", @"\n", @"\t"
    ];
    uint32_t seed = 20261225;
    auto next = [&seed](NSUInteger below) {
        seed = seed * 1664525u + 1013904223u;
        return static_cast<NSUInteger>((seed >> 8) % below);
    };
    auto title = [&] {
        NSMutableString *text = [NSMutableString string];
        for (NSUInteger n = next(5); n > 0; n--) [text appendString:pieces[next(pieces.count)]];
        return text;
    };
    int different = 0, swapped = 0;
    for (int i = 0; i < 40000; i++) {
        @autoreleasepool {
            const char *a = title().UTF8String, *b = title().UTF8String;
            const NSComparisonResult there = [@(a) compare:@(b)], back = [@(b) compare:@(a)];
            if (there != -back) {
                swapped++;
                continue;
            }
            const bool before = comesFirst(a, b), after = comesFirst(b, a);
            if (before == (there == NSOrderedAscending) && after == (there == NSOrderedDescending)) continue;
            if (different++ < 5) printf("    %s and %s: Foundation %ld\n", a, b, static_cast<long>(there));
        }
    }
    CHECK_EQ(different, 0, "Foundation's order");
    CHECK(swapped < 400, "few pairs left out");
}

int main(int argc, char **argv) {
    @autoreleasepool {
        const bool record = argc == 3 && strcmp(argv[1], "--record") == 0;
        NSString *path = [[@__FILE__ stringByDeletingLastPathComponent] stringByAppendingPathComponent:@"fixtures/sort_order.txt"];
        NSString *text = [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil];
        g_context = "fixture";
        CHECK(text.length > 0, "can be read");

        NSMutableArray<Row *> *rows = [NSMutableArray array];
        NSMutableArray<NSString *> *lines = [NSMutableArray array];
        NSUInteger orders = 0;
        for (NSString *line in [text componentsSeparatedByString:@"\n"]) {
            NSArray<NSString *> *fields = [line componentsSeparatedByString:@"\t"];
            if ([fields[0] isEqualToString:@"row"] && fields.count == 6) {
                Row *row = [Row new];
                row.number = rows.count;
                row.title = fields[1];
                row.currentSortKey = number(fields[2]);
                row.valueSortKey = number(fields[3]);
                row.comparisonText = fields[4];
                row.sourceText = fields[5];
                [rows addObject:row];
                [lines addObject:line];
            } else if ([fields[0] isEqualToString:@"order"] && fields.count == 3) {
                NSString *order = orderOf(rows, fields[1]);
                g_context = fields[1].UTF8String;
                if (!record) CHECK([order isEqualToString:fields[2]], "the recorded order");
                [lines addObject:[@[ @"order", fields[1], order ] componentsJoinedByString:@"\t"]];
                orders++;
            } else {
                g_context = "fixture";
                CHECK(line.length == 0, "every line is a row or an order");
            }
        }
        if (record) {
            [[[lines componentsJoinedByString:@"\n"] stringByAppendingString:@"\n"]
                writeToFile:@(argv[2]) atomically:YES encoding:NSUTF8StringEncoding error:nil];
            return 0;
        }
        testModelAgainstFoundation();
        g_context = "fixture";
        CHECK(rows.count == 36 && orders == 12, "all rows and orders were there");
        TEST_MAIN_END();
    }
}
