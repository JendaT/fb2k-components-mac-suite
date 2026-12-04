#include "TestHarness.h"
#include "../src/Core/LabelCore.h"

using namespace bclabel;

int main() {
    g_context = "host";
    CHECK(hostOf("https://Some-Label.bandcamp.com") == "some-label.bandcamp.com", "lower case");
    CHECK(hostOf("https://x.example/album/a?b=c") == "x.example", "path and query dropped");
    CHECK(hostOf("HTTPS://x.example") == "x.example", "scheme in any case");
    CHECK(hostOf("http://x.example").empty() && hostOf("x.example").empty() && hostOf("").empty(), "https only");
    CHECK(hostOf("https://x.example:8443/").empty() && hostOf("https://u@x.example").empty(), "port and user info");
    CHECK(hostOf("https://").empty() && hostOf("https:///a").empty() && hostOf("https://.x.example").empty(), "empty host");
    CHECK(hostOf("https://x y.example").empty() && hostOf("https://x_y.example").empty(), "odd characters");
    CHECK(hostOf("https://" + std::string(254, 'a')).empty(), "too long");

    g_context = "expiry";
    const double day = 24 * 60 * 60;
    CHECK(answerValid(1000, 1000) && answerValid(1000, 1000 + 89 * day), "fresh");
    CHECK(!answerValid(1000, 1000 + 90 * day) && !answerValid(1000, 1000 + 200 * day), "ninety days is over");
    CHECK(answerValid(1000, 1000 + 90 * day - 1), "just before");
    CHECK(!answerValid(2000, 1000), "stamped in the future");

    g_context = "keep";
    CHECK(keepAnswer(Answer::Label) && keepAnswer(Answer::NotLabel) && keepAnswer(Answer::NotFound), "answers are kept");
    CHECK(!keepAnswer(Answer::Unreadable), "failures are not");

    g_context = "publish";
    CHECK(!publishDue(0) && !publishDue(9) && publishDue(10) && publishDue(11), "every ten");

    TEST_MAIN_END();
}
