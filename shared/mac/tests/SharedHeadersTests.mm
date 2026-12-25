#import <AppKit/AppKit.h>
#include "common/Colour.h"
#include "common/tests/Check.h"
#include "../../ThemeColor.h"
#include "../../UIStyles.h"
#include "../../jl_beatgrid_types.h"
#include "../../jl_link_paths_core.h"
#include "../../jl_playlist_kinds.h"

// What shared/ adds to the core's inline headers with AppKit and CoreFoundation, against the core on its own tables.
using namespace jl;

static std::string utf8(NSString *s) { return s.UTF8String ?: ""; }

TEST(linkTexts) {
    namespace mac = jl_link_paths;
    namespace core = jl::link_paths::texts;
    CHECK_EQ(utf8(mac::kCardTitle), core::kCardTitle);
    CHECK_EQ(utf8(mac::kOptionTitle), core::kOptionTitle);
    CHECK_EQ(utf8(mac::kOptionHint), core::kOptionHint);
    CHECK_EQ(utf8(mac::kFolderHeading), core::kFolderHeading);
    CHECK_EQ(utf8(mac::kFolderPlaceholder), core::kFolderPlaceholder);
    CHECK_EQ(utf8(mac::kSyncTitle), core::kSyncTitle);
    CHECK_EQ(utf8(mac::kSyncHint), core::kSyncHint);
    using link_paths::LinkState;
    for (LinkState state : {LinkState::NotSet, LinkState::NotOnThisMac, LinkState::NotALink, LinkState::PointsTo}) {
        for (const char *target : {"/Volumes/a \xC3\xA9", "\xFF"}) {
            CHECK_EQ(utf8(mac::statusText({state, target})), core::status({state, target}));
        }
    }
}

TEST(linkNames) {
    const char *pieces[] = {"a", "A", "\xC3\xA9", "e\xCC\x81", "\xC3\x89", "\xC3\x9F", "ss", "/", " ", "\xCC\xA7\xCC\x81", "\xCC\x81\xCC\xA7",
                            "\xEF\xAC\x81", "fi", "\xE2\x84\xAB", "\xC3\x85", "\xCE\xA3", "\xCF\x82", "\xCF\x83", "\xED\x95\x9C", "\xFF", "\xC3", "1"};
    const link_paths::NameRules &core = link_paths::nameRules(), &mac = jl_link_paths::detail::kNameRules;
    std::uint32_t seed = 3;
    const auto name = [&] {
        std::string s;
        for (int i = 0; i < 4; i++) {
            seed = seed * 1664525u + 1013904223u;
            if (i == 0 || seed >> 31) s += pieces[(seed >> 16) % std::size(pieces)];
        }
        return s;
    };
    int same = 0;
    for (int i = 0; i < 40000; i++) @autoreleasepool {
        const std::string a = name(), b = name();
        CHECK_EQ(core.composed(a), mac.composed(a));
        CHECK_EQ(core.sameShare(a, b), mac.sameShare(a, b));
        same += mac.sameShare(a, b);
    }
    CHECK(same > 100);
}

TEST(themeColours) {
    for (std::uint32_t argb : {0u, 0xFF000000u, 0x80FF7F01u, 0xFF33FF66u, 0x12345678u}) {
        NSColor *c = JLColorFromARGB(argb);
        const Rgba core = themeColour({argb}).value;
        CHECK(c.redComponent == core.r && c.greenComponent == core.g && c.blueComponent == core.b && c.alphaComponent == core.a);
        CHECK([c.colorSpace isEqual:NSColorSpace.displayP3ColorSpace]);
        CHECK_EQ(JLARGBFromColor(c), argb);
    }
}

TEST(listStyles) {
    CHECK_EQ(fb2k_ui::rowHeight(fb2k_ui::SizeVariant::Large), 26.0);
    CHECK_EQ(fb2k_ui::headerFont(fb2k_ui::SizeVariant::Compact).pointSize, 11.0);
    CHECK_EQ(fb2k_ui::statusBarFont().pointSize, 11.0);
    CHECK_EQ(fb2k_ui::nowPlayingBackgroundColor().alphaComponent, 0.15);
}

// The names components know, over the core's types.
TEST(contractsKeepTheirNames) {
    static_assert(std::is_same_v<::jl_bar_stat, jl::jl_bar_stat> && std::is_same_v<jl_kinds::Mark, jl::kinds::Mark>);
    const ::jl_beatgrid_summary grid{120, 0.25, 1, 2, -1, {}, 1, ::jl_beatgrid_source_classic, {}};
    CHECK_EQ(::jl_beat_time(grid, ::jl_first_bar_beat(grid)), 1.25);
    CHECK(::jl_classify_phrase(nullptr, 0, ::jl_beatgrid_source_classic) == ::jl_phrase_no_pulse);
    CHECK_EQ(jl_kinds::versionName(), "jl.playlist.kinds (kinds 1)");
    CHECK(jl_kinds::detail::validKind(jl_kinds::kKindLinkedTidal));
    CHECK_EQ(jl_kinds::v1::family(jl_kinds::kKindRadioTidal), jl_kinds::kRadioFamily);
}
