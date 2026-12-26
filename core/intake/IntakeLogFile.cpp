//
//  IntakeLogFile.cpp
//  foo_jl_intake
//

#include "intake/IntakeLogFile.h"

JL_COMPONENT_BEGIN(intake)

void LogFile::append(LogLevel level, const char *message) {
    const WallTime now = place_.clock->wall();
    const auto fraction = now - std::chrono::floor<std::chrono::seconds>(now);
    std::string line = iso8601(fromUtc(place_.calendar->local(now)) + fraction, 3);  // "2026-12-26T09:05:07.042Z"
    line[line.find('T')] = ' ';
    line.back() = ' ';
    if (level == LogLevel::Error) line += "ERROR ";
    line += message;
    line += '\n';
    const std::lock_guard lock(mutex_);
    if (!folderMade_) {
        (void)place_.files->makeFolder(std::string(path::parent(place_.path, place_.style)), true);
        folderMade_ = true;
    }
    (void)place_.files->append(place_.path, ByteView(reinterpret_cast<const std::uint8_t *>(line.data()), line.size()));
}

JL_COMPONENT_END
