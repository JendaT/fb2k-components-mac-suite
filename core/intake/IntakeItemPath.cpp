//
//  IntakeItemPath.cpp
//  foo_jl_intake
//

#include "intake/IntakeItemPath.h"

#include <string>

#include "common/Text.h"
#include "intake/IntakeLog.h"

JL_COMPONENT_BEGIN(intake)

namespace {

std::string millis(uint64_t micros) {
    return std::to_string(micros / 1000) + " ms";
}

// A UUID comes from an item's path and may be anything.
std::string logLine(std::string line) {
    constexpr size_t kLongest = 255;
    if (line.size() > kLongest) line.resize(kLongest);
    return line;
}

} // anonymous namespace

ItemPathKind itemPathKind(std::string_view path, path::Style style) {
    if (path::isAbsolute(path, style) || text::startsWithAsciiCase(path, "file://")) return ItemPathKind::Native;
    if (style == path::Style::Posix && text::startsWithAsciiCase(path, "mac-volume://")) return ItemPathKind::MacVolume;
    return ItemPathKind::None;
}

bool mayConvert(const SlowVolumeGuard &guard, const NativePathMenuBudget *budget, std::string_view uuid) {
    return !guard.isSlow(uuid) && (budget == nullptr || budget->allows(uuid));
}

void noteConversion(SlowVolumeGuard &guard, NativePathMenuBudget *budget, std::string_view uuid, uint64_t micros,
                    uint64_t generation) {
    if (budget != nullptr && budget->note(uuid, micros)) {
        logDebug(logLine("native path: mac-volume " + std::string(uuid) +
                         " refused for the rest of this menu or census after " +
                         std::to_string(budget->slowCalls(uuid)) + " conversions over " +
                         millis(kSlowNativePathMicros) + " (" + millis(budget->slowMicros(uuid)) +
                         " in all, the last " + millis(micros) + ")"));
    }
    if (guard.noteCall(uuid, micros, generation)) {
        logInfo(logLine("mac-volume " + std::string(uuid) + ": " + std::to_string(kSlowCallsToMark) +
                        " path conversions in a row took over " + millis(kSlowNativePathMicros) + " (the last " +
                        millis(micros) + "); its rows get no tint until the next mount, unmount or Refresh"));
    }
}

bool forgetSlowVolumes(SlowVolumeGuard &guard, const char *why) {
    const size_t slow = guard.slowCount();
    guard.reset();
    if (slow) logInfo(std::string(why) + ": " + std::to_string(slow) + " slow mac-volume(s) get tints again");
    return slow != 0;
}

JL_COMPONENT_END
