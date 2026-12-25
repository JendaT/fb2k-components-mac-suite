//
//  RemoteApiTests.cpp
//

#include "common/tests/Check.h"
#include "common/Codec.h"
#include "remote/RemoteApi.h"
#include <cmath>
#include <cstdlib>
#include <cstring>
#include <fstream>
#include <initializer_list>
#include <string_view>

using namespace jl::remote;

static const std::string kToken = "AAECAwQFBgcICQoLDA0ODw";

// token: the X-Fb2k-Remote value to send; empty sends no header.
static Request makeRequest(const std::string& method, const std::string& path,
                           const std::string& token = kToken) {
    Request r;
    r.method = method;
    r.path = path;
    r.headers["host"] = "192.168.1.5:8890";
    if (!token.empty()) r.headers[kClientHeader] = token;
    return r;
}

static uint64_t fnv1a64(std::initializer_list<std::string_view> parts) {
    jl::Fnv1a64 hash;
    for (std::string_view part : parts) hash.add(jl::ByteView(reinterpret_cast<const std::uint8_t*>(part.data()), part.size()));
    return hash.state;
}

static Decision decide(const Request& request, const std::string& clientIp) {
    return jl::remote::decide(request, clientIp, kToken);
}

TEST(routing) {
    const std::string phone = "192.168.1.20";

    Decision d = decide(makeRequest("GET", "/", ""), phone);
    CHECK(d.errorStatus == 0 && d.route == Route::Index);  // index
    d = decide(makeRequest("GET", "/index.html", ""), phone);
    CHECK(d.errorStatus == 0 && d.route == Route::Index);  // index.html
    d = decide(makeRequest("GET", "/api/state"), phone);
    CHECK(d.errorStatus == 0 && d.route == Route::State);  // state

    struct { const char* path; Route route; } posts[] = {
        { "/api/play_pause", Route::PlayPause }, { "/api/play", Route::Play },
        { "/api/pause", Route::Pause }, { "/api/stop", Route::Stop },
        { "/api/next", Route::Next }, { "/api/previous", Route::Previous },
        { "/api/volume", Route::Volume }, { "/api/mute", Route::Mute },
        { "/api/seek", Route::Seek },
        { "/api/play_item", Route::PlayItem },
    };
    for (const auto& p : posts) {
        d = decide(makeRequest("POST", p.path), phone);
        CHECK(d.errorStatus == 0 && d.route == p.route);  // POST routes
        CHECK_EQ(decide(makeRequest("GET", p.path), phone).errorStatus, 405);  // GET not allowed
    }

    // routing playlists
    d = decide(makeRequest("GET", "/api/playlists"), phone);
    CHECK(d.errorStatus == 0 && d.route == Route::Playlists);  // playlists is a GET
    d = decide(makeRequest("GET", "/api/playlist_items"), phone);
    CHECK(d.errorStatus == 0 && d.route == Route::PlaylistItems);  // playlist_items is a GET
    CHECK_EQ(decide(makeRequest("POST", "/api/playlists"), phone).errorStatus, 405);  // POST to playlists

    // routing errors
    CHECK_EQ(decide(makeRequest("GET", "/nope", ""), phone).errorStatus, 404);  // unknown path
    CHECK_EQ(decide(makeRequest("POST", "/api/state"), phone).errorStatus, 405);  // POST to GET route
    CHECK_EQ(decide(makeRequest("GET", "/../etc/passwd", ""), phone).errorStatus, 404);  // no file serving
}

TEST(access) {
    CHECK_EQ(decide(makeRequest("GET", "/", ""), "8.8.8.8").errorStatus, 403);  // public client

    Request rebinding = makeRequest("POST", "/api/next");
    rebinding.headers["host"] = "evil.example.com";
    CHECK_EQ(decide(rebinding, "192.168.1.20").errorStatus, 403);  // foreign Host

    Request noHost = makeRequest("GET", "/api/state");
    noHost.headers.erase("host");
    CHECK_EQ(decide(noHost, "192.168.1.20").errorStatus, 403);  // missing Host

    // Access is checked before routing, so outsiders cannot probe paths.
    CHECK_EQ(decide(makeRequest("GET", "/nope", ""), "8.8.8.8").errorStatus, 403);  // 403 before 404
    CHECK_EQ(decide(makeRequest("GET", "/api/state", ""), "8.8.8.8").errorStatus, 403);  // 403 before 401
}

TEST(pairingToken) {
    const std::string phone = "192.168.1.20";

    CHECK_EQ(decide(makeRequest("GET", "/api/state", ""), phone).errorStatus, 401);  // GET without token
    CHECK_EQ(decide(makeRequest("POST", "/api/next", ""), phone).errorStatus, 401);  // POST without token
    CHECK_EQ(decide(makeRequest("GET", "/api/state", "1"), phone).errorStatus, 401);  // old fixed header value
    CHECK_EQ(decide(makeRequest("GET", "/api/state", "AAECAwQFBgcICQoLDA0ODx"), phone).errorStatus, 401);  // wrong last character
    CHECK_EQ(decide(makeRequest("GET", "/api/state", kToken + "A"), phone).errorStatus, 401);  // token plus extra
    CHECK_EQ(decide(makeRequest("GET", "/api/state", "aaecawqfbgcicqolda0odw"), phone).errorStatus, 401);  // case matters
    CHECK_EQ(decide(makeRequest("GET", "/api/state"), phone).errorStatus, 0);  // right token
    CHECK_EQ(decide(makeRequest("POST", "/api/next"), phone).errorStatus, 0);  // right token on POST

    // Checked before routing: no probing of API paths without the token.
    CHECK_EQ(decide(makeRequest("GET", "/api/nope", ""), phone).errorStatus, 401);  // 401 before 404
    CHECK_EQ(decide(makeRequest("GET", "/api/next", ""), phone).errorStatus, 401);  // 401 before 405
    CHECK_EQ(decide(makeRequest("GET", "/api/nope"), phone).errorStatus, 404);  // 404 with token

    // The page itself is open: it holds no player data.
    CHECK(decide(makeRequest("GET", "/", ""), phone).route == Route::Index);  // page without token
    CHECK_EQ(decide(makeRequest("GET", "/", "wrong"), phone).errorStatus, 0);  // page with a wrong token

    // No expected token (none stored yet): every API request is refused.
    CHECK_EQ(jl::remote::decide(makeRequest("GET", "/api/state", ""), phone, "").errorStatus, 401);  // empty expected, no header
    Request emptyHeader = makeRequest("GET", "/api/state", "");
    emptyHeader.headers[kClientHeader] = "";
    CHECK_EQ(jl::remote::decide(emptyHeader, phone, "").errorStatus, 401);  // empty expected, empty header
    CHECK_EQ(jl::remote::decide(makeRequest("GET", "/api/state"), phone, "").errorStatus, 401);  // empty expected, some token
    CHECK_EQ(jl::remote::decide(makeRequest("GET", "/", ""), phone, "").errorStatus, 0);  // empty expected, page still served
}

TEST(constantTimeEquals) {
    CHECK(constantTimeEquals("abc", "abc"));  // equal
    CHECK(constantTimeEquals("", ""));  // both empty
    CHECK(!constantTimeEquals("abc", "abd"));  // last differs
    CHECK(!constantTimeEquals("abc", "xbc"));  // first differs
    CHECK(!constantTimeEquals("abc", "ab"));  // prefix
    CHECK(!constantTimeEquals("", "a"));  // empty vs one
    CHECK(!constantTimeEquals(std::string("a\0b", 3), std::string("a\0c", 3)));  // past a NUL byte
}

TEST(tokenFormat) {
    const unsigned char f[] = { 'f', 'o', 'o' };
    CHECK(jl::base64Url({f, 0}) == "");  // empty
    CHECK(jl::base64Url({f, 1}) == "Zg");  // one byte, no padding
    CHECK(jl::base64Url({f, 2}) == "Zm8");  // two bytes, no padding
    CHECK(jl::base64Url({f, 3}) == "Zm9v");  // three bytes
    const unsigned char urlChars[] = { 0xfb, 0xff, 0xfe };
    CHECK(jl::base64Url({urlChars, 3}) == "-__-");  // - and _ instead of + and /
    unsigned char seq[16];
    for (int i = 0; i < 16; ++i) seq[i] = (unsigned char)i;
    CHECK(jl::base64Url({seq, 16}) == kToken);  // 16 bytes

    // generateToken
    const auto counting = [](std::span<std::uint8_t> out) {
        for (std::size_t i = 0; i < out.size(); ++i) out[i] = static_cast<std::uint8_t>(i);
    };
    CHECK_EQ(generateToken(counting), kToken);
    const std::string a = generateToken(jl::randomBytes), b = generateToken(jl::randomBytes);
    CHECK_EQ(a.size(), 22);  // 128 bits are 22 characters
    CHECK(isWellFormedToken(a) && isWellFormedToken(b));  // well formed
    CHECK(a != b);  // random

    // isWellFormedToken
    CHECK(isWellFormedToken(kToken));  // generated shape
    CHECK(isWellFormedToken("test-token_1"));  // short hand-set token
    CHECK(isWellFormedToken(std::string(kMaxTokenLength, 'a')));  // longest
    CHECK(!isWellFormedToken(std::string(kMaxTokenLength + 1, 'a')));  // too long
    CHECK(!isWellFormedToken(""));  // empty
    CHECK(!isWellFormedToken("abc def"));  // space
    CHECK(!isWellFormedToken("abc+/"));  // standard base64 characters
    CHECK(!isWellFormedToken("abc="));  // padding
    CHECK(!isWellFormedToken("abc#k"));  // fragment character
}

TEST(parseNumber) {
    double v = 0;
    CHECK(parseNumber("-42.5", v) && v == -42.5);  // negative decimal
    CHECK(parseNumber("0", v) && v == 0.0);  // zero
    CHECK(parseNumber("+1", v) && v == 1.0);  // explicit plus
    CHECK(parseNumber(".5", v) && v == 0.5);  // leading dot
    CHECK(!parseNumber("", v));  // empty
    CHECK(!parseNumber("nan", v));  // nan
    CHECK(!parseNumber("inf", v));  // inf
    CHECK(!parseNumber("0x10", v));  // hex
    CHECK(!parseNumber(" 1", v));  // leading space
    CHECK(!parseNumber("1e3", v));  // exponent
    CHECK(!parseNumber("1-", v));  // trailing junk
    CHECK(!parseNumber("-", v));  // sign only
    CHECK(!parseNumber("+", v));  // plus only
    CHECK(!parseNumber("+-1", v));  // two signs
    CHECK(!parseNumber("-+1", v));  // two signs
    CHECK(!parseNumber("++1", v));  // two signs
    CHECK(parseNumber("+5.", v) && v == 5.0);  // trailing dot
    CHECK(!parseNumber(".", v));  // dot only
    CHECK(parseNumber("-0", v) && std::signbit(v));  // minus zero
    CHECK(!parseNumber("1.5.2", v));  // two dots
    CHECK(parseNumber("+" + std::string(31, '9'), v) && v == 1e31);  // 32 characters
    CHECK(!parseNumber(std::string(33, '9'), v));  // 33 characters
}

// numbers.txt holds the bits of the double, or "refused", recorded while strtod did the work.
TEST(recordedNumbers) {
    std::ifstream file(JL_FIXTURES "/numbers.txt", std::ios::binary);
    int lines = 0;
    for (std::string line; std::getline(file, line); ++lines) {
        const std::string text = line.substr(line.find('\t') + 1);
        double v = 0;
        std::string got = "refused";
        if (parseNumber(text, v)) {
            std::uint64_t bits;
            std::memcpy(&bits, &v, sizeof bits);
            got = formatItemKey(bits);
        }
        CHECK_EQ(got + "\t" + text, line);
    }
    CHECK_EQ(lines, 1498);
}

// Every text of up to 6 of these characters, against strtod in the C locale.
TEST(numbersLikeStrtod) {
    static const char kCharacters[] = {'0', '5', '.', '-', '+'};
    int wrong = 0, accepted = 0;
    std::vector<std::string> texts = {""};
    for (std::size_t i = 0; i < texts.size(); ++i) {
        const std::string text = texts[i];
        if (text.size() < 6) {
            for (const char c : kCharacters) texts.push_back(text + c);
        }
        char* end = nullptr;
        const double want = std::strtod(text.c_str(), &end);
        const bool ok = !text.empty() && *end == 0;
        double got = 0;
        const bool same = parseNumber(text, got) == ok && (!ok || (got == want && std::signbit(got) == std::signbit(want)));
        accepted += ok;
        if (!same && ++wrong <= 20) CHECK_EQ(text, "(another answer than strtod)");
    }
    CHECK_EQ(wrong, 0);
    CHECK_EQ(texts.size(), 19531);
    CHECK_EQ(accepted, 826);
}

TEST(volume) {
    CHECK_NEAR(clampVolumeDb(-150), kMinVolumeDb, 0.001);  // clamp low
    CHECK_NEAR(clampVolumeDb(6), kMaxVolumeDb, 0.001);  // clamp high
    CHECK_NEAR(clampVolumeDb(-42.5), -42.5, 0.001);  // in range

    VolumeCommand abs = parseVolumeCommand({{"db", "-42.5"}});
    CHECK(abs.valid && !abs.relative);  // absolute command
    CHECK_NEAR(resolveVolume(-10, abs), -42.5, 0.001);  // absolute replaces

    VolumeCommand down = parseVolumeCommand({{"delta", "-0.5"}});
    CHECK(down.valid && down.relative);  // relative command
    CHECK_NEAR(resolveVolume(-40, down), -40.5, 0.001);  // half dB down
    CHECK_NEAR(resolveVolume(-99.8, down), -100, 0.001);  // delta clamps at mute

    VolumeCommand up = parseVolumeCommand({{"delta", "0.5"}});
    CHECK_NEAR(resolveVolume(-0.2, up), 0, 0.001);  // delta clamps at 0 dB
    CHECK_NEAR(resolveVolume(-100, up), -99.5, 0.001);  // up from mute

    VolumeCommand loud = parseVolumeCommand({{"db", "12"}});
    CHECK_NEAR(resolveVolume(-50, loud), 0, 0.001);  // absolute clamps at 0 dB

    CHECK(!parseVolumeCommand({}).valid);  // no argument
    CHECK(!parseVolumeCommand({{"db", "-1"}, {"delta", "1"}}).valid);  // both arguments
    CHECK(!parseVolumeCommand({{"db", "loud"}}).valid);  // not a number
    CHECK(!parseVolumeCommand({{"db", ""}}).valid);  // empty value
    CHECK_NEAR(resolveVolume(-30, VolumeCommand{}), -30, 0.001);  // invalid command keeps volume
}

TEST(seek) {
    double s = -1;
    CHECK(parseSeekPosition({{"position", "93.5"}}, s) && s == 93.5);  // position
    CHECK(parseSeekPosition({{"position", "0"}}, s) && s == 0);  // start
    CHECK(!parseSeekPosition({{"position", "-1"}}, s));  // negative
    CHECK(!parseSeekPosition({}, s));  // missing

    // clampSeekPosition
    CHECK_NEAR(clampSeekPosition(93.5, 240), 93.5, 0.001);  // inside the track
    CHECK_NEAR(clampSeekPosition(500, 240), 240, 0.001);  // past the end
    CHECK_NEAR(clampSeekPosition(240, 240), 240, 0.001);  // at the end
    CHECK_NEAR(clampSeekPosition(-3, 240), 0, 0.001);  // before the start
    CHECK_NEAR(clampSeekPosition(500, 0), 500, 0.001);  // unknown length
    CHECK_NEAR(clampSeekPosition(std::nan(""), 240), 0, 0.001);  // NaN
}

TEST(parseIndex) {
    size_t v = 99;
    CHECK(parseIndex("0", v) && v == 0);  // zero
    CHECK(parseIndex("17", v) && v == 17);  // small
    CHECK(parseIndex("999999999", v) && v == 999999999);  // nine digits
    CHECK(!parseIndex("1000000000", v));  // ten digits
    CHECK(!parseIndex("", v));  // empty
    CHECK(!parseIndex("-1", v));  // negative
    CHECK(!parseIndex("+1", v));  // plus sign
    CHECK(!parseIndex("1.0", v));  // decimal
    CHECK(!parseIndex(" 1", v));  // space
}

TEST(itemsQuery) {
    ItemsQuery q = parseItemsQuery({{"playlist", "2"}});
    CHECK(q.valid && q.playlist == 2);  // playlist only
    CHECK_EQ(q.offset, 0);  // default offset
    CHECK_EQ(q.limit, kDefaultPageSize);  // default limit

    q = parseItemsQuery({{"playlist", "0"}, {"offset", "400"}, {"limit", "50"}});
    CHECK(q.valid && q.offset == 400 && q.limit == 50);  // explicit page

    CHECK_EQ(parseItemsQuery({{"playlist", "0"}, {"limit", "100000"}}).limit, kMaxPageSize);  // limit clamps high
    CHECK_EQ(parseItemsQuery({{"playlist", "0"}, {"limit", "0"}}).limit, 1);  // limit clamps low

    CHECK(!parseItemsQuery({}).valid);  // missing playlist
    CHECK(!parseItemsQuery({{"playlist", "x"}}).valid);  // bad playlist
    CHECK(!parseItemsQuery({{"playlist", "1"}, {"offset", "-5"}}).valid);  // bad offset
    CHECK(!parseItemsQuery({{"playlist", "1"}, {"limit", "lots"}}).valid);  // bad limit
}

TEST(itemRef) {
    const std::string key = "8e1b1f24f9e47224";
    ItemRef ref = parseItemRef({{"playlist", "2"}, {"item", "17"}, {"key", key}});
    CHECK(ref.valid && ref.playlist == 2 && ref.item == 17);  // with key
    CHECK(ref.key == 0x8e1b1f24f9e47224ULL);  // key value

    CHECK(!parseItemRef({{"playlist", "2"}, {"item", "17"}}).valid);  // missing key
    CHECK(!parseItemRef({{"playlist", "2"}, {"item", "17"}, {"key", ""}}).valid);  // empty key
    CHECK(!parseItemRef({{"playlist", "2"}, {"item", "17"}, {"key", "8e1b1f24"}}).valid);  // short key
    CHECK(!parseItemRef({{"playlist", "2"}, {"item", "17"}, {"key", "zz1b1f24f9e47224"}}).valid);  // not hex
    CHECK(!parseItemRef({{"playlist", "2"}, {"item", "17"}, {"count", "340"}}).valid);  // count no longer enough
    CHECK(!parseItemRef({{"playlist", "2"}, {"key", key}}).valid);  // missing item
    CHECK(!parseItemRef({{"item", "2"}, {"key", key}}).valid);  // missing playlist
    CHECK(!parseItemRef({{"playlist", "2"}, {"item", "-1"}, {"key", key}}).valid);  // negative item
}

TEST(itemKey) {
    // Reference vectors from the FNV specification.
    CHECK(fnv1a64({""}) == 0xcbf29ce484222325ULL);  // empty input is the offset basis
    CHECK(fnv1a64({"a"}) == 0xaf63dc4c8601ec8cULL);  // a
    CHECK(fnv1a64({"foobar"}) == 0x85944171f73967e8ULL);  // foobar
    CHECK(fnv1a64({"foo", "bar"}) == fnv1a64({"foobar"}));  // continues from a hash

    // itemKey
    // FNV-1a over "a", 0x00, then subsong 0 as 4 little-endian bytes.
    CHECK(itemKey("a", 0) == 0x8e1b1f24f9e47224ULL);  // known vector
    CHECK(itemKey("/Music/x.flac", 3) == 0x9221a064dc56ad7dULL);  // known vector with subsong
    CHECK(itemKey("/Music/x.cue", 1) != itemKey("/Music/x.cue", 2));  // subsongs differ
    CHECK(itemKey("/Music/a.flac", 0) != itemKey("/Music/b.flac", 0));  // paths differ
    CHECK(itemKey(std::string("a\0", 2), 0) != itemKey("a", 0));  // separator is not part of the path

    // formatItemKey
    CHECK(formatItemKey(0x8e1b1f24f9e47224ULL) == "8e1b1f24f9e47224");  // lowercase hex
    CHECK(formatItemKey(1) == "0000000000000001");  // zero padded
    CHECK(formatItemKey(UINT64_MAX) == "ffffffffffffffff");  // max

    // parseItemKey
    uint64_t v = 0;
    CHECK(parseItemKey("8e1b1f24f9e47224", v) && v == 0x8e1b1f24f9e47224ULL);  // parse
    CHECK(parseItemKey(formatItemKey(itemKey("/x", 7)), v) && v == itemKey("/x", 7));  // round trip
    CHECK(parseItemKey("0000000000000000", v) && v == 0);  // zero
    CHECK(!parseItemKey("8E1B1F24F9E47224", v));  // uppercase
    CHECK(!parseItemKey("8e1b1f24f9e4722", v));  // 15 digits
    CHECK(!parseItemKey("8e1b1f24f9e472240", v));  // 17 digits
    CHECK(!parseItemKey("8e1b1f24f9e4722g", v));  // not hex
    CHECK(!parseItemKey("", v));  // empty
}

TEST(pageRange) {
    PageRange r = pageRange(1000, 0, 200);
    CHECK(r.begin == 0 && r.end == 200);  // first page
    r = pageRange(1000, 900, 200);
    CHECK(r.begin == 900 && r.end == 1000);  // last partial page
    r = pageRange(1000, 1000, 200);
    CHECK(r.begin == 1000 && r.end == 1000);  // offset at end
    r = pageRange(1000, 5000, 200);
    CHECK(r.begin == 1000 && r.end == 1000);  // offset past end
    r = pageRange(0, 0, 200);
    CHECK(r.begin == 0 && r.end == 0);  // empty playlist
    r = pageRange((size_t)-1, (size_t)-10, 500);
    CHECK(r.end == (size_t)-1 && r.begin == (size_t)-10);  // no overflow near SIZE_MAX
}
