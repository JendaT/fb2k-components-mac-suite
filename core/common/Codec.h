#pragma once
#include "common/Base.h"
#include <array>
#include <concepts>
JL_BEGIN
using Sha256 = std::array<std::uint8_t, 32>;
using Md5 = std::array<std::uint8_t, 16>;
Sha256 sha256(ByteView data);                          // the system's
Sha256 portableSha256(ByteView data);                  // without the system; use sha256: this one is visible so that tests can compare the two
Md5 md5(ByteView data);                                // Last.fm signatures and cache names only
std::string hexLower(ByteView data);
std::string base64(ByteView data);
std::string base64Url(ByteView data);                  // no padding
std::optional<Bytes> decodeBase64(std::string_view s); // strict: padded, no space or line break
std::optional<Bytes> decodeBase64Url(std::string_view s);   // the same, and padding is refused
struct Fnv1a64 {                                       // stored in the group cache
    std::uint64_t state = 14695981039346656037ull;
    void add(ByteView data);
    void add(std::uint8_t value);                      // an integer adds all bytes of its type, low byte first
    void add(std::uint32_t value);
    void add(std::uint64_t value);
    template <std::integral T> void add(T) = delete;   // the width changes the hash, so nothing is widened silently
};
struct Uuid {
    std::array<std::uint8_t, 16> bytes{};              // text order, not the Windows GUID struct's
    static std::optional<Uuid> parse(std::string_view s);   // 36 characters; braces and either case accepted
    static Uuid random();                              // version 4
    std::string text(bool upper) const;
    auto operator<=>(const Uuid&) const = default;
};
void randomBytes(std::span<std::uint8_t> out);         // the OS source; on Windows it throws if there is none, on the Mac it can't fail
struct RandomSource { virtual ~RandomSource() = default; virtual std::uint64_t below(std::uint64_t bound) = 0; };   // shuffle, play router; 0 for a bound of 0
RandomSource& systemRandom();                          // any thread
class LittleEndianReader {                             // bounds-checked; ok() turns false and stays so, with 0 for all that follows
public:
    explicit LittleEndianReader(ByteView data) : data_(data) {}
    std::uint8_t u8(); std::uint16_t u16(); std::uint32_t u32(); std::uint64_t u64(); float f32();
    ByteView take(std::size_t n);
    bool ok() const { return ok_; }
    std::size_t left() const { return data_.size(); }
private:
    ByteView data_; bool ok_ = true;
};
JL_END
