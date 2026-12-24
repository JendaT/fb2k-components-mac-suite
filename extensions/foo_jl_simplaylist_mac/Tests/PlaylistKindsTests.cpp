//
//  PlaylistKindsTests.cpp
//  foo_simplaylist_mac
//
//  shared/jl_playlist_kinds.h (display-profiles design A.6, A.9): the key, the version and versionName(); parse's
//  valid lines, a GUID in either case given out upper case, braces and every other malformed line dropped (kinds with
//  no colon, upper case or other characters among them), comments, CRLF and duplicates, one GUID with several kinds,
//  the order, and the 10,000-line cap; format's order, upper case, trailing "\n", "" for no marks and the marks it
//  leaves out; round trips; family(); replaceFamily with other families present, its no-op for the same set, and what
//  it leaves out of mine. Unknown families are kept by parse (the reader ignores them, A2a) and an unknown detail
//  counts as its family.
//  Pure C++, compiled standalone; run by Scripts/build.sh.
//

#include "../../../shared/jl_playlist_kinds.h"
#include "TestHarness.h"

#include <cstddef>
#include <cstdio>
#include <string>
#include <vector>

using namespace jl_kinds;

namespace {

#define CHECK_STR(actual, expected, what)                                                                         \
    do {                                                                                                          \
        g_checks++;                                                                                               \
        const std::string chk_a = (actual);                                                                       \
        const std::string chk_e = (expected);                                                                     \
        if (chk_a != chk_e) {                                                                                     \
            FAIL_AT(__FILE__, __LINE__, "%s: got \"%s\", expected \"%s\"", what, chk_a.c_str(), chk_e.c_str());   \
        }                                                                                                         \
    } while (0)

// Marks as "GUID kind" lines, for a failure's message.
std::string describe(const std::vector<Mark> &marks) {
    std::string text;
    for (const Mark &mark : marks) text += "[" + mark.guid + " " + mark.kind + "]";
    return text.empty() ? "(none)" : text;
}

#define CHECK_MARKS(actual, expected, what)                                                                       \
    do {                                                                                                          \
        g_checks++;                                                                                               \
        const std::vector<Mark> chk_a = (actual);                                                                 \
        const std::vector<Mark> chk_e = (expected);                                                               \
        if (chk_a != chk_e) {                                                                                     \
            FAIL_AT(__FILE__, __LINE__, "%s: got %s, expected %s", what, describe(chk_a).c_str(),                  \
                    describe(chk_e).c_str());                                                                     \
        }                                                                                                         \
    } while (0)

const std::string kA = "0A1B2C3D-4E5F-6A7B-8C9D-0E1F2A3B4C5D";
const std::string kALower = "0a1b2c3d-4e5f-6a7b-8c9d-0e1f2a3b4c5d";
const std::string kAMixed = "0a1B2c3D-4e5F-6a7B-8c9D-0e1F2a3B4c5D";
const std::string kB = "B296CF59-4D51-466F-8E0B-E57D3F91D908";  // pfc/guid.cpp's own vector, in print_guid's form
const std::string kC = "F0000000-0000-0000-0000-000000000001";
const std::string kZero = "00000000-0000-0000-0000-000000000000";

std::string line(const std::string &guid, const std::string &kind) {
    return guid + " " + kind + "\n";
}

// The n-th of many distinct upper case GUIDs, in sorting order.
std::string guidNumber(size_t n) {
    char text[40];
    snprintf(text, sizeof(text), "%08zX-0000-4000-8000-000000000000", n);
    return text;
}

void testKeyAndVersion() {
    g_context = "key and version";
    CHECK_STR(kKindsKey, "jl.playlist.kinds", "the key (A.6)");
    CHECK_EQ(kPlaylistKindsVersion, 1, "kinds 1");
    CHECK_STR(versionName(), "jl.playlist.kinds (kinds 1)", "versionName, ending in (kinds N) for shared_versions");
    CHECK_EQ(kMaxLines, 10000, "the line cap");
}

void testParseValid() {
    g_context = "parse: valid lines";
    CHECK(parse("").empty(), "empty text, no marks");
    CHECK_MARKS(parse(line(kA, "linked:traktor")), (std::vector<Mark>{{kA, "linked:traktor"}}), "one line");
    CHECK_MARKS(parse(kA + " linked:traktor"), (std::vector<Mark>{{kA, "linked:traktor"}}),
                "the last line needs no \\n");
    CHECK_MARKS(parse(line(kA, "linked:traktor") + line(kB, "linked:tidal")),
                (std::vector<Mark>{{kA, "linked:traktor"}, {kB, "linked:tidal"}}), "two lines");
    CHECK_MARKS(parse(line(kA, "a-b_9:x-1_z")), (std::vector<Mark>{{kA, "a-b_9:x-1_z"}}),
                "a-z, 0-9, - and _ on both sides");
    CHECK_MARKS(parse(line(kA, "a:b")), (std::vector<Mark>{{kA, "a:b"}}), "one character each side");
    CHECK_MARKS(parse("\n\n" + line(kA, "linked:traktor") + "\n"), (std::vector<Mark>{{kA, "linked:traktor"}}),
                "blank lines dropped");
}

void testParseCase() {
    g_context = "parse: case";
    CHECK_MARKS(parse(line(kALower, "linked:traktor")), (std::vector<Mark>{{kA, "linked:traktor"}}),
                "a lower case GUID is read and given out upper case");
    CHECK_MARKS(parse(line(kAMixed, "linked:traktor")), (std::vector<Mark>{{kA, "linked:traktor"}}),
                "a mixed case GUID too");
    CHECK(parse(line(kA, "Linked:traktor")).empty(), "an upper case letter in the family: dropped");
    CHECK(parse(line(kA, "linked:Traktor")).empty(), "an upper case letter in the detail: dropped");
    CHECK(parse(line(kA, "LINKED:TRAKTOR")).empty(), "an upper case kind: dropped");
}

void testParseMalformed() {
    g_context = "parse: malformed lines";
    const std::string good = line(kC, "linked:traktor");
    const std::vector<Mark> goodOnly = {{kC, "linked:traktor"}};
    const char *kinds[] = {
        "linked",            // no colon
        ":traktor",          // no family
        "linked:",           // no detail
        ":",                 // neither
        "linked:a:b",        // a second colon
        "linked:tra ktor",   // a space
        "linked:tra\tktor",  // a tab
        "linked:tra.ktor",   // a dot
        "linked:tr\xC3\xA4ktor",  // not ASCII (UTF-8 a-umlaut)
        "linked:traktor ",   // a space after
        "linked:traktor\t",  // a tab after
        "linked:tr\raktor",  // a CR inside
    };
    for (const char *kind : kinds) {
        g_context = std::string("parse: malformed kind \"") + kind + "\"";
        CHECK_MARKS(parse(line(kA, kind) + good), goodOnly, "the line dropped, the good one kept");
    }
    const std::string withNul = kA + " linked:tr" + std::string(1, '\0') + "aktor\n";
    g_context = "parse: malformed lines";
    CHECK_MARKS(parse(withNul + good), goodOnly, "a NUL in the kind");

    const std::string lines[] = {
        "{" + kA + "} linked:traktor",                   // braces
        "{" + kA + "}",                                  // braces, no kind
        kA,                                              // no kind
        kA + " ",                                        // an empty kind
        kA + "linked:traktor",                           // no space
        kA + "  linked:traktor",                         // two spaces
        kA + "\tlinked:traktor",                         // a tab
        " " + kA + " linked:traktor",                    // a space before
        kA.substr(1) + " linked:traktor",                // a digit short
        kA + "0 linked:traktor",                         // a digit long
        "0A1B2C3D4E5F-6A7B-8C9D-0E1F2A3B4C5D- linked:traktor",  // a dash moved
        "0A1B2C3D-4E5F-6A7B-8C9D-0E1F2A3B4C5G linked:traktor",  // not hex
        "0A1B2C3D-4E5F-6A7B-8C9D+0E1F2A3B4C5D linked:traktor",  // not a dash
        "0A1B2C3D4E5F6A7B8C9D0E1F2A3B4C5D linked:traktor",      // no dashes
        "linked:traktor " + kA,                          // the wrong way round
        "garbage",
    };
    for (const std::string &bad : lines) {
        g_context = "parse: malformed line \"" + bad + "\"";
        CHECK_MARKS(parse(bad + "\n" + good), goodOnly, "dropped before a good line");
        CHECK_MARKS(parse(good + bad), goodOnly, "dropped as the last line");
    }
}

void testParseCommentsCrlfDuplicates() {
    g_context = "parse: comments, CRLF, duplicates";
    CHECK(parse("# a comment\n").empty(), "a comment");
    CHECK(parse("#" + line(kA, "linked:traktor")).empty(), "a commented-out mark");
    CHECK(parse("# " + line(kA, "linked:traktor")).empty(), "a commented-out mark with a space");
    CHECK_MARKS(parse("# marks\n" + line(kA, "linked:traktor") + "# end\n"),
                (std::vector<Mark>{{kA, "linked:traktor"}}), "comments around a mark");

    CHECK_MARKS(parse(kA + " linked:traktor\r\n" + kB + " linked:tidal\r\n"),
                (std::vector<Mark>{{kA, "linked:traktor"}, {kB, "linked:tidal"}}), "CRLF");
    CHECK_MARKS(parse(kA + " linked:traktor\r\n" + kB + " linked:tidal\n" + kC + " linked:x\r"),
                (std::vector<Mark>{{kA, "linked:traktor"}, {kB, "linked:tidal"}, {kC, "linked:x"}}),
                "CRLF and LF mixed, and a last line ending in CR");
    CHECK(parse(kA + " linked:traktor\r\r\n").empty(), "only one CR is taken off");
    CHECK(parse(kA + " linked:traktor\r" + kB + " linked:tidal\n").empty(), "a lone CR doesn't end a line");
    CHECK(parse("\r\n\r\n").empty(), "blank CRLF lines");

    CHECK_MARKS(parse(line(kA, "linked:traktor") + line(kA, "linked:traktor")),
                (std::vector<Mark>{{kA, "linked:traktor"}}), "a duplicate line collapses");
    CHECK_MARKS(parse(line(kA, "linked:traktor") + line(kALower, "linked:traktor") + line(kAMixed, "linked:traktor")),
                (std::vector<Mark>{{kA, "linked:traktor"}}), "duplicates in any case collapse");
    CHECK_MARKS(parse(kA + " linked:traktor\r\n" + line(kA, "linked:traktor")),
                (std::vector<Mark>{{kA, "linked:traktor"}}), "a CRLF and an LF duplicate collapse");
}

void testParseSeveralKinds() {
    g_context = "parse: several kinds";
    CHECK_MARKS(parse(line(kA, "linked:traktor") + line(kA, "smart:rule")),
                (std::vector<Mark>{{kA, "linked:traktor"}, {kA, "smart:rule"}}), "one GUID, two families");
    CHECK_MARKS(parse(line(kA, "linked:traktor") + line(kA, "linked:tidal")),
                (std::vector<Mark>{{kA, "linked:tidal"}, {kA, "linked:traktor"}}), "one GUID, two of one family");
    CHECK_MARKS(parse(line(kA, "future:thing")), (std::vector<Mark>{{kA, "future:thing"}}),
                "an unknown family is kept (the reader ignores it; a writer keeps it)");
    const std::vector<Mark> unknownDetail = parse(line(kA, "linked:spotify"));
    CHECK_MARKS(unknownDetail, (std::vector<Mark>{{kA, "linked:spotify"}}), "an unknown detail is kept");
    CHECK(unknownDetail.size() == 1 && family(unknownDetail[0].kind) == "linked", "and counts as its family");
}

void testParseOrder() {
    g_context = "parse: order";
    CHECK_MARKS(parse(line(kC, "linked:a") + line(kB, "zed:z") + line(kA, "smart:s") + line(kB, "linked:b") +
                      line(kALower, "linked:a")),
                (std::vector<Mark>{{kA, "linked:a"}, {kA, "smart:s"}, {kB, "linked:b"}, {kB, "zed:z"},
                                   {kC, "linked:a"}}),
                "sorted by GUID (upper case), then kind");
}

void testParseCap() {
    g_context = "parse: the line cap";
    std::string text;
    std::vector<Mark> first;
    for (size_t i = 0; i < kMaxLines; i++) {
        text += line(guidNumber(i), "linked:traktor");
        first.push_back({guidNumber(i), "linked:traktor"});
    }
    CHECK_MARKS(parse(text), first, "exactly kMaxLines lines: every one read");
    std::string unterminated = text;
    unterminated.pop_back();
    CHECK_MARKS(parse(unterminated), first, "the 10,000th line with no \\n: read");
    CHECK_MARKS(parse(text + line(guidNumber(kMaxLines), "linked:traktor")), first, "line 10,001 ignored");
    CHECK_MARKS(parse(text + line(kZero, "linked:traktor") + line(kZero, "a:b")), first,
                "lines past the cap ignored, though they would sort first");

    std::string padded;
    for (size_t i = 0; i + 1 < kMaxLines; i++) padded += (i % 3 == 0) ? "# comment\n" : (i % 3 == 1 ? "\n" : "bad\n");
    CHECK_MARKS(parse(padded + line(kA, "linked:traktor") + line(kB, "linked:tidal")),
                (std::vector<Mark>{{kA, "linked:traktor"}}), "comments, blank and malformed lines count as lines");
    CHECK_MARKS(parse(padded + kA + " linked:traktor\r\n" + line(kB, "linked:tidal")),
                (std::vector<Mark>{{kA, "linked:traktor"}}), "a CRLF line counts as one");
}

void testFormat() {
    g_context = "format";
    CHECK_STR(format({}), "", "no marks give \"\"");
    CHECK_STR(format({{kA, "linked:traktor"}}), line(kA, "linked:traktor"), "one mark, ending in \\n");
    CHECK_STR(format({{kC, "linked:a"}, {kB, "zed:z"}, {kA, "smart:s"}, {kB, "linked:b"}, {kA, "linked:a"}}),
              line(kA, "linked:a") + line(kA, "smart:s") + line(kB, "linked:b") + line(kB, "zed:z") +
                  line(kC, "linked:a"),
              "sorted by GUID, then kind");
    CHECK_STR(format({{kALower, "linked:traktor"}}), line(kA, "linked:traktor"), "a lower case GUID written upper case");
    CHECK_STR(format({{kAMixed, "linked:traktor"}, {kA, "linked:traktor"}, {kALower, "linked:traktor"}}),
              line(kA, "linked:traktor"), "duplicates, in any case, written once");

    const std::string text = format({{kA, "linked:traktor"}, {kB, "linked:tidal"}});
    CHECK(!text.empty() && text.back() == '\n', "the last line ends in \\n");
    CHECK(text.find('\r') == std::string::npos, "no CR");

    const std::vector<Mark> bad = {
        {"{" + kA + "}", "linked:traktor"},              // braces
        {kA.substr(1), "linked:traktor"},                // short
        {"", "linked:traktor"},                          // no GUID
        {kA, "linked"},                                  // no colon
        {kA, "Linked:traktor"},                          // upper case
        {kA, ""},                                        // no kind
        {kA, "linked:traktor\n" + kB + " linked:x"},     // a line break: no second line can be slipped in
        {kA, "linked:traktor\r"},                        // a CR
        {kA, "linked:tra ktor"},                         // a space
    };
    for (const Mark &mark : bad) {
        g_context = "format: left out \"" + mark.guid + "\" \"" + mark.kind + "\"";
        CHECK_STR(format({mark}), "", "alone: \"\"");
        CHECK_STR(format({mark, {kC, "linked:traktor"}}), line(kC, "linked:traktor"), "beside a good mark");
    }
}

void testRoundTrips() {
    g_context = "round trips";
    const std::vector<Mark> marks = {{kB, "linked:tidal"}, {kA, "smart:s"}, {kA, "linked:traktor"}, {kC, "x:y"}};
    const std::vector<Mark> sorted = {{kA, "linked:traktor"}, {kA, "smart:s"}, {kB, "linked:tidal"}, {kC, "x:y"}};
    CHECK_MARKS(parse(format(marks)), sorted, "parse(format(marks)) gives the marks, sorted");
    const std::string canonical = format(marks);
    CHECK_STR(format(parse(canonical)), canonical, "format(parse(text)) gives format's text back");

    const std::string messy = "# by hand\r\n" + kALower + " smart:s\r\n" + line(kC, "x:y") + "bad line\n" +
                              line(kB, "linked:tidal") + line(kA, "linked:traktor") + line(kA, "smart:s") + "\n";
    CHECK_STR(format(parse(messy)), canonical, "messy text comes out as format's");
    CHECK_STR(format(parse(format(parse(messy)))), format(parse(messy)), "and stays so");
    CHECK(parse("").empty() && format(parse("")).empty(), "nothing round-trips to nothing");
}

void testFamily() {
    g_context = "family";
    CHECK_STR(family("linked:traktor"), "linked", "the part before the colon");
    CHECK_STR(family("linked:tidal"), "linked", "the same family");
    CHECK_STR(family("linked:spotify"), "linked", "an unknown detail: its family");
    CHECK_STR(family("smart:rule"), "smart", "another family");
    CHECK_STR(family("a:b:c"), "a", "the first colon");
    CHECK_STR(family("linked:"), "linked", "no detail: the part before the colon still");
    CHECK_STR(family(":traktor"), "", "nothing before the colon");
    CHECK_STR(family("linked"), "", "no colon: no family");
    CHECK_STR(family(""), "", "empty");
    std::string kind = "linked:traktor";
    const std::string of = family(kind);
    kind = "smart:rule";
    CHECK_STR(of, "linked", "a copy, not a view into the kind");

    g_context = "family: the defined kinds";
    CHECK_STR(kLinkedFamily, "linked", "the linked family");
    CHECK_STR(kKindLinkedTraktor, "linked:traktor", "Traktor's kind");
    CHECK_STR(kKindLinkedTidal, "linked:tidal", "TIDAL's kind");
    CHECK_STR(family(kKindLinkedTraktor), kLinkedFamily, "Traktor's kind is of the linked family");
    CHECK_STR(family(kKindLinkedTidal), kLinkedFamily, "TIDAL's kind is of the linked family");
    CHECK_STR(format({{"0123abcd-0000-4000-8000-00000000000a", kKindLinkedTraktor}}),
              "0123ABCD-0000-4000-8000-00000000000A linked:traktor\n", "a defined kind is well-formed");
}

void testReplaceFamily() {
    g_context = "replaceFamily";
    CHECK_STR(replaceFamily("", "linked", {}), "", "nothing to nothing");
    CHECK_STR(replaceFamily("", "linked", {{kB, "linked:tidal"}, {kA, "linked:traktor"}}),
              line(kA, "linked:traktor") + line(kB, "linked:tidal"), "into an empty key: format's text");

    const std::string current = format({{kA, "smart:s"}, {kB, "linked:traktor"}, {kC, "future:thing"}});
    CHECK_STR(replaceFamily(current, "linked", {{kC, "linked:tidal"}}),
              format({{kA, "smart:s"}, {kC, "future:thing"}, {kC, "linked:tidal"}}),
              "the family's lines replaced, the other families' kept");
    CHECK_STR(replaceFamily(current, "linked", {{kB, "linked:traktor"}}), current, "the same set: the same text");
    CHECK_STR(replaceFamily(current, "linked", {}), format({{kA, "smart:s"}, {kC, "future:thing"}}),
              "an empty set takes out only the family");
    CHECK_STR(replaceFamily(format({{kA, "linked:traktor"}}), "linked", {}), "",
              "an empty set and no other family: \"\", the delete idiom");
    CHECK_STR(replaceFamily(current, "smart", {{kA, "smart:s"}, {kA, "smart:t"}}),
              format({{kA, "smart:s"}, {kA, "smart:t"}, {kB, "linked:traktor"}, {kC, "future:thing"}}),
              "another writer's family, the linked line kept");
    CHECK_STR(replaceFamily(format({{kA, "smart:s"}}), "linked", {{kA, "linked:traktor"}}),
              format({{kA, "linked:traktor"}, {kA, "smart:s"}}), "the same GUID in two families");

    const std::string withUnknownDetail = format({{kA, "linked:spotify"}, {kB, "linked:traktor"}, {kC, "smart:s"}});
    CHECK_STR(replaceFamily(withUnknownDetail, "linked", {{kB, "linked:traktor"}}),
              format({{kB, "linked:traktor"}, {kC, "smart:s"}}), "an unknown detail is the family's: replaced too");

    g_context = "replaceFamily: mine";
    CHECK_STR(replaceFamily(current, "linked", {{kB, "linked:traktor"}, {kA, "smart:mine"}, {kC, "future:other"}}),
              current, "a mark of mine of another family is left out");
    CHECK_STR(replaceFamily(current, "linked", {{kB, "linked:traktor"}, {"{" + kA + "}", "linked:traktor"},
                                                {kA, "Linked:traktor"}, {kA, "linked"}}),
              current, "a mark of mine that isn't well-formed is left out");
    CHECK_STR(replaceFamily(current, "linked", {{kB, "linked:traktor"}, {kB, "linked:traktor"}}), current,
              "a duplicate in mine is written once");
    CHECK_STR(replaceFamily("", "linked", {{kALower, "linked:traktor"}}), line(kA, "linked:traktor"),
              "a lower case GUID of mine is written upper case");

    g_context = "replaceFamily: the family";
    for (const char *badFamily : {"", "Linked", "linked:", "linked:traktor", ":"}) {
        CHECK_STR(replaceFamily(current, badFamily, {{kA, "linked:traktor"}}), current,
                  "a family that isn't well-formed matches nothing: current kept, mine left out");
    }

    g_context = "replaceFamily: text not format's";
    const std::string handWritten = "# by hand\n" + line(kC, "future:thing") + line(kB, "linked:tidal") + "bad\n" +
                                    kALower + " smart:s\r\n" + line(kC, "future:thing");
    const std::string once = replaceFamily(handWritten, "linked", {{kB, "linked:traktor"}});
    CHECK_STR(once, current, "comes out as format's: comments, malformed lines and duplicates not carried over");
    CHECK(once != handWritten, "so the first write differs from the text");
    CHECK_STR(replaceFamily(once, "linked", {{kB, "linked:traktor"}}), once, "and the next with the same set doesn't");
}

}  // namespace

int main() {
    testKeyAndVersion();
    testParseValid();
    testParseCase();
    testParseMalformed();
    testParseCommentsCrlfDuplicates();
    testParseSeveralKinds();
    testParseOrder();
    testParseCap();
    testFormat();
    testRoundTrips();
    testFamily();
    testReplaceFamily();
    TEST_MAIN_END();
}
