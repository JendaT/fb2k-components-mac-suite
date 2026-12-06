//
//  MeterEngine.cpp
//  core/levelmeter
//

#include "levelmeter/MeterEngine.h"
#include "levelmeter/MeterScale.h"
#include <algorithm>
#include <cmath>
#include <limits>

JL_COMPONENT_BEGIN(levelmeter)

namespace {
const double kNegInf = -std::numeric_limits<double>::infinity();
// The needle's end stop sits a little past the top of the VU scale (+3).
const double kNeedleStopVu = 3.6;
// Longest stretch idle() simulates in one go (keeps the silence buffer small).
const double kMaxIdleStep = 0.1;
// An RMS below this has nothing left that shows, in the bars or in the
// true peak history.
const float kRmsRestDb = -120.0f;
// A sample at full scale. The largest 16-bit sample is 32767/32768
// (0.99997), so a threshold such as 0.99999 would miss a clipped 16-bit
// track's positive half; 24-bit and float maxima are above this too.
const float kFullScale = 32767.0f / 32768.0f;
} // namespace

Snapshot::Snapshot() : momentary(kNegInf), shortTerm(kNegInf), integrated(kNegInf) {}

MeterEngine::MeterEngine() {
    std::fill(std::begin(_psrSlot), std::end(_psrSlot), 0.0f);
    setSampleRate(48000.0);
}

void MeterEngine::configure(const EngineSettings &s) {
    const bool needleChanged = s.needle != _settings.needle;
    _settings = s;
    breakFullScaleRun();   // a run counted under other settings no longer applies
    const double sr = _sampleRate;
    _sampleRate = 0;   // force every detector to pick up the new settings
    setSampleRate(sr);
    if (needleChanged) {
        for (int c = 0; c < 2; ++c) { _vu[c].reset(); _ppm[c].reset(); }
    }
}

void MeterEngine::setSampleRate(double sr) {
    if (sr <= 0 || sr == _sampleRate) return;
    _sampleRate = sr;
    const double ref = dbToLinear(_settings.referenceDbfs);
    const PpmTiming ppm = ppmTiming(_settings.needle);
    for (int c = 0; c < 2; ++c) {
        _rms[c].configure(sr, _settings.rmsWindowSeconds);
        _vu[c].configure(sr);
        _vu[c].setMaxValue(ref * dbToLinear(kNeedleStopVu));
        _ppm[c].configure(sr, ppm.attackSeconds, ppm.fallDbPerSecond);
    }
    _stereo.configure(sr, _settings.correlationSeconds);
    _loudness.configure(sr, _channels);
}

void MeterEngine::runDetectors(const float *lr, size_t frames) {
    const bool vu = _settings.needle == NeedleBallistics::VU;
    float peak[2] = { _blockSample[0], _blockSample[1] };
    const int overSamples = _settings.overSamples;
    for (size_t i = 0; i < frames; ++i) {
        const float l = lr[2 * i], r = lr[2 * i + 1];
        _rms[0].push(l);
        _rms[1].push(r);
        if (vu) { _vu[0].push(l); _vu[1].push(r); }
        else    { _ppm[0].push(l); _ppm[1].push(r); }
        _stereo.push(l, r);
        peak[0] = std::max(peak[0], std::fabs(l));
        peak[1] = std::max(peak[1], std::fabs(r));
        if (overSamples > 1) {
            const float x[2] = { l, r };
            for (int c = 0; c < 2; ++c) {
                _fullScaleRun[c] = std::fabs(x[c]) >= kFullScale ? _fullScaleRun[c] + 1 : 0;
                if (_fullScaleRun[c] >= overSamples) _overSeen[c] = true;
            }
        }
    }
    _blockSample[0] = peak[0];
    _blockSample[1] = peak[1];
    float tpMax = 0.0f;
    for (int c = 0; c < 2; ++c) {
        // The true peak filters always run so they hold valid history when
        // the setting is switched on mid-track.
        const float tp = _tp[c].process(lr + c, frames, 2);
        _blockTrue[c] = std::max(_blockTrue[c], tp);
        tpMax = std::max(tpMax, _settings.truePeak ? tp : 0.0f);
    }
    if (!_settings.truePeak) tpMax = std::max(peak[0], peak[1]);
    notePsrPeak(tpMax, frames);
}

void MeterEngine::notePsrPeak(float peak, size_t frames) {
    const size_t slotLength = (size_t)std::max(1.0, _sampleRate * 0.1);
    _psrSlot[_psrPos] = std::max(_psrSlot[_psrPos], peak);
    _psrFill += frames;
    while (_psrFill >= slotLength) {
        _psrFill -= slotLength;
        _psrPos = (_psrPos + 1) % kPsrSlots;
        _psrSlot[_psrPos] = _psrFill > 0 ? peak : 0.0f;
    }
}

const float *MeterEngine::finiteSamples(const float *lr, size_t frames) {
    const size_t n = frames * 2;
    size_t i = 0;
    while (i < n && std::isfinite(lr[i])) ++i;
    if (i == n) return lr;
    // A NaN or infinity would stay in the recursive detectors until restart:
    // read it as silence instead.
    _finite.assign(lr, lr + n);
    for (; i < n; ++i) {
        if (!std::isfinite(_finite[i])) _finite[i] = 0.0f;
    }
    return _finite.data();
}

void MeterEngine::process(const float *lr, size_t frames, double sampleRate, int channels) {
    if (!lr || frames == 0 || sampleRate <= 0) return;
    lr = finiteSamples(lr, frames);
    channels = channels == 1 ? 1 : 2;
    if (channels != _channels) {
        _channels = channels;
        _loudness.configure(_sampleRate, _channels);
    }
    setSampleRate(sampleRate);
    runDetectors(lr, frames);
    _loudness.process(lr, frames);
    _gotAudio = true;
}

void MeterEngine::idle(double dt) {
    // No audio: the next samples do not continue the last ones.
    breakFullScaleRun();
    if (dt <= 0 || _sampleRate <= 0) return;
    // Silence changes nothing more once the detectors are at rest; the
    // bars fall in advance().
    if (detectorsSettled()) return;
    dt = std::min(dt, kMaxIdleStep);
    const size_t frames = (size_t)std::lround(dt * _sampleRate);
    if (frames == 0) return;
    if (_silence.size() < frames * 2) _silence.assign(frames * 2, 0.0f);
    runDetectors(_silence.data(), frames);
    _loudness.pushSilence(dt);
}

void MeterEngine::advance(double dt) {
    dt = std::max(dt, 0.0);
    const double fall = _settings.peakFallDbPerSecond * dt;
    const double ref = dbToLinear(_settings.referenceDbfs);
    const bool vu = _settings.needle == NeedleBallistics::VU;
    const float rmsGain = _settings.rmsSineReadsPeak ? 1.4142135623730951f : 1.0f;

    for (int c = 0; c < 2; ++c) {
        ChannelReading &r = _snap.ch[c];
        const float level = _settings.truePeak ? std::max(_blockTrue[c], _blockSample[c]) : _blockSample[c];
        const float db = linearToDb(level);

        r.peakDb = db >= r.peakDb ? db : std::max(db, (float)(r.peakDb - fall));

        if (db >= r.holdDb) {
            r.holdDb = db;
            _holdTimer[c] = 0.0;
        } else {
            _holdTimer[c] += dt;
            if (!_settings.peakHoldForever && _holdTimer[c] > _settings.peakHoldSeconds) {
                r.holdDb = std::max(r.peakDb, (float)(r.holdDb - fall));
            }
        }

        r.maxDb = std::max(r.maxDb, db);
        const bool over = _settings.overSamples > 1 ? _overSeen[c] : db >= _settings.clipDbfs;
        if (over) r.clip = true;
        _overSeen[c] = false;
        r.rmsDb = linearToDb(_rms[c].rms() * rmsGain);
        const double needle = vu ? _vu[c].value() : _ppm[c].value();
        r.needleDb = linearToDb(needle / ref);
    }

    _snap.channels = _channels;
    if (_channels == 1) {
        // Mono reaches both channels identically; keep the readouts identical
        // even where the right channel was filtered from an exact copy.
        _snap.ch[1] = _snap.ch[0];
    }
    _snap.momentary = _loudness.momentary();
    _snap.shortTerm = _loudness.shortTerm();
    _snap.integrated = _loudness.integrated();
    _snap.range = _loudness.range();
    _snap.measuredSeconds = _loudness.measuredSeconds();
    // Only real audio counts towards the measurement's peak.
    if (_gotAudio) {
        for (int c = 0; c < 2; ++c) {
            const float level = _settings.truePeak ? std::max(_blockTrue[c], _blockSample[c]) : _blockSample[c];
            _measurementPeakDb = std::max(_measurementPeakDb, linearToDb(level));
        }
    }
    _snap.truePeakMaxDb = _measurementPeakDb;

    float recentPeak = 0.0f;
    for (float p : _psrSlot) recentPeak = std::max(recentPeak, p);
    _snap.psrDb = std::isfinite(_snap.shortTerm) && recentPeak > 0
        ? (float)(linearToDb(recentPeak) - _snap.shortTerm) : 0.0f;

    _snap.stereoSilent = _stereo.silent() || _channels == 1;
    _snap.correlation = _channels == 1 ? 1.0f : _stereo.correlation();
    _snap.balanceDb = _channels == 1 ? 0.0f : _stereo.balanceDb();
    _snap.active = _gotAudio;

    _blockSample[0] = _blockSample[1] = 0.0f;
    _blockTrue[0] = _blockTrue[1] = 0.0f;
    _gotAudio = false;
}

bool MeterEngine::detectorsSettled() const {
    if (_snap.active || !_snap.stereoSilent) return false;
    if (std::isfinite(_snap.momentary) || std::isfinite(_snap.shortTerm)) return false;
    // An RMS this low over 50 ms or more also leaves nothing in the true
    // peak history, a few samples long.
    for (const ChannelReading &r : _snap.ch) {
        if (r.rmsDb > kRmsRestDb || r.needleDb > vu_face::kRestVu) return false;
    }
    return true;
}

bool MeterEngine::settled(double restDb) const {
    if (!detectorsSettled()) return false;
    for (const ChannelReading &r : _snap.ch) {
        if (r.peakDb > restDb) return false;
        // A hold kept until reset does not move.
        if (r.holdDb > restDb && !_settings.peakHoldForever) return false;
    }
    return true;
}

void MeterEngine::resetPeaks() {
    for (int c = 0; c < 2; ++c) {
        _snap.ch[c].maxDb = kFloorDb;
        _snap.ch[c].holdDb = kFloorDb;
        _snap.ch[c].clip = false;
        _overSeen[c] = false;
        _holdTimer[c] = 0.0;
    }
}

void MeterEngine::breakFullScaleRun() {
    _fullScaleRun[0] = _fullScaleRun[1] = 0;
}

void MeterEngine::resetLoudness() {
    _loudness.reset();
    _measurementPeakDb = kFloorDb;
    _snap.truePeakMaxDb = kFloorDb;
    _snap.momentary = _snap.shortTerm = _snap.integrated = kNegInf;
    _snap.range = 0.0;
    _snap.measuredSeconds = 0.0;
}

JL_COMPONENT_END
