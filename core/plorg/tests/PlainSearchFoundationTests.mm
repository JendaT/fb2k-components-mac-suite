//
//  PlainSearchFoundationTests.mm
//  foo_plorg
//
//  PlainSearch against the NSString methods that wrote today's files and names.
//

#include "common/tests/Check.h"
#include "plorg/PlainSearch.h"
#include "plorg/tests/TreeCases.h"

#import <Foundation/Foundation.h>

#include <string>
#include <vector>

using namespace jl::plorg;

namespace {

NSString *ns(const std::string &s) {
    return [[NSString alloc] initWithBytes:s.data() length:s.size() encoding:NSUTF8StringEncoding];
}
std::string str(NSString *s) {
    NSData *utf8 = [s dataUsingEncoding:NSUTF8StringEncoding];
    return std::string(static_cast<const char *>(utf8.bytes), utf8.length);
}

} // namespace

TEST(sameAsFoundation) {
    tree_cases::Random r(7);
    const std::vector<std::string> needles = {"\"", "\\", "\\\"", "\u00BB", "\u00BB\u00BB", " \u00BB ", "%count%", "$if(", "true", "- folder:"};
    size_t found = 0, joined = 0;
    for (int i = 0; i < 20000; i++) {
        @autoreleasepool {
            // A mark at the start is lost on the way into an NSString.
            const std::string s = 'x' + tree_cases::oddText(r) + tree_cases::oddText(r);
            const std::string &needle = r.of(needles);
            const bool has = contains(s, needle);
            CHECK(has == [ns(s) containsString:ns(needle)]);
            CHECK_EQ(replaced(s, needle, "<>"), str([ns(s) stringByReplacingOccurrencesOfString:ns(needle) withString:@"<>"]));
            std::vector<std::string> parts;
            for (NSString *part in [ns(s) componentsSeparatedByString:ns(needle)]) parts.push_back(str(part));
            CHECK(splitAt(s, needle) == parts);
            found += has;
            joined += !has && s.find(needle) != std::string::npos;
        }
    }
    CHECK(found > 1000 && joined > 10);                            // both kinds were there
}
