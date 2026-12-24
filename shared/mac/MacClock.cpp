#include "Services.h"
#include <time.h>
JL_BEGIN
namespace {
struct MacClock final : Clock {
    WallTime wall() const override { return std::chrono::time_point_cast<WallTime::duration>(std::chrono::system_clock::now()); }
    MonoTime awake() const override { return MonoTime(clock_gettime_nsec_np(CLOCK_UPTIME_RAW)); }              // mach_absolute_time
    MonoTime continuous() const override { return MonoTime(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)); }      // mach_continuous_time
};
}
std::shared_ptr<Clock> makeClock() { return std::make_shared<MacClock>(); }
JL_END
