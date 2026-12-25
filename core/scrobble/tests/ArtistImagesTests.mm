//
//  ArtistImagesTests.mm
//  foo_jl_scrobble_mac
//
//  The search in an artist's page gives the same as the regular expressions
//  of the releases, on pages put together at random. Whole pages with their
//  recorded results are in fixtures/scenarios.txt.
//

#import <Foundation/Foundation.h>

#include "scrobble/ArtistImages.h"

#include <random>

#include "common/tests/Check.h"

static NSString *withRegularExpressions(NSString *html) {
    static NSMutableArray<NSRegularExpression *> *patterns;
    if (!patterns) {
        patterns = [NSMutableArray array];
        for (NSString *p in @[
                 @"header-new-background-image[^>]*style=\"[^\"]*background-image:\\s*url\\(([^)]+)\\)",
                 @"<meta[^>]+property=\"og:image\"[^>]+content=\"([^\"]+)\"",
                 @"<meta[^>]+content=\"([^\"]+)\"[^>]+property=\"og:image\"",
                 @"\"(https://lastfm\\.freetls\\.fastly\\.net/i/u/avatar[^\"]+)\"",
                 @"\"(https://lastfm\\.freetls\\.fastly\\.net/i/u/ar0/[^\"]+)\""
             ])
            [patterns addObject:[NSRegularExpression regularExpressionWithPattern:p options:NSRegularExpressionCaseInsensitive error:nil]];
    }
    for (NSRegularExpression *pattern in patterns) {
        NSTextCheckingResult *match = [pattern firstMatchInString:html options:0 range:NSMakeRange(0, html.length)];
        if (!match) continue;
        NSString *address = [html substringWithRange:[match rangeAtIndex:1]];
        address = [address stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        address = [address stringByReplacingOccurrencesOfString:@"\\/" withString:@"/"];
        if ([address containsString:@"2a96cbd8b46e442fc41c2b86b821562f"]) continue;
        address = [address stringByReplacingOccurrencesOfString:@"avatar170s" withString:@"avatar300s"];
        if ([NSURL URLWithString:address]) return address;
    }
    return nil;
}

TEST(random_pages) {
    static const char *const pieces[] = {
        "header-new-background-image", "Header-New-Background-Image", "style=\"", "STYLE=\"", "background-image:", "background-image:", "url(", "url(", ")", ")",
        "\"", "\"", ">", "<", "<meta", "<META", " ", "\n", "\u00A0", "\u2003", "\u0085", "\v", "property=\"og:image\"", "Property=\"og:image\"", "content=\"", "content=\"",
        "https://lastfm.freetls.fastly.net/i/u/avatar", "https://lastfm.freetls.fastly.net/i/u/ar0/", "170s", "x.jpg", "a", "\\/", "\u0159\U0001F3B5",
        "2a96cbd8b46e442fc41c2b86b821562f",
        // Whole ones, so that a match isn't rare
        "header-new-background-image\" style=\"background-image: url(https://img.example/1.jpg)", "<meta property=\"og:image\" content=\"https://img.example/2.jpg\"",
        "<meta content=\"https://img.example/3.jpg\" property=\"og:image\"", "\"https://lastfm.freetls.fastly.net/i/u/avatar170s/4.jpg\"",
        "\"https://lastfm.freetls.fastly.net/i/u/ar0/5.jpg\""};
    std::mt19937 random(20261225);
    int found = 0;
    for (int i = 0; i < 60000; ++i) {
        @autoreleasepool {
            std::string html;
            for (std::size_t n = 1 + random() % 24; n > 0; --n) html += pieces[random() % std::size(pieces)];
            NSString *expected = withRegularExpressions(@(html.c_str()));
            const std::optional<std::string> got = jl::scrobble::artistImageIn(html);
            found += expected != nil;
            if (got.has_value() == (expected != nil) && (!got || *got == expected.UTF8String)) CHECK(true);
            else jl::test::report(false, __FILE__, __LINE__, "got " + got.value_or("nothing") + ", expected " + (expected.UTF8String ?: "nothing") + " in " + html);
        }
    }
    CHECK(found > 5000);
}
