#define JL_DEPENDENCY_PREFIX JlTest
#include "../../jl_dependency/JLComponentInstaller.mm"
#include "common/tests/Check.h"

// GitHub's answers read by the Mac's installer and by the core, damaged ones included.

namespace {
std::string shownRelease(const Release &r) {
    std::string s = r.tag + "|" + r.title + "|" + r.notes + "|" + (r.draft ? "d" : "") + (r.prerelease ? "p" : "");
    for (const Asset &a : r.assets) s += "|" + a.name + "," + std::to_string(a.size) + "," + a.url + "," + a.digest;
    return s + "\n";
}
void compareBoth(const std::string &text) {
    NSData *data = [NSData dataWithBytes:text.data() length:text.size()];
    std::string mac, core;
    for (const Release &r : [JLComponentInstaller releasesFromJSON:data]) mac += shownRelease(r);
    for (const Release &r : releasesFromJson(text)) core += shownRelease(r);
    CHECK_EQ(core, mac);
    CHECK(refNamesFromJson(text) == [JLComponentInstaller refNamesFromJSON:data]);
}
}

TEST(answers) {
    const std::string text =
        "[{\"tag_name\":\"a-v1.0.0\",\"name\":\"A\",\"body\":\"# N\\n\",\"draft\":false,\"prerelease\":0,\"ref\":\"r\",\"assets\":[{\"name\":\"n\",\"size\":12,"
        "\"browser_download_url\":\"u\",\"digest\":\"d\"},{\"name\":\"m\",\"size\":-1,\"browser_download_url\":\"u\"}]},"
        "{\"tag_name\":\"b\",\"draft\":true,\"prerelease\":0.5,\"assets\":[{\"name\":\"n\",\"size\":true,\"browser_download_url\":\"\\u00e9\"}]}]";
    compareBoth(text);
    compareBoth("{\"tag_name\":null,\"assets\":[]}");
    std::uint32_t seed = 11;
    int read = 0;
    for (int round = 0; round < 20000; round++) @autoreleasepool {
        std::string damaged = text;
        for (int i = 0; i <= round % 3; i++) {
            seed = seed * 1664525u + 1013904223u;
            damaged[(seed >> 8) % damaged.size()] = "0-9\"{}[],:.ntf"[(seed >> 24) % 14];
        }
        compareBoth(damaged);
        read += !releasesFromJson(damaged).empty();
    }
    CHECK(read > 1000);
}

TEST(releasesPage) {
    JLDependencyDescriptor *d = [[JLDependencyDescriptor alloc] init];
    d.repository = @"owner/suite";
    for (NSString *prefix in @[@"bpm-v", @"b p&m-v", @"-v", @"x", @"\u00e9#-v"]) {
        d.tagPrefix = prefix;
        CHECK_EQ(releasesPageUrl("owner/suite", prefix.UTF8String), std::string(d.releasesPageURL.UTF8String));
    }
    for (uint64_t bytes : {0ull, 52428ull, 52429ull, 8986039ull, 1073741824ull}) CHECK_EQ(packageMegabytes(bytes), std::string(megabytes(bytes).UTF8String));
}
