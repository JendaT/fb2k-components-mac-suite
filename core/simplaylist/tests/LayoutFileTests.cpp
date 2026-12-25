//
//  LayoutFileTests.cpp
//  foo_simplaylist_mac
//
//  The layout file: its exact form, each validation rule, and what bad bytes can do. fixtures/layout-files.tsv is the
//  record that the component's Tests/StoredGroupsTests.mm holds its own layouts to.
//

#define _CRT_SECURE_NO_WARNINGS  // getenv
#include "../LayoutFile.h"
#include "FixtureFile.h"
#include "common/Json.h"

#include <random>

using namespace jl;
using namespace jl::simplaylist;
using layoutfile::Document;

namespace {

Document sample() {
    Document document;
    document.spec = std::string("[%artist% - ][%album%]\0[Disc %discnumber%]\0" "0", 44);
    document.itemCount = 40;
    document.fingerprint = 0xa1b2c3d4e5f60718ull;
    document.groupStarts = {0, 12, 23};
    document.groupHeaders = {"M\xC3\xA1tti / Album", "\"Quoted\"\n", ""};
    document.groupDurations = {2412.3, 0, 180.5};
    document.subgroupStarts = {14, 20};
    document.subgroupHeaders = {"Disc 1", "Disc 2"};
    return document;
}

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

std::string describe(const Document &document) {
    char fingerprint[17];
    std::snprintf(fingerprint, sizeof(fingerprint), "%016llx", (unsigned long long)document.fingerprint);
    auto index = [](std::uint64_t value) { return std::to_string(value); };
    auto quoted = [](const std::string &value) { return "\"" + value + "\""; };
    return std::to_string(document.itemCount) + "|" + fingerprint + "|" + document.spec + "|" + listed(document.groupStarts, index) +
           "|" + listed(document.groupHeaders, quoted) + "|" + listed(document.groupDurations, number) + "|" +
           listed(document.subgroupStarts, index) + "|" + listed(document.subgroupHeaders, quoted);
}

// Everything the row arithmetic relies on.
void checkUsable(const Document &document, const char *what) {
    auto rising = [&](const std::vector<std::uint64_t> &starts) {
        for (std::size_t i = 0; i < starts.size(); i++) {
            if (starts[i] >= document.itemCount || (i > 0 && starts[i] <= starts[i - 1])) return false;
        }
        return true;
    };
    CHECK(!document.groupStarts.empty() && document.groupStarts[0] == 0 && rising(document.groupStarts), what);
    CHECK(rising(document.subgroupStarts), what);
    CHECK_EQ(document.groupHeaders.size(), document.groupStarts.size(), what);
    CHECK_EQ(document.groupDurations.size(), document.groupStarts.size(), what);
    CHECK_EQ(document.subgroupHeaders.size(), document.subgroupStarts.size(), what);
}

// The sample with one field replaced by this JSON, or without it.
std::optional<Document> withField(const char *field, const char *json) {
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
    CHECK(layoutfile::decode(golden) == sample(), "and back, the NUL characters too");

    g_context = "layout files";
    fixture::checkTable("layout-files.tsv", 1, [](const fixture::Fields &in) {
        const std::optional<Document> document = layoutfile::decode(in[0]);
        if (!document) return fixture::Fields{"none"};
        const std::string again = layoutfile::encode(*document).value_or("nothing");
        return fixture::Fields{describe(*document), again == in[0] ? "the same" : again};
    });

    g_context = "durations";
    {
        Document document;
        document.itemCount = 4000;
        document.fingerprint = 7;
        for (int i = 0; i < 4000; i++) {
            document.groupStarts.push_back((std::uint64_t)i);
            document.groupHeaders.push_back("h");
            document.groupDurations.push_back(std::floor((i * 37.77 + 0.003) * 10) / 10);
        }
        const std::optional<std::string> file = layoutfile::encode(document);
        CHECK(file && layoutfile::decode(*file) == document, "the very same doubles come back");
        CHECK(file->find("\"fp\":\"0000000000000007\"") != std::string::npos, "the fingerprint is padded");
    }

    g_context = "the encoder refuses";
    {
        CHECK(!layoutfile::encode({}), "nothing");
        Document uneven = sample();
        uneven.groupDurations.clear();
        CHECK(!layoutfile::encode(uneven), "no durations");
        uneven = sample();
        uneven.groupHeaders = {"one"};
        CHECK(!layoutfile::encode(uneven), "uneven headers");
        uneven = sample();
        uneven.subgroupHeaders.clear();
        CHECK(!layoutfile::encode(uneven), "uneven subgroups");
        Document notText = sample();
        notText.spec = "\xff\xfe";
        CHECK(!layoutfile::encode(notText), "a pattern that isn't UTF-8");
        notText = sample();
        notText.groupHeaders[1] = "\xC3";
        CHECK(!layoutfile::encode(notText), "a header that isn't UTF-8");
        notText = sample();
        notText.subgroupHeaders[1] = "\xED\xA0\x80";
        CHECK(!layoutfile::encode(notText), "a lone surrogate");
    }

    g_context = "each rule";
    {
        CHECK(withField("v", "2") == sample(), "the document itself passes");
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
        CHECK(withField("later", "[1]") == sample(), "a field from later is no reason to throw it away");
        CHECK(withField("gs", "[-0.0,12,23]") == sample(), "a start of minus zero is zero");
        CHECK(!layoutfile::decode(""), "an empty file");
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
            if (const std::optional<Document> document = layoutfile::decode(bad)) {
                decoded++;
                checkUsable(*document, "what comes back is usable");
                const std::optional<std::string> again = layoutfile::encode(*document);
                CHECK(again && layoutfile::decode(*again) == *document, "and can be written");
            } else {
                refused++;
            }
        }
        CHECK(refused > 0, "some are refused");
        CHECK(decoded > 0, "and some get through");
    }
    TEST_MAIN_END();
}
