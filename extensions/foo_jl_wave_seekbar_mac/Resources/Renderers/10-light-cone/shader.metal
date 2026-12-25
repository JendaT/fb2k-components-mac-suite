// Light Cone: a scape plot (centre = x, length = height) of the track's harmony, lit as terrain,
// with the set of excerpts that contain "now" as a horn standing on the cursor.
constant int N = 4096;
constant float TAU = 6.2831853;

struct State {
    float sig, step, live, k;        // track signature, build step (see below), eased play state, coefficient 3..6
    float homeC, homeS, gain, mag;   // home phase, phase expansion, typical tonal magnitude
    float mean[8];                   // 0 loudness mean, 1.. bass mid high shares
    float look, from, reveal, spare; // settings signature, the build's centre (px), radius of finished terrain (px)
    float dev[32];                   // spread of the mean loudness at 32 lengths
};

// The build is spread over frames: sums in slices, their pyramid, two measuring steps, then the terrain in rings
// that open outward from the cursor. The relief ring trails the pigment ring, because it needs its neighbours.
constant int slices = 16, stPyr = slices, stTone = stPyr + 1, stDev = stTone + 1, stRing = stDev + 1, rings = 20, trail = 3, stDone = stRing + rings + trail;
inline bool inRing(constant U& u, const device State& s, float x, int k) {
    float r = u.w / rings, d = abs(x - s.from); return k >= 0 && k < rings && d >= k * r && d < (k + 1) * r;
}

// ---- geometry of the plane: height yn 0..1 <-> excerpt length L (fraction of the track)
inline float minLen(constant U& u) { return max(u.p6, 0.5) / float(N); }
constant float topLen = 0.72;
inline float baseY(constant U& u) { return u.p0 * u.h * 0.36; }                 // pixels above the floor where yn = 0
inline float lenAt(constant U& u, float yn) { float l0 = minLen(u); return l0 * pow(topLen / l0, yn); }
inline float lenSlope(constant U& u, float L) { return L * log(topLen / minLen(u)) / (u.h - baseY(u)); } // dL per pixel

// Running sums, as a pyramid: level k holds every 2^k-th sum, tent filtered, so that a wide soft edge needs few reads
constant int levels = 8, rowLen = 2 * N + levels;
inline int levelAt(int k) { return 2 * N - (2 * N >> k) + k; }
inline float4 sumTo(const device float4* p, int row, float x, int k) {
    int n = N >> k; float f = saturate(x) * n; int i = min(int(f), n - 1); int o = row * rowLen + levelAt(k) + i;
    return mix(p[o], p[o + 1], f - i);
}
inline float4 over(const device float4* p, int row, float a, float b) { return sumTo(p, row, b, 0) - sumTo(p, row, a, 0); }
// The same with soft ends of half width w: creases stay sharp for beats and melt for sections
constant float soft = 0.18;
constant int taps = 6;
inline float2 tap(int i) { float x = (i + 0.5) / taps; return float2((x - 0.5) * 2, (1 - cos(TAU * x)) / taps); }   // offset, weight (sums to 1)
inline float4 overSoft(const device float4* p, int row, float a, float b, float w) {
    float lv = clamp(log2(max(w * 2 / taps * N, 1.0)), 0.0, levels - 1.001); int k = int(lv); float m = lv - k;
    float4 r = 0;
    for (int i = 0; i < taps; ++i) { float2 q = tap(i); float A = a + q.x * w, B = b + q.x * w;
        r += (mix(sumTo(p, row, B, k), sumTo(p, row, B, k + 1), m) - mix(sumTo(p, row, A, k), sumTo(p, row, A, k + 1), m)) * q.y; }
    return r;
}

kernel void control(constant U& u [[buffer(0)]], device State& s [[buffer(8)]]) {
    float sig = 1 + u.dur * 3.7 + u.fineCount, look = 1 + u.p0 * 131 + u.p1 * 171 + u.p2 * 377 + u.p6 * 911 + floor(u.p7 + 0.5) * 1717;
    if (s.sig == 0) s.live = u.playing;
    if (s.sig != sig) { s.sig = sig; s.look = look; s.step = 0; s.reveal = 0; s.from = u.pos * u.w; }   // new track or size: open from the cursor
    else if (s.step < stDone) s.step += 1;
    else if (s.look != look) { s.look = look; s.step = stTone; s.from = u.pos * u.w; }                    // a setting: repaint over the old terrain
    float ready = max(s.step - stRing - trail + 1, 0.0) * u.w / rings;
    s.reveal = s.step >= stDone ? s.reveal + u.w * u.dt * 4 : max(s.reveal, ready);
    s.reveal = min(s.reveal, u.w * 1.6);
    s.live += (u.playing - s.live) * (1 - exp(-u.dt * 5));
}

inline float peakAt(texture2d<float> track, int i) { i = clamp(i, 0, N - 1); float4 l = track.read(uint2(i, 0)), q = track.read(uint2(i, 1)); return max(max(-l.x, l.y), max(-q.x, q.y)); }

// Rows: 0-3 harmony, bands, loudness; 4 the ridge (peak, rms)
kernel void sumRows(const device State& s [[buffer(8)]], device float4* p [[buffer(9)]], texture2d<float> track [[texture(0)]],
                    texture2d<float> chroma [[texture(3)]], uint row [[thread_position_in_grid]]) {
    int st = int(s.step), o = int(row) * rowLen;
    if (st < slices) {
        int i0 = st * N / slices, i1 = i0 + N / slices; if (st == 0) p[o] = 0;
        float4 acc = p[o + i0];
        for (int i = i0; i < i1; ++i) {
            float4 m = track.read(uint2(i, 2)), v = 0;
            if (row < 3) {
                float2 f3 = 0, f4 = 0, f5 = 0; float f6 = 0, sum = 0;
                for (int n = 0; n < 12; ++n) {
                    float c = chroma.read(uint2(i, n)).r; c *= c; sum += c;
                    float a = -TAU * n / 12;
                    f3 += c * float2(cos(3 * a), sin(3 * a)); f4 += c * float2(cos(4 * a), sin(4 * a));
                    f5 += c * float2(cos(5 * a), sin(5 * a)); f6 += (n & 1) ? -c : c;
                }
                float w = (0.02 + m.w);      // silence has no say in the harmony
                v = row == 0 ? float4(f5, f3) : row == 1 ? float4(f4, f6, 0) : float4(sum, 0, 0, 0);
                v *= w; if (row == 2) v.yzw = float3(m.w, 1, m.x);
            } else if (row == 3) v = float4(m.y, m.z, 0, 0);
            else v = float4(max(peakAt(track, i), 0.8 * max(peakAt(track, i - 1), peakAt(track, i + 1))), max(track.read(uint2(i, 0)).z, track.read(uint2(i, 1)).z), 0, 0);
            acc += v; p[o + i + 1] = acc;
        }
    } else if (st == stPyr) for (int k = 1; k < levels; ++k) {
        int n = N >> k, src = o + levelAt(k - 1), dst = o + levelAt(k);
        for (int i = 0; i <= n; ++i) p[dst + i] = 0.25 * p[src + max(2 * i - 1, 0)] + 0.5 * p[src + 2 * i] + 0.25 * p[src + min(2 * i + 1, 2 * n)];
    }
}

inline float2 coef(const device float4* p, int k, float a, float b, float w = 0) {
    if (k == 5) return overSoft(p, 0, a, b, w).xy;
    if (k == 3) return overSoft(p, 0, a, b, w).zw;
    float4 q = overSoft(p, 1, a, b, w); return k == 4 ? q.xy : float2(q.z, 0);
}

kernel void measure(constant U& u [[buffer(0)]], texture2d<float> track [[texture(0)]], device State& s [[buffer(8)]], const device float4* p [[buffer(9)]]) {
    int st = int(s.step);
    if (st == stDev) for (int j = 0; j < 32; ++j) {
        float L = lenAt(u, j / 31.0), v = 0;
        for (int i = 0; i < 192; ++i) { float c = (i + 0.5) / 192, a = saturate(c - L / 2), b = saturate(c + L / 2), m = over(p, 2, a, b).y / max((b - a) * N, 1e-3) - s.mean[0]; v += m * m; }
        s.dev[j] = sqrt(v / 192);
    }
    if (st != stTone) return;
    float best = -1; int kb = 5;
    for (int k = 3; k <= 5; ++k) {
        float m = 0;
        for (int i = 0; i < 128; ++i) { float a = i / 128.0, b = (i + 1) / 128.0; m += length(coef(p, k, a, b)) / max(over(p, 2, a, b).x, 1e-4); }
        if (m > best) { best = m; kb = k; }
    }
    int want = int(u.p7 + 0.5); if (want >= 3) kb = min(want, 6);
    s.k = kb;
    float2 home = coef(p, kb, 0, 1); home = normalize(home + 1e-6);
    float tot = over(p, 2, 0, 1).x, mg = 0, sp = 0, sw = 1e-5;
    for (int i = 0; i < 256; ++i) {
        float a = i / 256.0, b = a + 1 / 64.0; float2 f = coef(p, kb, a, b); float w = over(p, 2, a, b).x;
        float2 r = float2(f.x * home.x + f.y * home.y, f.y * home.x - f.x * home.y);
        float d = atan2(r.y, r.x + 1e-9), l = length(f); mg += l; sp += d * d * l; sw += l;
        (void)w;
    }
    s.mag = mg / max(tot * 4, 1e-4);     // 256 windows of 1/64 cover the track four times
    s.gain = clamp(1.25 / max(sqrt(sp / sw), 0.05), 1.0, 2.6);
    s.homeC = home.x; s.homeS = home.y;
    s.mean[0] = over(p, 2, 0, 1).y / N; s.mean[1] = over(p, 2, 0, 1).w / N; s.mean[2] = over(p, 3, 0, 1).x / N; s.mean[3] = over(p, 3, 0, 1).y / N;
    // The ridge is scaled to the 95th percentile of the peaks: one crash must not flatten a whole symphony
    int hist[64] = {}; for (int i = 0; i < N; ++i) hist[clamp(int(peakAt(track, i) * 48), 0, 63)] += 1;
    int left = N / 20, q = 63; while (q > 1 && left > hist[q]) { left -= hist[q]; --q; }
    s.mean[4] = max((q + 1 - float(left) / max(hist[q], 1)) / 48, 0.03);
}

// ---- colour
inline float3 oklab(float3 c) {
    float l = c.x + 0.3963377774 * c.y + 0.2158037573 * c.z, m = c.x - 0.1055613458 * c.y - 0.0638541728 * c.z, s = c.x - 0.0894841775 * c.y - 1.2914855480 * c.z;
    l *= l * l; m *= m * m; s *= s * s;
    return max(float3(4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s, -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s, -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s), 0);
}
// Harmony of an excerpt as pigment
inline float3 pigment(constant U& u, const device State& s, const device float4* p, float a, float b, float e) {
    float2 f = coef(p, int(s.k), a, b, e); float4 r2 = overSoft(p, 2, a, b, e); float w = max(r2.z, 1e-3);
    float2 r = float2(f.x * s.homeC + f.y * s.homeS, f.y * s.homeC - f.x * s.homeS);
    float mag = length(f) / max(r2.x, 1e-5), th = atan2(r.y, r.x + 1e-9);
    th = 2 * atan2(s.gain * sin(th * 0.5), cos(th * 0.5));     // widen departures from home; still a closed circle
    float sat = smoothstep(0.2, 1.05, mag / max(s.mag, 0.02)) * u.p1;
    float hue = 1.13 + th;                                      // home = amber
    // A tilted, off-centre loop: amber at home, rose and violet one way, sea green the other, indigo opposite
    float2 ab = float2(0.138, 0.128) * float2(cos(hue), sin(hue)) + float2(0.022, 0.0);
    float olive = exp(-2.2 * (1 - cos(hue - 2.25)));             // yellow-green turns to bone, never to olive
    ab *= 1 - 0.40 * olive;
    float loud = r2.y / w;
    float L = (0.70 - 0.15 * (0.5 - 0.5 * cos(th)) + 0.12 * olive) * (0.66 + 0.38 * loud);
    float3 tonal = float3(L, ab * sat);
    float3 bands = float3(r2.w, overSoft(p, 3, a, b, e).xy) / w; bands /= max(float3(s.mean[1], s.mean[2], s.mean[3]), 0.02);
    bands /= max(bands.x + bands.y + bands.z, 1e-3);
    float3 rock = float3(L * 0.9, 0, 0) + (bands.x - 0.333) * float3(0, 0.10, 0.16) + (bands.z - 0.333) * float3(0.1, -0.06, -0.18);
    return oklab(mix(rock, tonal, saturate(0.15 + sat)));
}
inline float loudOver(const device float4* p, float a, float b, float w) { float4 q = overSoft(p, 2, a, b, w); return q.y / max(q.z, 1e-3); }

// ---- static maps, rebuilt only when the track, the size or a setting changes
kernel void paintScape(constant U& u [[buffer(0)]], const device State& s [[buffer(8)]], const device float4* p [[buffer(9)]],
                       texture2d<float, access::write> out [[texture(8)]], uint2 g [[thread_position_in_grid]]) {
    if (!inRing(u, s, g.x + 0.5, int(s.step) - stRing)) return;
    float H = u.h - baseY(u), yn = (u.h - 0.5 - g.y - baseY(u)) / H, c = (g.x + 0.5) / u.w;
    float L = lenAt(u, max(yn, 0.0)), a = c - L / 2, b = c + L / 2;
    float j = saturate(yn) * 31; int i = min(int(j), 30);
    float d0 = s.dev[max(i - 1, 0)], d1 = s.dev[i], d2 = s.dev[i + 1], d3 = s.dev[min(i + 2, 31)], f = j - i;
    // Cubic, blended B-spline: a kink here would show as a horizontal crease in the light
    float dev = (d0 * (1 - f) * (1 - f) * (1 - f) + d1 * (3 * f * f * f - 6 * f * f + 4) + d2 * (-3 * f * f * f + 3 * f * f + 3 * f + 1) + d3 * f * f * f) / 6;
    float l = loudOver(p, a, b, L * soft) - s.mean[0], z = mix(l / max(dev, 0.012), l / max(s.dev[6], 0.012), 0.5);   // half contrast, half absolute: breaks sink
    z = z / sqrt(1 + 0.12 * z * z);
    float fit = clamp(u.h / (130 * u.scale), 0.4, 2.5), Lp = L * u.w / u.scale / fit, amp = 30 * Lp / (Lp + 85) * fit;    // points: slope stays even across the lengths
    float blend = 9.0 / N;                                       // colour never speaks of less than a beat or so
    out.write(float4(pigment(u, s, p, a - blend, b + blend, (L + blend) * soft), z * amp * u.scale), g);
}
kernel void formScape(constant U& u [[buffer(0)]], const device State& s [[buffer(8)]], const device float4* p [[buffer(9)]], texture2d<float> paint [[texture(8)]],
                      texture2d<float, access::write> out [[texture(9)]], uint2 g [[thread_position_in_grid]]) {
    if (!inRing(u, s, g.x + 0.5, int(s.step) - stRing - trail)) return;
    int2 q = int2(g), m = int2(int(u.w) - 1, int(u.h) - 1);
    #define H(o) (paint.read(uint2(clamp(q + (o), int2(0), m))).w * u.p2)
    float h0 = H(int2(0)), gx = (H(int2(2, 0)) - H(int2(-2, 0)) + H(int2(1, 0)) - H(int2(-1, 0))) / 6, gy = (H(int2(0, -2)) - H(int2(0, 2)) + H(int2(0, -1)) - H(int2(0, 1))) / 6; // y up
    // Sun shadow: march towards the light, keep the smallest clearance
    float2 dir = normalize(float2(-1, 0.55)); float lit = 1;
    for (int k = 1; k <= 28; ++k) { float d = k * 1.6 * u.scale; float clear = h0 + d * 0.42 - H(int2(round(float2(dir.x, -dir.y) * d))); lit = min(lit, 0.5 + clear / (0.10 * d + 1.5 * u.scale)); }
    // Sky visibility over eight directions
    float ao = 0;
    for (int d = 0; d < 8; ++d) { float2 e = float2(cos(d * TAU / 8 + 0.3), sin(d * TAU / 8 + 0.3)); float hz = 0;
        for (int k = 1; k <= 5; ++k) { float r = k * k * 0.9 * u.scale; hz = max(hz, (H(int2(round(e * r))) - h0) / r); } ao += 1 - hz / sqrt(1 + hz * hz); }
    float yn = max((u.h - 0.5 - g.y - baseY(u)) / (u.h - baseY(u)), 0.0), c = (g.x + 0.5) / u.w, L = lenAt(u, yn);
    float2 f3 = coef(p, 3, saturate(c - L / 2), saturate(c + L / 2));
    float tone = saturate(0.5 + 0.22 * (loudOver(p, c - L / 2, c + L / 2, L * soft) - s.mean[0]) / max(s.dev[6], 0.02));   // absolute level
    out.write(float4(gx, gy, saturate(lit) * 0.996 + floor(saturate(ao / 8) * 63) + 64 * floor(tone * 63), atan2(f3.y, f3.x + 1e-9) / TAU), g);
}

#undef H
// The ridge, per pixel column: height of its crest and its body above the floor (px), and its colour. One column more than
// the picture has, because the slope of the crest is read from pairs of columns.
struct Ridge { float3 rock; float top, body; };
kernel void ridgeLine(constant U& u [[buffer(0)]], const device State& s [[buffer(8)]], const device float4* p [[buffer(9)]], device Ridge* ridge [[buffer(10)]],
                      uint id [[thread_position_in_grid]]) {
    if (float(id) > u.w) return;
    float c = (id + 0.5) / u.w, full = u.p0 * u.h * 0.80, hw = max(u.scale * 1.1 / u.w, 1.5 / N);
    float2 e = overSoft(p, 4, c - hw, c + hw, hw).xy / (2 * hw * N) / s.mean[4];
    e = min(e, 1 + 0.22 * (1 - exp(-max(e - 1, 0.0) * 2))); e = pow(max(e, 0.0), 0.8) * full;      // above the percentile: compressed, never cut
    ridge[id].top = e.x + u.scale; ridge[id].body = e.y;
    ridge[id].rock = pigment(u, s, p, c - 22.0 / N, c + 22.0 / N, 14.0 / N);
}
inline float line(float d, float w) { return saturate(w * 0.5 + 0.5 - abs(d)); }   // d, w in pixels

fragment float4 image(VOut in [[stage_in]], constant U& u [[buffer(0)]], const device float* spec [[buffer(1)]], const device float4* fine [[buffer(4)]],
                      const device State& s [[buffer(8)]], const device float4* p [[buffer(9)]], const device Ridge* ridge [[buffer(10)]],
                      texture2d<float> track [[texture(0)]], texture2d<float> paint [[texture(8)]], texture2d<float> form [[texture(9)]]) {
    uint2 g = uint2(in.position.xy); float S = u.scale;
    float4 P = paint.read(g), F = form.read(g);
    float tone = floor(F.z / 64) / 63, ao = fmod(floor(F.z), 64.0) / 63, sun = fract(F.z) / 0.996;
    float base = baseY(u), H = u.h - base, y = u.h - in.position.y, yn = (y - base) / H, yc = max(yn, 0.0);
    float c = in.position.x / u.w, L = lenAt(u, yc), a = c - L / 2, b = c + L / 2, slope = lenSlope(u, L) * 0.5 * u.w * step(0.0, yn);
    float edgeN = 1 / sqrt(1 + slope * slope);
    float ca = saturate(a), cb = min(b, 0.9999);

    // --- what is known: b <= pos heard, a >= pos not yet, between: the horn. A seek spreads outward from the new apex
    float ss = u.sinceSeek, open = smoothstep(0.0, 0.55, ss), jump = abs(u.pos - u.seekFrom);
    float reach = jump * pow(open, 2.5) * 1.05 + 0.002, off = abs(cb - u.pos);
    float fresh = ss > 1.5 ? 1 : smoothstep(0.0, 0.01, reach - off);
    float pos = fresh > 0.5 ? u.pos : u.seekFrom;
    float pxB = (cb - pos) * u.w * edgeN, pxA = (ca - pos) * u.w * edgeN;     // pixel distance to the two edges
    float unheard = saturate(pxA + 0.5), inside = saturate(pxB + 0.5) * (1 - unheard);

    // Heard colour ebbs away to the right of the cursor, although those long excerpts do contain "now"
    float ebb = smoothstep(0.0, 0.24, c - pos), grey = max(unheard, inside * ebb);

    // --- light echo: what the cursor sounded like d/c seconds ago is what now arrives at distance d
    float2 rel = float2(in.position.x - u.pos * u.w, yc * H) / S; float dist = length(rel);
    float ft = clamp((u.t - dist / 1100) * u.fineRate, 0.0, u.fineCount - 2); int fi = int(ft);
    float4 heard = mix(fine[fi], fine[fi + 1], ft - fi);
    float echo = (heard.x * heard.x * 0.7 + heard.w * 0.8) * s.live / (1 + dist * dist / (150 * 150));

    float3 n = normalize(float3(-F.x, -F.y, 1)), sunDir = normalize(float3(-1, 0.55, 0.62)), v = float3(0, 0, 1);
    float dif = saturate(dot(n, sunDir)) * mix(0.22, 1.0, sun), sky = ao * (0.75 + 0.25 * n.y);
    float3 lamp = normalize(float3(-rel, 45)); float lampDif = saturate(dot(n, lamp)), lampSpec = pow(saturate(dot(n, normalize(lamp + v))), 22);
    float spc = pow(saturate(dot(n, normalize(sunDir + v))), 48) * sun;

    float3 col = P.rgb;
    if (inside > 0 && ebb < 1) col = mix(col, pigment(u, s, p, min(a, pos - 0.7 / N), pos, min(L * soft, max(pos - a, 1.0 / N) * 0.5)), inside);

    // contour lines, one every 3 points of height
    float grad = length(F.xy) + 1e-4, st = 3 * S * sqrt(clamp(u.h / (130 * S), 0.4, 2.5)), hh = P.w * u.p2 / st, cd = abs(fract(hh + 0.5) - 0.5) * st / grad;
    float some = smoothstep(0.03, 0.12, grad), contour = line(cd, S * 0.5) * some;
    // Unheard: engraved contours after Tanaka, bright and heavy where they face the sun, dark where they turn away
    float face = dot(-F.xy / grad, normalize(float2(-1, 0.55))), engraved = line(cd, S * (0.3 + 0.7 * abs(face))) * some;

    float tf = fract(hh), aw = min(grad / st, 0.5), terrace = tf < 1 - aw ? tf / (1 - aw) : (1 - tf) / aw, layered = smoothstep(0.02, 0.10, grad) * smoothstep(0.55, 0.25, aw);
    float film = cos(TAU * (F.w + dist * 0.0015 + n.x * 1.5 + n.y - s.live * u.bass * 0.12));
    // The horn breathes: what sounded a moment ago climbs through it
    float bf = clamp((u.t - yc * 0.35) * u.fineRate, 0.0, u.fineCount - 2); float4 br = mix(fine[int(bf)], fine[int(bf) + 1], fract(bf));
    float breath = br.x * br.x * exp(-yc * 1.6) * 0.8;
    float3 out;
    if (u.dark > 0.5) {
        float3 rich = col * (float3(0.17, 0.15, 0.34) * sky + float3(1.55, 1.36, 1.12) * dif) + spc * 0.30 * (0.5 + col);
        // Cut layers, like agate: each contour step brightens towards its rim, then drops
        rich *= mix(1.0, 0.72 + 0.66 * terrace, layered) * (1 - 0.55 * contour * layered);
        rich *= 1 + u.p3 * 0.6 * film * float3(0.5, 0.1, -0.5);
        rich += col * lampDif * echo * 1.3 + (col * 0.8 + 0.1) * lampSpec * echo * 0.45;
        float lum = 0.10 * sky + 0.7 * dif;
        rich *= 0.62 + 0.72 * tone;
        float3 ice = float3(0.60, 0.66, 0.76);
        float body = (0.006 + 0.03 * sky * sky + 0.50 * dif * dif * dif) * (0.35 + 1.1 * tone);
        body = mix(body, face > 0 ? body * 1.5 + 0.16 * face : body * 0.25, engraved * (0.35 + 0.65 * abs(face)));
        float3 glass = ice * (body * u.p5 / 0.35 + lampDif * echo * 0.30 + lampSpec * echo * 0.25);
        rich += col * inside * (0.10 + 0.9 * breath) * s.live;
        out = mix(rich, glass, grey);
    } else {
        float3 paper = bgCol(u) * float3(1.04, 1.02, 0.97);
        float grain = 0.94 + 0.06 * noise(in.position.xy / S * 1.3);
        float dens = saturate((0.50 + 0.45 * (1 - dif)) * grain * mix(1.0, 1.25 - 0.5 * terrace, layered));
        float3 wash = paper * mix(float3(1), saturate(col * 1.35 + 0.04), dens) * (0.75 + 0.35 * dif) ;
        float hatch = smoothstep(0.35, 0.0, abs(fract((in.position.x + in.position.y) / (2.5 * S)) - 0.5)) * smoothstep(0.35, 0.95, 1 - dif);
        float pencil = (1 - dif) * (0.30 + 0.35 * (1 - ao)) * grain + hatch * 0.14 + engraved * (face < 0 ? 0.16 + 0.42 * -face : 0.10);
        float3 bare = paper * (1.02 - 0.86 * saturate(pencil)) * mix(0.88, 1.03, tone);
        out = mix(wash * (1 - contour * 0.30), bare, grey);
        out *= 1 + echo * lampDif * 0.25;
    }
    out *= mix(1.0, mix(0.06, 1.0, smoothstep(-0.12, 0.22, yn)), u.dark);

    // --- the horn's edges carry the spectrum (low at the apex) and the last quarter second of onsets
    float rise = saturate(open * 1.05 - yc) > 0 ? 1 : 0;
    float dA = (a - u.pos) * u.w * edgeN, dB = (b - u.pos) * u.w * edgeN;
    float sp = 0; for (int i = 0; i < 9; ++i) sp += spec[clamp(int(yc * 511) + i * 3 - 12, 0, 511)] / 9 * s.live;
    float pf = clamp((u.t - yc * 0.25) * u.fineRate, 3.0, u.fineCount - 4), pulse = 0, wide = max(2.5 * fineStep(u), 1.0);       // a wave, not steps: tent over five frames
    for (int i = -2; i <= 3; ++i) { int q = int(pf) + i; pulse += fine[q].w * max(1 - abs(float(q) - pf) / wide, 0.0) / wide * s.live; }
    float up = smoothstep(-4 * S, 2 * S, y - base) * rise;
    float oldUp = step(0.0, yn) * step(yc, 1 - smoothstep(0.0, 0.22, ss)) * step(ss, 0.22);     // the horn that was left collapses to its apex
    float drive = 0.55 + 0.9 * sp + 1.2 * pulse;
    float eA = line(dA, 1.2 * S), eB = line(dB, 0.8 * S);
    float gl = exp(-abs(dA) / (3 * S)) * 0.25 + exp(-abs(dB) / (2 * S)) * 0.10;
    float oA = (a - u.seekFrom) * u.w * edgeN, oB = (b - u.seekFrom) * u.w * edgeN, front = ss < 0.55 ? exp(-abs(reach - off) * u.w * edgeN / (2.5 * S)) * step(0.004, reach) * step(min(u.pos, u.seekFrom), cb) * step(cb, max(u.pos, u.seekFrom)) : 0;
    float3 fire = u.dark > 0.5 ? float3(1.0, 0.86, 0.62) : hotCol(u);
    float far = mix(1.0, 0.30, ebb);     // the right edge dims together with the colour
    eB *= far; gl *= far;
    float horn = (eA + eB * 0.55 + gl * (0.4 + pulse + sp)) * drive * up * u.p4 + (line(oA, 1.2 * S) + line(oB, 0.8 * S)) * oldUp + front * 0.6;
    if (u.dark > 0.5) out += fire * horn; else out = mix(out, fire * 0.8, saturate((eA + eB * 0.7) * up * u.p4 * (0.85 + drive * 0.3) + horn * 0.3));

    // --- foothills: the envelope as an eroded ridge. The deeper below the crest, the broader the smoothing of its slope,
    // so small spurs run into larger ones on the way down
    float full = u.p0 * u.h * 0.80, hw = max(S * 1.1 / u.w, 1.5 / N);
    uint gx = min(g.x, 8191u);
    float top = ridge[gx].top, body = ridge[gx].body, lift = ridge[gx | 1].top - ridge[gx & ~1u].top, steep = sqrt(1 + lift * lift);
    float peak = saturate((top - y) / steep + 0.5), under = 0;
    float3 near = 0; float past = ss < 1.5 && abs(c - u.pos) > reach ? step(c, u.seekFrom) : saturate((u.pos * u.w - in.position.x) + 0.5);
    out *= 1 - 0.65 * u.dark * exp(-max(y - top, 0.0) / (5 * S)) * (1 - peak);        // the ridge stands in front
    if (peak > 0) {
        under = max(top - y, 0.0);
        float wd = hw + under * 0.55 / u.w, l1 = overSoft(p, 4, c - 2 * wd, c, wd).x, l2 = overSoft(p, 4, c, c + 2 * wd, wd).x;
        float sl = (l2 - l1) / (2 * wd * N) / s.mean[4] * full / (2 * wd * u.w);          // slope, pixels per pixel
        float3 rn = normalize(float3(-sl * 1.5, 0.45, 0.75)); float rl = saturate(dot(rn, normalize(float3(-0.75, 0.45, 0.5))));
        float rg = saturate(1.3 - abs(top - y) / steep / S), deep = exp(-under / (0.42 * full)), core = saturate((body - y) / (9 * S) + 0.5);
        float rlamp = saturate(dot(rn, normalize(float3(-rel.x, 14, 30)))) * echo;
        near = ridge[gx].rock;
        if (u.dark > 0.5) {
            float lum = rl * rl * (0.10 + 1.0 * deep) + 0.025 + 0.05 * core;
            float3 hill = (near * 1.25 + 0.03) * lum + (near * 0.8 + 0.28) * rg * (0.25 + 0.75 * rl) + near * rlamp * 0.9;
            float3 cold = float3(0.60, 0.66, 0.76) * (lum * 0.30 + rg * (0.16 + 0.34 * rl) + rlamp * 0.25);
            out = mix(out, mix(cold, hill, past), peak);
        } else {
            float3 hill = near * (0.16 + 0.75 * rl) * (1 - 0.25 * core), cold = float3(0.30, 0.32, 0.36) * (0.40 + 1.15 * rl) * (1 - 0.15 * core);
            out = mix(out, mix(cold, hill, past) * (1 - 0.6 * rg), peak * 0.95);
        }
        if (u.dark > 0.5) out += fire * horn * peak * 0.7; else out = mix(out, fire, saturate((eA + eB) * up * 0.7) * peak);   // the horn stands in front of the ridge
    }

    // --- opening: first the short excerpts around the cursor, then ever longer ones, as a growing dome
    if (s.reveal < u.w * 1.5) {
        float d = abs(in.position.x - s.from) + L * 0.5 * u.w, shown = smoothstep(0.0, 24 * S, s.reveal - d);
        out = mix(bgCol(u), out, shown) + (u.dark > 0.5 ? fire * 0.8 * shown * (1 - shown) : float3(0));
    }

    // --- apex and needle
    float dx = in.position.x - u.pos * u.w, below = saturate(base - y + 0.5);
    float needle = line(dx, 1.5 * S) * mix(0.92, 1.0, below);
    float shine = (exp(-abs(dx) / (2.5 * S)) * 0.30 + exp(-abs(dx) / (11 * S)) * 0.12) * (0.75 + 0.7 * u.onset * s.live);
    float ap = length(float2(dx, y - base)) / S, dot0 = saturate((1.9 - ap) * S + 0.5), halo = exp(-ap / 5) * (0.35 + 0.6 * u.onset * s.live);
    if (u.dark > 0.5) { out = mix(out, float3(1.5, 1.4, 1.2), saturate(needle + dot0)); out += fire * (halo + shine * (1 - needle)); out = max(out, dot0 * 1.9); }
    else out = mix(out, fire, saturate(needle + dot0 + (halo + shine) * 0.4));

    // --- mouse: the horn that a click would open
    if (u.hover > 0.01) {
        float mx = u.mouseX / u.w; float m = max(line((a - mx) * u.w * edgeN, S * 0.7), line((b - mx) * u.w * edgeN, S * 0.7)) * step(0.0, yn) + line(in.position.x - u.mouseX, S * 0.7) * below;
        out = mix(out, u.dark > 0.5 ? float3(0.75, 0.88, 1.0) : float3(0.1), saturate(m) * 0.6 * u.hover);
    }
    return float4(max(out, 0), 1);
}
