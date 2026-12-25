//
//  Reference.h
//  foo_jl_vectorscope_mac
//
//  What the tests that compare with fixtures/ share: reading, recording and
//  comparing texts, and the stored values that every setting is tried with.
//
//  To record: JL_RECORD=1 ./Scripts/run_tests.sh, on code known to be right:
//  after a system update that is the last commit before the change in question.
//

#pragma once

#import <Foundation/Foundation.h>
#include "TestHarness.h"
#include <cmath>
#include <cstdint>
#include <cstdlib>
#include <initializer_list>
#include <sstream>
#include <string>
#include <utility>

inline bool g_recording = false;
inline bool g_sameSystem = false;   // as the one in recorded-on.txt

inline NSString *fixture(const std::string& name) { return [NSString stringWithUTF8String:(std::string(JL_FIXTURES "/") + name).c_str()]; }

inline std::string systemName() {
    const NSOperatingSystemVersion v = NSProcessInfo.processInfo.operatingSystemVersion;
#if defined(__arm64__)
    const char* cpu = "arm64";
#else
    const char* cpu = "x86_64";
#endif
    std::ostringstream s;
    s << "macOS " << v.majorVersion << "." << v.minorVersion << "." << v.patchVersion << " " << cpu << "\n";
    return s.str();
}

// Any struct like the SDK's GUID, as {8-4-4-4-12}.
template <class Guid> std::string guidText(const Guid& g) {
    char text[40];
    snprintf(text, sizeof text, "{%08X-%04X-%04X-%02X%02X-%02X%02X%02X%02X%02X%02X}", (unsigned)g.Data1, g.Data2, g.Data3, g.Data4[0], g.Data4[1],
             g.Data4[2], g.Data4[3], g.Data4[4], g.Data4[5], g.Data4[6], g.Data4[7]);
    return text;
}

inline std::string readText(const std::string& name) {
    NSData *d = [NSData dataWithContentsOfFile:fixture(name)];
    return d ? std::string((const char*)d.bytes, d.length) : std::string();
}

inline void fail(const std::string& what) {
    g_failures++;
    printf("FAIL [%s] %s\n", g_context.c_str(), what.c_str());
}

inline void write(NSData *data, const std::string& name) {
    g_checks++;
    if (![data writeToFile:fixture(name) atomically:YES]) fail("can't write " + name);
}

inline bool sameWord(const std::string& got, const std::string& want) {
    if (got == want) return true;
    if (g_sameSystem) return false;
    char *gotEnd = nullptr, *wantEnd = nullptr;
    const double a = std::strtod(got.c_str(), &gotEnd), b = std::strtod(want.c_str(), &wantEnd);
    if (gotEnd == got.c_str() || *gotEnd || wantEnd == want.c_str() || *wantEnd) return false;
    return std::fabs(a - b) <= 1e-4;
}

// Lines of words; every line is a check.
inline void compareText(const std::string& got, const std::string& name) {
    if (g_recording) {
        write([NSData dataWithBytes:got.data() length:got.size()], name);
        return;
    }
    std::istringstream gotLines(got), wantLines(readText(name));
    std::string g, w;
    int line = 0;
    for (;;) {
        const bool moreGot = (bool)std::getline(gotLines, g), moreWant = (bool)std::getline(wantLines, w);
        if (!moreGot && !moreWant) break;
        ++line;
        g_checks++;
        bool same = moreGot && moreWant;
        std::istringstream gotWords(g), wantWords(w);
        while (same) {
            std::string a, b;
            const bool moreA = (bool)(gotWords >> a), moreB = (bool)(wantWords >> b);
            if (!moreA && !moreB) break;
            same = moreA && moreB && sameWord(a, b);
        }
        if (!same) {
            fail(name + ":" + std::to_string(line) + "\n  got      " + (moreGot ? g : "(end)") +
                 "\n  expected " + (moreWant ? w : "(end)"));
        }
    }
    CHECK(line > 0, "the reference text isn't empty");
}

struct StoredValues { const char* key; std::initializer_list<int64_t> values; };
constexpr int64_t kHuge = (int64_t(1) << 32) + 5;

// Every key, with values in its range, at its ends and outside.
inline const StoredValues kStoredValues[] = {
    { "scope_style", { -1, 0, 1, 2, kHuge } },
    { "draw_mode", { -1, 0, 1, 2, kHuge } },
    { "trace_color_mode", { -1, 0, 1, 2, kHuge } },
    { "dot_size", { -1, 0, 1, 9, 10, 25, 80, 81, kHuge } },
    { "persistence_ms", { -1, 0, 19, 20, 500, 2000, 2001, kHuge } },
    { "brightness", { -1, 0, 50, 100, 101, kHuge } },
    { "auto_gain", { -1, 0, 1, 2, kHuge } },
    { "gain_db", { -1, 0, 12, 36, 37, kHuge } },
    { "show_correlation", { -1, 0, 1, 2, kHuge } },
    { "correlation_mode", { -1, 0, 1, 2, kHuge } },
    { "correlation_position", { -1, 0, 1, 2, 3, 4, 5, kHuge } },
    { "correlation_bar_thickness", { -1, 3, 4, 10, 24, 25, kHuge } },
    { "integration_ms", { -1, 99, 100, 500, 3000, 3001, kHuge } },
    { "correlation_range_hold_ms", { -1, 0, 1, 1000, 5000, 5001, kHuge } },
    { "xover_low_hz", { -1, 39, 40, 300, 1000, 1001, kHuge } },
    { "xover_high_hz", { -1, 999, 1000, 4000, 12000, 12001, kHuge } },
    { "show_grid", { -1, 0, 1, 2, kHuge } },
    { "show_labels", { -1, 0, 1, 2, kHuge } },
    { "grid_opacity", { -1, 0, 50, 100, 101, kHuge } },
    { "glass_background", { -1, 0, 1, 2, kHuge } },
    // Above 2 the dark colours are drawn while the appearance stays inherited.
    { "color_mode", { -1, 0, 1, 2, 3, kHuge } },
    { "trace_color_light", { -1, 0, 0x80112233, kHuge } },
    { "bg_color_light", { -1, 0, 0x80112233, kHuge } },
    { "grid_color_light", { -1, 0, 0x80112233, kHuge } },
    { "trace_color_dark", { -1, 0, 0x80112233, kHuge } },
    { "bg_color_dark", { -1, 0, 0x80112233, kHuge } },
    { "grid_color_dark", { -1, 0, 0x80112233, kHuge } },
    { "band_low_color_light", { -1, 0, 0x80112233, kHuge } },
    { "band_mid_color_light", { -1, 0, 0x80112233, kHuge } },
    { "band_high_color_light", { -1, 0, 0x80112233, kHuge } },
    { "band_low_color_dark", { -1, 0, 0x80112233, kHuge } },
    { "band_mid_color_dark", { -1, 0, 0x80112233, kHuge } },
    { "band_high_color_dark", { -1, 0, 0x80112233, kHuge } },
};
