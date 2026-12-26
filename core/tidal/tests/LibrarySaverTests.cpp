// Where ffmpeg is looked for. What the saver does is in ../fb2k/tests/SaveScenarios.h.
#include "tidal/LibrarySaver.h"
#include "common/tests/Check.h"
#include "common/tests/Fakes.h"

using namespace jl;
using namespace jl::tidal;

TEST(findingFfmpeg) {
    MemoryFiles files;
    FakeProcesses processes;
    processes.install("ffmpeg", "C:\\tools\\ffmpeg.exe");
    const auto found = [&](path::Style style) { return findFfmpeg(files, processes, style).value_or("none"); };
    CHECK_EQ(found(path::Style::Posix), "none");
    // The later ones go before.
    for (const char *place : {"/usr/bin/ffmpeg", "/usr/local/bin/ffmpeg", "/opt/homebrew/bin/ffmpeg"}) {
        files.addFile(place, "");
        files.setExecutable(place);
        CHECK_EQ(found(path::Style::Posix), place);
    }
    CHECK_EQ(found(path::Style::Windows), "C:\\tools\\ffmpeg.exe");
}
