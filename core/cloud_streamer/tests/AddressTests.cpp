#include "cloud_streamer/URLUtils.h"
#include "common/tests/Check.h"
#include <cstdlib>
#include <fstream>

// fixtures/addresses.txt holds what URLUtils made of each address when it still asked NSURL. One line per address, tabs
// between the fields: address, service, type, username, slug, internal address, web address, getService,
// isInternalScheme and isCloudWebURL as two digits, decoded text. "\41" is the byte 0x41.

using namespace jl::cloud_streamer;

static std::string unescaped(const std::string& s) {
    std::string out;
    for (size_t i = 0; i < s.size(); ++i) {
        if (s[i] != '\\') { out += s[i]; continue; }
        out += static_cast<char>(std::strtol(s.substr(i + 1, 2).c_str(), nullptr, 16));
        i += 2;
    }
    return out;
}

static std::vector<std::string> fieldsOf(const std::string& line) {
    std::vector<std::string> out;
    size_t from = 0;
    for (size_t tab; (tab = line.find('\t', from)) != std::string::npos; from = tab + 1) out.push_back(line.substr(from, tab - from));
    out.push_back(line.substr(from));
    return out;
}

TEST(recordedAddresses) {
    std::ifstream file(JL_FIXTURES "/addresses.txt", std::ios::binary);
    int count = 0;
    for (std::string line; std::getline(file, line); ++count) {
        const std::vector<std::string> f = fieldsOf(line);
        CHECK_EQ(f.size(), 10);
        if (f.size() != 10) continue;
        const std::string address = unescaped(f[0]);
        const ParsedCloudURL p = URLUtils::parseURL(address);
        const int before = jl::test::failures;
        CHECK_EQ(p.service, static_cast<CloudService>(std::stoi(f[1])));
        CHECK_EQ(p.type, static_cast<JLCloudURLType>(std::stoi(f[2])));
        CHECK_EQ(p.username, unescaped(f[3]));
        CHECK_EQ(p.slug, unescaped(f[4]));
        CHECK_EQ(p.internalURL, unescaped(f[5]));
        CHECK_EQ(p.originalURL, address);
        CHECK_EQ(URLUtils::webURLToInternalScheme(address), unescaped(f[5]));
        CHECK_EQ(URLUtils::internalSchemeToWebURL(address), unescaped(f[6]));
        CHECK_EQ(URLUtils::getService(address), static_cast<CloudService>(std::stoi(f[7])));
        CHECK_EQ(URLUtils::isInternalScheme(address), f[8][0] == '1');
        CHECK_EQ(URLUtils::isCloudWebURL(address), f[8][1] == '1');
        CHECK_EQ(URLUtils::decodeURLComponent(address), unescaped(f[9]));
        if (jl::test::failures != before) std::printf("  address: %s\n", f[0].c_str());
    }
    CHECK_EQ(count, 513);
}
