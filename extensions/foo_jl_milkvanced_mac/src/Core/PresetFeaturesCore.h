//
//  PresetFeaturesCore.h
//  foo_jl_milkvanced_mac
//
//  Experimental "similar by settings": a small numeric fingerprint of a MilkDrop
//  preset's base settings, normalised across the loaded pack, so the cycle can
//  pick a next preset that looks alike. Pure C++ (no SDK, no AppKit).
//
//  Feature vector (kFeatureCount dims, weight in brackets):
//    motion      0 |zoom-1| [1.0]   1 |rot| [1.0]   2 warp [1.0]
//                3 |dx|+|dy| [0.75]  4 |sx-1|+|sy-1| [0.75]
//    persistence 5 fDecay [1.0]  6 fVideoEchoAlpha [1.0]  7 |fVideoEchoZoom-1| [0.5]
//    colour      8 fGammaAdj [0.75]  9 wave brightness (mean rgb) [0.5]
//                10 wave saturation (max-min rgb) [0.5]
//                11 bBrighten-bDarken [0.75]  12 bInvert+bSolarize [0.75]
//    wave style  13-15 nWaveMode bucket one-hot: round {0,1,5} / spiro {2,3} /
//                line {4,6,7} [0.35 each]  16 dots+thick+additive [0.5]
//                17 fWaveAlpha [0.35]  18 fWaveScale [0.35]
//    structure   19 enabled custom shapes [1.5]  20 enabled custom waves [1.5]
//                21 warp shader [2.0]  22 comp shader [2.0]
//                23 motion vectors visible [0.75]  24 borders visible [0.75]
//
//  Normalisation: per feature robust z-score ((x - median) / IQR; mean absolute
//  deviation, then 1, when the IQR is ~0), clamped to +-3, times sqrt(weight), so
//  the distance (squared Euclidean on the table) is the weighted squared sum.
//  Presets whose file could not be read get an all-zero (median) row.
//

#pragma once

#include <algorithm>
#include <array>
#include <cctype>
#include <cmath>
#include <cstddef>
#include <string>
#include <vector>

namespace milk {

constexpr size_t kFeatureCount = 25;
// Bytes read per preset: base values, custom waves and shapes come first.
// Shader presence comes from the PSVERSION_WARP/COMP header lines.
constexpr size_t kFeatureReadBytes = 32 * 1024;

struct PresetFeatures {
    std::array<float, kFeatureCount> v{};
    bool ok = false;   // false: unreadable, gets a neutral row
};

inline const std::array<float, kFeatureCount> &presetFeatureWeights() {
    static const std::array<float, kFeatureCount> w = {
        1.0f, 1.0f, 1.0f, 0.75f, 0.75f,         // motion
        1.0f, 1.0f, 0.5f,                       // persistence
        0.75f, 0.5f, 0.5f, 0.75f, 0.75f,        // colour
        0.35f, 0.35f, 0.35f, 0.5f, 0.35f, 0.35f, // wave style
        1.5f, 1.5f, 2.0f, 2.0f, 0.75f, 0.75f};  // structure
    return w;
}

namespace featdetail {

inline bool isSpace(char c) { return c == ' ' || c == '\t' || c == '\r' || c == '\n'; }

// Locale-independent decimal parse; false on garbage.
inline bool parseNumber(const char *s, const char *e, double &out) {
    while (s < e && isSpace(*s)) s++;
    while (e > s && isSpace(e[-1])) e--;
    if (s >= e) return false;
    double sign = 1;
    if (*s == '+' || *s == '-') { if (*s == '-') sign = -1; s++; }
    double val = 0;
    bool digits = false;
    while (s < e && *s >= '0' && *s <= '9') { val = val * 10 + (*s - '0'); s++; digits = true; }
    if (s < e && *s == '.') {
        s++;
        double scale = 0.1;
        while (s < e && *s >= '0' && *s <= '9') { val += (*s - '0') * scale; scale *= 0.1; s++; digits = true; }
    }
    if (!digits) return false;
    if (s < e && (*s == 'e' || *s == 'E')) {
        s++;
        int esign = 1, ex = 0;
        if (s < e && (*s == '+' || *s == '-')) { if (*s == '-') esign = -1; s++; }
        bool ed = false;
        while (s < e && *s >= '0' && *s <= '9') { if (ex < 400) ex = ex * 10 + (*s - '0'); s++; ed = true; }
        if (!ed) return false;
        val *= std::pow(10.0, esign * ex);
    }
    if (s != e) return false;
    if (!std::isfinite(val)) return false;
    out = sign * val;
    return true;
}

inline bool keyIs(const char *k, size_t n, const char *lit) {
    size_t m = std::char_traits<char>::length(lit);
    if (n != m) return false;
    for (size_t i = 0; i < n; i++)
        if (std::tolower((unsigned char)k[i]) != std::tolower((unsigned char)lit[i])) return false;
    return true;
}

inline bool keyStarts(const char *k, size_t n, const char *lit) {
    size_t m = std::char_traits<char>::length(lit);
    if (n < m) return false;
    for (size_t i = 0; i < m; i++)
        if (std::tolower((unsigned char)k[i]) != std::tolower((unsigned char)lit[i])) return false;
    return true;
}

// Index 0-3 of "shapecode_N_enabled" / "wavecode_N_enabled", else -1.
inline int codeEnabledIndex(const char *k, size_t n, const char *prefix) {
    size_t m = std::char_traits<char>::length(prefix);
    if (!keyStarts(k, n, prefix) || n != m + 9) return -1;   // prefix + "N_enabled"
    char d = k[m];
    if (d < '0' || d > '3') return -1;
    if (!keyIs(k + m + 1, n - m - 1, "_enabled")) return -1;
    return d - '0';
}

} // namespace featdetail

// Raw base values (MilkDrop defaults when a key is missing or unparsable).
struct PresetRawValues {
    double zoom = 1, rot = 0, warp = 1, dx = 0, dy = 0, sx = 1, sy = 1;
    double decay = 0.98, echoAlpha = 0, echoZoom = 2, gamma = 2;
    double waveR = 1, waveG = 1, waveB = 1;
    double brighten = 0, darken = 0, invert = 0, solarize = 0;
    double waveMode = 0, dots = 0, thick = 0, additive = 0, waveAlpha = 0.8, waveScale = 1;
    double obSize = 0.01, obA = 0, ibSize = 0.01, ibA = 0;
    double mvX = 12, mvY = 9, mvA = 1;
    double psWarp = 0, psComp = 0;
    bool shapeOn[4] = {false, false, false, false};
    bool waveOn[4] = {false, false, false, false};
    bool warpLine = false, compLine = false;
};

inline PresetRawValues parsePresetRaw(const std::string &text) {
    using namespace featdetail;
    PresetRawValues r;
    struct Entry { const char *key; double *dst; };
    const Entry table[] = {
        {"zoom", &r.zoom}, {"rot", &r.rot}, {"warp", &r.warp}, {"dx", &r.dx}, {"dy", &r.dy},
        {"sx", &r.sx}, {"sy", &r.sy}, {"fDecay", &r.decay}, {"fVideoEchoAlpha", &r.echoAlpha},
        {"fVideoEchoZoom", &r.echoZoom}, {"fGammaAdj", &r.gamma},
        {"bBrighten", &r.brighten}, {"bDarken", &r.darken}, {"bInvert", &r.invert}, {"bSolarize", &r.solarize},
        {"nWaveMode", &r.waveMode}, {"bWaveDots", &r.dots}, {"bWaveThick", &r.thick},
        {"bAdditiveWaves", &r.additive}, {"fWaveAlpha", &r.waveAlpha}, {"fWaveScale", &r.waveScale},
        {"ob_size", &r.obSize}, {"ob_a", &r.obA}, {"ib_size", &r.ibSize}, {"ib_a", &r.ibA},
        {"nMotionVectorsX", &r.mvX}, {"nMotionVectorsY", &r.mvY}, {"mv_a", &r.mvA},
        {"PSVERSION_WARP", &r.psWarp}, {"PSVERSION_COMP", &r.psComp},
    };
    const char *p = text.data(), *end = p + text.size();
    while (p < end) {
        const char *eol = p;
        while (eol < end && *eol != '\n') eol++;
        const char *ks = p;
        while (ks < eol && isSpace(*ks)) ks++;
        const char *eq = ks;
        while (eq < eol && *eq != '=') eq++;
        if (eq < eol) {
            const char *ke = eq;
            while (ke > ks && isSpace(ke[-1])) ke--;
            size_t kn = (size_t)(ke - ks);
            // Equation lines are the bulk of the file: reject them by first letter cheaply.
            char c0 = kn ? (char)std::tolower((unsigned char)*ks) : 0;
            if (c0 == 'w' && keyIs(ks, kn, "warp_1")) r.warpLine = true;
            else if (c0 == 'c' && keyIs(ks, kn, "comp_1")) r.compLine = true;
            else if (kn && kn <= 20 && !keyStarts(ks, kn, "per_") && !keyStarts(ks, kn, "wave_") && !keyStarts(ks, kn, "shape_")) {
                bool matched = false;
                for (const auto &e : table) {
                    if (keyIs(ks, kn, e.key)) {
                        double v;
                        if (parseNumber(eq + 1, eol, v)) *e.dst = v;
                        matched = true;
                        break;
                    }
                }
                if (!matched) {
                    int si = codeEnabledIndex(ks, kn, "shapecode_");
                    int wi = si < 0 ? codeEnabledIndex(ks, kn, "wavecode_") : -1;
                    double v;
                    if (si >= 0 && parseNumber(eq + 1, eol, v)) r.shapeOn[si] = v != 0;
                    if (wi >= 0 && parseNumber(eq + 1, eol, v)) r.waveOn[wi] = v != 0;
                }
            } else if (kn && keyIs(ks, kn, "wave_r")) {   // base wave colour despite the "wave_" filter
                double v; if (parseNumber(eq + 1, eol, v)) r.waveR = v;
            } else if (kn && keyIs(ks, kn, "wave_g")) {
                double v; if (parseNumber(eq + 1, eol, v)) r.waveG = v;
            } else if (kn && keyIs(ks, kn, "wave_b")) {
                double v; if (parseNumber(eq + 1, eol, v)) r.waveB = v;
            }
        }
        p = eol < end ? eol + 1 : end;
    }
    return r;
}

inline PresetFeatures featuresFromRaw(const PresetRawValues &r) {
    PresetFeatures f;
    auto &v = f.v;
    auto on = [](double x) { return x != 0 ? 1.0 : 0.0; };
    v[0] = (float)std::fabs(r.zoom - 1);
    v[1] = (float)std::fabs(r.rot);
    v[2] = (float)r.warp;
    v[3] = (float)(std::fabs(r.dx) + std::fabs(r.dy));
    v[4] = (float)(std::fabs(r.sx - 1) + std::fabs(r.sy - 1));
    v[5] = (float)r.decay;
    v[6] = (float)r.echoAlpha;
    v[7] = (float)std::fabs(r.echoZoom - 1);
    v[8] = (float)r.gamma;
    double mx = std::max({r.waveR, r.waveG, r.waveB}), mn = std::min({r.waveR, r.waveG, r.waveB});
    v[9] = (float)((r.waveR + r.waveG + r.waveB) / 3);
    v[10] = (float)(mx - mn);
    v[11] = (float)(on(r.brighten) - on(r.darken));
    v[12] = (float)(on(r.invert) + on(r.solarize));
    int mode = (int)std::lround(r.waveMode);
    int bucket = (mode == 2 || mode == 3) ? 1 : ((mode == 4 || mode == 6 || mode == 7) ? 2 : 0);
    v[13] = bucket == 0; v[14] = bucket == 1; v[15] = bucket == 2;
    v[16] = (float)(on(r.dots) + on(r.thick) + on(r.additive));
    v[17] = (float)r.waveAlpha;
    v[18] = (float)r.waveScale;
    int shapes = 0, waves = 0;
    for (int i = 0; i < 4; i++) { shapes += r.shapeOn[i]; waves += r.waveOn[i]; }
    v[19] = (float)shapes;
    v[20] = (float)waves;
    v[21] = (r.psWarp >= 2 || r.warpLine) ? 1.f : 0.f;
    v[22] = (r.psComp >= 2 || r.compLine) ? 1.f : 0.f;
    v[23] = (r.mvA > 0.001 && r.mvX >= 1 && r.mvY >= 1) ? 1.f : 0.f;
    v[24] = ((r.obSize > 0.0005 && r.obA > 0.001) || (r.ibSize > 0.0005 && r.ibA > 0.001)) ? 1.f : 0.f;
    for (auto &x : v) if (!std::isfinite(x)) x = 0;
    f.ok = true;
    return f;
}

// text: the preset file's start (may be truncated mid-line; the partial last line is harmless).
inline PresetFeatures parsePresetFeatures(const std::string &text) {
    return featuresFromRaw(parsePresetRaw(text));
}

// Robust-normalised, weighted table: row i = features of preset i (N x kFeatureCount floats).
inline std::vector<float> normalizePresetFeatures(const std::vector<PresetFeatures> &all) {
    const size_t n = all.size(), d = kFeatureCount;
    std::vector<float> out(n * d, 0.f);
    const auto &w = presetFeatureWeights();
    std::vector<float> col;
    col.reserve(n);
    for (size_t k = 0; k < d; k++) {
        col.clear();
        for (const auto &f : all) if (f.ok) col.push_back(f.v[k]);
        if (col.empty()) continue;
        auto quant = [&](double q) {
            size_t i = (size_t)std::floor(q * (double)(col.size() - 1));
            std::nth_element(col.begin(), col.begin() + (long)i, col.end());
            return (double)col[i];
        };
        double median = quant(0.5), q1 = quant(0.25), q3 = quant(0.75);
        double scale = q3 - q1;
        if (scale < 1e-6) {
            double mad = 0;
            for (float x : col) mad += std::fabs(x - median);
            scale = mad / (double)col.size();
        }
        if (scale < 1e-6) scale = 1;
        double sw = std::sqrt((double)w[k]);
        for (size_t i = 0; i < n; i++) {
            if (!all[i].ok) continue;
            double z = (all[i].v[k] - median) / scale;
            z = std::max(-3.0, std::min(3.0, z));
            out[i * d + k] = (float)(z * sw);
        }
    }
    return out;
}

inline float featureDistance(const float *a, const float *b, size_t dims = kFeatureCount) {
    float s = 0;
    for (size_t k = 0; k < dims; k++) { float t = a[k] - b[k]; s += t * t; }
    return s;
}

} // namespace milk
