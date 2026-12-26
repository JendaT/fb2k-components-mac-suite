//
//  DriveCases.h
//
//  What tests/fixtures/drives.txt was recorded from: folders with playlists of foobar2000 on Windows, and the drives found
//  in them.
//

#pragma once

#include "plorg/tests/TreeCases.h"

#include <cstddef>
#include <cstdint>
#include <functional>
#include <map>
#include <string>

namespace drive_cases {

using tree_cases::Random;
using tree_cases::shown;
using tree_cases::Strings;
using Texts = std::map<std::string, std::string>;

struct Result {
    Strings said;       // the state, each time it was another one
    Texts drives;       // with the folder suggested for each
    Texts mapping;      // for the import, after some were changed
    std::string fallback;
};
// changes: what the user sets, by drive; fallback: the default folder
using Scan = std::function<Result(const Texts &files, const std::function<Texts(const Texts &drives)> &changes, const std::string &fallback)>;

inline std::string line(Random &r) {
    static const Strings kStarts = {"A:", "a:\\", "C:\\", "\u0159:\\", "D:", "\\\\", "\\\\nas\\", "\\\\nas\\music\\", "//", "//nas/", "///nas//music/", "/", "file://", "file://D:/", "file:///D:/",
                                    "file:////nas/a%20b/", "file://%5C%5Cnas%5Cm%5C", "file://%zz", "http://x/", "", " E:\\", "\U0001F3B5:", "\\", ":", "::", "1:\\"};
    static const Strings kRests = {"", "Music", "Music\\x.flac", "share/x y.flac", "\\", "/", "a%41:", "\u0158eka", "|1", "\\\\"};
    const std::string start = r.of(kStarts);
    return start + r.of(kRests);
}

inline std::string content(Random &r) {
    static const Strings kEnds = {"\n", "\r\n", "\r", "\n\n", "\u2028", "\u0085", "\f", "\v"};
    std::string out = r.oneIn(12) ? "\xEF\xBB\xBF" : "";
    for (size_t i = r.below(8); i > 0; i--) {
        out += line(r);
        out += r.of(kEnds);
    }
    if (r.oneIn(25)) out += "\xFF";
    return out;
}

inline std::string run(uint32_t seed, const Scan &scan) {
    Random r(seed);
    Texts files;
    const size_t count = r.oneIn(20) ? 50 + r.below(30) : r.below(5);
    for (size_t i = 0; i < count; i++) {
        const std::string name = std::to_string(i) + r.of(Strings{".fplite", ".fplite", ".fplite", ".FPLITE", ".txt", ""});
        files[name] = content(r);
    }
    const std::string fallback = r.of(Strings{"/Volumes/music", "", "/x"});
    Result result = scan(
        files,
        [&](const Texts &drives) {
            Texts out;
            for (const auto &[drive, folder] : drives) {
                if (r.oneIn(3)) out[drive] = r.oneIn(2) ? "" : "/New";
            }
            return out;
        },
        fallback);
    // How many are found by then depends on the order of the files.
    for (std::string &text : result.said) {
        if (text.starts_with("Scanned ")) text.resize(text.find(", found"));
    }
    std::string out = shown(result.said) + '\n';
    for (const auto &[drive, folder] : result.drives) out += shown(drive) + ' ' + shown(folder) + '\n';
    out += "mapping " + shown(result.fallback) + '\n';
    for (const auto &[drive, folder] : result.mapping) out += shown(drive) + ' ' + shown(folder) + '\n';
    return out;
}

inline constexpr uint32_t kSeeds = 600;

} // namespace drive_cases
