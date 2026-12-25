#include "common/Codec.h"
#include "common/tests/Check.h"
#include <atomic>
#include <cmath>
#include <random>
#include <set>
#include <thread>

using namespace jl;

namespace {
ByteView bytes(std::string_view s) { return {reinterpret_cast<const std::uint8_t*>(s.data()), s.size()}; }
std::string text(const std::optional<Bytes>& b) { return b ? std::string(b->begin(), b->end()) : "(nothing)"; }
template <class T> concept Hashable = requires(Fnv1a64 h, T v) { h.add(v); };
}

TEST(sha256Vectors) {
    CHECK_EQ(hexLower(sha256({})), "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855");
    CHECK_EQ(hexLower(sha256(bytes("abc"))), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad");
    CHECK_EQ(hexLower(sha256(bytes("abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq"))),
             "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1");
    CHECK_EQ(hexLower(sha256(bytes(std::string(1000000, 'a')))), "cdc76e5c9914fb9281a1c7e284d73e67f1809a48a497200e046d39ccc7112cd0");
}

TEST(sha256IsThePortableOne) {
    CHECK_EQ(hexLower(portableSha256({})), "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855");
    CHECK_EQ(hexLower(portableSha256(bytes("abc"))), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad");
    std::mt19937_64 random(1);
    Bytes data(300);
    for (std::uint8_t& b : data) b = static_cast<std::uint8_t>(random());
    for (std::size_t size = 0; size <= data.size(); ++size) CHECK(sha256(ByteView(data).first(size)) == portableSha256(ByteView(data).first(size)));
    data.resize(3'000'001);
    for (std::uint8_t& b : data) b = static_cast<std::uint8_t>(random());
    CHECK(sha256(data) == portableSha256(data));
}

TEST(sha256OnManyThreads) {                                // the first calls meet while the system's hash is being opened
    std::vector<std::thread> threads;
    std::atomic<int> wrong = 0;
    for (int i = 0; i < 8; ++i) threads.emplace_back([&, i] {
        const std::string data(static_cast<std::size_t>(i) * 100, 'a');
        for (int n = 0; n < 200; ++n) wrong += sha256(bytes(data)) != portableSha256(bytes(data));
    });
    for (std::thread& t : threads) t.join();
    CHECK_EQ(wrong.load(), 0);
}

TEST(md5Vectors) {
    CHECK_EQ(hexLower(md5({})), "d41d8cd98f00b204e9800998ecf8427e");
    CHECK_EQ(hexLower(md5(bytes("abc"))), "900150983cd24fb0d6963f7d28e17f72");
    CHECK_EQ(hexLower(md5(bytes("12345678901234567890123456789012345678901234567890123456789012345678901234567890"))),
             "57edf4a22be3c955ac49da2e2107b67a");
}

// Around the length where the padding needs a block of its own.
TEST(hashPadding) {
    const struct { std::size_t size; const char* sha; const char* md; } cases[] = {
        {55, "9f4390f8d30c2dd92ec9f095b65e2b9ae9b0a925a5258e241c9f1e910f734318", "ef1772b6dff9a122358552954ad0df65"},
        {56, "b35439a4ac6f0948b6d6f9e3c6af0f5f590ce20f1bde7090ef7970686ec6738a", "3b0c8ac703f828b04c6c197006d17218"},
        {63, "7d3e74a05d7db15bce4ad9ec0658ea98e3f06eeecf16b4c6fff2da457ddc2f34", "b06521f39153d618550606be297466d5"},
        {64, "ffe054fe7ae0cb6dc65c3af9b61d5209f439851db43d0ba5997337df154668eb", "014842d480b571495a4a0363793f7367"}};
    for (const auto& c : cases) {
        const std::string data(c.size, 'a');
        CHECK_EQ(hexLower(sha256(bytes(data))), c.sha);
        CHECK_EQ(hexLower(md5(bytes(data))), c.md);
    }
}

TEST(base64Vectors) {
    const std::pair<const char*, const char*> cases[] = {{"", ""}, {"f", "Zg=="}, {"fo", "Zm8="}, {"foo", "Zm9v"}, {"foob", "Zm9vYg=="},
                                                         {"fooba", "Zm9vYmE="}, {"foobar", "Zm9vYmFy"}};
    for (const auto& [plain, encoded] : cases) {
        const std::string bare = std::string(encoded).substr(0, std::string_view(encoded).find('='));
        CHECK_EQ(base64(bytes(plain)), encoded);
        CHECK_EQ(base64Url(bytes(plain)), bare);
        CHECK_EQ(text(decodeBase64(encoded)), plain);
        CHECK_EQ(text(decodeBase64Url(bare)), plain);
    }
    const Bytes high = {0xFB, 0xFF, 0xBF};
    CHECK_EQ(base64(high), "+/+/");
    CHECK_EQ(base64Url(high), "-_-_");
    CHECK(decodeBase64("+/+/") == high);
    CHECK(decodeBase64Url("-_-_") == high);
}

TEST(base64IsStrict) {
    for (const char* s : {"QQ", "QUI", "Q", "Q===", "====", "QUJD====", "QUI==", "QQ===", "QU==JD", "QQ==QQ==", "QU JD", "QUJD\n", "QUJ\n",
                          "-_-_", "=QUJ", "QQ=Q", "QQ=", "QU\xC3\xA9"}) CHECK(!decodeBase64(s));
    CHECK(!decodeBase64(std::string_view("QUJ\0", 4)));
    for (const char* s : {"QQ==", "QUI=", "Q", "QUJDR", "+/+/", "QU JD", "QUJD\n"}) CHECK(!decodeBase64Url(s));
    CHECK_EQ(text(decodeBase64("QR==")), "A");             // NSData takes the leftover bits too
}

TEST(fnvVectors) {
    Fnv1a64 h;
    CHECK_EQ(h.state, 0xcbf29ce484222325ull);
    h.add(bytes("a"));
    CHECK_EQ(h.state, 0xaf63dc4c8601ec8cull);
    Fnv1a64 all, parts;
    all.add(bytes("foobar"));
    CHECK_EQ(all.state, 0x85944171f73967e8ull);
    parts.add(bytes("foo"));
    parts.add(bytes("bar"));
    CHECK_EQ(parts.state, all.state);
    Fnv1a64 number, spelled;
    number.add(0x0102030405060708ull);
    spelled.add(bytes("\x08\x07\x06\x05\x04\x03\x02\x01"));
    CHECK_EQ(number.state, spelled.state);
}

TEST(fnvAddsTheWidthOfTheType) {
    Fnv1a64 track;                                         // as SimPlaylist's layout fingerprints store it
    track.add(bytes("file:///a.flac"));
    track.add(std::uint32_t{3});
    CHECK_EQ(track.state, 0x59d45fd88241be88ull);
    Fnv1a64 item;                                          // as Remote's item keys: a 0 between path and subsong
    item.add(bytes("file:///a.flac"));
    item.add(std::uint8_t{0});
    item.add(std::uint32_t{3});
    CHECK_EQ(item.state, 0xaba4ba6d23dabcd2ull);
    CHECK(Hashable<std::uint8_t> && Hashable<std::uint32_t> && Hashable<std::uint64_t> && Hashable<ByteView>);
    CHECK(!Hashable<int> && !Hashable<std::int64_t> && !Hashable<std::uint16_t> && !Hashable<char> && !Hashable<bool>);
    CHECK(!Hashable<double>);
}

TEST(uuidText) {
    const auto id = Uuid::parse("E621E1F8-c36c-495A-93FC-0C247A3E6E5F");
    CHECK(id);
    CHECK_EQ(id->bytes[0], 0xE6);
    CHECK_EQ(id->bytes[15], 0x5F);
    CHECK_EQ(id->text(true), "E621E1F8-C36C-495A-93FC-0C247A3E6E5F");
    CHECK_EQ(id->text(false), "e621e1f8-c36c-495a-93fc-0c247a3e6e5f");
    CHECK(Uuid::parse("{e621e1f8-c36c-495a-93fc-0c247a3e6e5f}") == id);
    for (const char* s : {"", "{}", "E621E1F8C36C495A93FC0C247A3E6E5F", " E621E1F8-C36C-495A-93FC-0C247A3E6E5F",
                          "E621E1F8-C36C-495A-93FC-0C247A3E6E5F ", "E621E1F8-C36C-495A-93FC-0C247A3E6E5",
                          "E621E1F8-C36C-495A-93FC-0C247A3E6E5G", "E621E1F-8C36C-495A-93FC-0C247A3E6E5F",
                          "{E621E1F8-C36C-495A-93FC-0C247A3E6E5F", "(E621E1F8-C36C-495A-93FC-0C247A3E6E5F)",
                          "E621E1F8-C36C-495A-93FC-0C247A3E6E-F"}) CHECK(!Uuid::parse(s));
}

TEST(randomUuids) {
    std::set<std::string> seen;
    for (int i = 0; i < 1000; ++i) {
        const Uuid id = Uuid::random();
        const std::string s = id.text(true);
        CHECK_EQ(s[14], '4');
        CHECK(std::string_view("89AB").find(s[19]) != std::string_view::npos);
        CHECK(Uuid::parse(s) == id);
        seen.insert(s);
    }
    CHECK_EQ(seen.size(), 1000);
}

TEST(randomBytesFillsAll) {
    // Each place stays 0 in all 20 rounds with a chance of 2^-160.
    for (const std::size_t size : {0, 1, 3, 4, 5, 32}) {
        Bytes any(size);
        for (int i = 0; i < 20; ++i) {
            Bytes b(size);
            randomBytes(b);
            for (std::size_t k = 0; k < size; ++k) any[k] |= b[k];
        }
        for (const std::uint8_t b : any) CHECK(b != 0);
    }
}

TEST(randomBelowABound) {
    RandomSource& random = systemRandom();
    CHECK_EQ(random.below(0), 0);
    CHECK_EQ(random.below(1), 0);
    int counts[6] = {};
    for (int i = 0; i < 6000; ++i) {
        const std::uint64_t v = random.below(6);
        CHECK(v < 6);
        ++counts[v % 6];
    }
    for (const int n : counts) CHECK_NEAR(n, 1000, 290);   // ten standard deviations
    constexpr std::uint64_t kBig = (1ull << 63) + 1;
    for (int i = 0; i < 100; ++i) CHECK(random.below(kBig) < kBig);
}

// Three quarters of the range: a plain remainder would give the first of the three parts half of all draws.
TEST(randomBelowIsEven) {
    constexpr std::uint64_t kPart = 1ull << 62;
    int first = 0;
    for (int i = 0; i < 6000; ++i) first += systemRandom().below(3 * kPart) < kPart;
    CHECK_NEAR(first, 2000, 365);                          // ten standard deviations
}

TEST(littleEndianReader) {
    const Bytes data = {1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 0, 0, 0x80, 0xBF, 0xAA, 0xBB};
    LittleEndianReader in(data);
    CHECK_EQ(in.u8(), 1);
    CHECK_EQ(in.u16(), 0x0302);
    CHECK_EQ(in.u32(), 0x07060504u);
    CHECK_EQ(in.u64(), 0x0F0E0D0C0B0A0908ull);
    CHECK_EQ(in.f32(), -1.0f);
    CHECK_EQ(in.left(), 2);
    const ByteView rest = in.take(2);
    CHECK_EQ(rest.size(), 2);
    CHECK_EQ(rest[1], 0xBB);
    CHECK(in.ok());
    CHECK_EQ(in.take(0).size(), 0);
    CHECK(in.ok());
    CHECK_EQ(in.u8(), 0);
    CHECK(!in.ok());
}

TEST(littleEndianReaderStaysFailed) {
    const Bytes data = {1, 2, 3};
    LittleEndianReader in(data);
    CHECK_EQ(in.u32(), 0);
    CHECK(!in.ok());
    CHECK_EQ(in.u8(), 0);                                  // though a byte was there
    CHECK_EQ(in.left(), 0);
    CHECK(!in.ok());
    LittleEndianReader huge(data);
    CHECK_EQ(huge.take(static_cast<std::size_t>(-1)).size(), 0);
    CHECK(!huge.ok());
}
