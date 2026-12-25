// The inputs that end the process at an assert of SoundTouch or at the address sanitizer, each in a child process.
#include <csignal>
#include <dlfcn.h>
#include <sys/wait.h>
#include <unistd.h>
#include "StretchEffect.h"
#include "common/tests/Check.h"

using namespace jl::effects_dsp;

namespace {

template <class Effect> void run(const cases::Case& c) {
    Effect effect(c.preset);
    cases::record(c, effect);
}

void runCase(const cases::Case& c) {
    if (c.effect == "pitch_shift") run<StretchEffect<PitchShiftParams, Stretch::Pitch>>(c);
    if (c.effect == "tempo_shift") run<StretchEffect<TempoShiftParams, Stretch::Tempo>>(c);
    if (c.effect == "rate_shift") run<StretchEffect<RateShiftParams, Stretch::Rate>>(c);
}

// What the child writes before it aborts; empty if it doesn't abort.
template <class Work> std::string stopOf(Work work) {
    int ends[2];
    if (pipe(ends) != 0) return {};
    const pid_t child = fork();
    if (child == 0) {
        dup2(ends[1], 2);
        close(ends[0]);
        std::signal(SIGABRT, [](int) { _exit(42); });   // no crash report
        work();
        _exit(0);
    }
    close(ends[1]);
    std::string text;
    char buffer[512];
    for (ssize_t n; (n = read(ends[0], buffer, sizeof buffer)) > 0;) text.append(buffer, static_cast<std::size_t>(n));
    close(ends[0]);
    int status = 0;
    waitpid(child, &status, 0);
    return WIFEXITED(status) && WEXITSTATUS(status) == 42 ? text : std::string();
}

} // namespace

// Today's results: the host would end with the child.
TEST(assertsOfTheLibrary) {
    int count = 0;
    for (const cases::Case& c : cases::all()) {
        if (!cases::stops(c)) continue;
        const std::string text = stopOf([&] { runCase(c); });
        CHECK(text.find(c.stops) != std::string::npos);
        if (text.find(c.stops) == std::string::npos) std::printf("     %s %s: %s\n", c.effect.c_str(), c.name.c_str(), text.c_str());
        ++count;
    }
    CHECK(count >= 4);
}

// The same child ends normally with an input that has no fault.
TEST(noFalseAlarm) {
    for (const cases::Case& c : cases::all()) {
        if (c.effect == "tempo_shift" && c.name == "stereo-32-frames") CHECK_EQ(stopOf([&] { runCase(c); }), "");
    }
}

// Today's result: after a refused rate the library keeps the channels it had, and with fewer it reads past the input.
// Only the address sanitizer stops there. The component's build runs the tests with it, core's own build doesn't.
TEST(refusedRateReadsPastTheInput) {
    if (!dlsym(RTLD_DEFAULT, "__asan_init")) return;
    const auto afterRate = [](unsigned rate) {
        return stopOf([rate] {
            StretchProcessor stretch(Stretch::Rate);
            const std::vector<double> data(9000 * 2, 0.0);
            stretch.process(data.data(), 100, 6, 44100, 10);
            try { stretch.process(data.data(), 9000, 2, rate, 10); } catch (const std::runtime_error&) {}
            stretch.process(data.data(), 9000, 2, rate, 10);
        });
    };
    const std::string text = afterRate(352800);
    CHECK(text.find("heap-buffer-overflow") != std::string::npos);
    CHECK(text.find("READ of size 216000") != std::string::npos);
    CHECK_EQ(afterRate(96000), "");
}
