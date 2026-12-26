#include "tidal/PlaybackPolicy.h"

#include "common/tests/Check.h"

using namespace jl;
using namespace jl::tidal;

static std::string shown(const DecoderHints &hints) {
    std::string out = hints.fileName.value_or("-") + " " + (hints.contentType ? hints.contentType : "-");
    for (const char *name : hints.otherFileNames) out += std::string(" ") + name;
    return out;
}

TEST(addressWithoutItsSignature) {
    CHECK_EQ(withoutQuery("https://cdn.example/a.mp4?token=x.y"), "https://cdn.example/a.mp4");
    CHECK_EQ(withoutQuery("https://cdn.example/a.mp4#t?"), "https://cdn.example/a.mp4");
    CHECK_EQ(withoutQuery("a.mp4"), "a.mp4");
}

TEST(hints) {
    const std::string others = " track.m4a track.mp4 track.flac";
    CHECK_EQ(shown(decoderHints("https://cdn.example/x/a.b.flac?token=q.mp4", "FLAC")), "track.flac audio/flac" + others);
    CHECK_EQ(shown(decoderHints("https://cdn.example/a.mp4", "MQA")), "track.mp4 audio/flac" + others);
    CHECK_EQ(shown(decoderHints("https://cdn.example/a.", "AAC")), "- audio/mp4" + others);
    CHECK_EQ(shown(decoderHints("https://cdn.example/a", "MP4A")), "- audio/mp4" + others);  // not ".example"
    CHECK_EQ(shown(decoderHints("https://cdn.example/a", "EAC3")), "- audio/eac3" + others);
    CHECK_EQ(shown(decoderHints("https://cdn.example/a", "flac")), "- -" + others);
    CHECK_EQ(shown(decoderHints("", std::nullopt)), "- -" + others);
}

TEST(delivery) {
    PlaybackInfo info;
    CHECK(!isInSegments(info, true));
    CHECK(!logicalAddress(info, false));
    info.dashSegmentCount = 5;
    info.dashMediaTemplate = "";
    CHECK(!isInSegments(info, true));
    info.dashMediaTemplate = "https://cdn.example/$Number$/$Number$.mp4";
    CHECK(isInSegments(info, true));
    CHECK(!isInSegments(info, false));
    CHECK_EQ(logicalAddress(info, true).value_or("-"), "https://cdn.example/0/0.mp4");
    CHECK(!logicalAddress(info, false));
    info.streamUrl = "https://cdn.example/a.mp4";
    CHECK_EQ(logicalAddress(info, true).value_or("-"), "https://cdn.example/a.mp4");

    info.codec = "FLAC";
    CHECK(canStartEarly(info));
    info.codec = "EAC3";
    CHECK(!canStartEarly(info));
    CHECK_EQ(std::string(assembledContentType("FLAC")), "audio/x-flac");
    CHECK_EQ(std::string(assembledContentType("EAC3")), "audio/eac3");
    CHECK_EQ(std::string(assembledContentType(std::nullopt)), "audio/mp4");
}

TEST(answersThatAreNotRight) {
    CHECK(!isPreviewSize(0));
    CHECK(isPreviewSize(1));
    CHECK(isPreviewSize(500 * 1024 - 1));
    CHECK(!isPreviewSize(500 * 1024));
    CHECK(isCutOff(31, 25.9));
    CHECK(!isCutOff(31, 26));
    CHECK(!isCutOff(30, 1));  // short ones may be a second or two off
    CHECK(isExpiredLink("HTTP error 403"));
    CHECK(isExpiredLink("Forbidden"));
    CHECK(!isExpiredLink("404 Not Found"));
}

TEST(messagesWithSignedAddresses) {
    CHECK_EQ(withoutSignatures("HTTP 403 Forbidden"), "HTTP 403 Forbidden");
    CHECK_EQ(withoutSignatures("https://cdn.example/a.mp4?token=x.y~z&e=1"), "https://cdn.example/a.mp4");
    CHECK_EQ(withoutSignatures("https://cdn.example/a.mp4?token=x: HTTP 403"), "https://cdn.example/a.mp4 HTTP 403");
    CHECK_EQ(withoutSignatures("\"https://cdn.example/a.mp4?t=1\" and <https://cdn.example/b.mp4?t=2>\nend"),
             "\"https://cdn.example/a.mp4\" and <https://cdn.example/b.mp4>\nend");
    CHECK_EQ(withoutSignatures("GET /a.mp4?token=x?y failed"), "GET /a.mp4 failed");
    CHECK_EQ(withoutSignatures("https://cdn.example/a.mp4?bare"), "https://cdn.example/a.mp4");
    CHECK_EQ(withoutSignatures("Is it there? No. ???? ?x=1"), "Is it there? No. ???? ?x=1");
    CHECK_EQ(withoutSignatures("a?"), "a?");
    CHECK_EQ(withoutSignatures(""), "");
}

TEST(lines) {
    PlaybackInfo info;
    CHECK(streamLine("7", info).starts_with("Stream open: track=7 codec=(nil) quality="));
    CHECK(streamLine("7", info).ends_with(" host=? file= urlLen=0"));
    info.streamUrl = "https://cdn.example/x/a.mp4?token=secret";
    CHECK(streamLine("7", info).ends_with(" host=cdn.example file=a.mp4 urlLen=40"));
    CHECK_EQ(sizeLine(1536), "Stream file size: 1536 bytes (~1.5 kB)");
    info.dashSegmentCount = 4;
    CHECK_EQ(assembledLine(info, 3 * 1024 * 1024), "DASH ready: 4 segments → 3145728 bytes (~3.0 MB)");
    CHECK_EQ(cutOffLine(29.96, 251), "Premature EOF: played 30.0s of 251s declared — track was truncated (preview clip or stream cut off)");
}
