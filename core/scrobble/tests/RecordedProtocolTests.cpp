//
//  RecordedProtocolTests.cpp
//  foo_jl_scrobble_mac
//
//  Compares requests and parsed replies with results recorded earlier.
//  lastfm_replies.txt: name and body. lastfm_parsed.txt: see ReplyLines.h.
//  lastfm_requests.txt: kind, input, "=", results.
//

#include "scrobble/LastFmRequest.h"

#include <algorithm>

#include "common/tests/Check.h"
#include "Fixtures.h"
#include "ReplyLines.h"

using namespace jl;
using namespace jl::scrobble;
using namespace reply_lines;

namespace {

Track trackFrom(const Fields& f, std::size_t at) {
    Track t;
    t.artist = f.at(at);
    t.title = f.at(at + 1);
    if (f.at(at + 2) != "-") t.album = f.at(at + 2);
    if (f.at(at + 3) != "-") t.albumArtist = f.at(at + 3);
    t.duration = num::parseInt(f.at(at + 4)).value();
    t.trackNumber = num::parseInt(f.at(at + 5)).value();
    t.timestamp = num::parseInt(f.at(at + 6)).value();
    return t;
}

}  // namespace

TEST(replies) {
    const std::vector<Fields> replies = fixtureLines("lastfm_replies.txt");
    const std::vector<Fields> expected = fixtureLines("lastfm_parsed.txt");
    CHECK_EQ(replies.size(), 89);
    CHECK_EQ(expected.size(), 945);
    std::size_t next = 0;
    for (const Fields& reply : replies) {
        Lines out;
        out.name = reply.at(0);
        describe(out, reply.at(1));
        for (const Fields& got : out.all) {
            const Fields want = next < expected.size() ? expected[next++] : Fields();
            if (same(want, got)) CHECK(true);
            else test::report(false, __FILE__, __LINE__, "got " + joined(got, "|") + ", expected " + joined(want, "|"));
        }
    }
    CHECK_EQ(next, expected.size());
}

TEST(requests) {
    const std::vector<Fields> lines = fixtureLines("lastfm_requests.txt");
    CHECK_EQ(lines.size(), 163);
    for (const Fields& f : lines) {
        const std::size_t equals = static_cast<std::size_t>(std::find(f.begin(), f.end(), "=") - f.begin());
        if (f[0] == "encode") {
            CHECK_EQ(LastFmRequest::encode(f.at(1)), f.back());
        } else if (f[0] == "ago") {
            RecentPlay play;
            const WallTime now{std::chrono::seconds(2000000000)};
            play.playedAt = now - (fromUnixSeconds(num::parseDouble(f.at(1)).value()) - WallTime{});
            CHECK_EQ(relativeTimeText(play, now), f.back());
        } else {
            std::vector<Track> tracks;
            for (std::size_t i = 1; i < equals; i += 7) tracks.push_back(trackFrom(f, i));
            LastFmRequest::Params p = f[0] == "scrobble" ? LastFmRequest::scrobble(tracks, "SK&1")
                                                         : LastFmRequest::nowPlaying(tracks.at(0), "SK&1");
            CHECK_EQ(LastFmRequest::signature(p, "mysecret"), f.at(equals + 1));
            // The order of the pairs was undefined; the recorded ones are sorted.
            const std::string body = LastFmRequest::formBody(p);
            std::vector<std::string> pairs;
            for (const std::string_view pair : text::split(body, "&")) pairs.emplace_back(pair);
            std::sort(pairs.begin(), pairs.end());
            CHECK_EQ(joined(pairs, "&"), f.at(equals + 2));
            p["api_key"] = "KEY123";
            p["format"] = "json";
            p["callback"] = "cb";
            CHECK_EQ(LastFmRequest::signature(p, "mysecret"), f.at(equals + 3));
        }
    }
}
