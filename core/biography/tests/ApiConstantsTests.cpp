#include "biography/ApiConstants.h"
#include "biography/BiographySource.h"
#include "common/Collections.h"
#include "common/tests/Check.h"
using namespace jl;
using namespace jl::biography;

TEST(sourcesKeepTheirStoredNumbers) {
    CHECK_EQ(static_cast<int>(BiographySource::Unknown), 0);
    CHECK_EQ(static_cast<int>(BiographySource::LastFm), 1);
    CHECK_EQ(static_cast<int>(BiographySource::Wikipedia), 2);
    CHECK_EQ(static_cast<int>(BiographySource::AudioDb), 3);
    CHECK_EQ(static_cast<int>(BiographySource::FanartTv), 4);
    CHECK_EQ(static_cast<int>(BiographySource::Deezer), 5);
    CHECK_EQ(static_cast<int>(BiographySource::Cache), 6);
}

TEST(addresses) {
    CHECK_EQ(kLastFmApiBaseUrl, "https://ws.audioscrobbler.com/2.0/");
    CHECK_EQ(kMusicBrainzApiBaseUrl, "https://musicbrainz.org/ws/2/");
    CHECK_EQ(kWikidataApiUrl, "https://www.wikidata.org/w/api.php");
    CHECK_EQ(kCommonsApiUrl, "https://commons.wikimedia.org/w/api.php");
    CHECK_EQ(kDeezerApiBaseUrl, "https://api.deezer.com/");
    CHECK_EQ(kFanartTvApiBaseUrl, "https://webservice.fanart.tv/v3/music/");
    CHECK_EQ(kAudioDbApiBaseUrl, "https://www.theaudiodb.com/api/v1/json/");
}

TEST(limits) {
    CHECK_EQ(kDefaultRequestTimeout.count(), 30);
    CHECK_EQ(kImageDownloadTimeout.count(), 60);
    CHECK_EQ(kMaxDatabaseBytes, 104857600);
}

TEST(placeholders) {
    CHECK_EQ(kLastFmPlaceholderHash, "2a96cbd8b46e442fc41c2b86b821562f");
    CHECK_EQ(kDeezerPlaceholderHash, "d41d8cd98f00b204e9800998ecf8427e");
}

TEST(ratesOfTheServices) {
    struct Case { RateLimit rate; int burst; int msForOne; };
    for (const Case& c : {Case{kLastFmRate, 5, 1000}, Case{kMusicBrainzRate, 1, 1000}, Case{kAudioDbRate, 5, 2000},
                          Case{kWikipediaRate, 10, 500}, Case{kFanartTvRate, 5, 500}}) {
        WallTime now = fromUnixSeconds(1000);
        TokenBucket bucket(c.rate.perSecond, c.rate.burst, now);
        for (int i = 0; i < c.burst; ++i) CHECK(bucket.tryTake(now));
        CHECK(!bucket.tryTake(now));
        CHECK_EQ(bucket.waitFor(now).count(), c.msForOne);
        now += Millis(c.msForOne - 1);
        CHECK(!bucket.tryTake(now));
        now += Millis(1);
        CHECK(bucket.tryTake(now));
        CHECK(!bucket.tryTake(now));
    }
}
