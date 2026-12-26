//
//  IntakeProcessFilesTests.cpp
//  foo_jl_intake
//
//  The names of a child's output files.
//

#include "intake/IntakeProcessFiles.h"
#include "intake/tests/Suite.h"

using namespace jl::intake;

TEST(names) {
    g_context = "names";
    ProcessSpec spec;
    OutputFileNames names;
    CHECK(outputFileNames(spec, 42, 7, 1700000000123, names) && names.out == "intake-42-7-1700000000123.out" &&
              names.err == "intake-42-7-1700000000123.err",
          "made up");
    spec.stdoutFileName = "execute-1.json";
    CHECK(outputFileNames(spec, 42, 7, 1, names) && names.out == "execute-1.json" && names.err == "intake-42-7-1.err",
          "the caller's for stdout");
    spec.stderrFileName = "execute-1.json";
    CHECK(!outputFileNames(spec, 42, 7, 1, names), "one name for both");
    spec.stderrToDevNull = true;
    CHECK(outputFileNames(spec, 42, 7, 1, names) && names.err.empty(), "unless stderr is dropped");
}

TEST(plain) {
    g_context = "plain";
    const auto allowed = [](const std::string &name, jl::path::Style style) {
        OutputFileNames names;
        ProcessSpec out, err;
        out.stdoutFileName = name;
        err.stderrFileName = name;
        const bool one = outputFileNames(out, 1, 1, 1, names, style);
        CHECK(outputFileNames(err, 1, 1, 1, names, style) == one, "the same rule for both");
        return one;
    };
    for (const std::string &wrong : {std::string("."), std::string(".."), std::string("a/b"), std::string("/a"),
                                    std::string("a\0b", 3)}) {
        CHECK(!allowed(wrong, kPosix) && !allowed(wrong, kWindows), "no plain file name");
    }
    for (const std::string wrong : {"a\\b", "C:a", "a:b"}) {
        CHECK(allowed(wrong, kPosix) && !allowed(wrong, kWindows), "a separator, a drive or a stream on Windows");
    }
    CHECK(allowed("a..b", kPosix) && allowed("a..b", kWindows), "dots inside");
}

TEST(owner) {
    g_context = "owner";
    CHECK_EQ(outputFileOwner("intake-42-7-1700000000123.out"), 42, "stdout");
    CHECK_EQ(outputFileOwner("intake-42-7-1.err"), 42, "stderr");
    CHECK_EQ(outputFileOwner("intake-2147483647-1-999999999999999999.out"), 2147483647, "the largest");
    for (const char *other : {"intake-2147483648-1-1.out", "intake-0-1-1.out", "intake--1-1-1.out", "intake-42-7.out",
                              "intake-42-7-1", "intake-42-7-1.OUT", "intake-42-7-1.json", "intake-42-7-1.out2",
                              "intake-42-7-1-2.out", "intake-42-1234567890123456789-1.out", "intake-a-7-1.out",
                              "Intake-42-7-1.out", "execute-42-7-1.out", "intake-", ""}) {
        CHECK_EQ(outputFileOwner(other), 0, "not one of ours");
    }
}
