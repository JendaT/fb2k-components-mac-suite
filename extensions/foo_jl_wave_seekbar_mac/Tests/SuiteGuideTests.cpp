//
//  SuiteGuideTests.cpp
//  foo_wave_seekbar_mac
//
//  The suite popover's guides and release notes (shared/jl_dependency/
//  jl_markdown_core.h): crafted Markdown, then every guide in docs/ as it is.
//

#include <algorithm>
#include <fstream>
#include <sstream>

#include "TestSupport.h"
#include "../../../shared/jl_dependency/jl_markdown_core.h"
#include "../../../shared/jl_dependency/jl_suite_core.h"

using namespace jl_dep;

namespace {

const std::string kRepo = "JendaT/fb2k-components-mac-suite";
const std::string kBlob = "https://github.com/" + kRepo + "/blob/main/";

std::vector<MdBlock> parse(const std::string &s) { return parseMarkdown(s, kRepo); }
MdText text(const std::string &s) { return md::inlineText(s, kRepo); }

// "plain *italic* <b>" as "plain [i]italic[/] ..." to compare in one go
std::string shape(const MdText &runs) {
    std::string out;
    for (const MdRun &r : runs) {
        std::string marks;
        if (r.bold) marks += 'b';
        if (r.italic) marks += 'i';
        if (r.code) marks += 'c';
        if (!r.link.empty()) marks += 'l';
        out += marks.empty() ? r.text : "{" + marks + ":" + r.text + "}";
    }
    return out;
}

void testInline() {
    TEST_CASE("inline text");
    auto is = [](const std::string &in, const std::string &out) {
        const std::string got = shape(text(in));
        if (got != out) printf("  %s -> %s, not %s\n", in.c_str(), got.c_str(), out.c_str());
        return got == out;
    };
    CHECK(is("a **b** c", "a {b:b} c"), "bold");
    CHECK(is("a *b* _c_ d", "a {i:b} {i:c} d"), "italic");
    CHECK(is("***both*** x", "{bi:both} x"), "both");
    CHECK(is("**a *b* c**", "{b:a }{bi:b}{b: c}"), "italic in bold");
    CHECK(is("`a **b**` c", "{c:a **b**} c"), "code is taken as written");
    CHECK(is("foo_jl_bpm and foo_jl_wave", "foo_jl_bpm and foo_jl_wave"), "underscores in names");
    CHECK(is("2 * 3 * 4", "2 * 3 * 4"), "stars between spaces");
    CHECK(is("**open", "**open") && is("`open", "`open") && is("[open", "[open") && is("[a](b", "[a](b"), "nothing closed");
    CHECK(is("a \\*b\\* \\| c", "a *b* | c"), "escapes");
    CHECK(is("[**a** b](https://x.y/z)", "{bl:a}{l: b}"), "bold in a link");
    CHECK(is("see https://x.y/z.", "see {l:https://x.y/z}."), "a bare address without the full stop");
    CHECK(is("the h in this", "the h in this"), "every h");
    CHECK(is("a ![pic](images/x.png) b", "a pic b"), "a picture in a sentence is its description");
    CHECK(is("<script>x</script>", "<script>x</script>"), "HTML stays text");
}

void testLinks() {
    TEST_CASE("links and pictures");
    CHECK(md::linkURL("https://a.b/c", kRepo) == "https://a.b/c", "https");
    CHECK(md::linkURL("bpm.md", kRepo) == kBlob + "docs/bpm.md", "beside the guide");
    CHECK(md::linkURL("../README.md", kRepo) == kBlob + "README.md", "above it");
    CHECK(md::linkURL("../../../x", kRepo).empty(), "out of the repository");
    CHECK(md::linkURL("#a", kRepo).empty() && md::linkURL("http://a.b", kRepo).empty() &&
          md::linkURL("file:///etc/passwd", kRepo).empty() && md::linkURL("javascript:x", kRepo).empty() &&
          md::linkURL("/etc/passwd", kRepo).empty() && md::linkURL("", kRepo).empty(), "nothing but https");
    CHECK(md::imageFile("images/a-b_1.png") == "a-b_1.png", "a picture");
    CHECK(md::imageFile("images/a/b.webp") == "a/b.webp", "a picture in a folder");
    CHECK(md::imageFile("images/../../x.png").empty() && md::imageFile("https://a.b/x.png").empty() &&
          md::imageFile("images/a/b/c.png").empty() && md::imageFile("images/a/../x.png").empty() &&
          md::imageFile("images//x.png").empty() && md::imageFile("images/a/").empty() && md::imageFile("images/a/.png").empty() && md::imageFile("images/.png").empty() &&
          md::imageFile("images/a.svg").empty() && md::imageFile("images/a.png?x=.png").empty(), "only from docs/images");
}

void testBlocks() {
    TEST_CASE("blocks");
    auto b = parse("# T\n\none\ntwo\n\n- a\n  more\n- b\n  - c\n\n1. x\n2. y\n");
    CHECK(b.size() == 7, "count");
    CHECK(b[0].kind == MdKind::Heading && b[0].level == 1, "heading");
    CHECK(b[1].kind == MdKind::Paragraph && plainText(b[1].text) == "one two", "lines joined");
    CHECK(plainText(b[2].text) == "a more" && b[2].level == 0, "an item's second line");
    CHECK(b[4].level == 1 && plainText(b[4].text) == "c", "a nested item");
    CHECK(b[5].marker == "1." && b[6].marker == "2.", "numbers");
    b = parse("| A | B |\n|---|:-:|\n| `a|b` | ![P](images/p.png) |\n| x \\| y |\n\nafter");
    CHECK(b.size() == 2 && b[0].kind == MdKind::Table && b[0].rows.size() == 3, "table");
    CHECK(plainText(b[0].rows[1][0].text) == "a|b" && b[0].rows[1][1].image == "p.png", "its cells");
    CHECK(b[0].rows[2].size() == 2 && plainText(b[0].rows[2][0].text) == "x | y", "a short row is filled up");
    b = parse("```\n# not a heading\n\n  kept\n```\nend");
    CHECK(b.size() == 2 && b[0].code == "# not a heading\n\n  kept", "code");
    CHECK(parse("```\nnever closed").size() == 1, "code to the end");
    b = parse("![D](images/d.png)");
    CHECK(b.size() == 1 && b[0].kind == MdKind::Image && b[0].image == "d.png" && plainText(b[0].text) == "D", "picture");
    b = parse("![D](https://else.where/d.png)");
    CHECK(b.size() == 1 && b[0].kind == MdKind::Paragraph && plainText(b[0].text) == "D", "a picture from elsewhere is its text");
    b = parse("a\n\n<!-- note\n\nmore -->\n![D](images/d.png)\n\nz <!-- never closed");
    CHECK(b.size() == 3 && b[1].kind == MdKind::Image && plainText(b[2].text) == "z", "comments are dropped");
    CHECK(parse("").empty() && parse("\n\n").empty() && parse("|\n|--|").size() <= 1, "nothing");
    CHECK(parse("a\r\n\r\nb\r\n").size() == 2, "Windows line ends");
}

void testNotes() {
    TEST_CASE("release notes");
    const std::string body = "## BPM Analyzer v1.0.0\n\n### What's New\n\n\nIntro.\n\n### Added\n- **X**: y.\n\n---\n\n"
                             "### Installation\n1. Download\n";
    const auto b = notesBlocks(body, kRepo);
    CHECK(b.size() == 3 && plainText(b[0].text) == "Intro." && plainText(b[1].text) == "Added", "without the release script's frame");
    auto release = [](const char *tag, const char *asset) {
        Release r;
        r.tag = tag;
        r.notes = tag;
        r.assets.push_back({ asset, 1, "", "" });
        return r;
    };
    const std::vector<Release> all = { release("a-v1.0.0", "foo_jl_a.fb2k-component"), release("a-v1.2.0", "foo_jl_a.fb2k-component"),
                                       release("b-v3.0.0", "foo_jl_b.fb2k-component"), release("a-v1.1.0", "foo_jl_a.fb2k-component") };
    auto n = suiteNotes(all, "foo_jl_a", parseVersion("1.0.0"));
    CHECK(n.size() == 2 && n[0].markdown == "a-v1.2.0" && n[1].markdown == "a-v1.1.0", "every version since the installed one");
    CHECK(suiteNotes(all, "foo_jl_a", parseVersion("1.2.0")).size() == 1, "current: the newest");
    CHECK(suiteNotes(all, "foo_jl_a", Version{}).size() == 1, "not installed: the newest");
    CHECK(suiteNotes(all, "foo_jl_c", Version{}).empty(), "no release");
    CHECK(guideFile("foo_jl_wave_seekbar") == "waveform.md" && guideFile("foo_jl_new_one") == "new_one.md" &&
          guideFile("../x").empty(), "the guide's file");
}

bool exists(const std::string &path) { return std::ifstream(path).good(); }

void testGuides() {
    TEST_CASE("the guides in docs/");
    std::string here = __FILE__;
    const std::string docs = here.substr(0, here.rfind('/')) + "/../../../docs/";
    int read = 0;
    for (const KnownComponent &k : knownComponents()) {
        std::ifstream file(docs + k.guide);
        if (!file) continue;
        read++;
        std::stringstream s;
        s << file.rdbuf();
        const auto blocks = guideBlocks(s.str(), kRepo);
        std::string shown;
        int pictures = 0;
        bool there = true;
        auto add = [&](const MdText &t, const std::string &image) {
            for (const MdRun &r : t) {
                if (!r.code) shown += r.text + " ";
            }
            if (image.empty()) return;
            pictures++;
            there &= exists(docs + "images/" + image);
        };
        for (const MdBlock &b : blocks) {
            add(b.text, b.image);
            for (const auto &row : b.rows) {
                for (const MdCell &c : row) add(c.text, c.image);
            }
        }
        const std::string source = s.str();
        int written = 0;
        for (size_t at = source.find("]("); at != std::string::npos; at = source.find("](", at + 1)) written += source.compare(at + 2, 7, "images/") == 0;
        const bool clean = shown.find("**") == std::string::npos && shown.find("](") == std::string::npos && shown.find('`') == std::string::npos;
        if (blocks.size() < 5 || pictures != written || !there || !clean) printf("  %s: %zu blocks, %d of %d pictures\n", k.guide, blocks.size(), pictures, written);
        CHECK(blocks.size() >= 5, "it has content");
        CHECK(pictures == written && there, "every picture is found, and is in docs/images");
        CHECK(clean, "no Markdown left in the text");
        CHECK(blocks[0].kind != MdKind::Heading || blocks[0].level > 1, "without its title");
    }
    CHECK(read >= 10, "the guides were found");
}

} // namespace

int main() {
    testInline();
    testLinks();
    testBlocks();
    testNotes();
    testGuides();
    return testsupport::summarize("SuiteGuideTests");
}
