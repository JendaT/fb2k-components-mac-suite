//
//  SearchHostParamsTests.mm
//  foo_simplaylist_mac
//
//  The jl_search element's layout parameters (SearchHostParams.h, unified-search design 2.2, S18): what isn't a
//  dictionary, jl_browser in any case, a value or key that isn't a string, the panel keys read as a panel reads them, a
//  jl_bind ignored, the strip's border by jl_chrome, the embedded Browser's parameters (role:browser, jl_chrome at most
//  minimal, jl_style, jl_host and jl_slot passed on, none for jl_browser=none), each reading back through the panel's own
//  parse, and the probe's describe line.
//  Compiled standalone (no SDK); gating phase of Scripts/build.sh.
//
// TEST_DEPS: src/Core/PanelHostParams.mm src/Core/SimPlaylistSettings.cpp

#import <Foundation/Foundation.h>
#include "../src/Core/SearchHostParams.h"
#import "TestHarness.h"

#include <string>
#include <utility>
#include <vector>

using namespace simplaylist;

namespace {

#define CHECK_STR(actual, expected, what)                                        \
    do {                                                                         \
        g_checks++;                                                              \
        const std::string chk_a = (actual), chk_e = (expected);                  \
        if (chk_a != chk_e) {                                                    \
            FAIL_AT(__FILE__, __LINE__, "%s: got \"%s\", expected \"%s\"", what, \
                    chk_a.c_str(), chk_e.c_str());                               \
        }                                                                        \
    } while (0)

std::string joined(const std::vector<std::pair<std::string, std::string>> &pairs) {
    std::string out;
    for (const auto &[key, value] : pairs) out += (out.empty() ? "" : " ") + key + "=" + value;
    return out;
}

NSDictionary *dictionaryOf(const std::vector<std::pair<std::string, std::string>> &pairs) {
    NSMutableDictionary *out = [NSMutableDictionary dictionary];
    for (const auto &[key, value] : pairs) out[@(key.c_str())] = @(value.c_str());
    return out;
}

bool isDefault(const SearchHostParams &params) {
    return params.browser == SearchBrowser::Embedded && !params.panel.shell && params.panel.slot.empty() &&
           params.panel.chrome == PanelChrome::Full && !params.panel.style;
}

}  // namespace

int main() {
    @autoreleasepool {
        {
            g_context = "not a dictionary";
            CHECK(isDefault(parseSearchHostParams(nil)), "nil");
            CHECK(isDefault(parseSearchHostParams(@{})), "empty");
            CHECK(isDefault(parseSearchHostParams(@[ @"jl_browser", @"none" ])), "an NSArray");
            CHECK(isDefault(parseSearchHostParams(@"jl_browser=none")), "an NSString");
            CHECK(isDefault(parseSearchHostParams([NSNull null])), "NSNull");
        }

        {
            g_context = "jl_browser";
            CHECK(parseSearchHostParams(@{@"jl_browser" : @"none"}).browser == SearchBrowser::None, "none");
            CHECK(parseSearchHostParams(@{@"jl_browser" : @"NONE"}).browser == SearchBrowser::None, "NONE");
            CHECK(parseSearchHostParams(@{@"jl_browser" : @"None"}).browser == SearchBrowser::None, "None");
            CHECK(parseSearchHostParams(@{@"jl_browser" : @"embedded"}).browser == SearchBrowser::Embedded, "embedded");
            CHECK(parseSearchHostParams(@{@"jl_browser" : @"nonee"}).browser == SearchBrowser::Embedded, "a longer word");
            CHECK(parseSearchHostParams(@{@"jl_browser" : @"non"}).browser == SearchBrowser::Embedded, "a prefix");
            CHECK(parseSearchHostParams(@{@"jl_browser" : @""}).browser == SearchBrowser::Embedded, "empty");
            CHECK(parseSearchHostParams(@{@"jl_browser" : @1}).browser == SearchBrowser::Embedded, "a number");
            CHECK(parseSearchHostParams(@{@"JL_BROWSER" : @"none"}).browser == SearchBrowser::Embedded,
                  "the key matches exactly");
        }

        {
            g_context = "the panel keys";
            const SearchHostParams parsed = parseSearchHostParams(
                @{@"jl_host" : @"shell", @"jl_slot" : @"main", @"jl_chrome" : @"minimal", @"jl_style" : @"Rows"});
            CHECK(parsed.panel.shell, "jl_host=shell");
            CHECK_STR(parsed.panel.slot, "main", "jl_slot verbatim");
            CHECK(parsed.panel.chrome == PanelChrome::Minimal, "jl_chrome");
            CHECK(parsed.panel.style && *parsed.panel.style == kDisplayStyleRows, "jl_style");
            CHECK(parsed.browser == SearchBrowser::Embedded, "jl_browser defaults to embedded");
        }

        {
            g_context = "the strip's border";
            CHECK(showsStripBorder(parseSearchHostParams(nil)), "full by default");
            CHECK(showsStripBorder(parseSearchHostParams(@{@"jl_chrome" : @"minimal"})), "minimal");
            CHECK(!showsStripBorder(parseSearchHostParams(@{@"jl_chrome" : @"none"})), "none");
        }

        {
            g_context = "the embedded Browser";
            CHECK_STR(joined(embeddedPanelParameters(parseSearchHostParams(nil))), "jl_bind=role:browser jl_chrome=full",
                      "the defaults");
            CHECK_STR(joined(embeddedPanelParameters(parseSearchHostParams(@{@"jl_chrome" : @"minimal"}))),
                      "jl_bind=role:browser jl_chrome=minimal", "minimal stays");
            CHECK_STR(joined(embeddedPanelParameters(parseSearchHostParams(@{@"jl_chrome" : @"none"}))),
                      "jl_bind=role:browser jl_chrome=minimal", "none becomes minimal, so the band stays (S18)");
            CHECK_STR(joined(embeddedPanelParameters(parseSearchHostParams(
                          @{@"jl_style" : @"GRID", @"jl_host" : @"shell", @"jl_slot" : @"page 1"}))),
                      "jl_bind=role:browser jl_chrome=full jl_style=grid jl_host=shell jl_slot=page 1",
                      "style, host and slot passed on");
            CHECK_STR(joined(embeddedPanelParameters(parseSearchHostParams(@{@"jl_style" : @"tiles"}))),
                      "jl_bind=role:browser jl_chrome=full", "a style that isn't one isn't passed");
            CHECK_STR(joined(embeddedPanelParameters(
                          parseSearchHostParams(@{@"jl_bind" : @"guid:{4FA6D2C1-0B3E-4C5D-8E7F-112233445566}"}))),
                      "jl_bind=role:browser jl_chrome=full", "the element's jl_bind is ignored");
            CHECK(embeddedPanelParameters(parseSearchHostParams(@{@"jl_browser" : @"none", @"jl_style" : @"rows"})).empty(),
                  "none for jl_browser=none");

            // What the embedded panel makes of them: the Browser role, with its band.
            const PanelHostParams panel = parsePanelHostParams(dictionaryOf(embeddedPanelParameters(
                parseSearchHostParams(@{@"jl_chrome" : @"none", @"jl_style" : @"rows", @"jl_host" : @"shell"}))));
            CHECK(panel.bind == PanelBindKind::Browser, "the panel reads role:browser");
            CHECK(showsBand(panel), "with its band");
            CHECK(showsHeader(panel), "and its header");
            CHECK(panel.chrome == PanelChrome::Minimal, "minimal");
            CHECK(panel.shell, "hosted as the element is");
            CHECK(panel.style && *panel.style == kDisplayStyleRows, "in the element's style");
        }

        {
            g_context = "describe";
            CHECK_STR(describe(parseSearchHostParams(nil)), "browser=embedded shell=0 slot=- chrome=full style=-",
                      "the defaults");
            CHECK_STR(describe(parseSearchHostParams(@{@"jl_browser" : @"none",
                                                       @"jl_host" : @"shell",
                                                       @"jl_slot" : @"a b",
                                                       @"jl_chrome" : @"none",
                                                       @"jl_style" : @"list",
                                                       @"jl_bind" : @"role:nowplaying"})),
                      "browser=none shell=1 slot=a_b chrome=none style=list", "every key, the bind left out");
        }
    }
    TEST_MAIN_END();
}
