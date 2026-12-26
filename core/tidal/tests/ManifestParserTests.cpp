// BTS/JSON manifests, DASH MPD SegmentTimeline math, DRM detection and codec names. The media at $Number$ = 0 is the init segment.
#include "tidal/ManifestParser.h"
#include "common/Codec.h"
#include "common/tests/Check.h"
#include "tidal/TidalLog.h"
#include <algorithm>
#include <stdexcept>

using namespace jl;
using namespace jl::tidal;

namespace {

const std::string kBts = "application/vnd.tidal.bts", kDash = "application/dash+xml", kMedia = "https://cdn/s_$Number$.mp4";

Manifest parse(const std::string& manifest, const std::optional<std::string>& mime) {
    return parseManifest(base64(Bytes(manifest.begin(), manifest.end())), mime);
}

std::string mpd(const std::string& timeline, const std::string& codecs = "flac", const std::string& media = kMedia) {
    return "<?xml version=\"1.0\" encoding=\"UTF-8\"?>"
           "<MPD xmlns=\"urn:mpeg:dash:schema:mpd:2011\" type=\"static\" mediaPresentationDuration=\"PT212.0S\">"
           "<Period id=\"0\"><AdaptationSet id=\"0\" contentType=\"audio\">"
           "<Representation id=\"0\" codecs=\"" + codecs + "\" bandwidth=\"1000000\">"
           "<SegmentTemplate initialization=\"https://cdn.tidal.com/init.mp4\" media=\"" + media +
           "\" startNumber=\"1\" timescale=\"44100\"><SegmentTimeline>" + timeline + "</SegmentTimeline></SegmentTemplate>"
           "</Representation></AdaptationSet></Period></MPD>";
}

}

TEST(jsonManifests) {
    Manifest m = parse(R"({"mimeType":"audio/flac","urls":["https://cdn.tidal.com/x.flac"],"encryptionType":"NONE"})", kBts);
    CHECK(m.streamUrl == "https://cdn.tidal.com/x.flac");
    CHECK(!m.drmProtected);
    CHECK_EQ(m.dashSegmentCount, 0);
    CHECK(!m.dashMediaTemplate);
    CHECK(!m.rawDashManifest);

    // No type is treated as JSON
    m = parse(R"({"urls":["https://cdn.tidal.com/y.m4a"]})", std::nullopt);
    CHECK(m.streamUrl == "https://cdn.tidal.com/y.m4a");
    CHECK(!m.drmProtected);

    m = parse(R"({"urls":["https://cdn.tidal.com/z.m4a"],"keyId":"abc123"})", kBts);
    CHECK(m.drmProtected);
    CHECK(m.streamUrl == "https://cdn.tidal.com/z.m4a");
    CHECK(parse(R"({"urls":["https://cdn.tidal.com/w.m4a"],"encryptionType":"OLD_AES"})", kBts).drmProtected);

    CHECK(!parse(R"({"encryptionType":"NONE"})", "application/json").streamUrl);
    CHECK(!parse(R"({"urls":[42]})", std::nullopt).streamUrl);
    m = parse("{not json", kBts);
    CHECK(!m.streamUrl && !m.drmProtected);
}

TEST(notBase64) {
    const Manifest m = parseManifest("!!!not-base64!!!", kBts);
    CHECK(!m.streamUrl && !m.drmProtected && m.dashSegmentCount == 0);
}

TEST(unusableTypesAreRefused) {
    for (const char* bad : {R"([1])", R"({"keyId":7})", R"({"encryptionType":null})"}) {
        bool isRefused = false;
        try {
            parse(bad, kBts);
        } catch (const std::invalid_argument&) {
            isRefused = true;
        }
        CHECK(isRefused);
    }
}

TEST(segmentCount) {
    // The ordinary shape: one run of 140 segments and a short tail, and the init segment.
    Manifest m = parse(mpd("<S t=\"0\" d=\"176128\" r=\"139\"/><S d=\"171136\"/>", "flac", "https://cdn.tidal.com/seg_$Number$.mp4"), kDash);
    CHECK_EQ(m.dashSegmentCount, 142);
    CHECK(m.dashMediaTemplate == "https://cdn.tidal.com/seg_$Number$.mp4");
    CHECK(!m.streamUrl);
    CHECK(!m.drmProtected);
    CHECK(m.rawDashManifest.has_value());

    // No repeat at all: short tracks (intros, skits). One URL too many would fail them with a 404.
    CHECK_EQ(parse(mpd("<S t=\"0\" d=\"100\" r=\"0\"/><S d=\"100\"/><S d=\"100\"/>"), kDash).dashSegmentCount, 4);
    // Two runs: one URL too few would drop the last segment.
    CHECK_EQ(parse(mpd("<S t=\"0\" d=\"100\" r=\"5\"/><S d=\"80\" r=\"2\"/>"), kDash).dashSegmentCount, 10);

    m = parse(mpd("<S t=\"0\" d=\"100\"/>"), kDash);
    CHECK_EQ(m.dashSegmentCount, 2);
    CHECK(m.dashMediaTemplate.has_value());
    CHECK_EQ(parse(mpd("<S t=\"0\" d=\"100\" r=\"10\"/>"), "text/xml").dashSegmentCount, 12);

    m = parse(mpd(""), kDash);
    CHECK_EQ(m.dashSegmentCount, 0);
    CHECK(!m.dashMediaTemplate);
}

TEST(hostileSegmentCounts) {
    CHECK_EQ(parse(mpd("<S d=\"1\" r=\"9998\"/>"), kDash).dashSegmentCount, 10000);
    CHECK_EQ(parse(mpd("<S d=\"1\" r=\"9999\"/>"), kDash).dashSegmentCount, 0);
    CHECK_EQ(parse(mpd("<S d=\"1\" r=\"9223372036854775807\"/><S d=\"1\" r=\"9223372036854775807\"/>"), kDash).dashSegmentCount, 0);
    // The sum wraps: no track is that long, and the length only trims the end.
    const Manifest m = parse(mpd("<S d=\"9223372036854775807\" r=\"1\"/>"), kDash);
    CHECK_EQ(m.dashSegmentCount, 3);
    CHECK_EQ(m.dashTotalDuration, -2);
}

TEST(totalDuration) {
    // A live 24/96 response: 192 full segments and a short tail.
    const Manifest m = parse(mpd("<S d=\"380928\" r=\"191\"/><S d=\"249643\"/>"), kDash);
    CHECK_EQ(m.dashTotalDuration, std::int64_t(380928) * 192 + 249643);
    CHECK_EQ(m.dashTimescale, 44100);
    CHECK_EQ(parse(mpd("<S t=\"0\" d=\"100\"/><S d=\"50\"/>"), kDash).dashTotalDuration, 150);
    // A missing d makes the whole sum unknown rather than short.
    CHECK_EQ(parse(mpd("<S d=\"100\" r=\"3\"/><S r=\"2\"/>"), kDash).dashTotalDuration, 0);
}

TEST(templateWithoutNumber) {
    const Manifest m = parse(mpd("<S t=\"0\" d=\"100\" r=\"5\"/>", "flac", "https://cdn.tidal.com/static.mp4"), kDash);
    CHECK(!m.dashMediaTemplate);
    CHECK_EQ(m.dashSegmentCount, 0);
}

TEST(protectedDash) {
    const Manifest m = parse("<?xml version=\"1.0\"?><MPD><Period><AdaptationSet><ContentProtection schemeIdUri=\"urn:uuid:widevine\"/>"
                             "<Representation codecs=\"flac\"><SegmentTemplate media=\"https://cdn/s_$Number$.mp4\"><SegmentTimeline>"
                             "<S d=\"100\" r=\"5\"/></SegmentTimeline></SegmentTemplate></Representation></AdaptationSet></Period></MPD>", kDash);
    CHECK(m.drmProtected);
    CHECK(!m.dashMediaTemplate);
    CHECK(!m.codec);
}

TEST(baseUrl) {
    const auto withAddress = [](const std::string& s) {
        return parse("<?xml version=\"1.0\"?><MPD><Period><AdaptationSet><Representation><BaseURL>" + s +
                     "</BaseURL></Representation></AdaptationSet></Period></MPD>", kDash);
    };
    const Manifest m = withAddress(" https://cdn.tidal.com/direct.flac ");
    CHECK(m.streamUrl == "https://cdn.tidal.com/direct.flac");
    CHECK_EQ(m.dashSegmentCount, 0);
    CHECK(withAddress("\xC2\xA0http://a\n\t").streamUrl == "http://a");
    for (const char* bad : {"", "https://", "ftp://a", "HTTPS://a", "https://a<b>"}) CHECK(!withAddress(bad).streamUrl);
    CHECK(withAddress("</BaseURL><BaseURL>https://second").streamUrl == "https://second");
}

// Stream addresses are signed: the log gets the host at most.
TEST(addressesInTheLog) {
    static std::vector<std::string> log;
    const auto logOf = [](const std::string& manifest, const std::string& mime) {
        log.clear();
        parse(manifest, mime);
        for (const std::string& line : log) CHECK(line.find("secret") == std::string::npos);
        return log;
    };
    const auto isLogged = [](const std::string& line) { return std::ranges::count(log, "[Tidal] " + line) == 1; };
    const auto direct = [](const std::string& address) { return "<MPD><BaseURL>" + address + "</BaseURL></MPD>"; };
    debugLoggingCacheRef() = true;
    setLogBackend([](LogLevel, const char* message) { log.emplace_back(message); });

    CHECK(!logOf(direct("https://user:secret@cdn.example/secret.flac?token=secret"), kDash).empty());
    CHECK(isLogged("DASH BaseURL on cdn.example"));
    logOf(direct("https://?token=secret"), kDash);
    CHECK(isLogged("DASH BaseURL on ?"));

    const std::string noNumber = "https://cdn.example/secret.mp4?token=secret", whole = "https://cdn.example/$Number$.mp4?token=secret";
    logOf(mpd("<S d=\"100\" r=\"5\"/>", "flac", noNumber), kDash);
    CHECK(isLogged("DASH SegmentTemplate parse incomplete: media=cdn.example count=7"));
    logOf(mpd("", "flac", whole), kDash);
    CHECK(isLogged("DASH SegmentTemplate parse incomplete: media=cdn.example count=1"));
    logOf("<MPD><SegmentTemplate timescale=\"1\"/></MPD>", kDash);
    CHECK(isLogged("DASH SegmentTemplate parse incomplete: media=(nil) count=1"));
    logOf(mpd("<S d=\"100\" r=\"5\"/>", "flac", whole), kDash);
    CHECK(isLogged("DASH SegmentTemplate: 7 segments (incl. init at $Number$=0)"));
    logOf(R"({"mimeType":"audio/flac","urls":["https://cdn.example/secret.flac?token=secret"]})", kBts);
    logOf(R"({"urls":["https://cdn.example/secret.flac?token=secret")", kBts);  // broken off

    setLogBackend(nullptr);
    debugLoggingCacheRef() = false;
}

TEST(codecNames) {
    const std::pair<const char*, std::optional<std::string>> names[] = {
        {"flac", "FLAC"}, {"mp4a.40.2", "MP4A"}, {"mp4a.40.5", "MP4A"}, {"ec-3", "EAC3"}, {"ac-4", "AC4"}, {"opus", std::nullopt}};
    for (const auto& [name, codec] : names) CHECK(parse(mpd("<S d=\"100\" r=\"3\"/>", name), kDash).codec == codec);
}

TEST(unknownType) {
    const Manifest m = parse("whatever", "application/octet-stream");
    CHECK(!m.streamUrl && m.dashSegmentCount == 0 && !m.drmProtected);
}
