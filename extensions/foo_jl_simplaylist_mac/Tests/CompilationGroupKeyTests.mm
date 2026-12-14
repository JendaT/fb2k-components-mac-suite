//
//  CompilationGroupKeyTests.mm
//  foo_simplaylist_mac
//
//  Unit tests for CompilationGroupKey.h, and with GroupBuilder.h the groups a compilation's tracks form under a
//  group pattern. Compiled standalone (Foundation only); gating phase of Scripts/build.sh.
//

#import <Foundation/Foundation.h>
#import "../src/Core/CompilationGroupKey.h"
#import "../src/Core/GroupBuilder.h"
#import "TestHarness.h"

#include <string>
#include <vector>

namespace {

struct Track {
    std::string header;  // the header pattern's text: the artist and the album
    std::string group;   // the group pattern's text: the album
    bool compilation;
};

// The groups' first tracks, from the keys a source with a group pattern gives.
std::vector<NSInteger> groupStarts(const std::vector<Track> &tracks) {
    std::vector<std::string> keys;
    for (const Track &t : tracks) keys.push_back(simplaylist::groupKeyFor(t.group.c_str(), t.compilation, t.header.c_str()));
    std::string buffer;
    simplaylist::GroupBuildCallbacks cb;
    cb.formatHeader = [&](size_t i) { buffer = tracks[i].header; return buffer.c_str(); };
    cb.formatGroupKey = [&](size_t i) { buffer = keys[i]; return buffer.c_str(); };
    NSMutableArray<NSNumber *> *starts = [NSMutableArray array];
    NSMutableArray<NSString *> *headers = [NSMutableArray array];
    NSMutableArray<NSNumber *> *subStarts = [NSMutableArray array];
    NSMutableArray<NSString *> *subHeaders = [NSMutableArray array];
    std::string current;
    SubgroupDetector detector(true);
    simplaylist::buildGroups(0, tracks.size(), false, true, current, detector, cb, starts, headers, subStarts, subHeaders);
    std::vector<NSInteger> result;
    for (NSNumber *n in starts) result.push_back(n.integerValue);
    return result;
}

}  // namespace

int main(void) {
    @autoreleasepool {
        {
            g_context = "groupKeyFor";
            using simplaylist::groupKeyFor;
            CHECK(groupKeyFor("[2020] Album", false, "A - [2020] Album") == "[2020] Album", "unflagged: the group pattern's text alone");
            CHECK(groupKeyFor("[2020] Album", true, "A - [2020] Album") != "[2020] Album", "flagged: not that text alone");
            CHECK(groupKeyFor("[2020] Album", true, "A - [2020] Album") == groupKeyFor("[2020] Album", true, "A - [2020] Album"),
                  "flagged, the same header: the same key");
            CHECK(groupKeyFor("[2020] Album", true, "A - [2020] Album") != groupKeyFor("[2020] Album", true, "B - [2020] Album"),
                  "flagged, another header: another key");
            CHECK(groupKeyFor("X", true, "") != groupKeyFor("X", false, ""), "an empty header still tells a flagged track from another");
            CHECK(std::string(simplaylist::kCompilationFlagScript).find("%tcmp%") != std::string::npos &&
                  std::string(simplaylist::kCompilationFlagScript).find("%compilation%") != std::string::npos,
                  "the script reads both fields");
        }

        {
            g_context = "groups";
            const std::string album = "[2020] Mix";
            // A group pattern joins them all, under the first track's header.
            std::vector<Track> plain = {{"A - " + album, album, false}, {"B - " + album, album, false}, {"C - " + album, album, false}};
            CHECK_EQ(groupStarts(plain).size(), 1, "not flagged: one group, as the group pattern is for");

            // Flagged: tracks with another artist start a group of their own.
            std::vector<Track> flagged = {{"A - " + album, album, true}, {"B - " + album, album, true}, {"C - " + album, album, true}};
            CHECK_EQ(groupStarts(flagged).size(), 3, "flagged, three artists: three groups");

            // Flagged, the same artist side by side: still one group.
            std::vector<Track> pairs = {{"A - " + album, album, true}, {"A - " + album, album, true}, {"B - " + album, album, true}};
            const std::vector<NSInteger> starts = groupStarts(pairs);
            CHECK(starts.size() == 2 && starts[0] == 0 && starts[1] == 2, "flagged, neighbours of one artist stay together");

            // A flagged track doesn't join an unflagged neighbour with the same text.
            std::vector<Track> mixed = {{"A - " + album, album, false}, {"A - " + album, album, true}};
            CHECK_EQ(groupStarts(mixed).size(), 2, "flagged next to unflagged: two groups");
        }

        TEST_MAIN_END();
    }
}
