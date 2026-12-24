//
//  HelpMarkupTests.cpp
//  foo_simplaylist_mac
//
//  The (?) texts' tiny markup (core/simplaylist/HelpMarkup.h, P11-1, D353): each line kind (paragraph, "# " heading, "- " bullet,
//  "1. " step) with its marker, an empty line as a gap before the next line and never before the first, several empty
//  lines as one gap; `code` with its contents as they are, [text](https://...) as a link with its address, http too;
//  a marker that doesn't close (a lone backtick, empty backticks, a [ with no address, an address that isn't http(s) or
//  holds a space, a label with a bracket) shown as it is; backslash escapes before ASCII punctuation only; UTF-8 passed
//  through whole; plainText joins the lines' texts, a marker and a tab before an item; escape() makes any text, paths
//  with backticks, brackets and backslashes, line starts that would read as markers, show as it is, checked over fixed
//  cases and a seeded run of random texts. Pure C++, compiled standalone; run by Scripts/build.sh.
//

#include "simplaylist/HelpMarkup.h"
#include "TestHarness.h"

#include <cstdint>
#include <string>
#include <vector>

using namespace jl::simplaylist;

using namespace jl::simplaylist::help_markup;

namespace {

#define CHECK_STR(actual, expected, what)                                                                       \
    do {                                                                                                        \
        g_checks++;                                                                                             \
        const std::string chk_a = (actual);                                                                     \
        const std::string chk_e = (expected);                                                                   \
        if (chk_a != chk_e) {                                                                                   \
            FAIL_AT(__FILE__, __LINE__, "%s: got \"%s\", expected \"%s\"", what, chk_a.c_str(), chk_e.c_str()); \
        }                                                                                                       \
    } while (0)

// One line's runs as "kind:text" pieces, a link's with "->address", joined by "|".
std::string runsOf(const Line &line) {
    std::string out;
    for (const Run &run : line.runs) {
        if (!out.empty()) out += "|";
        out += run.kind == RunKind::Text ? "text:" : run.kind == RunKind::Code ? "code:" : "link:";
        out += run.text;
        if (run.kind == RunKind::Link) out += "->" + run.url;
    }
    return out;
}

std::string runsOf(std::string_view source) {
    const std::vector<Line> lines = parse(source);
    return lines.size() == 1 ? runsOf(lines[0]) : "(" + std::to_string(lines.size()) + " lines)";
}

// A small seeded generator, the same texts on every run.
struct Random {
    uint32_t state;
    uint32_t next() {
        state ^= state << 13;
        state ^= state >> 17;
        state ^= state << 5;
        return state;
    }
};

}  // namespace

int main() {
    g_context = "line kinds";
    {
        const std::vector<Line> lines = parse("Intro\n# Heading\n- item\n12. step\nplain");
        CHECK_EQ(lines.size(), 5u, "five lines");
        if (lines.size() == 5) {
            CHECK(lines[0].kind == LineKind::Paragraph && lines[0].marker.empty(), "a paragraph, no marker");
            CHECK(lines[1].kind == LineKind::Heading && lines[1].marker.empty(), "# opens a heading");
            CHECK_STR(runsOf(lines[1]), "text:Heading", "the heading's text without its marker");
            CHECK(lines[2].kind == LineKind::Bullet, "- opens a bullet");
            CHECK_STR(lines[2].marker, "\xE2\x80\xA2", "shown as U+2022");
            CHECK_STR(runsOf(lines[2]), "text:item", "the item's text");
            CHECK(lines[3].kind == LineKind::Numbered, "12. opens a numbered step");
            CHECK_STR(lines[3].marker, "12.", "its number kept");
            CHECK_STR(runsOf(lines[3]), "text:step", "the step's text");
            CHECK(lines[4].kind == LineKind::Paragraph, "and a paragraph again");
            bool noGaps = true;
            for (const Line &line : lines) noGaps = noGaps && !line.gapBefore;
            CHECK(noGaps, "single line breaks: no gaps");
        }
        for (const char *notMarker : {"#Heading", "-item", "1.step", " - item", " # heading", "1 . step", ".5 x", "a. b"}) {
            const std::vector<Line> one = parse(notMarker);
            CHECK(one.size() == 1 && one[0].kind == LineKind::Paragraph && runsOf(one[0]) == "text:" + std::string(notMarker),
                  "a marker needs its space and the line's start: a paragraph, as it is");
        }
        const std::vector<Line> empty = parse("- ");
        CHECK(empty.size() == 1 && empty[0].kind == LineKind::Bullet && empty[0].runs.empty(), "an empty item");
        CHECK(parse("").empty(), "no text, no lines");
        CHECK(parse("\n\n").empty(), "only line breaks, no lines");
    }

    g_context = "gaps";
    {
        const std::vector<Line> lines = parse("\n\nfirst\n\nsecond\nthird\n\n\n\n# fourth\n");
        CHECK_EQ(lines.size(), 4u, "four lines");
        if (lines.size() == 4) {
            CHECK(!lines[0].gapBefore, "never before the first line, whatever comes before it");
            CHECK(lines[1].gapBefore, "an empty line: a gap before the next");
            CHECK(!lines[2].gapBefore, "a single break: none");
            CHECK(lines[3].gapBefore && lines[3].kind == LineKind::Heading, "several empty lines: one gap");
        }
        CHECK_STR(plainText("first\n\nsecond\nthird\n\n\n\n# fourth\n"), "first\nsecond\nthird\nfourth",
                  "no empty line shown, no break after the last");
    }

    g_context = "code";
    CHECK_STR(runsOf("Fields: `%artist%`, `%album artist%`."), "text:Fields: |code:%artist%|text:, |code:%album artist%|text:.",
              "code runs between text runs");
    CHECK_STR(runsOf("`[Disc %discnumber%]` shows"), "code:[Disc %discnumber%]|text: shows",
              "a bracket inside code is code, not a link");
    CHECK_STR(runsOf("`a\\`b`"), "code:a\\|text:b`", "a backslash inside code is code: it ends at the next backtick");
    CHECK_STR(runsOf("`[x](https://e.org)`"), "code:[x](https://e.org)", "a link inside code is code");
    CHECK_STR(runsOf("a ` lone"), "text:a ` lone", "a lone backtick shown as it is");
    CHECK_STR(runsOf("a `` b"), "text:a `` b", "empty backticks shown as they are");
    CHECK_STR(runsOf("x `a` y `b"), "text:x |code:a|text: y `b", "a pair, then a lone one");

    g_context = "links";
    CHECK_STR(runsOf("[Title Formatting Reference (foobar2000 wiki)](https://wiki.hydrogenaudio.org/index.php?title="
                     "Foobar2000:Title_Formatting_Reference)"),
              "link:Title Formatting Reference (foobar2000 wiki)->https://wiki.hydrogenaudio.org/index.php?title="
              "Foobar2000:Title_Formatting_Reference",
              "the wiki link: its label with parentheses, its address");
    CHECK_STR(runsOf("see [a](http://e.org/x) and [b](https://e.org/y)."),
              "text:see |link:a->http://e.org/x|text: and |link:b->https://e.org/y|text:.", "two links, http too");
    CHECK_STR(runsOf("[a](ftp://e.org)"), "text:[a](ftp://e.org)", "not http(s): as it is");
    CHECK_STR(runsOf("[a](javascript:alert)"), "text:[a](javascript:alert)", "a script address: as it is");
    CHECK_STR(runsOf("[a](https://)"), "text:[a](https://)", "a scheme alone: as it is");
    CHECK_STR(runsOf("[a](https://e.org/a b)"), "text:[a](https://e.org/a b)", "a space in the address: as it is");
    CHECK_STR(runsOf("[](https://e.org)"), "text:[](https://e.org)", "no label: as it is");
    CHECK_STR(runsOf("[a [b]](https://e.org)"), "text:[a [b]](https://e.org)", "a bracket in a label: as it is");
    CHECK_STR(runsOf("[a](https://e.org"), "text:[a](https://e.org", "no closing parenthesis: as it is");
    CHECK_STR(runsOf("['['%date%']' ][%album%]"), "text:['['%date%']' ][%album%]", "a pattern's brackets: as they are");
    CHECK_STR(runsOf("[%album artist% - ][%album%]"), "text:[%album artist% - ][%album%]", "and another's");

    g_context = "escapes";
    CHECK_STR(runsOf("\\`a\\` \\[b](https://e.org) \\\\ \\# \\-"), "text:`a` [b](https://e.org) \\ # -",
              "a backslash before ASCII punctuation shows it as it is");
    CHECK_STR(runsOf("a\\b \\1 \\\xE2\x80\xA6 end\\"), "text:a\\b \\1 \\\xE2\x80\xA6 end\\",
              "before a letter, a digit, a non-ASCII character or nothing, the backslash stays");

    g_context = "UTF-8";
    CHECK_STR(runsOf("`[ \xE2\x80\xA6 ]` and \xE2\x9A\xA0\xEF\xB8\x8F \"Various Artists\""),
              "code:[ \xE2\x80\xA6 ]|text: and \xE2\x9A\xA0\xEF\xB8\x8F \"Various Artists\"",
              "multi-byte characters pass through whole, in code and in text");

    g_context = "plain text";
    CHECK_STR(plainText("# Fields\nUse `%artist%`.\n\n- one\n- two\n\n1. first\n2. second\n\n[Wiki](https://e.org)"),
              "Fields\nUse %artist%.\n\xE2\x80\xA2\tone\n\xE2\x80\xA2\ttwo\n1.\tfirst\n2.\tsecond\nWiki",
              "markers gone, a marker and a tab before each item, the link's label");
    CHECK_STR(plainText("Plain words.\n\nA second paragraph."), "Plain words.\nA second paragraph.",
              "a text with no markup: its paragraphs, one break between");
    CHECK_STR(plainText("# \nx"), "\nx", "an empty heading keeps its line");

    g_context = "escape";
    {
        const char *const cases[] = {
            "/Users/a`b`c/Library/foobar2000-v2/simplaylist_shell/state.txt",
            "/Volumes/[Music](https://e.org)/profile",
            "C:\\a\\`b\\` \\\\ [x] ] [",
            "# not a heading",
            "- not a bullet",
            "12. not a step",
            "1. one\n- two\n# three\nfour",
            "x\n#y\n-z\n3.w",
            "ends with a backslash \\",
            "`",
            "``",
            "\xE2\x80\xA6 \xE2\x80\xBA \xE2\x9A\xA0\xEF\xB8\x8F",
            "",
        };
        for (const char *text : cases) {
            CHECK_STR(plainText(escape(text)), text, "shows as it is");
            const std::vector<Line> lines = parse(escape(text));
            bool plain = true;
            for (const Line &line : lines) {
                plain = plain && line.kind == LineKind::Paragraph && line.marker.empty() && !line.gapBefore;
                for (const Run &run : line.runs) plain = plain && run.kind == RunKind::Text;
            }
            CHECK(plain, "plain paragraphs, no code, no link, no marker");
        }
        CHECK_STR(escape("a`b[c]d\\e"), "a\\`b\\[c\\]d\\\\e", "a backslash before each backtick, bracket and backslash");
        CHECK_STR(escape("# a\n- b\n10. c"), "\\# a\n\\- b\n10\\. c", "and before a line start's marker");
        CHECK_STR(escape("plain text, nothing to mark"), "plain text, nothing to mark", "plain text unchanged");

        // A seeded run of random texts over the characters that matter, with no empty line and no break at either end.
        const char alphabet[] = {'a', ' ', '`', '[', ']', '(', ')', '\\', '#', '-', '.', '1', '2', '\n', ':', '/', 'h'};
        Random random{0x5eed1234u};
        int shown = 0, tried = 0;
        for (int n = 0; n < 4000; n++) {
            std::string text;
            const uint32_t length = random.next() % 24;
            for (uint32_t k = 0; k < length; k++) text += alphabet[random.next() % sizeof(alphabet)];
            if (text.empty() || text.front() == '\n' || text.back() == '\n' || text.find("\n\n") != std::string::npos) {
                continue;
            }
            tried++;
            if (plainText(escape(text)) == text) shown++;
        }
        CHECK(tried > 1000, "enough random texts");
        CHECK_EQ(shown, tried, "every random text shows as it is");
        // Links in random texts too: a label and an address around the escaped text.
        Random links{0xfeedu};
        bool linksShown = true;
        for (int n = 0; n < 500; n++) {
            std::string text;
            const uint32_t length = 1 + links.next() % 12;
            for (uint32_t k = 0; k < length; k++) text += alphabet[links.next() % (sizeof(alphabet) - 4)];
            const std::string wrapped = "[" + text + "](https://e.org/" + std::to_string(n) + ")";
            linksShown = linksShown && plainText(escape(wrapped)) == wrapped;
        }
        CHECK(linksShown, "a link's markup escaped shows as written");
    }

    TEST_MAIN_END();
}
