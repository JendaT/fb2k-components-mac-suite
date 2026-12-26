//
//  FakeServices.h
//  foo_wave_seekbar_mac
//
//  The services of core's SDK layer in a test: the real clock and queues of
//  the Mac, settings and console through FakeHost.h. Needs in TEST_DEPS:
//  ../../core/fb2k/SdkServices.cpp ../../shared/mac/MacClock.cpp ../../shared/mac/MacExecutor.mm
//

#pragma once

#include "fb2k/SdkServices.h"
#include "Services.h"
#include "wave_seekbar/fb2k/SeekbarServices.h"

namespace fakeservices {
// Set before the first use: a clock and an executor of the test's own
inline std::shared_ptr<jl::Clock> clock;
inline std::shared_ptr<jl::Executor> executor;
// The same: none unless the test sets it
inline std::shared_ptr<jl::Files> files;
inline std::shared_ptr<jl::TextMeasurer> text;
}

const jl::Services& jl::wave_seekbar::services() {
    static const Services made = [] {
        Services s;
        s.clock = fakeservices::clock ? fakeservices::clock : makeClock();
        s.executor = fakeservices::executor ? fakeservices::executor : makeExecutor();
        s.files = fakeservices::files;
        s.text = fakeservices::text;
        s.settings = fb2kx::makeSettingsStore();
        s.log = fb2kx::makeConsoleLog("[WaveSeek]");
        return s;
    }();
    return made;
}
