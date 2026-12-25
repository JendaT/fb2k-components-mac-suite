#include "cloud_streamer/URLUtils.h"
#include "common/tests/Check.h"

using namespace jl::cloud_streamer;

// SoundCloud web URL -> track
TEST(soundcloudWeb) {
    ParsedCloudURL p = URLUtils::parseURL("https://soundcloud.com/artist/track-name");
    CHECK(p.service == CloudService::SoundCloud);  // service SoundCloud
    CHECK(p.type == JLCloudURLType::Track);  // type Track
    CHECK(p.username == "artist");  // username
    CHECK(p.slug == "track-name");  // slug
    CHECK(p.internalURL == "soundcloud://artist/track-name");  // internal scheme built
}

// Mixcloud web URL (with www + trailing slash) -> track
TEST(mixcloudWeb) {
    ParsedCloudURL p = URLUtils::parseURL("https://www.mixcloud.com/dj/mix-set/");
    CHECK(p.service == CloudService::Mixcloud);  // service Mixcloud
    CHECK(p.type == JLCloudURLType::Track);  // type Track (mixcloud DJ set)
    CHECK(p.username == "dj");  // username
    CHECK(p.slug == "mix-set");  // slug (trailing slash stripped)
    CHECK(p.internalURL == "mixcloud://dj/mix-set");  // internal scheme built
}

// Malformed internal URL with embedded host is corrected
TEST(malformedCorrection) {
    ParsedCloudURL p = URLUtils::parseURL("mixcloud://www.mixcloud.com/dj/mix");
    CHECK(p.username == "dj");  // host stripped -> username
    CHECK(p.slug == "mix");  // host stripped -> slug
    CHECK(p.internalURL == "mixcloud://dj/mix");  // corrected internal URL
}

// Scheme / web classification
TEST(classification) {
    CHECK(URLUtils::isInternalScheme("mixcloud://a/b"));  // internal scheme true
    CHECK(!URLUtils::isInternalScheme("https://soundcloud.com/a/b"));  // web URL not internal
    CHECK(URLUtils::isCloudWebURL("https://soundcloud.com/a/b"));  // cloud web URL true
    CHECK(!URLUtils::isCloudWebURL("https://example.com/a/b"));  // foreign host false
    CHECK(URLUtils::getService("mixcloud://a/b") == CloudService::Mixcloud);  // getService scheme
    CHECK(URLUtils::getService("https://example.com") == CloudService::Unknown);  // getService unknown
}

// Round-trip conversions
TEST(roundTrip) {
    CHECK(URLUtils::webURLToInternalScheme("https://soundcloud.com/a/b") == "soundcloud://a/b");  // web -> internal
    CHECK(URLUtils::internalSchemeToWebURL("soundcloud://a/b") == "https://soundcloud.com/a/b");  // internal -> web (soundcloud, no trailing slash)
    CHECK(URLUtils::internalSchemeToWebURL("mixcloud://a/b") == "https://www.mixcloud.com/a/b/");  // internal -> web (mixcloud, trailing slash)
}

// Profile URL is not a playable type
TEST(profile) {
    ParsedCloudURL p = URLUtils::parseURL("https://soundcloud.com/just-a-user");
    CHECK(p.type == JLCloudURLType::Profile);  // single path segment -> Profile
    CHECK(!URLUtils::isPlayableType(p.type));  // profile not playable
    CHECK(URLUtils::isPlayableType(JLCloudURLType::Track));  // track playable
}

// YouTube: every kind of video link becomes youtube://<id>
TEST(youtubeVideo) {
    for (const char* url : {
             "https://www.youtube.com/watch?v=-bC_dE3fGh4", "https://youtube.com/watch?v=-bC_dE3fGh4&t=90s",
             "http://m.youtube.com/watch?feature=share&v=-bC_dE3fGh4",
             "https://music.youtube.com/watch?v=-bC_dE3fGh4&list=RDAMVM123",
             "https://www.youtube.com/watch?v=-bC_dE3fGh4&list=PL123&index=4",
             "https://youtu.be/-bC_dE3fGh4?si=abc", "https://www.youtube.com/shorts/-bC_dE3fGh4",
             "https://www.youtube.com/live/-bC_dE3fGh4?feature=share",
             "https://www.youtube-nocookie.com/embed/-bC_dE3fGh4", "youtube://-bC_dE3fGh4"}) {
        ParsedCloudURL p = URLUtils::parseURL(url);
        CHECK(p.service == CloudService::YouTube && p.type == JLCloudURLType::Track);
        CHECK(p.internalURL == "youtube://-bC_dE3fGh4");
    }
    CHECK(URLUtils::isInternalScheme("youtube://-bC_dE3fGh4"));  // internal scheme
    CHECK(URLUtils::isCloudWebURL("https://youtu.be/-bC_dE3fGh4"));  // web URL
    CHECK(URLUtils::getService("youtube://-bC_dE3fGh4") == CloudService::YouTube);  // service from the scheme
    CHECK(URLUtils::getService("https://music.youtube.com/x") == CloudService::YouTube);  // service from the host
    CHECK(URLUtils::internalSchemeToWebURL("youtube://-bC_dE3fGh4") == "https://www.youtube.com/watch?v=-bC_dE3fGh4");  // internal -> web, id unchanged
    CHECK(std::string(URLUtils::serviceName(CloudService::YouTube)) == "YouTube");  // name
}

// YouTube: nothing else is a video
TEST(youtubeOther) {
    CHECK(URLUtils::parseURL("https://www.youtube.com/playlist?list=PL123").type == JLCloudURLType::Playlist);  // playlist
    CHECK(URLUtils::parseURL("https://www.youtube.com/@someone").type == JLCloudURLType::Profile);  // handle
    CHECK(URLUtils::parseURL("https://www.youtube.com/channel/UC123").type == JLCloudURLType::Profile);  // channel
    for (const char* url : {"https://www.youtube.com/", "https://www.youtube.com/watch",
                            "https://www.youtube.com/watch?v=short", "https://www.youtube.com/watch?v=abc%20def%22hi",
                            "https://www.youtube.com/embed/videoseries?list=PL1",
                            "https://www.youtube.com/embed/live_stream?channel=UC1",
                            "https://youtu.be/-bC_dE3fGh4/more", "https://www.youtube.com/results?search_query=x",
                            "youtube://", "youtube://-bC_dE3fGh4&x=1", "https://notyoutube.com/watch?v=-bC_dE3fGh4"}) {
        CHECK(!URLUtils::isPlayableType(URLUtils::parseURL(url).type));
        CHECK(URLUtils::internalSchemeToWebURL(url).empty());
    }
}

// Letters outside ASCII in a host. NSURL also turned rarer forms such as a mathematical "s" into ASCII.
TEST(foreignHosts) {
    CHECK_EQ(URLUtils::parseURL("https://soundcloud\u3002com/dj/set").internalURL, "soundcloud://dj/set");
    CHECK_EQ(URLUtils::parseURL("https://\uFF33\uFF4Fundcloud.com/dj/set").internalURL, "soundcloud://dj/set");  // full-width
    CHECK_EQ(URLUtils::parseURL("https://www.youtube\uFF0Dnocookie.com/embed/-bC_dE3fGh4").internalURL, "youtube://-bC_dE3fGh4");
    CHECK(!URLUtils::isCloudWebURL("https://soundcloud.com\uFF0Fdj/set"));  // a full-width slash ends no host
    CHECK(!URLUtils::isCloudWebURL("https://\U0001D5CCoundcloud.com/dj/set"));
    CHECK(!URLUtils::isCloudWebURL("https://\u0159soundcloud.com/dj/set"));
}

// Characters that nobody sees and that come along with a copied link; each result is what NSURL gave.
TEST(invisibleCharacters) {
    for (const char* url : {
             "\uFEFFhttps://soundcloud.com/dj/set", "https://soundcloud.com\u200B/dj/set", "https://\u200Bsoundcloud.com/dj/set",
             "https://soundcloud.com\u00AD/dj/set", "https://soundcloud.com\uFE0F/dj/set", "https://sound\u2060cloud.com/dj/set",
             "https://soundcloud.com\U000E0100/dj/set", "https://soundcloud.com\u200B:443/dj/set",
             "HTTPS://me@soundcloud.com\uFEFF/dj/set", "https://SoundCloud.com\u200B/dj/set"}) {
        CHECK_EQ(URLUtils::parseURL(url).internalURL, "soundcloud://dj/set");
        CHECK(URLUtils::isCloudWebURL(url) && URLUtils::getService(url) == CloudService::SoundCloud);
    }
    CHECK_EQ(URLUtils::parseURL("https://\u200Bwww.youtube.com/watch?v=-bC_dE3fGh4").internalURL, "youtube://-bC_dE3fGh4");
    CHECK_EQ(URLUtils::parseURL("https://soundcloud.com/dj/set\u200B").internalURL, "soundcloud://dj/set\u200B");  // kept in the path
    for (const char* url : {"\uFEFF\uFEFFhttps://soundcloud.com/dj/set", "https://soundcloud.com\u200E/dj/set",
                            "foo://soundcloud.com\u200B/dj/set", "https://sound%63loud.com\u200B/dj/set", "https://\u200B/dj/set"}) {
        CHECK(!URLUtils::isCloudWebURL(url));
    }
    CHECK_EQ(URLUtils::parseURL("soundcloud://\uFEFFdj/set").username, "dj");
    CHECK_EQ(URLUtils::decodeURLComponent("\uFEFF\uFEFFa"), "\uFEFFa");  // one mark
    CHECK_EQ(URLUtils::decodeURLComponent("\uFEFF%zz"), "\uFEFF%zz");  // given back as it was
}

// An escape and a raw byte that only together make a character: not UTF-8, so nothing is decoded
TEST(brokenText) {
    const std::string url = "soundcloud://dj/a%C5\xA1";
    CHECK_EQ(URLUtils::parseURL(url).internalURL, url);
    CHECK_EQ(URLUtils::decodeURLComponent("%41\xFF"), "%41\xFF");
}
