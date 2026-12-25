//
//  GridLogTests.cpp
//  core/bpm
//
//  The lines as the component printed them through foobar2000's formatter.
//

#include "bpm/GridLog.h"
#include "common/tests/Check.h"

using namespace jl::bpm;

namespace {

StoredGrid grid(double bpm, int bar, int phrase, float confidence, BeatSource source, std::size_t regions, std::size_t sections, int bars, int locked) {
    StoredGrid g;
    g.available = true;
    g.summary.bpm = bpm;
    g.summary.bar_phase = static_cast<std::int8_t>(bar);
    g.summary.phrase_phase_bars = static_cast<std::int8_t>(phrase);
    g.summary.phrase_confidence = confidence;
    g.summary.source = static_cast<std::uint8_t>(source);
    g.regions.resize(regions);
    g.sections.resize(sections);
    for (int i = 0; i < bars; i++) g.bars.push_back({ static_cast<std::int8_t>(i < locked ? 0 : 60), 4, 64, 0 });
    return g;
}

const char *const kPath = "/Music/Ana Orlova/One.flac";

TEST(recordedLines) {
    CHECK_EQ(gridLogLine(grid(128, 0, 3, 0.75f, BeatSource::BeatThis, 1, 0, 8, 8), 1.234, kPath),
             "Beat grid (Beat This!): 128.00 BPM, 1 region, 1 grid, 100% of bars locked, bars on beat 0, phrases on bar 3 (confidence 0.75) (1.23 s): /Music/Ana Orlova/One.flac");
    CHECK_EQ(gridLogLine(grid(173.995, -1, -1, 0, BeatSource::Classic, 2, 0, 8, 3), 0.125, kPath),
             "Beat grid (classic): 174.00 BPM, 2 regions, 1 grid, 38% of bars locked, bar phase unknown (0.13 s): /Music/Ana Orlova/One.flac");
    CHECK_EQ(gridLogLine(grid(90.005, 2, -1, 0.005f, BeatSource::BeatThis, 0, 3, 0, 0), 0, kPath),
             "Beat grid (Beat This!): 90.01 BPM, 0 regions, 3 grids, 0% of bars locked, bars on beat 2, phrases on bar -1 (confidence 0.00) (0.00 s): /Music/Ana Orlova/One.flac");
    CHECK_EQ(gridLogLine(grid(0.375, 3, 7, 1, BeatSource::Classic, 1, 1, 3, 2), 100.996, kPath),
             "Beat grid (classic): 0.38 BPM, 1 region, 1 grid, 67% of bars locked, bars on beat 3, phrases on bar 7 (confidence 1.00) (101.00 s): /Music/Ana Orlova/One.flac");
    CHECK_EQ(gridLogLine(StoredGrid(), 59.875, kPath), "Beat grid: none, no steady pulse (59.88 s): /Music/Ana Orlova/One.flac");
}

} // namespace
