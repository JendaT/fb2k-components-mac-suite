//
//  SpectrogramReaderTests.mm
//  foo_jl_spectrogram_mac
//
//  What the panel reads from the visualisation stream, and when, against the
//  recorded text (core/spectrogram/tests/fixtures/reader.txt).
//  Run with JL_RECORD=1 to write the file again.
//

// TEST_DEPS: src/Integration/SpectrogramSource.cpp

#include "common/tests/Check.h"
#include "../src/Integration/SpectrogramSource.h"
#include "spectrogram/tests/Recorded.h"

TEST(readsAreTheRecordedOnes) {
    SpectrogramSource source;
    jl::spectrogram::checkRecorded(__FILE__, "/../../../core/spectrogram/tests/fixtures/reader.txt",
                                   jl::spectrogram::readerScript(source, stub::playback));
}
