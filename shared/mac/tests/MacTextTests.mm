#include "Bridge.h"
#include "Services.h"
#include "common/tests/Check.h"
#import <CoreText/CoreText.h>
#import <PDFKit/PDFKit.h>
#include <cmath>
#include <random>
__asm__(".linker_option \"-framework\", \"PDFKit\"");
using namespace jl;

namespace {
NSArray<NSString*>* const kLatin = @[@"The", @"Dark", @"Side", @"AVATAR", @"of", @"Příliš", @"žluťoučký", @"To", @"W.", @"(Remastered 2011)", @"-", @"Yo-Yo", @"Moon"];
NSArray<NSString*>* const kOther = @[@"日本語", @"音楽", @"Σίσυφος", @"To", @"Dark", @"🎵", @"👨‍👩‍👧", @"שלום", @"ไทย"];

NSString* words(std::mt19937& random, NSArray<NSString*>* from, unsigned most) {
    NSMutableArray* out = [NSMutableArray array];
    for (unsigned i = 1 + random() % most; i > 0; --i) [out addObject:from[random() % from.count]];
    return [out componentsJoinedByString:@" "];
}

NSString* bare(NSString* s) {
    return [[s componentsSeparatedByCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] componentsJoinedByString:@""].precomposedStringWithCompatibilityMapping;
}
// The characters that a drawing shows, without spaces, as a PDF of it tells them.
NSString* shown(NSString* s, NSDictionary* attributes, NSSize box, NSStringDrawingOptions options) {
    NSMutableData* pdf = [NSMutableData data];
    const CGDataConsumerRef into = CGDataConsumerCreateWithCFData((__bridge CFMutableDataRef)pdf);
    const CGRect page = CGRectMake(0, 0, 2000, 200);
    const CGContextRef c = CGPDFContextCreate(into, &page, nullptr);
    CGPDFContextBeginPage(c, nullptr);
    [NSGraphicsContext saveGraphicsState];
    NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithCGContext:c flipped:NO];
    [s drawWithRect:NSMakeRect(50, 50, box.width, box.height) options:options attributes:attributes context:nil];
    [NSGraphicsContext restoreGraphicsState];
    CGPDFContextEndPage(c);
    CGPDFContextClose(c);
    CGContextRelease(c);
    CGDataConsumerRelease(into);
    return bare([[PDFDocument alloc] initWithData:pdf].string ?: @"");
}
}

TEST(widthsAreThoseOfNSString) {
    const auto text = makeTextMeasurer();
    std::mt19937 random(1);
    for (int i = 0; i < 400; ++i) @autoreleasepool {
        NSString* s = words(random, i % 2 ? kLatin : kOther, 6);
        const double size = 6 + (random() % 200) / 10.0;
        const bool digits = random() % 2;
        NSFont* f = digits ? [NSFont monospacedDigitSystemFontOfSize:size weight:NSFontWeightSemibold] : [NSFont systemFontOfSize:size weight:NSFontWeightRegular];
        const TextMetrics m = text->measure(str(s), {.size = size, .weight = digits ? 600 : 400, .fixedDigits = digits});
        const NSSize expected = [s sizeWithAttributes:@{NSFontAttributeName: f}];
        CHECK_NEAR(m.width, expected.width, 1e-6);                 // the system's own answers differ by that much with emoji
        CHECK_EQ(m.height, expected.height);
        CHECK_EQ(m.ascent, f.ascender);
        CHECK_EQ(m.descent, -f.descender);
        CHECK_EQ(m.capHeight, f.capHeight);
        CHECK_EQ(m.lineHeight, [[NSLayoutManager new] defaultLineHeightForFont:f]);
    }
    CHECK_EQ(text->measure("", {}).width, 0.0);
    CHECK_EQ(text->measure("", {}).height, [@"" sizeWithAttributes:@{NSFontAttributeName: [NSFont systemFontOfSize:13]}].height);
    CHECK_EQ(text->measure("\xFF", {}).width, 0.0);
    CHECK(text->measure("a\nb", {}).height > text->measure("ab", {}).height);
}

TEST(spans) {
    const auto text = makeTextMeasurer();
    const std::string s = "Příliš 🎵 Yo";
    const double whole = text->measure(s, {}).width;
    const TextSpan all = text->span(s, {}, 0, s.size());
    CHECK_EQ(all.x, 0.0);
    CHECK_NEAR(all.width, whole, 0.001);
    const std::size_t music = s.find("🎵");
    const TextSpan before = text->span(s, {}, 0, music), note = text->span(s, {}, music, music + 4), after = text->span(s, {}, music + 4, 1000);
    CHECK_NEAR(before.width, note.x, 0.001);
    CHECK_NEAR(note.x + note.width, after.x, 0.001);
    CHECK_NEAR(after.x + after.width, whole, 0.001);
    CHECK_EQ(text->span(s, {}, music, music + 2).width, 0.0);      // inside a character: from its beginning
    CHECK_EQ(text->span(s, {}, music + 4, music).width, note.width);
    CHECK_EQ(text->span("", {}, 0, 3).width, 0.0);
    const std::string hebrew = "שלום";
    CHECK(text->span(hebrew, {}, 0, 2).x > 0);                     // its first letter is on the right
    // As SimPlaylist's partRects gets them.
    @autoreleasepool {
        const CTLineRef line = CTLineCreateWithAttributedString((__bridge CFAttributedStringRef)[[NSAttributedString alloc] initWithString:@"To AVATAR" attributes:@{NSFontAttributeName: [NSFont systemFontOfSize:13]}]);
        CHECK_EQ(text->span("To AVATAR", {}, 3, 6).x, CTLineGetOffsetForStringIndex(line, 3, nullptr));
        CFRelease(line);
    }
}

// Against what the system draws. In a cell with NSLineBreakByTruncatingTail the ellipsis stands in the place of the first
// character that is gone, and the PDF names that character; with NSStringDrawingTruncatesLastVisibleLine it names the ellipsis.
TEST(cutsWhereTheSystemDoes) {
    NSArray* const latin = [kLatin arrayByAddingObjectsFromArray:@[@"日本語", @"音楽"]];
    const auto tight = makeTextMeasurer(), fitted = makeTextMeasurer(TailCut::Fitted);
    std::mt19937 random(3);
    int cuts = 0, wrongTight = 0, wrongFitted = 0, tooWide = 0;
    for (int i = 0; i < 600; ++i) @autoreleasepool {
        NSString* s = words(random, latin, 7);
        const jl::Font f{.size = 9 + static_cast<double>(random() % 8)};
        const double full = tight->measure(str(s), f).width;
        const double w = i % 3 == 0 ? full - (random() % 100) / 50.0 : 3 + (random() % 3000) / 10.0;
        if (w < 2) continue;
        NSMutableParagraphStyle* tail = [NSMutableParagraphStyle new];
        tail.lineBreakMode = NSLineBreakByTruncatingTail;
        NSDictionary* plain = @{NSFontAttributeName: font(f)};
        NSDictionary* cell = @{NSFontAttributeName: font(f), NSParagraphStyleAttributeName: tail};
        const NSSize box = NSMakeSize(w, [s sizeWithAttributes:plain].height);
        const std::string a = tight->truncated(str(s), f, w), b = fitted->truncated(str(s), f, w);
        cuts += a != str(s);
        NSString* expected = ns(std::string_view(a));
        if (a != str(s)) {
            const NSUInteger kept = expected.length - 1;
            // Without room for one character and the ellipsis a cell shows only the character, or the whole text over its edge.
            if (kept <= [s rangeOfComposedCharacterSequenceAtIndex:0].length) continue;
            CHECK([s hasPrefix:[expected substringToIndex:kept]]);
            expected = [s substringToIndex:NSMaxRange([s rangeOfComposedCharacterSequenceAtIndex:kept])];
        }
        if (![shown(s, cell, box, NSStringDrawingUsesLineFragmentOrigin) isEqualToString:bare(expected)]) ++wrongTight;
        if (![shown(s, plain, box, NSStringDrawingUsesLineFragmentOrigin | NSStringDrawingTruncatesLastVisibleLine) isEqualToString:bare(ns(std::string_view(b)))]) ++wrongFitted;
        if (b != "\u2026" && b != str(s) && b.size() > 6 && fitted->measure(b, f).width > w + 0.01) ++tooWide;
    }
    CHECK(cuts > 200);
    CHECK_EQ(wrongTight, 0);
    CHECK_EQ(wrongFitted, 0);
    CHECK_EQ(tooWide, 0);
    for (const auto& m : {tight, fitted}) {
        CHECK_EQ(m->truncated("Avatar", {}, 1000), "Avatar");
        CHECK_EQ(m->truncated("Avatar", {}, m->measure("Avatar", {}).width), "Avatar");
        CHECK_EQ(m->truncated("Avatar", {}, 0), "\u2026");
        CHECK_EQ(m->truncated("Avatar", {}, -5), "\u2026");
        CHECK_EQ(m->truncated("", {}, 0), "");
        CHECK_EQ(m->truncated("\xFF", {}, 10), "");
    }
}

// In a box of one line only the first line of a text shows, and without an ellipsis if it fits.
TEST(truncatedIsOneLine) {
    const auto tight = makeTextMeasurer(), fitted = makeTextMeasurer(TailCut::Fitted);
    NSMutableParagraphStyle* tail = [NSMutableParagraphStyle new];
    tail.lineBreakMode = NSLineBreakByTruncatingTail;
    const double line = tight->measure("a", {}).height;
    for (NSString* s in @[@"short\nand a long long long second line", @"short\r\nx", @"short\rx", @"short\u2028x", @"short\u2029x", @"short\n", @"Dark Side of the Moon\nx"])
        for (const double w : {53.5, 107.3, 500.0}) @autoreleasepool {
            const std::string a = tight->truncated(str(s), {}, w), b = fitted->truncated(str(s), {}, w);
            NSDictionary* plain = @{NSFontAttributeName: font({})};
            CHECK(a.find_first_of("\r\n") == std::string::npos && a.find("\u2028") == std::string::npos && a.find("\u2029") == std::string::npos);
            if (![s hasPrefix:@"Dark"] || w > 200) CHECK(a == b && (a == "short" || a == "Dark Side of the Moon"));
            CHECK(fitted->measure(b, {}).width <= w + 0.01);
            CHECK_EQ(str(shown(s, plain, NSMakeSize(w, line), NSStringDrawingUsesLineFragmentOrigin | NSStringDrawingTruncatesLastVisibleLine)), str(bare(ns(std::string_view(b)))));
            if (a == b) CHECK_EQ(str(shown(s, @{NSFontAttributeName: font({}), NSParagraphStyleAttributeName: tail}, NSMakeSize(w, line), NSStringDrawingUsesLineFragmentOrigin)), str(bare(ns(std::string_view(a)))));
        }
    CHECK_EQ(tight->truncated("\nabc", {}, 100), "");
}

// The cut is the system's, but the letter before it now ends its word, and that form is wider.
TEST(joinedLettersMayTakeMoreRoom) {
    const auto fitted = makeTextMeasurer(TailCut::Fitted);
    const std::string s = "مرحبا بالعالم مرحبا";
    const double whole = fitted->measure(s, {}).width;
    int wider = 0;
    for (double w = 30; w < whole; w += 0.5) {
        const std::string t = fitted->truncated(s, {}, w);
        CHECK(t.ends_with("\u2026") && s.starts_with(std::string_view(t).substr(0, t.size() - 3)));
        const double over = fitted->measure(t, {}).width - w;
        CHECK(over < 13);                                          // never more than a letter
        wider += over > 0.01;
    }
    CHECK(wider > 0);
}

TEST(wrappedHeightsAreThoseOfTheViews) {
    [NSApplication sharedApplication];
    const auto text = makeTextMeasurer();
    std::mt19937 random(5);
    int wrongLabel = 0, wrongDrawing = 0;
    for (int i = 0; i < 1200; ++i) @autoreleasepool {
        NSMutableString* s = [words(random, i % 2 ? kLatin : kOther, 12) mutableCopy];
        if (i % 5 == 0) [s insertString:@"\n" atIndex:[s rangeOfComposedCharacterSequenceAtIndex:random() % s.length].location];
        if (i % 11 == 0) [s appendString:@"\n"];
        const double w = 20 + (random() % 2500) / 10.0, size = 9 + random() % 8;
        const int lines = static_cast<int>(random() % 4);
        NSTextField* label = [NSTextField wrappingLabelWithString:s];
        label.font = [NSFont systemFontOfSize:size];
        label.maximumNumberOfLines = lines;
        const double h = text->wrappedHeight(str(s), {.size = size}, w, lines);
        // A label keeps 2 points free on each side.
        if (std::fabs([label.cell cellSizeForBounds:NSMakeRect(0, 0, w + 4, 10000)].height - h) > 0.01 && wrongLabel++ < 3) std::printf("%d lines, width %g, size %g: %g [%s]\n", lines, w, size, h, s.UTF8String);
        if (lines == 0 && [s boundingRectWithSize:NSMakeSize(w, CGFLOAT_MAX) options:NSStringDrawingUsesLineFragmentOrigin attributes:@{NSFontAttributeName: label.font} context:nil].size.height != h) ++wrongDrawing;
    }
    CHECK_EQ(wrongLabel, 0);
    CHECK_EQ(wrongDrawing, 0);
    const double line = text->measure("a", {}).height;
    CHECK_EQ(text->wrappedHeight("", {}, 100, 0), line);
    CHECK_EQ(text->wrappedHeight("a\nb\nc", {}, 100, 2), 2 * line);
    CHECK(text->wrappedHeight("abc", {}, 0, 0) >= line);           // too narrow for anything, but no hang
}

TEST(anyThread) {
    const auto text = makeTextMeasurer();
    const double width = text->measure("Dark Side", {}).width;
    makeExecutor()->parallelFor(200, [&](std::size_t i) {
        CHECK_EQ(text->measure("Dark Side", {}).width, width);
        CHECK(text->measure("Dark Side", {.size = 8 + static_cast<double>(i % 50)}).width > 0);
        CHECK(!text->truncated("Dark Side of the Moon", {}, 60).empty());
    });
}
