// Basilica. A temple grown from Mandelbulbs, marched once into textures (bake) and lit every frame.
// Rays have no x component: a pixel's x is its time, perspective is in y and z only.
struct State { uint sig; float stage, norm, normR, perFrame, spp, a, b; };
struct Cell { float x0, x1, xc, dome; float wide, bay, power, seed; float tw0, tw1, phP, rose; };
// a bay of the temple: a dome in its middle, half a tower at each end. Lengths but x0..xc in units of the local height
constant float PI = M_PI_F;

kernel void control(constant U& u [[buffer(0)]], device State& s [[buffer(8)]], texture2d<float> track [[texture(0)]]) {
    const float key[6] = { u.w, u.h, u.scale, u.dur, u.p0, u.p1 }; uint sig = 17;
    for (int i = 0; i < 6; ++i) sig = hashu(sig ^ as_type<uint>(key[i])) + uint(i);
    for (uint i = 0; i < 8; ++i) sig = hashu(sig ^ as_type<uint>(track.read(uint2(211 + 499 * i, 0)).z));
    sig |= 1u;
    if (sig == s.sig) { s.stage = min(s.stage + 1, 1e5); return; }
    s.sig = sig; s.stage = 0;
    uint hp[64], hr[64]; for (int k = 0; k < 64; ++k) { hp[k] = 0; hr[k] = 0; }
    uint n = 0;
    for (uint x = 0; x < 4096; x += 2) {
        float4 l = track.read(uint2(x, 0)), r = track.read(uint2(x, 1));
        float m = max(max(-l.x, l.y), max(-r.x, r.y)), q = max(l.z, r.z);
        if (m > 0.004) { hp[clamp(int(m * 63), 0, 63)]++; hr[clamp(int(q * 126), 0, 63)]++; n++; }
    }
    uint c = 0; int k = 0; for (; k < 63; ++k) { c += hp[k]; if (c * 100 >= n * 95) break; }
    s.norm = 1 / max(0.10, (k + 1) / 63.0);
    c = 0; k = 0; for (; k < 63; ++k) { c += hr[k]; if (c * 100 >= n * 95) break; }
    s.normR = 1 / max(0.03, (k + 1) / 126.0);
    float px = u.w * u.h; s.spp = px <= 1.9e6 ? 4 : 1; s.a = s.b = 0;
    s.perFrame = clamp(ceil(ceil(u.w / 16) * ceil(u.h / 16) / 57), 32.0, 512.0);        // blocks a frame: done in 57 frames up to 7.4 M pixels
}
inline float strip(constant U& u) { return min(u.h, 0.35 * u.w); }      // the size of things: the strip's height, less on a tall panel
inline float reach(constant U& u) { return min(u.h * 0.445, u.w * 0.5); }   // pixels from the axis to a normal peak
inline float soft1(float v) { return v < 0.85 ? v : 0.85 + 0.23 * (1 - exp(-(v - 0.85) / 0.23)); }
// raw: exact peak up (L), down (R); body up, down. Pixels
kernel void rawPass(constant U& u [[buffer(0)]], const device State& s [[buffer(8)]], device float4* o [[buffer(9)]],
                    texture2d<float> track [[texture(0)]], uint i [[thread_position_in_grid]]) {
    if (s.stage > 0.5) return;
    float4 l = track.read(uint2(i, 0)), r = track.read(uint2(i, 1));
    float2 pk = float2(max(-l.x, l.y), max(-r.x, r.y)) * s.norm, rm = float2(l.z, r.z) * s.normR;
    pk = float2(soft1(pk.x), soft1(pk.y)); rm = min(float2(soft1(rm.x), soft1(rm.y)), pk);
    o[i] = float4(pk, mix(pk, min(rm * 1.25, pk), 0.35) * 1.12) * reach(u);
}
kernel void smoothPass(constant U& u [[buffer(0)]], const device State& s [[buffer(8)]], const device float4* raw [[buffer(9)]],
                       device float4* o [[buffer(10)]], device float4* mood [[buffer(11)]], texture2d<float> track [[texture(0)]], uint i [[thread_position_in_grid]]) {
    if (s.stage > 0.5) return;
    float sg = clamp(0.06 * strip(u) / u.w * 4096, 1.5, 90.0); int R = min(int(sg * 2.6), 230);
    float4 a = 0; float w = 0; 
    for (int k = -R; k <= R; ++k) { float g = exp(-0.5 * k * k / (sg * sg)); float4 v = raw[clamp(int(i) + k, 0, 4095)]; a += g * v * v; w += g; }
    float4 m = 0; float mw = 0; float ms = clamp(0.7 * strip(u) / u.w * 4096, 8.0, 400.0); for (int k = -40; k <= 40; ++k) { float t = k / 16.0, g = exp(-0.5 * t * t); uint c = uint(clamp(int(i) + int(t * ms), 0, 4095)); m += g * float4(track.read(uint2(c, 4)).xyz, track.read(uint2(c, 5)).x); mw += g; }
    mood[i] = m / mw;
    a = sqrt(a / w); float fl = max(strip(u) * 0.022, 1.6 * u.scale);
    o[i] = float4(max(a.zw, fl), a.xy);
}
inline float4 look(const device float4* t, float x) { float f = clamp(x * 4096 - 0.5, 0.0, 4094.99); int i = int(f); return mix(t[i], t[i + 1], f - i); }

kernel void survey(constant U& u [[buffer(0)]], const device State& s [[buffer(8)]], const device float4* prof [[buffer(9)]],
                   device Cell* cells [[buffer(10)]], device uint* cidx [[buffer(11)]]) {
    if (s.stage > 0.5) return;
    float x = 0; uint n = 0;
    for (; n < 2047 && x < u.w; ++n) {
        Cell c; float4 e = look(prof, x / u.w); float s0 = 0.5 * (e.x + e.y); for (int i = 1; i <= 8; ++i) { float4 v = look(prof, min((x + i * 0.13 * strip(u)) / u.w, 1.0)); s0 = max(s0, 0.5 * (v.x + v.y) * (1.1 - 0.05 * i)); } s0 = min(s0, 0.5 * strip(u));
        float h = hash1(n * 7u + 11u), h2 = hash1(n * 13u + 5u);
        float w = max(mix(1.9, 3.3, h) * u.p1 * s0, u.w / 1200);
        // the bay ends at the quietest place near its nominal end, and its dome stands on the loudest place between
        float lo = 1e9, end = x + w; for (int i = -12; i <= 12; ++i) { float t = i / 12.0 * 0.35, at = x + w * (1 + t); float4 v = look(prof, min(at / u.w, 1.0)); float m = (v.x + v.y) * (1 + 0.15 * abs(t)); if (m < lo) { lo = m; end = at; } }
        w = end - x; float hi = -1, top = x + 0.5 * w; for (int i = -10; i <= 10; ++i) { float t = i / 10.0 * 0.2, at = x + w * (0.5 + t); float4 v = look(prof, min(at / u.w, 1.0)); float m = (v.x + v.y) * (1 - 0.25 * abs(t)); if (m > hi) { hi = m; top = at; } }
        float4 e0 = look(prof, x / u.w), e1 = look(prof, min(end / u.w, 1.0)); e = look(prof, min(top / u.w, 1.0)); float rise = 1 - 0.5 * (e0.x + e0.y + e1.x + e1.y) / max(e.x + e.y, 1e-3);
        c.x0 = x; c.x1 = end; c.xc = top; c.seed = h2; float s1 = max(min(0.5 * (e.x + e.y), 0.5 * strip(u)), 1.0), hw = min(top - x, end - top) / s1;
        c.dome = mix(0.72, 1.0, smoothstep(0.02, 0.40, rise)); c.wide = clamp(hw * 0.95 / c.dome, 0.25, 1.35); c.bay = 0.42 * u.p1;
        c.phP = hash1(n * 53u + 7u) * 2 * PI; c.tw0 = 0.16 + 0.10 * hash1(n * 17u + 1u); c.tw1 = 0.16 + 0.10 * hash1(n * 17u + 18u); bool tiny = strip(u) < 50 * u.scale; c.rose = hash1(n * 41u + 9u) < (tiny ? 0.22 : 0.45) && c.wide > 0.62 ? 1 : 0; float pw = hash1(n * 31u + 3u); c.power = c.rose > 0.5 ? 5 + floor(3.99 * pw) : 7 + floor(2.99 * pw); if (c.rose > 0.5) c.wide = min(c.wide, 1.05);
        cells[n] = c; x += w;
    }
    for (uint i = n; i < 2048; ++i) cells[i] = cells[max(n, 1u) - 1];
    uint k = 0; for (uint i = 0; i < 4096; ++i) { float px = float(i) / 4096 * u.w; for (int g = 0; g < 64 && k + 1 < n && cells[k].x1 <= px; ++g) ++k; cidx[i] = k; }
}
inline float angle(float y, float x) { return atan2(y, abs(x) < 1e-6 ? 1e-6 : x); }
struct Orb { float win, a, b; };   // window 0..1, orbit trap, random number of the window
// Distance to a Mandelbulb of outer radius about 1. px: pixel size in its units
inline float bulb(float3 c, float P, float phT, float phP, int it, float px, thread Orb& o, bool want) {
    float3 z = c; float dr = 1, r = length(z), tr = 1e3; o.win = 0; bool got = false;
    for (int i = 0; i < it; ++i) {
        r = max(length(z), 1e-4); if (r > 2) break;
        float th = acos(clamp(z.y / r, -1.0, 1.0)), ph = angle(z.z, z.x), rp = pow(r, P - 1);
        dr = min(rp * P * dr + 1, 1e8); th = th * P + phT; ph = ph * P + phP;
        if (want) { if (!got && dr * px > 0.12) { got = true; float2 g = float2(cos(ph), cos(th)); o.win = smoothstep(0.2, 0.7, g.x) * smoothstep(0.2, 0.7, g.y); } }
        float s = sin(th); z = rp * r * float3(s * cos(ph), cos(th), s * sin(ph)) + c;
        tr = min(tr, dot(z, z));
    }
    r = max(length(z), 1e-4); o.a = tr;
    return r <= 1.0 ? -0.06 : 0.5 * log(r) * r / dr;
}
constant float3 MOON = float3(0.50, 0.66, -0.56);      // towards the moon
struct Site { float eU, eD, s; Cell c; float pxl; int it; float st, cut; float2 rot; };
inline float3 rotX(float3 p, float a) { float c = cos(a), s = sin(a); return float3(p.x, c * p.y - s * p.z, s * p.y + c * p.z); }
// Terraces: height is held through a storey and catches up at its cornice, so lobes become walls and ledges
inline float terrace(float y, float st, float k) { float a = abs(y) / st, i = floor(a), f = a - i; return sign(y) * st * (i + mix(f, smoothstep(0.72, 1.0, f), saturate(k))); }
inline float arch(float h, float f, float r) {      // h: across the bay -0.5..0.5, f: up the storey 0..1. A round-headed opening
    float y = f - 0.44; float d = y > 0 ? length(float2(h, y * 0.8)) - r : max(abs(h) - r, 0.12 - f); return smoothstep(0.08, -0.06, d);
}
inline float storey(float y, float st) { return fract(y / st); }
inline float temple(thread const Site& S, float3 p, thread Orb& o, bool want) {      // p in pixels: x absolute, y up from the axis, z away
    float ey = p.y > 0 ? S.eU : S.eD, lx = (p.x - S.c.xc) / S.s; float3 q = float3(lx, p.y / ey, p.z / S.s); float mn = min(min(S.eU, S.eD), S.s);
    float st = S.st, sy = st * min(1.0, S.s / ey); Orb t; float k, d, w;
    // nave: bulbs with their pole along x, mirrored so that they grow into one another. Tall lancets
    float bay = S.c.bay, nx = (fract(lx / (2 * bay) + 0.25) - 0.5) * 2 * bay; nx = abs(nx) - 0.5 * bay;
    k = 1.14 / 0.62; d = bulb(float3(terrace(q.y, 2 * sy, 0.8 * S.cut), nx * 1.2, q.z) * k, 8, 0, 0, S.it, S.pxl * k, o, want) / k * mn;
    w = arch(fract(lx / (0.62 * st)) - 0.5, storey(q.y, 2 * sy), 0.25);
    // dome in the middle of the bay: pole up, with galleries on every third storey, or a rose, its pole towards the viewer
    float hc = floor(lx / (0.62 * st)), dr = S.c.dome; k = 1.14 / dr; bool rose = S.c.rose > 0.5;
    if (max(length(q.yz * float2(0.95, 0.92)), abs(lx) / S.c.wide) * 1.0 - 1.12 * dr < d / mn) {
    float3 dq = float3(lx / S.c.wide, rose ? q.y : terrace(q.y, sy, 0.85 * S.cut), q.z * 0.92) * k;
    float b = bulb(rose ? dq.xzy : float3(S.rot.x * dq.x - S.rot.y * dq.z, dq.y, S.rot.y * dq.x + S.rot.x * dq.z), S.c.power, 0, rose && S.c.phP > PI ? PI : 0, S.it, S.pxl * k, t, want) / k * mn * min(S.c.wide, 1.0);
    if (b < d) { d = b; o = t; w = 0;
        if (rose) { float rh = length(dq.xy) / k, ring = floor(rh / (1.6 * st)), a = angle(dq.x, dq.y) / (2 * PI) * (S.c.power - 1) * max(ring, 1.0); hc = floor(a) + 31 * ring;
            if (ring > 0.5) w = arch(fract(a) - 0.5, fract(rh / (1.6 * st)), 0.15); else { w = smoothstep(0.9, 0.6, rh / st); hc = -1; } }
        else { float fl = floor(q.y / sy), a = angle(dq.x, -q.z) * round(dr / (0.86 * st)); hc = floor(a); float at = fract(a) - 0.5; if (fract((fl + 0.5) / 3) < 0.67) w = arch(at, storey(q.y, sy), 0.27); d -= 0.06 * S.cut * st * mn * smoothstep(0.36, 0.46, abs(at)); } } }
    // towers where two bays meet
    float tx = lx > 0 ? (S.c.x1 - p.x) / S.s : (p.x - S.c.x0) / S.s, tw = lx > 0 ? S.c.tw1 : S.c.tw0; k = 1.08; float b = 1e6;
    if (max(tx, abs(q.z)) - 1.2 * tw < d / mn) b = bulb(float3(tx / tw, terrace(q.y, 1.5 * sy, 0.7 * S.cut), q.z / tw) * k, 6, 0, 0, S.it, S.pxl * k / tw, t, want) / k * mn * tw;
    if (b < d) { d = b; o = t; float a = angle(tx, -q.z) * round(max(tw / (0.7 * st), 1.0)); hc = floor(a) + 17; w = arch(fract(a) - 0.5, storey(q.y, 1.5 * sy), 0.24); }
    o.win = w; if (want) o.b = hc == -1 && w > 0 ? 1 : hash1(float2(hc, floor(q.y / sy * 0.5) + S.c.seed * 64)); d += w * 0.22 * S.cut * min(st, 0.16) * mn;
    // a solid core behind the openings: the light in the played part, the dark in the unplayed
    float core = (length(q.yz) - (0.40 + 0.5 * saturate(st - 0.12))) * mn; if (core < d) { d = core; o.win = 1; o.a = 0.5; }
    return d;
}
inline Site siteAt(constant U& u, const device float4* prof, const device Cell* cells, const device uint* cidx, float x) {
    Site S; float4 e = look(prof, x / u.w); S.eU = e.x; S.eD = e.y; S.s = min(0.5 * (e.x + e.y), 0.5 * strip(u));
    uint k = min(cidx[clamp(int(x / u.w * 4096), 0, 4095)], 2046u); if (x >= cells[k].x1) k++; if (k < 2046 && x >= cells[k].x1) k++;
    S.c = cells[k]; S.pxl = 1.12 / S.s; S.it = clamp(int(3.0 + log(max(S.s, 1.0)) / log(8.0)), 2, 7); S.cut = u.p0 * 2; S.st = clamp(5.0 * u.scale / S.s, 0.095, 0.34); S.rot = float2(cos(S.c.phP), sin(S.c.phP)); return S;
}
inline float2 oct(float3 n) { n /= max(abs(n.x) + abs(n.y) + abs(n.z), 1e-5); return n.z <= 0 ? n.xy : (1 - abs(n.yx)) * select(float2(-1), float2(1), n.xy >= 0); }
inline float3 unoct(float2 e) { float3 n = float3(e, -(1 - abs(e.x) - abs(e.y))); if (n.z > 0) n.xy = (1 - abs(e.yx)) * select(float2(-1), float2(1), e >= 0); return n / max(length(n), 1e-5); }

// Pinnacles. pins: for every 6.5 pt of the track the place and height of its exact peak, L then R. Height negative: no pinnacle there, only the thread
inline float pinW(constant U& u) { return max(6.5 * u.scale, u.w / 2040); }
inline float2 peakIn(constant U& u, const device float4* raw, int k, bool up) {
    float sw = pinW(u); int a = clamp(int(k * sw / u.w * 4096), 0, 4095), b = clamp(int((k + 1) * sw / u.w * 4096), a, min(a + 96, 4095)), at = a; float H = 0;
    for (int i = a; i <= b; ++i) { float v = up ? raw[i].x : raw[i].y; if (v > H) { H = v; at = i; } } return float2(clamp((at + 0.5) / 4096 * u.w, (k + 0.1) * sw, (k + 0.9) * sw), H);
}
kernel void pinsPass(constant U& u [[buffer(0)]], const device State& s [[buffer(8)]], const device float4* raw [[buffer(9)]], const device float4* prof [[buffer(10)]], device float4* o [[buffer(11)]], uint i [[thread_position_in_grid]]) {
    if (s.stage > 0.5) return;
    float4 v; for (int c = 0; c < 2; ++c) { bool up = c == 0; float2 p = peakIn(u, raw, int(i), up); float l = i > 0 ? peakIn(u, raw, int(i) - 1, up).y : 0, r = peakIn(u, raw, int(i) + 1, up).y;
        float4 e = look(prof, p.x / u.w); bool tall = p.y >= l && p.y > r && p.y > 0.62 * (up ? e.x : e.y) + max(0.05 * strip(u), 3 * u.scale); v[2 * c] = p.x; v[2 * c + 1] = tall ? p.y : -p.y; }
    o[i] = v;
}
struct Pin { float cov, lamp; float3 N; };
inline Pin pinnacle(constant U& u, const device float4* pins, const device float4* prof, float x, float yp) {
    Pin P; P.cov = 0; P.lamp = 0; P.N = float3(0, 0, -1); float sw = pinW(u), y = abs(yp), S = u.scale; int k = int(x / sw); float2 q[5];
    for (int j = 0; j < 5; ++j) { float4 v = pins[clamp(k + j - 2, 0, 2047)]; q[j] = yp > 0 ? v.xy : v.zw; }
    for (int j = 0; j < 4; ++j) {        // the thread from peak to peak: the exact outline
        float2 a = float2(q[j].x, abs(q[j].y)), b = float2(q[j + 1].x, abs(q[j + 1].y)); float dx = b.x - a.x; if (dx < 0.5 || x < a.x || x > b.x || max(a.y, b.y) < 3 * S || y > max(a.y, b.y) + S || y < min(a.y, b.y) - S) continue;
        if (j < 1 || j > 2) continue;
        // it hangs like a cable: steep at a pinnacle, level in between, through every peak
        float m = (b.y - a.y) / dx, ma = q[j].y > 0 ? 1.9 * min(m, 0.0) + 0.3 * max(m, 0.0) : (b.y - abs(q[j - 1].y)) / max(b.x - q[j - 1].x, 1.0), mb = q[j + 1].y > 0 ? 1.9 * max(m, 0.0) + 0.3 * min(m, 0.0) : (abs(q[j + 2].y) - a.y) / max(q[j + 2].x - a.x, 1.0);
        ma = m > 0 ? clamp(ma, 0.0, 3 * m) : clamp(ma, 3 * m, 0.0); mb = m > 0 ? clamp(mb, 0.0, 3 * m) : clamp(mb, 3 * m, 0.0);       float f = (x - a.x) / dx, g = 1 - f, c = a.y * (1 + 2 * f) * g * g + b.y * f * f * (3 - 2 * f) + dx * f * g * (ma * g - mb * f);
        m = (b.y - a.y) * 6 * f * g / dx + ma * g * (1 - 3 * f) + mb * f * (3 * f - 2); float d = abs(y - c) / sqrt(1 + m * m); P.cov = 0.34 * saturate(0.35 * S + 0.5 - d); P.N = normalize(float3(-m, sign(yp), -1.5));
    }
    float4 e = look(prof, x / u.w); float B = 0.60 * (yp > 0 ? e.x : e.y);
    for (int j = 1; j < 4; ++j) {
        float H = q[j].y, dx = x - q[j].x; if (H < 2 || y > H + 1.5 * S) continue; float t = saturate((H - y) / max(H - B, 1.0)), f = (H - y) / (8 * S), g = fract(f);
        float hw = 0.32 * S + 0.030 * (H - y); hw *= 1 + 0.9 * step(1.0, f) * smoothstep(0.0, 0.12, g) * smoothstep(0.34, 0.12, g); float foot = smoothstep(0.72, 1.0, t); hw = min(hw, 0.22 * sw) + 0.42 * sw * foot * foot;
        float d = dx / hw, c = saturate((hw - abs(dx)) + 0.5) * saturate(H - y + 0.5); if (c > P.cov) { P.cov = c; d = clamp(d, -1.0, 1.0); P.N = normalize(float3(d, 0.15 * sign(yp), -sqrt(max(1 - d * d, 0.05)))); P.lamp = 0; }
        float l = saturate(1.0 * S + 0.5 - length(float2(dx, H - y))); if (l > 0) { P.cov = max(P.cov, l); P.lamp = max(P.lamp, l); }
    }
    return P;
}
struct Hit { bool ok; float z; Orb o; };
inline Hit shoot(constant U& u, thread const Site& S, float x, float yp, int steps) {
    float Dc = 2.4 * u.h; Hit h; h.ok = false; h.z = 0; h.o = {0, 1, 1};
    float R = 1.12 * S.s, z = -R; float e = yp > 0 ? S.eU : S.eD; if (abs(yp) * (1 - R / Dc) > 1.15 * e) return h; { float a = abs(yp) * (1 - R / Dc) / (1.15 * e); z = -R * sqrt(max(1 - a * a, 0.0)) - 1; }
    for (int i = 0; i < steps; ++i) {
        float3 p = float3(x, yp * (1 + z / Dc), z); Orb o; float d = temple(S, p, o, false);
        if (d < 0.35) { h.ok = true; h.z = z; temple(S, p, h.o, true); return h; }
        z += d * 0.55; if (z > R) break;
    }
    return h;
}
inline float shadow(thread const Site& S, float3 p, float3 l, int n) {
    float t = 2, k = 1; Orb o; for (int i = 0; i < n; ++i) { float d = temple(S, p + l * t, o, false); k = min(k, 7 * d / t); if (k < 0.02 || t > 1.6 * S.s) break; t += clamp(d, 1.5, 0.15 * S.s + 2); } return saturate(k);
}
kernel void wipe(const device State& s [[buffer(8)]], texture2d<float, access::write> g [[texture(8)]], uint2 i [[thread_position_in_grid]]) { if (s.stage < 0.5) g.write(float4(0), i); }

kernel void bake(constant U& u [[buffer(0)]], const device State& s [[buffer(8)]], const device float4* prof [[buffer(9)]],
                 const device Cell* cells [[buffer(10)]], const device uint* cidx [[buffer(11)]], const device float4* pins [[buffer(12)]],
                 texture2d<float, access::write> geo [[texture(8)]], texture2d<float, access::write> shade [[texture(9)]], texture2d<float, access::write> mat [[texture(10)]],
                 texture2d<float, access::write> geo0 [[texture(11)]], texture2d<float, access::write> shade0 [[texture(12)]], texture2d<float, access::write> mat0 [[texture(13)]],
                 uint2 id [[thread_position_in_grid]]) {
    uint2 px; float2 c; bool coarse = s.stage < 0.5; int spp = 1;
    if (coarse) { if (id.x >= 512 || id.y >= 256) return; px = uint2(id.x * 2 + (id.y >> 7), id.y & 127); c = (float2(px) + 0.5) / float2(1024, 128) * float2(u.w, u.h); }
    else {
        uint2 blk = id / 16; uint k = blk.y * 32 + blk.x; if (k >= uint(s.perFrame)) return;
        uint nx = (uint(u.w) + 15) / 16, ny = (uint(u.h) + 15) / 16; k += uint(s.stage - 1) * uint(s.perFrame); if (k >= nx * ny) return;
        px = uint2(k / ny, k % ny) * 16 + (id & 15); if (px.x >= uint(u.w) || px.y >= uint(u.h)) return; c = float2(px) + 0.5; spp = int(s.spp);
    }
    const float2 off[4] = { float2(-0.125, -0.375), float2(0.375, -0.125), float2(-0.375, 0.125), float2(0.125, 0.375) };
    // position, normal, occlusion and moon shadow are found for every sample and only then averaged: those behind a silhouette are left out
    float best = 1e6; float3 bp = 0; Orb sum = {0, 0, 0}; float n = 0, np = 0, lamp = 0; Site S; float3 PN = 0; float zs[4]; float3 ns[4]; float2 as[4]; Orb o; float Dc = 2.4 * u.h;
    for (int k = 0; k < spp; ++k) {
        zs[k] = 1e6; float2 q = spp == 1 ? c : c + off[k]; Site T = siteAt(u, prof, cells, cidx, q.x); float yp = 0.5 * u.h - q.y;
        Hit h = shoot(u, T, q.x, yp, coarse ? 48 : 96); if (!h.ok) { Pin P = pinnacle(u, pins, prof, q.x, yp); np += P.cov; PN += P.N * P.cov; lamp += P.lamp; continue; }
        n += 1; sum.win += h.o.win; sum.a += h.o.a; sum.b += h.o.b;
        float3 p = float3(q.x, yp * (1 + h.z / Dc), h.z), N = 0; const float3 tt[4] = { float3(1, -1, -1), float3(-1, -1, 1), float3(-1, 1, -1), float3(1, 1, 1) };
        for (int j = 0; j < 4; ++j) N += tt[j] * temple(T, p + tt[j] * 0.8, o, false);
        float nl = length(N); N = nl > 1e-6 ? N / nl : float3(0, 0, -1); Site F = T; F.it = max(T.it - 1, 2);
        float ao = 0, wt = 1; for (int j = 1; j <= 4; ++j) { float hr = 0.018 * T.s * j * j + j; ao += wt * max(hr - temple(F, p + N * hr, o, false), 0.0) / hr; wt *= 0.8; }
        zs[k] = h.z; ns[k] = N; as[k] = float2(saturate(1 - ao / 2.95), dot(N, MOON) > 0 ? shadow(F, p + N * 1.5, MOON, 16) : 0);
        if (h.z < best) { best = h.z; bp = p; S = F; }
    }
    float4 g = float4(0, 0, 8, 0), sh = 0, m = 0;
    if (n > 0) {
        float3 N = 0; float2 av = 0; float w = 0; for (int k = 0; k < spp; ++k) if (zs[k] < best + 0.12 * S.s + 3) { N += ns[k]; av += as[k] * float2(1, max(dot(ns[k], MOON), 0.0)); w += 1; }
        float nl = length(N); N = nl > 1e-4 ? N / nl : float3(0, 0, -1); av /= w; float3 p1 = bp + N * 1.5;
        sh = coarse ? float4(av, 0.6, 0.6) : float4(av, shadow(S, p1, normalize(float3(-1, 0.1, -0.5)), 12), shadow(S, p1, normalize(float3(1, 0.1, -0.5)), 12));       // y: moonlight received, its angle included
        g = float4(oct(N), 8 + best / u.h, length(float2(bp.y / (bp.y > 0 ? S.eU : S.eD), bp.z / S.s)));
        m = float4(sum.win, sum.a, sum.b, 0) / n; m.w = (n + np) / spp;
    } else if (np > 0) { float3 N = PN / max(length(PN), 1e-3); g = float4(oct(N), 8, 1.5); sh = float4(1, max(dot(N, MOON), 0.0), 1, 1); m = float4(lamp / np, 0.5, 1, np / spp); }     // distance 1.5 marks a pinnacle
    if (coarse) { geo0.write(g, px); shade0.write(sh, px); mat0.write(saturate(m), px); }
    else { geo.write(g, px); shade.write(sh, px); mat.write(saturate(m), px); }
}

// ---------------------------------------------------------------- light, every frame
struct Live { float play, bass, eU, eD, phase, lit; float2 key; };
kernel void pulsePass(constant U& u [[buffer(0)]], device Live& L [[buffer(8)]], const device float4* prof [[buffer(9)]], const device float4* mood [[buffer(10)]], texture2d<float> track [[texture(0)]]) {
    bool cold = L.lit < 0.5; float dt = clamp(u.dt, 0.0, 0.1); float4 e = look(prof, u.pos); float2 k = look(mood, u.pos).xy;
    if (cold) { L.lit = 1; L.play = u.playing; L.eU = e.x; L.eD = e.y; L.key = k; L.bass = 0; L.phase = 0; }
    L.play += (u.playing - L.play) * (1 - exp(-dt * 4));
    float a = 1 - exp(-dt * 7); L.eU += (e.x - L.eU) * a; L.eD += (e.y - L.eD) * a; L.key += (k - L.key) * (1 - exp(-dt * 1.2));
    float bs = u.bass * L.play * u.p6; L.bass += (bs - L.bass) * (1 - exp(-dt * (bs > L.bass ? 22 : 5)));
    L.phase = fmod(L.phase + dt * L.play * (0.25 + 0.5 * u.loud), 2 * PI);
}
inline float heartS(constant U& u, const device Live& L) { return min(0.5 * (L.eU + L.eD), 0.5 * strip(u)); }
inline float3 warmth(float2 key) {          // the harmony chooses between gold, ember and rose
    float a = atan2(key.y, key.x + 1e-6); float3 c = float3(1.0, 0.38, 0.09); float s = saturate(length(key) * 2.5);
    return mix(c, sin(a) > 0 ? mix(c, float3(1.0, 0.47, 0.17), sin(a)) : mix(c, float3(1.0, 0.20, 0.13), -sin(a)), s);
}
// The living bulb. rgb light, a coverage. Its picture spans -1.25..1.25 radii
inline float3 tilt(float3 p) { p = rotX(p, 0.62); return float3(0.94 * p.x - 0.34 * p.y, 0.34 * p.x + 0.94 * p.y, p.z); }       // the pole leans towards the viewer
fragment float4 heartF(VOut in [[stage_in]], constant U& u [[buffer(0)]], const device Live& L [[buffer(8)]]) {
    float2 v = (in.uv - 0.5) * 2.5; v.y = -v.y; float r2 = dot(v, v); if (r2 > 1.5) return 0;
    float s0 = heartS(u, L), P = 4.5 + 2.8 * saturate(L.bass), c = cos(L.phase * 1.0), s = sin(L.phase * 1.0), z = -1.25, near = 1e3, zn = 0, eps = max(0.004, 0.55 / max(s0, 8.0)); int it = s0 < 30 ? 3 : 4; Orb o; float3 p = 0, q = 0;
    float pt = 0.35 * L.key.x * 3, pp = L.phase * 2;
    for (int i = 0; i < 56; ++i) {
        p = float3(v * (1 + 0.18 * z), z); q = tilt(p); q = float3(c * q.x - s * q.z, q.y, s * q.x + c * q.z);
        float d = bulb(q, P, pt, pp, it, 0.01, o, false); if (d < near) { near = d; zn = z; } if (d < eps) break; z += max(d * 1.1, 0.005); if (z > 1.2) break;
    }
    float cov = saturate(1 - (near - eps) / 0.014); if (cov <= 0) return 0;       // a near miss counts in part: a soft edge
    p = float3(v * (1 + 0.18 * zn), zn); q = tilt(p); q = float3(c * q.x - s * q.z, q.y, s * q.x + c * q.z); bulb(q, P, pt, pp, it, 0.01, o, false);
    float R = length(p), deep = saturate((1.12 - R) / 0.5);
    float3 w = warmth(L.key); float tr = saturate(o.a);
    float e = max(0.012, eps); float3 n = 0; const float3 tt[4] = { float3(1, -1, -1), float3(-1, -1, 1), float3(-1, 1, -1), float3(1, 1, 1) }; for (int k = 0; k < 4; ++k) n += tt[k] * bulb(q + tt[k] * e, P, pt, pp, it, 0.01, o, false);
    n /= max(length(n), 1e-6); float in_ = saturate(dot(n, -q / max(R, 0.1)) * 0.5 + 0.5);
    float3 up = tilt(float3(0.30, 0.90, -0.30)); up = float3(c * up.x - s * up.z, up.y, s * up.x + c * up.z);
    float3 col = w * (0.01 + 1.5 * deep * deep * deep + 0.12 * in_ * in_) + float3(1, 0.85, 0.65) * 4 * pow(deep, 7.0) + float3(0.20, 0.45, 0.75) * 0.45 * pow(max(dot(n, up), 0.0), 1.5) * (0.25 + tr) * smoothstep(0.35, 0.8, R);
    return float4(col, 1) * cov;
}
inline float4 heartAt(texture2d<float> heart, float2 d, float s) {      // premultiplied
    float2 hu = float2(d.x, -d.y) / (2.1 * s) + 0.5; if (any(abs(hu - 0.5) >= 0.5)) return 0; return heart.sample(smpMip, hu, level(clamp(log2(256 / (2.1 * s)) - 0.4, 0.0, 6.0)));
}
struct Px { float4 g, sh, m; };
inline Px fetch(float2 uv, texture2d<float> geo, texture2d<float> shade, texture2d<float> mat, texture2d<float> geo0, texture2d<float> shade0, texture2d<float> mat0) {
    uint2 px = min(uint2(uv * float2(geo.get_width(), geo.get_height())), uint2(geo.get_width() - 1, geo.get_height() - 1)); Px o; o.g = geo.read(px);
    if (o.g.z > 1) { o.sh = shade.read(px); o.m = mat.read(px); } else { o.g = geo0.sample(smp, uv); o.sh = shade0.sample(smp, uv); o.m = mat0.sample(smp, uv); }
    return o;
}
inline float frontAt(constant U& u) { float k = u.sinceSeek > 0.7 ? 1 : 1 - pow(1 - saturate(u.sinceSeek / 0.7), 3.0); return mix(u.seekFrom, u.pos, k) * u.w; }
// How far the wall stands open: pores first, ridges last. d in pixels from the cursor's axis
inline float opening(thread const Px& p, float2 d, constant U& u, const device Live& L) {
    if (p.g.w > 1.35) return 0;        // pinnacles stay
    float s = heartS(u, L), D = abs(d.x) / (1.15 * s + 6 * u.scale), lat = 0.45 * p.sh.x + 0.55 * saturate((p.g.w - 0.55) * 1.6) - 0.5 * p.m.x;
    return smoothstep(-0.08, 0.10, 1.05 * (1 - D * D) - lat - 0.12) * step(D, 1.0);
}
// Light of the windows and pores at x, and the beat that runs through the nave away from the cursor
inline float3 lampAt(constant U& u, const device float4* mood, texture2d<float> spec, constant float4* fine, const device Live& L, float x, float rel, float dx, thread float& run) {
    float ago = abs(dx) / (7 * strip(u)); run = 0;
    if (ago < 2.5) { float f = clamp((u.t - ago) * u.fineRate, 0.0, max(u.fineCount - 2, 0.0)); uint i = uint(f); float4 q = mix(fine[i], fine[min(i + 1, uint(max(u.fineCount, 1.0)) - 1)], f - float(i)); run = max(q.w, 0.7 * q.x * q.x) * exp(-1.5 * ago) * L.play * u.p6; }
    float4 k = look(mood, x); float band = saturate(0.04 + 0.8 * rel); float e = spec.sample(smp, float2(x, band)).r;
    return warmth(k.xy) * (0.35 + 1.3 * e * e + 0.5 * k.w) * (1 + 1.6 * run);
}
fragment float4 lumF(VOut in [[stage_in]], constant U& u [[buffer(0)]], constant float4* fine [[buffer(4)]], const device Live& L [[buffer(8)]], const device float4* mood [[buffer(10)]],
                     texture2d<float> track [[texture(0)]], texture2d<float> spec [[texture(1)]], texture2d<float> geo [[texture(8)]], texture2d<float> shade [[texture(9)]], texture2d<float> mat [[texture(10)]],
                     texture2d<float> geo0 [[texture(11)]], texture2d<float> shade0 [[texture(12)]], texture2d<float> mat0 [[texture(13)]], texture2d<float> heart [[texture(14)]]) {
    Px p = fetch(in.uv, geo, shade, mat, geo0, shade0, mat0); float2 px = in.uv * float2(u.w, u.h); float cx = u.pos * u.w; float2 d = float2(px.x - cx, 0.5 * u.h - px.y);
    float3 c = 0; float run;
    if (px.x < frontAt(u) && p.m.w > 0) { float3 lamp = lampAt(u, mood, spec, fine, L, in.uv.x, p.g.w * 0.8, d.x, run); c += lamp * p.m.w * (p.m.x * 1.1 * (0.15 + p.m.z * p.m.z) * u.p2 + 0.12 * (1 - p.sh.x) * (1 - p.sh.x)); }
    float s = heartS(u, L), op = opening(p, d, u, L);
    c += 0.5 * heartAt(heart, d, s).rgb * u.p4 * mix(op, 1.0, 1 - p.m.w);
    // shafts: the star seen through the openings, marched on the picture
    float R = 2.6 * strip(u); if (abs(d.x) < R) {
        float tau = 0, len = length(d); float jit = hash1(px + 3.0); const int N = 16; float reachS = 1.5 * heartS(u, L) + 8 * u.scale, far = min(len, reachS);
        for (int i = 0; i < N; ++i) { float2 q = d / max(len, 1.0) * far * (float(i) + jit) / float(N); float2 uv = float2(cx + q.x, 0.5 * u.h - q.y) / float2(u.w, u.h);
            float4 m = mat.sample(smp, uv); Px t; t.m = m; t.g = geo.sample(smp, uv); t.sh = shade.sample(smp, uv); tau += m.w * (1 - opening(t, q, u, L)) * (1 - 0.7 * m.x); }
        tau *= far / reachS / float(N); float r = len / (3.2 * heartS(u, L) + 0.12 * strip(u));
        c += warmth(L.key) * exp(-7 * tau) * (0.34 + 0.5 * L.bass) * exp(-3.0 * r) * u.p4 * smoothstep(R, 0.3 * R, abs(d.x)); }
    return float4(c, 1);
}
inline float3 soft(texture2d<float> t, float2 uv, float want) {   // four bilinear taps with cubic weights on one mip level
    uint lod = min(uint(max(want + 0.5, 0.0)), t.get_num_mip_levels() - 1); float2 sz = float2(t.get_width(lod), t.get_height(lod)), p = uv * sz - 0.5, i = floor(p), f = p - i;
    float2 w0 = (1 - f) * (1 - f) * (1 - f) / 6, w1 = (4 - 6 * f * f + 3 * f * f * f) / 6, w3 = f * f * f / 6, w2 = 1 - w0 - w1 - w3;
    float2 g0 = w0 + w1, g1 = w2 + w3, a = (i - 0.5 + w1 / g0) / sz, b = (i + 1.5 + w3 / g1) / sz;
    return g0.y * (g0.x * t.sample(smpMip, a, level(lod)).rgb + g1.x * t.sample(smpMip, float2(b.x, a.y), level(lod)).rgb) + g1.y * (g0.x * t.sample(smpMip, float2(a.x, b.y), level(lod)).rgb + g1.x * t.sample(smpMip, b, level(lod)).rgb);
}
inline float3 space(constant U& u, float2 px) {
    float2 p = px / u.scale; float3 c = float3(0.0035, 0.006, 0.016);
    float2 q = float2(p.x * 0.9 + p.y * 0.8, p.y * 1.2 - p.x * 0.42); q += 26 * float2(noise(q * 0.017), noise(q * 0.017 + 9));      // slanted, drawn-out clouds
    float n = noise(q * 0.011) * 0.55 + noise(q * 0.027 + 7) * 0.3 + noise(q * 0.071 + 3) * 0.15, v = noise(q * 0.009 + 31) * 0.7 + noise(q * 0.034 + 5) * 0.3;
    c += float3(0.006, 0.015, 0.036) * smoothstep(0.42, 0.85, n) + float3(0.018, 0.009, 0.027) * smoothstep(0.5, 0.9, v) * (0.4 + n);
    float2 g = floor(p / 9); uint h = hashu(uint(g.x) * 7919u ^ uint(g.y) * 104729u); float2 o = p - (g + 0.15 + 0.7 * hash2(h)) * 9; float b = hash1(h ^ 77u);
    c += mix(float3(0.7, 0.8, 1.0), float3(1.0, 0.85, 0.7), hash1(h ^ 5u)) * (pow(b, 5.0) * 0.30 * exp(-dot(o, o) * 7.0) + pow(b, 22.0) * 2.0 * (exp(-dot(o, o) * 2.6) + 0.05 * exp(-dot(o, o) * 0.35))); return c;
}
fragment float4 compose(VOut in [[stage_in]], constant U& u [[buffer(0)]], constant float4* fine [[buffer(4)]], const device Live& L [[buffer(8)]], const device float4* mood [[buffer(10)]],
                        texture2d<float> track [[texture(0)]], texture2d<float> spec [[texture(1)]], texture2d<float> geo [[texture(8)]], texture2d<float> shade [[texture(9)]], texture2d<float> mat [[texture(10)]],
                        texture2d<float> geo0 [[texture(11)]], texture2d<float> shade0 [[texture(12)]], texture2d<float> mat0 [[texture(13)]], texture2d<float> heart [[texture(14)]], texture2d<float> lum [[texture(15)]]) {
    float2 px = in.position.xy; Px p = fetch(in.uv, geo, shade, mat, geo0, shade0, mat0); float S = u.scale, cx = u.pos * u.w; float2 d = float2(px.x - cx, 0.5 * u.h - px.y); float ad = abs(d.x);
    float played = smoothstep(0.7, -0.7, px.x - frontAt(u)), s = heartS(u, L); float3 N = unoct(p.g.xy); float lod = log2(max(strip(u) / 260, 0.25));
    float3 b1 = soft(lum, in.uv, 1.2 + lod), b2 = soft(lum, in.uv, 3.0 + lod), b3 = soft(lum, in.uv, 4.6 + lod), bloom = (b1 * 0.30 + b2 * 0.25 + b3 * 0.16) * u.p5;
    float op = p.m.w > 0 ? opening(p, d, u, L) : 0; float4 h = heartAt(heart, d, s); float pin = step(1.35, p.g.w), low = saturate(-d.y / (0.06 * strip(u)) + 0.5);
    bool dark = u.dark > 0.5; float run = 0; float3 lamp = 0; if (played > 0 && p.m.w > 0) lamp = lampAt(u, mood, spec, fine, L, in.uv.x, p.g.w * 0.8, d.x, run);
    float fres = pow(1 - saturate(-N.z), 3.0), key = p.sh.y, ao = p.sh.x;
    float star = 1 / (1 + dot(d, d) / (s * s * 0.5 + 1)); float side = max(dot(N, float3(d.x > 0 ? -0.9 : 0.9, 0, -0.43)), 0.0) * (d.x > 0 ? p.sh.z : p.sh.w);
    float r = length(d) / S;
    if (dark) {
        float3 c = p.m.w < 0.999 ? space(u, px) : float3(0);
        float3 inside = warmth(L.key) * (0.012 + 0.30 * star * (0.25 + saturate(dot(N.xy, -d) / (length(d) + 4 * S))) * ao) + h.rgb * u.p4;                       // behind the open wall
        float3 cold = float3(0.42, 0.62, 1.0) * u.p3;
        float3 un = cold * (key * 0.62 + 0.035 * ao + 0.25 * fres * ao * mix(saturate(0.4 + N.y), 1.3, low) + float3(0.05, 0.22, 0.28) * saturate(-N.y + 0.25) * ao * mix(0.35, 1.0, low)) * mix(1.0, mix(1.0, 0.55, low), pin) * (1 - 0.85 * p.m.x * (1 - pin)) * (0.8 + 0.3 * p.m.y);
        float3 stone = float3(1.0, 0.62, 0.36);
        float3 pl = cold * key * 0.13 + stone * lamp * (0.012 + 0.05 * ao * ao) + lamp * ((1 - ao) * (1 - ao) * 0.55 + p.m.x * (0.12 + 2.6 * p.m.z * p.m.z) * u.p2);
        if (pin > 0.5) pl = lamp * (0.10 + 0.55 * fres + 0.10 * max(-N.x, 0.0) + 3.5 * p.m.x * u.p2) + cold * key * 0.10;
        float3 t = mix(un, pl, played) + warmth(L.key) * side * star * 0.9 * (0.6 + L.bass) + bloom * 0.25 * ao;
        t = mix(t, inside, op); c = mix(c + h.rgb * u.p4 * (1 - p.m.w), t, p.m.w);
        c += bloom * mix(1.0, 0.5, p.m.w);
        c += float3(1.0, 0.93, 0.82) * (2.2 * exp(-r * r / 4) + 0.16 * exp(-r / 4) + 0.08 * exp(-ad / (2.2 * S)) * exp(-abs(d.y) / (0.9 * s + 1))) * (0.8 + 0.5 * L.bass);
        if (u.hover > 0.01) c += float3(0.35, 0.5, 0.8) * 0.5 * u.hover * saturate(0.5 * S + 0.5 - abs(px.x - u.mouseX));
        c = aces(c * 1.1); c = mix(c, float3(1.0), saturate(0.75 * S + 0.5 - ad)); c += (hash1(px + 0.5) - 0.5) / 400;
        return float4(max(c, 0.0), 1);
    }
    // daylight: white marble under a pale sky, gilded from inside once it has been played
    float sun = key; float3 sky = mix(float3(0.50, 0.66, 0.86), float3(0.82, 0.87, 0.92), in.uv.y * 0.8 + 0.1 * noise(px / S * float2(0.012, 0.03))); sky = mix(sky, bgCol(u), 0.25);
    float3 shadeC = float3(0.20, 0.29, 0.46), sunC = float3(0.98, 0.93, 0.84) * u.p3;
    float3 un = (shadeC * (0.25 + 0.85 * ao) + sunC * sun) * 0.88 * (1 - 0.62 * p.m.x);
    if (pin > 0.5) un = mix(shadeC * 0.75, un, 0.25);
    float3 lp = lamp / max(max(lamp.r, lamp.g), 0.3), open = saturate(p.m.x * 1.2);
    float3 pl = (float3(0.34, 0.255, 0.24) * (0.12 + 0.95 * ao) + float3(1.0, 0.92, 0.80) * u.p3 * sun * 0.92) * float3(1.0, 0.93, 0.83) + lp * (1 - ao) * (1 - ao) * 0.35;
    float lit = saturate(p.m.z * (0.55 + 0.35 * u.p2) + 0.25 * run); float3 glass = mix(float3(0.55, 0.13, 0.015), mix(float3(1.0, 0.36, 0.05), float3(1.15, 0.62, 0.16), lit), saturate(0.25 + lit * u.p2));
    pl = mix(pl, float3(0.16, 0.05, 0.015), saturate(open * (1 - open) * 2.4)); pl = mix(pl, glass, smoothstep(0.45, 0.95, open));      // a dark reveal around coloured glass
    if (pin > 0.5) pl = mix(float3(0.50, 0.22, 0.10) * (0.7 + 0.5 * sun), float3(1.0, 0.45, 0.08), p.m.x);
    float hl = dot(h.rgb, float3(0.3, 0.5, 0.2)) * u.p4; float3 bronze = h.a * mix(mix(float3(0.055, 0.022, 0.010), float3(0.85, 0.34, 0.05), smoothstep(0.12, 0.95, hl)), float3(1.25, 0.98, 0.62), smoothstep(0.9, 3.2, hl)) + float3(1.0, 0.66, 0.38) * max(h.b - 0.2 * h.r, 0.0) * u.p4 * 1.7;      // the living bulb by day: bronze around a white-gold core
    float3 inside = float3(0.10, 0.05, 0.03) * (0.6 + 0.8 * ao) + float3(0.95, 0.45, 0.10) * star * star * 0.45 * ao; inside = inside * (1 - h.a) + bronze;
    float3 t = mix(mix(un, pl, played) + warmth(L.key) * side * star * 0.30 * (1 - pin), inside, op);
    float3 c = mix(sky * (1 - h.a * 0.9) + bronze * 0.9, t, p.m.w); c = mix(c, float3(1.0, 0.80, 0.50), saturate(dot(bloom, float3(0.3)) * 0.40) * (1 - p.m.w) * (1 - h.a));
    c += float3(1.0, 0.9, 0.7) * (2.2 * exp(-r * r / 9)) + float3(1.0, 0.62, 0.18) * 0.75 * exp(-r / 6);
    c = c / (1 + max(max(c.r, max(c.g, c.b)) - 0.85, 0.0));
    if (u.hover > 0.01) c = mix(c, shadeC, 0.7 * u.hover * saturate(0.5 * S + 0.5 - abs(px.x - u.mouseX)));
    c = mix(c, c * 0.55, 0.6 * saturate(1.75 * S + 0.5 - ad)); c = mix(c, float3(0.30, 0.03, 0.01), saturate(0.75 * S + 0.5 - ad));
    return float4(saturate(c), 1);
}
