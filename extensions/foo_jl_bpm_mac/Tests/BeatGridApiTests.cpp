//
//  BeatGridApiTests.cpp
//  foo_jl_bpm_mac
//
//  The analysis's grid values against the public ones in
//  shared/jl_beatgrid_types.h: the same fields at the same places, the same
//  numbers, the same state for every phrase.
//

#include "bpm/tests/TestHarness.h"
#include "../src/Integration/BeatGridApi.h"

#include <cstdint>
#include <vector>

using namespace jl::bpm;

namespace {

void testFields() {
    g_context = "fields";
    const jl_beatgrid_summary s = apiOf(GridSummary{ 128.5, 0.25, 0.5f, 1, -1, {}, 0.75f, 1, {} });
    CHECK(s.bpm == 128.5 && s.anchor_seconds == 0.25 && s.tempo_strength == 0.5f, "summary: tempo and anchor");
    CHECK(s.bar_phase == 1 && s.phrase_phase_bars == -1 && s.phrase_confidence == 0.75f && s.source == 1, "summary: phases and source");
    const jl_beat_region r = apiOf(GridRegion{ 1.5, 0.5, 77, 1 });
    CHECK(r.start_seconds == 1.5 && r.beat_seconds == 0.5 && r.beat_count == 77 && r.flags == 1, "region");
    const jl_bar_stat b = apiOf(BarStat{ -3, 2, 50, 1 });
    CHECK(b.offset_ms == -3 && b.matched == 2 && b.pulse == 50 && b.flags == 1, "bar");
    const jl_grid_section g = apiOf(SectionRecord{ 10.0, 140.0, 10.25, 3, 7, {}, 0.5f, 40, 50 });
    CHECK(g.start_seconds == 10.0 && g.bpm == 140.0 && g.anchor_seconds == 10.25, "section: grid");
    CHECK(g.bar_phase == 3 && g.phrase_phase_bars == 7 && g.phrase_confidence == 0.5f, "section: phases");
    CHECK(g.first_bar == 40 && g.bar_count == 50, "section: bars");
    const GridSummary summary{ 128.5, 0.25, 0.5f, 1, 6, {}, 0.75f, 1, {} };
    const jl_grid_section own = apiOf(masterSection(summary, 91)), theirs = jl_master_section(apiOf(summary), 91);
    CHECK(own.start_seconds == theirs.start_seconds && own.bpm == theirs.bpm && own.anchor_seconds == theirs.anchor_seconds &&
              own.bar_phase == theirs.bar_phase && own.phrase_phase_bars == theirs.phrase_phase_bars &&
              own.phrase_confidence == theirs.phrase_confidence && own.first_bar == theirs.first_bar && own.bar_count == theirs.bar_count,
          "the master as a section");
}

void testNumbers() {
    g_context = "numbers";
    CHECK(kRegionQuiet == jl_region_quiet, "quiet region");
    CHECK(kBarRegionStart == jl_bar_region_start && kBarOffbeat == jl_bar_offbeat, "bar flags");
    CHECK(kPulseUnit == jl_pulse_unit, "pulse");
    CHECK(static_cast<uint8_t>(BeatSource::Classic) == jl_beatgrid_source_classic &&
              static_cast<uint8_t>(BeatSource::BeatThis) == jl_beatgrid_source_beat_this, "sources");
    CHECK(kMinPhraseConfidence == jl_phrase_min_confidence, "phrase confidence");
}

bool sameState(const std::vector<BarStat> &bars, uint8_t source) {
    std::vector<jl_bar_stat> theirs;
    for (const BarStat &b : bars) theirs.push_back(apiOf(b));
    return static_cast<int>(classifyPhrase(bars.data(), bars.size(), source)) ==
           static_cast<int>(jl_classify_phrase(theirs.data(), theirs.size(), source));
}

void testPhrases() {
    g_context = "phrases";
    CHECK(sameState({}, 0), "no bars");
    // Each single bar around every limit
    size_t different = 0, seen[5] = {};
    for (int offset = -127; offset <= 127; offset++) {
        for (int matched = 0; matched <= 4; matched++) {
            for (int pulse : { 0, 15, 16, 17, 31, 32, 47, 48, 63, 64, 65, 80, 255 }) {
                for (int flags = 0; flags < 4; flags++) {
                    for (uint8_t source : { 0, 1 }) {
                        const std::vector<BarStat> bar = { { static_cast<int8_t>(offset), static_cast<uint8_t>(matched),
                                                             static_cast<uint8_t>(pulse), static_cast<uint8_t>(flags) } };
                        different += !sameState(bar, source);
                        seen[static_cast<int>(classifyPhrase(bar.data(), 1, source))]++;
                    }
                }
            }
        }
    }
    CHECK_EQ(different, 0, "every single bar");
    // Phrases of 2 to 8 bars
    uint32_t s = 9;
    auto next = [&](uint32_t below) { return ((s = s * 1664525u + 1013904223u) >> 8) % below; };
    for (int i = 0; i < 40000; i++) {
        std::vector<BarStat> bars(2 + next(7));
        const uint32_t reach = 1 + next(40);
        for (BarStat &b : bars) {
            b = { static_cast<int8_t>(static_cast<int>(next(2 * reach + 1)) - static_cast<int>(reach)), static_cast<uint8_t>(next(5)),
                  static_cast<uint8_t>(next(90)), static_cast<uint8_t>(next(12) == 0 ? 1 + next(3) : 0) };
        }
        const uint8_t source = static_cast<uint8_t>(next(2));
        different += !sameState(bars, source);
        seen[static_cast<int>(classifyPhrase(bars.data(), bars.size(), source))]++;
    }
    CHECK_EQ(different, 0, "random phrases");
    for (size_t n : seen) CHECK(n > 100, "each state came up");
}

} // namespace

int main() {
    testFields();
    testNumbers();
    testPhrases();
    TEST_MAIN_END();
}
