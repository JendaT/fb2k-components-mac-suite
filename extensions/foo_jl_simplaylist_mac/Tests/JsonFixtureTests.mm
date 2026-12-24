//
//  JsonFixtureTests.mm
//  foo_simplaylist_mac
//
//  What the stored JSON of a scroll position and of a column list reads as, damaged and unusual text included, and the
//  bytes a column list is written back as, over core/simplaylist/tests/fixtures/anchor-json.tsv and columns-json.tsv.
//  ScrollAnchorCodecTests.mm and ColumnDefinitionTests.mm hold the rules; this holds every answer to what was recorded.
//
// TEST_DEPS: src/Core/ScrollAnchorCodec.mm src/Core/ColumnDefinition.mm

#import "../src/Core/ColumnDefinition.h"
#include "../src/Core/ScrollAnchorCodec.h"
#include "FixtureFile.h"

namespace {

std::string number(double value) {
    char text[40];
    std::snprintf(text, sizeof(text), "%.17g", value);
    return text;
}

std::string utf8(NSString *text) { return text ? std::string(text.UTF8String ?: "(not UTF-8)") : "(nil)"; }

std::string describe(NSArray<ColumnDefinition *> *columns) {
    if (!columns) return "none";
    std::string out;
    for (ColumnDefinition *column in columns) {
        out += "[" + utf8(column.identifier) + "|" + utf8(column.name) + "|" + utf8(column.pattern) + "|" +
               number(column.width) + "|" + std::to_string((long)column.alignment) + "|" +
               (column.autoResize ? "stretch" : "fixed") + "|" + std::to_string((long)column.kind) + "]";
    }
    return out;
}

}  // namespace

int main() {
    @autoreleasepool {
        g_context = "anchors";
        fixture::checkTable("anchor-json.tsv", 1, [](const fixture::Fields &in) {
            const std::optional<simplaylist::ScrollAnchor> anchor = simplaylist::decodeScrollAnchor(in[0]);
            if (!anchor) return fixture::Fields{"none"};
            return fixture::Fields{std::to_string(anchor->index), number(anchor->offset), simplaylist::encodeScrollAnchor(*anchor)};
        });

        g_context = "columns";
        fixture::checkTable("columns-json.tsv", 1, [](const fixture::Fields &in) {
            // As the store hands it over: stringWithUTF8String:, so nil for what isn't UTF-8.
            NSString *stored = [NSString stringWithUTF8String:in[0].c_str()];
            NSUInteger skipped = 0;
            NSArray<ColumnDefinition *> *columns = [ColumnDefinition parseColumnsJSON:stored skippedEntries:&skipped];
            return fixture::Fields{describe(columns), std::to_string(skipped),
                                   utf8([ColumnDefinition columnsToJSON:columns ?: @[] overJSON:stored])};
        });
    }
    TEST_MAIN_END();
}
