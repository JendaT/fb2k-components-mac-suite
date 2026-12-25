#import <Foundation/Foundation.h>
#include "queue_manager/QueueDrop.h"
#include "common/tests/Check.h"
#include <algorithm>
#include <random>

using namespace jl;
using namespace jl::queue_manager;

// The panel's code from before it was in core, on NSString, against today's.
namespace {
std::vector<std::string> oldLinks(NSString* text) {
    std::vector<std::string> out;
    for (NSString* line in [text componentsSeparatedByString:@"\n"]) {
        NSString* trimmed = [line stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if ([trimmed hasPrefix:@"tidal://track/"]) out.push_back(trimmed.UTF8String);
    }
    return out;
}
std::vector<std::size_t> oldRows(NSArray<NSString*>* texts) {
    std::vector<std::size_t> rows;
    for (NSString* text in texts) {
        const NSInteger row = text.integerValue;
        if (row >= 0) rows.push_back(static_cast<std::size_t>(row));
    }
    std::sort(rows.begin(), rows.end());
    rows.erase(std::unique(rows.begin(), rows.end()), rows.end());
    return rows;
}
template <class T> const T& pick(std::mt19937& random, const std::vector<T>& from) { return from[random() % from.size()]; }
}

TEST(textDropsAsFoundation) {
    const std::vector<std::string> parts = {
        "tidal://track/", "tidal://track/", "tidal://", "track/", "TIDAL://track/", "12", "7", "a", "/", "\n", "\n", "\n", "\r", "\r\n", " ", "\t",
        "\xC2\xA0", "\xC2\x85", "\xE2\x80\xA8", "\xE3\x80\x80", "\xE2\x80\x8B", "\xE2\x80\x8D", "\xCC\x81", "\xEF\xB8\x8F", "\xC2\xAD", "\xF0\x9F\x8E\xB5", "\v", "\f",
    };
    std::mt19937 random(1);
    int links = 0, hovers = 0;
    for (int i = 0; i < 100000; ++i) {
        std::string text;
        for (std::size_t n = random() % 9; n > 0; --n) text += pick(random, parts);
        @autoreleasepool {
            NSString* old = @(text.c_str());
            const std::vector<std::string> wanted = oldLinks(old);
            const bool hover = [old containsString:@"tidal://track/"];
            if (trackLinks(text) != wanted) CHECK_EQ(text, "the same links");
            if ((hoverEffect(DropKind::Text, text) == DropEffect::Copy) != hover) CHECK_EQ(text, "the same hover");
            links += static_cast<int>(wanted.size());
            hovers += hover;
        }
    }
    CHECK(links > 10000);
    CHECK(hovers > 10000);
}

TEST(rowsAsFoundation) {
    const std::vector<std::string> texts = {"0", "1", "12", "-1", "007", " 5", "+6", "3x", "x", "", "99999999999999999999", "-99999999999999999999", "4.9"};
    std::mt19937 random(2);
    bool same = true;
    for (int i = 0; i < 2000; ++i) @autoreleasepool {
        std::vector<std::string> some;
        NSMutableArray<NSString*>* old = [NSMutableArray array];
        for (std::size_t n = random() % 6; n > 0; --n) {
            some.push_back(pick(random, texts));
            [old addObject:@(some.back().c_str())];
        }
        same = same && draggedRows(some) == oldRows(old);
    }
    CHECK(same);
}
