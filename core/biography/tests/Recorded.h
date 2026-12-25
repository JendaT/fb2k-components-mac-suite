#pragma once
#include "common/Json.h"
#include <fstream>
#include <iterator>
#include "common/tests/Check.h"
// The cases of fixtures/*.json. Each has "what", "in" and "out".
inline std::vector<jl::Json> recorded(const std::string& name) {
    std::ifstream file(JL_FIXTURES "/" + name, std::ios::binary);
    const std::string text{std::istreambuf_iterator<char>(file), {}};
    const auto json = jl::parseJson(text);
    if (!json || !json.value().asArray()) return {};
    return *json.value().asArray();
}
inline jl::Json json(std::string_view text) {
    auto read = jl::parseJson(text);
    CHECK(read);
    return read ? read.value() : jl::Json();
}
inline jl::Json textOrNull(const std::optional<std::string>& s) { return s ? jl::Json::string(*s) : jl::Json(); }
inline void same(const jl::Json& got, const jl::Json& expected, const std::string& what, int line) {
    jl::test::report(got == expected, "", line, what + "\n  got      " + jl::writeJson(got) + "\n  expected " + jl::writeJson(expected));
}
