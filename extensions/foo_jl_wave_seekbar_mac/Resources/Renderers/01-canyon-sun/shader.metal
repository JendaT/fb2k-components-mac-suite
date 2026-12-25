// Canyon Sun. See NOTES.md.
// The cursor is a column of point lights. For every light a pencil of rays is marched once per frame
// through the waveform (a translucent height field) by a compute kernel, one thread per ray, storing the
// running transmittance along the ray. Every pixel then looks its own ray up: exact shadows for O(1) per pixel.

#define NSUN 16
#define NGRP 4u          // a quarter of the lights is re-marched per frame, each at a new jittered height
#define NTILE 32.0
#define NSTEP 160.0
#define NROW 1024.0
#define R0 45.0          // pt, falloff knee of the sun
#define CLIGHT 850.0     // pt per second: how fast a light front travels through the haze

// state: 0 play ease, 1 peak norm, 9 frames since start, 11 frame counter mod NGRP, 12-14 running peak scan,
//        16+2i, 17+2i: where light i was when its rays were marched (px), 48+i: 1 once marched
struct Sun { float2 p; float w; };
inline Sun sunSample(constant U& u, const device float* st, int i) {
    Sun s; s.p = float2(st[16 + 2 * i], st[17 + 2 * i]);
    float ss = u.sinceSeek, w = st[48 + i];
    bool old = abs(s.p.x - u.pos * u.w) > 3.0 * u.scale;     // still stands where the cursor was before a seek
    if (old) w *= 3.5 * exp(-ss / 0.22);
    else if (ss < 1.1) w *= (i % 4 == 3) ? smoothstep(0.6, 1.1, ss) : 1 - 0.8 * exp(-ss / 0.12);
    s.w = w / float(NSUN); return s;
}
inline float profLod(constant U& u) { return max(0.0, log2(4096.0 / u.w)); }

// extinction per point (rgb) at pixel q; soft = vertical footprint in px
inline float3 density(texture2d<float> profH, texture2d<float> profS, constant U& u, float2 q, float lod, float soft) {
    float xu = q.x / u.w;
    float4 h = profH.sample(smpMip, float2(xu, 0.5), level(lod));
    float4 m = profS.sample(smpMip, float2(xu, 0.5), level(lod));
    float yn = q.y / u.h * 2 - 1, a = abs(yn), hh = 0.5 * u.h / soft;
    float shell = yn < 0 ? h.x : h.w, core = yn < 0 ? h.y : h.z;
    float cs = saturate((shell - a) * hh + 0.5), cc = saturate((core - a) * hh + 0.5);
    return m.rgb * (0.07 * cs + 0.93 * cc);
}

kernel void prep(constant U& u [[buffer(0)]], device float* st [[buffer(8)]],
                 texture2d<float> track [[texture(0)]], uint2 gid [[thread_position_in_grid]]) {
    // peak normalisation: the whole track on the first frame, then 128 columns a frame (one thread, keep it short)
    bool first = st[9] < 0.5;
    uint i0 = first ? 0u : uint(st[14]), n = first ? 4096u : 128u;
    float mx = first ? 1e-4 : st[12], sum = first ? 0.0 : st[13];
    for (uint i = i0; i < i0 + n; ++i) {
        float4 l = track.read(uint2(i, 0)), r = track.read(uint2(i, 1));
        float pk = max(max(l.y, -l.x), max(r.y, -r.x));
        mx = max(mx, pk); sum += pk;
    }
    if (i0 + n >= 4096u) {      // robust: a few spikes must not shrink the whole body
        st[1] = clamp(sum / 4096.0 * 2.3, 0.3 * mx, mx); st[12] = 1e-4; st[13] = 0; st[14] = 0;
    } else { st[12] = mx; st[13] = sum; st[14] = float(i0 + n); }
    st[9] = min(st[9] + 1, 1000.0);
    st[0] += (u.playing - st[0]) * (1 - exp(-u.dt / 0.18));
    uint g = (uint(st[11]) + 1u) % NGRP; st[11] = float(g);
    uint seed = uint(u.frame) * 2654435761u;
    for (uint i = g; i < uint(NSUN); i += NGRP) {
        // the filament is continuous: every light takes a new height inside its own stratum each time it is marched
        float y = (float(i) + hash1(seed + i * 7919u)) / float(NSUN);
        // one group stays at the old place for a moment after a seek: two suns, one dying
        float x = (u.sinceSeek < 0.6 && i % 4u == 3u) ? u.seekFrom : u.pos;
        st[16 + 2 * i] = x * u.w; st[17 + 2 * i] = clamp(0.5 + (y - 0.5) * u.p4, 0.012, 0.988) * u.h; st[48 + i] = 1;
    }
}

inline float knee(float x) { return x < 0.75 ? x : 0.75 + 0.25 * tanh((x - 0.75) / 0.25); }
// heights as a fraction of the half height: top shell, top core, bottom core, bottom shell
fragment float4 buildH(VOut in [[stage_in]], constant U& u [[buffer(0)]], const device float* st [[buffer(8)]],
                       texture2d<float> track [[texture(0)]]) {
    int i = int(in.position.x);
    float4 l = track.read(uint2(i, 0)), r = track.read(uint2(i, 1));
    float n = 1 / max(st[1], 1e-4), bh = u.p6, mn = 2.4 / u.h;
    float pl = max(l.y, -l.x) * n, pr = max(r.y, -r.x) * n;
    // the core is the rms, smoothed: large calm hills. The shell keeps every peak.
    float2 c = 0, pk = 0; float ws = 0;
    for (int k = -10; k <= 10; ++k) {
        float w = exp(-float(k * k) / 30.0); uint j = uint(clamp(i + k, 0, 4095));
        float4 a = track.read(uint2(j, 0)), b = track.read(uint2(j, 1));
        c += w * float2(a.z, b.z); pk += w * float2(max(a.y, -a.x), max(b.y, -b.x)); ws += w;
    }
    pk = pk / ws * n; c = min(c / ws * n * 1.7, pk * 0.85);
    // shell: the peaks, smoothed a little less than the core; a single spike still shows as a bump
    float2 sh = mix(pk, float2(pl, pr), 0.12);
    return float4(max(knee(sh.x) * bh, mn), max(knee(c.x) * bh, mn * 0.6), max(knee(c.y) * bh, mn * 0.6), max(knee(sh.y) * bh, mn));
}
// rgb extinction per point
fragment float4 buildS(VOut in [[stage_in]], constant U& u [[buffer(0)]], const device float* st [[buffer(8)]],
                       texture2d<float> track [[texture(0)]]) {
    int i = int(in.position.x);
    float4 f = track.read(uint2(i, 2));
    float tilt = f.z / max(f.x + f.z, 1e-3);
    float3 sig = 0.042 * u.p2 * (0.6 + f.w) * mix(float3(0.4, 1, 1.6), float3(1.4, 1, 0.5), tilt);
    return float4(sig, 0);
}

// One thread per ray. A quarter of the lights per frame.
kernel void march(constant U& u [[buffer(0)]], const device float* st [[buffer(8)]],
                  texture2d<float, access::write> rays [[texture(8)]], texture2d<float> profH [[texture(9)]], texture2d<float> profS [[texture(10)]],
                  uint2 gid [[thread_position_in_grid]]) {
    int si = int(gid.x >> 1) * int(NGRP) + int(st[11]), side = int(gid.x & 1), tile = si * 2 + side;
    uint row = gid.y;
    Sun s = sunSample(u, st, si);
    float L = max(side == 1 ? u.w - s.p.x : s.p.x, 4.0), P = 2 * L + u.h;
    float p = (float(row) + 0.5) / NROW * P;
    float2 E = p < L ? float2(p, 0) : (p < L + u.h ? float2(L, p - L) : float2(2 * L + u.h - p, u.h));
    float2 e = float2(s.p.x + (side == 1 ? E.x : -E.x), E.y), d = e - s.p;
    float2 dq = d / (NSTEP - 1);
    float ds = length(dq) / u.scale;
    float lod = max(2.5, log2(max(1.0, abs(dq.x) * 4096.0 / u.w))), soft = max(1.0, abs(dq.y));
    float3 tau = 0; uint x0 = uint(tile) * uint(NSTEP);
    float2 q = s.p + dq * 0.5;
    for (uint k = 0; k < uint(NSTEP); ++k) {
        rays.write(float4(sqrt(exp(-tau)), 1), uint2(x0 + k, row));
        if (min(tau.x, min(tau.y, tau.z)) < 14.0) tau += density(profH, profS, u, q, lod, soft) * ds;
        q += dq;
    }
}

// transmittance from sun sample i to pixel q
inline float3 sunT(texture2d<float> rays, constant U& u, Sun s, int i, float2 q) {
    float2 d = q - s.p; int side = d.x >= 0 ? 1 : 0; float dx = max(abs(d.x), 1e-3);
    float L = max(side == 1 ? u.w - s.p.x : s.p.x, 4.0), P = 2 * L + u.h, p, t;
    float yw = s.p.y + d.y * L / dx;                     // where the ray meets the far wall
    if (yw < 0) { p = dx * s.p.y / (-d.y); t = -d.y / s.p.y; }
    else if (yw > u.h) { float hb = u.h - s.p.y; p = 2 * L + u.h - dx * hb / d.y; t = d.y / hb; }
    else { p = L + yw; t = dx / L; }
    float tile = float(i * 2 + side);
    float2 tc = float2((tile * NSTEP + 0.5 + saturate(t) * (NSTEP - 1)) / (NSTEP * NTILE), p / P);
    float3 r = rays.sample(smp, tc, level(0)).rgb; return r * r;
}
// Fluence at half resolution, blended over about five frames: the jittered lights add up to a continuous
// filament, so shadow edges are soft fans. rgb = what arrives, a = what would arrive with nothing in the way.
fragment float4 fluPass(VOut in [[stage_in]], constant U& u [[buffer(0)]], const device float* st [[buffer(8)]],
                        texture2d<float> rays [[texture(8)]], texture2d<float> prev [[texture(9)]]) {
    float2 q = in.uv * float2(u.w, u.h);
    float4 F = 0;
    for (int i = 0; i < NSUN; ++i) {
        Sun s = sunSample(u, st, i);
        if (s.w < 1e-5) continue;
        float r = length(q - s.p) / u.scale;
        float3 e = pow(R0 / (R0 + r), 0.36) * exp(-r * float3(0.0003, 0.0011, 0.0026));
        F += s.w * float4(sunT(rays, u, s, i, q) * e, e.g);
    }
    float k = st[9] < 3.0 ? 1.0 : 1 - exp(-u.dt / 0.075);
    return mix(prev.sample(smp, in.uv), F, k);
}

inline float3 sunColor(float c) { return mix(float3(1.0, 0.36, 0.10), float3(1.0, 0.70, 0.36), saturate(c)); }
// Light has a speed here. What reaches a point r away left the sun r / CLIGHT ago, and the sun's power follows
// the music: so the haze shows the last two seconds of the track running outwards. xyz colour, w power.
inline float4 lightAt(constant U& u, const device float4* fine, float play, float r) {
    float fi = (u.t - r / CLIGHT) * u.fineRate; if (u.fineCount < 2.0) return float4(sunColor(u.centroid + 0.25), 1); float4 f = 0;
    for (int k = -1; k <= 1; ++k) {                      // a front is about 40 pt deep
        float g = clamp(fi + float(k) * 1.3 * fineStep(u), 0.0, u.fineCount - 1.001);
        int i0 = min(int(g), int(u.fineCount) - 2);      // in a long track the float above can round up to the last frame
        f += mix(fine[i0], fine[i0 + 1], g - float(i0)) * (k == 0 ? 0.4 : 0.3);
    }
    float kick = saturate(f.x * f.x * 1.6 + f.w * 0.5);
    float amt = play * u.p7;
    float pw = mix(1.0, 0.55 + 1.7 * kick, amt) * (0.75 + 0.5 * mix(0.5, saturate(f.x + f.y), play));
    float c = u.centroid + 0.25 + 0.5 * amt * (f.z / max(f.x + f.z, 0.05) - 0.3);
    return float4(sunColor(c), pw);
}
// where the ember front is: runs from the old position to the new one after a seek
inline float emberFront(constant U& u) {
    float d = u.pos - u.seekFrom, run = 1.2 * u.sinceSeek;
    return abs(d) <= run ? u.pos : u.seekFrom + sign(d) * run;
}

struct Mat { float cs, cc, dCore, dShell, slope; float3 alb, ember; float loud, played; };
inline Mat matter(texture2d<float> profH, texture2d<float> profS, texture2d<float> track,
                  constant U& u, const device float* st, float2 q, float px) {
    Mat o; float lod = profLod(u), xu = q.x / u.w, hh = 0.5 * u.h;
    float4 h = profH.sample(smpMip, float2(xu, 0.5), level(lod)), m = profS.sample(smpMip, float2(xu, 0.5), level(lod));
    float4 dh = dfdx(h);                                   // slope of the silhouette, for a true distance
    float yn = q.y / u.h * 2 - 1, a = abs(yn); bool up = yn < 0;
    float shell = up ? h.x : h.w, core = up ? h.y : h.z;
    float gs = (up ? dh.x : dh.w) * hh / px, gc = (up ? dh.y : dh.z) * hh / px;
    o.slope = gc;
    o.dShell = (shell - a) * hh / sqrt(1 + gs * gs);
    o.dCore = (core - a) * hh / sqrt(1 + gc * gc);
    o.cs = saturate(o.dShell / px + 0.5); o.cc = saturate(o.dCore / px + 0.5);
    float4 f = trackRow(track, xu, 2), k = trackRow(track, xu, 4);
    float hue = atan2(k.y, k.x) / 6.2831853, tonal = saturate(k.z);
    o.alb = hsv(hue, 0.18 * tonal, 0.9);
    o.loud = f.w;
    // ember: only what the front has passed; it cools with the distance behind the cursor
    float dpt = (xu - emberFront(u)) * u.w / u.scale;
    o.played = smoothstep(1.5, -1.5, dpt);
    float near = exp(-abs(xu - u.pos) * u.w / u.scale / 110.0);
    float breathe = 1 + 0.6 * u.bass * st[0] * near;
    float depth = saturate(a / max(core, 1e-3));                       // 0 centre, 1 skin of the core
    // bass burns in the middle, highs at the skin: three smooth bands, no texture grain
    float band = depth < 0.5 ? mix(f.x, f.y, depth * 2) : mix(f.y, f.z, depth * 2 - 1);
    float cool = 0.42 + 0.58 * exp(dpt / 380.0);
    float heat = pow(f.w, 1.4) * (0.45 + 1.25 * band) * (1.1 - 0.45 * depth * depth) * breathe * cool * u.p3 * 2.0;
    float3 ec = mix(float3(1.0, 0.24, 0.045), hsv(hue, 0.9, 1.0), 0.25 * tonal);
    ec = mix(ec, float3(1.0, 0.62, 0.30), saturate(heat - 0.7));       // the hottest go towards gold, never white
    o.ember = ec * min(heat, 1.5) * 0.5 * o.played;
    return o;
}

fragment float4 litPass(VOut in [[stage_in]], constant U& u [[buffer(0)]], const device float4* fine [[buffer(4)]], const device float* st [[buffer(8)]],
                        texture2d<float> track [[texture(0)]],
                        texture2d<float> flu [[texture(8)]], texture2d<float> profH [[texture(9)]], texture2d<float> profS [[texture(10)]]) {
    float2 q = in.uv * float2(u.w, u.h);
    Mat m = matter(profH, profS, track, u, st, q, 4.0);
    float4 L = lightAt(u, fine, st[0], abs(q.x - u.pos * u.w) / u.scale);
    float3 F = flu.sample(smp, in.uv).rgb * L.rgb * L.w * u.p0 * 6.0;
    // what the matter gives back: the lit skin scatters, the ember emits
    float skin = exp(-max(m.dCore, 0.0) / (10.0 * u.scale));
    return float4((F * m.alb * (0.10 + 0.5 * skin) + m.ember) * m.cc + F * 0.06 * m.cs * (1 - m.cc), m.cs);
}

fragment float4 compose(VOut in [[stage_in]], constant U& u [[buffer(0)]], const device float4* fine [[buffer(4)]], const device float* st [[buffer(8)]],
                        texture2d<float> track [[texture(0)]],
                        texture2d<float> flu [[texture(8)]], texture2d<float> profH [[texture(9)]], texture2d<float> profS [[texture(10)]],
                        texture2d<float> lit [[texture(11)]]) {
    float2 q = in.position.xy;
    Mat m = matter(profH, profS, track, u, st, q, 1.0);
    float sx = u.pos * u.w, dx = abs(q.x - sx), hx = abs(q.x - u.mouseX), rpt = dx / u.scale;
    float wob = (noise(float2(q.x / (140.0 * u.scale), q.y / (30.0 * u.scale) + 3.0)) - 0.5) * 16.0 + abs(in.uv.y - 0.5) * 70.0;
    float4 L = lightAt(u, fine, st[0], max(rpt + wob * saturate(rpt / 80.0), 0.0)), L0 = lightAt(u, fine, st[0], 0.0);
    float4 Fl = flu.sample(smp, in.uv);
    // after a seek the new sun's light has to travel first: a shell of light runs out from it
    L.w *= max(smoothstep(0.0, -90.0, rpt - 30.0 - 1700.0 * u.sinceSeek), exp(-u.sinceSeek / 0.25));
    float vis = saturate(Fl.g / max(Fl.a, 1e-4));           // 1 = sees the whole filament
    float3 F = Fl.rgb * L.rgb * L.w * u.p0 * 6.0;
    // haze scatters more than once: a little light gets round every corner, redder than the direct light
    F += Fl.a * float3(1.0, 0.55, 0.28) * L.rgb * L.w * u.p0 * 6.0 * 0.16 * u.p5;
    float3 B = 0;
    for (int l = 0; l < 4; ++l) B += lit.sample(smpMip, in.uv, level(1.0 + 1.5 * float(l))).rgb * (0.30 + 0.12 * float(l));
    B *= u.p5; B /= 1 + 2.5 * dot(B, float3(0.3, 0.5, 0.2));

    float sgn = q.x < sx ? 1.0 : -1.0, up = in.uv.y < 0.5 ? -1.0 : 1.0;
    // the skin of the core, and how much it faces the sun
    float2 n = normalize(float2(-m.slope, up)), ld = normalize(float2(sx - q.x, up * 0.22 * max(dx, u.h)));
    float facing = saturate(0.2 + 1.3 * dot(n, ld));
    float skin = exp(-abs(m.dCore - 0.8) / (1.1 * u.scale)), under = exp(-max(m.dCore, 0.0) / (5.0 * u.scale));
    float edge = exp(-abs(m.dShell - 0.5) * 1.6 / u.scale);
    float3 dither = float3((hash1(q + u.frame) - 0.5) / 255.0);
    float line = smoothstep(u.scale + 0.5, u.scale - 0.5, dx);
    float hair = smoothstep(u.scale * 0.5 + 0.5, u.scale * 0.5 - 0.5, hx) * u.hover;
    float oldLine = exp(-u.sinceSeek / 0.18) * smoothstep(u.scale + 0.5, u.scale - 0.5, abs(q.x - u.seekFrom * u.w));
    float I = L0.w * (1 - exp(-u.sinceSeek / 0.08));

    if (u.dark < 0.5) {
        // paper: light is the white of the paper, the waveform throws real shadows away from the cursor
        float3 paper = bgCol(u);
        float reach = saturate(Fl.a * 2.2);
        float sh = (0.17 * smoothstep(0.05, 0.45, 1 - vis) + 0.21 * smoothstep(0.4, 0.95, 1 - vis)) * (0.75 + 0.25 * reach) * mix(1.0, saturate(0.5 + 0.5 * L.w), 0.5);
        float3 airL = paper * (1 - sh) * (1 + 0.16 * vis * vis * vis) * mix(float3(1), float3(0.93, 0.95, 1.0), (1 - vis) * 0.6);
        airL *= 1 - 0.05 * (1 - reach);
        float heat = saturate(dot(m.ember, float3(0.5, 0.4, 0.1)) * 1.7);
        float lumF = saturate(dot(Fl.rgb, float3(0.3, 0.5, 0.2)) * 2.5);
        float3 un = float3(0.21, 0.22, 0.24) + 0.05 * lumF;
        float3 pl = mix(float3(0.33, 0.08, 0.04), float3(0.95, 0.42, 0.10), heat);
        float3 coreL = mix(un, pl, m.played);
        float3 glassL = airL * mix(float3(0.78, 0.80, 0.84), float3(0.90, 0.78, 0.72), m.played);
        glassL = mix(glassL, glassL * 0.60, edge);
        float3 matL = mix(glassL, coreL, m.cc);
        matL = mix(matL, mix(matL * 0.4, min(matL * 1.7 + 0.08, float3(0.95)), saturate(vis * facing * 1.3)), skin * 0.85);
        float3 cl = mix(airL, matL, m.cs);
        cl = mix(cl, float3(0.05, 0.2, 0.55), hair * 0.8);
        cl = mix(cl, float3(0.62, 0.04, 0.02) * (0.7 + 0.3 * saturate(I)), line);
        cl = mix(cl, float3(0.75, 0.35, 0.3), oldLine * 0.8);
        return float4(saturate(cl) + dither, 1);
    }

    // air: haze lit by the sun, slowly drifting, plus what the matter throws back
    float hz = 0.84 + 0.36 * fbm(float2(q.x / (90.0 * u.scale) + sgn * u.time * 0.05, q.y / (38.0 * u.scale) + u.time * 0.013), 2);
    float shaft = mix(1.0, 2.0 * vis, 0.7);
    float3 hazeL = F * u.p1 * 0.21 * clamp(sqrt(u.h / u.scale / 130.0), 0.6, 1.0) * hz * shaft;
    hazeL /= 1 + 3.4 * dot(hazeL, float3(0.3, 0.5, 0.2));      // the air never outshines the matter
    float3 air = bgCol(u) * 1.2 + hazeL + B * (0.25 + 0.6 * u.p1);

    // matter. Fluence inside is capped: next to the sun it must keep its colour.
    float3 Fm = F / (1 + 0.55 * dot(F, float3(0.3, 0.5, 0.2)));
    float3 graphite = float3(0.019, 0.020, 0.022) * (0.8 + 0.7 * m.loud);
    float3 base = mix(graphite, float3(0.030, 0.014, 0.010), m.played);
    float3 core = base + Fm * m.alb * (0.07 + 0.16 * under * mix(0.5, facing, 0.6)) + m.ember + B * m.alb * 0.35;
    // skin line: lit where the sun sees it, almost nothing in shadow
    core += (Fm * mix(float3(1), m.alb, 0.5) * 0.65 * facing + float3(0.022, 0.024, 0.028)
             + float3(0.20, 0.06, 0.015) * (0.3 + m.loud) * m.played) * skin;
    float3 glass = air * 0.82 + base * 0.25 + Fm * (0.012 + 0.10 * edge) + float3(0.013, 0.014, 0.016) * edge + m.ember * 0.22;
    float3 mat = mix(glass, core, m.cc);
    float3 c = mix(air, mat, m.cs);

    // hover: a cold hairline
    c += float3(0.25, 0.45, 0.8) * (hair * 0.8 + u.hover * 0.08 * exp(-hx / (6.0 * u.scale)));
    // the sun
    c += L0.rgb * I * 0.30 * exp(-dx / (2.5 * u.scale));
    c = aces(c);
    c = mix(c, L0.rgb * 1.6 * (0.6 + 0.4 * saturate(I)) + 0.25, line);
    // the sun it came from: a filament going out
    c = mix(c, float3(1.0, 0.45, 0.15), oldLine * 0.9);
    return float4(c + dither, 1);
}
