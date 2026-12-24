//
//  PlaylistFindTests.mm
//  foo_simplaylist_mac
//
//  src/Core/PlaylistFind (H4, unified-search design S37): the words (tokens, a quoted run one word, quotes split, no
//  syntax or prefixes, folding, words that fold to nothing dropped); FindModel's matches and current (the first at the
//  start, the first at or after the old current on new matches, wrapping, kept across no matches, cleared), next and
//  previous wrapping, and the empty model; the status text; PlaylistFind over an index: every word must match, folded
//  text and words, no words no matches, a text before the index, narrowing on a longer text and a full search on a
//  shorter one, a new index searched again with the current kept by index, a failed build, and reset.
//  Run by Scripts/build.sh.
//
// TEST_DEPS: src/Core/TextIndex.cpp src/Core/SearchFold.mm

#include "../src/Core/PlaylistFind.h"
#include "TestHarness.h"

#include <memory>
#include <string>
#include <vector>

using namespace simplaylist::find;

namespace {

using Words = std::vector<std::string>;
using Matches = std::vector<uint32_t>;

std::string joined(const Words &words) {
    std::string out;
    for (const std::string &word : words) {
        if (!out.empty()) out += '|';
        out += word;
    }
    return out;
}

std::string joined(const Matches &matches) {
    std::string out;
    for (uint32_t match : matches) {
        if (!out.empty()) out += ',';
        out += std::to_string(match);
    }
    return out;
}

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

// A playlist of six tracks, its texts as the own index holds them: the eight fields joined and folded.
std::shared_ptr<const TextIndex> playlist() {
    auto index = std::make_shared<TextIndex>();
    index->add(TextIndex::joinFields({"john coltrane", "", "a love supreme", "acknowledgement", "", "", "jazz", "1965"}));
    index->add(TextIndex::joinFields({"miles davis", "", "kind of blue", "so what", "", "", "jazz", "1959"}));
    index->add(TextIndex::joinFields({"john coltrane", "", "giant steps", "naima", "", "", "jazz", "1960"}));
    index->add(TextIndex::joinFields({"bjork", "", "debut", "human behaviour", "", "", "pop", "1993"}));
    index->add(TextIndex::joinFields({"john coltrane", "", "blue train", "moment's notice", "", "", "jazz", "1958"}));
    index->add(TextIndex::joinFields({"dvorak", "", "symphony no. 9", "largo", "", "", "classical", "1893"}));
    return index;
}

void testWords() {
    g_context = "words";
    CHECK_STR(joined(words("  john   coltrane ")), "john|coltrane", "split at spaces, trimmed");
    CHECK_STR(joined(words("\"a love supreme\" john")), "a love supreme|john", "a quoted run is one word");
    CHECK_STR(joined(words("ab\"cd")), "ab|cd", "a word split at its quote");
    CHECK_STR(joined(words("artist:davis")), "artist:davis", "no prefixes: the token is a word");
    CHECK_STR(joined(words("love AND blue")), "love|AND|blue", "no syntax: a keyword is a word");
    CHECK_STR(joined(words("")), "", "nothing typed: no words");
    CHECK_STR(joined(words("\"\" ")), "", "quotes alone: no words");

    g_context = "folded words";
    CHECK_STR(joined(foldedWords("John COLTRANE")), "john|coltrane", "lowered");
    CHECK_STR(joined(foldedWords("Bj\xC3\xB6rk Dvo\xC5\x99\xC3\xA1k")), "bjork|dvorak", "diacritics removed");
}

void testModel() {
    g_context = "model, empty";
    FindModel model;
    CHECK_EQ(model.current(), -1, "no current");
    CHECK_EQ(model.position(), 0, "position 0");
    CHECK_EQ(model.count(), 0, "count 0");
    CHECK(!model.next(), "next: nothing to go to");
    CHECK(!model.previous(), "previous: nothing to go to");

    g_context = "model, the first search";
    model.setMatches({3, 7, 12, 20});
    CHECK_EQ(model.current(), 3, "starts at the playlist's first match");
    CHECK_EQ(model.position(), 1, "1 of 4");
    CHECK_EQ(model.count(), 4, "4 matches");

    g_context = "model, next and previous";
    CHECK(model.next(), "next");
    CHECK_EQ(model.current(), 7, "the second");
    model.next();
    model.next();
    CHECK_EQ(model.current(), 20, "the last");
    CHECK(model.next(), "next at the last");
    CHECK_EQ(model.current(), 3, "wraps to the first");
    CHECK(model.previous(), "previous at the first");
    CHECK_EQ(model.current(), 20, "wraps to the last");
    CHECK_EQ(model.position(), 4, "4 of 4");

    g_context = "model, new matches";
    model.previous();  // at 12
    model.setMatches({1, 12, 30});
    CHECK_EQ(model.current(), 12, "the current still a match: kept");
    CHECK_EQ(model.position(), 2, "at its new place");
    model.setMatches({1, 5, 30});
    CHECK_EQ(model.current(), 30, "the current gone: the next match after it");
    model.setMatches({1, 5});
    CHECK_EQ(model.current(), 1, "none after it: wraps to the first");
    model.setMatches({});
    CHECK_EQ(model.current(), -1, "no matches: no current");
    CHECK_EQ(model.position(), 0, "position 0");
    model.setMatches({0, 1, 9});
    CHECK_EQ(model.current(), 1, "matches back: from where the current was");

    g_context = "model, cleared";
    model.clear();
    CHECK_EQ(model.count(), 0, "no matches");
    model.setMatches({4, 8});
    CHECK_EQ(model.current(), 4, "after a clear, the first again");

    g_context = "model, one match";
    model.setMatches({8});
    CHECK(model.next(), "next with one");
    CHECK_EQ(model.current(), 8, "stays on it");
    CHECK(model.previous(), "previous with one");
    CHECK_EQ(model.current(), 8, "stays on it");
}

void testStatus() {
    g_context = "status";
    CHECK_STR(statusText(false, true, false, 0, 0), "", "no words: nothing");
    CHECK_STR(statusText(true, false, false, 0, 0), "Searching\xE2\x80\xA6", "the index not in yet");
    CHECK_STR(statusText(true, false, true, 0, 0), "Couldn't search", "its build failed");
    CHECK_STR(statusText(true, true, false, 0, 0), "No matches", "no matches");
    CHECK_STR(statusText(true, true, false, 3, 12), "3 of 12", "n of m");
    CHECK_STR(statusText(true, true, false, 1204, 50000), "1,204 of 50,000", "grouped digits");
}

void testFind() {
    g_context = "find, a text before the index";
    PlaylistFind find;
    find.setText("coltrane");
    CHECK(!find.ready(), "not ready");
    CHECK_EQ(find.model().count(), 0, "no matches yet");
    CHECK_STR(find.statusText(), "Searching\xE2\x80\xA6", "says so");

    g_context = "find, the index comes";
    find.setIndex(playlist());
    CHECK(find.ready(), "ready");
    CHECK_STR(joined(find.model().matches()), "0,2,4", "the text searched on it");
    CHECK_EQ(find.model().current(), 0, "at the first");
    CHECK_STR(find.statusText(), "1 of 3", "1 of 3");

    g_context = "find, every word";
    find.setText("Coltrane BLUE");
    CHECK_STR(joined(find.model().matches()), "4", "only the track with both");
    find.setText("blue");
    CHECK_STR(joined(find.model().matches()), "1,4", "a shorter text: a full search");
    CHECK_EQ(find.model().current(), 4, "the current kept");
    find.setText("bj\xC3\xB6rk");
    CHECK_STR(joined(find.model().matches()), "3", "folded words find folded text");
    find.setText("jazz 1959");
    CHECK_STR(joined(find.model().matches()), "1", "genre and date are fields too");
    find.setText("coltrane naima steps");
    CHECK_STR(joined(find.model().matches()), "2", "words in different fields");
    find.setText("\"giant steps\"");
    CHECK_STR(joined(find.model().matches()), "2", "a quoted run as a phrase");
    find.setText("supreme\nack");
    CHECK_STR(joined(find.model().matches()), "0", "the text's newline is a space");
    find.setText("nothing here");
    CHECK_EQ(find.model().count(), 0, "no matches");
    CHECK_STR(find.statusText(), "No matches", "says so");
    find.setText("   ");
    CHECK_EQ(find.model().count(), 0, "no words: no matches");
    CHECK(!find.hasWords(), "and no words");
    CHECK_STR(find.statusText(), "", "nothing said");

    g_context = "find, narrowing";
    find.setText("j");
    CHECK_STR(joined(find.model().matches()), "0,1,2,3,4", "j: bjork holds one too");
    find.setText("jo");
    CHECK_STR(joined(find.model().matches()), "0,2,3,4", "jo, narrowed from j's hits");
    find.setText("joh col");
    CHECK_STR(joined(find.model().matches()), "0,2,4", "two words, still narrowed");
    find.setText("jazz");
    CHECK_STR(joined(find.model().matches()), "0,1,2,4", "a word that doesn't hold the last: a full search");

    g_context = "find, next and previous";
    find.setText("coltrane");
    CHECK_EQ(find.model().current(), 0, "at the first");
    find.model().next();
    find.model().next();
    CHECK_EQ(find.model().current(), 4, "the third");
    CHECK_STR(find.statusText(), "3 of 3", "3 of 3");

    g_context = "find, a new index (an edit)";
    // Track 0 removed: the others move up one, and track 4 is now 3.
    auto edited = std::make_shared<TextIndex>();
    edited->add(TextIndex::joinFields({"miles davis", "", "kind of blue", "so what", "", "", "jazz", "1959"}));
    edited->add(TextIndex::joinFields({"john coltrane", "", "giant steps", "naima", "", "", "jazz", "1960"}));
    edited->add(TextIndex::joinFields({"bjork", "", "debut", "human behaviour", "", "", "pop", "1993"}));
    edited->add(TextIndex::joinFields({"john coltrane", "", "blue train", "moment's notice", "", "", "jazz", "1958"}));
    find.setIndex(edited);
    CHECK_STR(joined(find.model().matches()), "1,3", "searched again on the new index");
    CHECK_EQ(find.model().current(), 1, "the current by index: past the end, wrapped to the first");
    find.model().next();
    CHECK_EQ(find.model().current(), 3, "next");
    find.setIndex(playlist());
    CHECK_EQ(find.model().current(), 4, "by index: the first match at or after 3");

    g_context = "find, a failed build";
    find.setIndex(nullptr);
    CHECK(find.failed(), "failed");
    CHECK_EQ(find.model().count(), 0, "no matches");
    CHECK_STR(find.statusText(), "Couldn't search", "says so");
    find.setIndex(playlist());
    CHECK(!find.failed(), "a later index clears it");
    CHECK_EQ(find.model().count(), 3, "and searches");

    g_context = "find, reset";
    find.reset();
    CHECK(!find.ready(), "no index");
    CHECK(!find.hasWords(), "no words");
    CHECK_EQ(find.model().count(), 0, "no matches");
    find.setIndex(playlist());
    find.setText("coltrane");
    CHECK_EQ(find.model().current(), 0, "a fresh find starts at the first");
}

}  // namespace

int main() {
    testWords();
    testModel();
    testStatus();
    testFind();
    TEST_MAIN_END();
}
