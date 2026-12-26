//
//  IntakeLogFileTests.cpp
//  foo_jl_intake
//

#include "intake/IntakeLogFile.h"

#include "common/tests/Fakes.h"
#include "intake/tests/Suite.h"

using namespace jl;
using namespace jl::intake;

namespace {

// Two hours before UTC.
struct Calendar final : LocalCalendar {
    CivilTime local(WallTime t) const override { return utcCivil(t - std::chrono::hours(2)); }
    WallTime startOfDay(Date d) const override { return fromUtc({d}); }
    std::string displayDate(WallTime) const override { return "not this one"; }
};

void testLines(path::Style style) {
    g_context = style == kWindows ? "windows" : "posix";
    const std::string folder = style == kWindows ? "C:\\Users\\me\\Logs\\foobar2000" : "/Users/me/Logs/foobar2000";
    const std::string path = path::join(folder, "jl_intake.log", style);
    const auto clock = std::make_shared<ManualClock>(*parseIso8601("2026-12-27T01:05:07.042999Z"));
    const auto files = std::make_shared<MemoryFiles>(clock, style);
    LogFile log({path, files, clock, std::make_shared<Calendar>(), style});
    CHECK(!files->exists(folder), "nothing before the first line");
    log.append(LogLevel::Info, "[intake] one");
    clock->setWall(*parseIso8601("2026-12-27T11:15:00Z"));
    log.append(LogLevel::Error, "[intake] \xC5\x99 two");
    log.append(LogLevel::Debug, "");
    CHECK_EQ(files->textAt(path).value_or("no file"),
             "2026-12-26 23:05:07.042 [intake] one\n"
             "2026-12-27 09:15:00.000 ERROR [intake] \xC5\x99 two\n"
             "2026-12-27 09:15:00.000 \n",
             "the local time, cut to milliseconds");
    files->failCall(1);
    log.append(LogLevel::Info, "lost");
    log.append(LogLevel::Info, "kept");
    CHECK(files->textAt(path)->ends_with("000 \n2026-12-27 09:15:00.000 kept\n"), "a line that can't be written is lost alone");
}

} // namespace

TEST(lines) {
    testLines(kPosix);
    testLines(kWindows);
}
