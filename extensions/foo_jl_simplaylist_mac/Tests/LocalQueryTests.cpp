//
//  LocalQueryTests.cpp
//  foo_simplaylist_mac
//
//  src/Core/LocalQuery.h (unified-search design 5.5, S30, U1-2): normalizing; syntax detection (field references,
//  keywords in capitals only, SORT BY, ALL, keywords inside quotes); prefixes (any case, quoted values, the value in
//  the next token, a dangling prefix dropped, several clauses, a quote inside a value split); Words' text and words;
//  the core's query for each kind; needsCore; narrows over folded words; the label.
//  Pure C++, compiled standalone; run by Scripts/build.sh.
//

#include "../src/Core/LocalQuery.h"
#include "TestHarness.h"

#include <string>
#include <vector>

using namespace LocalQuery;

namespace {

using Words = std::vector<std::string>;

#define CHECK_STR(actual, expected, what)                                                                         \
    do {                                                                                                          \
        const std::string chk_a = (actual), chk_e = (expected);                                                   \
        g_checks++;                                                                                               \
        if (chk_a != chk_e) {                                                                                     \
            g_failures++;                                                                                         \
            printf("FAIL %s:%d [%s] %s: got \"%s\", expected \"%s\"\n", __FILE__, __LINE__, g_context.c_str(),   \
                   what, chk_a.c_str(), chk_e.c_str());                                                           \
        }                                                                                                         \
    } while (0)

void testNormalize() {
    g_context = "normalize";
    CHECK_STR(normalize("  john   coltrane \t"), "john coltrane", "trimmed and collapsed");
    CHECK_STR(normalize("\n\t "), "", "only white space");
    CHECK_STR(normalize("a\tb\nc"), "a b c", "tabs and newlines are spaces");
    CHECK_STR(normalize("Bj\xC3\xB6rk"), "Bj\xC3\xB6rk", "UTF-8 kept as it is");
    CHECK_STR(searchLabel("  Love   Supreme "), "Love Supreme", "the label is the normalized text, case kept");
}

void testSyntax() {
    g_context = "syntax";
    CHECK(isSyntax("%artist% IS coltrane"), "a field reference");
    CHECK(isSyntax("%album artist%"), "a field name with a space");
    CHECK(!isSyntax("100% pure"), "one percent sign");
    CHECK(!isSyntax("50 % off %"), "a percent sign followed by a space");
    CHECK(isSyntax("coltrane AND davis"), "AND");
    CHECK(isSyntax("NOT live"), "NOT");
    CHECK(isSyntax("genre HAS jazz"), "HAS");
    CHECK(isSyntax("date GREATER 1960"), "GREATER");
    CHECK(isSyntax("comment MISSING"), "MISSING");
    CHECK(isSyntax("added DURING LAST 2 WEEKS"), "DURING");
    CHECK(!isSyntax("love is all"), "keywords in small letters are words");
    CHECK(!isSyntax("Not Fade Away"), "keywords in mixed case are words");
    CHECK(isSyntax("jazz SORT BY %date%"), "SORT BY");
    CHECK(isSyntax("jazz SORT DESCENDING BY date"), "SORT DESCENDING BY");
    CHECK(!isSyntax("SORT"), "SORT alone is a word");
    CHECK(isSyntax("ALL"), "ALL alone");
    CHECK(!isSyntax("ALL I WANT"), "ALL among other words");
    CHECK(!isSyntax("\"AND\" more"), "a keyword inside quotes");
    CHECK(!isSyntax("ANDROMEDA"), "a keyword inside a word");
    CHECK(parse("coltrane AND artist:davis").kind == Kind::Syntax, "syntax wins over a prefix");
    CHECK_STR(build(parse("  %date%  GREATER 1960 ")), "%date% GREATER 1960", "syntax runs as typed, normalized");
}

void testPrefixes() {
    g_context = "prefixes";
    Parsed p = parse("artist:coltrane");
    CHECK(p.kind == Kind::Prefixed, "a prefix");
    CHECK_EQ(p.clauses.size(), 1, "one clause");
    if (p.clauses.size() == 1) {
        CHECK(p.clauses[0].field == Field::Artist, "artist");
        CHECK_STR(p.clauses[0].value, "coltrane", "its value");
    }
    CHECK_STR(build(p), "artist HAS \"coltrane\"", "the clause, its value quoted");

    CHECK(parse("ARTIST:x").kind == Kind::Prefixed, "the name in capitals");
    CHECK(parse("Title:x").kind == Kind::Prefixed, "the name capitalized");
    CHECK_STR(build(parse("year:1959")), "date HAS \"1959\"", "year: is date");
    CHECK_STR(build(parse("album:\"a love supreme\"")), "album HAS \"a love supreme\"", "a quoted value keeps spaces");
    CHECK_STR(build(parse("album:\"a love supreme")), "album HAS \"a love supreme\"", "the closing quote optional");
    CHECK_STR(build(parse("artist: coltrane")), "artist HAS \"coltrane\"", "the value in the next token");
    CHECK_STR(build(parse("artist: album:x")), "album HAS \"x\"", "the next token a prefix: no value taken from it");
    CHECK_STR(build(parse("title:don\"t")), "title HAS \"don\" AND title HAS \"t\"", "a quote inside splits the value");

    p = parse("artist:coltrane title:naima");
    CHECK_STR(build(p), "artist HAS \"coltrane\" AND title HAS \"naima\"", "two clauses");

    p = parse("artist:coltrane love");
    CHECK(p.kind == Kind::Prefixed, "a prefix and a word");
    CHECK(p.words == Words({"love"}), "the word kept");
    CHECK_STR(build(p),
              "artist HAS \"coltrane\" AND \"%artist% %album artist% %album% %title% %composer% %performer% %genre% "
              "%date%\" HAS \"love\"",
              "the word in the own index's fields");
    CHECK_STR(build(parse("artist:x \"a love\"")),
              "artist HAS \"x\" AND \"%artist% %album artist% %album% %title% %composer% %performer% %genre% %date%\" "
              "HAS \"a love\"",
              "a quoted word keeps its space");
    CHECK(needsCore(p), "prefixed text runs on the core's index");
    CHECK(parse("artist:").kind == Kind::Empty, "a dangling prefix alone: nothing to search");
    CHECK(parse("artist:\"\"").kind == Kind::Empty, "a value of quotes only: nothing to search");
    CHECK(parse("composer:x").kind == Kind::Words, "an unknown prefix is a word");
}

void testWords() {
    g_context = "words";
    Parsed p = parse("  john   coltrane ");
    CHECK(p.kind == Kind::Words, "plain words");
    CHECK_STR(p.text, "john coltrane", "normalized");
    CHECK(p.words == Words({"john", "coltrane"}), "split at spaces");
    CHECK_STR(build(p), "john coltrane", "the core runs the text as typed");
    CHECK(!needsCore(p), "words run on either engine");

    p = parse("love artist:");
    CHECK(p.kind == Kind::Words, "a dangling prefix among words");
    CHECK_STR(p.text, "love", "the dangling prefix left out of the text");
    CHECK(p.words == Words({"love"}), "and out of the words");

    p = parse("\"a love\" supreme");
    CHECK_STR(p.text, "\"a love\" supreme", "quotes kept in the core's text");
    CHECK(p.words == Words({"a love", "supreme"}), "a quoted run is one word for parse");
    p = parse("don\"t stop");
    CHECK(p.words == Words({"don", "t stop"}), "an unclosed quote runs to the end");
    p = parse("\"\" x");
    CHECK_STR(p.text, "x", "a token of quotes only is dropped");
    CHECK(parse("").kind == Kind::Empty, "empty");
    CHECK(parse("   ").kind == Kind::Empty, "white space only");
    CHECK_STR(build(parse("  ")), "", "nothing to run");
    CHECK(!needsCore(parse("")), "empty needs no core");
}

void testNarrows() {
    g_context = "narrows";
    CHECK(narrows({"colt"}, {"coltrane"}), "a word grows");
    CHECK(narrows({"colt"}, {"colt", "love"}), "a word added");
    CHECK(narrows({"love", "colt"}, {"coltrane", "lovely"}), "words reordered and grown");
    CHECK(narrows({"oltr"}, {"coltrane"}), "a word grown at the front");
    CHECK(!narrows({"coltrane"}, {"colt"}), "a word shrinks");
    CHECK(!narrows({"colt", "love"}, {"colt"}), "a word removed");
    CHECK(!narrows({"colt"}, {"davis"}), "another word");
    CHECK(!narrows({}, {"colt"}), "nothing before");
    CHECK(!narrows({""}, {"colt"}), "only an empty word before");
    CHECK(narrows({"", "colt"}, {"coltrane"}), "an empty word skipped");
    CHECK(narrows({"colt"}, {"colt"}), "the same words");
    CHECK(narrows({"\xC3\xA9t\xC3\xA9"}, {"\xC3\xA9t\xC3\xA9s"}), "UTF-8 bytes");
}

}  // namespace

int main() {
    testNormalize();
    testSyntax();
    testPrefixes();
    testWords();
    testNarrows();
    TEST_MAIN_END();
}
