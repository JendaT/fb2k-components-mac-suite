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

JL_COMPONENT_END
