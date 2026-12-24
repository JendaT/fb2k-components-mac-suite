#include "Services.h"
#include <windows.h>
#include <realtimeapiset.h>
JL_BEGIN
namespace {
using InterruptTime = void(WINAPI*)(PULONGLONG);

// The precise functions came with Windows 10. The others move on in steps of up to 16 ms.
InterruptTime find(const char* precise, InterruptTime fallback) {
    const HMODULE module = GetModuleHandleW(L"kernelbase.dll");
    const FARPROC f = module ? GetProcAddress(module, precise) : nullptr;
    return f ? reinterpret_cast<InterruptTime>(reinterpret_cast<void*>(f)) : fallback;
}
void WINAPI unbiased(PULONGLONG t) { QueryUnbiasedInterruptTime(t); }
void WINAPI ticks(PULONGLONG t) { *t = GetTickCount64() * 10000; }

struct WinClock final : Clock {
    WallTime wall() const override { return std::chrono::time_point_cast<WallTime::duration>(std::chrono::system_clock::now()); }
    MonoTime awake() const override { return read(awake_); }
    MonoTime continuous() const override { return read(continuous_); }
private:
    static MonoTime read(InterruptTime f) {
        ULONGLONG t = 0;                                           // units of 100 ns
        f(&t);
        return MonoTime(static_cast<std::int64_t>(t) * 100);
    }
    const InterruptTime awake_ = find("QueryUnbiasedInterruptTimePrecise", unbiased);
    const InterruptTime continuous_ = find("QueryInterruptTimePrecise", find("QueryInterruptTime", ticks));
};
}
std::shared_ptr<Clock> makeClock() { return std::make_shared<WinClock>(); }
JL_END
