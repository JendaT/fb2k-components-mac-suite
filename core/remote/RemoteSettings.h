//
//  RemoteSettings.h
//
//  Stored keys, defaults and the rules for stored values, which the user can
//  edit: anything out of range or malformed is replaced.
//

#pragma once

#include "remote/RemoteApi.h"

#include "common/Settings.h"
#include <memory>
#include <utility>

JL_COMPONENT_BEGIN(remote)

constexpr char kEnabledKey[] = "foo_jl_remote.enabled";
constexpr char kPortKey[]    = "foo_jl_remote.port";
constexpr char kTokenKey[]   = "foo_jl_remote.token";

constexpr bool kDefaultEnabled = false;   // Off until the user turns it on
constexpr int  kDefaultPort    = 8890;
constexpr int  kMinPort        = 1024;    // Below this needs root
constexpr int  kMaxPort        = 65535;

// The stored port, or the default when it is out of range.
int portFromStored(std::int64_t stored);

// The stored pairing token, or a new one when it is missing or not well formed.
// The caller stores a new one.
std::string tokenFromStored(const std::string& stored, const RandomFill& random);

class RemoteSettings {
public:
    // random is the system's secure source everywhere but in tests.
    RemoteSettings(std::shared_ptr<SettingsStore> store, RandomFill random)
        : store_(std::move(store)), random_(std::move(random)) {}

    bool enabled();
    void setEnabled(bool on);
    int port();
    void setPort(int port);
    std::string pairingToken();                // Created and stored on first use
    std::string newPairingToken();             // Stores another one and returns it

    SettingsStore& store() { return *store_; }

private:
    std::shared_ptr<SettingsStore> store_;
    RandomFill random_;
};

JL_COMPONENT_END
