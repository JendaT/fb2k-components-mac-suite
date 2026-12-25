#define NC 4096
struct State { float4 key; float4 live; float4 flow; float4 misc; float4 pal; }; // key: what the bake belongs to; live: smoothed bands + kick; flow: phases
struct Col { float2 c; float phi, delta; float2 S, env; float4 band; float2 peak; float onset, tone; };
inline float2 cmul(float2 a, float2 b) { return float2(a.x * b.x - a.y * b.y, a.x * b.y + a.y * b.x); }
inline float2 cis(float a) { return float2(cos(a), sin(a)); }
// Boundary of the Mandelbrot set's main cardioid
inline float2 cardioid(float t) { return 0.5 * cis(t) - 0.25 * cis(2 * t); }

// Depth of a cell = iteration at which its points come closest to the trap. Depth is pitch: shallow, large cells are bass, filigree is treble
inline float depthOf(int n) { return log2(n + 1.0) * 0.26; }
// One thread per depth; the first also keeps the state
kernel void stepState(constant U& u [[buffer(0)]], constant float* spec [[buffer(1)]], device State& s [[buffer(8)]], device float* glow [[buffer(9)]], uint i [[thread_position_in_grid]]) {
    {
        int n = int(i), b = int(saturate(depthOf(n) / 1.35) * 440); float v = 0; for (int j = 0; j < 72; ++j) v = max(v, spec[min(b + j, 511)]);
        v *= u.playing; glow[n] += (v - glow[n]) * (1 - exp(-u.dt * (v > glow[n] ? 50 : 6)));
    }
    if (i) return;
    float4 key = float4(u.dur + u.bpm * 7, u.p0 * 10 + u.p2, u.p1, u.p7 + 3);
    s.misc.x = any(key != s.key) ? 1 : 0; s.key = key;
    float up = 1 - exp(-u.dt * 45), dn = 1 - exp(-u.dt * 7);
    float4 now = float4(u.bass, u.mid, u.high, u.onset);
    s.live += (now - s.live) * select(float4(dn), float4(up), now > s.live);
    float run = s.misc.y += (u.playing - s.misc.y) * (1 - exp(-u.dt * 4));
    s.flow.zw += (float2(u.bass, u.high) - s.flow.zw) * (1 - exp(-u.dt * 2.5));   // slow: the lens's set is very sensitive to c
    s.flow.x = fmod(s.flow.x + u.dt * run * (0.12 + 1.6 * s.live.x * s.live.x + 2.2 * s.live.w), 6.2831853 * 60);
    s.flow.y = fmod(s.flow.y + u.dt * run * (0.25 + 1.5 * s.live.y), 6.2831853 * 60);
}
// One thread, once per track: gather, unwrap the key angle, find the track's own full scale
kernel void bakeRaw(constant U& u [[buffer(0)]], texture2d<float> track [[texture(0)]], device State& s [[buffer(8)]], device Col* r [[buffer(9)]]) {
    if (s.misc.x < 0.5) return;
    uint bins[256]; for (int i = 0; i < 256; ++i) bins[i] = 0;
    float ang = 0; float2 kv = float2(1, 0), mean = 0, bright = 0;
    float a = 1 - exp(-u.dur / NC / 5.0);
    for (uint i = 0; i < NC; ++i) {
        float4 l = track.read(uint2(i, 0)), q = track.read(uint2(i, 1)), b = track.read(uint2(i, 2)), o = track.read(uint2(i, 3)), k = track.read(uint2(i, 4)), e = track.read(uint2(i, 5));
        r[i].peak = float2(max(-l.x, l.y), max(-q.x, q.y));
        r[i].S = float2(l.z, q.z); mean += k.xy * k.z * b.w; bright += float2(o.y * b.w, b.w);
        bins[clamp(int(max(r[i].peak.x, r[i].peak.y) * 200), 0, 255)]++;
        kv += (k.xy * (0.15 + k.z) - kv) * a;
        float d = atan2(kv.y, kv.x) - ang; d -= 6.2831853 * round(d / 6.2831853); ang += d;
        r[i].phi = e.w; r[i].c = float2(ang, 0); r[i].band = b; r[i].onset = o.x; r[i].tone = o.z; r[i].delta = o.w;
    }
    int k = 255; uint n = 0; while (k > 2 && n < NC / 250) n += bins[k--];
    s.misc.z = (k + 1) / 200.0; s.misc.w = length(mean) > 1e-4 ? atan2(mean.y, mean.x) : 0; s.pal = float4(clamp(bright.x / max(bright.y, 1e-3) - 0.46, -0.1, 0.1), 0, 0, 0);   // full scale; the track's mean key, for the palette
}
// Level to drawn half height: straight, with a long soft knee from 0.7 of full scale on
inline float2 height(float2 p) { return select(0.92 * p, 0.644 + 0.33 * (1 - exp(-(p - 0.7) * 2.788)), p > 0.7); }
inline float potential(float2 z, float2 c) {
    float k = 1; for (int n = 0; n < 40; ++n) { if (dot(z, z) > 1e4) return 0.5 * log(dot(z, z)) * k; z = cmul(z, z) + c; k *= 0.5; } return 0;
}
constant float LEVEL = 0.10;
kernel void bakePath(constant U& u [[buffer(0)]], device State& s [[buffer(8)]], const device Col* r [[buffer(9)]], device Col* o [[buffer(10)]], uint i [[thread_position_in_grid]]) {
    if (s.misc.x < 0.5) return;
    float sg = clamp(1.5 * NC / u.dur, 22.0, 40.0), se = 7;
    float ang = 0, w = 0, we = 0, tone = 0, thorn = 0, phi = 0; float4 band = 0; float2 env = 0, rms = 0;
    for (int k = -100; k <= 100; ++k) {
        const device Col& q = r[clamp(int(i) + k, 0, NC - 1)];
        float g = exp(-0.5 * k * k / (sg * sg)), ge = exp(-0.5 * k * k / (se * se));
        w += g; we += ge; ang += g * q.c.x; tone += g * q.tone; band += g * q.band; phi += g * q.phi; { float2 m = 0; for (int j = -5; j <= 5; ++j) m = max(m, r[clamp(int(i) + k + j, 0, NC - 1)].peak); env += ge * m; rms += ge * q.S; } thorn += ge * q.onset;
    }
    ang /= w; tone /= w; band /= w; phi /= w; env /= we; rms /= we; thorn /= we;
    Col p; p.band = band; p.tone = tone; p.onset = thorn;
    p.delta = -0.06 + 0.16 * mix(saturate(tone * 1.5), band.w, 0.55) + u.p0 + thorn * 0.05 * u.p2;
    p.c = cardioid(ang * u.p1 + 1.9) * (1 + p.delta);
    p.phi = phi * 6.2831853 * 5 * u.p7;
    // Where the peaks stand at the ceiling they have no shape left; there the average level draws it
    float2 lv = env / s.misc.z; lv *= 1 + 0.5 * smoothstep(0.75, 1.0, lv) * clamp(rms / max(env, 1e-4) - 0.38, -0.3, 0.12);
    p.env = max(height(lv) * 0.92, 0.007); p.peak = height(r[i].peak / s.misc.z);
    float hi = 2.2, lo = 0; float2 dir = cis(p.phi);
    for (int k = 0; k < 64; ++k) { float t = 2.2 - k * 2.2 / 64; if (potential(dir * t, p.c) < LEVEL) { lo = t; break; } hi = t; }
    for (int k = 0; k < 10; ++k) { float t = (lo + hi) / 2; if (potential(dir * t, p.c) < LEVEL) lo = t; else hi = t; }
    p.S = max(hi, 0.3);
    float ext = 0.5;                                                        // how far the whole set reaches, for the lens
    for (int j = 0; j < 20; ++j) { float2 d = cis(j * 3.14159265 / 20); for (float t = 2.2; t > ext; t -= 0.04) if (potential(d * t, p.c) < LEVEL) { ext = t; break; } }
    p.delta = ext; o[i] = p;
}

struct Hit { float f1, f2; float2 g1, g2; int n; float pot, dist; };
// Iterates z^2+c for the two visits closest to the trap (f1, f2, the first at n), with the derivatives along both screen axes, so every
// line and slope below is known in pixels. field: also the potential outside the set and the distance to it.
// The derivatives cost more than the orbit and count only at those visits, so the orbit runs alone first and once more up to the later one.
inline Hit iterate(float2 z, float2 zx, float2 zy, float2 c, float2 cx, float2 trap, int N, bool field) {
    Hit h; h.pot = 0; h.dist = 1e3; h.g1 = h.g2 = 0;
    float F1 = 1e9, F2 = 1e9, k = 1, m = 0; int n1 = 0, n2 = -1, last = 0; float2 w = z; bool out = false;
    for (int n = 0; n < N && !out; ++n) {
        float2 d = w - trap; float late = 1 + 0.018 * n, F = length(d) * late;   // later visits count as farther: near a fixed point the orbit almost stands still, and ties there would flicker
        if (F < F1) { F2 = F1; n2 = n > 0 ? n1 : -1; F1 = F; n1 = n; } else if (F < F2) { F2 = F; n2 = n; }
        w = cmul(w, w) + c; k *= 0.5; m = dot(w, w); out = m > 400; last = n + 1;
    }
    h.n = n1; h.f1 = F1; h.f2 = F2;
    bool rim = field && out; if (!rim) last = max(n1, n2);
    for (int n = 0; n <= last; ++n) {
        if (n == n1 || n == n2) {
            float2 d = z - trap; float late = 1 + 0.018 * n; float2 g = float2(dot(d, zx), dot(d, zy)) / max(length(d), 1e-6) * late;
            if (n == n1) h.g1 = g; else h.g2 = g;
        }
        if (n == last) break;
        zx = 2 * cmul(z, zx) + cx; zy = 2 * cmul(z, zy); z = cmul(z, z) + c;
    }
    if (rim) { float a = sqrt(m), l = log(a); h.pot = l * k; h.dist = a * l / max(length(float2(dot(z, zx), dot(z, zy)) / a), 1e-9); }
    return h;
}
inline Col colAt(const device Col* p, float x) {
    float f = clamp(x * NC - 0.5, 0.0, NC - 1.001); int i = int(f); f -= i; Col a = p[i]; const device Col& b = p[i + 1];
    a.c = mix(a.c, b.c, f); a.phi = mix(a.phi, b.phi, f); a.S = mix(a.S, b.S, f); a.env = mix(a.env, b.env, f); a.band = mix(a.band, b.band, f); a.onset = mix(a.onset, b.onset, f); a.delta = mix(a.delta, b.delta, f); return a;
}
struct Look { float3 garnet, jade, ivory, gold, bg, ink; };
inline float3 turn(float3 c, float a) { float3 k = float3(0.57735); return max(c * cos(a) + cross(k, c) * sin(a) + k * dot(k, c) * (1 - cos(a)), 0.002); }
inline Look looks(constant U& u, float key, float bright) {
    Look k; float d = u.dark; k.bg = d > 0.5 ? bgCol(u) : float3(0.88, 0.85, 0.79);
    k.garnet = d > 0.5 ? float3(0.175, 0.006, 0.030) : float3(0.42, 0.020, 0.050);
    k.jade = d > 0.5 ? float3(0.004, 0.135, 0.158) : float3(0.010, 0.22, 0.24);
    k.ivory = d > 0.5 ? float3(0.46, 0.37, 0.28) : float3(0.88, 0.72, 0.48);
    // The track's mean key and brightness fire their own pair: plum to rust, emerald to ultramarine
    k.garnet = turn(k.garnet, 0.26 * cos(key) - 0.24 + 1.5 * bright); k.jade = turn(k.jade, 0.36 * sin(key) + 0.22 + 3.5 * bright);
    k.gold = float3(1.0, 0.62, 0.22); k.ink = d > 0.5 ? float3(0.62, 0.68, 0.76) : float3(0.05, 0.045, 0.06); return k;
}
inline float line(float d, float w) { return saturate(w * 0.5 + 0.5 - d); }
// Fired enamel between gold wires. L: towards the light; lit: its strength
inline float3 enamel(Hit h, float4 band, float glow, Look k, float3 L, float lit, float scale, float fade, float pulse) {
    float g1 = max(length(h.g1), 1e-6), r = h.f1 / g1;                      // px from the eye
    float edge = (h.f2 - h.f1) / max(length(h.g2 - h.g1), 1e-6);            // px from the wire
    float size = r + edge, fine = smoothstep(1.2, 6.0, size / fade);
    float t = saturate(h.f1 / max(h.f2, 1e-6));                             // 0 eye, 1 wire
    float3 share = band.xyz / max(band.x + band.y + band.z, 1e-3);
    float v = depthOf(h.n);
    float3 col = mix(k.garnet, k.jade, smoothstep(-0.10, 0.10, v - share.x * 0.80));
    col = mix(col, k.ivory, smoothstep(-0.10, 0.10, v - share.x * 0.80 - share.y * 1.68));
    float pearl = smoothstep(-0.10, 0.10, v - share.x * 0.80 - share.y * 1.68);
    // nacre: thin layers, so the tint turns with the slope and the depth
    float3 film = 0.5 + 0.5 * cos(6.2831853 * (t * 0.9 + h.n * 0.13 + float3(0.0, 0.36, 0.62)));
    col *= mix(float3(1), 0.30 + 1.35 * film, 0.8 * pearl * fine);
    col *= mix(1.0, 0.42, smoothstep(0.35, 1.0, t) * (0.4 + 0.6 * fine));     // the glass is thicker, so darker, along the wires
    float3 macro = mix(k.garnet, k.jade, smoothstep(0.35, 0.75, share.y + share.z)) * 0.75;
    col = mix(macro, col, 0.12 + 0.88 * fine);                                // unresolved filigree settles to dark glass, so the gold hairlines carry it
    float2 dir = h.g1 / g1; float slope = t * t * 1.1;
    float3 nrm = normalize(float3(dir * slope, 1));
    float dif = saturate(dot(nrm, L)); float3 H = normalize(L + float3(0, 0, 1));
    float nh = saturate(dot(nrm, H)), sp = pow(nh, 260.0) + 0.10 * pow(nh, 40.0);
    float3 e = col * (0.14 + 2.0 * dif * dif * dif * lit) + col * (1 - t) * (1 - t) * (0.5 + 5.0 * glow) * lit;                     // light inside the glass, driven by the cell's own band
    e += float3(1, 0.93, 0.8) * sp * (0.5 + 0.9 * lit) * fine;
    float wire = line(edge, mix(0.55, 1.25, smoothstep(4.0, 26.0, size / scale)) * scale);   // big cells get the heavy wire, filigree a hairline
    float3 au = k.gold * (0.18 + 1.0 * lit * pow(saturate(dot(normalize(float3(-dir * 0.9, 1)), L)), 3.0));
    au += k.gold * pulse * 1.5; e += k.gold * pulse * 0.16 * exp(-edge / (3.0 * scale)) * fine;   // the wires conduct the kick, the glass next to them catches it
    e = mix(e, au, wire * mix(0.24, 1.0, fine));
    return e;
}
// The same cut of the set as copperplate: only wires and the skin, as lines of constant width
inline float engraving(Hit h, float3 L, float sc, float fade, float dens) {
    float edge = (h.f2 - h.f1) / max(length(h.g2 - h.g1), 1e-6);
    float size = h.f1 / max(length(h.g1), 1e-6) + edge, fine = smoothstep(1.5, 8.0, size / fade);
    float lines = line(edge, mix(0.45, 0.95, smoothstep(5.0, 30.0, size / sc)) * sc) * mix(0.06 + 0.16 * dens, 0.95, fine);
    float t = saturate(h.f1 / max(h.f2, 1e-6)); float3 n = normalize(float3(h.g1 / max(length(h.g1), 1e-6) * t * t * 1.4, 1));
    float d = saturate(dot(n, L)); return max(lines, (0.05 + 0.16 * d * d * d) * dens * fine);
}
fragment float4 image(VOut in [[stage_in]], constant U& u [[buffer(0)]], texture2d<float> track [[texture(0)]],
                      const device State& s [[buffer(8)]], const device Col* path [[buffer(9)]], const device float* glow [[buffer(10)]], constant float4* feat [[buffer(4)]]) {
    Look k = looks(u, s.misc.w, s.pal.x); float2 px = in.position.xy; float cur = u.pos * u.w, H = u.h * 0.5, ptH = u.h / u.scale, sc = u.scale * clamp(ptH / 130, 0.62, 1.0);
    float small = 1 - smoothstep(60.0, 120.0, ptH), fade = sc * (1 + 1.1 * small);   // a low strip drops fine cells earlier
    int N = int(u.p5);
    float2 trap = 0.2 * u.p4 * float2(cos(s.flow.x), sin(s.flow.y * 0.7));
    float R = min(u.p3 * u.scale, H * 0.86), rl = length(float2(px.x - cur, px.y - H));
    float inLens = saturate(R - rl + 0.5);
    float x = px.x / u.w, dx = 1 / u.w;
    // Where this pixel looks: straight down its own column, or face-on through the lens
    Col a, l, r; float q[2], kq[2]; float2 cx; float px1; float env = 0; int ch = px.y < H ? 0 : 1;
    float lx = 0, lq = 0, slope = 0;
    if (inLens > 0) {
        float m = saturate(u.sinceSeek / 0.45); m = m * m * m * (m * (m * 6 - 15) + 10);
        a = colAt(path, mix(u.seekFrom, u.pos, m));
        float2 out = a.c / max(length(a.c), 0.1);
        a.c += out * 0.005 * (s.flow.w - 0.3 * s.flow.z) + float2(-out.y, out.x) * 0.008 * s.flow.z * sin(s.flow.y);
        lq = a.delta / (R * (0.80 + 0.07 * s.live.x)); lx = px.x - cur; cx = 0; px1 = 0; q[0] = lq; kq[0] = 0;
    } else {
        a = colAt(path, x); l = colAt(path, x - dx * 1.5); r = colAt(path, x + dx * 1.5);
        env = a.env[ch] * H; cx = (r.c - l.c) / 3; px1 = (r.phi - l.phi) / 3;
        slope = (r.env[ch] - l.env[ch]) * H / 3;
        float w = 0.5 * smoothstep(0.0, 0.6, abs(H - px.y) / env); float2 ww = ch == 0 ? float2(0.5 + w, 0.5 - w) : float2(0.5 - w, 0.5 + w);  // both channels meet at the centre line without a seam
        q[0] = dot(a.S / a.env, ww) / H; kq[0] = dot(r.S / r.env - l.S / l.env, ww) / H / 3 / q[0];
    }
    float yy = H - px.y, ay = abs(yy);
    float run = saturate(u.sinceSeek / 0.4);
    float front = mix(u.seekFrom, u.pos, smoothstep(0.0, 0.4, u.sinceSeek)) * u.w;
    float played = inLens > 0 ? saturate(cur - px.x + 0.5) : saturate(front - sign(u.pos - u.seekFrom) * (1 - run) * 60 * sc * saturate(ay / max(env, 1.0)) - px.x + 0.5);
    // Every kick leaves the slit as a pulse of light and runs out along the body: a delay line read straight from the fine features
    float away = max(abs(px.x - cur) - R * inLens - (inLens > 0 ? 0 : R), 0.0), ft = clamp((u.t - away / (u.w * 0.27)) * u.fineRate, 0.0, u.fineCount - 1.01);
    float4 ff = mix(feat[int(ft)], feat[int(ft) + 1], fract(ft));
    float pulse = s.misc.y * smoothstep(0.25, 0.85, ff.x) * (0.55 + ff.w) * exp(-away / (u.w * 0.27));
    float lit = 0.50 + 0.80 * exp(-abs(px.x - cur) / (u.w * 0.10)) + 2.4 * pulse * (inLens > 0 ? 0.35 : 1.0);
    float3 L = normalize(float3(inLens > 0 ? -0.5 : clamp((cur - px.x) / (u.w * 0.05), -0.9, 0.9), 0.55, 0.8));
    float live = inLens > 0 ? 1.0 : exp(-abs(px.x - cur) / (u.w * 0.16)) * 0.9 + 0.1;
    float md = (px.x - u.mouseX) / (46 * sc), near = u.hover * exp(-md * md);
    float3 col = 0; float inside = 0;
    const float2 off[4] = { float2(-0.125, -0.375), float2(0.375, -0.125), float2(-0.375, 0.125), float2(0.125, 0.375) };
    for (int i = 0; i < 4; ++i) {
        float2 o = off[i]; float y = yy - o.y; float2 dir = cis(a.phi + px1 * o.x), z, zx, zy;
        float over = (abs(y) - env - slope * o.x) / sqrt(1 + slope * slope);
        if (inLens <= 0 && over > 0.4 * sc + 0.5) { col += k.bg * 0.25; continue; }   // outside the body: nothing to iterate
        if (inLens > 0) { z = cmul(dir, float2(y, lx + o.x) * lq); zx = cmul(dir, float2(0, lq)); zy = -dir * lq; }
        else { z = dir * y * q[0] * (1 + kq[0] * o.x); zx = cmul(z, float2(kq[0], px1)); zy = -dir * q[0]; }
        Hit h = iterate(z, zx, zy, a.c + cx * o.x, cx, trap, N, inLens > 0);
        float body = inLens > 0 ? (h.pot < LEVEL ? 1 : 0) : saturate(0.5 - over);
        float skin = inLens > 0 ? line(abs(h.pot - LEVEL) * h.dist / max(h.pot, 1e-6), 1.1 * sc) : line(abs(over), 0.8 * sc);
        float ring = 0; inside += body * 0.25;
        if (inLens > 0 && body < 0.5) {   // the field around the set, one contour per halving of the potential's half octave
            float g = log2(max(h.pot, 1e-6) / LEVEL) * 2, f = abs(g - round(g)) * h.dist * 0.3466;
            ring = line(f, 0.5 * sc) * 0.26 * exp(-g * 0.22);
        }
        float bright = mix(0.62, 0.95, inLens) + 0.5 * near + 0.8 * pulse * (1 - inLens) + (1 - u.dark) * (0.55 + 0.35 * small);
        float3 un = 0, p = 0;                                                 // only the front's own columns show both
        if (played < 1) {
            float cover = saturate(max(max(engraving(h, L, sc, fade, u.p6) * body, skin), ring) * bright);
            un = mix(k.bg, k.ink, u.dark > 0.5 ? cover : pow(cover, 0.72));
        }
        if (played > 0) {
            p = mix(mix(k.bg, k.gold, ring * 0.6), enamel(h, a.band, glow[h.n] * live, k, L, lit, sc, fade, inLens > 0 ? 0.0 : pulse), body);
            p = mix(p, k.gold * (lit + 1.2 * pulse * (1 - inLens)), skin);
        }
        col += mix(un, p, played) * 0.25;
    }
    if (inLens <= 0) {
        float fur = step(env, ay) * saturate(a.peak[ch] * H - ay + 0.5) * 0.45;
        col = mix(col, played > 0.5 ? k.gold * mix(0.45, 0.8 * lit, u.dark) : k.ink * 0.7, fur * (1.6 - 0.6 * u.dark));
    }
    else {   // the strip's own outline goes on through the glass, so the lens hides no loudness: a ghost of the body behind the glass, a hairline across the set
        Col e0 = colAt(path, x - dx), e1 = colAt(path, x + dx); float ea = (e0.env[ch] + e1.env[ch]) * 0.5 * H, es = (e1.env[ch] - e0.env[ch]) * 0.5 * H;
        float d = abs(ay - ea) / sqrt(1 + es * es);
        float in = saturate(ea - ay + 0.5), glass = 1 - inside; float3 tone = mix(k.ink, k.gold, played);
        col = mix(col, mix(k.ink, k.garnet * mix(1.0, 0.55, u.dark), played), glass * in * mix(0.07, mix(0.30, 0.55, u.dark), played)); col = mix(col, tone, line(d, 0.9 * sc) * mix(0.30, 0.85, glass));
    }
    // Lens: a brass ring with a lit edge, a shadow on the strip, a darker glass towards the rim
    if (inLens > 0) { float e = rl / R; col *= 1 - 0.45 * smoothstep(0.80, 1.0, e); }
    else col *= 1 - mix(0.35, 0.8, u.dark) * exp(-max(rl - R, 0.0) / (7 * sc));
    float rim = line(abs(rl - R), 1.8 * sc); float2 rn = (px - float2(cur, H)) / max(rl, 1.0);
    col = mix(col, k.gold * (0.22 + 1.1 * pow(saturate(dot(rn, normalize(float2(-0.6, -0.8)))), 3.0) + 0.35 * pow(saturate(dot(rn, normalize(float2(0.6, 0.8)))), 6.0)), rim);
    col = mix(col, k.ink, u.hover * 0.7 * line(abs(px.x - u.mouseX), 0.75 * sc));
    col = mix(col, u.dark > 0.5 ? float3(1.7, 1.6, 1.4) : float3(0.75, 0.05, 0.02), line(abs(px.x - cur), 1.4 * sc));
    return float4(col, 1);
}
