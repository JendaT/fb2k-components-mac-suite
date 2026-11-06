//
//  DetectionCoreTests.mm
//  foo_simplaylist_mac
//
//  The layout fingerprint: its golden values, since it's stored, and what it catches.
//

#import <Foundation/Foundation.h>
#import "../src/Core/DetectionCore.h"
#import "TestHarness.h"

#include <string>
#include <vector>

using namespace simplaylist;

namespace {

class CountingTrackList final : public TrackList {
public:
    explicit CountingTrackList(std::vector<std::string> paths) : m_paths(std::move(paths)) {}
    size_t count() const override { return m_paths.size(); }
    uint64_t locationHash(size_t i) const override {
        reads.push_back(i);
        return hashTrackLocation(m_paths[i].c_str(), (uint32_t)(subsongOfAll));
    }
    mutable std::vector<size_t> reads;
    uint32_t subsongOfAll = 0;
    std::vector<std::string> &paths() { return m_paths; }

private:
    std::vector<std::string> m_paths;
};

std::vector<std::string> pathsOf(size_t count) {
    std::vector<std::string> paths;
    paths.reserve(count);
    for (size_t i = 0; i < count; i++) paths.push_back("mac-volume://music/album/" + std::to_string(i) + ".flac");
    return paths;
}

NSArray<NSNumber *> *everyNth(size_t count, size_t n) {
    NSMutableArray<NSNumber *> *starts = [NSMutableArray array];
    for (size_t i = 0; i < count; i += n) [starts addObject:@(i)];
    return starts;
}

}  // namespace

int main() {
    @autoreleasepool {
        {
            g_context = "hashTrackLocation golden";
            // Worked out separately: FNV-1a 64 over the path's bytes and 4 of subsong, low byte first.
            CHECK(hashTrackLocation("", 0) == 0x4d25767f9dce13f5ULL, "empty");
            CHECK(hashTrackLocation("a", 1) == 0x0de47e06a7ff87ddULL, "a path and a subsong");
            CHECK(hashTrackLocation(nullptr, 0) == hashTrackLocation("", 0), "a null path is an empty one");
        }

        {
            // Stored in files. If these change, every file misses once, and that has to be on
            // purpose. Worked out separately from the rule in DetectionCore.h.
            g_context = "golden";
            CountingTrackList tracks(pathsOf(20));
            const uint64_t value = layoutFingerprint(@[@0, @5, @10, @15], 20, tracks);
            CHECK(value == 0x59381a1334c2994dULL, "four groups in twenty tracks");
            CountingTrackList none(pathsOf(0));
            const uint64_t empty = layoutFingerprint(@[], 0, none);
            CHECK(empty == 0xa8c7f832281a39c5ULL, "nothing");
        }

        {
            g_context = "what it catches";
            const std::vector<std::string> paths = pathsOf(100);
            NSArray<NSNumber *> *starts = everyNth(100, 10);
            CountingTrackList tracks(paths);
            const uint64_t base = layoutFingerprint(starts, 100, tracks);
            CHECK(base == layoutFingerprint(starts, 100, tracks), "the same every time");

            CHECK(base != layoutFingerprint(starts, 99, tracks), "another item count");

            CountingTrackList changed(paths);
            changed.paths()[30] = "mac-volume://music/other.flac";
            CHECK(base != layoutFingerprint(starts, 100, changed), "another track at a group's start");

            CountingTrackList subsong(paths);
            subsong.subsongOfAll = 1;
            CHECK(base != layoutFingerprint(starts, 100, subsong), "another subsong of the same file");

            CountingTrackList inside(paths);
            inside.paths()[31] = "mac-volume://music/other.flac";
            CHECK(base == layoutFingerprint(starts, 100, inside), "not a track inside a group, which is the trade-off");

            CountingTrackList swapped(paths);
            std::swap(swapped.paths()[0], swapped.paths()[10]);
            CHECK(base != layoutFingerprint(starts, 100, swapped), "two groups swapped");
        }

        {
            g_context = "sampling";
            // Up to 4,096 groups: all of them.
            CountingTrackList all(pathsOf(4096));
            layoutFingerprint(everyNth(4096, 1), 4096, all);
            CHECK_EQ(all.reads.size(), 4096, "every group");

            // 4,097: every 2nd and the last.
            CountingTrackList justOver(pathsOf(4097));
            layoutFingerprint(everyNth(4097, 1), 4097, justOver);
            CHECK_EQ(justOver.reads.size(), 2049, "the first of each pair; the last is one of them");
            CHECK_EQ(justOver.reads.front(), 0, "from the first");
            CHECK_EQ(justOver.reads.back(), 4096, "to the last");

            // An even count's last isn't on the stride, so it's added.
            CountingTrackList even(pathsOf(4098));
            layoutFingerprint(everyNth(4098, 1), 4098, even);
            CHECK_EQ(even.reads.size(), 2050, "2,049 on the stride and the last");
            CHECK_EQ(even.reads.back(), 4097, "the last");

            // A ceiling on the cost, whatever the size.
            for (size_t groups : {(size_t)8192, (size_t)8193, (size_t)50000, (size_t)200000}) {
                CountingTrackList big(pathsOf(groups));
                layoutFingerprint(everyNth(groups, 1), groups, big);
                CHECK(big.reads.size() <= 4097, "at most 4,097 tracks read");
                CHECK(big.reads.back() == groups - 1, "and the last is one");
            }

            // The stride goes by G, so the same layout samples the same tracks however long the list.
            CountingTrackList shortList(pathsOf(9000));
            CountingTrackList longList(pathsOf(90000));
            NSArray<NSNumber *> *starts = everyNth(9000, 1);
            layoutFingerprint(starts, 9000, shortList);
            layoutFingerprint(starts, 90000, longList);
            CHECK(shortList.reads == longList.reads, "same tracks read");
        }

        {
            g_context = "a list shorter than the layout";
            CountingTrackList tracks(pathsOf(5));
            layoutFingerprint(@[@0, @3, @9, @-1], 10, tracks);
            CHECK_EQ(tracks.reads.size(), 2, "only what's there is read");
        }
    }
    TEST_MAIN_END();
}
