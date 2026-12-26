// Prepended to every approach's shader.metal. Read README.md for the contract.
#include <metal_stdlib>
using namespace metal;

// All floats, so the layout is the same in Swift. Sizes are device pixels.
struct U {
    float w, h, scale;          // target size in pixels, pixels per point
    float time, dt, frame;      // wall clock (s), step (s), frame number
    float t, dur, pos;          // playback position (s), length (s), t/dur
    float playing;              // 1 playing, 0 paused
    float mouseX, mouseY, hover;// pixels; hover eases 0..1
    float sinceSeek, seekFrom;  // seconds since the last seek (big if none), position 0..1 it came from
    float bpm, beat;            // tempo, continuous beat count (fract = phase, 4 beats a bar)
    float cols, fineCount, fineRate, segCount; // track columns, fine frames, fine frames per second, segments
    float bass, mid, high, onset, loud;        // now, 0..1
    float dark;                 // 1 dark background, 0 light
    float bgR, bgG, bgB, acR, acG, acB, hotR, hotG, hotB;  // linear theme colours
    float centroid, correlation;               // now: brightness 0..1, stereo correlation -1..1
    float p0, p1, p2, p3, p4, p5, p6, p7;      // the approach's own params, in approach.json order
};
inline float3 bgCol(constant U& u) { return float3(u.bgR, u.bgG, u.bgB); }
inline float3 accent(constant U& u) { return float3(u.acR, u.acG, u.acB); }
inline float3 hotCol(constant U& u) { return float3(u.hotR, u.hotG, u.hotB); }

constexpr sampler smp(filter::linear, address::clamp_to_edge);
constexpr sampler smpMip(filter::linear, mip_filter::linear, address::clamp_to_edge);
constexpr sampler smpWrap(filter::linear, address::repeat);

// Full-screen triangle for fragment passes. uv: 0,0 top left.
struct VOut { float4 position [[position]]; float2 uv; };
vertex VOut fullscreen(uint i [[vertex_id]]) {
    float2 p = float2((i << 1) & 2, i & 2);
    VOut o; o.position = float4(p * float2(2, -2) + float2(-1, 1), 0, 1); o.uv = p; return o;
}

// Track features, x = 0..1 over the whole track (rows of `track`, see README)
inline float4 trackRow(texture2d<float> track, float x, int row) {
    return track.sample(smp, float2(x, (float(row) + 0.5) / float(track.get_height())));
}
// Peak envelope over a pixel's footprint: x min, y max, z rms, both channels mixed
inline float3 envelopeAt(texture2d<float> track, float x, float px) {
    float lo = 0, hi = 0, r = 0;
    int W = int(track.get_width());
    int a = clamp(int(floor((x - px * 0.5) * W)), 0, W - 1), b = clamp(int(ceil((x + px * 0.5) * W)), a, min(a + 8, W - 1));
    for (int i = a; i <= b; ++i) {
        float4 l = track.read(uint2(i, 0)), q = track.read(uint2(i, 1));
        lo = min(lo, min(l.x, q.x)); hi = max(hi, max(l.y, q.y)); r = max(r, max(l.z, q.z));
    }
    return float3(lo, hi, r);
}

// Windows over the fine frames are written in 1/60 s. A long track has fewer frames a second (u.fineRate 30, 15...):
// fineStep is 1/60 s in frames, fineFrames n/60 s as a whole number of them, at least one. At 60 both change nothing.
inline float fineStep(constant U& u) { return u.fineRate / 60.0; }
inline int fineFrames(constant U& u, int n) { return max(1, int(round(float(n) * u.fineRate / 60.0))); }

inline uint hashu(uint x) { x ^= x >> 16; x *= 0x7FEB352Du; x ^= x >> 15; x *= 0x846CA68Bu; x ^= x >> 16; return x; }
inline float hash1(uint x) { return float(hashu(x) >> 8) * (1.0 / 16777216.0); }
inline float hash1(float2 p) { return hash1(hashu(as_type<uint>(p.x)) ^ as_type<uint>(p.y)); }
inline float2 hash2(uint x) { return float2(hash1(x), hash1(x ^ 0x9E3779B9u)); }
inline float3 hash3(uint x) { return float3(hash1(x), hash1(x ^ 0x9E3779B9u), hash1(x ^ 0x51633E2Du)); }
inline float noise(float2 p) {
    float2 i = floor(p), f = fract(p); f = f * f * (3 - 2 * f);
    return mix(mix(hash1(i), hash1(i + float2(1, 0)), f.x), mix(hash1(i + float2(0, 1)), hash1(i + float2(1, 1)), f.x), f.y);
}
inline float fbm(float2 p, int oct) { float a = 0.5, s = 0; for (int i = 0; i < oct; ++i) { s += a * noise(p); p = p * 2.03 + 17.1; a *= 0.5; } return s; }
inline float3 hsv(float h, float s, float v) { float3 k = abs(fract(h + float3(0, 2, 1) / 3.0) * 6 - 3) - 1; return v * mix(float3(1), saturate(k), s); }
inline float3 aces(float3 x) { return saturate((x * (2.51 * x + 0.03)) / (x * (2.43 * x + 0.59) + 0.14)); }
inline float3 blackbody(float t) { // t 0..1 = about 800..12000 K, linear
    return max(float3(0), float3(smoothstep(0.0, 0.35, t), smoothstep(0.1, 0.65, t) * 0.9, smoothstep(0.35, 1.0, t))) * (0.2 + 3 * t * t);
}
