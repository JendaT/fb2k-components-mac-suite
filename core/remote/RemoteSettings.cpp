//
//  RemoteSettings.cpp
//

#include "remote/RemoteSettings.h"

JL_COMPONENT_BEGIN(remote)

int portFromStored(std::int64_t stored) {
    return (stored < kMinPort || stored > kMaxPort) ? kDefaultPort : static_cast<int>(stored);
}

std::string tokenFromStored(const std::string& stored, const RandomFill& random) {
    return isWellFormedToken(stored) ? stored : generateToken(random);
}

bool RemoteSettings::enabled() { return store_->getBool(kEnabledKey, kDefaultEnabled); }

void RemoteSettings::setEnabled(bool on) { store_->setBool(kEnabledKey, on); }

int RemoteSettings::port() { return portFromStored(store_->getInt(kPortKey, kDefaultPort)); }

void RemoteSettings::setPort(int port) { store_->setInt(kPortKey, port); }

std::string RemoteSettings::pairingToken() {
    const std::string stored = store_->getString(kTokenKey, "");
    const std::string token = tokenFromStored(stored, random_);
    if (token != stored) store_->setString(kTokenKey, token);
    return token;
}

std::string RemoteSettings::newPairingToken() {
    const std::string token = generateToken(random_);
    store_->setString(kTokenKey, token);
    return token;
}

JL_COMPONENT_END
