// IntakePathMap: exact and nearest-ancestor lookups, which value stays for a repeated key, and random paths against
// a walk over all entries.
#include "intake/IntakePathMap.h"
#include "common/tests/Check.h"
#include <random>

using jl::intake::PathMap;

namespace {
const auto lower = [](int have, int value) { return value < have; };

int at(const PathMap<int>& map, std::string_view path) {
    const int* found = map.find(path);
    return found ? *found : -1;
}
int nearest(const PathMap<int>& map, std::string_view path) {
    const int* found = map.findNearest(path);
    return found ? *found : -1;
}
}

TEST(empty) {
    PathMap<int> map;
    CHECK(map.empty());
    CHECK_EQ(map.size(), 0);
    CHECK_EQ(at(map, "/a"), -1);
    CHECK_EQ(nearest(map, "/a"), -1);
    map.insert("", 1, lower);
    CHECK(map.empty());
}

TEST(exact) {
    PathMap<int> map;
    map.reserve(8);
    map.insert("/a/b", 1, lower);
    map.insert("/a/c", 2, lower);
    CHECK_EQ(map.size(), 2);
    CHECK_EQ(at(map, "/a/b"), 1);
    CHECK_EQ(at(map, "/a/c"), 2);
    CHECK_EQ(at(map, "/a/d"), -1);
    CHECK_EQ(at(map, "/a"), -1);
    CHECK_EQ(at(map, "/a/b/"), -1);
    CHECK_EQ(at(map, "/a/b/c/d/e"), -1);
    CHECK_EQ(at(map, ""), -1);
    CHECK_EQ(at(map, "/A/b"), -1);
}

TEST(repeatedKey) {
    PathMap<int> map;
    map.insert("/a", 5, lower);
    map.insert("/a", 7, lower);
    CHECK_EQ(at(map, "/a"), 5);
    map.insert("/a", 3, lower);
    CHECK_EQ(at(map, "/a"), 3);
    CHECK_EQ(map.size(), 1);
}

TEST(nearestAncestor) {
    PathMap<int> map;
    map.insert("/a/b", 1, lower);
    map.insert("/a/b/c/d", 2, lower);
    CHECK_EQ(nearest(map, "/a/b"), 1);
    CHECK_EQ(nearest(map, "/a/b/x"), 1);
    CHECK_EQ(nearest(map, "/a/b/c"), 1);
    CHECK_EQ(nearest(map, "/a/b/c/d"), 2);
    CHECK_EQ(nearest(map, "/a/b/c/d/e/f.flac"), 2);
    CHECK_EQ(nearest(map, "/a/bc"), -1);
    CHECK_EQ(nearest(map, "/a"), -1);
    CHECK_EQ(nearest(map, "/"), -1);
    CHECK_EQ(nearest(map, ""), -1);
    CHECK_EQ(nearest(map, "a/b"), -1);
    map.insert("/", 9, lower);
    CHECK_EQ(nearest(map, "/a/bc"), 9);
    CHECK_EQ(nearest(map, "/"), 9);
    CHECK_EQ(nearest(map, "relative"), -1);
}

TEST(clear) {
    PathMap<int> map;
    map.insert("/a", 1, lower);
    map.clear();
    CHECK(map.empty());
    CHECK_EQ(nearest(map, "/a/b"), -1);
    map.insert("/b", 2, lower);
    CHECK_EQ(nearest(map, "/b/c"), 2);
}

TEST(randomPaths) {
    std::mt19937 random(7);
    const auto path = [&] {
        std::string text;
        for (unsigned parts = 1 + random() % 5; parts > 0; --parts) text += '/' + std::string(1 + random() % 2, static_cast<char>('a' + random() % 3));
        return text;
    };
    int wrong = 0;
    for (int round = 0; round < 50; ++round) {
        PathMap<int> map;
        std::vector<std::pair<std::string, int>> entries;
        for (int i = 0; i < 30; ++i) {
            const std::string key = path();
            map.insert(key, i, lower);
            bool known = false;
            for (const auto& entry : entries) known = known || entry.first == key;
            if (!known) entries.push_back({key, i});
        }
        for (int i = 0; i < 100; ++i) {
            const std::string asked = path();
            int exact = -1, best = -1;
            size_t length = 0;
            for (const auto& [key, value] : entries) {
                if (key == asked) exact = value;
                if ((asked == key || asked.starts_with(key + '/')) && key.size() > length) { length = key.size(); best = value; }
            }
            if (at(map, asked) != exact || nearest(map, asked) != best) ++wrong;
        }
    }
    CHECK_EQ(wrong, 0);
}
