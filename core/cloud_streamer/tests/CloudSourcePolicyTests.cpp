//
//  CloudSourcePolicyTests.mm
//  foo_jl_cloud_streamer_mac
//
//  Unit tests for CloudSourcePolicy (provider identity, error and state
//  mapping, the resolve(query) decision, row mapping and metadata seeding).
//  Compiled standalone against Tests/FakeSDK; gating phase of Scripts/build.sh.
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

static bool isStatus(const CloudSearchStatus& s, jl_source_status status, const char* message,
                     const char* resolveMessage) {
    return s.status == status && s.message == message && s.resolveMessage == resolveMessage;
}

int main(void) {
    @autoreleasepool {

    // --- Identity ---
    {
        g_context = "identity-soundcloud";
        CloudSourceIdentity sc = identityFor(CloudService::SoundCloud);
        CHECK(std::strcmp(sc.name, "SoundCloud") == 0, "name");
        CHECK(sc.caps == (jl_cap_enter_only | jl_cap_resolve | jl_cap_settings), "enter only, resolve, settings");
        CHECK(sc.kinds == jl_kind_bit(jl_kind_track), "tracks, never the query kind");
        CHECK(sc.debounceMs == 0, "no debounce");
        CHECK(sc.searchDeadlineMs == 35000, "search deadline");
        CHECK(sc.resolveDeadlineMs == 0, "resolve deadline: host default");
        CHECK(naturalContext(CloudService::SoundCloud, jl_kind_track) == jl_context_list, "track plays as list");
        CHECK(naturalContext(CloudService::SoundCloud, jl_kind_query) == jl_context_list, "query plays as list");

        g_context = "identity-mixcloud";
        CloudSourceIdentity mc = identityFor(CloudService::Mixcloud);
        CHECK(std::strcmp(mc.name, "Mixcloud") == 0, "name");
        CHECK(mc.caps == jl_cap_resolve, "resolve only: never signed out, never needs setup");
        CHECK(mc.kinds == jl_kind_bit(jl_kind_mix), "mixes, never the query kind");
        CHECK(mc.debounceMs == 400, "debounce 400");
        CHECK(mc.searchDeadlineMs == 0 && mc.resolveDeadlineMs == 0, "host default deadlines");
        CHECK(naturalContext(CloudService::Mixcloud, jl_kind_mix) == jl_context_single, "mix plays alone");
        CHECK(naturalContext(CloudService::Mixcloud, jl_kind_query) == jl_context_list, "query plays as list");

        g_context = "identity-unknown";
        CloudSourceIdentity none = identityFor(CloudService::Unknown);
        CHECK(std::strcmp(none.name, "") == 0 && none.caps == 0 && none.kinds == 0, "empty identity");
    }

    // --- Own timeouts end before the host's deadlines ---
    {
        g_context = "timeouts";
        CHECK(searchTimeoutSeconds(CloudService::SoundCloud) == 28, "SoundCloud 28 s");
        CHECK(searchTimeoutSeconds(CloudService::Mixcloud) == 12, "Mixcloud 12 s");
        CHECK((searchTimeoutSeconds(CloudService::SoundCloud) + 5) * 1000u <
                  identityFor(CloudService::SoundCloud).searchDeadlineMs, "room for the version check");
        CHECK(kCloudProviderMaxResults == 50, "always asks for 50");
    }

    // --- Error mapping ---
    {
        for (CloudService s : {CloudService::SoundCloud, CloudService::Mixcloud}) {
            const std::string name = identityFor(s).name;
            const std::string busy = name + " is busy";
            const std::string offline = name + " is offline";
            g_context = "errors " + name;
            for (bool down : {false, true}) {
                CHECK(isStatus(mapSearchError(s, JLCloudError::None, down), jl_source_ok, "", ""), "none -> ok");
                CHECK(isStatus(mapSearchError(s, JLCloudError::SearchNoResults, down), jl_source_ok, "", ""),
                      "100 -> ok, 0 rows");
                CHECK(isStatus(mapSearchError(s, JLCloudError::Cancelled, down), jl_source_cancelled, "", ""),
                      "1 -> cancelled");
                CHECK(isStatus(mapSearchError(s, JLCloudError::SearchCancelled, down), jl_source_cancelled, "", ""),
                      "101 -> cancelled");
                CHECK(isStatus(mapSearchError(s, JLCloudError::Timeout, down), jl_source_timeout, "", ""),
                      "2 -> timeout");
                CHECK(isStatus(mapSearchError(s, JLCloudError::SearchTimeout, down), jl_source_timeout, "", ""),
                      "102 -> timeout");
                CHECK(isStatus(mapSearchError(s, JLCloudError::RateLimited, down), jl_source_rate_limited, "",
                               busy.c_str()), "24 -> rate limited");
                for (JLCloudError e : {JLCloudError::YtDlpNotFound, JLCloudError::YtDlpNotExecutable,
                                       JLCloudError::YtDlpInvalidPath}) {
                    CHECK(isStatus(mapSearchError(s, e, down), jl_source_failed, "yt-dlp isn't working",
                                   "yt-dlp isn't working"), "10/11/12 -> failed, short message");
                }
            }
            for (JLCloudError e : {JLCloudError::YtDlpFailed, JLCloudError::YtDlpParseError,
                                   JLCloudError::NetworkError, JLCloudError::TrackUnavailable}) {
                CHECK(isStatus(mapSearchError(s, e, false), jl_source_failed, "", ""), "other -> failed, host's words");
                CHECK(isStatus(mapSearchError(s, e, true), jl_source_offline, "", offline.c_str()),
                      "other, network down -> offline");
            }
        }
    }

    // --- State: setup, then offline, then ready ---
    {
        g_context = "state";
        for (bool down : {false, true}) {
            CloudSourceState missing = stateFor(CloudService::SoundCloud, false, down);
            CHECK(missing.state == jl_state_needs_setup, "SoundCloud without yt-dlp needs setup, online or not");
            CHECK_EQ(missing.reason, std::string("SoundCloud needs yt-dlp"), "reason");
        }
        CloudSourceState ready = stateFor(CloudService::SoundCloud, true, false);
        CHECK(ready.state == jl_state_ready && ready.reason.empty(), "SoundCloud with yt-dlp ready");
        CloudSourceState offline = stateFor(CloudService::SoundCloud, true, true);
        CHECK(offline.state == jl_state_offline && offline.reason.empty(), "SoundCloud offline, host's words");
        CHECK(stateFor(CloudService::Mixcloud, false, false).state == jl_state_ready, "Mixcloud never needs yt-dlp");
        CHECK(stateFor(CloudService::Mixcloud, false, true).state == jl_state_offline, "Mixcloud offline");
    }

    // --- Playable locations ---
    {
        g_context = "playable";
        CHECK(isPlayableRow("soundcloud://user/track"), "SoundCloud track");
        CHECK(isPlayableRow("mixcloud://dj/deep-mix"), "Mixcloud mix");
        CHECK(!isPlayableRow("soundcloud://user"), "profile");
        CHECK(!isPlayableRow("soundcloud://user/sets/best"), "SoundCloud playlist");
        CHECK(!isPlayableRow("mixcloud://dj/playlists/best"), "Mixcloud playlist");
        CHECK(!isPlayableRow("https://api-v2.soundcloud.com/tracks/1"), "API address");
        CHECK(!isPlayableRow("https://soundcloud.com/user/track"), "web address");
        CHECK(!isPlayableRow(""), "none");
    }

    // --- The message for refs that gave no track ---
    {
        g_context = "not-found";
        CHECK_EQ(notFoundMessage(CloudService::SoundCloud, 0), std::string(""), "none");
        CHECK_EQ(notFoundMessage(CloudService::SoundCloud, 1), std::string("1 track couldn't be found"), "one track");
        CHECK_EQ(notFoundMessage(CloudService::SoundCloud, 2), std::string("2 tracks couldn't be found"), "tracks");
        CHECK_EQ(notFoundMessage(CloudService::Mixcloud, 1), std::string("1 mix couldn't be found"), "one mix");
        CHECK_EQ(notFoundMessage(CloudService::Mixcloud, 3), std::string("3 mixes couldn't be found"), "mixes");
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
        CHECK(row.kind == jl_kind_track, "kind track");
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
        CHECK(mrow.kind == jl_kind_mix, "kind mix");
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
