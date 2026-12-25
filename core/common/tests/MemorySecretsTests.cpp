#include "common/tests/Fakes.h"
#include "common/tests/SecretChecks.h"
static std::map<std::string, std::shared_ptr<jl::MemorySecrets>> services;
std::shared_ptr<jl::SecretStore> newSecrets(const std::string& service) {
    auto& s = services[service];
    if (!s) s = std::make_shared<jl::MemorySecrets>();
    return s;
}
std::string testService() { return "test"; }

TEST(lockedSecrets) {
    jl::MemorySecrets s;
    s.save("token", "one");
    s.setLocked(true);
    CHECK_EQ(kindOf(s.load("token")), ErrorKind::Denied);
    CHECK_EQ(kindOf(s.save("token", "two")), ErrorKind::Denied);
    CHECK_EQ(kindOf(s.erase("token")), ErrorKind::Denied);
    s.setLocked(false);
    CHECK_EQ(textOf(s, "token"), "one");
}
