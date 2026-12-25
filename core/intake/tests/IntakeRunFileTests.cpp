//
//  IntakeRunFileTests.cpp
//  foo_jl_intake
//
//  The names of a run's files.
//

#include "intake/IntakeRunFile.h"
#include "intake/tests/Suite.h"

using namespace jl::intake;

TEST(names) {
    g_context = "names";
    const std::string stem = "tagwrite-20260102-030405-006-2";
    CHECK(isRunStem(stem) && isTagWriteStem(stem), "a tag write");
    CHECK(isRunStem("execute-a") && !isTagWriteStem("execute-a"), "a run");
    CHECK(runFileName(stem) == stem + ".run" && runOutputName(stem) == stem + ".json" && runTempName(stem) == stem + ".tmp",
          "its three files");
    const std::string token(64, 'a');
    CHECK(isRunStem("execute-" + token) && !isRunStem("execute-" + token + "a"), "64 characters at most");
    for (const std::string wrong : {"execute-", "tagwrite-", "execute", "", "Execute-a", "execute-a.b", "execute-a/b",
                                    "execute-a b", "intake-1-2-3", "execute-\xC3\xA9"}) {
        CHECK(!isRunStem(wrong) && !isTagWriteStem(wrong), "not a stem");
    }
}

TEST(parsed) {
    g_context = "parsed";
    const struct {
        const char *name;
        RunFileKind kind;
    } ours[] = {{"execute-a1.run", RunFileKind::Run}, {"execute-a1.json", RunFileKind::Output}, {"execute-a1.tmp", RunFileKind::Temp}};
    for (const auto &f : ours) {
        std::string stem;
        RunFileKind kind = f.kind == RunFileKind::Run ? RunFileKind::Temp : RunFileKind::Run;
        CHECK(parseRunFileName(f.name, stem, kind) && kind == f.kind, "one of ours");
        CHECK_EQ(stem, "execute-a1", "its stem");
    }
    for (const char *other : {"execute-a1", "execute-a1.out", "execute-a1.RUN", "execute-.run", ".run", "", "intake-1-2-3.out",
                              "tagchoices-1.json", "execute-a.b.run"}) {
        std::string stem = "kept";
        RunFileKind kind = RunFileKind::Temp;
        CHECK(!parseRunFileName(other, stem, kind) && stem == "kept" && kind == RunFileKind::Temp, "none of ours");
    }
}
