#pragma once
#include "biography/BiographyText.h"
#include "common/Json.h"
#include "common/Log.h"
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
// Live replies of 25 December 2026 by service and artist, without what isn't read.
inline jl::Json recordedReplies() {
    std::ifstream file(JL_FIXTURES "/replies.json", std::ios::binary);
    const std::string text{std::istreambuf_iterator<char>(file), {}};
    return json(text);
}
inline jl::Json textOrNull(const std::optional<std::string>& s) { return s ? jl::Json::string(*s) : jl::Json(); }
// A biography as the record has it.
inline jl::Json described(const jl::biography::Biography& b) {
    using namespace jl;
    using namespace jl::biography;
    Json out = Json::object();
    const auto text = [&](const char* key, const std::optional<std::string>& s) { if (s) out.set(key, Json::string(*s)); };
    text("name", b.artistName); text("mbid", b.mbid); text("biography", b.biography); text("summary", b.summary); text("language", b.language);
    text("image", b.imageUrl); text("genre", b.genre); text("country", b.country); text("sourceName", std::string(sourceName(b.source)));
    out.set("source", Json::integer(static_cast<int>(b.source)));
    out.set("imageSource", Json::integer(static_cast<int>(b.imageSource)));
    out.set("imageType", Json::integer(static_cast<int>(b.imageType)));
    // The record has them without a sign.
    const auto count = [](std::int64_t n) { return parseJson(std::to_string(static_cast<std::uint64_t>(n)), {.allowFragment = true}).value(); };
    out.set("listeners", count(b.listeners));
    out.set("playcount", count(b.playcount));
    out.set("hasBiography", Json::boolean(b.hasBiography()));
    if (b.tags) {
        Json tags = Json::array();
        for (const std::string& t : *b.tags) tags.push(Json::string(t));
        out.set("tags", std::move(tags));
    }
    if (b.similar) {
        Json all = Json::array();
        for (const SimilarArtist& s : *b.similar) {
            Json one = Json::object();
            one.set("name", Json::string(s.name));
            one.set("thumbnail", textOrNull(s.thumbnailUrl));
            one.set("mbid", textOrNull(s.mbid));
            all.push(std::move(one));
        }
        out.set("similar", std::move(all));
    }
    return out;
}
inline void same(const jl::Json& got, const jl::Json& expected, const std::string& what, int line) {
    jl::test::report(got == expected, "", line, what + "\n  got      " + jl::writeJson(got) + "\n  expected " + jl::writeJson(expected));
}
struct Lines final : jl::Log {
    std::vector<std::string> all;
    void line(std::string_view s) override { all.emplace_back(s); }
};
