//
//  TextIndexTests.cpp
//  foo_simplaylist_mac
//
//  core/simplaylist/TextIndex (unified-search design S30, U1-2): joinFields; add and text; search with one word, several, none,
//  empty words, a word across a field boundary; hits in row order; within (narrowing, rows out of range skipped); abort
//  at the first stride and after the last row, with `out` cleared; replace shorter, longer, of a row not added, and
//  compaction keeping every row's text; clear.
//  Pure C++, compiled standalone; run by Scripts/build.sh.
//

#include "simplaylist/TextIndex.h"
#include "TestHarness.h"

#include <string>
#include <vector>

using namespace jl::simplaylist;

namespace {

using Rows = std::vector<TextIndex::Row>;

TextIndex sample() {
    TextIndex index;
    index.add(
        TextIndex::joinFields({"john coltrane", "", "a love supreme", "acknowledgement", "", "", "jazz", "1965"}));
    index.add(TextIndex::joinFields({"miles davis", "", "kind of blue", "so what", "", "", "jazz", "1959"}));
    index.add(TextIndex::joinFields({"john coltrane", "", "giant steps", "naima", "", "", "jazz", "1960"}));
    index.add(TextIndex::joinFields({"bjork", "", "debut", "human behaviour", "", "", "pop", "1993"}));
    return index;
}

Rows find(const TextIndex &index, const std::vector<std::string> &words, const Rows *within = nullptr) {
    Rows out = {999};
    CHECK(index.search(words, within, out), "not aborted");
    return out;
}

void testJoin() {
    g_context = "join";
    CHECK(TextIndex::joinFields({"a", "b", "c"}) == "a\nb\nc", "newlines between fields");
    CHECK(TextIndex::joinFields({"a\nb", "c\rd"}) == "a b\nc d", "newlines inside a field made spaces");
    CHECK(TextIndex::joinFields({}).empty(), "no fields");
    CHECK(TextIndex::joinFields({"", ""}) == "\n", "empty fields keep their place");
}

void testSearch() {
    g_context = "search";
    const TextIndex index = sample();
    CHECK_EQ(index.size(), 4, "four rows");
    CHECK(index.text(1).substr(0, 11) == "miles davis", "a row's text");
    CHECK(index.text(9).empty(), "a row not added has none");
    CHECK(find(index, {"coltrane"}) == Rows({0, 2}), "one word, rows in order");
    CHECK(find(index, {"coltrane", "naima"}) == Rows({2}), "every word must be found");
    CHECK(find(index, {"naima", "coltrane"}) == Rows({2}), "word order doesn't matter");
    CHECK(find(index, {"jazz"}) == Rows({0, 1, 2}), "a genre");
    CHECK(find(index, {"195"}) == Rows({1}), "a substring of a date");
    CHECK(find(index, {"ane\na"}).empty(), "a word can't cross a field boundary");
    CHECK(find(index, {"xyz"}).empty(), "no hits");
    CHECK(find(index, {}).empty(), "no words: no hits");
    CHECK(find(index, {"", ""}).empty(), "empty words only: no hits");
    CHECK(find(index, {"", "bjork"}) == Rows({3}), "an empty word skipped");
    CHECK(find(index, {"j"}) == Rows({0, 1, 2, 3}), "one letter");
}

void testWithin() {
    g_context = "within";
    const TextIndex index = sample();
    const Rows last = {0, 2};
    CHECK(find(index, {"coltrane", "giant"}, &last) == Rows({2}), "only the last hits searched");
    const Rows others = {1, 3};
    CHECK(find(index, {"coltrane"}, &others).empty(), "rows outside within aren't searched");
    const Rows outOfRange = {2, 7, 4000000000u};
    CHECK(find(index, {"coltrane"}, &outOfRange) == Rows({2}), "rows out of range skipped");
    const Rows none;
    CHECK(find(index, {"coltrane"}, &none).empty(), "within nothing");
}

void testAbort() {
    g_context = "abort";
    TextIndex index;
    for (int i = 0; i < 10000; i++) index.add(i % 2 ? "odd row" : "even row");
    Rows out = {1, 2, 3};
    int calls = 0;
    CHECK(!index.search({"row"}, nullptr, out, [&calls] { return ++calls >= 1; }), "aborted at the first stride");
    CHECK(out.empty(), "out cleared");
    CHECK_EQ(calls, 1, "asked once");

    calls = 0;
    CHECK(index.search({"odd"}, nullptr, out, [&calls] { return ++calls > 99; }), "never aborted");
    CHECK_EQ(out.size(), 5000, "every odd row");
    CHECK_EQ(calls, 3, "asked at rows 4096 and 8192, and after the last");

    calls = 0;
    CHECK(!index.search({"odd"}, nullptr, out, [&calls] { return ++calls == 3; }), "aborted after the last row");
    CHECK(out.empty(), "out cleared then too");
    CHECK(index.search({"odd"}, nullptr, out, {}), "no abort callback");
    CHECK_EQ(out.size(), 5000, "every odd row again");
}

void testReplace() {
    g_context = "replace";
    TextIndex index = sample();
    index.replace(1, "miles\nkind of blue");
    CHECK(index.text(1) == "miles\nkind of blue", "shorter, in place");
    CHECK(find(index, {"davis"}).empty(), "the old text is gone");
    CHECK(find(index, {"kind"}) == Rows({1}), "the new text is found");
    index.replace(3, "bjork\ndebut\nhuman behaviour\nvenus as a boy\npop\n1993");
    CHECK(index.text(3) == "bjork\ndebut\nhuman behaviour\nvenus as a boy\npop\n1993", "longer, appended");
    CHECK(find(index, {"venus"}) == Rows({3}), "found after growing");
    index.replace(9, "nothing");
    CHECK_EQ(index.size(), 4, "a row not added is ignored");

    const std::vector<std::string> before = {std::string(index.text(0)), std::string(index.text(1)),
                                             std::string(index.text(2))};
    const size_t storedBefore = index.storedBytes();
    for (int i = 0; i < 20; i++) index.replace(3, std::string(200 + (size_t)i * 10, 'x'));
    CHECK(index.storedBytes() < storedBefore + 20 * 300, "compaction keeps the store from growing without bound");
    CHECK(index.text(0) == before[0] && index.text(1) == before[1] && index.text(2) == before[2],
          "compaction keeps every row's text");
    CHECK(index.text(3) == std::string(390, 'x'), "the last replacement kept");
    CHECK(find(index, {"coltrane"}) == Rows({0, 2}), "searches still find the others");

    index.clear();
    CHECK_EQ(index.size(), 0, "cleared");
    CHECK_EQ(index.storedBytes(), 0, "no bytes kept");
    CHECK_EQ(index.add("again"), 0, "rows start at 0 again");
}

}  // namespace

int main() {
    testJoin();
    testSearch();
    testWithin();
    testAbort();
    testReplace();
    TEST_MAIN_END();
}
