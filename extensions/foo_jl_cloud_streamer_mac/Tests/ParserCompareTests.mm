#import <Foundation/Foundation.h>
#include "../src/Core/MixcloudParser.h"
#include "../src/Core/YtDlpParser.h"
#include "cloud_streamer/MixcloudParser.h"
#include "cloud_streamer/YtDlpParser.h"
#include "common/tests/Check.h"
#include <random>
#include <sstream>

// The parsers on Foundation and those in core, on the same input: documents of the right shape with odd values in any
// place, broken ones, and odd search texts.

namespace before = cloud_streamer;
namespace after = jl::cloud_streamer;

static std::mt19937 dice(20261225);
static int upTo(int n) { return (int)(dice() % (unsigned)n); }
template <class T> static const T& oneOf(const std::vector<T>& from) { return from[(size_t)upTo((int)from.size())]; }

static std::string value(int depth);
static std::string text() {
    return oneOf<std::string>({R"("")", R"("T")", R"("http")", R"("large")", R"("small")", R"("https://a.example/x?y=1&z")", R"("\u0000x")",
        R"("a\u0000b")", R"("\uFEFFm")", R"("\uFEFF")", R"("ř\n\"q\"")", "\"\xEF\xBB\xBFz\"", R"("\ud83c\udfb5")", R"("e\u0301")", R"("20240115")"});
}
static std::string number() {
    return oneOf<std::string>({"0", "1", "-3", "2015", "123.5", "1e3", "1e12", "-1e300", "3600.0001", "9223372036854775808", "0.1", "-0", "true", "false"});
}
static std::string odd(int depth) {
    switch (upTo(6)) {
        case 0: return "null";
        case 1: return number();
        case 2: return text();
        case 3: return "[]";
        case 4: return "{}";
        default: return depth > 0 ? value(depth - 1) : "null";
    }
}
static std::string value(int depth) { return upTo(2) ? "[" + odd(depth) + "," + odd(depth) + "]" : R"({"name":)" + odd(depth) + R"(,"url":)" + odd(depth) + "}"; }
// Mostly the wanted value, sometimes another one or none at all.
static std::string field(const char* key, const std::string& wanted) {
    const int n = upTo(24);
    if (n == 0) return "";
    return std::string("\"") + key + "\":" + (n == 1 ? odd(2) : n == 2 ? std::string("null") : wanted) + ",";
}
static std::string object(const std::string& fields) { return "{" + fields + (upTo(8) ? "\"z\":0" : "") + "}"; }
static std::string list(std::string (*item)()) {
    std::string out = "[";
    for (int i = upTo(5); i > 0; --i) out += (upTo(12) ? item() : odd(1)) + (i > 1 ? "," : "");
    return out + "]";
}

static std::string format() { return object(field("format_id", text()) + field("url", text())); }
static std::string thumbnail() { return object(field("id", oneOf<std::string>({R"("badge")", R"("large")", R"("t67x67")", R"("small")", R"("0")"})) + field("url", text())); }
static std::string chapter() { return object(field("title", text()) + field("artist", text()) + field("start_time", number()) + field("end_time", number())); }
static std::string metadata() {
    std::string fields;
    for (const char* key : {"title", "uploader", "artist", "album", "description", "thumbnail", "upload_date", "webpage_url", "release_date", "url"})
        if (upTo(3)) fields += field(key, text());
    for (const char* key : {"duration", "release_year", "available_at"}) if (upTo(3)) fields += field(key, number());
    return object(fields + field("tags", list(text)) + field("chapters", list(chapter)) + field("formats", list(format)));
}
static std::string entry() {
    return object(field("title", text()) + field("uploader", text()) + field("webpage_url", text()) + field("url", text()) + field("id", text())
                  + field("duration", number()) + field("thumbnails", list(thumbnail)));
}
static std::string edge() {
    return object(field("node", object(field("name", text()) + field("slug", text()) + field("audioLength", number())
        + field("owner", object(field("username", text()) + field("displayName", text()))) + field("picture", object(field("url", text()))))));
}
static std::string section() { return object(field("songName", text()) + field("artistName", text()) + field("startSeconds", number())); }
static std::string wrapped(const char* key, const std::string& inner) { return object(field(key, inner)); }
static std::string searchAnswer() {
    return object((upTo(30) ? "" : field("errors", "[]")) + field("data", wrapped("viewer", wrapped("search", wrapped("searchQuery", wrapped("cloudcasts", wrapped("edges", list(edge))))))));
}
static std::string tracklistAnswer() {
    return object((upTo(30) ? "" : field("errors", "[]")) + field("data", wrapped("cloudcastLookup",
        object(field("name", text()) + field("owner", wrapped("displayName", text())) + field("sections", list(section))))));
}
// Now and then a byte is changed, or the end is missing.
static std::string damaged(std::string s) {
    if (upTo(12) == 0 && !s.empty()) s[(size_t)upTo((int)s.size())] = oneOf<char>({'\0', '"', ',', '}', '\xff', ' ', '1', '\\'});
    if (upTo(40) == 0) s.resize((size_t)upTo((int)s.size() + 1));
    return s;
}

static std::string shown(const std::string& s) { return std::to_string(s.size()) + ":" + s + "|"; }
static std::string shown(double v) { char b[40]; std::snprintf(b, sizeof b, "%.17g|", v); return b; }
static std::string shown(const after::TrackInfo& i) {
    std::string out;
    for (const auto* s : {&i.internalURL, &i.webURL, &i.title, &i.artist, &i.album, &i.uploader, &i.description, &i.thumbnailURL, &i.uploadDate, &i.streamURL}) out += shown(*s);
    out += shown(i.duration) + shown(i.streamAvailableAt) + std::to_string((int)i.service) + "|";
    for (const auto& t : i.tags) out += shown(t);
    for (const auto& c : i.chapters) out += shown(c.title) + shown(c.artist) + shown(c.startTime) + shown(c.endTime);
    return out;
}
template <class Rows> static std::string shownSearch(const Rows& rows) {
    std::string out;
    for (const auto& r : rows) out += shown(r.title) + shown(r.uploader) + shown(r.webpageUrl) + shown(r.trackId) + shown(r.thumbnailUrl) + shown(r.duration);
    return out;
}
template <class Rows> static std::string shownMixes(const Rows& rows) {
    if (!rows) return "none";
    std::string out;
    for (const auto& r : *rows) out += shown(r.name) + shown(r.slug) + shown(r.username) + shown(r.displayName) + shown(r.thumbnailURL) + shown(r.duration);
    return out;
}
template <class R> static std::string shownTracklist(const R& r) {
    std::string out = (r.success ? "yes" : "no") + shown(r.errorMessage) + shown(r.cloudcastName) + shown(r.uploaderName);
    for (const auto& s : r.sections) out += shown(s.songName) + shown(s.artistName) + shown(s.startSeconds);
    return out;
}

static int raised = 0;
template <class F> static std::string outcome(F f) {
    @try {
        try { return f(); } catch (const std::invalid_argument&) { return "raises"; }
    } @catch (NSException*) { ++raised; return "raises"; }
}
template <class A, class B> static void same(const std::string& input, A old, B now) {
    @autoreleasepool {
        const std::string a = outcome(old), b = outcome(now);
        CHECK_EQ(b, a);
        if (a != b) std::printf("  input: %s\n", input.c_str());
    }
}
static NSData* dataOf(const std::string& s) { return [NSData dataWithBytes:s.data() length:s.size()]; }

TEST(ytDlp) {
    for (int i = 0; i < 40000; ++i) {
        const std::string json = damaged(metadata());
        const std::string address = oneOf<std::string>({"soundcloud://u/t", "youtube://lYBUbBu4W08", "mixcloud://u/t", "https://x.example"});
        same(json, [&] { const auto r = before::YtDlpParser::parseMetadataJSON(json, address); return r ? shown(*r) : "none"; },
             [&] { const auto r = after::YtDlpParser::parseMetadataJSON(json, address); return r ? shown(*r) : "none"; });
        const std::string rows = damaged(object(field("entries", list(entry))));
        same(rows, [&] { return shownSearch(before::YtDlpParser::parseSearchJSON(rows)); }, [&] { return shownSearch(after::YtDlpParser::parseSearchJSON(rows)); });
    }
    CHECK(raised > 100);
}

TEST(mixcloud) {
    raised = 0;
    for (int i = 0; i < 40000; ++i) {
        const std::string found = damaged(searchAnswer()), mix = damaged(tracklistAnswer());
        same(found, [&] { return shownMixes(before::MixcloudParser::parseSearchResponse(dataOf(found))); },
             [&] { return shownMixes(after::MixcloudParser::parseSearchResponse(found)); });
        same(mix, [&] { return shownTracklist(before::MixcloudParser::parseTracklistResponse(dataOf(mix))); },
             [&] { return shownTracklist(after::MixcloudParser::parseTracklistResponse(mix)); });
    }
    CHECK(raised > 100);
}

TEST(mixcloudQueries) {
    const std::vector<std::string> parts = {"a", "\"", "\\", "\u0301", "\u200D", "ř", " ", "&", "%", "+", "\xEF\xBB\xBF", "🎵", "\u0337", "\uFE0F", "é", "\n", "\u00AD", "~", "\r\n"};
    for (int i = 0; i < 40000; ++i) {
        std::string term;
        for (int n = upTo(7); n > 0; --n) term += oneOf(parts);
        if (upTo(50) == 0) term += '\0';
        if (upTo(50) == 0) term += "\xff";
        same(term, [&] { return before::MixcloudParser::buildSearchQuery(term, i); }, [&] { return after::MixcloudParser::buildSearchQuery(term, i); });
        same(term, [&] { return before::MixcloudParser::buildTracklistQuery(term, "s" + term); }, [&] { return after::MixcloudParser::buildTracklistQuery(term, "s" + term); });
    }
}

TEST(errorTexts) {
    const std::vector<std::string> parts = {"ERROR: ", "[youtube] ", "aaaaaaaaaaa: ", ":search] ", "HTTP Error 429", "403", "geo", "country", "login", "Sign in",
        "Requested format", "not available", "Private video", "rate limit", "too many", "Unsupported URL", "x "};
    for (int i = 0; i < 40000; ++i) {
        std::string s;
        for (int n = upTo(6); n > 0; --n) s += oneOf(parts);
        same(s, [&] { return std::to_string((int)before::YtDlpParser::parseErrorOutput(s)); }, [&] { return std::to_string((int)after::YtDlpParser::parseErrorOutput(s)); });
    }
}
