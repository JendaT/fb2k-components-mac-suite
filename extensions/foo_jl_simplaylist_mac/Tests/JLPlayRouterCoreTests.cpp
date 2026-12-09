//
//  JLPlayRouterCoreTests.cpp
//  foo_simplaylist_mac
//
//  shared/JLPlayRouterCore.h's pure parts (p7-design W11, 3.5, D212-D215, K3, K14, K18): keys, names and the lock's
//  name; role tags; track keys and order hashes; the origin codec (round trips, the label's cut on a UTF-8 boundary,
//  the 4 KiB cap, malformed input); the known-copies codec; resolveRole's rows, K3's among them; mayCreate; forkPlan;
//  echoIndex; holdsList; playNextPlan with mixed entries. The switch's key is jl.browsing.enabled (SimPlaylist's D276,
//  p9-design N16): a store holding only the old key at 1 is off, the new key at 1 on. The Router's call logs are
//  JLPlayRouterTests.cpp's.
//  Pure C++, compiled standalone; run by Scripts/build.sh.
//

#include "../../../shared/JLPlayRouterCore.h"
#include "FakeRouterHost.h"
#include "TestHarness.h"

#include <cctype>
#include <cstdint>
#include <cstring>
#include <optional>
#include <string>
#include <vector>

using namespace jl_router;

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

std::optional<Origin> decode(const std::string &text) {
    return decodeOrigin(reinterpret_cast<const uint8_t *>(text.data()), text.size());
}

Id idOf(uint8_t n) {
    Id id{};
    id[0] = 0xA0;
    id[15] = n;
    return id;
}

Origin fullOrigin() {
    Origin origin;
    origin.source = "{00000000-0000-0000-0000-000000000001}";
    origin.kind = "album";
    origin.label = "Test Album";
    origin.query = "artist IS test";
    origin.entity = "test:album:1";
    origin.via = "browser";
    origin.gen = 12345678901234567890ull;
    origin.hasList = true;
    origin.count = 3;
    origin.order = 42;
    return origin;
}

void testKeysAndNames() {
    g_context = "keys and names";
    CHECK_STR(kModeKey, "jl.browsing.enabled", "the switch (D210), renamed before any release (D276)");
    CHECK_STR(kOwnerBrowserKey, "jl.browsing.owner.browser", "Browser's owner key (D211)");
    CHECK_STR(kOwnerNowPlayingKey, "jl.browsing.owner.nowplaying", "Now Playing's owner key");
    CHECK_STR(kOwnerCopiesKey, "jl.browsing.owner.copies", "the copies key");
    CHECK_EQ(kRouterVersion, 1, "router 1");
    CHECK_STR(lockName(), "JL Browser: plays in Now Playing (router 1)", "the lock's name (D213)");
    CHECK_EQ(kFilterAdd, 1, "filter_add");
    CHECK_EQ(kFilterRemove, 2, "filter_remove");
    CHECK_EQ(kFilterDefaultAction, 64, "filter_default_action");
    CHECK_STR(std::string(roleName(Role::Browser)), "Browser", "Browser's name");
    CHECK_STR(std::string(roleName(Role::NowPlaying)), "Now Playing", "Now Playing's name");
    CHECK(roleName(Role::None).empty(), "None has no name");
    CHECK_STR(ownerKey(Role::Browser), kOwnerBrowserKey, "Browser's key");
    CHECK_STR(ownerKey(Role::NowPlaying), kOwnerNowPlayingKey, "Now Playing's key");
    CHECK(ownerKey(Role::None) == nullptr, "None has no key");
}

// N16: the switch was renamed, and the old key no longer counts. The key a tester's profile may still hold at 1.
void testRenamedSwitch() {
    g_context = "the renamed switch";
    const char *const oldKey = "jl.browsing.mode";
    CHECK(std::strcmp(kModeKey, oldKey) != 0, "a new name");
    {
        jl_router_test::FakeRouterHost host;
        host.ints[oldKey] = 1;
        Router<jl_router_test::FakeRouterHost> router(host);
        CHECK(!router.browsingOn(), "only the old key at 1: off");
        CHECK_EQ(host.modeReads, 1, "one read of the switch, by its new name");
    }
    {
        jl_router_test::FakeRouterHost host;
        host.ints[kModeKey] = 1;
        Router<jl_router_test::FakeRouterHost> router(host);
        CHECK(router.browsingOn(), "the new key at 1: on");
    }
    {
        jl_router_test::FakeRouterHost host;
        host.ints[oldKey] = 1;
        host.ints[kModeKey] = 0;
        Router<jl_router_test::FakeRouterHost> router(host);
        CHECK(!router.browsingOn(), "the new key at 0 beside the old at 1: off");
    }
}

void testIds() {
    g_context = "ids";
    Id id{};
    for (size_t i = 0; i < id.size(); i++) id[i] = (uint8_t)(0x10 * i + i);
    CHECK_STR(idText(id), "00112233-4455-6677-8899-AABBCCDDEEFF", "text order, upper case, 8-4-4-4-12");
    CHECK(parseId(idText(id)) == id, "read back");
    CHECK(parseId("00112233-4455-6677-8899-aabbccddeeff") == id, "lower case read");
    CHECK(!parseId("{00112233-4455-6677-8899-AABBCCDDEEFF}"), "braces refused");
    CHECK(!parseId("00112233-4455-6677-8899-AABBCCDDEEF"), "short refused");
    CHECK(!parseId("00112233-4455-6677-8899+AABBCCDDEEFF"), "a wrong separator refused");
    CHECK(!parseId("0011223G-4455-6677-8899-AABBCCDDEEFF"), "a non-hex digit refused");
    CHECK(!parseId(""), "empty refused");
}

void testRoleTags() {
    g_context = "role tags";
    for (Role role : {Role::Browser, Role::NowPlaying}) {
        const std::string_view tag = roleTag(role);
        CHECK(parseRoleTag(reinterpret_cast<const uint8_t *>(tag.data()), tag.size()) == role, "round trip");
    }
    CHECK_STR(std::string(roleTag(Role::Browser)), "browser", "Browser's tag");
    CHECK_STR(std::string(roleTag(Role::NowPlaying)), "nowplaying", "Now Playing's tag");
    CHECK(roleTag(Role::None).empty(), "None has no tag");
    const auto parse = [](const std::string &text) {
        return parseRoleTag(reinterpret_cast<const uint8_t *>(text.data()), text.size());
    };
    CHECK(parse("Browser") == Role::None, "case matters");
    CHECK(parse("browser ") == Role::None, "no trailing space");
    CHECK(parse(std::string("browser\0", 8)) == Role::None, "no trailing NUL");
    CHECK(parse("browse") == Role::None, "a prefix is no tag");
    CHECK(parse("nowplayingnowplay") == Role::None, "17 bytes: none");
    CHECK(parse("") == Role::None, "empty");
    CHECK(parseRoleTag(nullptr, 7) == Role::None, "no data");
    CHECK(parse("library") == Role::None, "unknown");
}

void testTrackKeys() {
    g_context = "track keys";
    // FNV-1a 64's published vectors: "" is the offset basis, "a" is 0xaf63dc4c8601ec8c.
    CHECK(kOrderHashEmpty == 0xcbf29ce484222325ull, "the empty list's hash is FNV's offset basis");
    uint64_t a = kFnvOffset;
    a = (a ^ (uint8_t)'a') * kFnvPrime;
    CHECK(a == 0xaf63dc4c8601ec8cull, "FNV-1a 64 of \"a\"");
    CHECK(trackKey("/t/1", 0) == trackKey("/t/1", 0), "the same track, the same key");
    CHECK(trackKey("/t/1", 0) != trackKey("/t/1", 1), "the subsong counts");
    CHECK(trackKey("/t/1", 0) != trackKey("/t/2", 0), "the path counts");
    CHECK(trackKey("a", 1) != trackKey(std::string("a\x01", 2), 0), "the 0 byte keeps path and subsong apart");
    const uint64_t k1 = trackKey("/t/1", 0), k2 = trackKey("/t/2", 0);
    const uint64_t forward = orderHashAdd(orderHashAdd(kOrderHashEmpty, k1), k2);
    const uint64_t backward = orderHashAdd(orderHashAdd(kOrderHashEmpty, k2), k1);
    CHECK(forward != backward, "order counts");
    CHECK(forward == orderHashAdd(orderHashAdd(kOrderHashEmpty, k1), k2), "deterministic");
    CHECK(orderHashAdd(kOrderHashEmpty, k1) != kOrderHashEmpty, "one track differs from none");
}

void testOriginRoundTrips() {
    g_context = "origin round trips";
    const Origin full = fullOrigin();
    const std::optional<std::string> encoded = encodeOrigin(full);
    CHECK(encoded.has_value(), "encodes");
    if (encoded) {
        CHECK_STR(*encoded,
                  "{\"v\":1,\"source\":\"{00000000-0000-0000-0000-000000000001}\",\"kind\":\"album\",\"label\":\"Test "
                  "Album\",\"query\":\"artist IS test\",\"entity\":\"test:album:1\",\"via\":\"browser\",\"gen\":"
                  "\"12345678901234567890\",\"count\":\"3\",\"order\":\"42\"}",
                  "the exact text");
        CHECK(decode(*encoded) == full, "reads back equal");
    }

    Origin bare;
    CHECK(encodeOrigin(bare) == std::optional<std::string>("{\"v\":1,\"gen\":\"0\"}"), "empty fields left out, gen kept");
    CHECK(decode("{\"v\":1,\"gen\":\"0\"}") == bare, "and read back");

    Origin extremes;
    extremes.gen = UINT64_MAX;
    extremes.hasList = true;
    extremes.count = 0;
    extremes.order = UINT64_MAX;
    const auto extremesText = encodeOrigin(extremes);
    CHECK(extremesText && decode(*extremesText) == extremes, "the largest gen and order, a count of 0");

    Origin escaped;
    escaped.label = "q\"b\\s/c\x01\x1f\b\f\n\r\t\x7f end";
    escaped.query = "Caf\xC3\xA9 \xE2\x99\xAB \xF0\x9F\x8E\xB5";
    const auto escapedText = encodeOrigin(escaped);
    CHECK(escapedText.has_value(), "escapes encode");
    if (escapedText) {
        CHECK(escapedText->find("\\\"") != std::string::npos && escapedText->find("\\\\") != std::string::npos,
              "quote and backslash escaped");
        CHECK(escapedText->find("\\u0001") != std::string::npos && escapedText->find("\\u001f") != std::string::npos,
              "control characters as \\u00XX");
        CHECK(escapedText->find("\\n") != std::string::npos && escapedText->find("\\t") != std::string::npos,
              "short escapes");
        bool raw = false;
        for (char c : *escapedText) raw = raw || (uint8_t)c < 0x20;
        CHECK(!raw, "no raw control character in the text");
        CHECK(decode(*escapedText) == escaped, "escapes and UTF-8 read back");
    }

    // BC-F: every byte below 0x20 the encoder takes reads back, in every text field; NUL it doesn't take, as decodeOrigin
    // refuses \u0000, so no origin it writes fails to read.
    for (int byte = 0; byte < 0x20; byte++) {
        Origin control;
        control.source = std::string("s") + (char)byte;
        control.kind = std::string(1, (char)byte) + "k";
        control.label = std::string("l") + (char)byte + "l";
        control.query = std::string(1, (char)byte);
        control.entity = std::string("e") + (char)byte;
        control.via = std::string("v") + (char)byte;
        control.gen = 1;
        const std::optional<std::string> text = encodeOrigin(control);
        g_context = "origin round trips: byte " + std::to_string(byte);
        if (byte == 0) {
            CHECK(!text, "a NUL: not encoded (BC-F)");
        } else {
            CHECK(text && decode(*text) == control, "encodes and reads back");
        }
    }
    g_context = "origin round trips";
    Origin nul;
    nul.label = std::string("before\0after", 12);
    CHECK(!encodeOrigin(nul), "a NUL in the label: nullopt");
    nul.label = "fine";
    CHECK(encodeOrigin(nul).has_value(), "the same origin without it encodes");
    nul.entity = std::string("\0", 1);
    CHECK(!encodeOrigin(nul), "a NUL in another field: nullopt");
}

void testOriginCaps() {
    g_context = "origin caps";
    // The label after a round trip, or a marker when it doesn't encode or read back.
    const auto labelAfter = [](const std::string &label) -> std::string {
        Origin origin;
        origin.label = label;
        const std::optional<std::string> text = encodeOrigin(origin);
        if (!text) return "<no encode>";
        const std::optional<Origin> read = decode(*text);
        return read ? read->label : "<no decode>";
    };
    CHECK_STR(labelAfter(std::string(256, 'x')), std::string(256, 'x'), "256 bytes of label kept");
    CHECK_STR(labelAfter(std::string(257, 'x')), std::string(256, 'x'), "257 cut to 256");
    CHECK_STR(labelAfter(std::string(255, 'x') + "\xC3\xA9"), std::string(255, 'x'),
              "a 2-byte character across the cut goes whole");
    CHECK_STR(labelAfter(std::string(254, 'x') + "\xE2\x99\xAB"), std::string(254, 'x'),
              "a 3-byte character across the cut goes whole");
    CHECK_STR(labelAfter(std::string(253, 'x') + "\xF0\x9F\x8E\xB5"), std::string(253, 'x'),
              "a 4-byte character across the cut goes whole");
    CHECK_STR(labelAfter(std::string(252, 'x') + "\xF0\x9F\x8E\xB5" + "y"), std::string(252, 'x') + "\xF0\x9F\x8E\xB5",
              "a character ending at 256 kept");

    CHECK(utf8Cut("", 0) == 0, "empty");
    CHECK(utf8Cut("\xC3\xA9", 1) == 0, "nothing of a character that doesn't fit");

    // The whole: {"v":1,"query":"<n>","gen":"0"}, measured with a query of one byte.
    Origin big;
    big.query = "q";
    const size_t overhead = encodeOrigin(big)->size() - 1;
    big.query = std::string(kMaxOriginBytes - overhead, 'q');
    std::optional<std::string> text = encodeOrigin(big);
    CHECK(text && text->size() == kMaxOriginBytes, "exactly 4096 bytes encodes");
    CHECK(text && decode(*text) == big, "and reads back");
    big.query += 'q';
    CHECK(!encodeOrigin(big), "4097 bytes: nullopt");
    big.query = std::string(5000, 'q');
    CHECK(!encodeOrigin(big), "far over: nullopt");
    big.query.clear();
    big.label = std::string(5000, 'l');
    CHECK(encodeOrigin(big).has_value(), "a long label is cut, not refused");

    Origin bad;
    bad.label = "ok \xFF";
    CHECK(!encodeOrigin(bad), "a label that isn't UTF-8: nullopt");
    bad.label.clear();
    bad.source = "\xC0\xAF";
    CHECK(!encodeOrigin(bad), "an overlong form: nullopt");
    bad.source = "\xED\xA0\x80";
    CHECK(!encodeOrigin(bad), "an encoded surrogate: nullopt");
    bad.source = "\xE2\x99";
    CHECK(!encodeOrigin(bad), "a truncated sequence: nullopt");
    bad.source = "\xF4\x90\x80\x80";
    CHECK(!encodeOrigin(bad), "above U+10FFFF: nullopt");
}

void testOriginMalformed() {
    g_context = "origin malformed";
    const char *refused[] = {
        "",
        "[]",
        "\"v\"",
        "{}",
        "{\"gen\":\"1\"}",                                   // no v
        "{\"v\":1}",                                         // no gen
        "{\"v\":2,\"gen\":\"1\"}",
        "{\"v\":\"1\",\"gen\":\"1\"}",                       // v as a string
        "{\"v\":1.0,\"gen\":\"1\"}",
        "{\"v\":10,\"gen\":\"1\"}",
        "{\"v\":1e0,\"gen\":\"1\"}",
        "{\"v\":1,\"v\":1,\"gen\":\"1\"}",                   // v twice
        "{\"v\":1,\"gen\":1}",                               // a number for gen
        "{\"v\":1,\"gen\":\"\"}",
        "{\"v\":1,\"gen\":\"-1\"}",
        "{\"v\":1,\"gen\":\"01\"}",                          // leading zero
        "{\"v\":1,\"gen\":\"1a\"}",
        "{\"v\":1,\"gen\":\" 1\"}",
        "{\"v\":1,\"gen\":\"18446744073709551616\"}",        // 2^64
        "{\"v\":1,\"gen\":\"123456789012345678901\"}",       // 21 digits
        "{\"v\":1,\"gen\":\"1\",\"gen\":\"2\"}",             // gen twice
        "{\"v\":1,\"gen\":\"1\",\"count\":\"3\"}",           // count without order
        "{\"v\":1,\"gen\":\"1\",\"order\":\"3\"}",           // order without count
        "{\"v\":1,\"gen\":\"1\",\"label\":\"a\",\"label\":\"b\"}",
        "{\"v\":1,\"gen\":\"1\",\"label\":3}",
        "{\"v\":1,\"gen\":\"1\",\"label\":null}",
        "{\"v\":1,\"gen\":\"1\",\"label\":true}",
        "{\"v\":1,\"gen\":\"1\",\"label\":{\"a\":\"b\"}}",   // nested
        "{\"v\":1,\"gen\":\"1\",\"label\":[\"a\"]}",
        "{\"v\":1,\"gen\":\"1\",\"other\":3}",               // an unknown key with a number
        "{\"v\":1,\"gen\":\"1\",}",                          // trailing comma
        "{\"v\":1,\"gen\":\"1\"} x",                         // something after
        "{\"v\":1,\"gen\":\"1\"}}",
        "{\"v\":1,\"gen\":\"1\"",                            // unclosed
        "{\"v\":1,\"gen\":\"1",                              // unterminated string
        "{\"v\":1 \"gen\":\"1\"}",                           // no comma
        "{\"v\" 1,\"gen\":\"1\"}",                           // no colon
        "{v:1,\"gen\":\"1\"}",                               // a bare key
        "{'v':1,\"gen\":\"1\"}",
        "{\"v\":1,\"gen\":\"1\",\"label\":\"\\x41\"}",       // not a JSON escape
        "{\"v\":1,\"gen\":\"1\",\"label\":\"\\u00G1\"}",     // bad hex
        "{\"v\":1,\"gen\":\"1\",\"label\":\"\\u12\"}",       // short
        "{\"v\":1,\"gen\":\"1\",\"label\":\"\\uD800\"}",     // lone high surrogate
        "{\"v\":1,\"gen\":\"1\",\"label\":\"\\uD800x\"}",
        "{\"v\":1,\"gen\":\"1\",\"label\":\"\\uD800\\u0041\"}",  // high then not a low
        "{\"v\":1,\"gen\":\"1\",\"label\":\"\\uDC00\"}",     // lone low surrogate
        "{\"v\":1,\"gen\":\"1\",\"label\":\"\\u0000\"}",     // NUL
        "{\"v\":1,\"gen\":\"1\",\"label\":\"a\\\"}",         // escape eats the closing quote
    };
    for (const char *text : refused) {
        g_context = std::string("origin malformed: ") + text;
        CHECK(!decode(text), "refused");
    }
    g_context = "origin malformed";
    CHECK(!decode(std::string("{\"v\":1,\"gen\":\"1\",\"label\":\"a\nb\"}")), "a raw line break in a string");
    CHECK(!decode(std::string("{\"v\":1,\"gen\":\"1\",\"label\":\"a\x01\"}")), "a raw control character");
    CHECK(!decode(std::string("{\"v\":1,\"gen\":\"1\",\"label\":\"\xFF\"}")), "a byte that isn't UTF-8");
    CHECK(!decode(std::string("{\"v\":1,\"gen\":\"1\",\"label\":\"\xC0\xAF\"}")), "an overlong form");
    CHECK(!decode(std::string("{\"v\":1,\"gen\":\"1\",\"label\":\"\xED\xA0\x80\"}")), "an encoded surrogate");
    CHECK(!decode(std::string("{\"v\":1,\"gen\":\"1\",\"label\":\"\xE2\x99\"}")), "a truncated sequence");
    CHECK(!decode(std::string("{\"v\":1,\"gen\":\"1\",\"label\":\"\0\"}", 29)), "a raw NUL");
    CHECK(!decodeOrigin(nullptr, 10), "no data");
    CHECK(!decodeOrigin(reinterpret_cast<const uint8_t *>("{}"), 0), "no size");

    std::string over = "{\"v\":1,\"gen\":\"1\",\"query\":\"" + std::string(kMaxOriginBytes, 'q') + "\"}";
    CHECK(!decode(over), "over 4096 bytes refused before reading");
    std::string spaced = "{\"v\":1,\"gen\":\"1\"}" + std::string(kMaxOriginBytes, ' ');
    CHECK(!decode(spaced), "trailing space past 4096 bytes too");

    // What it takes.
    std::optional<Origin> read = decode(" {\n \"v\" : 1 ,\t\"gen\" : \"7\" , \"label\" : \"x\" }\r\n");
    CHECK(read && read->gen == 7 && read->label == "x", "JSON whitespace between tokens");
    read = decode("{\"gen\":\"7\",\"v\":1}");
    CHECK(read && read->gen == 7, "keys in any order");
    read = decode("{\"v\":1,\"gen\":\"7\",\"future\":\"x\",\"future\":\"y\"}");
    CHECK(read && read->gen == 7, "unknown keys with string values ignored, twice included");
    read = decode("{\"v\":1,\"gen\":\"0\",\"label\":\"\\u00e9\\uD83C\\uDFB5\\/\\b\"}");
    CHECK(read && read->label == "\xC3\xA9\xF0\x9F\x8E\xB5/\b", "\\u escapes, a surrogate pair and \\/ decoded");
    read = decode("{\"v\":1,\"gen\":\"18446744073709551615\",\"count\":\"0\",\"order\":\"0\"}");
    CHECK(read && read->gen == UINT64_MAX && read->hasList && read->count == 0, "2^64 - 1 and zeros");
    read = decode("{\"v\":1,\"gen\":\"1\",\"label\":\"\"}");
    CHECK(read && read->label.empty(), "an empty string");
    read = decode("{\"v\":1,\"gen\":\"1\",\"label\":\"" + std::string(300, 'l') + "\"}");
    CHECK(read && read->label.size() == 300, "a longer label than the encoder writes still reads");
}

void testCopies() {
    g_context = "copies";
    CHECK(decodeCopies("").empty(), "empty text, none");
    CHECK(encodeCopies({}).empty(), "none, empty text");
    const std::vector<Id> three = {idOf(1), idOf(2), idOf(3)};
    CHECK(decodeCopies(encodeCopies(three)) == three, "round trip, order kept");
    CHECK_STR(encodeCopies({idOf(1), idOf(2)}),
              "A0000000-0000-0000-0000-000000000001,A0000000-0000-0000-0000-000000000002", "the text");

    std::vector<Id> many;
    for (uint8_t i = 1; i <= 20; i++) many.push_back(idOf(i));
    const std::vector<Id> kept(many.end() - 16, many.end());
    CHECK(decodeCopies(encodeCopies(many)) == kept, "20 encode as the newest 16");
    std::string manyText;
    for (const Id &id : many) manyText += (manyText.empty() ? "" : ",") + idText(id);
    CHECK(decodeCopies(manyText) == kept, "20 in text read as the newest 16");

    CHECK(decodeCopies("junk," + idText(idOf(1)) + ",,{x}," + idText(idOf(2)) + ",") ==
              std::vector<Id>({idOf(1), idOf(2)}),
          "entries that aren't GUIDs skipped");
    CHECK(decodeCopies(idText(idOf(1)) + "," + idText(idOf(2)) + "," + idText(idOf(1))) ==
              std::vector<Id>({idOf(2), idOf(1)}),
          "a repeat kept once, at its newest place");
    std::string lower = idText(idOf(0xAB));
    for (char &c : lower) c = (char)tolower(c);
    CHECK(decodeCopies(lower) == std::vector<Id>({idOf(0xAB)}), "lower case read");
}

void testResolveRole() {
    g_context = "resolveRole";
    const Id owner = idOf(1), copyA = idOf(2), copyB = idOf(3), other = idOf(9);
    const std::vector<Id> none;

    {
        g_context = "resolveRole: owner live and tagged, a copy recorded";
        const std::vector<Tagged> scan = {{copyA, Role::Browser, 0}, {owner, Role::Browser, 3}, {copyB, Role::Browser, 5}};
        const Resolution r = resolveRole(Role::Browser, owner, {copyA}, none, scan);
        CHECK(r.playlist == owner && r.index == std::optional<size_t>(3), "the owner, at its index");
        CHECK(!r.ownerChanged, "no re-link");
        CHECK(r.newCopies == std::vector<Id>({copyB}), "only the unknown tagged one is a new copy");
    }
    {
        g_context = "resolveRole: owner live, a tagged playlist of the other role";
        const std::vector<Tagged> scan = {{other, Role::NowPlaying, 0}, {owner, Role::Browser, 1}};
        const Resolution r = resolveRole(Role::Browser, owner, none, none, scan);
        CHECK(r.playlist == owner && r.newCopies.empty(), "the other role's tag is no copy of this one");
    }
    {
        g_context = "resolveRole: owner gone, one candidate restored (re-link)";
        const std::vector<Tagged> scan = {{copyA, Role::Browser, 0}, {copyB, Role::Browser, 4}};
        const Resolution r = resolveRole(Role::Browser, owner, {copyA}, {copyB}, scan);
        CHECK(r.playlist == copyB && r.index == std::optional<size_t>(4), "the restored one");
        CHECK(r.ownerChanged, "a re-link");
        CHECK(r.newCopies.empty(), "the known copy stays known, nothing new");
    }
    {
        g_context = "resolveRole: owner gone, one tagged that wasn't seen created (startup, a duplicate)";
        const std::vector<Tagged> scan = {{copyA, Role::Browser, 0}};
        const Resolution r = resolveRole(Role::Browser, owner, none, none, scan);
        CHECK(!r.playlist && !r.index && !r.ownerChanged, "none: K3 never adopts it");
        CHECK(r.newCopies == std::vector<Id>({copyA}), "it is a copy");
    }
    {
        g_context = "resolveRole: owner gone, a known copy only";
        const std::vector<Tagged> scan = {{copyA, Role::Browser, 0}};
        Resolution r = resolveRole(Role::Browser, owner, {copyA}, none, scan);
        CHECK(!r.playlist && r.newCopies.empty(), "none, nothing new");
        r = resolveRole(Role::Browser, owner, {copyA}, {copyA}, scan);
        CHECK(!r.playlist && !r.ownerChanged, "a known copy is never re-linked, restored or not");
    }
    {
        g_context = "resolveRole: owner gone, two candidates restored";
        const std::vector<Tagged> scan = {{copyA, Role::Browser, 0}, {copyB, Role::Browser, 1}};
        const Resolution r = resolveRole(Role::Browser, owner, none, {copyA, copyB}, scan);
        CHECK(!r.playlist && !r.ownerChanged, "none");
        CHECK(r.newCopies == std::vector<Id>({copyA, copyB}), "both copies, in tab order");
    }
    {
        g_context = "resolveRole: owner gone, a restored candidate of the other role";
        const std::vector<Tagged> scan = {{copyA, Role::NowPlaying, 0}};
        const Resolution r = resolveRole(Role::Browser, owner, none, {copyA}, scan);
        CHECK(!r.playlist && r.newCopies.empty(), "not this role's");
    }
    {
        g_context = "resolveRole: nothing recorded, two tagged (K3: no adoption)";
        const std::vector<Tagged> scan = {{copyA, Role::Browser, 0}, {copyB, Role::Browser, 2}};
        const Resolution r = resolveRole(Role::Browser, std::nullopt, none, none, scan);
        CHECK(!r.playlist && !r.ownerChanged, "neither adopted");
        CHECK(r.newCopies == std::vector<Id>({copyA, copyB}), "both copies");
        const Resolution restored = resolveRole(Role::Browser, std::nullopt, none, {copyA}, scan);
        CHECK(!restored.playlist, "with no owner there is nothing to restore");
    }
    {
        g_context = "resolveRole: K3, a duplicate made in mode 0, then the owner removed, then mode 1";
        // In mode 0 the Router notes no removal and no creation, so nothing is restored.
        const std::vector<Tagged> scan = {{copyA, Role::Browser, 6}};
        const Resolution r = resolveRole(Role::Browser, owner, none, none, scan);
        CHECK(!r.playlist && !r.ownerChanged, "no re-link");
        CHECK(r.newCopies == std::vector<Id>({copyA}), "the duplicate is a copy");
    }
    {
        g_context = "resolveRole: the owner's GUID tagged with the other role";
        const std::vector<Tagged> scan = {{owner, Role::NowPlaying, 0}};
        const Resolution r = resolveRole(Role::Browser, owner, none, none, scan);
        CHECK(!r.playlist && r.newCopies.empty(), "not Browser's owner any more");
    }
    {
        g_context = "resolveRole: None, an empty scan";
        CHECK(!resolveRole(Role::None, owner, none, none, {{owner, Role::Browser, 0}}).playlist, "None resolves nothing");
        const Resolution r = resolveRole(Role::Browser, owner, none, none, {});
        CHECK(!r.playlist && r.newCopies.empty(), "nothing tagged, nothing found");
    }
}

void testMayCreate() {
    g_context = "mayCreate";
    CHECK(mayCreate(CreateWhy::PanelOpen, false), "a panel opens, nothing ever recorded: yes");
    CHECK(!mayCreate(CreateWhy::PanelOpen, true), "a panel opens, an owner recorded but gone: no");
    CHECK(mayCreate(CreateWhy::Verb, false) && mayCreate(CreateWhy::Verb, true), "a verb: yes");
    CHECK(mayCreate(CreateWhy::UserAsked, false) && mayCreate(CreateWhy::UserAsked, true), "the user asked: yes");
}

void testForkPlan() {
    g_context = "forkPlan";
    Origin browser;
    browser.gen = 77;
    Origin np;
    np.via = "browser";
    np.gen = 77;
    ForkPlan plan = forkPlan(&np, browser, true, 4);
    CHECK(!plan.copy && plan.start == 4, "the same Show, the same order: start only, at the item");
    plan = forkPlan(&np, browser, false, 4);
    CHECK(plan.copy && plan.start == 4, "a sorted Now Playing copies");
    plan = forkPlan(nullptr, browser, true, 2);
    CHECK(plan.copy && plan.start == 2, "no origin on Now Playing: copy");
    np.via = "";
    CHECK(forkPlan(&np, browser, true, 0).copy, "Now Playing not filled through the Browser: copy");
    np.via = "browser";
    np.gen = 78;
    CHECK(forkPlan(&np, browser, true, 0).copy, "another generation: copy");
    browser.gen = 0;
    np.gen = 0;
    CHECK(forkPlan(&np, browser, true, 0).copy, "no generation (a Browser filled by hand): copy");
}

void testEchoIndex() {
    g_context = "echoIndex";
    Origin browser;
    browser.gen = 5;
    browser.hasList = true;
    browser.count = 10;
    Origin np;
    np.via = "browser";
    np.gen = 5;
    CHECK(echoIndex(&np, &browser, 3, 10, true) == std::optional<size_t>(3), "the same Show: the playing item");
    CHECK(!echoIndex(nullptr, &browser, 3, 10, true), "no Now Playing origin");
    CHECK(!echoIndex(&np, nullptr, 3, 10, true), "no Browser origin");
    CHECK(!echoIndex(&np, &browser, std::nullopt, 10, true), "Now Playing isn't playing");
    CHECK(!echoIndex(&np, &browser, 10, 10, true), "the item past the Browser's end");
    CHECK(!echoIndex(&np, &browser, 3, 10, false), "another track there (a sorted Now Playing)");
    CHECK(!echoIndex(&np, &browser, 3, 9, true), "the Browser's count differs from its origin's (an edit or an undo)");
    Origin uncounted = browser;
    uncounted.hasList = false;
    CHECK(echoIndex(&np, &uncounted, 3, 9, true) == std::optional<size_t>(3), "an origin with no count checks none");
    Origin npOther = np;
    npOther.gen = 6;
    CHECK(!echoIndex(&npOther, &browser, 3, 10, true), "another generation");
    npOther = np;
    npOther.via = "";
    CHECK(!echoIndex(&npOther, &browser, 3, 10, true), "Now Playing not filled through the Browser");
    Origin zero = browser;
    zero.gen = 0;
    npOther = np;
    npOther.gen = 0;
    CHECK(!echoIndex(&npOther, &zero, 3, 10, true), "generation 0 never echoes");
}

void testHoldsList() {
    g_context = "holdsList (K18)";
    Origin origin;
    origin.hasList = true;
    origin.count = 3;
    origin.order = 99;
    CHECK(holdsList(origin, 3, 99), "the same count and order");
    CHECK(!holdsList(origin, 4, 99), "another count");
    CHECK(!holdsList(origin, 3, 98), "another order (an undo, a sort)");
    origin.hasList = false;
    CHECK(!holdsList(origin, 3, 99), "an origin that records no list holds none");
}

void testPlayNextPlan() {
    g_context = "playNextPlan";
    const std::vector<QueueEntry> now = {
        {false, 0, 0, 100},              // by position, its track still there
        {true, SIZE_MAX, SIZE_MAX, 200},  // by handle
        {false, 0, 1, 300},              // by position, another track there now
        {false, 4, 9, 400},              // by position, the place gone
    };
    const std::vector<std::optional<uint64_t>> held = {100, std::nullopt, 301, std::nullopt};
    const std::vector<QueueStep> steps = playNextPlan(now, held, 2);
    const std::vector<QueueStep> expected = {
        {true, 0, false}, {true, 1, false},                                   // the new tracks first, by handle
        {false, 0, true}, {false, 1, false}, {false, 2, false}, {false, 3, false},  // then the old, in order
    };
    CHECK(steps == expected, "new first by handle; old in order, by position only where its track still is");
    CHECK(playNextPlan({}, {}, 1) == std::vector<QueueStep>({{true, 0, false}}), "an empty queue");
    CHECK(playNextPlan(now, {}, 0).size() == 4, "no heldNow: every old entry by handle");
    for (const QueueStep &step : playNextPlan(now, {}, 0)) CHECK(!step.byPosition, "none by position");
}

}  // namespace

int main() {
    testKeysAndNames();
    testRenamedSwitch();
    testIds();
    testRoleTags();
    testTrackKeys();
    testOriginRoundTrips();
    testOriginCaps();
    testOriginMalformed();
    testCopies();
    testResolveRole();
    testMayCreate();
    testForkPlan();
    testEchoIndex();
    testHoldsList();
    testPlayNextPlan();
    TEST_MAIN_END();
}
