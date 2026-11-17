//
//  PanelHostParamsTests.mm
//  foo_simplaylist_mac
//
//  The layout parameters' parse (PanelHostParams.h): what isn't a dictionary, keys and values that aren't strings
//  (a typed-in layout can't make one, but the parse mustn't send UTF8String to a number), each form of jl_host,
//  jl_chrome and jl_bind in any case, unknown values and keys, malformed guid: binds, jl_slot kept verbatim, and the
//  probe's describe line. A guid bind's bindRef, the playlist it names (W5), set for that form alone: a bare GUID with no
//  braces stays Unknown, as the host keeps the braces (p7-design K1 outcomes). Then what jl_host does: panelBackground's
//  table and the view's settings, settingsForView. And what jl_chrome does: showsHeader and headerAccent. The band
//  (W7): showsBand for a guid bind unless jl_chrome=none, and bindLayoutLine, which parses back to its playlist; from W14
//  for a role bind too, and Preferences' role lines (Core/BrowsingPrefs.h) parse back to their roles. jl_style (W8, D221):
//  list, rows and grid in any case give the panel's style; anything else gives none, and describe's line stays as it was.
//  Compiled standalone (no SDK); gating phase of Scripts/build.sh.
//
// TEST_DEPS: src/Core/SimPlaylistSettings.mm

#import <Foundation/Foundation.h>
#include "../src/Core/BrowsingPrefs.h"
#include "../src/Core/PanelHostParams.h"
#import "TestHarness.h"

#include <string>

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

const char kGuidUpper[] = "{4FA6D2C1-0B3E-4C5D-8E7F-112233445566}";

const char kGuidText[] = "4FA6D2C1-0B3E-4C5D-8E7F-112233445566";

bool isDefault(const PanelHostParams &params) {
    return !params.shell && params.slot.empty() && params.chrome == PanelChrome::Full &&
           params.bind == PanelBindKind::Active && params.bindText.empty() && !params.bindRef && !params.style;
}

std::string refText(const std::optional<PlaylistRef> &ref) {
    return ref ? ref->toString() : std::string("none");
}

PanelHostParams parseOne(NSString *key, NSString *value) {
    return parsePanelHostParams(@{key : value});
}

// Not the defaults, so a copy that dropped a field would show in diffSettings.
SimPlaylistSettings someSettings(bool glass) {
    SimPlaylistSettings s;
    s.headerPattern = "%album artist% - %album%";
    s.subgroupPattern = "Disc %discnumber%";
    s.rowHeight = 28;
    s.albumArtSize = 96;
    s.headerStyle = 1;
    s.queueStyle = 1;
    s.displaySize = 2;
    s.accentMode = 1;
    s.showGroupDuration = true;
    s.glass = glass;
    return s;
}

}  // namespace

int main() {
    @autoreleasepool {
        {
            g_context = "not a dictionary";
            CHECK(isDefault(parsePanelHostParams(nil)), "nil");
            CHECK(isDefault(parsePanelHostParams(@{})), "empty");
            CHECK(isDefault(parsePanelHostParams(@[ @"jl_host", @"shell" ])), "an NSArray as the whole input");
            CHECK(isDefault(parsePanelHostParams(@"jl_host=shell")), "an NSString as the whole input");
            CHECK(isDefault(parsePanelHostParams(@1)), "an NSNumber as the whole input");
            CHECK(isDefault(parsePanelHostParams([NSNull null])), "NSNull as the whole input");
        }

        {
            g_context = "keys and values that aren't strings";
            CHECK(isDefault(parsePanelHostParams(@{@"jl_host" : @1})), "an NSNumber value");
            CHECK(isDefault(parsePanelHostParams(@{@"jl_host" : [NSNull null]})), "an NSNull value");
            CHECK(isDefault(parsePanelHostParams(@{@"jl_slot" : @42})), "an NSNumber slot");
            CHECK(isDefault(parsePanelHostParams(@{@"jl_bind" : @[ @"active" ]})), "an NSArray bind");
            CHECK(isDefault(parsePanelHostParams(@{@"jl_chrome" : @{@"none" : @"none"}})), "a dictionary chrome");
            CHECK(isDefault(parsePanelHostParams(@{@1 : @"shell"})), "an NSNumber key");
            CHECK(isDefault(parsePanelHostParams(@{[NSNull null] : @"shell"})), "an NSNull key");

            const PanelHostParams mixed = parsePanelHostParams(@{
                @1 : @"shell",
                [NSNull null] : @"none",
                @"jl_chrome" : @2,
                @"jl_host" : @"shell",
                @"jl_slot" : @"main",
            });
            CHECK(mixed.shell, "the string pairs beside them are still read");
            CHECK_STR(mixed.slot, "main", "slot beside them");
            CHECK(mixed.chrome == PanelChrome::Full, "the number chrome is skipped");
        }

        {
            g_context = "unknown keys";
            CHECK(isDefault(parsePanelHostParams(@{@"mode" : @"tabs", @"pages" : @"simplaylist,albumlist"})),
                  "other words");
            CHECK(isDefault(parseOne(@"JL_HOST", @"shell")), "keys match exactly: case");
            CHECK(isDefault(parseOne(@"jl_Host", @"shell")), "keys match exactly: one letter");
            CHECK(isDefault(parseOne(@" jl_host", @"shell")), "keys match exactly: a space before");
            CHECK(isDefault(parseOne(@"jl_host ", @"shell")), "keys match exactly: a space after");
            CHECK(isDefault(parseOne(@"jl_theme", @"dark")), "a jl_ key nothing reads");
            const PanelHostParams beside = parsePanelHostParams(@{@"mode" : @"tabs", @"jl_host" : @"shell"});
            CHECK(beside.shell, "a known key beside an unknown one");
        }

        {
            g_context = "jl_host";
            for (NSString *value : @[ @"shell", @"SHELL", @"Shell", @"sHeLl" ]) {
                CHECK(parseOne(@"jl_host", value).shell, value.UTF8String);
            }
            for (NSString *value : @[ @"", @"shel", @"shells", @" shell", @"shell ", @"editor", @"layout", @"1" ]) {
                CHECK(isDefault(parseOne(@"jl_host", value)), value.UTF8String);
            }
            // ASCII only: a long s, which Unicode case folding takes to s, doesn't make shell.
            CHECK(!parseOne(@"jl_host", @"\u017Fhell").shell, "long s");
            CHECK(parseOne(@"jl_host", [NSMutableString stringWithString:@"shelL"]).shell, "an NSMutableString");
        }

        {
            g_context = "jl_chrome";
            for (NSString *value : @[ @"none", @"NONE", @"None" ]) {
                CHECK(parseOne(@"jl_chrome", value).chrome == PanelChrome::None, value.UTF8String);
            }
            for (NSString *value : @[ @"minimal", @"MINIMAL", @"Minimal" ]) {
                CHECK(parseOne(@"jl_chrome", value).chrome == PanelChrome::Minimal, value.UTF8String);
            }
            for (NSString *value : @[ @"full", @"FULL", @"Full" ]) {
                CHECK(parseOne(@"jl_chrome", value).chrome == PanelChrome::Full, value.UTF8String);
            }
            for (NSString *value : @[ @"", @"hidden", @"no", @"none ", @"minimum", @"0" ]) {
                CHECK(isDefault(parseOne(@"jl_chrome", value)), value.UTF8String);
            }
        }

        {
            g_context = "jl_bind";
            struct Case {
                NSString *value;
                PanelBindKind kind;
            };
            const Case known[] = {
                {@"active", PanelBindKind::Active},
                {@"ACTIVE", PanelBindKind::Active},
                {@"role:browser", PanelBindKind::Browser},
                {@"Role:Browser", PanelBindKind::Browser},
                {@"ROLE:BROWSER", PanelBindKind::Browser},
                {@"role:nowplaying", PanelBindKind::NowPlaying},
                {@"Role:NowPlaying", PanelBindKind::NowPlaying},
                {@"guid:{4FA6D2C1-0B3E-4C5D-8E7F-112233445566}", PanelBindKind::Guid},
                {@"guid:{4fa6d2c1-0b3e-4c5d-8e7f-112233445566}", PanelBindKind::Guid},
                {@"GUID:{4fA6d2C1-0b3E-4c5D-8e7F-112233445566}", PanelBindKind::Guid},
            };
            for (const Case &c : known) {
                const PanelHostParams parsed = parseOne(@"jl_bind", c.value);
                CHECK(parsed.bind == c.kind, c.value.UTF8String);
                CHECK_STR(parsed.bindText, c.value.UTF8String, "kept verbatim");
                CHECK(!parsed.shell && parsed.chrome == PanelChrome::Full && parsed.slot.empty(), "nothing else moves");
                // bindRef: the playlist a guid bind names, in either case, and none for the other forms.
                CHECK_STR(refText(parsed.bindRef), c.kind == PanelBindKind::Guid ? kGuidText : "none",
                          c.value.UTF8String);
            }

            // A value starting guid: that isn't the whole form.
            for (NSString *value : @[
                     @"guid:", @"guid:{}", @"guid:4FA6D2C1-0B3E-4C5D-8E7F-112233445566",
                     @"guid:{4FA6D2C1-0B3E-4C5D-8E7F-112233445566", @"guid:4FA6D2C1-0B3E-4C5D-8E7F-112233445566}",
                     @"guid:{4FA6D2C1-0B3E-4C5D-8E7F-11223344556}", @"guid:{4FA6D2C1-0B3E-4C5D-8E7F-1122334455667}",
                     @"guid:{4FA6D2C1-0B3E-4C5D-8E7F-11223344556G}", @"guid:{4FA6D2C10B3E-4C5D-8E7F-1122334455667}",
                     @"guid:{4FA6D2C1-0B3E-4C5D-8E7F-112233445566} ", @"guid: {4FA6D2C1-0B3E-4C5D-8E7F-112233445566}",
                     @"guid:(4FA6D2C1-0B3E-4C5D-8E7F-112233445566)", @"GUID:xyz"
                 ]) {
                const PanelHostParams parsed = parseOne(@"jl_bind", value);
                CHECK(parsed.bind == PanelBindKind::Unknown, value.UTF8String);
                CHECK_STR(parsed.bindText, value.UTF8String, "kept verbatim");
                CHECK(!parsed.bindRef, "no bindRef: Unknown shows the active playlist");
            }
            // The bare 36 characters, which a host that lost the braces would pass: Unknown (K1: the host keeps them).
            CHECK(parseOne(@"jl_bind", [@"guid:" stringByAppendingString:@(kGuidText)]).bind == PanelBindKind::Unknown,
                  "a bare guid: Unknown");

            // Anything else is the default.
            for (NSString *value : @[ @"", @"browser", @"role:", @"role:library", @"nowplaying", @"playing", @" active",
                                      @"{4FA6D2C1-0B3E-4C5D-8E7F-112233445566}" ]) {
                const PanelHostParams parsed = parseOne(@"jl_bind", value);
                CHECK(parsed.bind == PanelBindKind::Active, value.UTF8String);
                CHECK_STR(parsed.bindText, value.UTF8String, "kept verbatim");
                CHECK(!parsed.bindRef, "no bindRef");
            }

            // No jl_bind, or one that isn't a string: no bindRef.
            CHECK(!parsePanelHostParams(@{@"jl_host" : @"shell"}).bindRef, "no jl_bind");
            CHECK(!parsePanelHostParams(@{@"jl_bind" : @7}).bindRef, "a number");
        }

        {
            g_context = "jl_style";
            struct Case {
                NSString *value;
                DisplayStyle style;
            };
            const Case known[] = {
                {@"list", kDisplayStyleList}, {@"LIST", kDisplayStyleList}, {@"List", kDisplayStyleList},
                {@"rows", kDisplayStyleRows}, {@"ROWS", kDisplayStyleRows}, {@"Rows", kDisplayStyleRows},
                {@"grid", kDisplayStyleGrid}, {@"GRID", kDisplayStyleGrid}, {@"gRiD", kDisplayStyleGrid},
            };
            for (const Case &c : known) {
                const PanelHostParams parsed = parseOne(@"jl_style", c.value);
                CHECK(parsed.style.has_value() && *parsed.style == c.style, c.value.UTF8String);
                CHECK(!parsed.shell && parsed.chrome == PanelChrome::Full && parsed.bind == PanelBindKind::Active &&
                          parsed.slot.empty() && parsed.bindText.empty() && !parsed.bindRef,
                      "nothing else moves");
            }
            // An unknown value is ignored: no style, so the panel goes by the stored display_style.
            for (NSString *value : @[ @"", @"0", @"1", @"2", @"lists", @"row", @" grid", @"grid ", @"tiles", @"Rows (Experimental)",
                                      @"ıist" ]) {
                CHECK(isDefault(parseOne(@"jl_style", value)), value.UTF8String);
            }
            CHECK(isDefault(parsePanelHostParams(@{@"jl_style" : @2})), "a number");
            CHECK(isDefault(parseOne(@"JL_STYLE", @"grid")), "the key matches exactly");
            CHECK(!parsePanelHostParams(@{@"jl_host" : @"shell"}).style, "no jl_style");

            // Beside the other keys, which it doesn't move, and they don't move it.
            NSString *guidBind = [@"guid:" stringByAppendingString:@(kGuidUpper)];
            const PanelHostParams all = parsePanelHostParams(@{
                @"jl_host" : @"shell",
                @"jl_chrome" : @"none",
                @"jl_bind" : guidBind,
                @"jl_style" : @"Rows",
            });
            CHECK(all.style && *all.style == kDisplayStyleRows, "the style beside them");
            CHECK(all.shell && all.chrome == PanelChrome::None && all.bind == PanelBindKind::Guid && all.bindRef,
                  "and they as without it");
            CHECK_STR(describe(all), "shell=1 slot=- chrome=none bind=guid", "describe's line has no style");
            CHECK_STR(describe(parseOne(@"jl_style", @"grid")), "shell=0 slot=- chrome=full bind=active",
                      "describe unchanged by jl_style alone");
            CHECK(!showsBand(parseOne(@"jl_style", @"grid")) && showsHeader(parseOne(@"jl_style", @"grid")),
                  "no band, and jl_chrome alone decides the header's chrome");
        }

        {
            g_context = "jl_slot";
            for (NSString *value :
                 @[ @"main", @"Main", @"page 2", @"", @"  padded  ", @"tab:\u00FCbersicht", @"a=b" ]) {
                const PanelHostParams parsed = parseOne(@"jl_slot", value);
                CHECK_STR(parsed.slot, value.UTF8String, "verbatim");
                CHECK(!parsed.shell && parsed.chrome == PanelChrome::Full && parsed.bind == PanelBindKind::Active,
                      "nothing else moves");
            }
        }

        {
            g_context = "all four";
            NSString *guidBind = [@"guid:" stringByAppendingString:@(kGuidUpper)];
            const PanelHostParams all = parsePanelHostParams(@{
                @"jl_host" : @"shell",
                @"jl_slot" : @"main",
                @"jl_chrome" : @"minimal",
                @"jl_bind" : guidBind,
            });
            CHECK(all.shell, "host");
            CHECK_STR(all.slot, "main", "slot");
            CHECK(all.chrome == PanelChrome::Minimal, "chrome");
            CHECK(all.bind == PanelBindKind::Guid, "bind");
            CHECK_STR(all.bindText, guidBind.UTF8String, "bind text");
            CHECK_STR(refText(all.bindRef), kGuidText, "bind ref");

            NSMutableDictionary *mutableParams = [NSMutableDictionary dictionary];
            mutableParams[@"jl_host"] = [NSMutableString stringWithString:@"shell"];
            CHECK(parsePanelHostParams(mutableParams).shell, "a mutable dictionary of mutable strings");
        }

        {
            g_context = "describe";
            CHECK_STR(describe(PanelHostParams()), "shell=0 slot=- chrome=full bind=active", "the defaults");
            CHECK_STR(describe(parsePanelHostParams(@{@"jl_host" : @"shell", @"jl_slot" : @"main"})),
                      "shell=1 slot=main chrome=full bind=active", "the shell set's params");
            CHECK_STR(describe(parseOne(@"jl_chrome", @"none")), "shell=0 slot=- chrome=none bind=active", "none");
            CHECK_STR(describe(parseOne(@"jl_chrome", @"MINIMAL")), "shell=0 slot=- chrome=minimal bind=active",
                      "minimal");
            CHECK_STR(describe(parseOne(@"jl_bind", @"role:browser")), "shell=0 slot=- chrome=full bind=browser",
                      "browser");
            CHECK_STR(describe(parseOne(@"jl_bind", @"role:nowplaying")), "shell=0 slot=- chrome=full bind=nowplaying",
                      "nowplaying");
            CHECK_STR(describe(parseOne(@"jl_bind", [@"guid:" stringByAppendingString:@(kGuidUpper)])),
                      "shell=0 slot=- chrome=full bind=guid", "guid, with no GUID in the line though bindRef has it");
            CHECK_STR(describe(parseOne(@"jl_bind", @"guid:nope")), "shell=0 slot=- chrome=full bind=unknown",
                      "unknown");

            PanelHostParams spaced;
            spaced.slot = "page 2\tx\ny";
            CHECK_STR(describe(spaced), "shell=0 slot=page_2_x_y chrome=full bind=active",
                      "a space, tab or newline in the slot becomes '_'");
            spaced.slot = std::string("a\x7f") + "b";
            CHECK_STR(describe(spaced), "shell=0 slot=a_b chrome=full bind=active", "so does DEL");
            spaced.slot = "tab:\xC3\xBC";
            CHECK_STR(describe(spaced), "shell=0 slot=tab:\xC3\xBC chrome=full bind=active", "UTF-8 stays");
        }

        {
            g_context = "panelBackground";
            PanelHostParams classic;
            PanelHostParams shell;
            shell.shell = true;
            struct Row {
                bool glass;
                const PanelHostParams *host;
                bool fill;
                bool ownBlur;
                const char *what;
            };
            const Row rows[] = {
                {false, &classic, true, false, "classic, glass off: its own fill, no blur"},
                {true, &classic, false, true, "classic, glass on: no fill, its own blur"},
                {false, &shell, false, false, "shell, glass off: no fill, no blur"},
                {true, &shell, false, false, "shell, glass on: no fill, no blur"},
            };
            for (const Row &row : rows) {
                const PanelBackground background = panelBackground(row.glass, *row.host);
                CHECK(background.fill == row.fill, row.what);
                CHECK(background.ownBlur == row.ownBlur, row.what);
            }
        }

        {
            g_context = "settingsForView";
            PanelHostParams classic;
            PanelHostParams shell;
            shell.shell = true;
            for (bool glass : {false, true}) {
                const SimPlaylistSettings stored = someSettings(glass);
                CHECK(diffSettings(settingsForView(stored, classic), stored) == 0,
                      glass ? "classic, glass on: the same settings" : "classic, glass off: the same settings");
            }

            const SimPlaylistSettings opaque = someSettings(false);
            SimPlaylistSettings forView = settingsForView(opaque, shell);
            CHECK(forView.glass, "shell, glass off: the view gets no fill of its own");
            CHECK(diffSettings(forView, opaque) == kAppearance, "shell, glass off: an appearance difference");
            forView.glass = opaque.glass;
            CHECK(diffSettings(forView, opaque) == 0, "shell, glass off: glass is the only field that differs");

            const SimPlaylistSettings glassOn = someSettings(true);
            CHECK(diffSettings(settingsForView(glassOn, shell), glassOn) == 0, "shell, glass on: the same settings");
        }

        {
            g_context = "showsHeader, headerAccent";
            struct Row {
                PanelChrome chrome;
                bool shell;
                bool shows;
                bool keepsAccent;
                const char *what;
            };
            const Row rows[] = {
                {PanelChrome::Full, false, true, true, "full, classic: the header as the settings make it"},
                {PanelChrome::Full, true, true, true, "full, shell: the header as the settings make it"},
                {PanelChrome::Minimal, false, true, false, "minimal, classic: shown, no accent"},
                {PanelChrome::Minimal, true, true, false, "minimal, shell: shown, no accent"},
                {PanelChrome::None, false, false, false, "none, classic: hidden, no accent"},
                {PanelChrome::None, true, false, false, "none, shell: hidden, no accent"},
            };
            for (const Row &row : rows) {
                PanelHostParams host;
                host.chrome = row.chrome;
                host.shell = row.shell;
                CHECK(showsHeader(host) == row.shows, row.what);
                // Full passes the stored value through as it is, as the controller's cast did before jl_chrome, an
                // out-of-range one included.
                for (long setting : {0L, 1L, 2L, -1L}) {
                    CHECK(headerAccent(setting, host) == (row.keepsAccent ? setting : 0), row.what);
                }
            }

            // No jl_chrome, and what a layout line types.
            const PanelHostParams none;
            CHECK(showsHeader(none) && headerAccent(1, none) == 1, "no params: shown, the accent setting kept");
            const PanelHostParams typedNone = parseOne(@"jl_chrome", @"None");
            CHECK(!showsHeader(typedNone) && headerAccent(1, typedNone) == 0, "jl_chrome=None");
            const PanelHostParams typedMinimal = parseOne(@"jl_chrome", @"minimal");
            CHECK(showsHeader(typedMinimal) && headerAccent(1, typedMinimal) == 0, "jl_chrome=minimal");
            const PanelHostParams typedFull = parseOne(@"jl_chrome", @"FULL");
            CHECK(showsHeader(typedFull) && headerAccent(1, typedFull) == 1, "jl_chrome=FULL");
            const PanelHostParams typedOther = parseOne(@"jl_chrome", @"hidden");
            CHECK(showsHeader(typedOther) && headerAccent(1, typedOther) == 1, "an unknown jl_chrome is full");
        }

        {
            g_context = "showsBand";
            NSString *guidBind = [NSString stringWithFormat:@"guid:%s", kGuidUpper];
            struct Row {
                NSString *bind;
                NSString *chrome;  // nil for no jl_chrome
                bool shows;
                const char *what;
            };
            const Row rows[] = {
                {guidBind, nil, true, "guid, no jl_chrome: a band"},
                {guidBind, @"full", true, "guid, full"},
                {guidBind, @"minimal", true, "guid, minimal: a band, as the header shows"},
                {guidBind, @"none", false, "guid, none: hidden, as the header is"},
                {nil, nil, false, "no jl_bind: the active playlist, no band"},
                {@"active", nil, false, "active"},
                {@"role:browser", nil, true, "a role bind (W14): a band, whatever the mode"},
                {@"role:nowplaying", @"full", true, "role:nowplaying, full"},
                {@"Role:NowPlaying", @"minimal", true, "role:nowplaying, minimal"},
                {@"role:browser", @"none", false, "a role bind under none: hidden, as the header is"},
                {@"guid:4FA6D2C1-0B3E-4C5D-8E7F-112233445566", nil, false, "Unknown (a bare guid) acts as Active"},
                {@"guid:{nonsense}", @"full", false, "Unknown"},
            };
            for (const Row &row : rows) {
                NSMutableDictionary *params = [NSMutableDictionary dictionary];
                if (row.bind) params[@"jl_bind"] = row.bind;
                if (row.chrome) params[@"jl_chrome"] = row.chrome;
                CHECK(showsBand(parsePanelHostParams(params)) == row.shows, row.what);
            }
            // jl_host doesn't decide it.
            CHECK(showsBand(parsePanelHostParams(@{@"jl_bind" : guidBind, @"jl_host" : @"shell"})), "shell: a band too");
            const PanelHostParams defaults;
            CHECK(!showsBand(defaults), "the defaults: none");
        }

        {
            g_context = "bindLayoutLine";
            const std::optional<PlaylistRef> ref = PlaylistRef::parse(kGuidText);
            CHECK(ref.has_value(), "the test's GUID parses");
            if (ref) {
                const std::string line = bindLayoutLine(*ref);
                CHECK_STR(line, std::string("simplaylist jl_bind=guid:") + kGuidUpper, "the element, then the braced guid");
                // The value after "jl_bind=", as the host hands it over, parses back to the same playlist.
                const std::string prefix = "simplaylist jl_bind=";
                CHECK(line.compare(0, prefix.size(), prefix) == 0, "starts with the element and the key");
                const PanelHostParams parsed = parseOne(@"jl_bind", @(line.substr(prefix.size()).c_str()));
                CHECK(parsed.bind == PanelBindKind::Guid, "reads back as a guid bind");
                CHECK(parsed.bindRef && *parsed.bindRef == *ref, "the same playlist");
                CHECK(showsBand(parsed), "and its panel has the band");
            }
            // A lower-case GUID comes out upper case, as index.txt and pfc::print_guid have it.
            const std::optional<PlaylistRef> lower = PlaylistRef::parse("4fa6d2c1-0b3e-4c5d-8e7f-112233445566");
            CHECK(lower && ref && bindLayoutLine(*lower) == bindLayoutLine(*ref), "upper case whatever it was parsed from");
        }

        {
            g_context = "roleLayoutLine";
            // Preferences' Copy Browser Panel Line and Copy Now Playing Panel Line (W14): the value after "jl_bind=" reads
            // back as that role, with a band and no GUID.
            const std::string prefix = "simplaylist jl_bind=";
            const struct {
                PanelRole role;
                PanelBindKind kind;
                const char *line;
            } roles[] = {
                {PanelRole::Browser, PanelBindKind::Browser, "simplaylist jl_bind=role:browser"},
                {PanelRole::NowPlaying, PanelBindKind::NowPlaying, "simplaylist jl_bind=role:nowplaying"},
            };
            for (const auto &row : roles) {
                const std::string line = roleLayoutLine(row.role);
                CHECK_STR(line, row.line, "the line");
                CHECK(line.compare(0, prefix.size(), prefix) == 0, "starts with the element and the key");
                const PanelHostParams parsed = parseOne(@"jl_bind", @(line.substr(prefix.size()).c_str()));
                CHECK(parsed.bind == row.kind, "reads back as the role");
                CHECK(!parsed.bindRef.has_value(), "no GUID");
                CHECK(showsBand(parsed), "and its panel has the band");
            }
        }
    }
    TEST_MAIN_END();
}
