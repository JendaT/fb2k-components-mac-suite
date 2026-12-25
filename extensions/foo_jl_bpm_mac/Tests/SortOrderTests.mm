//
//  SortOrderTests.mm
//  foo_jl_bpm_mac
//
//  The order of the review window's rows for each sorted column, as recorded
//  in fixtures/sort_order.txt: text by NSString's compare:, letters with
//  accents in one or two characters alike, equal rows in the order they had,
//  columns clicked earlier as secondary keys. This checks the recording against
//  Foundation; it doesn't run the window's own rows and columns.
//
//  Lines, tab-separated: "row", title, tag, new, vs. tag, source; and "order",
//  the keys with + or -, the row numbers. A number that is missing is "-".
//
//  `SortOrderTests --record <file>` writes the file with the orders of today.
//

#import <Foundation/Foundation.h>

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
        g_context = "fixture";
        CHECK(rows.count == 36 && orders == 12, "all rows and orders were there");
        TEST_MAIN_END();
    }
}
