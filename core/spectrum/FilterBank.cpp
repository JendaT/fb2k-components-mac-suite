//
//  FilterBank.cpp
//

#include "spectrum/FilterBank.h"

#include <algorithm>
#include <cmath>
#include <complex>
#include <cstdio>
#include <numbers>

JL_COMPONENT_BEGIN(spectrum)
namespace filterbank {

namespace {

// IEC 61260-1 base-10 octave ratio and reference frequency.
const double kG = std::pow(10.0, 0.3);
constexpr double kRefHz = 1000.0;

// Bands whose centre lies within this tolerance of the range ends are kept.
constexpr double kRangeTolerance = 0.02;

// Highest filter edge, as a fraction of Nyquist.
constexpr double kMaxEdge = 0.95;

// Values below this are flushed to zero after each block. A decaying filter
// or detector state otherwise ends in subnormal numbers, which are slow on
// Intel; the detector even stalls there, since its decay step rounds to zero.
constexpr double kTiny = 1e-30;

// IEC nominal mid-band frequencies of one decade (the R10 series).
constexpr double kR10[10] = {1.0, 1.25, 1.6, 2.0, 2.5, 3.15, 4.0, 5.0, 6.3, 8.0};

// log base G.
double logG(double r) { return std::log10(r) / 0.3; }

// Exact mid-band frequency of band x (x = 0 is 1 kHz for odd fractions;
// even fractions have no band at 1 kHz, x = 0 is the one just above).
double centreOf(int fraction, int x) {
    const double exponent = fraction % 2 == 1 ? (double)x / fraction : (2.0 * x + 1.0) / (2.0 * fraction);
    return kRefHz * std::pow(kG, exponent);
}

Band makeBand(int fraction, int x) {
    Band b;
    b.fm = centreOf(fraction, x);
    const double half = std::pow(kG, 1.0 / (2.0 * fraction));
    b.f1 = b.fm / half;
    b.f2 = b.fm * half;
    if (fraction % 2 == 1) {
        // 1 and 1/3 octave: the nominal value, from its index in 1/3-octave steps.
        const int k = x * (3 / fraction);
        const int digit = ((k % 10) + 10) % 10;
        const int decade = (k - digit) / 10;
        b.label = compactHz(kR10[digit] * std::pow(10.0, 3 + decade));
    } else {
        b.label = compactHz(b.fm);
    }
    return b;
}

} // namespace

bool isValidFraction(int fraction) {
    return fraction == 1 || fraction == 3 || fraction == 6 || fraction == 12;
}

std::vector<Band> bandTable(int fraction, double minHz, double maxHz) {
    if (!isValidFraction(fraction)) fraction = 3;
    minHz = std::max(minHz, 1.0);
    maxHz = std::max(maxHz, minHz);
    const double lo = minHz * (1.0 - kRangeTolerance);
    const double hi = maxHz * (1.0 + kRangeTolerance);

    // Band indices around the range, then keep those inside it.
    const int xFrom = (int)std::floor(fraction * logG(lo / kRefHz)) - 2;
    const int xTo = (int)std::ceil(fraction * logG(hi / kRefHz)) + 2;
    std::vector<Band> bands;
    for (int x = xFrom; x <= xTo; ++x) {
        const double fm = centreOf(fraction, x);
        if (fm >= lo && fm <= hi) bands.push_back(makeBand(fraction, x));
    }
    if (bands.empty()) {
        // A range narrower than one band: the band nearest its centre.
        const double pos = fraction * logG(std::sqrt(minHz * maxHz) / kRefHz);
        const int x = (int)std::lround(fraction % 2 == 1 ? pos : pos - 0.5);
        bands.push_back(makeBand(fraction, x));
    }
    return bands;
}

std::string compactHz(double f) {
    if (!(f > 0.0)) return "0";
    const int digits = (int)std::floor(std::log10(f)) + 1;
    const double scale = std::pow(10.0, 3 - digits);
    f = std::round(f * scale) / scale;

    const bool kilo = f >= 1000.0;
    const double v = kilo ? f / 1000.0 : f;
    const int intDigits = v >= 100 ? 3 : (v >= 10 ? 2 : 1);
    char buf[32];
    std::snprintf(buf, sizeof buf, "%.*f", std::max(0, 3 - intDigits), v);
    std::string s = buf;
    if (s.find('.') != std::string::npos) {
        while (!s.empty() && s.back() == '0') s.pop_back();
        if (!s.empty() && s.back() == '.') s.pop_back();
    }
    if (!kilo) return s;
    const size_t dot = s.find('.');
    if (dot != std::string::npos) s[dot] = 'k';
    else s += 'k';
    return s;
}

FilterEdges filterEdges(const Band& band, double sampleRate) {
    FilterEdges e;
    const double limit = kMaxEdge * 0.5 * sampleRate;
    if (!(sampleRate > 0.0) || band.fm > limit || !(band.f1 > 0.0)) return e;
    e.f1 = band.f1;
    e.f2 = std::min(band.f2, limit);
    e.active = e.f2 > e.f1;
    return e;
}

BandPass designBandPass(double f1, double f2, double fs) {
    using cd = std::complex<double>;
    // Pre-warp both edges so the digital filter is -3 dB exactly there.
    const double c = 2.0 * fs;
    const double w1 = c * std::tan(std::numbers::pi * f1 / fs);
    const double w2 = c * std::tan(std::numbers::pi * f2 / fs);
    const double bw = w2 - w1;
    const double w0sq = w1 * w2;

    // Third-order Butterworth low-pass prototype: poles at -1 and
    // -1/2 +- j sqrt(3)/2. Low-pass to band-pass, s -> (s^2 + w0^2) / (bw s),
    // turns each prototype pole p into the roots of s^2 - p bw s + w0^2, and
    // the whole filter into (bw s)^3 over the product of those quadratics.
    // Each analog section below is bw s / (s^2 + A1 s + A0); at the band
    // centre their product is exactly 1.
    struct Analog { double A1, A0; };
    std::array<Analog, 3> analog;
    // The real pole's quadratic is real as it stands.
    analog[0] = {bw, w0sq};
    // The complex pole gives two roots that are not each other's conjugates;
    // its conjugate pole gives their conjugates. Each root and its conjugate
    // make one real section.
    const cd p = cd(-0.5, std::sqrt(3.0) / 2.0) * bw;
    const cd d = std::sqrt(p * p - 4.0 * w0sq);
    const cd ra = (p + d) * 0.5, rb = (p - d) * 0.5;
    analog[1] = {-2.0 * ra.real(), std::norm(ra)};
    analog[2] = {-2.0 * rb.real(), std::norm(rb)};

    // Bilinear transform, s = c (1 - z^-1) / (1 + z^-1), of each section:
    // numerator bw c (1 - z^-2); denominator
    // (c^2 + A1 c + A0) + 2 (A0 - c^2) z^-1 + (c^2 - A1 c + A0) z^-2.
    BandPass out;
    for (size_t i = 0; i < out.size(); ++i) {
        const double A1 = analog[i].A1, A0 = analog[i].A0;
        const double d0 = c * c + A1 * c + A0;
        out[i].b0 = bw * c / d0;
        out[i].a1 = 2.0 * (A0 - c * c) / d0;
        out[i].a2 = (c * c - A1 * c + A0) / d0;
    }
    return out;
}

void FilterBank::design(const std::vector<Band>& bands, double sampleRate) {
    _bands = bands.size();
    for (size_t s = 0; s < 3; ++s) {
        _b0[s].assign(_bands, 0.0);
        _a1[s].assign(_bands, 0.0);
        _a2[s].assign(_bands, 0.0);
    }
    _k.assign(_bands, 0.0);
    for (size_t j = 0; j < _bands; ++j) {
        const FilterEdges e = filterEdges(bands[j], sampleRate);
        // No filter: zero coefficients, so the band reads zero.
        if (!e.active) continue;
        const BandPass bp = designBandPass(e.f1, e.f2, sampleRate);
        for (size_t s = 0; s < 3; ++s) {
            _b0[s][j] = bp[s].b0;
            _a1[s][j] = bp[s].a1;
            _a2[s][j] = bp[s].a2;
        }
        // Detector time constant 1 / f1: long enough to smooth the ripple at
        // twice the band frequency, which a 1/60 s frame does not average out
        // in the lowest bands (56 ms at 20 Hz, 1 ms at 1 kHz, 1/3 octave).
        _k[j] = 1.0 - std::exp(-e.f1 / sampleRate);
    }
    reset();
}

void FilterBank::resetStream() {
    for (size_t s = 0; s < 3; ++s) {
        _s1[s].assign(_bands, 0.0);
        _s2[s].assign(_bands, 0.0);
    }
    _det.assign(_bands, 0.0);
    _sum.assign(_bands, 0.0);
    _count = 0;
    if (_power.size() != _bands) _power.assign(_bands, 0.0);
}

void FilterBank::reset() {
    resetStream();
    _power.assign(_bands, 0.0);
}

namespace {

// Bands that run together. Their state is copied to the stack for a block of
// samples: arrays there can't overlap, so the loop over bands is vectorised
// without runtime checks, which -Os (the Mac's Release build) would not add.
constexpr size_t kLanes = 4;
using Lanes = double[kLanes];

struct SectionLanes {
    Lanes b0{}, a1{}, a2{}, s1{}, s2{};
};

} // namespace

void FilterBank::processLanes(const float* in, size_t n, size_t first) {
    const size_t bands = std::min(kLanes, _bands - first);
    // Lanes without a band stay zero.
    const auto load = [&](Lanes& to, const std::vector<double>& from) {
        for (size_t j = 0; j < bands; ++j) to[j] = from[first + j];
    };
    const auto store = [&](std::vector<double>& to, const Lanes& from) {
        for (size_t j = 0; j < bands; ++j) to[first + j] = from[j];
    };
    SectionLanes q0, q1, q2;
    SectionLanes* const sections[] = {&q0, &q1, &q2};
    for (size_t s = 0; s < 3; ++s) {
        load(sections[s]->b0, _b0[s]);
        load(sections[s]->a1, _a1[s]);
        load(sections[s]->a2, _a2[s]);
        load(sections[s]->s1, _s1[s]);
        load(sections[s]->s2, _s2[s]);
    }
    Lanes k{}, det{}, sum{};
    load(k, _k);
    load(det, _det);
    load(sum, _sum);

    for (size_t t = 0; t < n; ++t) {
        const double x = in[t];
        for (size_t j = 0; j < kLanes; ++j) {
            // Transposed direct form II, b1 = 0, b2 = -b0.
            const double y0 = q0.b0[j] * x + q0.s1[j];
            q0.s1[j] = q0.s2[j] - q0.a1[j] * y0;
            q0.s2[j] = -q0.b0[j] * x - q0.a2[j] * y0;
            const double y1 = q1.b0[j] * y0 + q1.s1[j];
            q1.s1[j] = q1.s2[j] - q1.a1[j] * y1;
            q1.s2[j] = -q1.b0[j] * y0 - q1.a2[j] * y1;
            const double y2 = q2.b0[j] * y1 + q2.s1[j];
            q2.s1[j] = q2.s2[j] - q2.a1[j] * y2;
            q2.s2[j] = -q2.b0[j] * y1 - q2.a2[j] * y2;
            // Level detector: one-pole on the squared output.
            const double e = det[j] + (y2 * y2 - det[j]) * k[j];
            det[j] = e;
            sum[j] += e;
        }
    }

    for (size_t s = 0; s < 3; ++s) {
        store(_s1[s], sections[s]->s1);
        store(_s2[s], sections[s]->s2);
    }
    store(_det, det);
    store(_sum, sum);
}

void FilterBank::process(const float* in, size_t n) {
    if (_bands == 0 || n == 0 || in == nullptr) return;
    for (size_t first = 0; first < _bands; first += kLanes) processLanes(in, n, first);
    _count += n;

    const auto flush = [](std::vector<double>& v) {
        for (double& x : v) {
            if (std::fabs(x) < kTiny) x = 0.0;
        }
    };
    for (size_t s = 0; s < 3; ++s) {
        flush(_s1[s]);
        flush(_s2[s]);
    }
    flush(_det);
}

void FilterBank::update() {
    if (_count == 0) return;
    const double inv = 1.0 / (double)_count;
    for (size_t j = 0; j < _bands; ++j) {
        _power[j] = _sum[j] * inv;
        _sum[j] = 0.0;
    }
    _count = 0;
}

} // namespace filterbank
JL_COMPONENT_END
