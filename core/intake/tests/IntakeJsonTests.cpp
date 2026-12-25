//
//  IntakeJsonTests.cpp
//  foo_jl_intake
//
//  Unit tests for IntakeJson: what it takes beyond common/Json.h. The JSON
//  texts at the edge are in IntakeReplyFixtureTests.
//

#include "intake/IntakeJson.h"
#include "intake/tests/Suite.h"

using namespace jl;
using namespace jl::intake;
using namespace std::string_literals;

namespace {

// The text of the array's only string.
std::string only(const std::string &json) {
    const Json value = parseJsonValue(json);
    const Json::Array *list = value.asArray();
    if (list == nullptr || list->size() != 1 || list->front().asString() == nullptr) return "not one string";
    return *list->front().asString();
}

std::string wide(const std::u16string &text, size_t width, bool bigEndian) {
    std::string out;
    for (const char16_t c : text) {
        for (size_t k = 0; k < width; k++) {
            const size_t shift = 8 * (bigEndian ? width - 1 - k : k);
            out += static_cast<char>(shift < 16 ? (c >> shift) & 0xFF : 0);
        }
    }
    return out;
}

} // namespace

TEST(encodings) {
    const std::u16string text = u"[\"Caf\u00E9 \u2028\"]";
    for (const size_t width : {2u, 4u}) {
        for (const bool big : {false, true}) {
            g_context = std::to_string(8 * width) + (big ? " big" : " little");
            CHECK_EQ(only(wide(text, width, big)), "Caf\u00E9 \u2028", "without a mark");
            // The little-endian mark of UTF-32 begins like that of UTF-16.
            const bool taken = width == 2 || big;
            CHECK_EQ(only(wide(u"\uFEFF" + text, width, big)), taken ? "Caf\u00E9 \u2028" : "not one string", "with a mark");
            CHECK(parseJsonValue(wide(text, width, big) + " ").isNull(), "half a character");
        }
    }
    g_context = "pairs";
    CHECK_EQ(only(wide(u"[\"\U0001F600\"]", 2, false)), "\U0001F600", "a pair in UTF-16");
    CHECK(parseJsonValue(wide(u"[\"", 2, false) + "\x3D\xD8" + wide(u"\"]", 2, false)).isNull(), "half a pair");
    CHECK(parseJsonValue(wide(u"[\"", 4, true) + "\0\x11\0\0"s + wide(u"\"]", 4, true)).isNull(), "past U+10FFFF");
    g_context = "UTF-8";
    CHECK_EQ(only("[\"a\xA9\"]"), "a\uFFFD", "a stray A9 reads as U+FFFD");
    CHECK(parseJsonValue("[\"a\xAA\"]").isNull(), "another stray byte is refused");
}

TEST(marks) {
    g_context = "marks";
    CHECK_EQ(only("[\"\uFEFFx\"]"), "x", "one at the start goes");
    CHECK_EQ(only("[\"\\uFeFfx\"]"), "x", "as an escape too");
    CHECK_EQ(only("[\"\uFEFF\uFEFFx\"]"), "\uFEFFx", "only one");
    CHECK_EQ(only("[\"x\uFEFF\"]"), "x\uFEFF", "a later one stays");
    const Json v = parseJsonValue("{\"\uFEFFa\":[1.5,{\"b\":\"\uFEFF\"}],\"a\":2}");
    CHECK_EQ(v.asObject()->size(), 1u, "keys that become equal: the first stays");
    const Json *a = v.find("a");
    CHECK(a != nullptr && a->asArray()->front().asDouble() == 1.5, "a number beside it");
    CHECK_EQ(textOrEmpty(a->asArray()->back().find("b")), "", "nothing left");
}

TEST(surrogates) {
    g_context = "surrogates";
    CHECK_EQ(only("[\"a\\ud83d\"]"), "a\uFFFD", "a high one alone");
    CHECK_EQ(only("[\"\\ude00\\ud83d\\ude00\"]"), "\uFFFD\U0001F600", "a low one before a pair");
    CHECK_EQ(only("[\"\\\\ud83d\"]"), "\\ud83d", "an escaped backslash is no escape");
    CHECK(parseJsonValue("[\"\\ud83d\" x]").isNull(), "other faults stay");
}

TEST(members) {
    g_context = "members";
    const Json v = parseJsonValue("{\"t\":true,\"f\":false,\"one\":1,\"s\":\"a\\u0000b\",\"n\":null}");
    CHECK(isTrue(v.find("t")), "true");
    CHECK(!isTrue(v.find("f")) && !isTrue(v.find("one")) && !isTrue(v.find("none")) && !isTrue(v.find("n")), "not true");
    CHECK_EQ(*stringOf(v.find("s")), "a\0b"s, "the whole string");
    CHECK_EQ(textOrEmpty(v.find("s")), "a", "up to the NUL");
    CHECK(stringOf(v.find("one")) == nullptr && stringOf(nullptr) == nullptr, "no string");
    CHECK_EQ(textOrEmpty(v.find("one")) + textOrEmpty(v.find("n")) + textOrEmpty(nullptr), "", "empty for the rest");
}
