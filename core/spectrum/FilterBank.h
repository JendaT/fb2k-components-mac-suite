//
//  FilterBank.h
//
//  Fractional-octave filter bank, the way hardware real-time analysers
//  measure: one band-pass filter per band, and each band's level is the RMS
//  of its filter's output. Unlike an FFT, every band gets its own trade-off
//  between frequency resolution and response time. Bands follow IEC 61260-1
//  (base 10). Pure C++ (no SDK, no Cocoa), so the unit tests and the
//  benchmark build it on its own.
//

#pragma once

#include <array>
#include <cstddef>
#include <string>
#include <vector>
#include "common/Base.h"

JL_COMPONENT_BEGIN(spectrum)
namespace filterbank {

// Bands per octave the table offers: 1, 3, 6 or 12.
bool isValidFraction(int fraction);

struct Band {
    double fm = 0.0;     // exact mid-band frequency
    double f1 = 0.0;     // lower band edge
    double f2 = 0.0;     // upper band edge
    std::string label;   // bar label: "31.5", "1k25", "20k"
};

// The 1/`fraction`-octave bands, low to high, whose centre lies within
// [0.98 x minHz, 1.02 x maxHz]; the tolerance keeps the bands named after the
// ends of the range (the "20 Hz" band is 19.95 Hz). 20 Hz-20 kHz gives 10, 31,
// 60 or 120 bands. When the range selects none, the band nearest its
// geometric centre. Independent of the sample rate, so the bar count is known
// before any audio is read. An invalid fraction reads as 3.
std::vector<Band> bandTable(int fraction, double minHz, double maxHz);

// Three significant digits, "k" in place of the decimal point above 1 kHz,
// as on hardware analysers: 21.5, 147, 1k14, 12k5, 20k.
std::string compactHz(double hz);

// A band's filter edges at `sampleRate`. Near Nyquist the bilinear transform
// cannot place an edge, so f2 is held to 0.95 x Nyquist (the 20 kHz band at
// 44.1 kHz); a band whose centre lies above that gets no filter at all and
// reads zero (16 kHz and 20 kHz at 32 kHz).
struct FilterEdges {
    double f1 = 0.0;
    double f2 = 0.0;
    bool active = false;
};
FilterEdges filterEdges(const Band& band, double sampleRate);

// One second-order section of a band-pass filter. Every section has its zeros
// at DC and Nyquist, so b1 = 0 and b2 = -b0. Difference equation:
//   y[n] = b0 x[n] - b0 x[n-2] - a1 y[n-1] - a2 y[n-2]
struct Section {
    double b0 = 0.0;
    double a1 = 0.0;
    double a2 = 0.0;
};
using BandPass = std::array<Section, 3>;

// 6th-order Butterworth band-pass (3rd-order prototype) with -3 dB points at
// f1 and f2, by the bilinear transform with both edges pre-warped. Unity gain
// at the band centre.
BandPass designBandPass(double f1, double f2, double sampleRate);

// The bank: filters for a band table at one sample rate, each followed by a
// level detector. Feed it audio with process(); once per display frame,
// update() turns what was fed into the band powers.
class FilterBank {
public:
    // Design the filters for `bands` at `sampleRate` and clear all state,
    // band powers included.
    void design(const std::vector<Band>& bands, double sampleRate);

    // Zero the filter and detector state, for a seek or a gap in the audio.
    // The band powers hold until the next update() with audio.
    void resetStream();

    // resetStream(), and zero the band powers.
    void reset();

    // Run `n` samples through every band.
    void process(const float* in, size_t n);

    // End of a display frame: the band powers become the mean detector output
    // over the samples processed since the previous update(). With none
    // (paused, or ahead of playback) they hold.
    void update();

    // Mean power per band: a full-scale sine at a band's centre reads 0.5.
    const std::vector<double>& power() const { return _power; }

    size_t size() const { return _bands; }

private:
    // Run `n` samples through the bands from `first` on, as many as fit.
    void processLanes(const float* in, size_t n, size_t first);

    size_t _bands = 0;
    // Laid out per section across bands (index [section][band]), so the inner
    // loop over bands can be vectorised.
    std::array<std::vector<double>, 3> _b0, _a1, _a2;   // coefficients
    std::array<std::vector<double>, 3> _s1, _s2;        // transposed direct form II state
    std::vector<double> _k;       // detector one-pole coefficient
    std::vector<double> _det;     // detector state: smoothed squared output
    std::vector<double> _sum;     // detector output summed since update()
    size_t _count = 0;            // samples summed since update()
    std::vector<double> _power;
};

} // namespace filterbank
JL_COMPONENT_END
