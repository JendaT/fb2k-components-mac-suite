//
//  TrackFeatureAnalyzer.cpp
//  foo_wave_seekbar_mac
//

#include "wave_seekbar/TrackFeatureAnalyzer.h"
#include <Accelerate/Accelerate.h>
#include <algorithm>
#include <cmath>

JL_COMPONENT_BEGIN(wave_seekbar)

namespace {

constexpr double kPi = 3.14159265358979323846;
constexpr double kBandLow = 30.0, kBandHigh = 16000.0;
constexpr double kReferenceRate = 44100.0;      // the FFT lengths below are for 44.1 and 48 kHz
constexpr size_t kFineFft = 2048, kColumnFft = 4096;
constexpr int kSpectraPerColumn = 3;
constexpr uint32_t kMinSampleRate = 4000;       // two seconds still have a frame per column
constexpr uint32_t kMaxSampleRate = 3000000;
constexpr uint64_t kMaxExpectedFrames = 10000000000000ull;
constexpr size_t kMaxColumnsGathered = 8 * kTrackColumns;   // audio past 8 times the declared length
constexpr size_t kBlockFrames = 4096;           // taken from a chunk at a time
constexpr float kMaxSample = 16.0f;             // +24 dBFS; keeps the sums finite

size_t fftLengthFor(size_t reference, uint32_t sampleRate) {
    const int octaves = std::clamp((int)std::lround(std::log2(sampleRate / kReferenceRate)), -4, 6);
    return octaves >= 0 ? reference << octaves : reference >> -octaves;
}

float cleanSample(double v) {
    if (!std::isfinite(v)) return 0.0f;
    return (float)std::clamp(v, (double)-kMaxSample, (double)kMaxSample);
}

// Magnitudes of a Hann-windowed block of real samples
class Spectrum {
public:
    std::vector<float> mag;

    Spectrum(size_t n, uint32_t sampleRate)
        : mag(n / 2), _n(n), _log2n((vDSP_Length)std::lround(std::log2((double)n))), _rate(sampleRate),
          _window(n), _buffer(n), _re(n / 2), _im(n / 2) {
        _setup = vDSP_create_fftsetup(_log2n, kFFTRadix2);
        vDSP_hann_window(_window.data(), n, vDSP_HANN_NORM);
    }
    ~Spectrum() { if (_setup) vDSP_destroy_fftsetup(_setup); }
    Spectrum(const Spectrum&) = delete;
    Spectrum& operator=(const Spectrum&) = delete;

    size_t length() const { return _n; }
    size_t bins() const { return _n / 2; }
    bool ready() const { return _setup != nullptr; }
    // First bin at or above `hz`
    size_t binFrom(double hz) const { return (size_t)std::ceil(hz * _n / _rate - 1e-6); }
    // The bin `hz` falls in
    size_t binAt(double hz) const { return (size_t)(hz * _n / _rate); }

    void run(const float* samples) {
        vDSP_vmul(samples, 1, _window.data(), 1, _buffer.data(), 1, _n);
        DSPSplitComplex split = { _re.data(), _im.data() };
        vDSP_ctoz((const DSPComplex*)_buffer.data(), 2, &split, 1, _n / 2);
        vDSP_fft_zrip(_setup, &split, 1, _log2n, kFFTDirection_Forward);
        split.imagp[0] = 0.0f;
        vDSP_zvabs(&split, 1, mag.data(), 1, _n / 2);
        const float scale = 1.0f / (float)_n;
        vDSP_vsmul(mag.data(), 1, &scale, mag.data(), 1, _n / 2);
    }

private:
    size_t _n;
    vDSP_Length _log2n;
    double _rate;
    std::vector<float> _window, _buffer, _re, _im;
    FFTSetup _setup = nullptr;
};

// Log bands 30 Hz to 16 kHz as 0..1 over 80 dB, with a 3 dB per octave tilt.
// Bands above the spectrum are empty.
class LogBands {
public:
    LogBands(size_t count, const Spectrum& spectrum, uint32_t sampleRate) : _bands(count), _level(count), _tilt(count) {
        const double ratio = kBandHigh / kBandLow;
        const double perHz = (double)spectrum.length() / sampleRate;
        const size_t bins = spectrum.bins();
        for (size_t b = 0; b < count; ++b) {
            const double f0 = kBandLow * std::pow(ratio, (double)b / count);
            const double k0 = f0 * perHz, k1 = kBandLow * std::pow(ratio, (double)(b + 1) / count) * perHz;
            _tilt[b] = 3.0f * (float)std::log2(f0 / 1000.0);
            Band& band = _bands[b];
            if (k1 - k0 < 1.5) {
                const double k = (k0 + k1) / 2.0;
                if (k >= (double)bins) continue;
                band.first = (size_t)k;
                band.last = std::min(band.first + 1, bins - 1);
                band.fraction = (float)(k - (double)band.first);
                band.kind = Band::Between;
            } else if ((size_t)k0 < bins) {
                band.first = (size_t)k0;
                band.last = std::min((size_t)k1, bins - 1);
                band.kind = Band::Peak;
            }
        }
    }

    void run(const std::vector<float>& mag, float* out) {
        const int count = (int)_bands.size();
        for (int b = 0; b < count; ++b) {
            const Band& band = _bands[b];
            float m = 0.0f;
            if (band.kind == Band::Between) {
                m = mag[band.first] * (1.0f - band.fraction) + mag[band.last] * band.fraction;
            } else if (band.kind == Band::Peak) {
                vDSP_maxv(mag.data() + band.first, 1, &m, band.last - band.first + 1);
            }
            _level[b] = std::max(m, 1e-9f);
        }
        vvlog10f(out, _level.data(), &count);
        for (int b = 0; b < count; ++b) {
            out[b] = std::clamp((20.0f * out[b] + _tilt[b] + 85.0f) / 80.0f, 0.0f, 1.0f);
        }
    }

private:
    struct Band {
        enum Kind { Empty, Between, Peak } kind = Empty;
        size_t first = 0, last = 0;
        float fraction = 0.0f;
    };
    std::vector<Band> _bands;
    std::vector<float> _level, _tilt;
};

// Scales so the `quantile` value becomes 1, and clamps to 0..1
void normalise(std::vector<float>& values, double quantile = 0.98) {
    if (values.empty()) return;
    std::vector<float> sorted = values;
    const auto nth = sorted.begin() + (ptrdiff_t)((double)(sorted.size() - 1) * quantile);
    std::nth_element(sorted.begin(), nth, sorted.end());
    const float high = std::max(*nth, 1e-6f);
    for (float& v : values) v = std::clamp(v / high, 0.0f, 1.0f);
}

uint8_t toByte(float v) {
    return (uint8_t)std::lround(std::clamp(v, 0.0f, 1.0f) * 255.0f);
}

// To the 8 bits the cache keeps, so a cached track gives the same tables
void snapToBytes(std::vector<float>& values) {
    for (float& v : values) v = (float)toByte(v) / 255.0f;
}

// Smallest power of two that brings `count` frames within kMaxFineFrames
size_t poolFor(uint64_t count) {
    size_t pool = 1;
    while ((count + pool - 1) / pool > kMaxFineFrames) pool *= 2;
    return pool;
}

uint64_t fineCentre(size_t frame, uint32_t sampleRate) {
    return (uint64_t)((double)frame / kFineRate * sampleRate);
}

uint64_t columnStart(size_t column, uint64_t expectedFrames) {
    return expectedFrames * column / kTrackColumns;
}

}  // namespace

#pragma mark - Channels

StereoMix stereoMixFor(uint32_t channels, uint32_t mask) {
    StereoMix mix;
    mix.left.assign(channels, 0.0f);
    mix.right.assign(channels, 0.0f);
    if (channels == 0) return mix;
    if (channels <= 2) {
        mix.left[0] = 1.0f;
        mix.right[channels - 1] = 1.0f;
        return mix;
    }

    enum : uint32_t {
        FL = 1 << 0, FR = 1 << 1, FC = 1 << 2, LFE = 1 << 3, BL = 1 << 4, BR = 1 << 5, FCL = 1 << 6, FCR = 1 << 7,
        BC = 1 << 8, SL = 1 << 9, SR = 1 << 10, TFL = 1 << 12, TFR = 1 << 14, TBL = 1 << 15, TBR = 1 << 17,
    };
    uint32_t named = 0;
    for (uint32_t bits = mask; bits; bits &= bits - 1) ++named;
    if (named != channels) {
        switch (channels) {
            case 3: mask = FL | FR | FC; break;
            case 4: mask = FL | FR | BL | BR; break;
            case 5: mask = FL | FR | FC | BL | BR; break;
            case 6: mask = FL | FR | FC | LFE | BL | BR; break;
            case 7: mask = FL | FR | FC | LFE | BL | BR | BC; break;
            default: mask = FL | FR | FC | LFE | BL | BR | SL | SR; break;
        }
    }
    const float side = (float)std::sqrt(0.5);
    for (uint32_t c = 0; c < channels; ++c) {
        const uint32_t flag = mask & (~mask + 1);   // lowest bit left
        mask &= mask - 1;
        if (flag == FL) mix.left[c] = 1.0f;
        else if (flag == FR) mix.right[c] = 1.0f;
        else if (flag & (BL | FCL | SL | TFL | TBL)) mix.left[c] = side;
        else if (flag & (BR | FCR | SR | TFR | TBR)) mix.right[c] = side;
        else if (flag == BC) mix.left[c] = mix.right[c] = 0.5f;
        else if (flag == 0) (c % 2 == 0 ? mix.left : mix.right)[c] = side;   // past the known ones
        else if (flag != LFE) mix.left[c] = mix.right[c] = side;             // centres
    }
    return mix;
}

#pragma mark - Gathering

void FeatureColumn::add(const FeatureColumn& other) {
    if (other.frames > 0) {
        for (int ch = 0; ch < 2; ++ch) {
            min[ch] = frames > 0 ? std::min(min[ch], other.min[ch]) : other.min[ch];
            max[ch] = frames > 0 ? std::max(max[ch], other.max[ch]) : other.max[ch];
            sumSq[ch] += other.sumSq[ch];
        }
        sumLR += other.sumLR;
        frames += other.frames;
    }
    spectra += other.spectra;
    for (size_t b = 0; b < kSpecBands; ++b) bands[b] += other.bands[b];
    for (size_t b = 0; b < kChromaBands; ++b) chroma[b] += other.chroma[b];
    centroid += other.centroid;
    magnitude += other.magnitude;
    logMagnitude += other.logMagnitude;
    bins += other.bins;
}

struct TrackFeatureAnalyzer::Impl {
    FeaturePart part;
    uint64_t rangeEnd = UINT64_MAX;
    uint64_t position = 0;

    Spectrum fine, wide;
    LogBands fineBands, wideBands;
    // Fine energy bands, bins [first, last]
    struct Bins { size_t first, last; } bassBins, midBins, highBins;
    // Column spectra: centroid, flatness and chroma from 32 Hz to 16.1 kHz
    size_t tonalFirst = 0, tonalCount = 0;
    std::vector<float> centroidWeight, logBuffer;
    std::vector<int8_t> pitchClass;

    // Mono audio the coming spectra need, from frame monoStart on
    std::vector<float> mono;
    uint64_t monoStart = 0;
    std::vector<float> window;      // a block that reaches past the audio

    size_t nextFine = 0;
    std::vector<float> bands, previousBands;
    size_t nextColumn = 0;
    int nextSpectrum = 0;
    size_t statColumn = 0;

    StereoMix mix;
    uint32_t mixChannels = 0, mixMask = 0;
    std::vector<float> left, right;

    Impl(uint32_t sampleRate, uint64_t expectedFrames)
        : fine(fftLengthFor(kFineFft, sampleRate), sampleRate), wide(fftLengthFor(kColumnFft, sampleRate), sampleRate),
          fineBands(kFineBands, fine, sampleRate), wideBands(kSpecBands, wide, sampleRate),
          window(wide.length()), bands(kFineBands), previousBands(kFineBands), left(kBlockFrames), right(kBlockFrames) {
        part.sampleRate = sampleRate;
        // Tracks below the minimum length have no features, so the grid never needs to be shorter
        part.expectedFrames = std::max<uint64_t>(expectedFrames, (uint64_t)(kMinTrackSeconds * sampleRate));
        part.pool = poolFor((uint64_t)((double)part.expectedFrames / sampleRate * kFineRate) + 1);

        auto binsFor = [this](double low, double high) {
            return Bins{ std::max<size_t>(1, fine.binAt(low)), std::min(fine.binAt(high), fine.bins() - 1) };
        };
        bassBins = binsFor(25.0, 160.0);
        midBins = binsFor(200.0, 2500.0);
        highBins = binsFor(3000.0, 15000.0);

        const double binHz = (double)sampleRate / (double)wide.length();
        tonalFirst = std::max<size_t>(1, wide.binFrom(3.0 * kReferenceRate / kColumnFft));
        const size_t tonalEnd = std::min(wide.binFrom(1500.0 * kReferenceRate / kColumnFft), wide.bins());
        tonalCount = tonalEnd > tonalFirst ? tonalEnd - tonalFirst : 0;
        centroidWeight.resize(tonalCount);
        logBuffer.resize(tonalCount);
        pitchClass.assign(tonalCount, -1);
        for (size_t i = 0; i < tonalCount; ++i) {
            const double hz = (double)(tonalFirst + i) * binHz;
            centroidWeight[i] = (float)(std::log2(hz / 30.0) / 9.0);
            if (hz > 60.0 && hz < 4000.0) {
                pitchClass[i] = (int8_t)(((std::lround(12.0 * std::log2(hz / 440.0)) % 12) + 12) % 12);
            }
        }
        part.failed = !fine.ready() || !wide.ready();
    }

    uint64_t columnCentre() const {
        const uint64_t a = columnStart(nextColumn, part.expectedFrames);
        const uint64_t z = columnStart(nextColumn + 1, part.expectedFrames);
        return a + (z - a) * (uint64_t)(2 * nextSpectrum + 1) / (2 * kSpectraPerColumn);
    }

    void advanceColumn() {
        if (++nextSpectrum == kSpectraPerColumn) {
            nextSpectrum = 0;
            ++nextColumn;
        }
    }

    void setRange(uint64_t start, uint64_t end) {
        part.start = start;
        rangeEnd = std::max(start, end);
        // The first frames and columns this segment owns
        nextFine = (size_t)((double)start / part.sampleRate * kFineRate);
        while (fineCentre(nextFine, part.sampleRate) < start) ++nextFine;
        part.firstFine = nextFine;
        part.firstRow = nextFine / part.pool;
        statColumn = (size_t)(start / (double)part.expectedFrames * kTrackColumns);
        while (statColumn > 0 && columnStart(statColumn, part.expectedFrames) > start) --statColumn;
        while (columnStart(statColumn + 1, part.expectedFrames) <= start) ++statColumn;
        part.firstColumn = statColumn;
        nextColumn = statColumn;
        nextSpectrum = 0;
        while (columnCentre() < start) advanceColumn();
    }

    // `n` mono samples centred on `centre`; silence outside the audio held
    const float* blockAt(uint64_t centre, size_t n) {
        const int64_t offset = (int64_t)centre - (int64_t)(n / 2) - (int64_t)monoStart;
        const int64_t held = (int64_t)mono.size();
        if (offset >= 0 && offset + (int64_t)n <= held) return mono.data() + offset;
        std::fill(window.begin(), window.begin() + (ptrdiff_t)n, 0.0f);
        const int64_t from = std::max<int64_t>(offset, 0), to = std::min(offset + (int64_t)n, held);
        if (from < to) std::copy(mono.begin() + from, mono.begin() + to, window.begin() + (from - offset));
        return window.data();
    }

    float energy(const Bins& b) const {
        if (b.last < b.first) return 0.0f;
        float sum = 0.0f;
        vDSP_svesq(fine.mag.data() + b.first, 1, &sum, b.last - b.first + 1);
        return std::sqrt(sum);
    }

    void analyseFine() {
        const uint32_t rate = part.sampleRate;
        // A segment's first onset compares with the frame before it
        if (part.bass.empty() && nextFine > 0) {
            fine.run(blockAt(fineCentre(nextFine - 1, rate), fine.length()));
            fineBands.run(fine.mag, previousBands.data());
        }
        fine.run(blockAt(fineCentre(nextFine, rate), fine.length()));
        fineBands.run(fine.mag, bands.data());

        const size_t row = nextFine / part.pool - part.firstRow;
        if (part.fineSpec.size() < (row + 1) * kFineBands) part.fineSpec.resize((row + 1) * kFineBands, 0);
        uint8_t* spec = part.fineSpec.data() + row * kFineBands;
        float flux = 0.0f;
        for (size_t b = 0; b < kFineBands; ++b) {
            flux += std::max(0.0f, bands[b] - previousBands[b]) * (b < 16 ? 2.0f : 1.0f);
            spec[b] = std::max(spec[b], toByte(bands[b]));
        }
        part.bass.push_back(energy(bassBins));
        part.mid.push_back(energy(midBins));
        part.high.push_back(energy(highBins));
        part.flux.push_back(flux);
        previousBands.swap(bands);
        ++nextFine;
    }

    // Column `index` of the grid; null past the limit
    FeatureColumn* columnAt(size_t index) {
        if (index >= kMaxColumnsGathered) {
            part.failed = true;
            return nullptr;
        }
        const size_t i = index - part.firstColumn;
        if (part.columns.size() <= i) part.columns.resize(i + 1);
        return &part.columns[i];
    }

    void analyseColumn(uint64_t centre) {
        FeatureColumn* column = columnAt(nextColumn);
        if (!column) return;
        wide.run(blockAt(centre, wide.length()));
        float levels[kSpecBands];
        wideBands.run(wide.mag, levels);
        for (size_t b = 0; b < kSpecBands; ++b) column->bands[b] += levels[b];
        ++column->spectra;
        if (tonalCount > 0) {
            const float* mag = wide.mag.data() + tonalFirst;
            float sum = 0.0f;
            vDSP_dotpr(mag, 1, centroidWeight.data(), 1, &sum, tonalCount);
            column->centroid += sum;
            vDSP_sve(mag, 1, &sum, tonalCount);
            column->magnitude += sum;
            const float floor = 1e-9f;
            const int count = (int)tonalCount;
            vDSP_vsadd(mag, 1, &floor, logBuffer.data(), 1, tonalCount);
            vvlogf(logBuffer.data(), logBuffer.data(), &count);
            vDSP_sve(logBuffer.data(), 1, &sum, tonalCount);
            column->logMagnitude += sum;
            column->bins += tonalCount;
            for (size_t i = 0; i < tonalCount; ++i) {
                if (pitchClass[i] >= 0) column->chroma[pitchClass[i]] += mag[i] * mag[i];
            }
        }
        advanceColumn();
    }

    // Every spectrum whose audio is there
    void analyseReady() {
        const uint64_t held = monoStart + mono.size();
        while (!part.failed) {
            const uint64_t centre = fineCentre(nextFine, part.sampleRate);
            if (centre >= rangeEnd || centre + fine.length() / 2 > held) break;
            analyseFine();
        }
        while (!part.failed) {
            const uint64_t centre = columnCentre();
            if (centre >= rangeEnd || centre + wide.length() / 2 > held) break;
            analyseColumn(centre);
        }

        // Drop what no later spectrum reaches, a good piece at a time
        auto reach = [](uint64_t centre, size_t n) { return centre > n / 2 ? centre - n / 2 : 0; };
        const uint64_t needed = std::min(reach(fineCentre(nextFine > 0 ? nextFine - 1 : 0, part.sampleRate), fine.length()),
                                         reach(columnCentre(), wide.length()));
        if (needed > monoStart) {
            const size_t drop = (size_t)std::min<uint64_t>(needed - monoStart, mono.size());
            if (drop == mono.size() || drop >= std::max<size_t>(65536, 2 * wide.length())) {
                mono.erase(mono.begin(), mono.begin() + (ptrdiff_t)drop);
                monoStart += drop;
            }
        }
    }

    // Minimum, maximum and sums of left and right, from frame `position` on
    void gatherColumns(size_t frames) {
        const uint64_t from = std::max(position, part.start), to = std::min(position + frames, rangeEnd);
        for (uint64_t at = from; at < to;) {
            uint64_t end = columnStart(statColumn + 1, part.expectedFrames);
            if (at >= end) {
                ++statColumn;
                continue;
            }
            end = std::min(end, to);
            FeatureColumn* column = columnAt(statColumn);
            if (!column) return;
            const vDSP_Length n = end - at;
            const float* lanes[2] = { left.data() + (at - position), right.data() + (at - position) };
            FeatureColumn piece;
            float value = 0.0f;
            for (int ch = 0; ch < 2; ++ch) {
                vDSP_minv(lanes[ch], 1, &piece.min[ch], n);
                vDSP_maxv(lanes[ch], 1, &piece.max[ch], n);
                vDSP_svesq(lanes[ch], 1, &value, n);
                piece.sumSq[ch] = value;
            }
            vDSP_dotpr(lanes[0], 1, lanes[1], 1, &value, n);
            piece.sumLR = value;
            piece.frames = n;
            column->add(piece);
            part.frames += n;
            at = end;
        }
    }

    template <typename Sample>
    void process(const Sample* samples, size_t frames, uint32_t channels, uint32_t mask) {
        if (!samples || channels == 0) return;
        if (channels != mixChannels || mask != mixMask) {
            mix = stereoMixFor(channels, mask);
            mixChannels = channels;
            mixMask = mask;
        }
        while (frames > 0 && !part.failed) {
            const size_t n = std::min(frames, kBlockFrames);
            if (channels <= 2) {
                for (size_t i = 0; i < n; ++i) {
                    left[i] = cleanSample(samples[i * channels]);
                    right[i] = cleanSample(samples[i * channels + channels - 1]);
                }
            } else {
                for (size_t i = 0; i < n; ++i) {
                    float l = 0.0f, r = 0.0f;
                    for (uint32_t c = 0; c < channels; ++c) {
                        const float v = cleanSample(samples[i * channels + c]);
                        l += mix.left[c] * v;
                        r += mix.right[c] * v;
                    }
                    left[i] = l;
                    right[i] = r;
                }
            }
            gatherColumns(n);
            if (mono.empty()) monoStart = position;
            const size_t held = mono.size();
            mono.resize(held + n);
            for (size_t i = 0; i < n; ++i) mono[held + i] = (left[i] + right[i]) * 0.5f;
            position += n;
            analyseReady();
            samples += n * channels;
            frames -= n;
        }
    }

    // The spectra still waiting for audio that won't come
    void flush() {
        const bool trackEnd = position < rangeEnd;
        const uint64_t end = trackEnd ? position : rangeEnd;
        if (part.frames == 0) return;
        while (!part.failed) {
            const uint64_t centre = fineCentre(nextFine, part.sampleRate);
            if (trackEnd ? centre > end : centre >= end) break;
            analyseFine();
        }
        while (!part.failed) {
            uint64_t centre = columnCentre();
            if (trackEnd) {
                // The last column keeps its spectra when the audio ends inside it
                if (columnStart(nextColumn, part.expectedFrames) >= end) break;
                centre = std::min(centre, end - 1);
            } else if (centre >= end) {
                break;
            }
            analyseColumn(centre);
        }
    }
};

TrackFeatureAnalyzer::TrackFeatureAnalyzer(uint32_t sampleRate, uint64_t expectedFrames) {
    if (sampleRate < kMinSampleRate || sampleRate > kMaxSampleRate || expectedFrames == 0 ||
        expectedFrames > kMaxExpectedFrames) {
        return;
    }
    _impl = std::make_unique<Impl>(sampleRate, expectedFrames);
}

TrackFeatureAnalyzer::~TrackFeatureAnalyzer() = default;

void TrackFeatureAnalyzer::setRange(uint64_t start, uint64_t end) {
    if (_impl) _impl->setRange(start, end);
}

void TrackFeatureAnalyzer::setPosition(uint64_t frame) {
    if (!_impl) return;
    _impl->mono.clear();
    _impl->position = frame;
}

uint64_t TrackFeatureAnalyzer::marginFrames(uint32_t sampleRate) {
    const uint32_t rate = std::clamp(sampleRate, kMinSampleRate, kMaxSampleRate);
    return fftLengthFor(kColumnFft, rate) / 2 + (uint64_t)(rate / kFineRate) + 2;
}

void TrackFeatureAnalyzer::process(const float* samples, size_t frames, uint32_t channels, uint32_t mask) {
    if (_impl) _impl->process(samples, frames, channels, mask);
}

void TrackFeatureAnalyzer::process(const double* samples, size_t frames, uint32_t channels, uint32_t mask) {
    if (_impl) _impl->process(samples, frames, channels, mask);
}

FeaturePart TrackFeatureAnalyzer::takePart() {
    FeaturePart part;
    if (_impl) {
        _impl->flush();
        part = std::move(_impl->part);
        _impl.reset();
    } else {
        part.failed = true;
    }
    return part;
}

#pragma mark - Whole track

std::vector<float> selfSimilarity(const std::vector<float>& spec, const std::vector<float>& chroma) {
    constexpr size_t N = kSsmSize, D = kSpecBands + kChromaBands, perSlice = kTrackColumns / N;
    std::vector<float> v(N * D, 0.0f);
    for (size_t s = 0; s < N; ++s) {
        for (size_t c = s * perSlice; c < (s + 1) * perSlice; ++c) {
            for (size_t b = 0; b < kSpecBands; ++b) v[s * D + b] += spec[b * kTrackColumns + c];
            for (size_t b = 0; b < kChromaBands; ++b) v[s * D + kSpecBands + b] += chroma[b * kTrackColumns + c] * 0.7f;
        }
    }
    for (size_t d = 0; d < D; ++d) {
        double mean = 0.0;
        for (size_t s = 0; s < N; ++s) mean += v[s * D + d];
        mean /= N;
        for (size_t s = 0; s < N; ++s) v[s * D + d] = (float)(v[s * D + d] - mean);
    }
    for (size_t s = 0; s < N; ++s) {
        float sum = 0.0f;
        vDSP_svesq(&v[s * D], 1, &sum, D);
        // Slices that differ from the mean by rounding only are unrelated, not noise
        const float scale = 1.0f / std::max(std::sqrt(sum), 1e-3f);
        vDSP_vsmul(&v[s * D], 1, &scale, &v[s * D], 1, D);
    }
    std::vector<float> transposed(N * D), ssm(N * N);
    vDSP_mtrans(v.data(), 1, transposed.data(), 1, D, N);
    vDSP_mmul(v.data(), 1, transposed.data(), 1, ssm.data(), 1, N, N, D);
    for (float& x : ssm) x = std::clamp(x * 0.5f + 0.5f, 0.0f, 1.0f);
    return ssm;
}

namespace {

// Autocorrelation of the onsets at one, two, four and eight beats, then the
// phase that catches the most onset and bass
void findBeat(const std::vector<float>& onset, const std::vector<float>& bass, double& bpm, double& offset) {
    const int64_t count = (int64_t)onset.size();
    float best = -1.0f;
    double last = bpm;
    for (int step = 0; step < 1000; ++step) {
        const double tempo = 80.0 + step * 0.1;
        const double lag = 60.0 / tempo * kFineRate;
        const int64_t n = std::min<int64_t>(count - (int64_t)(lag * 8.0) - 2, 12000);
        if (n < 100) break;
        float sum = 0.0f;
        for (double beats : { 1.0, 2.0, 4.0, 8.0 }) {
            float product = 0.0f;
            vDSP_dotpr(onset.data(), 1, onset.data() + std::llround(lag * beats), 1, &product, (vDSP_Length)n);
            sum += product;
        }
        // Neighbouring tempos share their whole-frame lags: take the middle of them
        if (sum > best) {
            best = sum;
            bpm = last = tempo;
        } else if (sum == best && tempo - last < 0.15) {
            last = tempo;
        }
    }
    bpm = (bpm + last) / 2.0;

    best = -1.0f;
    const double period = 60.0 / bpm * kFineRate;
    for (int p = 0; p < 64; ++p) {
        double sum = 0.0;
        for (double x = p / 64.0 * period; (int64_t)x < count; x += period) {
            sum += onset[(size_t)x] + 0.7f * bass[(size_t)x];
        }
        if (sum > best) {
            best = (float)sum;
            offset = p / 64.0 * 60.0 / bpm;
        }
    }
}

// How much the track changes at each slice: a checkerboard along the diagonal
std::vector<float> noveltyOf(const std::vector<float>& ssm) {
    constexpr size_t N = kSsmSize, K = 12;
    std::vector<float> novelty(N, 0.0f);
    for (size_t s = K; s < N - K; ++s) {
        float sum = 0.0f;
        for (size_t i = 1; i <= K; ++i) {
            for (size_t j = 1; j <= K; ++j) {
                sum += ssm[(s - i) * N + s - j] + ssm[(s + i - 1) * N + s + j - 1] - 2.0f * ssm[(s - i) * N + s + j - 1];
            }
        }
        // Rounding alone is no change
        novelty[s] = sum > 1e-2f ? sum : 0.0f;
    }
    normalise(novelty, 0.995);
    return novelty;
}

// Mean over `seconds` around each column
std::vector<float> smoothed(const std::vector<float>& values, double seconds, double duration) {
    const int64_t count = (int64_t)values.size();
    const int64_t radius = std::max<int64_t>(1, (int64_t)(seconds / duration * (double)count / 2.0));
    std::vector<double> sums(values.size() + 1, 0.0);
    for (size_t i = 0; i < values.size(); ++i) sums[i + 1] = sums[i] + values[i];
    std::vector<float> out(values.size());
    for (int64_t i = 0; i < count; ++i) {
        const int64_t a = std::max<int64_t>(0, i - radius), z = std::min(count, i + radius + 1);
        out[(size_t)i] = (float)((sums[(size_t)z] - sums[(size_t)a]) / (double)(z - a));
    }
    return out;
}

}  // namespace

std::optional<TrackFeatures> TrackFeatureAnalyzer::finish(std::vector<FeaturePart> parts) {
    constexpr size_t C = kTrackColumns;

    // The parts must cover the track without a gap; ones past its end are empty
    uint64_t total = 0;
    for (const FeaturePart& p : parts) {
        if (p.failed || p.sampleRate != parts[0].sampleRate || p.expectedFrames != parts[0].expectedFrames) {
            return std::nullopt;
        }
        if (p.frames == 0) continue;
        if (p.start != total) return std::nullopt;
        total += p.frames;
    }
    if (parts.empty() || total == 0) return std::nullopt;
    const uint32_t sampleRate = parts[0].sampleRate;
    const uint64_t expected = parts[0].expectedFrames;

    TrackFeatures out;
    out.duration = (double)total / sampleRate;
    if (out.duration < kMinTrackSeconds) return std::nullopt;

    // Fine frames
    const size_t fineCount = (size_t)(out.duration * kFineRate) + 1;
    const size_t partPool = parts[0].pool;
    const size_t pool = std::max(partPool, poolFor(fineCount));
    out.fineRate = kFineRate / (double)pool;
    out.fineCount = (fineCount + pool - 1) / pool;
    out.fineSpec.assign(out.fineCount * kFineBands, 0);
    std::vector<float> bass(fineCount, 0.0f), mid = bass, high = bass, flux = bass;
    for (FeaturePart& p : parts) {
        for (size_t i = 0; i < p.bass.size() && p.firstFine + i < fineCount; ++i) {
            bass[p.firstFine + i] = p.bass[i];
            mid[p.firstFine + i] = p.mid[i];
            high[p.firstFine + i] = p.high[i];
            flux[p.firstFine + i] = p.flux[i];
        }
        for (size_t row = 0; row < p.fineSpec.size() / kFineBands; ++row) {
            const size_t to = (p.firstRow + row) * partPool / pool;
            if (to >= out.fineCount) break;
            for (size_t b = 0; b < kFineBands; ++b) {
                uint8_t& v = out.fineSpec[to * kFineBands + b];
                v = std::max(v, p.fineSpec[row * kFineBands + b]);
            }
        }
        p.fineSpec = {};
    }
    normalise(bass);
    normalise(mid);
    normalise(high);

    // Onset: flux above its local mean
    std::vector<float> onset(fineCount);
    {
        std::vector<double> sums(fineCount + 1, 0.0);
        for (size_t i = 0; i < fineCount; ++i) sums[i + 1] = sums[i] + flux[i];
        for (size_t i = 0; i < fineCount; ++i) {
            const size_t a = i > 20 ? i - 20 : 0, z = std::min(fineCount, i + 21);
            onset[i] = std::max(0.0f, (float)(flux[i] - 1.2 * (sums[z] - sums[a]) / (double)(z - a)));
        }
    }
    normalise(onset, 0.99);
    findBeat(onset, bass, out.bpm, out.beatOffset);

    out.fineFeat.assign(out.fineCount * 4, 0.0f);
    const std::vector<float>* fineRows[4] = { &bass, &mid, &high, &onset };
    for (size_t k = 0; k < 4; ++k) {
        for (size_t i = 0; i < fineCount; ++i) {
            float& v = out.fineFeat[i / pool * 4 + k];
            v = std::max(v, (*fineRows[k])[i]);
        }
    }

    // Columns of the declared length, joined, then moved to the decoded one:
    // the same column unless the lengths differ by half a column or more
    std::vector<FeatureColumn> gathered;
    for (FeaturePart& p : parts) {
        if (gathered.size() < p.firstColumn + p.columns.size()) gathered.resize(p.firstColumn + p.columns.size());
        for (size_t i = 0; i < p.columns.size(); ++i) gathered[p.firstColumn + i].add(p.columns[i]);
        p.columns = {};
    }
    while (!gathered.empty() && gathered.back().frames == 0) gathered.pop_back();
    if (gathered.empty()) return std::nullopt;
    std::vector<FeatureColumn> columns(C);
    {
        std::vector<bool> filled(C, false);
        const double gridLength = (double)expected / C, columnLength = (double)total / C;
        for (size_t g = 0; g < gathered.size(); ++g) {
            const double centre = std::min(((double)g + 0.5) * gridLength, (double)(total - 1));
            const size_t c = std::min(C - 1, (size_t)(centre / columnLength));
            columns[c].add(gathered[g]);
            filled[c] = true;
        }
        for (size_t c = 0; c < C; ++c) {
            if (filled[c]) continue;
            columns[c] = gathered[std::min(gathered.size() - 1, (size_t)(((double)c + 0.5) * columnLength / gridLength))];
        }
    }

    out.track.assign(kTrackRows * C * 4, 0.0f);
    out.spec.assign(kSpecBands * C, 0.0f);
    out.chroma.assign(kChromaBands * C, 0.0f);
    auto set = [&out](size_t row, size_t c, size_t k, float v) { out.track[(row * C + c) * 4 + k] = v; };
    std::vector<float> loud(C);
    for (size_t c = 0; c < C; ++c) {
        const FeatureColumn& column = columns[c];
        const double frames = (double)std::max<uint64_t>(column.frames, 1);
        const float square[2] = { (float)(column.sumSq[0] / frames), (float)(column.sumSq[1] / frames) };
        const float rms[2] = { std::sqrt(square[0]), std::sqrt(square[1]) };
        for (size_t ch = 0; ch < 2; ++ch) {
            set(ch, c, 0, column.min[ch]);
            set(ch, c, 1, column.max[ch]);
            set(ch, c, 2, rms[ch]);
        }
        set(0, c, 3, std::max(column.max[0], -column.min[0]) / std::max(rms[0], 1e-5f) / 12.0f);
        set(1, c, 3, (float)(column.sumLR / frames) / std::max(std::sqrt(square[0] * square[1]), 1e-9f));
        loud[c] = std::sqrt((square[0] + square[1]) / 2.0f);

        const float spectra = (float)std::max<uint32_t>(column.spectra, 1);
        for (size_t b = 0; b < kSpecBands; ++b) out.spec[b * C + c] = column.bands[b] / spectra;

        // Pitch classes, and the hue of the key on the circle of fifths
        double strongest = 1e-12;
        for (double v : column.chroma) strongest = std::max(strongest, v);
        float x = 0.0f, y = 0.0f, sum = 0.0f;
        for (size_t b = 0; b < kChromaBands; ++b) {
            const float v = (float)std::sqrt(column.chroma[b] / strongest);
            out.chroma[b * C + c] = v;
            const float weight = v * v * v, angle = (float)((b * 7) % 12) / 12.0f * 2.0f * (float)kPi;
            x += weight * std::cos(angle);
            y += weight * std::sin(angle);
            sum += weight;
        }
        sum = std::max(sum, 1e-6f);
        set(4, c, 0, x / sum);
        set(4, c, 1, y / sum);
        set(4, c, 2, std::sqrt(x * x + y * y) / sum);

        const double magnitude = column.magnitude + 1e-9, bins = (double)std::max<uint64_t>(column.bins, 1);
        set(3, c, 1, (float)(column.centroid / magnitude));
        set(3, c, 2, (float)std::min(1.0, std::exp(column.logMagnitude / bins) / (magnitude / bins) * 1.5));

        const size_t first = std::min(fineCount - 1, fineCount * c / C);
        const size_t last = std::max(first + 1, std::min(fineCount, fineCount * (c + 1) / C));
        for (size_t k = 0; k < 4; ++k) {
            const float peak = *std::max_element(fineRows[k]->begin() + (ptrdiff_t)first,
                                                 fineRows[k]->begin() + (ptrdiff_t)last);
            if (k < 3) set(2, c, k, peak);
            else set(3, c, 0, peak);
        }
    }
    normalise(loud, 0.99);
    snapToBytes(out.spec);
    snapToBytes(out.chroma);

    // Sections: cut at the peaks of novelty, alike ones share a kind
    constexpr size_t N = kSsmSize, perSlice = C / N, kEdge = 12;
    out.ssm = selfSimilarity(out.spec, out.chroma);
    const std::vector<float> novelty = noveltyOf(out.ssm);
    std::vector<size_t> cuts = { 0 };
    for (size_t s = kEdge; s < N - kEdge && cuts.size() < kMaxSegments - 1; ++s) {
        if (novelty[s] > 0.35f && s - cuts.back() > 8 &&
            novelty[s] == *std::max_element(novelty.begin() + (ptrdiff_t)(s - 8), novelty.begin() + (ptrdiff_t)(s + 9))) {
            cuts.push_back(s);
        }
    }
    cuts.push_back(N);
    out.segmentCount = cuts.size() - 1;
    out.segments.assign(kMaxSegments * 4, 0.0f);
    std::vector<size_t> kinds;
    for (size_t i = 0; i < out.segmentCount; ++i) {
        size_t kind = i;
        float best = 0.68f;
        for (size_t j = 0; j < i; ++j) {
            float sum = 0.0f, count = 0.0f;
            for (size_t a = cuts[i]; a < cuts[i + 1]; a += 2) {
                for (size_t b = cuts[j]; b < cuts[j + 1]; b += 2) {
                    sum += out.ssm[a * N + b];
                    count += 1.0f;
                }
            }
            if (sum / count > best) {
                best = sum / count;
                kind = kinds[j];
            }
        }
        kinds.push_back(kind);
        const size_t from = cuts[i] * perSlice, to = cuts[i + 1] * perSlice;
        float level = 0.0f;
        for (size_t c = from; c < to; ++c) {
            level += loud[c];
            set(4, c, 3, (float)kind / (float)kMaxSegments);
        }
        out.segments[i * 4] = (float)cuts[i] / N;
        out.segments[i * 4 + 1] = (float)cuts[i + 1] / N;
        out.segments[i * 4 + 2] = (float)kind;
        out.segments[i * 4 + 3] = level / (float)(to - from);
    }

    // Loudness: as it is, over 1, 4 and 16 seconds, and how much has been played
    const std::vector<float> smooth[3] = { smoothed(loud, 1.0, out.duration), smoothed(loud, 4.0, out.duration),
                                           smoothed(loud, 16.0, out.duration) };
    double sum = 0.0;
    for (float v : loud) sum += v;
    sum = std::max(sum, 1e-6);
    double played = 0.0;
    for (size_t c = 0; c < C; ++c) {
        played += loud[c];
        set(2, c, 3, loud[c]);
        set(3, c, 3, novelty[c / perSlice]);
        for (size_t k = 0; k < 3; ++k) set(5, c, k, smooth[k][c]);
        set(5, c, 3, (float)(played / sum));
    }
    return out;
}

JL_COMPONENT_END
