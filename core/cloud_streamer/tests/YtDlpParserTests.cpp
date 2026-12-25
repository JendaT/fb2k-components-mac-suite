#include "cloud_streamer/YtDlpParser.h"
#include <stdexcept>
#include "common/tests/Check.h"

using namespace jl::cloud_streamer;

template <class F> static bool raises(F body) {
    try { body(); } catch (const std::invalid_argument&) { return true; }
    return false;
}

// Metadata: full JSON maps every field
TEST(metaFull) {
    const char* json = R"({
        "title": "My Track",
        "uploader": "uploader1",
        "artist": "The Artist",
        "album": "The Album",
        "description": "a comment",
        "duration": 123.5,
        "thumbnail": "https://img.example/t.jpg",
        "upload_date": "20240115",
        "tags": ["House", "Techno"],
        "webpage_url": "https://soundcloud.com/uploader1/my-track"
    })";
    auto info = YtDlpParser::parseMetadataJSON(json, "soundcloud://uploader1/my-track");
    CHECK(info.has_value());
    CHECK_EQ(info->title, "My Track");
    CHECK_EQ(info->uploader, "uploader1");
    CHECK_EQ(info->artist, "The Artist");
    CHECK_EQ(info->album, "The Album");
    CHECK_EQ(info->description, "a comment");
    CHECK(info->duration == 123.5);
    CHECK_EQ(info->thumbnailURL, "https://img.example/t.jpg");
    CHECK_EQ(info->uploadDate, "20240115");
    CHECK(info->tags.size() == 2);
    CHECK_EQ(info->webURL, "https://soundcloud.com/uploader1/my-track");
    CHECK_EQ(info->internalURL, "soundcloud://uploader1/my-track");
    CHECK(info->service == CloudService::SoundCloud);  // service from original URL
}

// Metadata: artist falls back to uploader
TEST(metaArtistFallback) {
    auto info = YtDlpParser::parseMetadataJSON(
        R"({"title": "T", "uploader": "up"})", "soundcloud://up/t");
    CHECK(info.has_value());
    CHECK_EQ(info->artist, "up");  // artist falls back to uploader
}

// Metadata: stream format selection prefers format_id "http"
TEST(metaFormatHttp) {
    const char* json = R"({
        "title": "T",
        "formats": [
            {"format_id": "hls", "url": "https://cdn.example/hls.m3u8"},
            {"format_id": "http", "url": "https://cdn.example/direct.mp3"},
            {"format_id": "other", "url": "https://cdn.example/other"}
        ]
    })";
    auto info = YtDlpParser::parseMetadataJSON(json, "soundcloud://u/t");
    CHECK(info.has_value());
    CHECK_EQ(info->streamURL, "https://cdn.example/direct.mp3");
}

// Metadata: falls back to first format with a URL
TEST(metaFormatFirst) {
    const char* json = R"({
        "title": "T",
        "formats": [
            {"format_id": "hls"},
            {"format_id": "hls-1", "url": "https://cdn.example/hls.m3u8"}
        ]
    })";
    auto info = YtDlpParser::parseMetadataJSON(json, "soundcloud://u/t");
    CHECK(info.has_value());
    CHECK_EQ(info->streamURL, "https://cdn.example/hls.m3u8");  // first format with URL
}

// Metadata: top-level url fallback when no formats
TEST(metaUrlFallback) {
    auto info = YtDlpParser::parseMetadataJSON(
        R"({"title": "T", "url": "https://cdn.example/plain"})", "soundcloud://u/t");
    CHECK(info.has_value());
    CHECK_EQ(info->streamURL, "https://cdn.example/plain");
}

// Metadata: chapters parsed, untitled chapters dropped
TEST(metaChapters) {
    const char* json = R"({
        "title": "Mix",
        "chapters": [
            {"title": "Song A", "start_time": 0, "end_time": 90, "artist": "Artist A"},
            {"start_time": 90, "end_time": 180},
            {"title": "Song B", "start_time": 180}
        ]
    })";
    auto info = YtDlpParser::parseMetadataJSON(json, "mixcloud://u/t");
    CHECK(info.has_value());
    CHECK(info->chapters.size() == 2);
    CHECK_EQ(info->chapters[0].title, "Song A");
    CHECK_EQ(info->chapters[0].artist, "Artist A");
    CHECK(info->chapters[0].endTime == 90.0);
    CHECK(info->chapters[1].startTime == 180.0);
}

// Metadata: malformed input rejected
TEST(metaMalformed) {
    CHECK(!YtDlpParser::parseMetadataJSON("not json", "u").has_value());
    CHECK(!YtDlpParser::parseMetadataJSON("[1,2,3]", "u").has_value());
    CHECK(!YtDlpParser::parseMetadataJSON("", "u").has_value());
}

// Search: entries parsed, incomplete entries dropped
TEST(search) {
    const char* json = R"({
        "entries": [
            {"title": "Track 1", "uploader": "up1", "webpage_url": "https://soundcloud.com/up1/t1",
             "id": "111", "duration": 60},
            {"title": "", "webpage_url": "https://soundcloud.com/up/x"},
            {"title": "No URL"},
            {"title": "Track 2", "url": "https://api.example/t2"}
        ]
    })";
    auto entries = YtDlpParser::parseSearchJSON(json);
    CHECK(entries.size() == 2);
    CHECK_EQ(entries[0].title, "Track 1");
    CHECK_EQ(entries[0].uploader, "up1");
    CHECK_EQ(entries[0].webpageUrl, "https://soundcloud.com/up1/t1");
    CHECK_EQ(entries[0].trackId, "111");
    CHECK(entries[0].duration == 60.0);
    CHECK_EQ(entries[1].webpageUrl, "https://api.example/t2");
}

// Search: thumbnail preference order
TEST(searchThumbs) {
    const char* json = R"({
        "entries": [
            {"title": "A", "webpage_url": "https://x/a", "thumbnails": [
                {"id": "badge", "url": "https://img/badge"},
                {"id": "large", "url": "https://img/large"},
                {"id": "small", "url": "https://img/small"}
            ]},
            {"title": "B", "webpage_url": "https://x/b", "thumbnails": [
                {"id": "weird", "url": "https://img/weird"},
                {"id": "odd", "url": "https://img/odd"}
            ]},
            {"title": "C", "webpage_url": "https://x/c", "thumbnails": [
                {"id": "t67x67", "url": "https://img/67"},
                {"id": "large", "url": "https://img/large"}
            ]},
            {"title": "D", "webpage_url": "https://x/d", "thumbnails": [
                {"id": "badge", "url": "https://img/badge"},
                {"id": "small", "url": "https://img/small"},
                {"id": "t67x67", "url": "https://img/67"}
            ]},
            {"title": "E", "webpage_url": "https://x/e", "thumbnails": [
                {"id": "badge", "url": "https://img/badge"},
                {"id": "small", "url": "https://img/small"}
            ]}
        ]
    })";
    auto entries = YtDlpParser::parseSearchJSON(json);
    CHECK(entries.size() == 5);
    CHECK_EQ(entries[0].thumbnailUrl, "https://img/large");  // large preferred over badge/small
    CHECK_EQ(entries[2].thumbnailUrl, "https://img/large");  // and over t67x67
    CHECK_EQ(entries[3].thumbnailUrl, "https://img/67");
    CHECK_EQ(entries[4].thumbnailUrl, "https://img/small");
    CHECK_EQ(entries[1].thumbnailUrl, "https://img/weird");  // fallback to first with URL
}

// Search: malformed / missing entries
TEST(searchMalformed) {
    CHECK(YtDlpParser::parseSearchJSON("not json").empty());
    CHECK(YtDlpParser::parseSearchJSON(R"({"no_entries": true})").empty());  // no entries key -> empty
}

// Error classification
TEST(errors) {
    CHECK(YtDlpParser::parseErrorOutput("") == JLCloudError::None);
    CHECK(YtDlpParser::parseErrorOutput("ERROR: Video unavailable") == JLCloudError::TrackUnavailable);
    CHECK(YtDlpParser::parseErrorOutput("This video is not available in your country") ==
          JLCloudError::TrackUnavailable);  // 'not available' wins over 'country' (declared order)
    CHECK(YtDlpParser::parseErrorOutput("blocked in your country") == JLCloudError::GeoRestricted);
    CHECK(YtDlpParser::parseErrorOutput("HTTP Error 403: Forbidden") == JLCloudError::StreamExpired);
    CHECK(YtDlpParser::parseErrorOutput("Please login to continue") == JLCloudError::AuthRequired);
    CHECK(YtDlpParser::parseErrorOutput("ERROR: [soundcloud:search] too many zooz: Unable to download API "
                                        "page: HTTP Error 500") == JLCloudError::YtDlpFailed);  // words of the search text don't count
    CHECK(YtDlpParser::parseErrorOutput("rate limit exceeded") == JLCloudError::RateLimited);
    CHECK(YtDlpParser::parseErrorOutput("ERROR: [soundcloud:search] any region geo: Unable to download JSON "
                                        "metadata: HTTP Error 429: Too Many Requests") ==
          JLCloudError::RateLimited);  // 429 -> rate limited, whatever the search text says
    CHECK(YtDlpParser::parseErrorOutput("Requested format is not available") ==
          JLCloudError::FormatNotFound);
    CHECK(YtDlpParser::parseErrorOutput("ERROR: Unsupported URL: https://x") ==
          JLCloudError::UnsupportedURL);
    CHECK(YtDlpParser::parseErrorOutput("something inexplicable") == JLCloudError::YtDlpFailed);  // unknown -> generic failure
}

// YouTube: the chosen format, not the first; null fields; release year
TEST(youtubeMeta) {
    const char* json = R"({
        "id": "lYBUbBu4W08", "title": "Song", "uploader": "Channel", "artist": "Artist", "album": "Album",
        "duration": 214, "upload_date": "20180728", "release_date": null, "release_year": 1987,
        "chapters": null, "tags": null, "description": null,
        "thumbnail": "https://i.ytimg.com/vi_webp/lYBUbBu4W08/maxresdefault.webp",
        "webpage_url": "https://www.youtube.com/watch?v=lYBUbBu4W08",
        "format_id": "140", "url": "https://rr1.googlevideo.com/videoplayback?itag=140",
        "available_at": 1798109999,
        "formats": [
            {"format_id": "sb3", "url": "https://i.ytimg.com/sb/storyboard.jpg"},
            {"format_id": "140", "url": "https://rr1.googlevideo.com/videoplayback?itag=140"}
        ]
    })";
    auto info = YtDlpParser::parseMetadataJSON(json, "https://www.youtube.com/watch?v=lYBUbBu4W08");
    CHECK(info.has_value());  // parses with null fields
    CHECK(info->service == CloudService::YouTube);
    CHECK_EQ(info->streamURL, "https://rr1.googlevideo.com/videoplayback?itag=140");  // stream, not the storyboard
    CHECK(info->streamAvailableAt == 1798109999);  // when the link starts to work
    CHECK_EQ(info->artist, "Artist");
    CHECK_EQ(info->uploadDate, "1987");  // the year it came out, not the upload's
    CHECK(info->description.empty() && info->tags.empty() && info->chapters.empty());

    auto dated = YtDlpParser::parseMetadataJSON(
        R"({"title": "T", "upload_date": "20180728", "release_date": "19870727", "release_year": 1987})",
        "youtube://lYBUbBu4W08");
    CHECK_EQ(dated->uploadDate, "19870727");  // the full date when there is one
    auto video = YtDlpParser::parseMetadataJSON(
        R"({"title": "T", "uploader": "Channel", "artist": null, "upload_date": "20180728",
            "chapters": [{"title": "One", "start_time": 0.0, "end_time": 61.5, "artist": null},
                         {"title": "Two", "start_time": 61.5, "end_time": null}]})",
        "youtube://lYBUbBu4W08");
    CHECK_EQ(video->uploadDate, "20180728");  // an ordinary video keeps its upload date
    CHECK_EQ(video->artist, "Channel");  // and its channel is the artist
    CHECK(video->chapters.size() == 2 && video->chapters[1].startTime == 61.5);
    CHECK(video->streamURL.empty());  // no stream without a chosen format
    CHECK(video->streamAvailableAt == 0);  // and no time to wait for
}

// YouTube search rows: "url" is the web page, thumbnails have no id
TEST(youtubeSearch) {
    auto entries = YtDlpParser::parseSearchJSON(R"({"entries": [
        {"id": "SM4tQcUt_mQ", "url": "https://www.youtube.com/watch?v=SM4tQcUt_mQ", "title": "Roygbiv",
         "uploader": "Boards of Canada", "duration": 150, "webpage_url": null,
         "thumbnails": [{"url": "https://i.ytimg.com/vi/SM4tQcUt_mQ/hq720.jpg", "height": 202, "width": 360}]}]})");
    CHECK(entries.size() == 1);
    CHECK_EQ(entries[0].webpageUrl, "https://www.youtube.com/watch?v=SM4tQcUt_mQ");
    CHECK_EQ(entries[0].thumbnailUrl, "https://i.ytimg.com/vi/SM4tQcUt_mQ/hq720.jpg");
}

// YouTube errors: yt-dlp's real texts; an id's letters don't count
TEST(youtubeErrors) {
    CHECK(YtDlpParser::parseErrorOutput("ERROR: [youtube] aaaaaaaaaaa: This video is unavailable") ==
          JLCloudError::TrackUnavailable);
    CHECK(YtDlpParser::parseErrorOutput("ERROR: [youtube] aaaaaaaaaaa: Private video. Sign in if you've been "
                                        "granted access to this video") == JLCloudError::TrackUnavailable);
    CHECK(YtDlpParser::parseErrorOutput("ERROR: [youtube] aaaaaaaaaaa: Sign in to confirm your age. This video "
                                        "may be inappropriate for some users.") == JLCloudError::AuthRequired);
    CHECK(YtDlpParser::parseErrorOutput("ERROR: [youtube] aaaaaaaaaaa: Requested format is not available. Use "
                                        "--list-formats for a list of available formats") ==
          JLCloudError::FormatNotFound);  // live stream: no such format
    CHECK(YtDlpParser::parseErrorOutput("ERROR: [youtube] geo403login: something inexplicable") ==
          JLCloudError::YtDlpFailed);  // an id holding the words
}

// Values that are not quite as expected
TEST(oddValues) {
    const std::string address = "soundcloud://u/t";
    auto info = YtDlpParser::parseMetadataJSON(
        R"({"title": "A\u0000B", "artist": "\uFEFFC", "album": 5, "duration": true, "duration": 7, "tags": ["x", 1, null, "y"]})", address);
    CHECK_EQ(info->title, "A");  // a text ends at a NUL
    CHECK_EQ(info->artist, "C");  // a byte order mark in front is no part of it
    CHECK(info->album.empty());  // a number is no text
    CHECK(info->duration == 1.0);  // true is 1, and of two equal keys the first counts
    CHECK(info->tags.size() == 2 && info->tags[1] == "y");  // tags that are text
    CHECK(YtDlpParser::parseMetadataJSON("\xEF\xBB\xBF{\"title\": \"T\",}", address)->title == "T");  // a mark, and a comma at the end
    CHECK(YtDlpParser::parseMetadataJSON(std::string("{\"title\": \"T\"}\0more", 19), address)->title == "T");  // the output ends at a NUL
    CHECK(!YtDlpParser::parseMetadataJSON("{\"title\": \"\xff\"}", address).has_value());
    CHECK(YtDlpParser::parseSearchJSON("{\"entries\": [{\"title\": \"\xff\", \"url\": \"u\"}]}").empty());
    CHECK_EQ(YtDlpParser::parseMetadataJSON("{\"title\": \"\xA9 T\"}", address)->title, "\uFFFD T");  // a sign of Latin-1
    info = YtDlpParser::parseMetadataJSON(
        R"({"formats": [{"format_id": "http", "url": ""}, {"format_id": "http", "url": "\u0000x"}, {"format_id": "a", "url": "second"}],
            "url": "top"})", address);
    CHECK_EQ(info->streamURL, "top");  // an empty address is passed over, but one that begins with a NUL is taken and lost
    CHECK_EQ(YtDlpParser::parseMetadataJSON(R"({"release_year": 1e12})", "youtube://lYBUbBu4W08")->uploadDate, "2147483647");
    CHECK(YtDlpParser::parseMetadataJSON(R"({"release_year": -3, "upload_date": "d"})", "youtube://lYBUbBu4W08")->uploadDate == "d");
}

// Defect, kept as it is
TEST(defects) {
    CHECK(raises([] {
        YtDlpParser::parseMetadataJSON(R"({"title": "T", "formats": [{"format_id": 1}]})", "soundcloud://u/t");
    }));  // a format_id that is a number raises
    CHECK(raises([] {
        YtDlpParser::parseMetadataJSON(R"({"formats": [{"format_id": null, "url": "u"}]})", "soundcloud://u/t");
    }));  // and so does null
    CHECK(!raises([] {
        YtDlpParser::parseMetadataJSON(R"({"formats": [{"format_id": "http", "url": "u"}, {"format_id": 1}]})", "soundcloud://u/t");
    }));  // but not after the one that is taken
    CHECK(!raises([] {
        YtDlpParser::parseMetadataJSON(R"({"formats": [{"format_id": 1}]})", "youtube://lYBUbBu4W08");
    }));
}
