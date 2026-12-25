#include "biography/ShownTrack.h"
#include "common/tests/Check.h"
#include <map>
using namespace jl::biography;

namespace {
// The item for a selection like "-x-x": x is selected.
std::optional<std::size_t> item(const std::string& selection, std::optional<std::size_t> focus) {
    return shownItem(selection.size(), focus, [&](std::size_t i) { CHECK(i < selection.size()); return selection.at(i) == 'x'; });
}
std::string artist(const std::map<std::string, std::string>& tags) {
    return artistOf([&](const char* name) { const auto found = tags.find(name); return found == tags.end() ? nullptr : found->second.c_str(); });
}
}

TEST(the_item) {
    CHECK(item("xxx", 1) == 1u);
    CHECK(item("-x-x", 3) == 3u);
    CHECK(item("-x-x", 0) == 1u);                                  // the focus isn't selected: the first that is
    CHECK(item("-x-x", 2) == 1u);
    CHECK(!item("---", 1));
    CHECK(!item("xxx", std::nullopt));                             // without a focus the selection doesn't count
    CHECK(!item("", 0));
    CHECK(item("-x", 7) == 1u);
}

TEST(the_artist) {
    std::map<std::string, std::string> tags{{"ARTIST", "A"}, {"ALBUM ARTIST", "B"}, {"ALBUMARTIST", "C"}, {"PERFORMER", "D"}, {"COMPOSER", "E"}};
    for (const char* name : {"ARTIST", "ALBUM ARTIST", "ALBUMARTIST", "PERFORMER"}) {
        CHECK_EQ(artist(tags), tags[name]);
        tags[name] = "";
    }
    CHECK_EQ(artist(tags), "");
    CHECK_EQ(artist({}), "");
    CHECK_EQ(artist({{"ARTIST", " "}, {"PERFORMER", "D"}}), " ");
}

// As foobar2000 for Mac has always shown them.
TEST(bytes_that_are_no_text) {
    CHECK_EQ(artist({{"ARTIST", "\xEF\xBB\xBFMarked"}}), "Marked");
    CHECK_EQ(artist({{"ARTIST", "\xEF\xBB\xBF"}, {"PERFORMER", "D"}}), "");
    CHECK_EQ(artist({{"ARTIST", "Broken \xFF"}, {"PERFORMER", "D"}}), "");   // the next tag isn't tried
    CHECK_EQ(artist({{"ARTIST", "Sign \xA9"}}), "Sign \xEF\xBF\xBD");
}
