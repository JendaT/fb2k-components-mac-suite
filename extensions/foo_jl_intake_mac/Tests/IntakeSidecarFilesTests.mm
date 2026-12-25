//
//  IntakeSidecarFilesTests.mm
//  foo_jl_intake_mac
//
//  The Mac's file access for sidecars on real folders, and which errno says
//  that a share is gone. IntakeSidecarMembersTests has the rest.
//
// TEST_DEPS: src/Core/IntakeSidecarMembers.mm src/Core/IntakeEnvelope.mm
// TEST_DEPS: src/Core/IntakeDecorationMap.mm src/Core/IntakeReviewRule.mm
// TEST_DEPS: src/Core/IntakeGroupBadge.mm
//
// Compiled standalone under ASan+UBSan; see Scripts/run_tests.sh.
//

#include "../src/Core/IntakeDecorationMap.h"
#include "../src/Core/IntakeSidecarFiles.h"
#include "../src/Core/IntakeStatusModel.h"
#include "MockCliSupport.h"
#include "TestHarness.h"
#include "intake/IntakePath.h"

#include <cerrno>
#include <string>
#include <vector>

using namespace intake;

static std::string sidecarJson(const std::vector<std::string> &paths) {
    std::string files;
    for (const std::string &p : paths) {
        if (!files.empty()) files += ",";
        files += "{\"path\":\"" + p + "\",\"audio_hash\":\"pcmsha1:00\",\"tags\":{\"title\":\"Test\"}}";
    }
    return "{\"schema\":1,\"id\":\"itk_x\",\"virtual\":true,\"files\":[" + files + "],\"status\":\"new\"}\n";
}

static IntakeRecord record(const std::string &id, const std::string &rootPath, IntakeStatus status,
                           bool verified = false) {
    IntakeRecord r;
    r.id = id;
    r.rootPath = rootPath;
    normalizePath(rootPath, r.rootKey);
    r.status = status;
    r.hasPlaced = status == IntakeStatus::Placed;
    r.placedVerified = verified;
    return r;
}

static void testErrors() {
    g_context = "errors";
    int unreachable = 0;
    for (int e : {ETIMEDOUT, ENOTCONN, EIO, EHOSTDOWN, EHOSTUNREACH, ENETDOWN, ENETUNREACH, ECONNRESET, ECONNABORTED,
                  ESTALE}) {
        if (isShareUnreachableError(e)) unreachable++;
    }
    CHECK(unreachable == 10 && !isShareUnreachableError(ENOENT) && !isShareUnreachableError(EACCES) &&
              !isShareUnreachableError(0),
          "share errors stop the load; a missing or forbidden folder does not");
    CHECK(sidecarFileError(0).kind == jl::ErrorKind::None && sidecarFileError(0).code == 0, "no error");
    CHECK(sidecarFileError(ENOTDIR).kind == jl::ErrorKind::NotFound && sidecarFileError(EFBIG).kind == jl::ErrorKind::TooLarge &&
              sidecarFileError(EACCES).kind == jl::ErrorKind::Failed && sidecarFileError(ESTALE).kind == jl::ErrorKind::Unreachable,
          "the kinds of the others");
}

static void testPosix() {
    g_context = "posix";
    SidecarFileAccess &fs = posixSidecarFileAccess();
    std::string dir = mock::newDir("members");
    CHECK(!dir.empty(), "temp directory");
    std::string singles = dir + "/Singles";
    std::string album = dir + "/Fixture Artist - Test Album";
    mkdir(singles.c_str(), 0755);
    mkdir(album.c_str(), 0755);
    mock::writeFile(album + "/.intake.json", "{\"schema\":1}\n");
    mock::writeFile(album + "/01.wav", "");
    mock::writeFile(singles + "/.intake.itk_00000071.json", sidecarJson({"Fixture Artist - One.wav"}));
    mock::writeFile(singles + "/.intake.itk_00000072.json", sidecarJson({"Fixture Artist - Two.wav"}));
    mock::writeFile(singles + "/.intake.itk_00000073.json", sidecarJson({"Fixture Artist - Three.wav"}));
    mock::writeFile(singles + "/Fixture Artist - One.wav", "");

    std::vector<std::string> names;
    jl::Error posixError;
    CHECK(fs.listDirectory(singles, names, posixError) && names.size() == 4, "listing returns the four entries");
    bool dots = false;
    for (const std::string &n : names) dots = dots || n == "." || n == "..";
    CHECK(!dots, "no . or .. entries");
    CHECK(!fs.listDirectory(dir + "/missing", names, posixError) && names.empty(), "a missing directory fails");
    std::string contents;
    CHECK(fs.readFile(album + "/.intake.json", contents, posixError) && contents == "{\"schema\":1}\n", "readFile");
    CHECK(!fs.readFile(album + "/missing.json", contents, posixError) && contents.empty(), "a missing file fails");

    MemberLoadStats stats;
    MemberTable t = loadMembers({record("itk_00000070", album, IntakeStatus::Resolved),
                                 record("itk_00000071", singles, IntakeStatus::New),
                                 record("itk_00000072", singles, IntakeStatus::Proposed),
                                 record("itk_00000073", singles, IntakeStatus::Approved)},
                                fs, nullptr, statusHasVisual, &stats);
    CHECK(t["itk_00000070"].kind == MemberKind::WholeDirectory, "posix: whole-directory album");
    CHECK(t["itk_00000071"].kind == MemberKind::Members && t["itk_00000072"].kind == MemberKind::Members &&
              t["itk_00000073"].kind == MemberKind::Members,
          "posix: three singles");
    CHECK(t["itk_00000073"].relativePaths == std::vector<std::string>{"Fixture Artist - Three.wav"},
          "posix: the third single's member");
    CHECK(stats.directoriesListed == 1 && stats.directoriesAssumed == 1 && stats.sidecarReads == 3,
          "posix: one listing (the lone album is assumed), three reads");
    jl::Error error;
    CHECK(!fs.listDirectory(dir + "/missing", names, error) && error.code == ENOENT &&
              error.kind == jl::ErrorKind::NotFound && error.message == "No such file or directory",
          "posix: a failed listing's error");
    CHECK(!fs.readFile(dir + "/missing.json", contents, error) && error.code == ENOENT,
          "posix: a failed read's error");
}

int main(void) {
    atexit(mock::removeTempRoot);
    @autoreleasepool {
        testErrors();
        testPosix();
    }
    mock::removeTempRoot();
    TEST_MAIN_END();
}
