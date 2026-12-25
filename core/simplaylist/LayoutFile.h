//
//  LayoutFile.h
//  foo_simplaylist_mac
//
//  A cached layout as a file: JSON, version 2. Raw arrays only: no padding, no hideSingle, no art
//  keys, no scroll position. Padding comes from the counts and the display policy, so changing a
//  display setting leaves the file good.
//
//  {"v":2,"spec":"<header>\u0000<subgroup>\u0000<showFirst>","n":50000,"fp":"a1b2c3d4e5f60718",
//   "gs":[0,12,23],"gh":["Album"],"gd":[2412.3],"ss":[40],"sh":["Disc 2"]}
//
//  - v: anything else is a miss, and the file is overwritten at the next save.
//  - spec: GroupSpec::key, literally. With a group pattern in effect (P9-D10) it goes on with
//    "\u0000g\u0000<group pattern>"; the version stays 2, as an old key can't equal a new one.
//  - n: the item count. fp: the fingerprint, in hex because JSON loses precision above 2^53.
//  - gs, gh, gd: group starts, headers and durations, one each per group. Durations go to 0.1 s.
//  - ss, sh: subgroup starts and headers, one each per subgroup, including a group's only one.
//
//  Nothing a file holds may crash anything: a crash on bad cache data would come back at every
//  start. Tests/GroupCacheCodecTests.mm and tests/LayoutFileTests.cpp fuzz this under ASan and UBSan.
//
//  Any thread.
//

#pragma once

#include "common/Base.h"

#include <cstdint>
#include <optional>
#include <string>
#include <string_view>
#include <vector>

JL_COMPONENT_BEGIN(simplaylist)
namespace layoutfile {

struct Document {
    std::string spec;
    std::uint64_t itemCount = 0;
    std::uint64_t fingerprint = 0;
    std::vector<std::uint64_t> groupStarts;
    std::vector<std::string> groupHeaders;
    std::vector<double> groupDurations;
    std::vector<std::uint64_t> subgroupStarts;
    std::vector<std::string> subgroupHeaders;

    friend bool operator==(const Document &, const Document &) = default;
};

// Nothing without a group, if the arrays aren't parallel, or if a text isn't UTF-8. The file is smaller than it would be
// pretty, and keys are sorted, so equal layouts are equal bytes.
std::optional<std::string> encode(const Document &document);

// Nothing for anything but a whole, valid version 2 document, which then meets every precondition of the row arithmetic
// (PlaylistLayoutModel): gs starts at 0, gs and ss rise strictly and stay below n, and the parallel arrays match.
std::optional<Document> decode(std::string_view text);

}  // namespace layoutfile
JL_COMPONENT_END
