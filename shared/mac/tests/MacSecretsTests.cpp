#include "Services.h"
#include "common/Codec.h"
#include "common/tests/SecretChecks.h"

std::shared_ptr<jl::SecretStore> newSecrets(const std::string& service) { return jl::makeSecretStore(service); }
std::string testService() { static const std::string name = "jl.test." + jl::Uuid::random().text(false); return name; }
