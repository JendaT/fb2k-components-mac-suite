//
//  RemotePage.h
//
//  The preferences page: its rows, what they show and what they do.
//

#pragma once

#include "remote/HttpServer.h"
#include "remote/RemoteSettings.h"

#include "common/Base.h"
#include "common/Settings.h"
#include <cstdint>
#include <optional>
#include <string>
#include <string_view>
#include <vector>

JL_COMPONENT_BEGIN(remote)

// Ids of the rows, in their order on the page.
constexpr char kServerHeading[] = "server";
constexpr char kEnabledRow[]    = "enabled";
constexpr char kPortRow[]       = "port";
constexpr char kStatusRow[]     = "status";    // Shows State::status
constexpr char kPhoneHeading[]  = "phone";
constexpr char kLinksRow[]      = "links";     // Shows State::links and under them the QR code; its help is the code's
constexpr char kNewCodeRow[]    = "newCode";   // Its help stands beside the button
constexpr char kNoteRow[]       = "note";

// computer: "this Mac".
std::vector<SettingRow> remotePageRows(std::string_view computer);

// Main thread only. Everything but the wording goes through here, since a change also has to reach the server.
class RemotePage {
public:
    struct State {
        bool enabled = false;
        int port = 0;
        bool portEnabled = false, newCodeEnabled = false;
        std::string status;
        std::string links;                     // One a line, or why there is none
        std::optional<std::string> qrCode;     // The link in the QR code; none: no code is shown
    };
    enum class PortEntry { Refused, Unchanged, Stored };   // Refused: the field goes back to the stored port

    RemotePage(RemoteSettings& settings, HttpServer& server) : settings_(settings), server_(server) {}

    // Asked again after each change of the server's status and each time the page shows: addresses change with the network.
    State state();
    void setEnabled(bool on);
    PortEntry enterPort(std::int64_t port);
    void newPairingCode();

private:
    RemoteSettings& settings_;
    HttpServer& server_;
};

JL_COMPONENT_END
