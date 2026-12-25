// Streams and metadata: which qualities are asked for and in which order, what is remembered, what fails at once, and
// what the console says.

#include "ServiceHarness.h"
#include "common/Codec.h"
#include "common/tests/Check.h"
#include "tidal/StreamResolver.h"

using namespace jl;
using namespace jl::tidal;

namespace {

using Lines = std::vector<std::string>;
using Streamed = SharedOutcome<PlaybackInfo>;
using Fetched = SharedOutcome<Track>;
using Answers = std::map<std::string, HttpResponse>;

std::string direct(const std::string &quality) {
    return R"({"assetPresentation":"FULL","audioQuality":")" + quality + R"(","bitDepth":16,"sampleRate":44100,"url":"https://cdn.example/)" +
           quality + "\"}";
}

std::string withManifest(const std::string &quality, const std::string &type, const std::string &manifest) {
    const Bytes bytes(manifest.begin(), manifest.end());
    return R"({"assetPresentation":"FULL","audioQuality":")" + quality + R"(","manifestMimeType":")" + type + R"(","manifest":")" +
           base64(bytes) + "\"}";
}

std::string encrypted(const std::string &quality) {
    return withManifest(quality, "application/vnd.tidal.bts", R"({"urls":["https://cdn.example/a"],"encryptionType":"OLD_AES"})");
}

/// `note` lies in a comment, to make the document as long as wanted.
std::string mpd(const std::string &note) {
    return "<?xml version=\"1.0\"?><!--" + note +
           "--><MPD><Period><AdaptationSet><Representation><SegmentTemplate timescale=\"44100\" "
           "media=\"https://cdn.example/$Number$.mp4\" startNumber=\"1\"><SegmentTimeline><S d=\"100\" r=\"2\"/></SegmentTimeline>"
           "</SegmentTemplate></Representation></AdaptationSet></Period></MPD>";
}

struct Harness : ServiceHarness {
    LogCapture log;
    std::shared_ptr<StreamCache> cache = std::make_shared<StreamCache>();
    std::optional<Failure> tokenFailure;
    int tokenChecks = 0;
    bool isTokenHeld = false;
    std::function<void(const std::optional<Failure> &)> heldToken;
    Quality preferred = Quality::HiResLossless;
    bool isDashEnabled = true;
    StreamResolver resolver{api, std::shared_ptr<Clock>(executor, &executor->clock()), cache,
                            StreamHost{.ensureValidToken =
                                           [this](const std::function<void(const std::optional<Failure> &)> &done) {
                                               ++tokenChecks;
                                               if (isTokenHeld) {
                                                   heldToken = done;
                                               } else {
                                                   done(tokenFailure);
                                               }
                                           },
                                       .preferredQuality = [this] { return preferred; },
                                       .isDashEnabled = [this] { return isDashEnabled; }}};

    explicit Harness(Answers answers = {}) { answerWith(std::move(answers)); }
    /// By quality or path; what is missing answers 403.
    void answerWith(Answers answers) {
        respond([answers = std::move(answers)](const std::string &url) {
            const std::string quality = queryValue(url, "audioquality");
            const auto it = answers.find(quality.empty() ? pathOf(url) : quality);
            return it == answers.end() ? refusal(403) : it->second;
        });
    }
    Streamed resolve(const std::string &trackId, Quality quality) {
        Streamed o;
        resolver.resolveStream(trackId, quality, o.done());
        answerAll();
        return o;
    }
    Fetched fetch(const std::string &trackId) {
        Fetched o;
        resolver.fetchTrack(trackId, o.done());
        answerAll();
        return o;
    }
    std::string asked() const {
        Lines out;
        for (const std::string &url : urls()) out.push_back(queryValue(url, "audioquality"));
        return text::join(out, " ");
    }
    Lines said() { return takeLog({"Trying", "Quality", "Resolved", "Track", "E ", "DASH MPD", "getMeta", "Seeded", "StreamResolver"}); }
};

std::string streamOf(const Streamed &o) { return o.value ? o.value->streamUrl.value_or("(none)") : "(no info)"; }

Shared<Track> track(std::string id, std::string title = "") {
    Track t;
    t.id = std::move(id);
    t.title = std::move(title);
    return std::make_shared<const Track>(std::move(t));
}

}

TEST(remembered) {
    Harness h({{"LOSSLESS", json(direct("LOSSLESS"))}, {"HIGH", json(direct("HIGH"))}});
    Streamed first;
    h.resolver.resolveStream("100", Quality::Lossless, first.done());
    CHECK_EQ(first.calls, 0);
    h.answerAll();
    CHECK(first.succeeded());
    CHECK_EQ(streamOf(first), "https://cdn.example/LOSSLESS");
    CHECK(h.said() == (Lines{"Trying quality LOSSLESS for track 100", "Resolved track 100 at Lossless (16-bit/44.1kHz)"}));

    Streamed again;
    h.resolver.resolveStream("100", Quality::Lossless, again.done());
    CHECK_EQ(again.calls, 1);   // inside the call
    CHECK_EQ(streamOf(again), "https://cdn.example/LOSSLESS");
    CHECK_EQ(h.tokenChecks, 1);
    CHECK_EQ(streamOf(h.resolve("100", Quality::High)), "https://cdn.example/HIGH");
    CHECK_EQ(h.asked(), "LOSSLESS HIGH");

    h.resolver.forgetStreams("100");
    h.resolve("100", Quality::Lossless);
    h.resolve("100", Quality::High);
    CHECK_EQ(h.asked(), "LOSSLESS HIGH LOSSLESS HIGH");
    CHECK(h.slotsBack());
}

TEST(preferredQuality) {
    Harness h({{"HIGH", json(direct("HIGH"))}});
    h.preferred = Quality::High;
    Streamed o;
    h.resolver.resolveStream("100", o.done());
    h.answerAll();
    CHECK(o.succeeded());
    h.resolve("100", Quality::High);
    CHECK_EQ(h.asked(), "HIGH");
}

TEST(lowerQualities) {
    Harness h({{"HIGH", json(direct("HIGH"))}});
    CHECK_EQ(streamOf(h.resolve("100", Quality::HiResLossless)), "https://cdn.example/HIGH");
    CHECK_EQ(h.asked(), "HI_RES_LOSSLESS LOSSLESS HIGH");
    CHECK(h.said() == (Lines{"Trying quality HI_RES_LOSSLESS for track 100",
                             "Quality HI_RES_LOSSLESS: API error 205 - Subscription required",
                             "Trying quality LOSSLESS for track 100", "Quality LOSSLESS: API error 205 - Subscription required",
                             "Trying quality HIGH for track 100", "Resolved track 100 at High (320kbps)"}));
    // Remembered as the quality asked for, not as the one it came at.
    h.resolve("100", Quality::HiResLossless);
    CHECK_EQ(h.sent(), 3u);
    h.resolve("100", Quality::High);
    CHECK_EQ(h.sent(), 4u);
    CHECK_EQ(h.tokenChecks, 2);
}

TEST(refusedEverywhere) {
    Harness h;
    const Streamed none = h.resolve("100", Quality::Lossless);
    CHECK(none.failedWith(ErrorCode::SubscriptionRequired));
    CHECK(none.value == nullptr);
    CHECK_EQ(h.asked(), "LOSSLESS HIGH LOW");
    h.resolve("100", Quality::Low);
    CHECK_EQ(h.sent(), 4u);   // a failure isn't remembered
}

TEST(otherFailureEndsIt) {
    Harness h({{"HI_RES_LOSSLESS", refusal(404)}});
    CHECK(h.resolve("100", Quality::HiResLossless).failedWith(ErrorCode::TrackNotFound));
    CHECK_EQ(h.sent(), 1u);
}

TEST(lessThanAskedFor) {
    Harness h({{"HI_RES_LOSSLESS", json(direct("HIGH"))}});
    CHECK(h.resolve("100", Quality::HiResLossless).succeeded());
    CHECK_EQ(h.sent(), 1u);
    CHECK(h.said() == (Lines{"Trying quality HI_RES_LOSSLESS for track 100",
                             "Resolved track 100 at High (320kbps) (HI_RES_LOSSLESS not available for this track)"}));
}

TEST(unplayableAnswers) {
    Harness h({{"HI_RES_LOSSLESS", json(encrypted("HI_RES_LOSSLESS"))}, {"LOSSLESS", json(R"({"assetPresentation":"FULL"})")},
               {"HIGH", json(direct("HIGH"))}});
    CHECK_EQ(streamOf(h.resolve("100", Quality::HiResLossless)), "https://cdn.example/HIGH");
    CHECK(h.said() == (Lines{"Trying quality HI_RES_LOSSLESS for track 100",
                             "Quality HI_RES_LOSSLESS is DRM-protected for track 100; falling back",
                             "Trying quality LOSSLESS for track 100",
                             "Quality LOSSLESS unavailable for track 100 (no direct URL and no DASH SegmentTemplate); falling back",
                             "Trying quality HIGH for track 100", "Resolved track 100 at High (320kbps)"}));

    h.answerWith({{"LOW", json(encrypted("LOW"))}});
    const Streamed drm = h.resolve("100", Quality::Low);
    CHECK(drm.failedWith(ErrorCode::DRMProtected));
    CHECK_EQ(drm.failure->message, "Track is DRM protected at all quality levels");

    h.answerWith({{"LOW", json(R"({"assetPresentation":"FULL"})")}});
    const Streamed empty = h.resolve("100", Quality::Low);
    CHECK(empty.failedWith(ErrorCode::StreamNotAvailable));
    CHECK_EQ(empty.failure->message, "No stream URL in response at any quality");
}

// A sample is no quality problem.
TEST(preview) {
    Harness h({{"LOSSLESS", json(R"({"assetPresentation":"PREVIEW","previewReason":"FULL_REQUIRES_PURCHASE",)"
                                 R"("audioQuality":"LOSSLESS","url":"https://cdn.example/sample"})")}});
    const Streamed o = h.resolve("100", Quality::Lossless);
    CHECK(o.failedWith(ErrorCode::PreviewOnly));
    CHECK_EQ(o.failure->message, "TIDAL returned a preview clip, not the full track (FULL_REQUIRES_PURCHASE)");
    CHECK_EQ(h.sent(), 1u);
    CHECK_EQ(h.said().back(), "Track 100: TIDAL returned a preview clip, not the full track (FULL_REQUIRES_PURCHASE)");
}

TEST(segmentedStream) {
    Harness h({{"LOSSLESS", json(withManifest("LOSSLESS", "application/dash+xml", mpd("")))}});
    const Streamed o = h.resolve("100", Quality::Lossless);
    CHECK(o.succeeded());
    CHECK(!o.value->streamUrl);
    CHECK_EQ(o.value->dashSegmentCount, 4);
    CHECK_EQ(o.value->dashMediaTemplate.value_or(""), "https://cdn.example/$Number$.mp4");
    CHECK(h.said() == (Lines{"Trying quality LOSSLESS for track 100",
                             "DASH MPD raw (len=" + std::to_string(mpd("").size()) + "):\n" + mpd(""),
                             "Resolved track 100 at Lossless (16-bit/44.1kHz)"}));
}

// The console gets 4096 UTF-16 units and never half a character.
TEST(longManifestInTheLog) {
    std::string note;
    for (int i = 0; i < 5000; ++i) note += "\u017e";
    Harness h({{"LOSSLESS", json(withManifest("LOSSLESS", "application/dash+xml", mpd(note)))}});
    h.resolve("100", Quality::Lossless);
    const Lines lines = h.said();
    CHECK_EQ(lines.size(), 3u);
    const std::string head = "<?xml version=\"1.0\"?><!--";
    CHECK_EQ(lines[1], "DASH MPD raw (len=" + std::to_string(mpd("").size() + 5000) + "):\n" + head +
                           note.substr(0, 2 * (4096 - head.size())));

    debugLoggingCacheRef() = false;
    h.resolver.forgetStreams("100");
    h.resolve("100", Quality::Lossless);
    CHECK(h.said() == Lines{"Resolved track 100 at Lossless (16-bit/44.1kHz)"});
}

// The addresses in it are signed. Their queries stay out, a "<?" is none.
TEST(signedManifestInTheLog) {
    const auto document = [](const std::string &query) {
        return "<?xml version=\"1.0\"?><MPD><Period><BaseURL>https://cdn.example/a.flac" + query +
               "</BaseURL><SegmentTemplate initialization=\"https://cdn.example/i.mp4" + query +
               "\" media=\"https://cdn.example/$Number$.mp4" + query + "\"/></Period></MPD>";
    };
    const std::string whole = document("?token=secret/a?b='secret' secret&amp;c=secret>secret");
    Harness h({{"LOSSLESS", json(withManifest("LOSSLESS", "application/dash+xml", whole))}});
    const Streamed o = h.resolve("100", Quality::Lossless);
    CHECK(streamOf(o).find("secret") != std::string::npos);
    const Lines lines = h.said();
    CHECK_EQ(lines.size(), 3u);
    CHECK_EQ(lines[1], "DASH MPD raw (len=" + std::to_string(whole.size()) + "):\n" + document("?..."));

    // One that breaks off.
    h.answerWith({{"LOSSLESS", json(withManifest("LOSSLESS", "application/dash+xml", "<MPD><BaseURL>https://cdn.example/a?token=secret"))}});
    h.resolver.forgetStreams("100");
    h.resolve("100", Quality::Lossless);
    const Lines broken = h.said();
    CHECK(std::ranges::count(broken, "DASH MPD raw (len=48):\n<MPD><BaseURL>https://cdn.example/a?...") == 1);
    for (const std::string &line : broken) CHECK(line.find("secret") == std::string::npos);
}

// A query ends where its text or attribute does, whatever characters it holds.
TEST(untidyQueriesInTheLog) {
    struct { std::string manifest, shown; } cases[] = {
        {"<MPD><BaseURL>https://h/a?x=\"&token=secret</BaseURL></MPD>", "<MPD><BaseURL>https://h/a?...</BaseURL></MPD>"},
        {"<MPD><BaseURL>https://h/a?>secret</BaseURL></MPD>", "<MPD><BaseURL>https://h/a?...</BaseURL></MPD>"},
        {"<S a='h?x=\"secret' b=\"h?y='secret\" c=\"1\"/>", "<S a='h?...' b=\"h?...\" c=\"1\"/>"},
        {"<S a=\"h?x=<secret\" c=\"1\"/><T/>", "<S a=\"h?...<T/>"},
        {"<S a=h?secret c=\"1\"/><T/>", "<S a=h?...<T/>"},
        {"<!-- don't? --><BaseURL>https://h/a?x='secret</BaseURL>", "<!-- don't?...</BaseURL>"},
        {"<S a=\"h?secret", "<S a=\"h?..."},
    };
    Harness h({});
    for (const auto &c : cases) {
        h.answerWith({{"LOSSLESS", json(withManifest("LOSSLESS", "application/dash+xml", c.manifest))}});
        h.resolver.forgetStreams("100");
        h.resolve("100", Quality::Lossless);
        const Lines lines = h.said();
        CHECK(std::ranges::count(lines, "DASH MPD raw (len=" + std::to_string(c.manifest.size()) + "):\n" + c.shown) == 1);
        for (const std::string &line : lines) CHECK(line.find("secret") == std::string::npos);
    }
}

TEST(segmentsTurnedOff) {
    Harness h({{"LOSSLESS", json(withManifest("LOSSLESS", "application/dash+xml", mpd("")))}, {"HIGH", json(direct("HIGH"))}});
    // Read before the request.
    Streamed o;
    h.isDashEnabled = false;
    h.resolver.resolveStream("100", Quality::Lossless, o.done());
    h.isDashEnabled = true;
    h.answerAll();
    CHECK_EQ(streamOf(o), "https://cdn.example/HIGH");
    CHECK(h.said() == (Lines{"Trying quality LOSSLESS for track 100",
                             "Quality LOSSLESS unavailable for track 100 (no direct URL and no DASH SegmentTemplate); falling back",
                             "Trying quality HIGH for track 100", "Resolved track 100 at High (320kbps)"}));
}

TEST(withdrawnTracks) {
    Harness h({{"LOSSLESS", json(direct("LOSSLESS"))}});
    Track blocked, early;
    blocked.id = "201";
    blocked.allowStreaming = false;
    early.id = "202";
    early.streamReady = false;
    h.resolver.seedTracks({std::make_shared<const Track>(blocked), std::make_shared<const Track>(early), track("203")});
    h.said();
    for (const char *id : {"201", "202"}) {
        Streamed o;
        h.resolver.resolveStream(id, Quality::Lossless, o.done());
        CHECK(o.failedWith(ErrorCode::StreamNotAvailable));   // inside the call
        CHECK_EQ(o.failure->message, "Track is not available for streaming");
    }
    CHECK_EQ(h.sent(), 0u);
    CHECK_EQ(h.tokenChecks, 0);
    CHECK(h.said() == (Lines{"Track 201 is not streamable (allowStreaming=0 streamReady=1)",
                             "Track 202 is not streamable (allowStreaming=1 streamReady=0)"}));
    CHECK(h.resolve("203", Quality::Lossless).succeeded());
}

TEST(noToken) {
    Harness h;
    h.tokenFailure = Failure{ErrorCode::TokenRefreshFailed, "Failed to refresh token"};
    const Streamed o = h.resolve("100", Quality::Lossless);
    CHECK(o.failedWith(ErrorCode::TokenRefreshFailed));
    CHECK_EQ(o.failure->message, "Failed to refresh token");
    const Fetched t = h.fetch("100");
    CHECK(t.failedWith(ErrorCode::TokenRefreshFailed));
    CHECK_EQ(h.sent(), 0u);
    CHECK(h.said() == (Lines{"getMetadataForTrackID: 100", "getMetadataForTrackID: token error: Failed to refresh token"}));
}

// A sign-in clears the streams: an answer that the previous session asked for is handed over, but not kept.
TEST(clearedMeanwhile) {
    Harness h({{"LOSSLESS", json(direct("LOSSLESS"))}});
    Streamed o;
    h.resolver.resolveStream("100", Quality::Lossless, o.done());
    h.settle();
    CHECK_EQ(h.sent(), 1u);
    h.cache->clear();
    h.answerAll();
    CHECK(o.succeeded());
    h.resolve("100", Quality::Lossless);
    CHECK_EQ(h.sent(), 2u);
}

// The same while the token is still being refreshed, before anything is asked.
TEST(clearedDuringTokenCheck) {
    Harness h({{"LOSSLESS", json(direct("LOSSLESS"))}});
    h.isTokenHeld = true;
    Streamed o;
    h.resolver.resolveStream("100", Quality::Lossless, o.done());
    h.answerAll();
    CHECK_EQ(h.tokenChecks, 1);
    CHECK_EQ(h.sent(), 0u);
    h.cache->clear();
    h.isTokenHeld = false;
    h.heldToken(std::nullopt);
    h.answerAll();
    CHECK(o.succeeded());
    CHECK_EQ(h.sent(), 1u);
    h.resolve("100", Quality::Lossless);
    CHECK_EQ(h.sent(), 2u);
    h.resolve("100", Quality::Lossless);   // that one is kept
    CHECK_EQ(h.sent(), 2u);
}

TEST(metadata) {
    Harness h({{"/v1/tracks/301", json(R"({"id":301,"title":"Tide","artist":{"id":9,"name":"Ondra"}})")},
               {"/v1/tracks/302", json(R"({"title":"No id"})")}});
    CHECK(h.resolver.cachedTrack("301") == nullptr);
    CHECK(h.resolver.cachedTrack("") == nullptr);
    CHECK_EQ(h.fetch("301").value->title, "Tide");
    CHECK_EQ(h.resolver.cachedTrack("301")->title, "Tide");
    Fetched again;
    h.resolver.fetchTrack("301", again.done());
    CHECK(again.succeeded());   // inside the call
    CHECK_EQ(h.sent(), 1u);
    CHECK(takeLog({"getMeta"}) ==
          (Lines{"getMetadataForTrackID: 301", "getMetadataForTrackID: token valid, fetching from API",
                 "getMetadataForTrackID: got JSON with 3 keys", "getMetadataForTrackID: parsed track - title=Tide, artist=Ondra",
                 "getMetadataForTrackID: 301", "getMetadataForTrackID: returning cached metadata"}));

    // An answer without an id is neither a track nor a failure.
    const Fetched none = h.fetch("302");
    CHECK_EQ(none.calls, 1);
    CHECK(none.value == nullptr);
    CHECK(!none.failure);
    CHECK(h.resolver.cachedTrack("302") == nullptr);
    CHECK(h.said() == (Lines{"getMetadataForTrackID: 302", "getMetadataForTrackID: token valid, fetching from API",
                             "getMetadataForTrackID: got JSON with 1 keys",
                             "getMetadataForTrackID: parsed track - title=(nil), artist=(nil)"}));

    CHECK(h.fetch("303").failedWith(ErrorCode::SubscriptionRequired));
    CHECK_EQ(h.said().back(), "getMetadataForTrackID: API error: Subscription required");
    CHECK(h.slotsBack());
}

TEST(seeds) {
    Harness h;
    h.resolver.seedTracks({});
    h.resolver.seedTracks({track("401", "A"), track("402", "B")});
    h.resolver.seedTracks({track("401", "Other")});
    CHECK_EQ(h.resolver.cachedTrack("401")->title, "A");   // never over what is there
    CHECK_EQ(h.resolver.cachedTrack("402")->title, "B");
    CHECK(h.said() == (Lines{"Seeded metadata cache with 2 track(s), now 2", "Seeded metadata cache with 1 track(s), now 2"}));
}

TEST(shutdown) {
    Harness h({{"LOSSLESS", json(direct("LOSSLESS"))}});
    h.resolve("100", Quality::Lossless);
    h.resolver.seedTracks({track("701")});
    h.said();
    h.resolver.shutdown();
    CHECK(h.said() == Lines{"StreamResolver shutdown"});
    CHECK(h.resolver.cachedTrack("701") == nullptr);
    h.resolve("100", Quality::Lossless);
    h.resolve("100", Quality::Lossless);
    CHECK_EQ(h.sent(), 3u);
}
