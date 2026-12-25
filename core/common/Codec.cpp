#include "common/Codec.h"
#include <algorithm>
#include <bit>
#include <cstdlib>
#include <cstring>
#include <random>
#if defined(_WIN32)
#include <windows.h>
#include <bcrypt.h>
#else
#include <CommonCrypto/CommonDigest.h>
#endif

JL_BEGIN
namespace {
// The first 32 bits of the fractional parts of the cube roots of the first 64 primes.
constexpr std::uint32_t kSha256[64] = {
    0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
    0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
    0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
    0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
    0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
    0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
    0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
    0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
};
// 2^32 * abs(sin(i + 1)), cut to an integer.
constexpr std::uint32_t kMd5[64] = {
    0xd76aa478, 0xe8c7b756, 0x242070db, 0xc1bdceee, 0xf57c0faf, 0x4787c62a, 0xa8304613, 0xfd469501,
    0x698098d8, 0x8b44f7af, 0xffff5bb1, 0x895cd7be, 0x6b901122, 0xfd987193, 0xa679438e, 0x49b40821,
    0xf61e2562, 0xc040b340, 0x265e5a51, 0xe9b6c7aa, 0xd62f105d, 0x02441453, 0xd8a1e681, 0xe7d3fbc8,
    0x21e1cde6, 0xc33707d6, 0xf4d50d87, 0x455a14ed, 0xa9e3e905, 0xfcefa3f8, 0x676f02d9, 0x8d2a4c8a,
    0xfffa3942, 0x8771f681, 0x6d9d6122, 0xfde5380c, 0xa4beea44, 0x4bdecfa9, 0xf6bb4b60, 0xbebfbc70,
    0x289b7ec6, 0xeaa127fa, 0xd4ef3085, 0x04881d05, 0xd9d4d039, 0xe6db99e5, 0x1fa27cf8, 0xc4ac5665,
    0xf4292244, 0x432aff97, 0xab9423a7, 0xfc93a039, 0x655b59c3, 0x8f0ccc92, 0xffeff47d, 0x85845dd1,
    0x6fa87e4f, 0xfe2ce6e0, 0xa3014314, 0x4e0811a1, 0xf7537e82, 0xbd3af235, 0x2ad7d2bb, 0xeb86d391,
};
constexpr int kMd5Shifts[4][4] = {{7, 12, 17, 22}, {5, 9, 14, 20}, {4, 11, 16, 23}, {6, 10, 15, 21}};

using Block = std::span<const std::uint8_t, 64>;

void sha256Block(std::array<std::uint32_t, 8>& state, Block block) {
    std::uint32_t w[64];
    for (std::size_t i = 0; i < 16; ++i) {
        w[i] = std::uint32_t{block[4 * i]} << 24 | std::uint32_t{block[4 * i + 1]} << 16
            | std::uint32_t{block[4 * i + 2]} << 8 | block[4 * i + 3];
    }
    for (std::size_t i = 16; i < 64; ++i) {
        const std::uint32_t a = w[i - 15], b = w[i - 2];
        w[i] = w[i - 16] + (std::rotr(a, 7) ^ std::rotr(a, 18) ^ a >> 3) + w[i - 7]
            + (std::rotr(b, 17) ^ std::rotr(b, 19) ^ b >> 10);
    }
    auto [a, b, c, d, e, f, g, h] = state;
    for (std::size_t i = 0; i < 64; ++i) {
        const std::uint32_t t = h + (std::rotr(e, 6) ^ std::rotr(e, 11) ^ std::rotr(e, 25)) + ((e & f) ^ (~e & g))
            + kSha256[i] + w[i];
        const std::uint32_t u = (std::rotr(a, 2) ^ std::rotr(a, 13) ^ std::rotr(a, 22)) + ((a & b) ^ (a & c) ^ (b & c));
        h = g; g = f; f = e; e = d + t; d = c; c = b; b = a; a = t + u;
    }
    const std::uint32_t added[8] = {a, b, c, d, e, f, g, h};
    for (std::size_t i = 0; i < 8; ++i) state[i] += added[i];
}

void md5Block(std::array<std::uint32_t, 4>& state, Block block) {
    std::uint32_t m[16];
    for (std::size_t i = 0; i < 16; ++i) {
        m[i] = block[4 * i] | std::uint32_t{block[4 * i + 1]} << 8 | std::uint32_t{block[4 * i + 2]} << 16
            | std::uint32_t{block[4 * i + 3]} << 24;
    }
    auto [a, b, c, d] = state;
    for (std::size_t i = 0; i < 64; ++i) {
        std::uint32_t f = 0;
        std::size_t g = 0;
        switch (i / 16) {
            case 0: f = (b & c) | (~b & d); g = i; break;
            case 1: f = (d & b) | (~d & c); g = 5 * i + 1; break;
            case 2: f = b ^ c ^ d; g = 3 * i + 5; break;
            default: f = c ^ (b | ~d); g = 7 * i; break;
        }
        f += a + kMd5[i] + m[g % 16];
        a = d; d = c; c = b;
        b += std::rotl(f, kMd5Shifts[i / 16][i % 4]);
    }
    const std::uint32_t added[4] = {a, b, c, d};
    for (std::size_t i = 0; i < 4; ++i) state[i] += added[i];
}

// Both hashes end alike: a 1 bit, zeros, and the length in bits. Only the length's byte order differs.
template <class State> void eachBlock(ByteView data, bool highByteFirst, State& state, void (*add)(State&, Block)) {
    const std::uint64_t bits = std::uint64_t{data.size()} * 8;
    for (; data.size() >= 64; data = data.subspan(64)) add(state, data.first<64>());
    std::uint8_t tail[128] = {};
    std::copy(data.begin(), data.end(), tail);
    tail[data.size()] = 0x80;
    const std::size_t size = data.size() < 56 ? 64 : 128;
    for (std::size_t i = 0; i < 8; ++i) {
        tail[size - 8 + i] = static_cast<std::uint8_t>(bits >> 8 * (highByteFirst ? 7 - i : i));
    }
    for (std::size_t at = 0; at < size; at += 64) add(state, Block(tail + at, 64));
}

constexpr std::string_view kBase64 = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
constexpr std::string_view kBase64Url = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_";

std::string encode(ByteView data, std::string_view alphabet, bool pad) {
    std::string out;
    out.reserve((data.size() + 2) / 3 * 4);
    for (std::size_t i = 0; i < data.size(); i += 3) {
        const std::size_t count = std::min<std::size_t>(3, data.size() - i);
        const std::uint32_t group = std::uint32_t{data[i]} << 16 | (count > 1 ? std::uint32_t{data[i + 1]} << 8 : 0u)
            | (count > 2 ? std::uint32_t{data[i + 2]} : 0u);
        for (std::size_t k = 0; k <= count; ++k) out += alphabet[group >> (18 - 6 * k) & 63];
        if (pad) out.append(3 - count, '=');
    }
    return out;
}

std::array<std::int8_t, 256> valuesOf(std::string_view alphabet) {
    std::array<std::int8_t, 256> values;
    values.fill(-1);
    for (std::size_t i = 0; i < alphabet.size(); ++i) {
        values[static_cast<unsigned char>(alphabet[i])] = static_cast<std::int8_t>(i);
    }
    return values;
}

// The text without padding. Bits left over in the last character may be set, as NSData lets them be.
std::optional<Bytes> decode(std::string_view s, const std::array<std::int8_t, 256>& values) {
    if (s.size() % 4 == 1) return std::nullopt;
    Bytes out;
    out.reserve(s.size() / 4 * 3 + 2);
    std::uint32_t held = 0;
    int bits = 0;
    for (const char c : s) {
        const int value = values[static_cast<unsigned char>(c)];
        if (value < 0) return std::nullopt;
        held = held << 6 | static_cast<std::uint32_t>(value);
        bits += 6;
        if (bits >= 8) {
            bits -= 8;
            out.push_back(static_cast<std::uint8_t>(held >> bits));
        }
    }
    return out;
}

int hexValue(char c) {
    if (c >= '0' && c <= '9') return c - '0';
    if (c >= 'a' && c <= 'f') return c - 'a' + 10;
    if (c >= 'A' && c <= 'F') return c - 'A' + 10;
    return -1;
}

std::string hexText(ByteView data, std::string_view digits) {
    std::string out;
    out.reserve(data.size() * 2);
    for (const std::uint8_t b : data) {
        out += digits[b >> 4];
        out += digits[b & 15];
    }
    return out;
}

class SystemRandom final : public RandomSource {
public:
    std::uint64_t below(std::uint64_t bound) override {
        if (bound < 2) return 0;
        // The lowest 2^64 % bound values would make small results likelier.
        const std::uint64_t refused = (0 - bound) % bound;
        for (;;) {
            std::uint8_t bytes[8];
            randomBytes(bytes);
            const std::uint64_t value = LittleEndianReader(bytes).u64();
            if (value >= refused) return value % bound;
        }
    }
};
}

Sha256 portableSha256(ByteView data) {
    std::array<std::uint32_t, 8> state = {
        0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19};
    eachBlock(data, true, state, sha256Block);
    Sha256 out;
    for (std::size_t i = 0; i < out.size(); ++i) out[i] = static_cast<std::uint8_t>(state[i / 4] >> (24 - 8 * (i % 4)));
    return out;
}

// The system's use the processor's instructions for it, which takes a tenth of the time.
#if defined(_WIN32)
namespace {
bool systemSha256(ByteView data, Sha256& out) {
    // Never closed: other threads may still hash while the process ends. The handle that needs no opening came with Windows 10.
    static const BCRYPT_ALG_HANDLE algorithm = [] {
        BCRYPT_ALG_HANDLE h = nullptr;
        return BCryptOpenAlgorithmProvider(&h, BCRYPT_SHA256_ALGORITHM, nullptr, 0) >= 0 ? h : nullptr;
    }();
    BCRYPT_HASH_HANDLE hash = nullptr;
    if (!algorithm || BCryptCreateHash(algorithm, &hash, nullptr, 0, nullptr, 0, 0) < 0) return false;
    bool ok = true;
    while (ok && !data.empty()) {
        const std::size_t n = std::min<std::size_t>(data.size(), std::size_t{1} << 30);
        ok = BCryptHashData(hash, const_cast<PUCHAR>(data.data()), static_cast<ULONG>(n), 0) >= 0;
        data = data.subspan(n);
    }
    ok = ok && BCryptFinishHash(hash, out.data(), static_cast<ULONG>(out.size()), 0) >= 0;
    BCryptDestroyHash(hash);
    return ok;
}
}
Sha256 sha256(ByteView data) {
    Sha256 out;
    return systemSha256(data, out) ? out : portableSha256(data);
}
#else
Sha256 sha256(ByteView data) {
    CC_SHA256_CTX state;
    CC_SHA256_Init(&state);
    while (!data.empty()) {                                // its length has 32 bits
        const std::size_t n = std::min<std::size_t>(data.size(), std::size_t{1} << 30);
        CC_SHA256_Update(&state, data.data(), static_cast<CC_LONG>(n));
        data = data.subspan(n);
    }
    Sha256 out;
    CC_SHA256_Final(out.data(), &state);
    return out;
}
#endif

Md5 md5(ByteView data) {
    std::array<std::uint32_t, 4> state = {0x67452301, 0xefcdab89, 0x98badcfe, 0x10325476};
    eachBlock(data, false, state, md5Block);
    Md5 out;
    for (std::size_t i = 0; i < out.size(); ++i) out[i] = static_cast<std::uint8_t>(state[i / 4] >> 8 * (i % 4));
    return out;
}

std::string hexLower(ByteView data) { return hexText(data, "0123456789abcdef"); }

std::string base64(ByteView data) { return encode(data, kBase64, true); }
std::string base64Url(ByteView data) { return encode(data, kBase64Url, false); }

std::optional<Bytes> decodeBase64(std::string_view s) {
    static const auto values = valuesOf(kBase64);
    if (s.size() % 4 != 0) return std::nullopt;
    for (int i = 0; i < 2 && s.ends_with('='); ++i) s.remove_suffix(1);
    return decode(s, values);
}

std::optional<Bytes> decodeBase64Url(std::string_view s) {
    static const auto values = valuesOf(kBase64Url);
    return decode(s, values);
}

void Fnv1a64::add(ByteView data) {
    for (const std::uint8_t b : data) state = (state ^ b) * 1099511628211ull;
}

void Fnv1a64::add(std::uint8_t value) { add(ByteView(&value, 1)); }

void Fnv1a64::add(std::uint32_t value) {
    for (int shift = 0; shift < 32; shift += 8) add(static_cast<std::uint8_t>(value >> shift));
}

void Fnv1a64::add(std::uint64_t value) {
    for (int shift = 0; shift < 64; shift += 8) add(static_cast<std::uint8_t>(value >> shift));
}

std::optional<Uuid> Uuid::parse(std::string_view s) {
    if (s.size() == 38 && s.front() == '{' && s.back() == '}') s = s.substr(1, 36);
    if (s.size() != 36) return std::nullopt;
    Uuid out;
    std::size_t digits = 0;
    for (std::size_t i = 0; i < s.size(); ++i) {
        if (i == 8 || i == 13 || i == 18 || i == 23) {
            if (s[i] != '-') return std::nullopt;
            continue;
        }
        const int value = hexValue(s[i]);
        if (value < 0) return std::nullopt;
        std::uint8_t& b = out.bytes[digits++ / 2];
        b = static_cast<std::uint8_t>(b << 4 | value);
    }
    return out;
}

Uuid Uuid::random() {
    Uuid out;
    randomBytes(out.bytes);
    out.bytes[6] = static_cast<std::uint8_t>((out.bytes[6] & 0x0F) | 0x40);   // version 4
    out.bytes[8] = static_cast<std::uint8_t>((out.bytes[8] & 0x3F) | 0x80);   // the variant of RFC 4122
    return out;
}

std::string Uuid::text(bool upper) const {
    std::string out = hexText(bytes, upper ? "0123456789ABCDEF" : "0123456789abcdef");
    for (const std::size_t at : {8, 13, 18, 23}) out.insert(at, 1, '-');
    return out;
}

void randomBytes(std::span<std::uint8_t> out) {
#if defined(_WIN32)
    std::random_device source;
    while (!out.empty()) {
        const std::uint32_t value = source();
        const std::size_t count = std::min(out.size(), sizeof value);
        std::memcpy(out.data(), &value, count);
        out = out.subspan(count);
    }
#else
    arc4random_buf(out.data(), out.size());                // random_device may open a file, which can fail
#endif
}

RandomSource& systemRandom() {
    static SystemRandom source;
    return source;
}

ByteView LittleEndianReader::take(std::size_t n) {
    if (n > data_.size()) {
        ok_ = false;
        data_ = {};                                        // so that everything after it fails as well
        return {};
    }
    const ByteView taken = data_.first(n);
    data_ = data_.subspan(n);
    return taken;
}

namespace {
template <class T> T littleEndian(ByteView bytes) {       // no bytes give 0
    std::uint64_t value = 0;
    for (std::size_t i = 0; i < bytes.size(); ++i) value |= std::uint64_t{bytes[i]} << 8 * i;
    return static_cast<T>(value);
}
}
std::uint8_t LittleEndianReader::u8() { return littleEndian<std::uint8_t>(take(1)); }
std::uint16_t LittleEndianReader::u16() { return littleEndian<std::uint16_t>(take(2)); }
std::uint32_t LittleEndianReader::u32() { return littleEndian<std::uint32_t>(take(4)); }
std::uint64_t LittleEndianReader::u64() { return littleEndian<std::uint64_t>(take(8)); }
float LittleEndianReader::f32() { return std::bit_cast<float>(u32()); }
JL_END
