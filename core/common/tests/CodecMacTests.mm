#import <CommonCrypto/CommonDigest.h>
#import <Foundation/Foundation.h>
#include "common/Codec.h"
#include "common/tests/Check.h"
#include <fcntl.h>
#include <random>
#include <sys/resource.h>

using namespace jl;

namespace {
Bytes randomData(std::mt19937_64& random, std::size_t size) {
    Bytes data(size);
    for (std::uint8_t& b : data) b = static_cast<std::uint8_t>(random());
    return data;
}
NSData* nsData(ByteView data) { return [NSData dataWithBytes:data.data() length:data.size()]; }
}

TEST(hashesLikeCommonCrypto) {
    std::mt19937_64 random(1);
    for (std::size_t size = 0; size < 700; ++size) {
        const Bytes data = randomData(random, size < 300 ? size : random() % 20000);
        Sha256 sha;
        CC_SHA256(data.data(), static_cast<CC_LONG>(data.size()), sha.data());
        CHECK(sha256(data) == sha);
        Md5 md;
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
        CC_MD5(data.data(), static_cast<CC_LONG>(data.size()), md.data());
#pragma clang diagnostic pop
        CHECK(md5(data) == md);
    }
}

TEST(base64LikeNSData) {
    std::mt19937_64 random(2);
    for (std::size_t size = 0; size < 1000; ++size) @autoreleasepool {
        const Bytes data = randomData(random, size);
        const std::string expected = [nsData(data) base64EncodedStringWithOptions:0].UTF8String;
        CHECK_EQ(base64(data), expected);
        CHECK(decodeBase64(expected) == data);
        CHECK(decodeBase64Url(base64Url(data)) == data);
    }
}

// Damaged texts. NSData also takes more padding than there is room for ("====", "QUI==") and makes up zero bytes;
// such texts are refused here.
TEST(damagedBase64LikeNSData) {
    std::mt19937_64 random(3);
    const std::string_view alphabet = "ABCDwxyz0189+/+/-_= \n.";
    int accepted = 0;
    for (int i = 0; i < 200000; ++i) @autoreleasepool {
        std::string text;
        for (std::uint64_t n = random() % 13; n > 0; --n) text += alphabet[random() % (i % 2 ? 16 : alphabet.size())];
        for (std::uint64_t n = random() % 3; n > 0; --n) text += '=';
        NSData* data = [[NSData alloc] initWithBase64EncodedString:@(text.c_str()) options:0];
        const auto ours = decodeBase64(text);
        const std::size_t bare = std::min(text.find('='), text.size());
        const std::size_t padding = text.size() - bare;
        const bool wellPadded = text.size() % 4 == 0 && padding <= 2;
        CHECK_EQ(ours.has_value(), data != nil && wellPadded);
        if (ours && data) CHECK([data isEqualToData:nsData(*ours)]);
        accepted += ours.has_value();
    }
    CHECK(accepted > 10000);
}

TEST(uuidsLikeNSUUID) {
    std::mt19937_64 random(4);
    for (int i = 0; i < 20000; ++i) @autoreleasepool {
        std::string text = NSUUID.UUID.UUIDString.UTF8String;
        CHECK_EQ(Uuid::parse(text).value_or(Uuid{}).text(true), text);
        text[random() % text.size()] = "0aF-g{ "[random() % 7];
        NSUUID* id = [[NSUUID alloc] initWithUUIDString:@(text.c_str())];
        const auto ours = Uuid::parse(text);
        CHECK_EQ(ours.has_value(), id != nil);
        if (!ours || !id) continue;
        CHECK_EQ(ours->text(true), id.UUIDString.UTF8String);
        uuid_t raw;
        [id getUUIDBytes:raw];
        CHECK(std::equal(ours->bytes.begin(), ours->bytes.end(), raw));
    }
}

TEST(randomWithoutFileDescriptors) {
    rlimit before;
    CHECK(getrlimit(RLIMIT_NOFILE, &before) == 0);
    rlimit none = before;
    none.rlim_cur = 0;
    CHECK(setrlimit(RLIMIT_NOFILE, &none) == 0);
    const int file = open("/dev/urandom", O_RDONLY);
    const Uuid a = Uuid::random(), b = Uuid::random();
    const std::uint64_t drawn = systemRandom().below(10);
    CHECK(setrlimit(RLIMIT_NOFILE, &before) == 0);
    CHECK(file < 0);                                       // no file could be opened meanwhile
    CHECK(a != b);
    CHECK(drawn < 10);
}
