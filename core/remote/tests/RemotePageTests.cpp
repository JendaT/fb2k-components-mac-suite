#include "common/tests/Check.h"
#include "common/tests/Fakes.h"
#include "remote/RemotePage.h"
#include "remote/tests/FakeNetwork.h"

using namespace jl::remote;
using jl::SettingRow;
using Entry = RemotePage::PortEntry;

namespace {

struct Silent final : jl::Log { void line(std::string_view) override {} };

struct Bench {
    std::shared_ptr<jl::ManualExecutor> executor = std::make_shared<jl::ManualExecutor>();
    std::shared_ptr<FakeNetwork> network = std::make_shared<FakeNetwork>();
    std::shared_ptr<jl::SettingsStore> store = jl::makeMemorySettings();
    std::shared_ptr<RemoteSettings> settings = std::make_shared<RemoteSettings>(store, [n = std::uint8_t{0}](std::span<std::uint8_t> out) mutable {
        for (auto& b : out) b = n;
        ++n;
    });
    HttpServer server{{executor, network, settings, std::make_shared<Silent>(), [] { return std::nullopt; },
                       [](Route, const Request&) { return Response(); }}};
    RemotePage page{*settings, server};

    void report(ListenerEvent::Kind kind) { network->ports.back()->changed({kind}); executor->runAll(); }
};

const SettingRow& row(const std::vector<SettingRow>& rows, const std::string& id) {
    static const SettingRow none;
    for (const SettingRow& r : rows) if (r.id == id) return r;
    CHECK(!"there is such a row");
    return none;
}

} // namespace

TEST(rows) {
    const auto rows = remotePageRows("this Mac");
    std::string ids;
    for (const SettingRow& r : rows) ids += r.id + " ";
    CHECK_EQ(ids, "server enabled port status phone links newCode note ");
    CHECK_EQ(row(rows, "server").label, "Server");
    CHECK_EQ(row(rows, "enabled").label, "Enable remote control");
    CHECK_EQ(row(rows, "enabled").key, "foo_jl_remote.enabled");
    CHECK_EQ(row(rows, "port").label, "Port:");
    CHECK_EQ(row(rows, "port").key, "foo_jl_remote.port");
    CHECK_EQ(row(rows, "port").help, "TCP port the remote listens on (1024-65535)");
    CHECK_EQ(row(rows, "status").label, "Status:");
    CHECK_EQ(row(rows, "phone").label, "Open on your phone");
    CHECK_EQ(row(rows, "links").help, "Scan with the phone's camera");
    CHECK_EQ(row(rows, "newCode").label, "New pairing code");
    CHECK_EQ(row(rows, "newCode").help, "Signs out every paired phone.");
    CHECK_EQ(row(rows, "note").label,
             "The phone must be on the same Wi-Fi as this Mac. Only devices on the local\n"
             "network can connect. In Chrome, use \xE2\x8B\xAE > Add to Home screen for an app icon.\n"
             "Volume range and step size are set in the remote's own settings.");
}

TEST(rowsOnTheStore) {
    const auto rows = remotePageRows("this Mac");
    const auto store = jl::makeMemorySettings();
    const SettingRow& port = row(rows, "port");
    CHECK_EQ(settingValue(row(rows, "enabled"), *store), 0);
    CHECK(!port.enabled(*store) && !row(rows, "newCode").enabled(*store));
    CHECK(changeSetting(row(rows, "enabled"), *store, 1));
    CHECK(port.enabled(*store) && row(rows, "newCode").enabled(*store));

    CHECK_EQ(settingText(port, *store), "8890");
    CHECK(!changeSetting(port, *store, 1023));
    CHECK(!changeSetting(port, *store, 65536));
    CHECK(changeSetting(port, *store, 65535));
    CHECK_EQ(settingValue(port, *store), 65535);
    store->setInt(kPortKey, 80);               // Out of range is the default, not the nearest
    CHECK_EQ(settingValue(port, *store), 8890);
}

TEST(whatItShows) {
    Bench b;
    RemotePage::State s = b.page.state();
    CHECK(!s.enabled && !s.portEnabled && !s.newCodeEnabled && !s.qrCode);
    CHECK_EQ(s.port, 8890);
    CHECK_EQ(s.status, "Off");
    CHECK_EQ(s.links, "Turn on remote control to get the link and QR code");

    b.page.setEnabled(true);
    s = b.page.state();
    CHECK(s.enabled && s.portEnabled && s.newCodeEnabled && !s.qrCode);
    CHECK_EQ(s.status, "Starting on port 8890\xE2\x80\xA6");
    CHECK_EQ(s.links, "\xE2\x80\x94");

    b.report(ListenerEvent::Kind::Ready);
    b.network->list->push_back({"10.0.0.7", NetworkInterface::Reach::Normal, true});
    s = b.page.state();
    CHECK_EQ(s.status, "Listening on port 8890");
    CHECK_EQ(s.links, "http://192.168.1.5:8890/#k=AAAAAAAAAAAAAAAAAAAAAA\nhttp://10.0.0.7:8890/#k=AAAAAAAAAAAAAAAAAAAAAA");
    CHECK_EQ(s.qrCode.value_or(""), "http://192.168.1.5:8890/#k=AAAAAAAAAAAAAAAAAAAAAA");

    b.page.newPairingCode();
    CHECK_EQ(b.page.state().qrCode.value_or(""), "http://192.168.1.5:8890/#k=AQEBAQEBAQEBAQEBAQEBAQ");

    b.network->list->clear();
    s = b.page.state();
    CHECK_EQ(s.links, "No local network connection found");
    CHECK(!s.qrCode);

    b.page.setEnabled(false);
    CHECK_EQ(b.page.state().status, "Off");
    CHECK(b.network->ports.back()->stopped);
}

TEST(portEntry) {
    Bench b;
    b.page.setEnabled(true);
    CHECK(b.page.enterPort(8890) == Entry::Unchanged);
    CHECK(b.page.enterPort(1023) == Entry::Refused);
    CHECK(b.page.enterPort(65536) == Entry::Refused);
    CHECK(b.page.enterPort(0) == Entry::Refused);
    CHECK(b.page.enterPort(-1) == Entry::Refused);
    CHECK(b.page.enterPort((std::int64_t{1} << 32) + 9000) == Entry::Refused);
    CHECK_EQ(b.network->ports.size(), 1);
    CHECK_EQ(b.settings->port(), 8890);

    CHECK(b.page.enterPort(1024) == Entry::Stored);
    CHECK_EQ(b.settings->port(), 1024);
    CHECK_EQ(b.network->ports.size(), 2);
    CHECK_EQ(b.network->ports.back()->number, 1024);
}
