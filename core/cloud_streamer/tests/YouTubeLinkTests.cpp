#include "cloud_streamer/YouTubeLink.h"
#include "common/tests/Check.h"

using namespace jl::cloud_streamer;

// YouTube: a link's own expiry
TEST(youtubeLink) {
    const std::string link = "https://rr1.googlevideo.com/videoplayback?expire=1000000&ei=x&clen=5";
    CHECK(youTubeLinkTTL(link, 1000000 - 21600) == 21300);  // until five minutes before the end
    CHECK(youTubeLinkTTL(link, 1000000 - 100) == 0);  // nearly over
    CHECK(youTubeLinkTTL(link, 2000000) == 0);  // over
    CHECK(youTubeLinkTTL("https://x/videoplayback?a=1&expire=1000000", 1000000 - 1000) == 700);  // anywhere in it
    CHECK(youTubeLinkTTL("https://x/videoplayback?noexpire=5", 0) == 3600);  // an hour when it doesn't say
    CHECK(youTubeLinkWait(1005.0, 1000.0) == 5.0);  // waits until the link works
    CHECK(youTubeLinkWait(1000.0, 1005.0) == 0.0 && youTubeLinkWait(0.0, 1000.0) == 0.0);  // no wait when it does
    CHECK(youTubeLinkWait(9000.0, 1000.0) == 30.0);  // a wrong clock can't hold playback for long
}

TEST(kindOfFile) {
    CHECK(youTubeLinkIsWebM("https://x/videoplayback?mime=audio%2Fwebm&a=1"));
    CHECK(youTubeLinkIsWebM("https://x/videoplayback?a=1&mime=audio/webm"));
    CHECK(!youTubeLinkIsWebM("https://x/videoplayback?mime=audio%2Fmp4"));
    CHECK(!youTubeLinkIsWebM(""));
}

TEST(oddExpiry) {
    CHECK_EQ(youTubeLinkTTL("https://x/?expire=", 1000), 0);
    CHECK_EQ(youTubeLinkTTL("https://x/?expire=abc", 1000), 0);
    CHECK_EQ(youTubeLinkTTL("https://x/?expire=99999999999999999999", 1000), 24 * 3600);
    CHECK_EQ(youTubeLinkTTL("https://x/?a=1&expire=5000&expire=9000", 1000), 3700);
}
