//
//  CloudSourcePolicyTests.mm
//  foo_jl_cloud_streamer_mac
//
//  Unit tests for CloudSourcePolicy (provider identity, error and state
//  mapping, the resolve(query) decision, row mapping and metadata seeding).
//  Compiled standalone (Foundation only); gating phase of Scripts/build.sh.
//

#import <Foundation/Foundation.h>
#include "../src/Core/CloudSourcePolicy.h"

#include <cstring>
#include <string>

using namespace cloud_streamer;

static int g_failures = 0;
static int g_checks = 0;
static std::string g_context;

#define CHECK(cond, what)                                                        \
    do {                                                                         \
        g_checks++;                                                              \
        if (!(cond)) {                                                           \
            g_failures++;                                                        \
            printf("FAIL [%s] %s\n", g_context.c_str(), what);                   \
        }                                                                        \
    } while (0)

#define CHECK_EQ(actual, expected, what)                                         \
    do {                                                                         \
        g_checks++;                                                              \
        if (!((actual) == (expected))) {                                         \
            g_failures++;                                                        \
            printf("FAIL [%s] %s\n  expected: %s\n  actual:   %s\n",             \
                   g_context.c_str(), what,                                      \
                   std::string(expected).c_str(), std::string(actual).c_str());  \
        }                                                                        \
    } while (0)

static bool isStatus(const CloudSearchStatus& s, cs_status status, const char* message, bool needsSetup) {
    return s.status == status && s.message == message && s.needsSetup == needsSetup;
}

int main(void) {
    @autoreleasepool {

    // --- Enum values match the jl_source_api.h v1 draft ---
    {
        g_context = "draft-values";
        CHECK(cs_kind_track == 0 && cs_kind_album == 1 && cs_kind_artist == 2 && cs_kind_playlist == 3 &&
              cs_kind_mix == 4 && cs_kind_query == 5, "kinds");
        CHECK(cs_kind_bit(cs_kind_mix) == 16u, "kind bit");
        CHECK(cs_cap_resolve == 1u && cs_cap_enter_only == 2u && cs_cap_query_syntax == 4u &&
              cs_cap_settings == 8u, "caps");
        CHECK(cs_state_ready == 0 && cs_state_signed_out == 1 && cs_state_offline == 2 &&
              cs_state_needs_setup == 3 && cs_state_loading == 4, "states");
        CHECK(cs_context_list == 0 && cs_context_single == 1, "contexts");
        CHECK(cs_status_ok == 0 && cs_status_cancelled == 1 && cs_status_failed == 2 &&
              cs_status_query_error == 3 && cs_status_signed_out == 4 && cs_status_offline == 5 &&
              cs_status_rate_limited == 6 && cs_status_timeout == 7, "statuses");
    }

    // --- Identity ---
    {
        g_context = "identity-soundcloud";
        CloudSourceIdentity sc = identityFor(CloudService::SoundCloud);
        CHECK(std::strcmp(sc.name, "SoundCloud") == 0, "name");
        CHECK(sc.caps == (cs_cap_enter_only | cs_cap_resolve), "enter only, resolve");
        CHECK(sc.kinds == (cs_kind_bit(cs_kind_track) | cs_kind_bit(cs_kind_query)), "track and query");
        CHECK(sc.debounceMs == 0, "no debounce");
        CHECK(sc.searchDeadlineMs == 35000, "search deadline above yt-dlp's 30 s");
        CHECK(sc.resolveDeadlineMs == 0, "resolve deadline: host default");
        CHECK(naturalContext(CloudService::SoundCloud, cs_kind_track) == cs_context_list, "track plays as list");
        CHECK(naturalContext(CloudService::SoundCloud, cs_kind_query) == cs_context_list, "query plays as list");

        g_context = "identity-mixcloud";
        CloudSourceIdentity mc = identityFor(CloudService::Mixcloud);
        CHECK(std::strcmp(mc.name, "Mixcloud") == 0, "name");
        CHECK(mc.caps == cs_cap_resolve, "resolve only");
        CHECK(mc.kinds == (cs_kind_bit(cs_kind_mix) | cs_kind_bit(cs_kind_query)), "mix and query");
        CHECK(mc.debounceMs == 400, "debounce 400");
        CHECK(mc.searchDeadlineMs == 0 && mc.resolveDeadlineMs == 0, "host default deadlines");
        CHECK(naturalContext(CloudService::Mixcloud, cs_kind_mix) == cs_context_single, "mix plays alone");
        CHECK(naturalContext(CloudService::Mixcloud, cs_kind_query) == cs_context_list, "query plays as list");

        g_context = "identity-unknown";
        CloudSourceIdentity none = identityFor(CloudService::Unknown);
        CHECK(std::strcmp(none.name, "") == 0 && none.caps == 0 && none.kinds == 0, "empty identity");
    }

    // --- Max results ---
    {
        g_context = "max-results";
        CHECK(providerMaxResults(0) == 1, "0 -> 1");
        CHECK(providerMaxResults(1) == 1, "1 -> 1");
        CHECK(providerMaxResults(10) == 10, "10 -> 10");
        CHECK(providerMaxResults(50) == 50, "50 -> 50");
        CHECK(providerMaxResults(51) == 50, "51 -> 50");
        CHECK(providerMaxResults(UINT32_MAX) == 50, "max -> 50");
    }

    // --- Error mapping ---
    {
        g_context = "errors-common";
        for (CloudService s : {CloudService::SoundCloud, CloudService::Mixcloud}) {
            CHECK(isStatus(mapSearchError(s, JLCloudError::SearchNoResults, false, "No results found"),
                           cs_status_ok, "", false), "100 -> ok, 0 rows");
            CHECK(isStatus(mapSearchError(s, JLCloudError::None, false, ""), cs_status_ok, "", false),
                  "none -> ok");
            CHECK(isStatus(mapSearchError(s, JLCloudError::SearchCancelled, false, "Search cancelled"),
                           cs_status_cancelled, "", false), "101 -> cancelled");
            CHECK(isStatus(mapSearchError(s, JLCloudError::Cancelled, false, "x"), cs_status_cancelled, "", false),
                  "1 -> cancelled");
            CHECK(isStatus(mapSearchError(s, JLCloudError::SearchTimeout, false, "timed out"),
                           cs_status_timeout, "timed out", false), "102 -> timeout");
            CHECK(isStatus(mapSearchError(s, JLCloudError::Timeout, false, ""),
                           cs_status_timeout, "Timeout", false), "2 -> timeout, default message");
            CHECK(isStatus(mapSearchError(s, JLCloudError::RateLimited, false, "HTTP error: 429"),
                           cs_status_rate_limited, "HTTP error: 429", false), "24 -> rate limited");
            CHECK(isStatus(mapSearchError(s, JLCloudError::YtDlpFailed, false, "exit 1"),
                           cs_status_failed, "exit 1", false), "13 -> failed with message");
            CHECK(isStatus(mapSearchError(s, JLCloudError::YtDlpParseError, false, "bad json"),
                           cs_status_failed, "bad json", false), "other -> failed with message");
            CHECK(isStatus(mapSearchError(s, JLCloudError::TrackUnavailable, false, ""),
                           cs_status_failed, "Track unavailable", false), "other, no message -> default text");
        }

        g_context = "errors-setup";
        for (JLCloudError e : {JLCloudError::YtDlpNotFound, JLCloudError::YtDlpNotExecutable,
                               JLCloudError::YtDlpInvalidPath}) {
            CHECK(isStatus(mapSearchError(CloudService::SoundCloud, e, false, "yt-dlp not available"),
                           cs_status_failed, "SoundCloud needs yt-dlp", true), "10/11/12 -> failed, needs setup");
        }

        g_context = "errors-network";
        CHECK(isStatus(mapSearchError(CloudService::SoundCloud, JLCloudError::NetworkError, false, "no route"),
                       cs_status_offline, "no route", false), "SoundCloud 20 -> offline");
        CHECK(isStatus(mapSearchError(CloudService::Mixcloud, JLCloudError::NetworkError, true, "offline"),
                       cs_status_offline, "offline", false), "Mixcloud 20, network down -> offline");
        CHECK(isStatus(mapSearchError(CloudService::Mixcloud, JLCloudError::NetworkError, false, "HTTP error: 500"),
                       cs_status_failed, "HTTP error: 500", false), "Mixcloud 20 otherwise -> failed");
    }

    // --- State ---
    {
        g_context = "state";
        CloudSourceState missing = stateFor(CloudService::SoundCloud, false);
        CHECK(missing.state == cs_state_needs_setup, "SoundCloud without yt-dlp needs setup");
        CHECK_EQ(missing.reason, std::string("SoundCloud needs yt-dlp"), "reason");
        CloudSourceState ready = stateFor(CloudService::SoundCloud, true);
        CHECK(ready.state == cs_state_ready && ready.reason.empty(), "SoundCloud with yt-dlp ready");
        CHECK(stateFor(CloudService::Mixcloud, false).state == cs_state_ready, "Mixcloud never needs yt-dlp");
    }

    // --- resolve(query) decision ---
    {
        g_context = "resolve-query";
        CHECK(resolveQueryPlan("techno", "techno", "") == ResolveQueryPlan::Join, "running text joins");
        CHECK(resolveQueryPlan("techno", "techno", "techno") == ResolveQueryPlan::Join, "running wins over last");
        CHECK(resolveQueryPlan("techno", "house", "techno") == ResolveQueryPlan::ReturnLast, "last finished returned");
        CHECK(resolveQueryPlan("techno", "house", "dub") == ResolveQueryPlan::Run, "other text runs");
        CHECK(resolveQueryPlan("techno", "", "") == ResolveQueryPlan::Run, "nothing known runs");
        CHECK(resolveQueryPlan("", "", "") == ResolveQueryPlan::Run, "empty text never matches none");
        CHECK(resolveQueryPlan("Techno", "techno", "techno") == ResolveQueryPlan::Run, "case matters");
    }

    // --- Row mapping ---
    {
        g_context = "row-soundcloud";
        CloudRowInput in;
        in.trackId = "123";
        in.title = "Track";
        in.artist = "Uploader";
        in.webURL = "https://soundcloud.com/uploader/track";
        in.internalURL = "soundcloud://uploader/track";
        in.thumbnailURL = "https://i1.sndcdn.com/a.jpg";
        in.duration = 245.5;
        CloudEntityRow row = mapRow(CloudService::SoundCloud, in);
        CHECK(row.kind == cs_kind_track, "kind track");
        CHECK_EQ(row.id, std::string("123"), "id");
        CHECK_EQ(row.location, std::string("soundcloud://uploader/track"), "location is the internal URL");
        CHECK(row.subsong == 0, "subsong 0");
        CHECK_EQ(row.title, std::string("Track"), "title");
        CHECK_EQ(row.subtitle, std::string("Uploader"), "subtitle is the artist");
        CHECK(row.detail.empty() && row.isrc.empty() && row.badge.empty(), "detail, isrc, badge empty");
        CHECK(row.duration == 245.5, "duration");
        CHECK_EQ(row.artwork, std::string("https://i1.sndcdn.com/a.jpg"), "artwork");

        in.internalURL.clear();
        in.thumbnailURL.clear();
        row = mapRow(CloudService::SoundCloud, in);
        CHECK_EQ(row.location, std::string("https://soundcloud.com/uploader/track"), "web URL when no internal");
        CHECK(row.artwork.empty(), "no artwork");

        g_context = "row-mixcloud";
        CloudRowInput mix;
        mix.trackId = "dj/deep-mix";
        mix.title = "Deep Mix";
        mix.artist = "DJ";
        mix.webURL = "https://www.mixcloud.com/dj/deep-mix/";
        mix.internalURL = "mixcloud://dj/deep-mix";
        mix.duration = 3600;
        CloudEntityRow mrow = mapRow(CloudService::Mixcloud, mix);
        CHECK(mrow.kind == cs_kind_mix, "kind mix");
        CHECK_EQ(mrow.id, std::string("dj/deep-mix"), "id username/slug");
        CHECK_EQ(mrow.location, std::string("mixcloud://dj/deep-mix"), "location internal");
    }

    // --- Metadata seed ---
    {
        g_context = "seed";
        CloudRowInput mix;
        mix.title = "Deep Mix";
        mix.artist = "DJ";
        mix.webURL = "https://www.mixcloud.com/dj/deep-mix/";
        mix.internalURL = "mixcloud://dj/deep-mix";
        mix.thumbnailURL = "https://thumb";
        mix.duration = 3600;
        TrackInfo info = seedInfoFor(mix);
        CHECK_EQ(info.internalURL, std::string("mixcloud://dj/deep-mix"), "keyed by internal URL");
        CHECK_EQ(info.webURL, std::string("https://www.mixcloud.com/dj/deep-mix/"), "web URL");
        CHECK_EQ(info.title, std::string("Deep Mix"), "title");
        CHECK_EQ(info.artist, std::string("DJ"), "artist");
        CHECK(info.duration == 3600, "duration");
        CHECK_EQ(info.thumbnailURL, std::string("https://thumb"), "thumbnail");
        CHECK(info.service == CloudService::Mixcloud, "service from URL");

        CloudRowInput sc;
        sc.webURL = "https://soundcloud.com/a/b";
        TrackInfo scInfo = seedInfoFor(sc);
        CHECK_EQ(scInfo.internalURL, std::string("https://soundcloud.com/a/b"), "web URL key when no internal");
        CHECK(scInfo.service == CloudService::SoundCloud, "SoundCloud from web URL");

        TrackInfo empty = seedInfoFor(CloudRowInput{});
        CHECK(empty.internalURL.empty() && empty.service == CloudService::Unknown, "no location, no key");
    }

    printf("\n%s: %d checks, %d failures\n",
           g_failures == 0 ? "PASS" : "FAIL", g_checks, g_failures);
    }
    return g_failures == 0 ? 0 : 1;
}
