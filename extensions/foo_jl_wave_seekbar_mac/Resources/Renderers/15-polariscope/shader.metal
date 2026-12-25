// Polariscope: exact plane-elasticity stress of a finite bar under edge loads taken from the track,
// shown as photoelastic interference colours. Lengths are in units of the bar height H.
#define NC 2048
#define NR 128
#define BAKE 128
#define REACH 1.5
#define WAVE 7.0        // speed of the stress waves, bar heights a second
#define THROUGH 1.7

// st[0]: bake key, bake cursor (chunk), typical loudness, peak
// st[1]: loudest 4 s, stylus force, play ease, torsion
// st[2]: spare, light front (x 0..1), lifted force, strike ring
kernel void stepState(constant U& u [[buffer(0)]], device float4* st [[buffer(8)]], texture2d<float> track [[texture(0)]]) {
    float key = 1 + u.p0 * 3.1 + u.p4 * 17.3 + u.p5 * 71.9 + u.p7 * 131.7 + u.w * 0.37 + u.h * 0.011;
    if (st[0].x != key) {
        float a = 0, b = 1e-5, pk = 1e-4, l4 = 0.02;
        for (uint i = 0; i < track.get_width(); ++i) {
            float l = track.read(uint2(i, 2)).w; a += l * l; b += l; l4 = max(l4, track.read(uint2(i, 5)).y);
            float4 L = track.read(uint2(i, 0)), R = track.read(uint2(i, 1)); float p = max(max(-L.x, L.y), max(-R.x, R.y));
            pk += pow(p, 6.0);
        }
        st[0] = float4(key, 0, max(a / b, 0.02), pow(pk / track.get_width(), 1 / 6.0)); st[1].x = l4;
    } else st[0].y = min(st[0].y + 1, 1e6);
    float dt = min(u.dt, 0.05);
    float4 s = st[1];
    s.z += (u.playing - s.z) * (1 - exp(-dt * 7));
    float ring = u.sinceSeek < 1.5 ? 1.9 * cos(u.sinceSeek * 56.5) * exp(-u.sinceSeek * 7.5) : 0;
    float f = 0.5 + 0.75 * u.loud * s.z;
    s.y += (f - s.y) * (1 - exp(-dt * (f > s.y ? 14.0 : 3.5)));
    s.w += (u.correlation * s.z - s.w) * (1 - exp(-dt * 1.2));
    st[1] = s;
    float k = u.sinceSeek < 0.45 ? smoothstep(0.0, 1.0, u.sinceSeek / 0.42) : 1;
    st[2] = float4(0, mix(u.seekFrom, u.pos, k), u.sinceSeek < 0.8 ? 1.2 * exp(-u.sinceSeek * 9) : 0, ring);
    if (u.sinceSeek > 5) st[2].y = u.pos;
}

// Stress in a strip (height 1, centre 0) from a unit normal line load on its upper edge, minus the
// half-plane (Flamant) solution: a smooth remainder, integrated over wavenumber.
kernel void buildKernel(device float4* st [[buffer(8)]], texture2d<float, access::write> o [[texture(8)]], uint2 g [[thread_position_in_grid]]) {
    if (st[0].y > 0.5) return;
    float x = (float(g.x)) / 127 * REACH, z = float(g.y) / 63, Y = 0.5 - z;
    float3 s = 0; const float dk = 0.08;
    for (int i = 0; i < 250; ++i) {
        float k = (float(i) + 0.5) * dk, q = k * 0.5, S = sinh(q), C = cosh(q), a = k * Y, sh = sinh(a), ch = cosh(a);
        float D = 2 * S * C + 2 * q, D2 = 2 * S * C - 2 * q, w = q * q * q * q; w = w / (w + 1.2);
        float3 sy = -float3((S - q * C) * ch + a * sh * S, (S + q * C) * ch - a * sh * S, S * a * ch - q * C * sh) / D;
        float3 an = -float3((C - q * S) * sh + a * ch * C, (C + q * S) * sh - a * ch * C, C * a * sh - q * S * ch) / D2;
        float e = exp(-k * z);
        float3 half_ = float3(-(1 - k * z) * e, -(1 + k * z) * e, -k * z * e);
        s += (sy + an * w - half_) * float3(cos(k * x), cos(k * x), sin(k * x));
    }
    o.write(float4(s * dk / M_PI_F, 0), g);
}

// Flamant field of an inclined line force (T along x, F into the bar) at offset (x, depth z)
inline float3 flam(float x, float z, float T, float F, float eps) {
    float r2 = x * x + z * z + eps;
    return -(2 / M_PI_F) * (T * x + F * z) / (r2 * r2) * float3(x * x, z * z, -x * z);
}
inline int mirror(int j) { return clamp(j < 0 ? -1 - j : j >= NC ? 2 * NC - 1 - j : j, 0, NC - 1); }   // the bar goes on past its ends
// A length in bar heights as whole columns: at least one, and never past the bar's other end (a tall panel's bar is short)
inline int spanOf(float len, float dx) { return clamp(int(len / dx), 1, NC - 1); }
inline float reach(float x) { return smoothstep(REACH, REACH * 0.55, abs(x)); }
inline float3 rem(texture2d<float> krem, float x, float z) {
    float3 k = krem.sample(smp, float2((abs(x) / REACH * 127 + 0.5) / 128, (z * 63 + 0.5) / 64)).rgb;
    return float3(k.xy, x < 0 ? -k.z : k.z);
}

inline float gauss2(float x, float m, float a, float b) { float t = (x - m) / (x < m ? a : b); return exp(-0.5 * t * t); }
// Transmitted light between crossed (row 0) or parallel (row 1) polarisers, order N = 0..12 at 550 nm
kernel void buildLut(device float4* st [[buffer(8)]], texture2d<float, access::write> o [[texture(8)]], uint2 g [[thread_position_in_grid]]) {
    if (st[0].y > 0.5) return;
    float N = float(g.x) / 1023 * 12; float3 X = 0, W = 0;
    for (int i = 0; i < 40; ++i) {
        float l = 400 + 7.5 * i, s = sin(M_PI_F * N * 550 / l); s *= s; if (g.y == 1) s = 1 - s;
        float3 c = float3(1.056 * gauss2(l, 599.8, 37.9, 31) + 0.362 * gauss2(l, 442, 16, 26.7) - 0.065 * gauss2(l, 501.1, 20.4, 26.2),
                          0.821 * gauss2(l, 568.8, 46.9, 40.5) + 0.286 * gauss2(l, 530.9, 16.3, 31.1),
                          1.217 * gauss2(l, 437, 11.8, 36) + 0.681 * gauss2(l, 459, 26, 13.8));
        X += c * s; W += c;
    }
    const float3x3 M = float3x3(float3(3.2406, -0.9689, 0.0557), float3(-1.5372, 1.8758, -0.2040), float3(-0.4986, 0.0415, 1.0570));
    float3 rgb = (M * X) / (M * W);
    // A triphosphor lamp (three narrow bands) keeps the high orders dark-fringed where a halogen lamp washes out
    float3 tri = sin(M_PI_F * N * 550 / float3(611, 545, 452)); tri *= tri; tri *= 0.94; if (g.y == 1) tri = 1 - tri;
    rgb = mix(rgb, tri, 0.6);
    float lum = dot(rgb, float3(0.2126, 0.7152, 0.0722)), mn = min(rgb.r, min(rgb.g, rgb.b));
    if (mn < 0) rgb = lum + (rgb - lum) * (lum / (lum - mn));
    o.write(float4(max(rgb, 0), 1), g);
}

// raw: pin height 0..1, level, hit strength, stereo tilt
kernel void buildRaw(constant U& u [[buffer(0)]], device float4* st [[buffer(8)]], device float4* raw [[buffer(9)]],
                     texture2d<float> track [[texture(0)]], uint i [[thread_position_in_grid]]) {
    if (st[0].y > 0.5) return;
    float pk = 0, lv = 0, on = 0, l = 0, r = 0, rm = 0;
    for (uint c = 2 * i; c < 2 * i + 2; ++c) {
        float4 L = track.read(uint2(c, 0)), R = track.read(uint2(c, 1)), B = track.read(uint2(c, 2));
        pk = max(pk, max(max(-L.x, L.y), max(-R.x, R.y))); lv = max(lv, 0.75 * B.w + 0.25 * B.x * B.w); on = max(on, track.read(uint2(c, 3)).x);
        l += L.z; r += R.z; for (int k = -2; k <= 2; ++k) rm += track.read(uint2(clamp(int(c) + 2 * k, 0, 4095), 2)).w * 0.1;
    }
    raw[i] = float4(tanh(0.95 * pk / st[0].w * (0.3 + 0.7 * rm / st[1].x)) * 1.12, lv / st[0].z, on * min(1.5, lv / st[0].z), clamp(3 * (l - r) / (l + r + 1e-4), -1.0, 1.0));
}

// loads: bottom F, bottom T, top F, top T (line forces per column); edge: pin height, bar's lower edge, notch depth, polariser angle
kernel void buildLoads(constant U& u [[buffer(0)]], constant float4* segs [[buffer(5)]], device float4* st [[buffer(8)]],
                       device float4* raw [[buffer(9)]], device float4* load0 [[buffer(10)]],
                       texture2d<float> track [[texture(0)]], texture2d<float, access::write> edge [[texture(8)]], uint i [[thread_position_in_grid]]) {
    if (st[0].y > 0.5) return;
    float dx = u.w / u.h / NC; int n = int(i);
    int Rb = spanOf(0.13, dx), Rt = spanOf(0.24, dx);
    float l4 = trackRow(track, (i + 0.5) / NC, 5).y / st[1].x, gate = l4 * l4;   // 4 s loudness squared rules every load
    float4 me = raw[i]; float mb = me.x + 1e-5 * hash1(i), mt = me.z + 1e-5 * hash1(i + 9999u);
    bool pb = me.x > 0.004, pt = me.z > 0.03;
    float sum = 0, wsum = 0, hull = 0;
    for (int d = -Rt; d <= Rt; ++d) {
        uint j = uint(clamp(n + d, 0, NC - 1)); float4 q = raw[j];
        if (d != 0 && abs(d) <= Rb && q.x + 1e-5 * hash1(j) > mb) pb = false;
        if (d != 0 && q.z + 1e-5 * hash1(j + 9999u) > mt) pt = false;
        float w = exp(-3.0 * d * d / float(Rb * Rb)); sum += q.y * w; wsum += w;
        hull = max(hull, q.x - 2.2 * d * d / float(Rb * Rb));
    }
    float lvl = sum / wsum, C = u.p0 * 0.4;
    float smoothP = lvl * lvl;
    float Fb = 1.3 * smoothP * dx + (pb ? 0.62 * pow(max(lvl * 0.6 + me.y * 0.4, 0.0), 1.35) * (0.25 + 1.0 * gate) : 0);
    float Ft = 0.5 * smoothP * dx + (pt ? 2.6 * u.p4 * pow(me.z, 1.5) * gate : 0);
    // Sections: a notch in the upper edge, a stress raiser, and the angle of the polariser
    float notch = 0, ang = 0, x = (i + 0.5) / NC;
    for (int s = 0; s < int(u.segCount); ++s) {
        float4 g = segs[s];
        if (s > 0) {
            float d = abs(x - g.x) * u.w / u.h; notch = max(notch, saturate(1 - d / 0.018));
            if (d < dx * 0.5) Ft += (0.3 + 1.0 * abs(g.w - segs[s - 1].w)) * gate;
        }
        if (x >= g.x && x < g.y) {
            float2 k = 0; for (int q = 0; q < 24; ++q) { float4 h = trackRow(track, mix(g.x, g.y, (q + 0.5) / 24), 4); k += h.xy * h.z; }
            ang = atan2(k.y, k.x) * 0.25;
        }
    }
    load0[i] = float4(Fb, me.w * u.p7, Ft, lvl) * C;
    edge.write(float4(me.x, hull, notch, ang), uint2(i, 0));
}

// Local balance: most of the mean pressure is carried by the bed, so a load's rings die out into dark
// glass (Saint-Venant) and only a share of the level squeezes the bar right through.
kernel void balance(constant U& u [[buffer(0)]], device float4* st [[buffer(8)]], device float4* a [[buffer(9)]], device float4* loads [[buffer(10)]],
                    texture2d<float> track [[texture(0)]], texture2d<float> edge [[texture(8)]], texture2d<float, access::write> soft [[texture(9)]], uint i [[thread_position_in_grid]]) {
    if (st[0].y > 0.5) return;
    float dx = u.w / u.h / NC; int R = spanOf(0.8, dx); float2 m = 0; float ws = 0, l = 0;
    for (int d = -R; d <= R; ++d) { float w = 1 + cos(M_PI_F * d / float(R + 1)); float4 q = a[mirror(int(i) + d)]; m += q.xz * w; l += q.w * w; ws += w; }
    m /= ws; l /= ws;
    float l4 = trackRow(track, (i + 0.5) / NC, 5).y / st[1].x, l1 = 0;
    float through = THROUGH * l4 * l4 * dx * u.p0;
    float4 q = a[i]; float2 F = q.xz - m + through, T = q.xz * q.y / max(u.p0 * 0.4, 0.01);
    loads[i] = float4(F.x, T.x, F.y, T.y);
    float h = 0, hw = 0; float2 an = 0; int Q = spanOf(0.2, dx);
    for (int d = -Q; d <= Q; ++d) { float w = 1 + cos(M_PI_F * d / float(Q + 1)); float4 e = edge.read(uint2(clamp(int(i) + d, 0, NC - 1), 0)); h += e.y * w; hw += w; l1 += trackRow(track, (i + d + 0.5) / NC, 5).y / st[1].x * w; an += float2(cos(e.w), sin(e.w)) * w; }
    soft.write(float4(h / hw, atan2(an.y, an.x), pow(l1 / hw, 2.0), smoothstep(0.01, 0.16, l1 / hw)), uint2(i, 0));
}

// Superposes the field of every load within reach, BAKE columns a frame
kernel void flamant(constant U& u [[buffer(0)]], device float4* st [[buffer(8)]], device float4* loads [[buffer(9)]],
                    texture2d<float> krem [[texture(8)]], texture2d<float, access::write> stress [[texture(9)]], uint2 g [[thread_position_in_grid]]) {
    int chunk = int(st[0].y) - 1; if (chunk < 0 || chunk >= NC / BAKE) return;
    int col = chunk * BAKE + int(g.x); float dx = u.w / u.h / NC, z = (g.y + 0.5) / NR;
    int R = min(spanOf(REACH, dx), 300); float3 s = 0;
    for (int d = -R; d <= R; ++d) {
        int j = col + d; float4 q = loads[mirror(j)]; if (j < 0 || j >= NC) q.yw = -q.yw;
        float x = -d * dx, w = reach(x), eps = 0.00006;
        float3 b = flam(x, 1 - z, q.y, q.x, eps) + rem(krem, x, 1 - z) * q.x; b.z = -b.z;
        float3 t = flam(x, z, q.w, q.z, eps) + rem(krem, x, z) * q.z;
        s += (b + t) * w;
    }
    stress.write(float4((s.x - s.y) * 0.5, s.z, (s.x + s.y) * 0.5, 1), uint2(col, g.y));
}

inline float4 bicubic(texture2d<float> t, float2 uv) {
    float2 sz = float2(t.get_width(), t.get_height()), p = uv * sz - 0.5, f = fract(p); p -= f;
    float2 w0 = (1 - f) * (1 - f) * (1 - f) / 6, w1 = (4 - 6 * f * f + 3 * f * f * f) / 6, w3 = f * f * f / 6, w2 = 1 - w0 - w1 - w3;
    float2 a = w0 + w1, b = w2 + w3, pa = (p + w1 / a - 0.5) / sz, pb = (p + w3 / b + 1.5) / sz;
    return (t.sample(smp, float2(pa.x, pa.y)) * a.x + t.sample(smp, float2(pb.x, pa.y)) * b.x) * a.y
         + (t.sample(smp, float2(pa.x, pb.y)) * a.x + t.sample(smp, float2(pb.x, pb.y)) * b.x) * b.y;
}

// One live point load at x0, its tip at a depth: (d, sxy, mean)
inline float3 press(texture2d<float> krem, float2 P, float x0, float F, float depth) {
    float dx = P.x - x0; if (abs(dx) > REACH || F < 0.002) return float3(0);
    float z = (P.y - depth) / (1 - depth), za = abs(z);
    float3 s = (flam(dx, za, 0, F, 0.00002) + rem(krem, dx, min(za, 1.0)) * F * smoothstep(-0.1, 0.1, z)) * reach(dx);
    if (z < 0) s.z = -s.z;
    return float3((s.x - s.y) * 0.5, s.z, (s.x + s.y) * 0.5);
}

// Bass `lag` seconds before now, over a 0.1 s bell
inline float bassAgo(constant float4* fine, constant U& u, float lag) {
    float f = (u.t - lag) * u.fineRate, s = 0, w = 0, wide = max(3.0 * fineStep(u), 1.25); int b = int(floor(f));
    for (int i = -2; i <= 3; ++i) { float d = (float(b + i) - f) / wide, k = max(0.0, 1 - d * d); w += k; int j = b + i; if (j >= 0 && j < int(u.fineCount)) s += k * fine[j].x; }
    return s / w;
}

fragment float4 image(VOut in [[stage_in]], constant U& u [[buffer(0)]], texture2d<float> track [[texture(0)]], constant float4* fine [[buffer(4)]], constant float4* st [[buffer(8)]],
                      texture2d<float> krem [[texture(8)]], texture2d<float> lut [[texture(9)]], texture2d<float> edge [[texture(10)]], texture2d<float> stress [[texture(11)]], texture2d<float> soft [[texture(12)]]) {
    float2 px = in.position.xy; float H = u.h, asp = u.w / u.h, one = 1 / H;
    float2 P = float2(px.x / H, px.y / H);            // position in bar heights
    float4 e = edge.sample(smp, float2(in.uv.x, 0.5));
    float top = 0.045 * e.z, bot = 1 - u.p5 * e.y - 0.012;
    float4 sf = soft.sample(smp, float2(in.uv.x, 0.5));
    // The field follows the edges near them and a calmer outline further in
    float botS = 1 - u.p5 * sf.x - 0.012, near = saturate((bot - P.y) / 0.16), nt = saturate((P.y - top) / 0.14);
    float bE = mix(bot, botS, near * near * (3 - 2 * near)), tE = top * (1 - nt * nt * (3 - 2 * nt));
    float yc = saturate((P.y - tE) / (bE - tE));
    float4 b = bicubic(stress, float2(in.uv.x, yc));
    float2 T = b.xy; float S = b.z;

    // Live loads: stylus, the place it left, the pointer
    float tip = 0.17, cx = u.pos * asp;
    float F = max(0.05, st[1].y * 1.0 + st[2].w) * u.p1 * u.p0;
    float3 c = press(krem, P, cx, F, tip) + press(krem, P, u.seekFrom * asp, st[2].z * u.p1, tip * exp(-u.sinceSeek * 8)) + press(krem, P, u.mouseX / H, 0.3 * u.hover, 0.0);
    T += c.xy; S += c.z;
    // Every kick leaves the stylus as a stress wave and runs down the bar in both directions: the bass of
    // `lag` seconds ago is what passes here now. It bends the bar and squeezes the loops it meets.
    float away = abs(P.x - cx), lag = away / WAVE;
    float bs = bassAgo(fine, u, lag);
    float B = 1.6 * bs * bs * st[1].z * smoothstep(0.0, 0.05, u.sinceSeek - lag) * (0.45 + 0.55 * exp(-away / 5));
    float strike = u.sinceSeek - lag; if (strike > 0 && strike < 1.2) B += 1.3 * sin(strike * 40) * exp(-strike * 6) * exp(-away / 6);
    B *= u.p2 * 2;
    // Far from the needle the wave may move a fringe by a quarter order at most, less with distance and on
    // quiet music; close by, and right after a strike, it swings freely.
    float N0 = 2 * length(T), pt = away * H / u.scale, l4 = trackRow(track, u.pos, 5).y / st[1].x;
    float2 T1 = T * max(0.0, 1 + 0.75 * B); T1.x += B * 1.2 * (yc - 0.5);
    float limit = mix(1.1, 0.22, smoothstep(30.0, 150.0, pt)) * exp(-max(pt - 150, 0.0) / 420) * l4 * u.p2 * 2;
    if (strike > 0) limit += 0.7 * exp(-strike * 5) * exp(-away / 6);
    limit = max(limit, 1e-3);
    float dN = limit * tanh(clamp((2 * length(T1) - N0) / limit, -6.0, 6.0)), N = N0 + dN, w = length(float2(dfdx(N), dfdy(N)));
    S *= 1 + 0.3 * dN;
    float phi = 0.5 * atan2(T.y, T.x);
    float played = saturate((st[2].y * u.w - px.x) + 0.5);
    float wash = smoothstep(0.3, 0.85, w);
    float3 white = 0, whiteMean = u.dark > 0.5 ? float3(0.34, 0.37, 0.42) : float3(0.62, 0.58, 0.55);
    for (int i = -1; i <= 1; ++i) white += lut.sample(smp, float2((min(N + i * w * 0.33, 12.0) / 12 * 1023 + 0.5) / 1024, u.dark > 0.5 ? 0.25 : 0.75)).rgb / 3;
    white = mix(white, whiteMean, wash);
    float fr = 0.5 - 0.5 * cos(2 * M_PI_F * N) * (1 - wash) * exp(-w * w * 3);
    float3 amber = float3(1.0, 0.50, 0.045) * fr * u.p6;
    float cross_ = cos(2 * (phi - sf.y - 0.25 * st[1].w)); cross_ *= cross_;      // squared first: pow of a negative number is undefined
    float brush = 1 - u.p3 * cross_ * cross_ * cross_;
    float3 col = mix(amber, white, played) * brush;

    // Lit resin: a lamp behind the middle, the surface dimpled by the stress (z strain follows sxx + syy)
    float2 gr = clamp(float2(dfdx(S), dfdy(S)) * H, -40.0, 40.0);
    float off = (yc - 0.5) * 2.1, lamp = 0.42 + 0.58 * exp(-off * off);
    if (u.dark > 0.5) {
        // Quiet glass stays dark: the first-order grey is only let through as the stress builds
        col = pow(max(col, 0), 1.15) * lamp * (0.92 + 0.25 * max(dN, 0.0)) * (0.45 + 0.6 * sqrt(sf.z)) * sf.w * mix(mix(0.06, 0.12, played), mix(1.35, 1.12, played), smoothstep(mix(0.3, 0.12, played), 1.2, N)) * mix(float3(1), mix(float3(0.62, 0.92, 1.45), float3(1), smoothstep(0.3, 0.85, N)), played);
        // Steep stress near a contact focuses the lamp (the caustic of a loaded point): rings run from ember to white
        float dark = 0.5 + 0.5 * cos(2 * M_PI_F * N) * (1 - wash) * exp(-w * w * 3);
        col *= mix(1.0, 1 - 0.93 * dark * dark, played * 0.85 * smoothstep(1.3, 3.2, N));
        float heat = smoothstep(2.0, 9.0, N);
        col *= mix(float3(1), mix(float3(1.0, 0.62, 0.2), float3(1.75, 1.2, 0.72), played), heat);
        col += smoothstep(9.0, 26.0, N) * mix(float3(1.3, 0.75, 0.2) * u.p6, float3(1.5, 1.45, 1.35), played);
    } else {
        // Bright field: unloaded glass is white and stress takes light away; ahead of the stylus only thin sepia lines
        float line = pow(0.5 - 0.5 * cos(2 * M_PI_F * N), 2.5) * (1 - wash) * exp(-w * w * 3) + 0.3 * wash;
        float3 ahead = mix(float3(0.93, 0.90, 0.84), float3(0.30, 0.17, 0.05), line * (0.5 + 0.65 * u.p6) * smoothstep(0.1, 0.8, N) * sf.w);
        col = mix(ahead, pow(max(white, 0), 1.25) * float3(1.04, 1.03, 1.0), played) * mix(1.0, brush, 0.5) * (0.88 + 0.12 * lamp);
    }
    // The dimpled face catches a low light from the upper left, which gives the loops their relief
    float rel = dot(gr, float2(0.45, 0.9)) * 0.035; rel = rel / sqrt(1 + rel * rel);
    col *= 1 + 0.42 * rel;
    float rim = exp(-abs(bot - P.y) * H / (0.9 * u.scale)) + 0.8 * exp(-(P.y - top) * H / (0.8 * u.scale));
    float3 key = mix(float3(1, 0.55, 0.12) * 0.5 * u.p6, float3(0.8, 0.92, 1.1), played);
    if (u.dark > 0.5) col += (0.045 * max(rel, 0.0) * sf.w + rim * mix(0.12, mix(0.45, 0.9, played), sf.w)) * key; else col *= 1 - 0.6 * min(rim, 1.0);

    // pins
    float inside = saturate((bot - P.y) * H + 0.5) * saturate((P.y - top) * H + 0.5);
    float3 bed = u.dark > 0.5 ? float3(0) : bgCol(u);
    col = mix(bed, col, inside);
    float pitch = 2 * u.scale, id = floor(px.x / pitch), fx = fract(px.x / pitch) * 2 - 1;
    float ph = edge.sample(smp, float2((id + 0.5) * pitch / u.w, 0.5)).x * u.p5;
    float pin = saturate((ph - (1 - P.y)) * H + 0.5) * saturate((0.72 - abs(fx)) * pitch * 0.5 + 0.5);
    float under = (P.y - (1 - ph)) / max(u.p5, 0.01);
    float cap = exp(-max(under * u.p5 * H / u.scale - 0.5, 0.0) / 1.6);
    float3 steel = ((0.10 + 1.0 * pow(saturate(1 - abs(fx + 0.25)), 2.0)) * (0.20 + 0.55 * exp(-under * 3)) + cap * mix(0.5, 1.3, played)) * mix(float3(1.0, 0.55, 0.12) * 0.6 * u.p6, float3(0.86, 0.94, 1.05), played);
    if (u.dark < 0.5) steel = mix(float3(0.42, 0.36, 0.28), float3(0.05, 0.07, 0.10), played) * (0.75 + 0.7 * pow(saturate(1 - abs(fx + 0.25)), 2.0));
    col = mix(col, steel, pin * (1 - inside));

    // The light front that crosses the bar after a seek
    float run = abs(st[2].y - u.pos) * u.w; float fd = abs(px.x - st[2].y * u.w) / H;
    col += inside * saturate(run / 20) * (exp(-fd * 40) * 0.8 + exp(-fd * 7) * 0.25) * float3(1.0, 0.86, 0.6) * (u.dark > 0.5 ? 1.0 : 0.3);

    // Stylus: a steel needle, its contact point, a hairline on to the lower edge
    float sx = px.x - u.pos * u.w, d = abs(sx), hw = u.scale * mix(0.7, 1.7, saturate(1 - P.y / tip));
    float cd = length(float2(sx, px.y - tip * H)) / u.scale / clamp(H / (110 * u.scale), 0.5, 1.0);
    if (u.dark > 0.5) {
        float3 metal = float3(1.5, 1.5, 1.45) * (0.75 + 0.35 * clamp(-sx / hw, -1.0, 1.0));
        col *= 1 - 0.75 * saturate((2.5 * u.scale - d) / u.scale);
        col = mix(col, metal, (P.y < tip ? 1.0 : 0.0) * saturate(hw - d + 0.5));
        col = mix(col, metal, 0.85 * saturate(0.5 * u.scale - d + 0.5));
        col += float3(1.6, 1.35, 1.0) * (exp(-cd * cd * 0.12) * 1.5 + 0.35 * exp(-cd * 0.16) * (0.5 + 0.5 * u.loud * st[1].z));
    } else {
        // Light mode: a 2 pt black line between white hairlines, with a small bead where it touches
        col = mix(col, float3(1), 0.9 * saturate(2.25 * u.scale - d + 0.5));
        col = mix(col, float3(0.012), saturate(max(u.scale, P.y < tip ? hw : 0.0) - d + 0.5));
        col = mix(col, float3(0.012), saturate((3.0 - cd) * u.scale + 0.5));
    }
    return float4(u.dark > 0.5 ? aces(col * 0.9) * (1 + 0.6 * smoothstep(1.5, 4.0, col.g)) : saturate(col), 1);
}
