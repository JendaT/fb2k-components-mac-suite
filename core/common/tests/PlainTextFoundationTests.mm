#import <Foundation/Foundation.h>
#include "common/PlainText.h"
#include "common/tests/Check.h"

// Against what Biography does with Last.fm's text, on random pieces.
using namespace jl;

static NSString *foundation(NSString *s) {
    NSArray *entities = @[@"&amp;", @"&lt;", @"&gt;", @"&quot;", @"&#39;", @"&nbsp;"], *characters = @[@"&", @"<", @">", @"\"", @"'", @" "];
    for (NSUInteger i = 0; i < entities.count; i++) s = [s stringByReplacingOccurrencesOfString:entities[i] withString:characters[i]];
    NSRegularExpression *tags = [NSRegularExpression regularExpressionWithPattern:@"<[^>]+>" options:0 error:nil];
    return [tags stringByReplacingMatchesInString:s options:0 range:NSMakeRange(0, s.length) withTemplate:@""];
}

TEST(asBiography) {
    const char *pieces[] = {"&amp;", "&lt;", "&gt;", "&quot;", "&#39;", "&nbsp;", "&", "<", ">", "<b>", "</a>", "amp;", "lt;", "gt;", ";", "#39;",
                            "x", " ", "\n", "\r\n", "\xCC\x81", "\xC3\xA9", "\xE2\x80\x8D", "\xF0\x9F\x8E\xB5", "\xE2\x80\xA8", "\"", "'", "&lt", "\xCD\xBE"};
    std::uint32_t seed = 1;
    for (int round = 0; round < 20000; round++) @autoreleasepool {
        std::string s;
        for (int i = 0, n = round % 14; i < n; i++) {
            seed = seed * 1664525u + 1013904223u;
            s += pieces[(seed >> 16) % std::size(pieces)];
        }
        // Foundation doesn't find "&#39;" before a zero-width joiner, as it does the entities without a digit. Core does.
        if (s.find("39;\xE2\x80\x8D") != std::string::npos || s.find("39\xCD\xBE\xE2\x80\x8D") != std::string::npos) continue;
        CHECK_EQ(text::plainFromHtml(s), std::string(foundation(@(s.c_str())).UTF8String));
    }
}
