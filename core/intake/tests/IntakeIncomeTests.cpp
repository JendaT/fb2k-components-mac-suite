//
//  IntakeIncomeTests.cpp
//  foo_jl_intake
//
//  Unit tests for IntakeIncome: the `income --json` data shape (doc 03 v1.2,
//  CR-004.7): a valid list, unknown fields ignored, unusable entries
//  skipped, `exists` false kept, and data that is not an array. Synthetic
//  paths only.
//

#include "intake/IntakeEnvelope.h"
#include "intake/IntakeIncome.h"
#include "intake/tests/Suite.h"
#include "intake/IntakeJson.h"

#include <string>

using namespace jl::intake;
using jl::Json;

static IncomeParseResult parse(const char *json, jl::path::Style style = kPosix) {
    return parseIncomeFolders(parseJsonValue(json), style);
}

static void testValid() {
    g_context = "valid";
    IncomeParseResult r = parse(R"([{"name":"dump","path":"/fixture/income/dump","exists":true},
                                    {"name":"shop","path":"/fixture/income/shop","exists":true,"extra":1},
                                    {"name":"offline","path":"/fixture/income/offline","exists":false}])");
    CHECK(r.ok && r.error.empty(), "an array parses");
    CHECK_EQ(r.folders.size(), 3, "three folders");
    CHECK_EQ(r.skipped, 0, "none skipped");
    CHECK(r.folders.size() == 3 && r.folders[0].name == "dump" && r.folders[0].path == "/fixture/income/dump" &&
              r.folders[0].exists,
          "the first folder, in file order");
    CHECK(r.folders.size() == 3 && r.folders[1].name == "shop", "an unknown field is ignored");
    CHECK(r.folders.size() == 3 && !r.folders[2].exists && r.folders[2].path == "/fixture/income/offline",
          "a missing folder is kept, with exists false");
    IncomeParseResult empty = parse("[]");
    CHECK(empty.ok && empty.folders.empty(), "an empty array is a valid empty list");
}

static void testUnusable() {
    g_context = "unusable";
    IncomeParseResult r = parse(R"([{"name":"no-path"},
                                    {"name":"relative","path":"income/dump"},
                                    {"name":"number","path":7},
                                    "a string",
                                    {"path":"/fixture/income/plain"},
                                    {"name":"odd-exists","path":"/fixture/income/odd","exists":"yes"}])");
    CHECK(r.ok, "still a list");
    CHECK_EQ(r.skipped, 4, "no path, a relative path, a number and a non-object are skipped");
    CHECK(r.folders.size() == 2 && r.folders[0].path == "/fixture/income/plain" && r.folders[0].name.empty() &&
              r.folders[0].exists,
          "no name: empty; no exists: true");
    CHECK(r.folders.size() == 2 && r.folders[1].exists, "an exists that is not a boolean counts as true");
    CHECK(parse("[{\"path\":\"/fixture/income/a\",\"exists\":0}]").folders[0].exists,
          "the number 0 is not a JSON boolean");
}

static void testNotArray() {
    g_context = "not-array";
    IncomeParseResult obj = parse(R"({"path":"/fixture/income/dump"})");
    CHECK(!obj.ok && obj.error == "income data is not an array" && obj.folders.empty(), "an object fails");
    IncomeParseResult null = parseIncomeFolders(parseJsonValue("[null]").asArray()->front());
    CHECK(!null.ok && null.error == "income data is null", "JSON null (exit 2's data) fails");
    IncomeParseResult none = parseIncomeFolders(Json());
    CHECK(!none.ok && !none.error.empty(), "nil fails");
}

static void testAbsolute() {
    g_context = "absolute";
    const char *list = R"([{"path":"/fixture/income"}, {"path":"D:\\Music\\Income"}, {"path":"D:/Income"},
                           {"path":"\\\\nas\\music\\income"}, {"path":"D:Income"}, {"path":"\\Income"}])";
    IncomeParseResult r = parse(list);
    CHECK(r.folders.size() == 1 && r.folders[0].path == "/fixture/income" && r.skipped == 5, "from the root folder");
    r = parse(list, kWindows);
    CHECK(r.folders.size() == 3 && r.skipped == 3 && r.folders[0].path == "D:\\Music\\Income" &&
              r.folders[1].path == "D:/Income" && r.folders[2].path == "\\\\nas\\music\\income",
          "on Windows a drive or a share, as the CLI spelled it");
}

TEST(suite) {
    testValid();
    testUnusable();
    testNotArray();
    testAbsolute();
}
