#pragma once
#include "common/Settings.h"
#include "common/tests/Check.h"
#include <memory>
// What every SecretStore has to do. A test that includes this defines these; the service is one of the test's own.
std::shared_ptr<jl::SecretStore> newSecrets(const std::string& service);
std::string testService();

namespace {
using jl::ErrorKind;
template <class T> ErrorKind kindOf(const jl::Result<T>& r) { return r ? ErrorKind::None : r.error().kind; }
struct Removed {                                                   // whatever happens in between
    std::shared_ptr<jl::SecretStore> store;
    std::vector<std::string> names;
    ~Removed() { for (const std::string& n : names) store->erase(n); }
};
std::string textOf(jl::SecretStore& s, const std::string& name) { const auto r = s.load(name); return r ? r.value() : "(none)"; }
}

TEST(secretsAreKeptAndErased) {
    const auto s = newSecrets(testService()), other = newSecrets(testService() + ".other");
    const Removed after{s, {"token", "Účet 🎵/\\:*"}}, afterOther{other, {"token"}};
    CHECK_EQ(kindOf(s->load("token")), ErrorKind::NotFound);
    CHECK_EQ(kindOf(s->erase("token")), ErrorKind::None);
    CHECK_EQ(kindOf(s->save("token", "one")), ErrorKind::None);
    CHECK_EQ(textOf(*s, "token"), "one");
    CHECK_EQ(kindOf(s->save("token", "a longer one")), ErrorKind::None);
    CHECK_EQ(textOf(*s, "token"), "a longer one");
    CHECK_EQ(kindOf(other->load("token")), ErrorKind::NotFound);
    CHECK_EQ(kindOf(other->save("token", "another")), ErrorKind::None);
    CHECK_EQ(textOf(*s, "token"), "a longer one");
    const std::string binary("a\0\xFF\n b", 6);
    CHECK_EQ(kindOf(s->save("Účet 🎵/\\:*", binary)), ErrorKind::None);
    CHECK_EQ(textOf(*newSecrets(testService()), "Účet 🎵/\\:*"), binary);
    CHECK_EQ(kindOf(s->save("token", "")), ErrorKind::None);
    CHECK_EQ(kindOf(s->load("token")), ErrorKind::NotFound);
    CHECK_EQ(kindOf(s->save("token", "three")), ErrorKind::None);
    CHECK_EQ(textOf(*s, "token"), "three");
    CHECK_EQ(kindOf(s->erase("token")), ErrorKind::None);
    CHECK_EQ(kindOf(s->load("token")), ErrorKind::NotFound);
    CHECK_EQ(textOf(*other, "token"), "another");
    CHECK_EQ(kindOf(s->load("")), ErrorKind::Malformed);
    CHECK_EQ(kindOf(s->erase("")), ErrorKind::Malformed);
}
