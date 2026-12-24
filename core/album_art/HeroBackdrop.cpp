#include "album_art/HeroBackdrop.h"

#include <algorithm>
#include <cmath>

JL_COMPONENT_BEGIN(album_art)

namespace {

// One box-blur pass along rows (horizontal) or columns, edges clamped.
void boxBlurPass(std::vector<float>& rgb, std::vector<float>& scratch, bool horizontal) {
    const int n = kBackdropSide, radius = kBackdropBlurRadius;
    const float scale = 1.0f / float(2 * radius + 1);
    for (int line = 0; line < n; ++line) {
        for (int i = 0; i < n; ++i) {
            float sum[3] = {0, 0, 0};
            for (int k = -radius; k <= radius; ++k) {
                const int j = std::min(n - 1, std::max(0, i + k));
                const int x = horizontal ? j : line, y = horizontal ? line : j;
                const float* p = &rgb[std::size_t(y * n + x) * 3];
                sum[0] += p[0];
                sum[1] += p[1];
                sum[2] += p[2];
            }
            const int x = horizontal ? i : line, y = horizontal ? line : i;
            float* q = &scratch[std::size_t(y * n + x) * 3];
            q[0] = sum[0] * scale;
            q[1] = sum[1] * scale;
            q[2] = sum[2] * scale;
        }
    }
    rgb.swap(scratch);
}

std::uint8_t toByte(double v) {
    return static_cast<std::uint8_t>(std::lround(std::min(255.0, std::max(0.0, v))));
}

}  // namespace

double backdropFadeAlpha(double r) {
    if (!(r > kBackdropFullAlphaRadius)) return 1.0;
    if (r >= 1.0) return 0.0;
    const double t = (r - kBackdropFullAlphaRadius) / (1.0 - kBackdropFullAlphaRadius);
    return 1.0 - t * t * (3.0 - 2.0 * t);
}

Rect backdropImageRect(double imageWidth, double imageHeight) {
    const double n = kBackdropSide;
    if (!(imageWidth > 0 && imageHeight > 0)) return {};
    const double scale = std::max(n / imageWidth, n / imageHeight);
    const double w = imageWidth * scale, h = imageHeight * scale;
    return {(n - w) / 2.0, (n - h) / 2.0, w, h};
}

void makeBackdrop(std::span<std::uint8_t> rgba, const palette::Scheme& scheme) {
    if (rgba.size() < kBackdropBytes) return;
    const int n = kBackdropSide;

    std::vector<float> rgb(std::size_t(n) * n * 3), scratch(std::size_t(n) * n * 3);
    for (int y = 0; y < n; ++y) {
        for (int x = 0; x < n; ++x) {
            const std::uint8_t* p = &rgba[std::size_t(y * n + x) * 4];
            const float a = p[3] > 0 ? float(p[3]) : 1.0f;  // opaque after the base fill; guarded anyway
            float* q = &rgb[std::size_t(y * n + x) * 3];
            q[0] = std::min(1.0f, float(p[0]) / a);
            q[1] = std::min(1.0f, float(p[1]) / a);
            q[2] = std::min(1.0f, float(p[2]) / a);
        }
    }

    for (int pass = 0; pass < kBackdropBlurPasses; ++pass) {
        boxBlurPass(rgb, scratch, true);
        boxBlurPass(rgb, scratch, false);
    }

    // Tone-map into the band, fade, premultiply.
    const double half = n / 2.0;
    const double span = scheme.bandLMax - scheme.bandLMin;
    for (int y = 0; y < n; ++y) {
        for (int x = 0; x < n; ++x) {
            const float* q = &rgb[std::size_t(y * n + x) * 3];
            double L = 0, C = 0, h = 0;
            palette::toOKLCh(Rgba{q[0], q[1], q[2]}, &L, &C, &h);
            L = std::min(1.0, std::max(0.0, L));
            const Rgba mapped = palette::fromOKLCh(scheme.bandLMin + span * L,
                                                   std::min(kBackdropChromaGain * C, scheme.bandChromaMax), h);
            const double r = std::hypot(x + 0.5 - half, y + 0.5 - half) / half;
            const std::uint8_t a8 = toByte(backdropFadeAlpha(r) * 255.0);
            std::uint8_t* p = &rgba[std::size_t(y * n + x) * 4];
            p[0] = toByte(mapped.r * a8);
            p[1] = toByte(mapped.g * a8);
            p[2] = toByte(mapped.b * a8);
            p[3] = a8;
        }
    }
}

JL_COMPONENT_END
