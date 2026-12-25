//
//  RemotePage.cpp
//

#include "remote/RemotePage.h"

#include <utility>

JL_COMPONENT_BEGIN(remote)

std::vector<SettingRow> remotePageRows(std::string_view computer) {
    using Kind = SettingRow::Kind;
    const auto whenOn = [](SettingsStore& s) { return s.getBool(kEnabledKey, kDefaultEnabled); };
    std::vector<SettingRow> rows;
    const auto add = [&rows](Kind kind, const char* id, std::string label, std::string help = {}) -> SettingRow& {
        SettingRow row;
        row.kind = kind;
        row.id = id;
        row.label = std::move(label);
        row.help = std::move(help);
        rows.push_back(std::move(row));
        return rows.back();
    };

    add(Kind::Heading, kServerHeading, "Server");

    SettingRow& enabled = add(Kind::Toggle, kEnabledRow, "Enable remote control");
    enabled.key = kEnabledKey;
    enabled.fallback = kDefaultEnabled ? 1 : 0;

    SettingRow& port = add(Kind::Integer, kPortRow, "Port:", "TCP port the remote listens on (1024-65535)");
    port.key = kPortKey;
    port.fallback = kDefaultPort;
    port.low = kMinPort;
    port.high = kMaxPort;
    port.enabled = whenOn;
    port.read = [](SettingsStore& s) { return static_cast<double>(portFromStored(s.getInt(kPortKey, kDefaultPort))); };

    add(Kind::Note, kStatusRow, "Status:");
    add(Kind::Heading, kPhoneHeading, "Open on your phone");
    add(Kind::Note, kLinksRow, "", "Scan with the phone's camera");
    add(Kind::Button, kNewCodeRow, "New pairing code", "Signs out every paired phone.").enabled = whenOn;
    add(Kind::Note, kNoteRow,
        "The phone must be on the same Wi-Fi as " + std::string(computer) + ". Only devices on the local\n"
        "network can connect. In Chrome, use ⋮ > Add to Home screen for an app icon.\n"
        "Volume range and step size are set in the remote's own settings.");
    return rows;
}

RemotePage::State RemotePage::state() {
    State s;
    s.enabled = s.portEnabled = s.newCodeEnabled = settings_.enabled();
    s.port = settings_.port();
    s.status = server_.status().text;

    const bool listening = server_.status().listening;
    const std::vector<std::string> links = listening ? server_.links() : std::vector<std::string>();
    if (!links.empty()) {
        for (const std::string& link : links) s.links += (s.links.empty() ? "" : "\n") + link;
        s.qrCode = links.front();
    } else if (!s.enabled) {
        s.links = "Turn on remote control to get the link and QR code";
    } else {
        s.links = listening ? "No local network connection found" : "—";
    }
    return s;
}

void RemotePage::setEnabled(bool on) {
    settings_.setEnabled(on);
    server_.apply();
}

RemotePage::PortEntry RemotePage::enterPort(std::int64_t port) {
    if (port < kMinPort || port > kMaxPort) return PortEntry::Refused;
    if (port == settings_.port()) return PortEntry::Unchanged;
    settings_.setPort(static_cast<int>(port));
    server_.apply();
    return PortEntry::Stored;
}

void RemotePage::newPairingCode() { server_.resetPairingToken(); }

JL_COMPONENT_END
