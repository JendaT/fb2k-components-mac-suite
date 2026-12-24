// The address checks against inet_pton, which they used before, on a large generated set.
// TEST_DEPS: src/Core/NetworkPolicy.cpp
#include "common/tests/Check.h"
#include "common/Url.h"
#include "../src/Core/NetworkPolicy.h"
#include <algorithm>
#include <arpa/inet.h>
#include <cstring>
#include <random>

namespace {

std::mt19937 generator(20261225);
int upTo(int n) { return static_cast<int>(generator() % static_cast<unsigned>(n)); }
bool chance(int percent) { return upTo(100) < percent; }

std::string v4() {
    static const char* const starts[] = {"10.", "127.", "172.15.", "172.16.", "172.31.", "172.32.", "192.168.", "192.167.", "169.254.", ""};
    std::string s = starts[upTo(10)];
    const auto dots = std::count(s.begin(), s.end(), '.');
    for (auto i = dots; i < 4; ++i) {
        if (chance(5)) s += std::string(static_cast<std::size_t>(upTo(4)), '0');
        s += std::to_string(chance(90) ? upTo(256) : upTo(1200));
        if (i < 3) s += '.';
    }
    return s;
}

std::string v6() {
    static const char* const starts[] = {"fe80", "FE7f", "febf", "fec0", "fc00", "fdFF", "fbff", "0", "::ffff", ""};
    static const char kHex[] = "0123456789abcdefABCDEF";
    const int groups = chance(60) ? 8 : 1 + upTo(9);
    const int gap = chance(60) ? upTo(groups + 1) : -1;
    std::string s = starts[upTo(10)];
    for (int i = s.empty() ? 0 : 1; i < groups; ++i) {
        if (i > 0) s += i == gap ? "::" : ":";
        if (i == groups - 1 && chance(25)) return s + v4();
        if (chance(40)) { s += '0'; continue; }
        const int digits = chance(95) ? 1 + upTo(4) : upTo(7);
        for (int d = 0; d < digits; ++d) s += kHex[upTo(22)];
    }
    return s;
}

std::string sample() {
    std::string s = chance(40) ? v4() : v6();
    for (int edits = chance(35) ? 1 + upTo(2) : 0; edits > 0 && !s.empty(); --edits) {
        const auto at = static_cast<std::size_t>(upTo(static_cast<int>(s.size())));
        const char c = ":.%0fFx1 9g-]"[upTo(13)];
        if (chance(33)) s.erase(at, 1);
        else if (chance(50)) s.insert(at, 1, c);
        else s[at] = c;
    }
    return s;
}

bool localV4(const std::uint8_t* a) {
    return a[0] == 127 || a[0] == 10 || (a[0] == 172 && a[1] >= 16 && a[1] <= 31) || (a[0] == 192 && a[1] == 168)
        || (a[0] == 169 && a[1] == 254);
}

bool localBefore(const std::string& address) {
    const std::string s = address.substr(0, address.find('%'));
    in_addr four;
    if (inet_pton(AF_INET, s.c_str(), &four) == 1) return localV4(reinterpret_cast<const std::uint8_t*>(&four));
    in6_addr six;
    if (inet_pton(AF_INET6, s.c_str(), &six) != 1) return false;
    if (IN6_IS_ADDR_V4MAPPED(&six)) return localV4(six.s6_addr + 12);
    return IN6_IS_ADDR_LOOPBACK(&six) || IN6_IS_ADDR_LINKLOCAL(&six) || (six.s6_addr[0] & 0xFE) == 0xFC;
}

}

TEST(sameAsInetPton) {
    int fours = 0, sixes = 0, refused = 0, local = 0, wrong = 0;
    for (int i = 0; i < 1000000; ++i) {
        const std::string s = sample();
        const std::string bare = s.substr(0, s.find('%'));      // the policy cuts a scope off before it parses
        std::uint8_t want[16]{};
        const bool four = inet_pton(AF_INET, bare.c_str(), want) == 1;
        const bool six = !four && inet_pton(AF_INET6, bare.c_str(), want) == 1;
        const auto got = jl::url::parseIp(bare);
        bool same = got.has_value() == (four || six);
        if (got && same) same = got->v6 == six && std::memcmp(got->bytes, want, six ? 16 : 4) == 0;
        const bool isLocal = localBefore(s);
        same = same && remote_policy::isLocalNetworkAddress(s) == isLocal
            && (s.find(']') != s.npos || remote_policy::isAllowedHost("[" + s + "]") == isLocal);
        fours += four; sixes += six; refused += !four && !six; local += isLocal;
        if (!same && ++wrong <= 20) CHECK_EQ(s, "(another answer than inet_pton)");
    }
    CHECK_EQ(wrong, 0);
    // The set is worth something only if it has enough of each.
    CHECK(fours > 100000);
    CHECK(sixes > 100000);
    CHECK(refused > 100000);
    CHECK(local > 100000);
}
