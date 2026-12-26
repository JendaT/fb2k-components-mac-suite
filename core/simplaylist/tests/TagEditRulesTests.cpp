//
//  TagEditRulesTests.cpp
//  foo_simplaylist_mac
//
//  core/simplaylist/TagEditRules.h (S47): which tag a column shows and which columns show none; what a click does and which one
//  waits; what the field starts with, what a typed text writes, removes, leaves alone or is refused for; and what happens
//  to a file that has changed.
//  Pure C++, compiled standalone; run by Scripts/build.sh.
//

#include "simplaylist/TagEditRules.h"
#include "TestHarness.h"

using namespace jl::simplaylist;

using namespace TagEdit;

namespace {

using Values = std::vector<std::string>;

void testPlainField() {
    g_context = "plainField";
    CHECK(plainField("%title%") == "title", "a field");
    CHECK(plainField("[%title%]") == "title", "in brackets");
    CHECK(plainField(" \t[%My Field%]\r\n") == "My Field", "white space around it, its case kept");
    for (const char *other : {"", "%", "%%", "[%%]", "title", "[title]", "%title", "title%", "[%title%", "%title%]", "[[%title%]]",
                              "%artist% - %title%", "%title%%artist%", "$upper(%title%)", "[%artist% ]", "%<artist>%", "% x%",
                              "%a=b%", "%a|b%", "%a\nb%", "__queue_position__"}) {
        CHECK(!plainField(other), other);
    }
}

void testColumnField() {
    g_context = "columnField, built-in";
    const struct {
        const char *id, *pattern, *tag;
    } builtins[] = {
        {"builtin.tracknumber", "%tracknumber%", "TRACKNUMBER"}, {"builtin.artist", "%artist%", "ARTIST"},
        {"builtin.artist", "[%artist%]", "ARTIST"},              {"builtin.album", "%album%", "ALBUM"},
        {"builtin.title", "%title%", "TITLE"},                   {"builtin.date", "%date%", "DATE"},
        {"builtin.genre", "%genre%", "GENRE"},
        {"builtin.bpm", "%BPM%", "BPM"},                         {"builtin.key", kKeyPattern, "INITIAL KEY"},
    };
    for (const auto &row : builtins) {
        const std::optional<Field> field = columnField(row.id, row.pattern);
        CHECK(field && field->tag == row.tag && field->known, row.id);
    }
    CHECK(columnField("builtin.key", kKeyPattern)->other == "INITIALKEY", "the key has two names");
    CHECK(columnField("builtin.bpm", "%BPM%")->other.empty(), "no other tag has");
    CHECK(!columnField("builtin.key", "%INITIALKEY%"), "a Key column that shows one of them alone");
    CHECK(!columnField("builtin.title", kKeyPattern) && !columnField("custom.1", kKeyPattern), "nor another column with both");
    CHECK(!columnField("builtin.title", "%artist%"), "a pattern the user changed to another field");
    CHECK(!columnField("builtin.title", "%title% (%date%)"), "or to a calculated one");
    for (const char *id : {"builtin.artist_album", "builtin.title_track_artist", "builtin.duration", "builtin.codec",
                           "builtin.list_index", "builtin.queue_position", "builtin.playing", "builtin.filename", "builtin.path",
                           "sdk.1", "legacy.Title", "", "title", "builtin."}) {
        CHECK(!columnField(id, "%title%"), id);
    }

    g_context = "columnField, custom";
    const struct {
        const char *pattern, *tag;
        bool known;
    } customs[] = {
        {"%title%", "TITLE", true},
        {"%Artist%", "ARTIST", true},
        {"[%album artist%]", "ALBUM ARTIST", true},
        {"%tracknumber%", "TRACKNUMBER", true},
        {"%track number%", "TRACKNUMBER", true},  // not a stray TRACK NUMBER
        {"%bpm%", "BPM", true},
        {"%initialkey%", "INITIALKEY", true},  // a custom column goes by the name it shows
        {"%INITIAL KEY%", "INITIAL KEY", true},
        {"%composer%", "COMPOSER", true},
        {"[%Genre%]", "GENRE", true},
        {"[%My Field%]", "MY FIELD", false},
    };
    for (const auto &row : customs) {
        const std::optional<Field> field = columnField("custom.1", row.pattern);
        CHECK(field && field->tag == row.tag && field->known == row.known, row.pattern);
    }
    CHECK(columnField("custom.1", "%Composer%")->shown == "composer", "the shown name in lower case");
    for (const char *never :
         {"track artist", "length", "length_seconds", "length_ex", "length_samples", "codec", "codec_profile", "bitrate",
          "samplerate", "channels", "filename", "filename_ext", "filesize", "filesize_natural", "path", "directoryname",
          "last_modified", "subsong", "list_index", "list_total", "queue_index", "queue_indexes", "queue_total", "isplaying",
          "ispaused", "playback_time", "playback_time_remaining", "rating", "play_count", "first_played", "last_played", "added",
          "replaygain_track_gain", "replaygain_anything", "_path_raw", "__bitspersample", "RATING", "Track Artist"}) {
        CHECK(!columnField("custom.1", std::string("%") + never + "%"), never);
    }
    CHECK(!columnField("custom.1", "%artist% - %title%"), "a calculated column");
}

void testHeldTag() {
    const Field key = *columnField("builtin.key", kKeyPattern);
    const struct {
        const char *what;
        Values first, second;
        bool id3;
        const char *name;
        Values values;
        const char *twin;
    } rows[] = {
        {"an MP3's own", {"8A"}, {}, true, "INITIAL KEY", {"8A"}, ""},
        {"a FLAC's own", {}, {"8A"}, false, "INITIALKEY", {"8A"}, ""},
        {"an MP3 with the FLAC name", {}, {"8A"}, true, "INITIALKEY", {"8A"}, ""},
        {"a FLAC with the MP3 name", {"8A"}, {}, false, "INITIAL KEY", {"8A"}, ""},
        {"none in an MP3", {}, {}, true, "INITIAL KEY", {}, ""},
        {"none in a FLAC", {}, {}, false, "INITIALKEY", {}, ""},
        {"both, the same", {"8A"}, {"8A"}, false, "INITIAL KEY", {"8A"}, "INITIALKEY"},
        {"both, two keys", {"8A"}, {"9A"}, true, "INITIAL KEY", {"8A"}, ""},
    };
    for (const auto &row : rows) {
        g_context = std::string("heldTag, ") + row.what;
        const HeldTag held = heldTag(key, row.first, row.second, row.id3);
        CHECK(held.name == row.name, "the name to write");
        CHECK(held.values == row.values, "its values");
        CHECK(held.twin == row.twin, "and the other name");
    }
    g_context = "heldTag, a tag of one name";
    const HeldTag title = heldTag(*columnField("builtin.title", "%title%"), {}, {"stray"}, false);
    CHECK(title.name == "TITLE" && title.values.empty() && title.twin.empty(), "has that one, there or not");

    g_context = "isID3File";
    for (const char *path : {"/a/b.mp3", "file:///a/b.MP3", "x.aif", "x.y.AIFF", "x.wav"}) CHECK(isID3File(path), path);
    for (const char *path : {"/a/b.flac", "x.m4a", "mp3", "/a.mp3/b", "x.mp3.flac", "", "x."}) CHECK(!isID3File(path), path);
}

void testDisplayName() {
    g_context = "displayName";
    CHECK(displayName(*columnField("builtin.tracknumber", "%tracknumber%")) == "Track number", "Track number");
    CHECK(displayName(*columnField("builtin.key", kKeyPattern)) == "Key", "Key");
    CHECK(displayName(*columnField("custom.1", "%initialkey%")) == "Key", "under either name");
    CHECK(displayName(*columnField("builtin.genre", "%genre%")) == "Genre", "Genre");
    CHECK(displayName(*columnField("custom.1", "%composer%")) == "COMPOSER", "any other by its tag");
}

void testClickAction() {
    g_context = "clickAction";
    using A = ClickAction;
    const struct {
        bool link, text, only, option;
        LinkClick setting;
        A action;
        const char *name;
    } rows[] = {
        {true, true, true, false, LinkClick::Open, A::OpenLink, "a link opens"},
        {true, true, false, false, LinkClick::Open, A::OpenLink, "selected or not"},
        {true, true, true, true, LinkClick::Open, A::Edit, "Option on it edits"},
        {true, true, false, true, LinkClick::Open, A::None, "but only in the only selected row"},
        {true, true, true, false, LinkClick::Edit, A::Edit, "the setting the other way: it edits"},
        {true, true, false, false, LinkClick::Edit, A::None, "again only there"},
        {true, true, true, true, LinkClick::Edit, A::OpenLink, "and Option opens"},
        {true, false, true, true, LinkClick::Open, A::None, "Option on a link that can't be edited"},
        {false, true, true, false, LinkClick::Open, A::Edit, "no link: edits"},
        {false, true, true, false, LinkClick::Edit, A::Edit, "whatever the setting"},
        {false, true, true, true, LinkClick::Open, A::Edit, "and with Option"},
        {false, true, true, true, LinkClick::Edit, A::Edit, "either way"},
        {false, true, false, false, LinkClick::Open, A::None, "not the only one selected"},
        {false, false, true, false, LinkClick::Open, A::None, "no tag to edit"},
    };
    for (const auto &row : rows) {
        CHECK(clickAction(row.link, row.text, row.only, row.option, row.setting) == row.action, row.name);
    }
}

void testStartsWait() {
    g_context = "startsWait";
    using namespace BrowserLinks;
    constexpr uint64_t kCapsLock = 1ull << 16;
    CHECK(startsWait(0, 0, false, 1, true), "a plain click");
    CHECK(startsWait(kOption, kOption, false, 1, true), "with Option throughout");
    CHECK(startsWait(kCapsLock, kCapsLock, false, 1, true), "Caps Lock doesn't count");
    CHECK(!startsWait(kOption, 0, false, 1, true), "Option let go of before the release");
    CHECK(!startsWait(0, kOption, false, 1, true), "or pressed after the press");
    for (uint64_t held : {kCommand, kShift, kControl}) {
        CHECK(!startsWait(held, 0, false, 1, true), "another modifier at the press");
        CHECK(!startsWait(0, held, false, 1, true), "at the release");
        CHECK(!startsWait(held | kOption, held | kOption, false, 1, true), "or with Option");
    }
    CHECK(!startsWait(0, 0, true, 1, true), "a drag");
    CHECK(!startsWait(0, 0, false, 2, true), "a double-click");
    CHECK(!startsWait(0, 0, false, 0, true), "no click");
    CHECK(!startsWait(0, 0, false, 1, false), "released elsewhere");
}

void testStartText() {
    g_context = "startText";
    const struct {
        Values raw;
        bool editable;
        const char *text, *name;
    } rows[] = {
        {{}, true, "", "no value"},
        {{"A"}, true, "A", "one"},
        {{" A; B "}, true, " A; B ", "one with a semicolon, as it is"},
        {{"A", "B"}, true, "A; B", "two"},
        {{"A", "B", "C"}, true, "A; B; C", "three"},
        {{"A;B", "C"}, false, "", "a semicolon in one of several"},
        {{"A", ""}, false, "", "an empty one of several"},
        {{"A ", "B"}, false, "", "white space at the end of one of several"},
        {{"A\nB"}, false, "", "a line break"},
        {{"A\tB"}, false, "", "a tab"},
        {{"A", "B\x7F"}, false, "", "a control character in one of several"},
        {{"A\xC2\x85" "B"}, false, "", "U+0085"},
        {{"A\xE2\x80\xA8" "B"}, false, "", "U+2028"},
        {{"\xC3\x85\xE2\x80\xA6"}, true, "\xC3\x85\xE2\x80\xA6", "other characters of those lead bytes"},
    };
    for (const auto &row : rows) {
        const Start start = startText(row.raw);
        CHECK(start.editable == row.editable && start.text == row.text, row.name);
    }
}

void testLeavingSaves() {
    g_context = "leavingSaves";
    for (const char *nothing : {"", "  ", " ; ", ";", "\n", "\xC2\x85"}) CHECK(!leavingSaves(nothing), "no value in it");
    for (const char *some : {"A", " A ", "; A", "A; B", "0"}) CHECK(leavingSaves(some), "a value");
}

void testChangeOf() {
    const Field title{"TITLE", "title", true};
    const Field number{"TRACKNUMBER", "track number", true};
    const Field genre{"GENRE", "genre", true};
    const struct {
        const char *name;
        Field field;
        Values raw;
        const char *typed;
        bool write;
        Values values;
        Refusal refusal;
    } rows[] = {
        {"another text", title, {"A"}, "B", true, {"B"}, Refusal::None},
        {"trimmed", title, {"A"}, "  B \n", true, {"B"}, Refusal::None},
        {"only white space added", title, {"A"}, " A ", false, {}, Refusal::None},
        {"emptied", title, {"A"}, "", true, {}, Refusal::None},
        {"only white space left", title, {"A"}, "  ", true, {}, Refusal::None},
        {"no tag, nothing typed but a space", title, {}, " ", false, {}, Refusal::None},
        {"no tag, a text", title, {}, "B", true, {"B"}, Refusal::None},
        {"one value stays one, semicolons included", title, {"A"}, "A; B", true, {"A; B"}, Refusal::None},
        {"no value too", title, {}, "A; B", true, {"A; B"}, Refusal::None},
        {"but a genre parts at one", genre, {"A"}, "A; B", true, {"A", "B"}, Refusal::None},
        {"with none stored too", genre, {}, "A; B", true, {"A", "B"}, Refusal::None},
        {"two genres in one text, one changed", genre, {"A; B"}, "A; C", true, {"A", "C"}, Refusal::None},
        {"or neither", genre, {"A; B"}, "A; B", false, {}, Refusal::None},
        {"one genre, with nothing to part", genre, {"A"}, "B", true, {"B"}, Refusal::None},
        {"one of two changed", title, {"A", "B"}, "A; C", true, {"A", "C"}, Refusal::None},
        {"one of two removed", title, {"A", "B"}, "A", true, {"A"}, Refusal::None},
        {"one more", title, {"A", "B"}, "A;B;C", true, {"A", "B", "C"}, Refusal::None},
        {"empty parts left out", title, {"A", "B"}, "; A;; C ;", true, {"A", "C"}, Refusal::None},
        {"only spacing changed", title, {"A", "B"}, "A;B", false, {}, Refusal::None},
        {"nothing left of two", title, {"A", "B"}, ";", true, {}, Refusal::None},
        {"a pasted line break", title, {"A"}, "B\nC", true, {"B C"}, Refusal::None},
        {"a slash in a title", title, {"A"}, "4/12", true, {"4/12"}, Refusal::None},
        {"a number", number, {"3"}, "4", true, {"4"}, Refusal::None},
        {"a number with its total", number, {"3"}, "4/12", false, {}, Refusal::TrackTotal},
        {"with spaces", number, {"3"}, " 4 / 12 ", false, {}, Refusal::TrackTotal},
        {"with no total yet", number, {"3"}, "4/", false, {}, Refusal::TrackTotal},
        {"with no number stored", number, {}, "4/12", false, {}, Refusal::TrackTotal},
        {"where the stored one has that form", number, {"3/12"}, "4/12", true, {"4/12"}, Refusal::None},
        {"a vinyl side", number, {"3"}, "A1", true, {"A1"}, Refusal::None},
    };
    for (const auto &row : rows) {
        g_context = std::string("changeOf: ") + row.name;
        const Change change = changeOf(row.field, row.raw, startText(row.raw).text, row.typed);
        CHECK_EQ(change.write, row.write, "writes");
        CHECK(change.values == row.values, "the values");
        CHECK(change.refusal == row.refusal, "the refusal");
    }
    g_context = "changeOf: the text it started with";
    for (const Values &raw : {Values{}, Values{" A "}, Values{"A", "B"}, Values{"3/12"}, Values{"A;"}}) {
        CHECK(!changeOf(number, raw, startText(raw).text, startText(raw).text).write, "writes nothing, white space and all");
    }
}

void testFilterStep() {
    g_context = "filterStep";
    CHECK(filterStep({"A"}, {"A"}, {"B"}) == FilterStep::Write, "the file as it was");
    CHECK(filterStep({}, {}, {"B"}) == FilterStep::Write, "a tag that wasn't there");
    CHECK(filterStep({"A"}, {"A"}, {}) == FilterStep::Write, "a tag to remove");
    CHECK(filterStep({"B"}, {"A"}, {"B"}) == FilterStep::AlreadyThere, "already what was typed");
    CHECK(filterStep({}, {"A"}, {}) == FilterStep::AlreadyThere, "already gone");
    CHECK(filterStep({"C"}, {"A"}, {"B"}) == FilterStep::ChangedElsewhere, "another value");
    CHECK(filterStep({}, {"A"}, {"B"}) == FilterStep::ChangedElsewhere, "removed meanwhile");
    CHECK(filterStep({"C"}, {}, {"B"}) == FilterStep::ChangedElsewhere, "added meanwhile");
    CHECK(filterStep({"A", "B"}, {"A"}, {"C"}) == FilterStep::ChangedElsewhere, "one value more");
    CHECK(filterStep({"B", "A"}, {"A", "B"}, {"C"}) == FilterStep::ChangedElsewhere, "another order");
}

void testChangedElsewhereText() {
    g_context = "changedElsewhereText";
    CHECK(changedElsewhereText("Title", {"X"}, {"Y"}) ==
              "Not saved: the file's Title is now \xE2\x80\x9CX\xE2\x80\x9D. You typed \xE2\x80\x9CY\xE2\x80\x9D.",
          "both texts");
    CHECK(changedElsewhereText("Title", {}, {"Y"}) ==
              "Not saved: the file has no Title now. You typed \xE2\x80\x9CY\xE2\x80\x9D.",
          "gone from the file");
    CHECK(changedElsewhereText("Artist", {"X", "Z"}, {}) ==
              "Not saved: the file's Artist is now \xE2\x80\x9CX; Z\xE2\x80\x9D. You removed it.",
          "removed by the user");
}

}  // namespace

int main() {
    testPlainField();
    testColumnField();
    testHeldTag();
    testDisplayName();
    testClickAction();
    testStartsWait();
    testStartText();
    testLeavingSaves();
    testChangeOf();
    testFilterStep();
    testChangedElsewhereText();
    TEST_MAIN_END();
}
