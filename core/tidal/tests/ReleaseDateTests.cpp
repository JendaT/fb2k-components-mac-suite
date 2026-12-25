#include "tidal/ReleaseDate.h"
#include "common/tests/Check.h"

using namespace jl;
using namespace jl::tidal;

static std::string day(std::string_view text) {
    const auto date = parseReleaseDate(text);
    return date ? iso8601(*date).substr(0, 10) : "none";
}

TEST(plainDate) {
    CHECK_EQ(day("2024-01-15"), "2024-01-15");
    CHECK_EQ(day("2024-02-29"), "2024-02-29");
    CHECK_EQ(day("2023-02-29"), "none");
    CHECK_EQ(day("2024-13-01"), "none");
    CHECK_EQ(day("2024-01"), "none");
    CHECK_EQ(day(""), "none");
}

// What a lenient NSDateFormatter takes besides.
TEST(separators) {
    CHECK_EQ(day("2024/01/15"), "2024-01-15");
    CHECK_EQ(day("2024 01.15"), "2024-01-15");
    CHECK_EQ(day(" 2024-1-5 "), "2024-01-05");
    CHECK_EQ(day("2024//01,-15"), "2024-01-15");  // a run that doesn't begin with "-"
    CHECK_EQ(day("2024--01-15"), "none");
    CHECK_EQ(day("2024-/01-15"), "none");
    CHECK_EQ(day("2024\xE2\x80\x8E-01-15"), "2024-01-15");  // a left-to-right mark
    CHECK_EQ(day("2024\xE2\x80\x8E" "01-15"), "none");
    CHECK_EQ(day("2024-01-15T00:00:00"), "none");
    CHECK_EQ(day("2024-01-15x"), "none");
}

TEST(fields) {
    CHECK(trackReleaseDate("2024-01-15T00:00:00.000+0000") == parseReleaseDate("2024-01-15"));
    CHECK(!albumReleaseDate("2024-01-15T00:00:00.000+0000"));
    CHECK(albumReleaseDate("2024-01-15") == parseReleaseDate("2024-01-15"));
    CHECK(!trackReleaseDate("2024-1-15"));  // shorter than ten characters
    CHECK(!albumReleaseDate("2024-1-15"));
}

TEST(years) {
    CHECK_EQ(calendarYear(*parseReleaseDate("2024-12-31")), 2024);
    CHECK_EQ(calendarYear(*parseReleaseDate("1582-10-15")), 1582);
    CHECK_EQ(calendarYear(*parseReleaseDate("1500-02-29")), 1500);  // a leap day of the Julian calendar
    CHECK_EQ(calendarYear(*parseReleaseDate("0001-01-01")), 1);
    CHECK_EQ(calendarYear(*parseReleaseDate("12024-01-15")), 2024);  // as Foundation reads it
}
