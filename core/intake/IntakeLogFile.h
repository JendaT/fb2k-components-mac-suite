//
//  IntakeLogFile.h
//  foo_jl_intake
//
//  Hidden option log_file (docs/hidden-options.md): mirrors every line that
//  reaches the console to a file, so in-app checks can be read without the
//  console window. A line that can't be written is lost without a word.
//  The first line of a session moves a file above kLogFileMaxBytes to
//  "<name>.1", in place of the one there.
//
//  Any thread.
//

#pragma once

#include <cstdint>
#include <memory>
#include <mutex>
#include <string>

#include "common/DateTime.h"
#include "common/Files.h"
#include "common/Path.h"
#include "intake/IntakeLog.h"

JL_COMPONENT_BEGIN(intake)

inline constexpr std::uint64_t kLogFileMaxBytes = 5 * 1024 * 1024;

// All of it is required.
struct LogFilePlace {
    std::string path;  // its folder is made with the first line
    std::shared_ptr<Files> files;
    std::shared_ptr<Clock> clock;
    std::shared_ptr<const LocalCalendar> calendar;
    path::Style style = path::kNative;
};

class LogFile {
public:
    explicit LogFile(LogFilePlace place) : place_(std::move(place)) {}

    // "2026-12-26 09:05:07.042 ERROR <message>", without the word for others.
    void append(LogLevel level, const char *message);

private:
    const LogFilePlace place_;
    std::mutex mutex_;
    bool begun_ = false;
};

JL_COMPONENT_END
