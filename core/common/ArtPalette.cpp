#include "common/ArtPalette.h"
#include <algorithm>
#include <cmath>
#include <numbers>
JL_BEGIN
namespace palette {
namespace {

constexpr double kPi = std::numbers::pi;
constexpr int kMinSamples = 16;
constexpr int kHueBins = 24;
constexpr double kChromaticMinC = 0.04;
constexpr double kChromaticMinL = 0.15;
constexpr double kChromaticMaxL = 0.95;
constexpr double kNeutralMaxC = 0.015;
constexpr double kTextContrast = 7.0;
constexpr double kSecondaryContrast = 4.5;
constexpr double kTextStepL = 0.01;
constexpr int kTextMaxSteps = 30;
constexpr double kGamutEpsilon = 1e-6;
constexpr int kGamutSteps = 16;
constexpr double kWashFloorShare = 0.6;

double srgbToLinear(double c) {
    c = clamp01(c);
    return c <= 0.04045 ? c / 12.92 : std::pow((c + 0.055) / 1.055, 2.4);
}

double linearToSrgb(double c) {
    c = clamp01(c);
    return c <= 0.0031308 ? 12.92 * c : 1.055 * std::pow(c, 1.0 / 2.4) - 0.055;
}

struct Lab {
    double L = 0, a = 0, b = 0;
};

Lab linearToOKLab(double r, double g, double b) {
    const double l = 0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b;
    const double m = 0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b;
    const double s = 0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b;
    const double l_ = std::cbrt(l), m_ = std::cbrt(m), s_ = std::cbrt(s);
    return {0.2104542553 * l_ + 0.7936177850 * m_ - 0.0040720468 * s_,
            1.9779984951 * l_ - 2.4285922050 * m_ + 0.4505937099 * s_,
            0.0259040371 * l_ + 0.7827717662 * m_ - 0.8086757660 * s_};
}

void okLabToLinear(double L, double a, double b, double out[3]) {
    const double l_ = L + 0.3963377774 * a + 0.2158037573 * b;
    const double m_ = L - 0.1055613458 * a - 0.0638541728 * b;
    const double s_ = L - 0.0894841775 * a - 1.2914855480 * b;
    const double l = l_ * l_ * l_, m = m_ * m_ * m_, s = s_ * s_ * s_;
    out[0] = 4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s;
    out[1] = -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s;
    out[2] = -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s;
}

Lab rgbToOKLab(Rgba c) { return linearToOKLab(srgbToLinear(c.r), srgbToLinear(c.g), srgbToLinear(c.b)); }

double hueDegrees(double a, double b) {
    double h = std::atan2(b, a) * (180.0 / kPi);
    if (h < 0) h += 360.0;
    if (!(h < 360.0)) h = 0;  // -0 or rounding up to 360, and NaN
    return h;
}

bool inGamut(const double lin[3]) {
    for (int i = 0; i < 3; ++i) {
        if (!(lin[i] >= -kGamutEpsilon && lin[i] <= 1.0 + kGamutEpsilon)) return false;
    }
    return true;
}

// The analysis's view of one sample.
struct Sample {
    double L, a, b, C, h;
};

Sample sampleOf(Rgba c) {
    const Lab lab = rgbToOKLab(c);
    return {lab.L, lab.a, lab.b, std::hypot(lab.a, lab.b), hueDegrees(lab.a, lab.b)};
}

// The lowest and highest relative luminance among colours.
struct LumaRange {
    double minY = 1, maxY = 0;
    void add(Rgba c) {
        const double y = luminance(c);
        minY = std::min(minY, y);
        maxY = std::max(maxY, y);
    }
};

// Every colour that can sit behind hero text (the contrast rule in the header
// comment), as the luminance range it spans.
LumaRange heroBackgrounds(const Scheme& s, bool light) {
    const Rgba black{0, 0, 0};
    const double shadow = light ? kShadowAllowance : 0.0;
    LumaRange range;
    auto add = [&](Rgba c) {
        range.add(c);
        if (shadow > 0) range.add(over(black, shadow, c));
    };
    const double mixes[3] = {0.25, 0.5, 0.75};
    auto addOverBase = [&](Rgba c) {
        add(c);
        for (double t : mixes) add(over(c, t, s.base));
    };
    add(s.base);
    const double edges[2] = {s.bandLMin, s.bandLMax};
    for (double L : edges) {
        constexpr int kHues = 72;  // every 5 degrees
        Rgba atCap[kHues];
        for (int i = 0; i < kHues; ++i) atCap[i] = fromOKLCh(L, s.bandChromaMax, 5.0 * i);
        addOverBase(fromOKLCh(L, 0, 0));
        for (int i = 0; i < kHues; ++i) {
            addOverBase(atCap[i]);
            // Opposite hues: t and 1 - t are both in mixes, so half the circle covers both orders
            if (i < kHues / 2) {
                for (double t : mixes) add(over(atCap[i], t, atCap[i + kHues / 2]));
            }
        }
    }
    return range;
}

// The lowest contrast a colour of luminance y has against the range: exact
// when y lies outside it, 1 (fails) when inside.
double worstContrast(double y, const LumaRange& range) {
    if (y >= range.maxY) return (y + 0.05) / (range.maxY + 0.05);
    if (y <= range.minY) return (range.minY + 0.05) / (y + 0.05);
    return 1.0;
}

// The text colour at L, C, h, moved away from the band (direction +1 is up)
// until it reaches the target against the range, at most kTextMaxSteps steps.
Rgba textColour(double L, double C, double h, double direction, double target, const LumaRange& range) {
    Rgba c = fromOKLCh(L, C, h);
    for (int step = 1; step <= kTextMaxSteps && worstContrast(luminance(c), range) < target; ++step) {
        c = fromOKLCh(L + direction * kTextStepL * step, C, h);
    }
    return c;
}

Scheme makeScheme(const SchemeSpec& spec, double hue, double chroma, bool neutral) {
    Scheme s;
    s.base = fromOKLCh(spec.baseL, std::min(spec.baseK * chroma, spec.baseCap), hue);
    s.bandLMin = spec.light ? spec.bandFarL : spec.baseL;
    s.bandLMax = spec.light ? spec.baseL : spec.bandFarL;
    s.bandChromaMax = spec.bandChromaMax;

    const LumaRange behind = heroBackgrounds(s, spec.light);
    const double away = spec.light ? -1.0 : 1.0;
    s.text = textColour(spec.textL, std::min(spec.textK * chroma, spec.textCap), hue, away, kTextContrast, behind);
    s.secondaryText = textColour(spec.secondaryL, std::min(spec.secondaryK * chroma, spec.secondaryCap), hue, away,
                                 kSecondaryContrast, behind);

    s.wash = fromOKLCh(spec.washL, std::min(kWashChromaBoost * chroma, spec.washCap), hue);
    int percent = spec.washAlphaCapPercent;
    while (percent > 0 && !washReadable(s.wash, percent / 100.0, spec.light)) --percent;
    s.washTopAlpha = percent / 100.0;
    if (neutral) s.washTopAlpha *= 0.5;
    s.washFloorAlpha = kWashFloorShare * s.washTopAlpha;
    return s;
}

Palette paletteFromSamples(const std::vector<Sample>& samples) {
    Palette p;
    p.dominant = Rgba{0.5, 0.5, 0.5};
    const std::size_t kept = samples.size();
    double hue = 0, chroma = 0;
    bool neutral = true;

    if (kept >= static_cast<std::size_t>(kMinSamples)) {
        p.valid = true;
        double w[kHueBins] = {}, wL[kHueBins] = {}, wa[kHueBins] = {}, wb[kHueBins] = {};
        std::size_t chromatic = 0;
        for (const Sample& s : samples) {
            if (s.C < kChromaticMinC || s.L < kChromaticMinL || s.L > kChromaticMaxL) continue;
            const double weight = s.C * (1.0 - 0.6 * std::fabs(s.L - 0.62));
            const int bin = std::min(kHueBins - 1, std::max(0, static_cast<int>(s.h / 15.0)));
            w[bin] += weight;
            wL[bin] += weight * s.L;
            wa[bin] += weight * s.a;
            wb[bin] += weight * s.b;
            ++chromatic;
        }
        p.vivid = chromatic * 10 >= kept;

        if (p.vivid) {
            int winner = 0;
            double best = -1;
            for (int i = 0; i < kHueBins; ++i) {
                const double smooth =
                    0.5 * w[(i + kHueBins - 1) % kHueBins] + w[i] + 0.5 * w[(i + 1) % kHueBins];
                if (smooth > best) {
                    best = smooth;
                    winner = i;
                }
            }
            double sw = 0, sL = 0, sa = 0, sb = 0;
            for (int d = -1; d <= 1; ++d) {
                const int i = (winner + d + kHueBins) % kHueBins;
                sw += w[i];
                sL += wL[i];
                sa += wa[i];
                sb += wb[i];
            }
            // sw > 0: every chromatic sample weighs more than 0 and the winner's window holds one
            const double a = sa / sw, b = sb / sw;
            p.dominant = fromOKLCh(sL / sw, std::hypot(a, b), hueDegrees(a, b));
            toOKLCh(p.dominant, nullptr, &chroma, &hue);
            neutral = false;
        } else {
            double sL = 0, sa = 0, sb = 0;
            for (const Sample& s : samples) {
                sL += s.L;
                sa += s.a;
                sb += s.b;
            }
            const double n = static_cast<double>(kept);
            const double a = sa / n, b = sb / n;
            p.dominant = fromOKLCh(sL / n, std::min(std::hypot(a, b), kNeutralMaxC), hueDegrees(a, b));
        }
    }

    p.dark = makeScheme(kDarkSpec, hue, neutral ? 0.0 : chroma, neutral);
    p.light = makeScheme(kLightSpec, hue, neutral ? 0.0 : chroma, neutral);
    return p;
}

}

double clamp01(double x) {
    if (!(x > 0)) return 0;  // also NaN
    if (x > 1) return 1;
    return x;
}

bool washReadable(Rgba wash, double alpha, bool light) {
    const Rgba white{1, 1, 1}, black{0, 0, 0};
    const Rgba refs[2] = {light ? white : Rgba{30 / 255.0, 30 / 255.0, 30 / 255.0},
                         light ? Rgba{240 / 255.0, 240 / 255.0, 240 / 255.0} : Rgba{42 / 255.0, 42 / 255.0, 42 / 255.0}};
    const Rgba ink = light ? black : white;
    const double labelAlpha = 0.85;
    const double secondaryAlpha = light ? 0.50 : 0.55;
    for (const Rgba& ref : refs) {
        const Rgba bg = over(wash, alpha, ref);
        if (contrast(over(ink, labelAlpha, bg), bg) < 7.0) return false;
        const double plain = contrast(over(ink, secondaryAlpha, ref), ref);
        if (contrast(over(ink, secondaryAlpha, bg), bg) < 0.85 * plain) return false;
    }
    return true;
}

void toOKLCh(Rgba c, double* L, double* C, double* hDegrees) {
    const Lab lab = rgbToOKLab(c);
    if (L) *L = lab.L;
    if (C) *C = std::hypot(lab.a, lab.b);
    if (hDegrees) *hDegrees = hueDegrees(lab.a, lab.b);
}

Rgba fromOKLCh(double L, double C, double hDegrees) {
    L = clamp01(L);
    if (!(C > 0)) C = 0;
    if (!std::isfinite(hDegrees)) hDegrees = 0;
    const double rad = hDegrees * (kPi / 180.0);
    const double ca = std::cos(rad), sa = std::sin(rad);
    double lin[3];
    okLabToLinear(L, C * ca, C * sa, lin);
    if (!inGamut(lin)) {
        double lo = 0, hi = C;
        for (int i = 0; i < kGamutSteps; ++i) {
            const double mid = 0.5 * (lo + hi);
            okLabToLinear(L, mid * ca, mid * sa, lin);
            if (inGamut(lin)) {
                lo = mid;
            } else {
                hi = mid;
            }
        }
        okLabToLinear(L, lo * ca, lo * sa, lin);
    }
    return {linearToSrgb(lin[0]), linearToSrgb(lin[1]), linearToSrgb(lin[2])};
}

Rgba over(Rgba top, double alpha, Rgba under) {
    const double t = clamp01(alpha);
    return {t * top.r + (1 - t) * under.r, t * top.g + (1 - t) * under.g, t * top.b + (1 - t) * under.b};
}

Palette paletteFromPixels(const std::uint8_t* rgba, int width, int height, std::size_t bytesPerRow,
                                 bool premultiplied) {
    std::vector<Sample> samples;
    if (rgba && width > 0 && height > 0 && bytesPerRow >= static_cast<std::size_t>(width) * 4) {
        const std::int64_t w = width, h = height, side = kSampleSide;
        const std::int64_t blockX = (w + side - 1) / side, blockY = (h + side - 1) / side;
        const std::int64_t cellsX = (w + blockX - 1) / blockX, cellsY = (h + blockY - 1) / blockY;
        samples.reserve(static_cast<std::size_t>(cellsX * cellsY));
        for (std::int64_t cy = 0; cy < cellsY; ++cy) {
            const std::int64_t y0 = cy * blockY, y1 = std::min(h, y0 + blockY);
            for (std::int64_t cx = 0; cx < cellsX; ++cx) {
                const std::int64_t x0 = cx * blockX, x1 = std::min(w, x0 + blockX);
                // Colour sums are premultiplied and scaled by 255 x 255, so straight
                // and premultiplied input meet in one scale.
                std::uint64_t sr = 0, sg = 0, sb = 0, sa = 0, n = 0;
                for (std::int64_t y = y0; y < y1; ++y) {
                    const std::uint8_t* p = rgba + static_cast<std::size_t>(y) * bytesPerRow + static_cast<std::size_t>(x0) * 4;
                    for (std::int64_t x = x0; x < x1; ++x, p += 4) {
                        const std::uint64_t a = p[3];
                        const std::uint64_t scale = premultiplied ? 255 : a;
                        sr += p[0] * scale;
                        sg += p[1] * scale;
                        sb += p[2] * scale;
                        sa += a;
                        ++n;
                    }
                }
                if (sa < 128 * n) continue;  // mean alpha under 128
                const double d = 255.0 * static_cast<double>(sa);
                samples.push_back(sampleOf(
                    Rgba{std::min(1.0, sr / d), std::min(1.0, sg / d), std::min(1.0, sb / d)}));
            }
        }
    }
    return paletteFromSamples(samples);
}

Palette paletteOf(const Image& image) {
    const std::size_t row = image.width > 0 ? static_cast<std::size_t>(image.width) * 4 : 0;
    const std::size_t rows = image.height > 0 ? static_cast<std::size_t>(image.height) : 0;
    const bool whole = image.rgba && image.rgba->size() >= row * rows;
    return paletteFromPixels(whole ? image.rgba->data() : nullptr, image.width, image.height, row, image.premultiplied);
}
}
JL_END
