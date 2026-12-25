//
//  PathCodecTests.cpp
//  foo_plorg
//
//  Unit tests for PathCodec (guillemet escaping, path-encoded names).
//

#include "plorg/PathCodec.h"

#include <cstdio>
#include <optional>
#include <string>
#include <vector>

using namespace jl::plorg;

static int g_failures = 0;
static int g_checks = 0;
static std::string g_context;

#define CHECK(cond, what)                                                        \
    do {                                                                         \
        g_checks++;                                                             \
        if (!(cond)) {                                                          \
            g_failures++;                                                       \
            printf("FAIL [%s] %s\n", g_context.c_str(), what);                  \
        }                                                                       \
    } while (0)

static void checkEqual(const std::string &got, const std::string &want, const char *what) {
    g_checks++;
    if (got == want) return;
    g_failures++;
    printf("FAIL [%s] %s: got %s, expected %s\n", g_context.c_str(), what, got.c_str(), want.c_str());
}

#define CHECK_EQ(got, want, what) checkEqual((got), (want), what)

using Names = std::vector<std::string>;

int main() {
    const std::string sep(kPathSeparator), g = "\u00BB";

    // --- Escaping ---
    {
        g_context = "escape";
        CHECK_EQ(escapeComponent("Ambient"), "Ambient", "plain name unchanged");
        CHECK_EQ(escapeComponent({}), "", "nothing becomes empty");
        const std::string withGuil = "A " + g + " B";
        const std::string escaped = escapeComponent(withGuil);
        CHECK_EQ(escaped, "A " + g + g + " B", "guillemet doubled");
        CHECK_EQ(unescapeComponent(escaped), withGuil, "unescape round-trips");
        CHECK_EQ(unescapeComponent({}), "", "nothing unescaped becomes empty");
    }

    // --- Encoding components ---
    {
        g_context = "encode";
        CHECK_EQ(encodedName(Names{"Ambient"}), "Ambient",
                 "single component has no separator");
        const std::string want = "music.hq" + sep + "Ambient";
        CHECK_EQ(encodedName(Names{"music.hq", "Ambient"}), want,
                 "two components joined by separator");
        CHECK_EQ(encodedName(Names{"", "Ambient"}), "Ambient",
                 "empty components skipped");
        CHECK_EQ(encodedName(Names{}), "", "no components -> empty string");
        CHECK_EQ(encodedName(Names{"", ""}), "", "all-empty -> empty string");

        // Component containing the guillemet is escaped before joining
        const std::string dirty = "A " + g + " B";
        const std::string encoded = encodedName(Names{"Top", dirty});
        const std::string wantDirty = "Top" + sep + "A " + g + g + " B";
        CHECK_EQ(encoded, wantDirty, "guillemet in component escaped");
    }

    // --- Splitting ---
    {
        g_context = "split";
        const std::string encoded = "music.hq" + sep + "Ambient";
        const Names parts = splitEncodedName(encoded);
        CHECK(parts == (Names{"music.hq", "Ambient"}), "split on separator");

        CHECK(splitEncodedName("Plain") == (Names{"Plain"}), "no separator -> one component");

        // Escaped guillemet survives the round trip
        const std::string dirty = "A " + g + " B";
        const std::string roundTrip = encodedName(Names{"Top", "Mid", dirty});
        CHECK(splitEncodedName(roundTrip) == (Names{"Top", "Mid", dirty}), "encode/split round-trips with escaping");
    }

    // --- Separator-in-name edge (the corruption scenario) ---
    {
        g_context = "separator-in-name";
        // A leaf whose name already contains " >> " style separator text: the
        // separator itself contains an unescaped guillemet, so splitting an
        // encoded name that embeds it will split there too. Encoding only
        // escapes the guillemet characters, not the full separator.
        const std::string leafWithSep = "music.hq" + sep + "Ambient";
        const std::string encoded = encodedName(Names{leafWithSep});
        // Escaping doubles the guillemet inside the separator
        const std::string wantEscaped = "music.hq " + g + g + " Ambient";
        CHECK_EQ(encoded, wantEscaped, "separator text inside a leaf name gets escaped");
    }

    printf("PathCodecTests: %d checks, %d failures\n", g_checks, g_failures);
    return g_failures == 0 ? 0 : 1;
}
