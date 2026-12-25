#include "common/PlainText.h"
#include "common/Text.h"
#include "common/tests/Check.h"
#include <chrono>

using namespace jl;

TEST(entities) {
    CHECK_EQ(text::decodeEntities("a &amp; b &lt;i&gt; &quot;c&quot; it&#39;s&nbsp;d"), "a & b <i> \"c\" it's d");
    CHECK_EQ(text::decodeEntities("&amp;lt; &amp;amp; &AMP; &copy; &#38; &amp"), "< &amp; &AMP; &copy; &#38; &amp");
    CHECK_EQ(text::decodeEntities("&&amp;amp;"), "&&amp;");
    CHECK_EQ(text::decodeEntities("&lt;\xCC\x81"), "&lt;\xCC\x81");           // the accent belongs to the ";"
    CHECK_EQ(text::decodeEntities("&lt\xCD\xBE" "a&lt;"), "<a<");                    // U+037E is equivalent to ";"
    CHECK_EQ(text::decodeEntities("&lt\xCD\xBE"), "<");
    CHECK_EQ(text::decodeEntities("&lt\xCD\xBE\xCC\x81&lt;"), "&lt\xCD\xBE\xCC\x81<");
    CHECK_EQ(text::decodeEntities(""), "");
}

TEST(tags) {
    CHECK_EQ(text::stripTags("a<b>c</b>d<br/>\n<a href=\"x\ny\">z</a>"), "acd\nz");
    CHECK_EQ(text::stripTags("1 < 2"), "1 < 2");
    CHECK_EQ(text::stripTags("<>x<>"), "<>x<>");
    CHECK_EQ(text::stripTags("<<b>x>"), "x>");
    CHECK_EQ(text::stripTags("<><b>x<b"), "<>x<b");
    CHECK_EQ(text::stripTags(">x<"), ">x<");
    CHECK_EQ(text::plainFromHtml("&lt;script&gt;x&lt;/script&gt; &amp;lt;b&amp;gt;y"), "x y");
}

namespace {
// Each entity searched for in the whole text
std::string decodedByWholeSearch(std::string s) {
    const char* entities[][2] = {{"&amp;", "&"}, {"&lt;", "<"}, {"&gt;", ">"}, {"&quot;", "\""}, {"&#39;", "'"}, {"&nbsp;", " "}};
    for (const auto& [entity, character] : entities) {
        std::string out;
        std::size_t start = 0;
        while (const std::optional<text::Match> match = text::find(s, entity, 0, start)) {
            out.append(s, start, match->at - start).append(character);
            start = match->at + match->length;
        }
        s = out.append(s, start);
    }
    return s;
}
}

TEST(asTheWholeSearch) {
    const char* pieces[] = {"&amp;", "&lt;", "&gt;", "&quot;", "&#39;", "&nbsp;", "&amp", "&lt", "&#39", "amp;", "lt;", "&", ";", "x", "\xCD\xBE",
                            "\xCC\x81", "\xCD\x8F", "\xE2\x80\x8C", "\xE2\x80\x8D", "\xE0\xA4\x83", "\xEF\xB8\x8F", "\xC3\xA9", "\xE1\x85\xA0",
                            "\xF0\x9F\x8E\xB5", "\xF0\x9D\x85\xA5", "\xF0\x9F\x8F\xBD", "\xFF", "\xCC", "\xF0\x9D"};
    std::uint32_t seed = 11;
    int changed = 0;
    for (int round = 0; round < 30000; round++) {
        std::string s;
        for (int i = 0, n = round % 12; i < n; i++) {
            seed = seed * 1664525u + 1013904223u;
            s += pieces[(seed >> 16) % std::size(pieces)];
        }
        const std::string decoded = text::decodeEntities(s);
        CHECK_EQ(decoded, decodedByWholeSearch(s));
        changed += decoded != s;
    }
    CHECK(changed > 10000);
}

TEST(longText) {
    // Takes milliseconds; over a minute when each entity costs a pass over the whole text.
    constexpr int kCount = 40000;
    std::string s, plain;
    for (int i = 0; i < kCount; i++) {
        s += "x\xC3\xA9&#39;&lt;b&gt;";
        plain += "x\xC3\xA9'";
    }
    const auto start = std::chrono::steady_clock::now();
    CHECK(text::plainFromHtml(s) == plain);
    CHECK(std::chrono::steady_clock::now() - start < std::chrono::seconds(15));
}
