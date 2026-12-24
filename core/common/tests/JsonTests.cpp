#include "common/Json.h"
#include "common/Text.h"
#include "common/tests/Check.h"
#include "common/tests/JsonCases.h"
#include "common/tests/TextSamples.h"
#include <algorithm>
#include <atomic>
#include <fstream>
#include <iterator>
#include <limits>
#include <thread>

using namespace jl;
using Type = Json::Type;
using Keys = JsonWriteOptions::Keys;

namespace {
Json parsed(std::string_view text) {
    auto r = parseJson(text);
    CHECK(static_cast<bool>(r));
    return r ? std::move(r.value()) : Json();
}
bool refused(std::string_view text, const JsonReadOptions& options = {}) { return !parseJson(text, options); }

std::string fixture(const char* name) {
    std::ifstream file(std::string(JL_FIXTURES "/") + name, std::ios::binary);
    CHECK(file.good());
    return {std::istreambuf_iterator<char>(file), {}};
}
std::string nested(std::size_t depth, std::string_view open, std::string_view inside, std::string_view close) {
    std::string s;
    for (std::size_t i = 0; i < depth; ++i) s += open;
    s += inside;
    for (std::size_t i = 0; i < depth; ++i) s += close;
    return s;
}
}

TEST(readsAndRefusesAsFoundation) {
    for (const test::JsonCase& c : test::kJsonTexts) {
        const auto r = parseJson(c.text);
        CHECK_EQ(r ? writeJson(r.value()) : std::string(), c.written);
        if (!r) CHECK(r.error().kind == ErrorKind::Malformed && !r.error().message.empty());
    }
}

TEST(errorsSayWhere) {
    CHECK_EQ(parseJson("[1,\n  x]").error().message, "not a value (line 2, byte 3)");
    CHECK_EQ(parseJson("").error().message, "no JSON in the text (line 1, byte 1)");
}

TEST(numbersKeepTextAndKind) {
    const auto check = [](const test::JsonNumber& c) {
        const std::string text = "[" + std::string(c.text) + "]";
        const Json list = parsed(text);
        const Json& v = list.asArray()->front();
        CHECK(v.type() == (c.kind == 'i' ? Type::Int : c.kind == 'u' ? Type::UInt : Type::Double));
        CHECK_EQ(v.asInt().has_value(), c.kind == 'i');
        CHECK(v.asDouble().has_value() && v.isNumber());
        CHECK_EQ(v.numberAsInt().value_or(-99), c.integer);
        CHECK_EQ(v.numberString().value_or("none"), c.string);
        CHECK_EQ(writeJson(list), text);
    };
    for (const auto& c : test::kJsonNumbers) check(c);
    for (const auto& c : test::kJsonDecimals) check(c);
    CHECK_EQ(parsed("[0.1]").asArray()->front().asDouble().value_or(0), 0.1);
}

TEST(writesNumbersAsFoundation) {
    const std::pair<double, const char*> cases[] = {
        {0.1, "0.10000000000000001"}, {32.0, "32"}, {-0.0, "-0"}, {1e300, "1.0000000000000001e+300"}, {1e16, "10000000000000000"}, {1e17, "1e+17"},
        {1e-5, "1.0000000000000001e-05"}, {0.0001, "0.0001"}, {1.0 / 3, "0.33333333333333331"},
        {std::numeric_limits<double>::infinity(), "null"}, {std::numeric_limits<double>::quiet_NaN(), "null"}};
    for (const auto& [v, text] : cases) CHECK_EQ(writeJson(Json::number(v)), text);
    CHECK_EQ(writeJson(Json::integer(INT64_MIN)), "-9223372036854775808");
}

TEST(strictAndLooseReaders) {
    const Json o = parsed(R"({"t":true,"one":1,"f":1.0,"s":"x","n":null,"a":[]})");
    CHECK_EQ(o.find("t")->asBool().value_or(false), true);
    CHECK(!o.find("t")->asInt() && !o.find("t")->asDouble() && !o.find("t")->isNumber());
    CHECK_EQ(o.find("t")->numberAsInt().value_or(0), 1);
    CHECK_EQ(o.find("t")->numberAsDouble().value_or(0), 1.0);
    CHECK_EQ(o.find("t")->numberString().value_or(""), "1");
    CHECK(!o.find("one")->asBool());
    CHECK(!o.find("f")->asInt());
    CHECK_EQ(o.find("f")->numberAsInt().value_or(0), 1);
    CHECK(!o.find("s")->numberAsInt() && !o.find("s")->numberAsDouble() && !o.find("s")->numberString());
    CHECK(o.find("n") && o.find("n")->isNull());
    CHECK(!o.find("absent") && !o.find("s")->find("x") && !Json().find("x"));
    CHECK(o.find("a")->asArray() && !o.find("a")->asObject() && !o.asArray());
    CHECK_EQ(o.stringOr("s", "d"), "x");
    CHECK_EQ(o.stringOr("one", "d"), "d");
    CHECK_EQ(o.intOr("one", 5), 1);
    CHECK_EQ(o.intOr("f", 5), 5);
    CHECK_EQ(Json::number(std::numeric_limits<double>::quiet_NaN()).numberAsInt().value_or(7), 0);
}

TEST(changesKeepTheRest) {
    Json o = parsed(R"({"z":0.10,"b":{"unknown":[1.0,-0]},"a":1})");
    const Json before = o;
    o.set("b", Json::boolean(false));
    o.set("new", Json::string("/"));
    CHECK_EQ(writeJson(o), R"({"z":0.10,"b":false,"a":1,"new":"\/"})");
    CHECK_EQ(writeJson(before), R"({"z":0.10,"b":{"unknown":[1.0,-0]},"a":1})");
    CHECK(o.erase("z") && !o.erase("z"));
    Json copy = o;
    CHECK(copy.erase("a"));
    CHECK_EQ(writeJson(o), R"({"b":false,"a":1,"new":"\/"})");
    CHECK_EQ(writeJson(copy), R"({"b":false,"new":"\/"})");

    Json list = Json::array();
    list.push(Json::integer(1));
    Json other = list;
    other.push(other);                                     // its own old contents, not itself
    CHECK_EQ(writeJson(list), "[1]");
    CHECK_EQ(writeJson(other), "[1,[1]]");
    Json moved = std::move(other);
    CHECK(other.isNull());                                 // NOLINT: moving leaves null
    CHECK_EQ(writeJson(moved), "[1,[1]]");
    moved = moved.asArray()->back();
    CHECK_EQ(writeJson(moved), "[1]");

    Json fromNull;
    fromNull.set("k", Json());
    CHECK_EQ(writeJson(fromNull), R"({"k":null})");
    fromNull.push(Json::integer(2));
    CHECK_EQ(writeJson(fromNull), "[2]");
    CHECK_EQ(writeJson(Json::object({{"a", Json::integer(1)}, {"b", Json()}, {"a", Json::integer(2)}})), R"({"a":1,"b":null})");
}

TEST(equality) {
    const auto same = [](std::string_view a, std::string_view b) { return parsed(a) == parsed(b) && parsed(b) == parsed(a); };
    CHECK(same(R"({"a":1,"b":[true,{"c":null}]})", R"({"b":[true,{"c":null}],"a":1.0})"));
    CHECK(same("[-0,1e0,9223372036854775808]", "[0,1,9223372036854775808.0]"));
    for (const auto& [a, b] : std::vector<std::pair<const char*, const char*>>{
             {"[1]", "[true]"}, {"[1]", "[1,1]"}, {"[1,2]", "[2,1]"}, {R"({"a":1})", R"({"b":1})"}, {R"({"a":null})", "{}"}, {"[[]]", "[{}]"},
             {"[9223372036854775807]", "[9223372036854775808]"}, {"[9223372036854775807]", "[9223372036854775808.0]"},
             {"[18446744073709551616]", "[18446744073709551617]"}, {"[\"1\"]", "[1]"}, {"[0.1]", "[0.2]"}}) CHECK(!same(a, b));
    Json::Object forward, backward;
    for (int i = 0; i < 3000; ++i) forward.push_back({"key" + std::to_string(i), Json::integer(i)});
    backward.assign(forward.rbegin(), forward.rend());
    Json a = Json::object(forward), b = Json::object(backward);
    CHECK(a == b);
    b.set("key7", Json());
    CHECK(!(a == b));
}

TEST(repeatedKeysInLargeObjects) {
    for (const int count : {15, 16, 17, 500}) {
        std::string text = "{", expected = "{";
        for (int i = 0; i < count; ++i) {
            const std::string member = "\"k" + std::to_string(i) + "\":" + std::to_string(i);
            text += member + ",\"k" + std::to_string(i / 2) + "\":-1,";
            expected += (i ? "," : "") + member;
        }
        CHECK_EQ(writeJson(parsed(text + "}")), expected + "}");
    }
}

TEST(prettyLayout) {
    const Json v = parsed(R"({"a":[],"b":{"c":{},"d":[1,[]]}})");
    CHECK_EQ(writeJson(v, {Keys::AsStored, true, true}),
             "{\n  \"a\" : [\n\n  ],\n  \"b\" : {\n    \"c\" : {\n\n    },\n    \"d\" : [\n      1,\n      [\n\n      ]\n    ]\n  }\n}");
    CHECK_EQ(writeJson(Json::array(), {Keys::AsStored, true, true}), "[\n\n]");
    CHECK_EQ(writeJson(Json::object()), "{}");
}

TEST(keyOrder) {
    Json::Object members;
    for (const auto key : test::kJsonSortedKeys) members.push_back({std::string(key), Json()});
    const Json expected = Json::object(members);
    CHECK_EQ(expected.asObject()->size(), std::size(test::kJsonSortedKeys));
    const std::string text = writeJson(expected);
    test::TextSamples random(5);
    for (int round = 0; round < 20; ++round) {
        for (std::size_t i = members.size(); i > 1; --i) std::swap(members[i - 1], members[random.below(static_cast<std::uint32_t>(i))]);
        CHECK_EQ(writeJson(Json::object(members), {Keys::Apple, false, true}), text);
    }
    CHECK_EQ(writeJson(parsed(R"({"b":1,"a10":2,"a2":3,"B":4,"é":5})"), {Keys::Bytes}), R"({"B":4,"a10":2,"a2":3,"b":1,"é":5})");
    CHECK_EQ(writeJson(parsed(R"({"b":1,"a10":2,"a2":3})")), R"({"b":1,"a10":2,"a2":3})");
}

TEST(invalidUtf8IsRepairedOnWriting) {
    const std::string bad = "a\xFF\"b";
    CHECK_EQ(writeJson(Json::object({{bad, Json::string(bad)}, {"x", Json()}}), {Keys::Apple}),
             "{\"a\xEF\xBF\xBD\\\"b\":\"a\xEF\xBF\xBD\\\"b\",\"x\":null}");
}

TEST(savedFilesSurvive) {
    const std::pair<const char*, JsonWriteOptions> files[] = {
        {"json_columns.json", {Keys::Apple, true, true}}, {"json_links.json", {Keys::AsStored, false, false}},
        {"json_metadata_cache.json", {Keys::AsStored, true, true}}, {"json_groups.json", {Keys::Apple, false, false}}};
    for (const auto& [name, options] : files) {
        const std::string text = fixture(name);
        CHECK(text.size() > 100);
        CHECK_EQ(writeJson(parsed(text), options), text);
    }
}

TEST(optionsOfTheReader) {
    CHECK_EQ(parseJson("[1]", {.maxBytes = 2}).error().kind, ErrorKind::TooLarge);
    CHECK(!refused("[1]", {.maxBytes = 3}));
    for (const char* s : {"1", " -5 ", "1.5", "\"a\"", "null", "true"}) CHECK(!refused(s, {.allowFragment = true}));
    for (const char* s : {"", "1 2", "\"a", "01", "-", "nul"}) CHECK(refused(s, {.allowFragment = true}));
}

TEST(depth) {
    CHECK(!refused(nested(513, "[", "", "]")) && refused(nested(514, "[", "", "]")));
    CHECK(!refused(nested(512, "[", "1", "]")) && refused(nested(513, "[", "1", "]")));
    CHECK(!refused(nested(512, "{\"a\":", "{}", "}")) && refused(nested(513, "{\"a\":", "{}", "}")));
    CHECK(refused(nested(2'000'000, "[", "", "")));

    const std::string text = nested(500'000, "[{\"a\":", "1", "}]");
    const auto r = parseJson(text, {.maxDepth = std::numeric_limits<int>::max()});
    CHECK(r && writeJson(r.value()) == text);
    if (r) {
        const auto again = parseJson(text, {.maxDepth = std::numeric_limits<int>::max()});
        CHECK(again && again.value() == r.value());
        Json copy = r.value();
        copy.push(Json());                                 // frees nothing that r still has
        CHECK(!(copy == r.value()));
    }
}

TEST(copiesOnSeveralThreads) {
    const Json shared = parsed(R"({"list":[1,2,3],"n":0})");
    std::vector<std::thread> threads;
    std::atomic<int> right = 0;
    for (int t = 0; t < 4; ++t) {
        threads.emplace_back([copy = shared, t, &right]() mutable {
            for (int i = 0; i < 2000; ++i) {
                Json mine = copy;
                mine.set("n", Json::integer(t));
                if (mine.intOr("n", -1) == t && copy.intOr("n", -1) == 0) ++right;
            }
        });
    }
    for (auto& thread : threads) thread.join();
    CHECK_EQ(right.load(), 8000);
}

// Whatever comes in: an answer, and what was accepted reads back the same.
TEST(damagedText) {
    std::vector<std::string> seeds = {fixture("json_columns.json"), fixture("json_groups.json"), fixture("json_links.json")};
    for (const auto& c : test::kJsonTexts) if (!c.written.empty()) seeds.emplace_back(c.text);
    static constexpr std::string_view kPieces[] = {"\"", "\\", "\\u", "\\ud83d", "[", "]", "{", "}", ",", ":", "-", "0", "1e9", ".", "\xEF", "\x80", "null", "{\"a\":", "\x01"};
    test::TextSamples random(11);
    int accepted = 0;
    for (int i = 0; i < 20000; ++i) {
        std::string s = seeds[random.below(static_cast<std::uint32_t>(seeds.size()))];
        for (std::uint32_t n = 1 + random.below(3); n; --n) {
            const std::size_t at = random.below(static_cast<std::uint32_t>(s.size() + 1));
            switch (random.below(4)) {
            case 0: s.erase(at, 1 + random.below(4)); break;
            case 1: s.insert(at, kPieces[random.below(static_cast<std::uint32_t>(std::size(kPieces)))]); break;
            case 2: s.resize(at); break;
            default: if (at < s.size()) s[at] = static_cast<char>(random.below(256));
            }
        }
        const auto r = parseJson(s);
        if (!r) continue;
        ++accepted;
        const std::string text = writeJson(r.value(), {i % 2 ? Keys::Apple : Keys::AsStored, i % 3 == 0, i % 5 == 0});
        const auto again = parseJson(text);
        if (!again || !(again.value() == r.value())) CHECK_EQ(text, s);
    }
    CHECK(accepted > 1000);
}
