#include "common/gzip/Gzip.h"
#include "common/tests/Check.h"
#include <limits>
#include <random>

using namespace jl;

namespace {
constexpr std::size_t kNoLimit = std::numeric_limits<std::size_t>::max();

Bytes noise(std::size_t size) {
    std::mt19937 random(7);
    Bytes out(size);
    for (auto& b : out) b = static_cast<std::uint8_t>(random() & 255);
    return out;
}

Bytes packed(ByteView data, int level = -1) {
    const auto r = deflateZlib(data, level);
    CHECK(r);
    return r ? r.value() : Bytes();
}

ErrorKind failure(ByteView data, std::size_t maxBytes = kNoLimit) {
    const auto r = inflateZlib(data, maxBytes);
    return r ? ErrorKind::None : r.error().kind;
}
}

TEST(roundTrip) {
    // Around the size of the buffer inside, and well above it.
    for (std::size_t size : {0, 1, 100, 32767, 32768, 32769, 65536, 1000000}) {
        const Bytes random = noise(size), zeros(size, 0);
        for (int level : {-1, 0, 1, 9}) {
            for (const Bytes& data : {random, zeros}) {
                const auto back = inflateZlib(packed(data, level), size);
                CHECK(back);
                CHECK(back && back.value() == data);
            }
        }
    }
}

TEST(compresses) {
    CHECK(packed(Bytes(1000000, 0)).size() < 2000);
}

TEST(badLevelIsAnError) {
    CHECK(!deflateZlib(Bytes{1}, 10));
    CHECK(!deflateZlib(Bytes{1}, -2));
}

TEST(readsWhatTheMacWrote) {
    const Bytes stream = {120, 156, 43, 79, 44, 75, 77, 203, 47, 202, 85, 40, 31, 58, 12, 0, 10, 225, 70, 141};
    std::string expected;
    for (int i = 0; i < 20; ++i) expected += "waveform ";
    const auto r = inflateZlib(stream, 180);
    CHECK(r);
    CHECK(r && std::string(r.value().begin(), r.value().end()) == expected);
}

TEST(limit) {
    const Bytes tiny = packed(Bytes(100, 1)), large = packed(Bytes(50000000, 0));
    CHECK_EQ(failure(tiny, 100), ErrorKind::None);
    CHECK_EQ(failure(tiny, 99), ErrorKind::TooLarge);
    CHECK_EQ(failure(tiny, 0), ErrorKind::TooLarge);
    CHECK_EQ(failure(packed({}), 0), ErrorKind::None);
    CHECK_EQ(failure(large, 1000000), ErrorKind::TooLarge);
}

TEST(damage) {
    const Bytes good = packed(noise(5000));
    CHECK_EQ(failure({}), ErrorKind::Malformed);
    CHECK_EQ(failure(Bytes{1, 2, 3, 4}), ErrorKind::Malformed);
    for (std::size_t size : {std::size_t{1}, std::size_t{2}, good.size() / 2, good.size() - 1}) {
        CHECK_EQ(failure(ByteView(good).first(size)), ErrorKind::Malformed);
    }
    Bytes checksum = good, middle = good;
    checksum.back() ^= 1;
    middle[good.size() / 2] ^= 1;
    CHECK_EQ(failure(checksum), ErrorKind::Malformed);
    CHECK_EQ(failure(middle), ErrorKind::Malformed);
}

// As uncompress() has it.
TEST(bytesAfterTheEndAreIgnored) {
    Bytes data = packed(Bytes(100, 1));
    data.push_back(9);
    const auto r = inflateZlib(data, 100);
    CHECK(r);
    CHECK(r && r.value() == Bytes(100, 1));
}
