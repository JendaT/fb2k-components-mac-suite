#import <Foundation/Foundation.h>
#include "common/tests/Check.h"
#include "cloud_streamer/URLUtils.h"
#include "../src/Core/URLUtils.h"
#include <fstream>
#include <random>

// The version on NSURL beside the one on core's url:: functions, over the recorded addresses and random ones.

using Old = cloud_streamer::URLUtils;
using New = jl::cloud_streamer::URLUtils;

static std::string shown(const std::string& s) {
    std::string out;
    for (const unsigned char c : s) {
        char b[8];
        std::snprintf(b, sizeof b, c > 0x20 && c < 0x7f && c != '\\' ? "%c" : "\\%02x", c);
        out += b;
    }
    return out;
}

static bool same(const std::string& a) {
    const auto x = Old::parseURL(a);
    const auto y = New::parseURL(a);
    return (int)x.service == (int)y.service && (int)x.type == (int)y.type && x.username == y.username && x.slug == y.slug
        && x.originalURL == y.originalURL && x.internalURL == y.internalURL
        && Old::webURLToInternalScheme(a) == New::webURLToInternalScheme(a)
        && Old::internalSchemeToWebURL(a) == New::internalSchemeToWebURL(a)
        && (int)Old::getService(a) == (int)New::getService(a) && Old::isInternalScheme(a) == New::isInternalScheme(a)
        && Old::isCloudWebURL(a) == New::isCloudWebURL(a) && Old::decodeURLComponent(a) == New::decodeURLComponent(a);
}

TEST(recorded) {
    std::ifstream file(JL_FIXTURES "/addresses.txt", std::ios::binary);
    int count = 0;
    for (std::string line; std::getline(file, line); ++count) {
        std::string address;
        const std::string text = line.substr(0, line.find('\t'));
        for (size_t i = 0; i < text.size(); ++i) {
            if (text[i] != '\\') { address += text[i]; continue; }
            address += (char)strtol(text.substr(i + 1, 2).c_str(), nullptr, 16);
            i += 2;
        }
        CHECK(same(address));
    }
    CHECK_EQ(count, 513);
}

TEST(random) {
    static const std::vector<std::string> starts = {"https://", "http://", "HTTPS://", "", "//", "mixcloud://", "soundcloud://", "youtube://", "x:"};
    static const std::vector<std::string> hosts = {"www.mixcloud.com", "mixcloud.com", "soundcloud.com", "www.soundcloud.com",
        "youtube.com", "www.youtube.com", "youtu.be", "music.youtube.com", "user@soundcloud.com", "soundcloud.com:80", "soundcloud%2Ecom", "example.com", "",
        "[soundcloud.com]", "[www.youtube.com", "youtube.com]", "[soundcloud%2Ecom]", "soundcloud\u3002com", "SoundCloud\u3002com", "www.mixcloud.com.",
        "user:word@youtu.be:", "youtu.be:x", "soundcloud.com%00", "sound cloud.com", "\u0159.soundcloud.com", "[::1]", "a@b@youtube.com"};
    static const std::vector<std::string> pieces = {"/", "/", "/", "dj", "set", "sets", "playlists", "discover", "watch", "shorts", "embed",
        "?", "?v=", "&v=", "&", "=", "v", "#", "-bC_dE3fGh4", "-bC_dE3fGh%34", "-bC_dE3fGh", "%41", "%2F", "%3F", "%23", "%25", "%00", "%FF", "%C5%99",
        "%C5", "%", "%4", "%zz", "%76", "ř", "é", "e\u0301", "\U0001F3A7", "\xff", std::string(1, '\0'), " ", "\t", "\n", "\"", "\\", "[", "]", "|", "^",
        "`", "{", "}", "<", ">", ":", ";", "@", "..", ".", "+", "~", "!", "*", "(", "'", ",", "$", "a", "0", "\x7f", "\x01", "mixcloud.com/", "www.soundcloud.com/"};
    std::mt19937 generator(20261225);
    const auto pick = [&](const std::vector<std::string>& from) { return from[generator() % from.size()]; };
    int different = 0;
    for (int i = 0; i < 200000; ++i) @autoreleasepool {
        std::string address = pick(starts) + pick(hosts);
        if (generator() % 2) address += "/";
        if (generator() % 4 == 0) address += "watch?v=";
        for (unsigned n = generator() % 7; n > 0; --n) address += pick(pieces);
        if (!same(address) && ++different <= 20) std::printf("  differs: %s\n", shown(address).c_str());
    }
    CHECK_EQ(different, 0);
}
