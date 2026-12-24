//
//  OverlayTextPrintfTests.mm
//  foo_wave_seekbar_mac
//
//  The overlay's numbers and clocks against the same made with printf, as
//  released versions make them.
//

#include "TestSupport.h"
#include "wave_seekbar/OverlayText.h"

#include <cstdlib>
#include <random>

using namespace jl::wave_seekbar;

namespace {

std::string printfNumber(double v, int decimals, bool plus) {
    if (std::isnan(v)) return "—";
    if (std::isinf(v)) return v < 0 ? "−∞" : "+∞";
    char buf[32];
    std::snprintf(buf, sizeof buf, "%.*f", decimals, std::fabs(v));
    const double rounded = std::atof(buf);
    if (rounded == 0.0) return buf;
    if (v < 0) return std::string("−") + buf;
    return plus ? std::string("+") + buf : std::string(buf);
}

std::string printfClock(double seconds, bool tenths) {
    if (!(seconds > 0.0)) seconds = 0.0;
    const double t = tenths ? std::floor(seconds * 10.0 + 1e-9) / 10.0 : std::floor(seconds);
    const long whole = (long)t;
    const long h = whole / 3600, m = (whole / 60) % 60;
    const double s = t - (double)(whole - whole % 60);
    char buf[32];
    if (h > 0) {
        if (tenths) std::snprintf(buf, sizeof buf, "%ld:%02ld:%04.1f", h, m, s);
        else std::snprintf(buf, sizeof buf, "%ld:%02ld:%02ld", h, m, whole % 60);
    } else {
        if (tenths) std::snprintf(buf, sizeof buf, "%ld:%04.1f", whole / 60, s);
        else std::snprintf(buf, sizeof buf, "%ld:%02ld", whole / 60, whole % 60);
    }
    return buf;
}

std::string printfCentis(double seconds) {
    if (!(seconds > 0.0)) seconds = 0.0;
    const long long centis = std::llround(seconds * 100.0);
    const long long whole = centis / 100, h = whole / 3600, m = (whole / 60) % 60, s = whole % 60, c = centis % 100;
    char buf[40];
    if (h > 0) std::snprintf(buf, sizeof buf, "%lld:%02lld:%02lld.%02lld", h, m, s, c);
    else std::snprintf(buf, sizeof buf, "%lld:%02lld.%02lld", whole / 60, s, c);
    return buf;
}

void checkNumber(double v) {
    for (int decimals = 0; decimals <= 3; ++decimals) {
        for (bool plus : { false, true }) {
            const std::string is = overlay::formatNumber(v, decimals, plus), was = printfNumber(v, decimals, plus);
            CHECK(is == was, (is + " was " + was).c_str());
        }
    }
}

void checkClock(double v) {
    for (bool tenths : { false, true }) {
        const std::string is = overlay::formatClock(v, tenths), was = printfClock(v, tenths);
        CHECK(is == was, (is + " was " + was).c_str());
    }
    const std::string is = overlay::formatClockCentis(v), was = printfCentis(v);
    CHECK(is == was, (is + " was " + was).c_str());
}

} // namespace

int main() {
    std::mt19937_64 rng(11);
    TEST_CASE("numbers");
    for (double v : { 0.0, -0.0, 0.05, -0.05, 0.25, 0.5, 1.5, 2.5, -2.5, 0.125, 99.95, 9.995, 1e-300, 1e15, (double)NAN,
                      (double)INFINITY, -(double)INFINITY }) checkNumber(v);
    for (int i = 0; i < 5000; ++i) checkNumber(std::uniform_real_distribution<double>(-120.0, 120.0)(rng));
    for (int i = -400; i <= 400; ++i) checkNumber(i / 16.0);     // ties

    TEST_CASE("clocks");
    for (double v : { 0.0, -1.0, (double)NAN, 0.05, 9.95, 9.99, 9.995, 59.9, 59.95, 59.99, 59.995, 60.0, 599.99, 600.0,
                      3599.9, 3599.95, 3599.995, 3600.0, 35999.99, 36000.0, 359999.0, 1e9 }) checkClock(v);
    for (int i = 0; i < 5000; ++i) checkClock(std::uniform_real_distribution<double>(0.0, 700.0)(rng));
    for (int i = 0; i < 5000; ++i) checkClock(std::uniform_real_distribution<double>(0.0, 90000.0)(rng));
    for (int i = 0; i < 4000; ++i) checkClock(i / 40.0);
    return testsupport::summarize("OverlayTextPrintfTests");
}
