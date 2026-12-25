//
//  ProtocolSideBySideTests.mm
//  foo_jl_scrobble_mac
//
//  The Foundation request builder, parsers and models against those of the
//  core, on the recorded replies and on made-up ones.
//

#import <Foundation/Foundation.h>
#import "../src/LastFm/LastFmNSError.h"
#import "../src/LastFm/LastFmRequestBuilder.h"
#import "../src/LastFm/LastFmResponseParser.h"
#import "../src/LastFm/LastFmSession.h"
#import "../src/Core/RecentTrack.h"
#import "../src/Core/ScrobbleTrack.h"
#import "../src/Core/TopAlbum.h"

#include "scrobble/LastFmRequest.h"
#include "common/tests/Check.h"
#include "../../../core/scrobble/tests/Fixtures.h"
#include "../../../core/scrobble/tests/ReplyLines.h"

static std::string text(id s) {
    if (!s) return "-";
    if (![s isKindOfClass:[NSString class]]) return "!";
    return reply_lines::shown(std::string([s UTF8String] ?: ""));
}
static std::string link(NSURL *u) { return text(u.absoluteString); }
static std::string number(NSInteger v) { return std::to_string(v); }

static std::vector<Fields> describeOld(const std::string &name, NSData *body) {
    __block std::vector<Fields> all;
    void (^add)(const char *, Fields (^)(void)) = ^(const char *what, Fields (^values)(void)) {
        Fields line{name, what};
        @try {
            const Fields v = values();
            line.insert(line.end(), v.begin(), v.end());
        } @catch (NSException *) {
            line.push_back("!");
        }
        all.push_back(line);
    };
    // as LastFmClient does it
    NSError *jsonError = nil;
    NSDictionary *json = [NSJSONSerialization JSONObjectWithData:body options:0 error:&jsonError];
    if (jsonError || ![json isKindOfClass:[NSDictionary class]]) {
        add("reply", ^{ return Fields{jsonError ? "not json" : "not an object"}; });
        return all;
    }
    add("reply", ^{
        if (!json[@"error"]) return Fields{"answer"};
        const NSInteger code = [json[@"error"] integerValue];
        NSError *error = LastFmMakeError((jl::scrobble::LastFmErrorCode)code, json[@"message"] ?: @"Unknown error");
        return Fields{"error", number(error.code), text(error.localizedDescription)};
    });
    add("scrobble", ^{
        NSInteger accepted = -1, ignored = -1;
        [LastFmResponseParser scrobbleResponse:json accepted:&accepted ignored:&ignored];
        return Fields{number(accepted), number(ignored)};
    });
    add("nowplaying", ^{ return Fields{number([LastFmResponseParser nowPlayingConfirmedInResponse:json])}; });
    add("token", ^{ return Fields{text([LastFmResponseParser tokenFromResponse:json])}; });
    add("username", ^{ return Fields{text([LastFmResponseParser usernameFromUserInfoResponse:json])}; });
    add("userimage", ^{ return Fields{link([LastFmResponseParser userImageURLFromUserInfoResponse:json])}; });
    add("albumimage", ^{ return Fields{link([LastFmResponseParser albumImageURLFromAlbumInfoResponse:json])}; });
    add("trackinfo", ^{
        NSString *album = nil;
        NSURL *image = nil;
        [LastFmResponseParser trackInfoFromResponse:json albumName:&album imageURL:&image];
        return Fields{text(album), link(image)};
    });
    add("session", ^{
        LastFmSession *s = [LastFmSession sessionFromResponse:json];
        return s ? Fields{text(s.sessionKey), text(s.username), number(s.isSubscriber), number(s.isValid)} : Fields{"-"};
    });
    add("pages", ^{
        return Fields{number([LastFmResponseParser totalPagesFromRecentTracksResponse:json]),
                      number([LastFmResponseParser totalFromRecentTracksResponse:json])};
    });
    NSArray *dicts = [LastFmResponseParser recentTrackDictsFromResponse:json];
    add("actual", ^{ return Fields{number(dicts.count), number([LastFmResponseParser containsActualScrobbles:dicts])}; });
    for (NSDictionary *dict in dicts) {
        add("recent", ^{
            RecentTrack *t = [RecentTrack trackFromDictionary:dict];
            if (!t) return Fields{"-"};
            return Fields{text(t.name), text(t.artist), text(t.albumName), link(t.imageURL), link(t.lastfmURL),
                          t.scrobbleDate ? jl::num::fixed(t.scrobbleDate.timeIntervalSince1970, 1) : "-", number(t.isNowPlaying)};
        });
    }
    for (NSArray *k in @[@[@"topalbums", @"album", @NO], @[@"topartists", @"artist", @YES], @[@"toptracks", @"track", @NO]]) {
        @try {
            for (TopAlbum *a in [LastFmResponseParser topItemsFromResponse:json rootKey:k[0] itemKey:k[1] asArtists:[k[2] boolValue]]) {
                add([k[0] UTF8String], ^{
                    return Fields{text(a.name), text(a.artist), number(a.playcount), number(a.rank), link(a.imageURL),
                                  link(a.lastfmURL), text(a.mbid), text(a.albumName)};
                });
            }
        } @catch (NSException *) {
            all.push_back({name, "stopped"});
        }
    }
    return all;
}

static int g_stopped = 0;

static void compare(const std::string &name, const std::string &body) {
    @autoreleasepool {
        const std::vector<Fields> old = describeOld(name, [NSData dataWithBytes:body.data() length:body.size()]);
        reply_lines::Lines now;
        now.name = name;
        reply_lines::describe(now, body);
        for (const Fields &f : old) {
            // The old parser threw in the middle of a chart: nothing to compare.
            if (f[1] == "stopped") { g_stopped++; return; }
        }
        bool same = old.size() == now.all.size();
        for (std::size_t i = 0; same && i < old.size(); i++) same = reply_lines::same(old[i], now.all[i]);
        if (same) {
            CHECK(true);
            return;
        }
        for (std::size_t i = 0; i < std::min(old.size(), now.all.size()); i++) {
            if (reply_lines::same(old[i], now.all[i])) continue;
            jl::test::report(false, __FILE__, __LINE__, "old " + joined(old[i], "|") + ", core " + joined(now.all[i], "|") + ", in " + body);
            return;
        }
        jl::test::report(false, __FILE__, __LINE__, "another number of lines for " + body);
    }
}

struct Random {
    std::uint64_t x = 88172645463325252ull;
    std::size_t below(std::size_t n) { x ^= x << 13; x ^= x >> 7; x ^= x << 17; return static_cast<std::size_t>(x % n); }
    template <std::size_t N> std::string_view of(const std::string_view (&list)[N]) { return list[below(N)]; }
};

TEST(recorded_replies) {
    for (const auto &reply : fixtureLines("lastfm_replies.txt")) compare(reply.at(0), reply.at(1));
}

// Objects of the names that Last.fm uses, with values of every type
static std::string value(Random &r, int depth) {
    static constexpr std::string_view kKeys[] = {
        "scrobbles", "@attr", "accepted", "ignored", "nowplaying", "token", "session", "key", "name", "subscriber", "user", "image",
        "size", "#text", "recenttracks", "track", "totalPages", "total", "topalbums", "topartists", "toptracks", "album", "artist",
        "playcount", "rank", "url", "mbid", "title", "date", "uts", "error", "message"};
    static constexpr std::string_view kValues[] = {
        "null", "true", "false", "0", "1", "-3", "2.5", "1e3", "1e30", "18446744073709551615", "\"\"", "\"12\"", "\" 7x\"", "\"-4\"",
        "\"1751000000\"", "\"1751000000.25\"", "\"a\"", "\"large\"", "\"extralarge\"", "\"small\"", "\"https://img.example/a b.png\"",
        "\"https://img.example/2a96cbd8b46e442fc41c2b86b821562f.png\"", "\"http://[x\"", "\"\\u017e\"", "\"\\ufeff\"", "\"\\ufeffq\""};
    const std::size_t kind = depth <= 0 ? 2 : r.below(4);
    if (kind >= 2 && depth <= 3) return std::string(r.of(kValues));
    std::string out = kind == 0 ? "[" : "{";
    for (std::size_t n = r.below(5) + (depth > 3 ? 3 : 0); n > 0; n--) {
        if (kind != 0) out += "\"" + std::string(r.of(kKeys)) + "\":";
        out += value(r, depth - 1);
        if (n > 1) out += ",";
    }
    return out + (kind == 0 ? "]" : "}");
}

TEST(made_up_replies) {
    Random r;
    for (int i = 0; i < 20000; i++) compare("made up", value(r, 5));
    static constexpr std::string_view kShapes[] = {
        "{\"scrobbles\":{\"@attr\":{\"accepted\":%,\"ignored\":%}}}", "{\"session\":{\"name\":%,\"key\":%,\"subscriber\":%}}",
        "{\"user\":{\"name\":%,\"image\":[{\"size\":\"large\",\"#text\":%},{\"size\":\"extralarge\",\"#text\":%}]}}",
        "{\"recenttracks\":{\"track\":[{\"name\":\"n\",\"artist\":%,\"album\":%,\"url\":%,\"date\":{\"uts\":%}},{\"name\":%,\"@attr\":%}],\"@attr\":{\"totalPages\":%}}}",
        "{\"recenttracks\":{\"track\":{\"name\":\"n\",\"artist\":{\"#text\":%},\"image\":[{\"size\":\"large\",\"#text\":%},{\"size\":\"small\",\"#text\":%}],\"@attr\":{\"nowplaying\":%}}}}",
        "{\"topalbums\":{\"album\":[{\"name\":\"n\",\"artist\":%,\"playcount\":%,\"@attr\":{\"rank\":%},\"mbid\":%,\"album\":%,\"url\":%,\"image\":[{\"size\":\"medium\",\"#text\":%}]}]}}",
        "{\"topartists\":{\"artist\":[{\"name\":%,\"artist\":{\"name\":%},\"album\":{\"#text\":%}}]}}",
        "{\"track\":{\"album\":{\"title\":%,\"image\":%}}}", "{\"error\":%,\"message\":%}"};
    for (int i = 0; i < 40000; i++) {
        std::string body;
        for (const char c : r.of(kShapes)) body += c == '%' ? value(r, 1) : std::string(1, c);
        compare("shape", body);
    }
    std::printf("the old parser stopped in %d replies\n", g_stopped);
}

// What isn't JSON for one isn't for the other
TEST(damaged_replies) {
    Random r;
    const auto replies = fixtureLines("lastfm_replies.txt");
    for (int i = 0; i < 20000; i++) {
        std::string body = replies[r.below(replies.size())].at(1);
        for (std::size_t n = r.below(3) + 1; n > 0 && !body.empty(); n--) {
            const std::size_t at = r.below(body.size());
            if (static_cast<unsigned char>(body[at]) > 127) continue;
            if (r.below(2)) body.erase(at, 1);
            else body[at] = "{}[]\",:01e-. \\u"[r.below(15)];
        }
        compare("damaged", body);
    }
}

TEST(requests) {
    Random r;
    static constexpr std::string_view kTexts[] = {"", "a", "Vela Norn & Co", "50% \"x\"=+#", "\xC5\xBElu\xC5\xA5", "\xE4\xB8\xAD", "\xF0\x9F\x8E\xB5 /;?", "e\xCC\x81"};
    const auto dictionary = [](const jl::scrobble::LastFmRequest::Params &p) {
        NSMutableDictionary *d = [NSMutableDictionary dictionary];
        for (const auto &[key, value] : p) d[@(key.c_str())] = @(value.c_str());
        return d;
    };
    for (int i = 0; i < 2000; i++) {
        @autoreleasepool {
            NSMutableArray<ScrobbleTrack *> *old = [NSMutableArray array];
            std::vector<jl::scrobble::Track> now;
            for (std::size_t n = r.below(13) + 1; n > 0; n--) {
                jl::scrobble::Track t;
                t.artist = r.of(kTexts);
                t.title = r.of(kTexts);
                if (r.below(3)) t.album = r.of(kTexts);
                if (r.below(3)) t.albumArtist = r.of(kTexts);
                t.duration = static_cast<std::int64_t>(r.below(400)) - 5;
                t.trackNumber = static_cast<std::int64_t>(r.below(20)) - 2;
                t.timestamp = static_cast<std::int64_t>(r.below(2000000000));
                ScrobbleTrack *o = [[ScrobbleTrack alloc] initWithArtist:@(t.artist.c_str()) title:@(t.title.c_str()) duration:t.duration];
                o.album = t.album ? @(t.album->c_str()) : nil;
                o.albumArtist = t.albumArtist ? @(t.albumArtist->c_str()) : nil;
                o.trackNumber = t.trackNumber;
                o.timestamp = t.timestamp;
                CHECK_EQ(t.isValid(static_cast<std::int64_t>(time(nullptr))), static_cast<bool>(o.isValid));
                CHECK_EQ(t.deduplicationKey(), std::string(o.deduplicationKey.UTF8String));
                [old addObject:o];
                now.push_back(std::move(t));
            }
            const auto batch = jl::scrobble::LastFmRequest::scrobble(now, "key");
            NSDictionary *oldBatch = [LastFmRequestBuilder scrobbleParamsForTracks:old sessionKey:@"key"];
            CHECK([dictionary(batch) isEqual:oldBatch]);
            CHECK_EQ(jl::scrobble::LastFmRequest::signature(batch, "s"),
                     std::string([LastFmRequestBuilder signatureForParameters:oldBatch secret:@"s"].UTF8String));
            CHECK([dictionary(jl::scrobble::LastFmRequest::nowPlaying(now[0], "key"))
                isEqual:[LastFmRequestBuilder nowPlayingParamsForTrack:old[0] sessionKey:@"key"]]);
        }
    }
}
