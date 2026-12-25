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

TEST(storedValues) {
    const std::shared_ptr<jl::SettingsStore> store = jl::makeMemorySettings();
    std::uint8_t next = 0;
    RemoteSettings settings(store, [&next](std::span<std::uint8_t> out) {
        for (auto& b : out) b = next;
        ++next;
    });

    CHECK(!settings.enabled());
    settings.setEnabled(true);
    CHECK(settings.enabled());
    CHECK_EQ(store->getInt("foo_jl_remote.enabled", -1), 1);
    settings.setEnabled(false);
    CHECK_EQ(store->getInt("foo_jl_remote.enabled", -1), 0);

    CHECK_EQ(settings.port(), 8890);
    settings.setPort(9000);
    CHECK_EQ(settings.port(), 9000);
    CHECK_EQ(store->getInt("foo_jl_remote.port", -1), 9000);
    store->setInt("foo_jl_remote.port", 80);
    CHECK_EQ(settings.port(), 8890);
    CHECK_EQ(store->getInt("foo_jl_remote.port", -1), 80);   // Reading repairs nothing

    CHECK_EQ(settings.pairingToken(), "AAAAAAAAAAAAAAAAAAAAAA");
    CHECK_EQ(store->getString("foo_jl_remote.token", ""), "AAAAAAAAAAAAAAAAAAAAAA");
    CHECK_EQ(settings.pairingToken(), "AAAAAAAAAAAAAAAAAAAAAA");
    CHECK_EQ(next, 1);
    CHECK_EQ(settings.newPairingToken(), "AQEBAQEBAQEBAQEBAQEBAQ");
    CHECK_EQ(settings.pairingToken(), "AQEBAQEBAQEBAQEBAQEBAQ");
    store->setString("foo_jl_remote.token", "not a token");
    CHECK_EQ(settings.pairingToken(), "AgICAgICAgICAgICAgICAg");
}
