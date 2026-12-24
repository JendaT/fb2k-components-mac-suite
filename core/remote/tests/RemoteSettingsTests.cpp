#include "common/tests/Check.h"
#include "remote/RemoteSettings.h"

using namespace jl::remote;

TEST(storedKeys) {
    CHECK_EQ(std::string_view(kEnabledKey), "foo_jl_remote.enabled");
    CHECK_EQ(std::string_view(kPortKey), "foo_jl_remote.port");
    CHECK_EQ(std::string_view(kTokenKey), "foo_jl_remote.token");
    CHECK(!kDefaultEnabled);
}

TEST(port) {
    CHECK_EQ(portFromStored(8890), 8890);
    CHECK_EQ(portFromStored(1023), 8890);
    CHECK_EQ(portFromStored(1024), 1024);
    CHECK_EQ(portFromStored(65535), 65535);
    CHECK_EQ(portFromStored(65536), 8890);
    CHECK_EQ(portFromStored(0), 8890);
    CHECK_EQ(portFromStored(-1), 8890);
    CHECK_EQ(portFromStored((std::int64_t{1} << 32) + 2000), 8890);   // in range after a cast to 32 bits
}

TEST(token) {
    int asked = 0;
    const auto zeros = [&asked](std::span<std::uint8_t> out) {
        ++asked;
        for (auto& b : out) b = 0;
    };
    CHECK_EQ(tokenFromStored("test-token_1", zeros), "test-token_1");
    CHECK_EQ(asked, 0);
    CHECK_EQ(tokenFromStored("", zeros), "AAAAAAAAAAAAAAAAAAAAAA");
    CHECK_EQ(tokenFromStored("not a token", zeros), "AAAAAAAAAAAAAAAAAAAAAA");
    CHECK_EQ(asked, 2);
}
