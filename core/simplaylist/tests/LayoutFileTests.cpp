//
//  LayoutFileTests.cpp
//  foo_simplaylist_mac
//
//  The layout file: its exact form, each validation rule, and what bad bytes can do. What comes out of decode goes on into
//  derive and the real LayoutModel, because a crash on cache data would come back at every start. fixtures/layout-files.tsv
//  has what was recorded when Foundation read and wrote the files.
//

#define _CRT_SECURE_NO_WARNINGS  // getenv
#include "../LayoutFile.h"
#include "../DetectionCore.h"
#include "../LayoutModel.h"
#include "FakeTrackSource.h"
#include "FixtureFile.h"
#include "common/Json.h"

#include <random>

using namespace jl;
using namespace jl::simplaylist;

namespace {

GroupSpec sampleSpec() {
    GroupSpec spec;
    spec.headerPattern = "[%artist% - ][%album%]";
    spec.subgroupPattern = "[Disc %discnumber%]";
    spec.showFirstSubgroup = false;
    return spec;
}

GroupLayout sample() {
    GroupLayout layout = makeGroupLayout(40, 40, {0, 12, 23}, {"M\xC3\xA1tti / Album", "\"Quoted\"\n", ""}, {14, 20},
                                         {"Disc 1", "Disc 2"});
    layout.groupDurations = {2412.3, 0, 180.5};
    layout.specKey = sampleSpec().key();
    layout.fingerprint = 0xa1b2c3d4e5f60718ull;
    return layout;
}

// All of it.
bool same(const GroupLayout &a, const GroupLayout &b) {
    return equalRaw(a, b) && a.groupDurations == b.groupDurations && a.specKey == b.specKey && a.fingerprint == b.fingerprint;
}
bool same(const GroupLayoutPtr &a, const GroupLayout &b) { return a && same(*a, b); }

std::string number(double value) {
    char text[40];
    std::snprintf(text, sizeof(text), "%.17g", value);
    return text;
}

template <class Values, class Show>
std::string listed(const Values &values, Show show) {
    std::string out;
    for (const auto &value : values) out += (out.empty() ? "" : ",") + show(value);
    return out;
}

std::string describe(const GroupLayout &document) {
    char fingerprint[17];
    std::snprintf(fingerprint, sizeof(fingerprint), "%016llx", (unsigned long long)document.fingerprint);
    auto index = [](std::int64_t value) { return std::to_string(value); };
    auto quoted = [](const std::string &value) { return "\"" + value + "\""; };
    return std::to_string(document.itemCount) + "|" + fingerprint + "|" + document.specKey + "|" + listed(document.groupStarts, index) +
           "|" + listed(document.groupHeaders, quoted) + "|" + listed(document.groupDurations, number) + "|" +
           listed(document.subgroupStarts, index) + "|" + listed(document.subgroupHeaders, quoted);
}

// Everything the row arithmetic relies on (LayoutModel.h), then the row arithmetic.
void checkUsable(const GroupLayout &layout, const char *what) {
    auto rising = [&](const SharedList<std::int64_t> &starts) {
        std::int64_t previous = -1;
        for (const std::int64_t start : starts) {
            if (start <= previous || start >= (std::int64_t)layout.itemCount) return false;
            previous = start;
        }
        return true;
    };
    CHECK(layout.isFull(), what);
    CHECK(!layout.groupStarts.empty() && layout.groupStarts[0] == 0 && rising(layout.groupStarts), what);
    CHECK(rising(layout.subgroupStarts), what);
    CHECK_EQ(layout.groupHeaders.size(), layout.groupStarts.size(), what);
    CHECK_EQ(layout.groupDurations.size(), layout.groupStarts.size(), what);
    CHECK_EQ(layout.subgroupHeaders.size(), layout.subgroupStarts.size(), what);

    DisplayPolicy policy;
    policy.albumArtSize = 154;
    policy.rowHeight = 22;
    LayoutModel model;
    model.rowHeight = 22;
    model.headerHeight = 28;
    model.setLayout(deriveDisplayLayout(layout, policy));
    model.rebuildPaddingCache();
    model.rebuildSubgroupRowCache();
    const std::int64_t rows = model.rowCount();
    for (std::int64_t row = 0; row < rows && row < 200; row++) (void)model.playlistIndexForRow(row);
}

// The sample with one field replaced by this JSON, or without it.
GroupLayoutPtr withField(const char *field, const char *json) {
    Json root = parseJson(*layoutfile::encode(sample())).value();
    if (json) root.set(field, parseJson(json, {.allowFragment = true}).value());
    else root.erase(field);
    return layoutfile::decode(writeJson(root));
}

}  // namespace

int main() {
    g_context = "golden";
    const std::string golden =
        "{\"fp\":\"a1b2c3d4e5f60718\",\"gd\":[2412.3,0,180.5],\"gh\":[\"M\xC3\xA1tti / Album\",\"\\\"Quoted\\\"\\n\",\"\"],"
        "\"gs\":[0,12,23],\"n\":40,\"sh\":[\"Disc 1\",\"Disc 2\"],"
        "\"spec\":\"[%artist% - ][%album%]\\u0000[Disc %discnumber%]\\u00000\",\"ss\":[14,20],\"v\":2}";
    CHECK(layoutfile::encode(sample()) == golden, "the format, byte for byte");
    const GroupLayoutPtr back = layoutfile::decode(golden);
    CHECK(same(back, sample()), "and back, the NUL characters too");
    if (back) CHECK_EQ(back->detectedEnd, 40, "a whole list");
    if (back) checkUsable(*back, "a good file");

    g_context = "layout files";
    fixture::checkTable("layout-files.tsv", 1, [](const fixture::Fields &in) {
        const GroupLayoutPtr document = layoutfile::decode(in[0]);
        if (!document) return fixture::Fields{"none"};
        const std::string again = layoutfile::encode(*document).value_or("nothing");
        return fixture::Fields{describe(*document), again == in[0] ? "the same" : again};
    });

    // P9-5: a key with a group pattern is longer, with four NULs, and comes back whole.
    g_context = "a group pattern's key";
    {
        GroupSpec spec = sampleSpec();
        spec.groupPattern = "['['%date%']' ][%album%]";
        GroupLayout keyed = sample();
        keyed.specKey = spec.key();
        const std::optional<std::string> file = layoutfile::encode(keyed);
        CHECK(file && file->find("\"spec\":\"[%artist% - ][%album%]\\u0000[Disc %discnumber%]\\u00000\\u0000g\\u0000"
                                 "['['%date%']' ][%album%]\"") != std::string::npos,
              "as the old key, then \\u0000g\\u0000 and the pattern");
        const GroupLayoutPtr read = layoutfile::decode(file.value_or(""));
        CHECK(same(read, keyed), "all of it, the longer key byte for byte");
        CHECK(read && read->specKey != sample().specKey, "not the key without it");
    }

    g_context = "the spec";
    {
        SimPlaylistSettings settings;
        settings.headerPattern = "H";
        settings.subgroupPattern = "S";
        GroupSpec a, b;
        a.headerPattern = "H";
        a.subgroupPattern = "S";
        a.showFirstSubgroup = true;
        CHECK(a.key() == std::string("H\0S\0" "1", 5), "literally");
        a.headerPattern = "AB";
        a.subgroupPattern = "C";
        b.headerPattern = "A";
        b.subgroupPattern = "BC";
        CHECK(a.key() != b.key(), "where one pattern ends is part of it");
        b = a;
        b.showFirstSubgroup = !a.showFirstSubgroup;
        CHECK(a.key() != b.key(), "showFirstSubgroup counts");

        SimPlaylistSettings other = settings;
        other.hideSingleSubgroup = !settings.hideSingleSubgroup;
        other.albumArtSize = settings.albumArtSize + 10;
        other.rowHeight = settings.rowHeight + 2;
        other.headerStyle = settings.headerStyle + 1;
        other.inlineSpacing = settings.inlineSpacing == 0 ? 1 : 0;
        other.showGroupDuration = !settings.showGroupDuration;
        CHECK(groupSpec(settings).key() == groupSpec(other).key(), "display settings don't");
    }

    // A file's durations have to compare equal to newly detected ones, or every validation would rewrite the file.
    g_context = "durations";
    {
        std::vector<std::int64_t> starts;
        std::vector<std::string> headers;
        std::vector<double> kept;
        for (int i = 0; i < 4000; i++) {
            starts.push_back(i);
            headers.push_back("h");
            kept.push_back(keptGroupDuration(i * 37.77 + 0.003));
        }
        GroupLayout layout = makeGroupLayout(4000, 4000, starts, headers);
        layout.groupDurations = kept;
        layout.specKey = "x";
        layout.fingerprint = 7;
        const std::optional<std::string> file = layoutfile::encode(layout);
        CHECK(file && same(layoutfile::decode(*file), layout), "the very same doubles come back");
        CHECK(file && file->find("\"fp\":\"0000000000000007\"") != std::string::npos, "the fingerprint is padded");

        GroupLayout plain = makeGroupLayout(5, 5, {0}, {"Only"});
        plain.groupDurations = {12.5};
        plain.specKey = "x";
        plain.fingerprint = UINT64_MAX;
        CHECK(same(layoutfile::decode(layoutfile::encode(plain).value_or("")), plain), "no subgroups, and the largest fingerprint");
    }

    g_context = "texts";
    {
        GroupLayout layout = makeGroupLayout(3, 3, {0, 1, 2}, {"", std::string("\0x", 2), "\xF0\x9F\x8E\xB5 \\ \t"});
        layout.groupDurations = {0, 0, 0};
        layout.specKey = "x";
        CHECK(same(layoutfile::decode(layoutfile::encode(layout).value_or("")), layout), "a header with anything in it");
        layout = sample();
        layout.subgroupHeaders = {"Disc 1", "\xEF\xBF\xBD \xF0\x9F\x8E\xB5"};
        CHECK(same(layoutfile::decode(layoutfile::encode(layout).value_or("")), layout), "a real U+FFFD and a whole emoji");

        // As when Foundation read it, which left the mark out of a string.
        layout = makeGroupLayout(2, 2, {0, 1}, {"\xEF\xBB\xBFz", "\xEF\xBB\xBF\xEF\xBB\xBFz"}, {0}, {"\xEF\xBB\xBFs"});
        layout.groupDurations = {0, 0};
        layout.specKey = "x";
        const std::string file = layoutfile::encode(layout).value_or("");
        CHECK(file.find("\"gh\":[\"\xEF\xBB\xBFz\",\"\xEF\xBB\xBF\xEF\xBB\xBFz\"]") != std::string::npos, "a byte order mark in front is written");
        const GroupLayoutPtr read = layoutfile::decode(file);
        CHECK(read && read->groupHeaders == SharedList<std::string>({"z", "\xEF\xBB\xBFz"}), "and read without, one of them");
        CHECK(read && read->subgroupHeaders == SharedList<std::string>({"s"}), "a subgroup's too");
    }

    g_context = "the encoder refuses";
    {
        CHECK(!layoutfile::encode({}), "nothing");
        CHECK(!layoutfile::encode(flatLayout(5)), "no groups");
        CHECK(!layoutfile::encode(flatLayout(0)), "an empty list");
        GroupLayout part = sample();
        part.detectedEnd = 30;
        CHECK(!layoutfile::encode(part), "a partial layout");
        part = sample();
        part.detectedBegin = 10;
        CHECK(!layoutfile::encode(part), "a window, even one that reaches the end");
        GroupLayout uneven = sample();
        uneven.groupDurations = {};
        CHECK(!layoutfile::encode(uneven), "no durations");
        uneven = sample();
        uneven.groupHeaders = {"one"};
        CHECK(!layoutfile::encode(uneven), "uneven headers");
        uneven = sample();
        uneven.subgroupHeaders = {};
        CHECK(!layoutfile::encode(uneven), "uneven subgroups");
        GroupLayout notText = sample();
        notText.specKey = "\xff\xfe";
        CHECK(!layoutfile::encode(notText), "a pattern that isn't UTF-8");
        notText = sample();
        notText.groupHeaders = {"one", "\xC3", "three"};
        CHECK(!layoutfile::encode(notText), "a header that isn't UTF-8");
        notText = sample();
        notText.groupHeaders = {"one", "a\xED\xA0\xBD" "b", "three"};
        CHECK(!layoutfile::encode(notText), "one with half an emoji, which UTF-8 can't have");
        notText = sample();
        notText.subgroupHeaders = {"Disc 1", "\xED\xA0\x80"};
        CHECK(!layoutfile::encode(notText), "a subgroup's with a lone surrogate");
    }

    g_context = "what detectFull makes is what the cache takes";
    {
        Tracks tracks(100);
        for (std::size_t i = 0; i < tracks.size(); i++) {
            tracks[i].header = "Album " + std::to_string(i / 7);
            tracks[i].subgroup = "Disc " + std::to_string(i % 7 / 4 + 1);
            tracks[i].length = 60;
        }
        GroupSpec spec;
        spec.headerPattern = "H";
        spec.subgroupPattern = "S";
        spec.showFirstSubgroup = true;
        FakeSource source(tracks);
        GroupLayout layout = *detectFull(source, spec, nullptr);
        layout.fingerprint = 0x1234;
        const GroupLayoutPtr read = layoutfile::decode(layoutfile::encode(layout).value_or(""));
        CHECK(read != nullptr, "written and read");
        if (read) checkSameLayout(*read, layout, "the same");
        if (read) CHECK(read->fingerprint == 0x1234, "the fingerprint too");
        FakeSource windowSource(tracks);
        const GroupLayoutPtr reachesEnd = detectWindow(windowSource, spec, 99, 0, 0);
        CHECK(reachesEnd != nullptr && !layoutfile::encode(*reachesEnd), "a window to the end isn't written");
    }

    g_context = "each rule";
    {
        CHECK(same(withField("v", "2"), sample()), "the document itself passes");
        const struct { const char *what, *field, *json; } rules[] = {
            {"v missing", "v", nullptr}, {"v 1, the old format", "v", "1"}, {"v 3", "v", "3"}, {"v a string", "v", "\"2\""},
            {"v true", "v", "true"}, {"spec missing", "spec", nullptr}, {"spec a number", "spec", "1"}, {"n missing", "n", nullptr},
            {"n zero", "n", "0"}, {"n negative", "n", "-40"}, {"n fractional", "n", "40.5"}, {"n a string", "n", "\"40\""},
            {"n true", "n", "true"}, {"n huge", "n", "1e300"}, {"n below a group start", "n", "23"}, {"n below a subgroup start", "n", "20"},
            {"n past 64 bits", "n", "18446744073709551616"}, {"fp missing", "fp", nullptr}, {"fp a number", "fp", "1"},
            {"fp short", "fp", "\"a1b2\""}, {"fp long", "fp", "\"a1b2c3d4e5f6071800\""}, {"fp not hex", "fp", "\"a1b2c3d4e5f6071g\""},
            {"fp in upper case", "fp", "\"A1B2C3D4E5F60718\""}, {"gs missing", "gs", nullptr}, {"gs not an array", "gs", "{}"},
            {"gs empty", "gs", "[]"}, {"gs not from 0", "gs", "[1,12,23]"}, {"gs falling", "gs", "[0,23,12]"},
            {"gs repeating", "gs", "[0,12,12]"}, {"gs negative", "gs", "[-1,12,23]"}, {"gs fractional", "gs", "[0,1.5,23]"},
            {"gs at n", "gs", "[0,12,40]"}, {"gs past n", "gs", "[0,12,41]"}, {"gs a string", "gs", "[0,\"12\",23]"},
            {"gs a null", "gs", "[0,null,23]"}, {"gs true", "gs", "[0,true,23]"}, {"gs huge", "gs", "[0,12,1e300]"},
            {"gh missing", "gh", nullptr}, {"gh short", "gh", "[\"a\",\"b\"]"}, {"gh long", "gh", "[\"a\",\"b\",\"c\",\"d\"]"},
            {"gh a number", "gh", "[\"a\",1,\"c\"]"}, {"gh a null", "gh", "[\"a\",null,\"c\"]"}, {"gd missing", "gd", nullptr},
            {"gd short", "gd", "[1,2]"}, {"gd negative", "gd", "[1,-2,3]"}, {"gd a string", "gd", "[1,\"2\",3]"},
            {"gd true", "gd", "[1,true,3]"}, {"gd not a list", "gd", "\"x\""}, {"ss missing", "ss", nullptr},
            {"ss falling", "ss", "[20,14]"}, {"ss at n", "ss", "[14,40]"}, {"ss a string", "ss", "[14,\"20\"]"},
            {"sh missing", "sh", nullptr}, {"sh short", "sh", "[\"one\"]"}, {"sh a number", "sh", "[\"one\",2]"},
        };
        for (const auto &rule : rules) CHECK(!withField(rule.field, rule.json), rule.what);
        CHECK(same(withField("later", "[1]"), sample()), "a field from later is no reason to throw it away");
        CHECK(same(withField("gs", "[-0.0,12,23]"), sample()), "a start of minus zero is zero");
        CHECK(!layoutfile::decode(""), "an empty file");
        for (const char *bad : {"[]", "3", "null", "\"x\"", "{", "{}", " "}) CHECK(!layoutfile::decode(bad), bad);
        CHECK(!layoutfile::decode("{\"v\":2,\"spec\":\"x\",\"n\":3,\"fp\":\"0000000000000000\",\"gs\":[0],\"gh\":[\"a\"],\"gd\":[1e999],"
                                  "\"ss\":[],\"sh\":[]}"),
              "a duration past what a double holds");
        CHECK(!layoutfile::decode(std::string_view("\xff\xfe\0\1", 4)), "not UTF-8");
        CHECK(!layoutfile::decode(std::string(100000, '[')), "deep nesting");
    }

    // P7. Seeded, so a failure comes back the same way.
    g_context = "fuzz";
    {
        std::mt19937 random(0x51A7);
        int decoded = 0, refused = 0;
        for (int round = 0; round < 6000; round++) {
            std::string bad = golden;
            const int flips = 1 + (int)(random() % 8);
            for (int f = 0; f < flips; f++) {
                const std::size_t at = random() % bad.size();
                switch (random() % 3) {
                    case 0: bad[at] = (char)(bad[at] ^ (1u << (random() % 8))); break;
                    case 1: bad[at] = (char)random(); break;
                    // A digit for a digit: the bad values JSON still parses, which are the
                    // ones validation is for.
                    default: if (bad[at] >= '0' && bad[at] <= '9') bad[at] = (char)('0' + random() % 10); break;
                }
            }
            if (round % 3 == 0) bad.resize(random() % (bad.size() + 1));
            if (const GroupLayoutPtr document = layoutfile::decode(bad)) {
                decoded++;
                checkUsable(*document, "what comes back is usable");
                const std::optional<std::string> again = layoutfile::encode(*document);
                CHECK(again && same(layoutfile::decode(*again), *document), "and can be written");
            } else {
                refused++;
            }
        }
        CHECK(refused > 0, "some are refused");
        CHECK(decoded > 0, "and some get through");
    }
    TEST_MAIN_END();
}
