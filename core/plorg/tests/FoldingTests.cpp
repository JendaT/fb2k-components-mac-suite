//
//  FoldingTests.cpp
//  foo_plorg
//
//  foldPath, foldTag and the mirror's keys against tests/fixtures/folds.txt,
//  which was recorded when CoreFoundation and Foundation did the folding:
//
//    text <input> <path> <key> <tag>    in hexadecimal, "-" = empty
//    block <first code point> <hash of the paths> <of the keys> <of the tags>
//    random <group> <the same three>
//

#include "common/Codec.h"
#include "common/tests/Check.h"
#include "plorg/Folding.h"
#include "plorg/MirrorIndex.h"
#include "plorg/tests/FoldCases.h"

#include <cstdint>
#include <cstdio>
#include <fstream>
#include <sstream>
#include <string>
#include <vector>

using namespace jl;
using namespace jl::plorg;

namespace {

ByteView bytesOf(const std::string &s) {
    return ByteView(reinterpret_cast<const uint8_t *>(s.data()), s.size());
}

std::string shownHex(const std::string &s) { return s.empty() ? "-" : hexLower(bytesOf(s)); }

std::string shownHash(uint64_t h) {
    char text[24];
    std::snprintf(text, sizeof(text), "%016llx", static_cast<unsigned long long>(h));
    return text;
}

std::string fromHex(const std::string &hex) {
    std::string out;
    if (hex == "-") return out;
    for (size_t i = 0; i + 1 < hex.size(); i += 2) out += static_cast<char>(std::stoi(hex.substr(i, 2), nullptr, 16));
    return out;
}

uint64_t keyOf(const std::string &s) { return keyForRelativePath(s.data(), s.size()); }

void checkGroup(const std::string &name, const std::vector<std::string> &cases, const std::string &paths,
                const std::string &keys, const std::string &tags) {
    Fnv1a64 gotPaths, gotKeys, gotTags;
    for (const std::string &s : cases) {
        gotPaths.add(bytesOf(foldPath(s)));
        gotPaths.add(uint8_t{0});
        gotKeys.add(keyOf(s));
        gotTags.add(bytesOf(foldTag(s)));
        gotTags.add(uint8_t{0});
    }
    CHECK_EQ(name + " paths " + shownHash(gotPaths.state), name + " paths " + paths);
    CHECK_EQ(name + " keys " + shownHash(gotKeys.state), name + " keys " + keys);
    CHECK_EQ(name + " tags " + shownHash(gotTags.state), name + " tags " + tags);
}

} // namespace

TEST(asRecorded) {
    std::ifstream file(JL_FIXTURES "/folds.txt", std::ios::binary);
    CHECK(file.is_open());
    size_t texts = 0, blocks = 0, groups = 0;
    std::string line;
    while (std::getline(file, line)) {
        std::istringstream in(line);
        std::string kind, id, path, key, tag;
        in >> kind >> id >> path >> key >> tag;
        if (kind == "text") {
            const std::string text = fromHex(id);
            CHECK_EQ(shownHex(foldPath(text)), path);
            CHECK_EQ(shownHash(keyOf(text)), key);
            CHECK_EQ(shownHex(foldTag(text)), tag);
            texts++;
        } else if (kind == "block") {
            checkGroup(kind + " " + id, fold_cases::blockCases(static_cast<uint32_t>(std::stoul(id, nullptr, 16))),
                       path, key, tag);
            blocks++;
        } else if (kind == "random") {
            checkGroup(kind + " " + id, fold_cases::randomCases(std::stoi(id, nullptr, 16)), path, key, tag);
            groups++;
        }
    }
    CHECK_EQ(texts, 54);
    CHECK_EQ(blocks, fold_cases::blocks().size());
    CHECK_EQ(groups, fold_cases::kGroups);
}

TEST(composedPaths) {
    CHECK_EQ(composedPath("/Volumes/Disk"), "/Volumes/Disk");
    CHECK_EQ(composedPath("Dise\xCC\x81"), "Dis\xC3\xA9");
    CHECK_EQ(composedPath("DISE\xCC\x81"), "DIS\xC3\x89");
    CHECK_EQ(composedPath("e\xCC\x81\xFF"), "e\xCC\x81\xFF");
    CHECK_EQ(composedPath("\xA9 Dise\xCC\x81"), "\xEF\xBF\xBD Dis\xC3\xA9");
    CHECK_EQ(composedPath("\xA9 Dise\xCC\x81\xFF"), "\xA9 Dise\xCC\x81\xFF");
    CHECK_EQ(composedPath(""), "");
}
