#include "Services.h"
#include "WinSupport.h"
#include "common/Path.h"
#include "common/tests/SecretChecks.h"
#include <algorithm>

namespace {
struct Folder {
    std::string path;
    Folder() {
        wchar_t temporary[MAX_PATH + 1];
        GetTempPathW(MAX_PATH + 1, temporary);
        path = jl::path::join(jl::win::narrow(temporary), "jl-secrets-" + std::to_string(GetCurrentProcessId()));
    }
    ~Folder() { jl::makeFiles()->removeTree(path); }
};
const std::string& folder() { static const Folder f; return f.path; }
}
std::shared_ptr<jl::SecretStore> newSecrets(const std::string& service) { return jl::makeSecretStore(service, folder()); }
std::string testService() { return "jl.test"; }

TEST(whatIsOnTheDisk) {
    const auto s = newSecrets("jl.disk");
    const auto files = jl::makeFiles();
    CHECK_EQ(kindOf(s->save("a", "very secret words")), ErrorKind::None);
    CHECK_EQ(kindOf(s->save("b", "others")), ErrorKind::None);
    const auto list = files->list(folder());
    std::vector<std::string> names;
    if (list) for (const auto& e : list.value()) names.push_back(jl::path::join(folder(), e.name));
    CHECK_EQ(names.size(), 2u);
    if (names.size() != 2) return;
    for (const std::string& n : names) {
        const auto data = files->read(n);
        const std::string_view words = "secret words";
        CHECK(data && std::ranges::search(data.value(), words).empty());
    }
    // One in place of the other, and a damaged one: an error, and not "there is none".
    files->remove(names[0]);
    files->copy(names[1], names[0]);
    CHECK((kindOf(s->load("a")) == ErrorKind::None) != (kindOf(s->load("b")) == ErrorKind::None));
    const std::string junk = "junk";
    for (const std::string& n : names) files->write(n, {reinterpret_cast<const std::uint8_t*>(junk.data()), junk.size()});
    CHECK_EQ(kindOf(s->load("a")), ErrorKind::Failed);
}
