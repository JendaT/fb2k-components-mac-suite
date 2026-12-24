//
//  URLUtilsTests.mm
//  foo_jl_cloud_streamer_mac
//
//  Unit tests for URLUtils (web/internal URL parsing, classification, and the
//  malformed-URL correction that strips an accidentally-embedded host).
//  Compiled standalone (Foundation only); gating phase of Scripts/build.sh.
//

#import <Foundation/Foundation.h>
#import "../src/Core/URLUtils.h"
#include "cloud_streamer/YouTubeLink.h"
#include "../src/Core/CoreNamespace.h"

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

int main(void) {
    @autoreleasepool {

    // --- SoundCloud web URL -> track ---
    {
        g_context = "soundcloud-web";
        ParsedCloudURL p = URLUtils::parseURL("https://soundcloud.com/artist/track-name");
        CHECK(p.service == CloudService::SoundCloud, "service SoundCloud");
        CHECK(p.type == JLCloudURLType::Track, "type Track");
        CHECK(p.username == "artist", "username");
        CHECK(p.slug == "track-name", "slug");
        CHECK(p.internalURL == "soundcloud://artist/track-name", "internal scheme built");
    }

    // --- Mixcloud web URL (with www + trailing slash) -> track ---
    {
        g_context = "mixcloud-web";
        ParsedCloudURL p = URLUtils::parseURL("https://www.mixcloud.com/dj/mix-set/");
        CHECK(p.service == CloudService::Mixcloud, "service Mixcloud");
        CHECK(p.type == JLCloudURLType::Track, "type Track (mixcloud DJ set)");
        CHECK(p.username == "dj", "username");
        CHECK(p.slug == "mix-set", "slug (trailing slash stripped)");
        CHECK(p.internalURL == "mixcloud://dj/mix-set", "internal scheme built");
    }

    // --- Malformed internal URL with embedded host is corrected ---
    {
        g_context = "malformed-correction";
        ParsedCloudURL p = URLUtils::parseURL("mixcloud://www.mixcloud.com/dj/mix");
        CHECK(p.username == "dj", "host stripped -> username");
        CHECK(p.slug == "mix", "host stripped -> slug");
        CHECK(p.internalURL == "mixcloud://dj/mix", "corrected internal URL");
    }

    // --- Scheme / web classification ---
    {
        g_context = "classification";
        CHECK(URLUtils::isInternalScheme("mixcloud://a/b"), "internal scheme true");
        CHECK(!URLUtils::isInternalScheme("https://soundcloud.com/a/b"), "web URL not internal");
        CHECK(URLUtils::isCloudWebURL("https://soundcloud.com/a/b"), "cloud web URL true");
        CHECK(!URLUtils::isCloudWebURL("https://example.com/a/b"), "foreign host false");
        CHECK(URLUtils::getService("mixcloud://a/b") == CloudService::Mixcloud, "getService scheme");
        CHECK(URLUtils::getService("https://example.com") == CloudService::Unknown, "getService unknown");
    }

    // --- Round-trip conversions ---
    {
        g_context = "round-trip";
        CHECK(URLUtils::webURLToInternalScheme("https://soundcloud.com/a/b") == "soundcloud://a/b",
              "web -> internal");
        CHECK(URLUtils::internalSchemeToWebURL("soundcloud://a/b") == "https://soundcloud.com/a/b",
              "internal -> web (soundcloud, no trailing slash)");
        CHECK(URLUtils::internalSchemeToWebURL("mixcloud://a/b") == "https://www.mixcloud.com/a/b/",
              "internal -> web (mixcloud, trailing slash)");
    }

    // --- Profile URL is not a playable type ---
    {
        g_context = "profile";
        ParsedCloudURL p = URLUtils::parseURL("https://soundcloud.com/just-a-user");
        CHECK(p.type == JLCloudURLType::Profile, "single path segment -> Profile");
        CHECK(!URLUtils::isPlayableType(p.type), "profile not playable");
        CHECK(URLUtils::isPlayableType(JLCloudURLType::Track), "track playable");
    }

    // --- YouTube: every kind of video link becomes youtube://<id> ---
    {
        g_context = "youtube-video";
        for (const char* url : {
                 "https://www.youtube.com/watch?v=-bC_dE3fGh4", "https://youtube.com/watch?v=-bC_dE3fGh4&t=90s",
                 "http://m.youtube.com/watch?feature=share&v=-bC_dE3fGh4",
                 "https://music.youtube.com/watch?v=-bC_dE3fGh4&list=RDAMVM123",
                 "https://www.youtube.com/watch?v=-bC_dE3fGh4&list=PL123&index=4",
                 "https://youtu.be/-bC_dE3fGh4?si=abc", "https://www.youtube.com/shorts/-bC_dE3fGh4",
                 "https://www.youtube.com/live/-bC_dE3fGh4?feature=share",
                 "https://www.youtube-nocookie.com/embed/-bC_dE3fGh4", "youtube://-bC_dE3fGh4"}) {
            ParsedCloudURL p = URLUtils::parseURL(url);
            CHECK(p.service == CloudService::YouTube && p.type == JLCloudURLType::Track, url);
            CHECK(p.internalURL == "youtube://-bC_dE3fGh4", url);
        }
        CHECK(URLUtils::isInternalScheme("youtube://-bC_dE3fGh4"), "internal scheme");
        CHECK(URLUtils::isCloudWebURL("https://youtu.be/-bC_dE3fGh4"), "web URL");
        CHECK(URLUtils::getService("youtube://-bC_dE3fGh4") == CloudService::YouTube, "service from the scheme");
        CHECK(URLUtils::getService("https://music.youtube.com/x") == CloudService::YouTube, "service from the host");
        CHECK(URLUtils::internalSchemeToWebURL("youtube://-bC_dE3fGh4") ==
                  "https://www.youtube.com/watch?v=-bC_dE3fGh4", "internal -> web, id unchanged");
        CHECK(std::string(URLUtils::serviceName(CloudService::YouTube)) == "YouTube", "name");
    }

    // --- YouTube: nothing else is a video ---
    {
        g_context = "youtube-other";
        CHECK(URLUtils::parseURL("https://www.youtube.com/playlist?list=PL123").type == JLCloudURLType::Playlist,
              "playlist");
        CHECK(URLUtils::parseURL("https://www.youtube.com/@someone").type == JLCloudURLType::Profile, "handle");
        CHECK(URLUtils::parseURL("https://www.youtube.com/channel/UC123").type == JLCloudURLType::Profile, "channel");
        for (const char* url : {"https://www.youtube.com/", "https://www.youtube.com/watch",
                                "https://www.youtube.com/watch?v=short", "https://www.youtube.com/watch?v=abc%20def%22hi",
                                "https://www.youtube.com/embed/videoseries?list=PL1",
                                "https://www.youtube.com/embed/live_stream?channel=UC1",
                                "https://youtu.be/-bC_dE3fGh4/more", "https://www.youtube.com/results?search_query=x",
                                "youtube://", "youtube://-bC_dE3fGh4&x=1", "https://notyoutube.com/watch?v=-bC_dE3fGh4"}) {
            CHECK(!URLUtils::isPlayableType(URLUtils::parseURL(url).type), url);
            CHECK(URLUtils::internalSchemeToWebURL(url).empty(), url);
        }
    }

    // --- YouTube: a link's own expiry ---
    {
        g_context = "youtube-link";
        const std::string link = "https://rr1.googlevideo.com/videoplayback?expire=1000000&ei=x&clen=5";
        CHECK(youTubeLinkTTL(link, 1000000 - 21600) == 21300, "until five minutes before the end");
        CHECK(youTubeLinkTTL(link, 1000000 - 100) == 0, "nearly over");
        CHECK(youTubeLinkTTL(link, 2000000) == 0, "over");
        CHECK(youTubeLinkTTL("https://x/videoplayback?a=1&expire=1000000", 1000000 - 1000) == 700, "anywhere in it");
        CHECK(youTubeLinkTTL("https://x/videoplayback?noexpire=5", 0) == 3600, "an hour when it doesn't say");
        CHECK(youTubeLinkWait(1005.0, 1000.0) == 5.0, "waits until the link works");
        CHECK(youTubeLinkWait(1000.0, 1005.0) == 0.0 && youTubeLinkWait(0.0, 1000.0) == 0.0, "no wait when it does");
        CHECK(youTubeLinkWait(9000.0, 1000.0) == 30.0, "a wrong clock can't hold playback for long");
    }

    printf("\n%s: %d checks, %d failures\n",
           g_failures == 0 ? "PASS" : "FAIL", g_checks, g_failures);
    }
    return g_failures == 0 ? 0 : 1;
}
