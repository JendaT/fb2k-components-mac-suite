#include "common/PlaylistKinds.h"
#include "common/tests/Check.h"
// SimPlaylist's Tests/PlaylistKindsTests.cpp has every case, through shared/jl_playlist_kinds.h. These also run on Windows.
using namespace jl;

static const std::string kA = "01234567-89AB-CDEF-0123-456789ABCDEF", kB = "FFFFFFFF-0000-0000-0000-000000000000";

TEST(readsWellFormedLines) {
    const auto marks = kinds::parse("# a comment\n" + kB + " radio:tidal\r\n\n01234567-89ab-cdef-0123-456789abcdef linked:traktor\n" + kA + " linked:traktor\n" +
                                    kA + "  linked:tidal\n" + kA + " Linked:x\n" + kA + " a:b:c\n{" + kA + "} a:b\n" + kA + " x-1:y_2");
    CHECK((marks == std::vector<kinds::Mark>{{kA, "linked:traktor"}, {kA, "x-1:y_2"}, {kB, "radio:tidal"}}));
    CHECK(kinds::parse("").empty());
}

TEST(readsSoManyLines) {
    std::string text(kinds::kMaxLines - 1, '\n');
    CHECK_EQ(kinds::parse(text + kA + " a:b\n" + kB + " a:b\n").size(), 1u);
}

TEST(writesOneFamily) {
    const std::string text = kinds::format({{kB, "radio:tidal"}, {kA, "linked:traktor"}, {"bad", "a:b"}});
    CHECK_EQ(text, kA + " linked:traktor\n" + kB + " radio:tidal\n");
    CHECK_EQ(kinds::replaceFamily(text, kinds::kLinkedFamily, {{kA, kinds::kKindLinkedTraktor}}), text);
    CHECK_EQ(kinds::replaceFamily(text, kinds::kLinkedFamily, {{kB, kinds::kKindLinkedTidal}, {kA, "radio:x"}}), kB + " linked:tidal\n" + kB + " radio:tidal\n");
    CHECK_EQ(kinds::replaceFamily(text, "Linked", {{kB, kinds::kKindLinkedTidal}}), text);
    CHECK_EQ(kinds::family("linked:x"), "linked");
    CHECK_EQ(kinds::family("linked"), "");
}
