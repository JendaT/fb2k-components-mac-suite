//
//  IntakeTagChoicesFilesTests.mm
//  foo_jl_intake_mac
//
//  The choices files on the disk (Core/IntakeTagChoicesFiles.h): written
//  private to the user, only under their own names, and swept without
//  touching anything else.
//
// TEST_DEPS: src/Core/IntakeTagFlowRules.mm
//

#include "../src/Core/IntakeTagChoicesFiles.h"
#include "../src/Core/IntakeTagFlowRules.h"
#include "TestHarness.h"

#include <sys/stat.h>
#include <unistd.h>

#include <string>

using namespace intake;

static void testFiles() {
    g_context = "choices file";
    char tmpl[] = "/tmp/intake-tagflow-XXXXXX";
    const std::string root = mkdtemp(tmpl) ? std::string(tmpl) : std::string();
    CHECK(!root.empty(), "temp dir");
    const std::string dir = root + "/cache";
    std::string error;
    CHECK(writeTagChoicesFile(dir, tagChoicesFileName(1), "{\"changes\":[]}", error), "written, dir created");
    struct stat st;
    CHECK(stat((dir + "/tagchoices-1.json").c_str(), &st) == 0 && (st.st_mode & 0777) == 0600, "mode 0600");
    CHECK(stat(dir.c_str(), &st) == 0 && (st.st_mode & 0777) == 0700, "the dir 0700");
    CHECK(!writeTagChoicesFile(dir, "other.json", "{}", error), "only its own names");
    CHECK(writeTagChoicesFile(dir, tagChoicesFileName(2), "{}", error), "a second one");
    FILE *f = fopen((dir + "/execute-1.json").c_str(), "w");
    if (f) fclose(f);
    mkdir((dir + "/tagchoices-3.json").c_str(), 0700);  // not a regular file
    CHECK_EQ(sweepTagChoicesFiles(dir), 2, "the sweep deletes the two choices files");
    CHECK(stat((dir + "/execute-1.json").c_str(), &st) == 0 && stat((dir + "/tagchoices-3.json").c_str(), &st) == 0,
          "and nothing else");
    rmdir((dir + "/tagchoices-3.json").c_str());
    unlink((dir + "/execute-1.json").c_str());
    rmdir(dir.c_str());
    rmdir(root.c_str());
}

int main() {
    testFiles();
    TEST_MAIN_END();
}
