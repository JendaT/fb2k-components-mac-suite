// 16 Bar Loom. See NOTES.md.
// st: 8 peak, 9 p95 peak, 10 p95 loudness (1 s); 0 stage, 1 bar period (s), 2 phase offset, 3 track key, 4 bars per stripe, 5 fold contrast, 6 time ready, 7 bars in the track
#define NCAND 1024
#define NBIN 32

static inline float sq(float x) { return x * x; }

// What the period search listens to: onsets plus the rise of the bass
static inline float pulse(const device float4* fine, int N, int i, int back) {      // back: 2/60 s in frames, 1 or 2
    i = clamp(i, 2, N - 1);
    return fine[i].w + 0.7 * max(0.0, fine[i].x - fine[i - back].x);
}
static inline float candPeriod(constant U& u, float c) { return 240.0 / max(u.bpm, 40.0) * (1.0 + 0.03 * (c / (0.5 * float(NCAND - 1)) - 1.0)); }

static inline float stripeBars(constant U& u, float P) {
    float bars = u.dur / P, pxPerBar = u.w / bars;
    float n = max(round(u.p0), ceil(6.0 / pxPerBar));
    return max(n, ceil(bars / 1024.0));
}

kernel void ctl(constant U& u [[buffer(0)]], device float* st [[buffer(8)]], const device float* prof [[buffer(9)]], texture2d<float> track [[texture(0)]],
                uint id [[thread_position_in_grid]]) {
    if (id != 0) return;
    float key = u.fineCount + u.dur * 0.37 + u.bpm * 1000.0;
    if (st[3] != key) { st[3] = key; st[0] = 0; st[1] = 0; st[6] = 1e9; return; }
    float stage = min(st[0] + 1, 9.0);
    if (stage <= 8) {   // 95th percentiles of the peak envelope and of the 1 s loudness: what "full height" means on this track
        float hp[64], hl[64]; for (int b = 0; b < 64; ++b) { hp[b] = 0; hl[b] = 0; }
        float pkv = 0;
        for (uint x = 0; x < 4096; x += 2) {
            float4 l = track.read(uint2(x, 0)); float pk = max(-l.x, l.y); pkv = max(pkv, pk);
            hp[clamp(int(pk * 64.0), 0, 63)] += 1; hl[clamp(int(track.read(uint2(x, 5)).x * 64.0), 0, 63)] += 1;
        }
        float ap = 0, al = 0, qp = 1, ql = 1; bool fp = false, fl = false;
        for (int b = 0; b < 64; ++b) {
            ap += hp[b]; al += hl[b];
            if (!fp && ap >= 0.95 * 2048.0) { qp = (float(b) + 1.0) / 64.0; fp = true; }
            if (!fl && al >= 0.95 * 2048.0) { ql = (float(b) + 1.0) / 64.0; fl = true; }
        }
        st[8] = pkv; st[9] = max(qp, 0.03); st[10] = max(ql, 0.03);
    }
    if (stage == 9 && st[1] > 0 && stripeBars(u, st[1]) != st[4]) stage = 8;   // width or the bars setting changed: fold again
    st[0] = stage;
    if (stage != 8) return;
    // Epoch folding: the candidate period whose folded profile is the least flat
    float best = -1, mean = 0; int bc = 0;
    for (int c = 0; c < NCAND; ++c) {
        float s = 0; for (int b = 0; b < NBIN; ++b) s += sq(prof[c * NBIN + b]);
        mean += s; if (s > best) { best = s; bc = c; }
    }
    mean /= float(NCAND);
    float cf = float(bc);
    if (bc > 0 && bc < NCAND - 1) {
        float a = 0, z = 0; for (int b = 0; b < NBIN; ++b) { a += sq(prof[(bc - 1) * NBIN + b]); z += sq(prof[(bc + 1) * NBIN + b]); }
        float den = a - 2 * best + z; if (den < 0) cf += clamp(0.5 * (a - z) / den, -0.5, 0.5);
    }
    float P = candPeriod(u, cf);
    // Where the strongest hit of the bar sits: it goes to one eighth from the top
    float pk = 0, pv = -1;
    for (int b = 0; b < NBIN; ++b) {
        float l = prof[bc * NBIN + ((b + NBIN - 1) % NBIN)], m = prof[bc * NBIN + b], r = prof[bc * NBIN + ((b + 1) % NBIN)];
        float v = l + 2 * m + r;
        if (v > pv) { pv = v; float den = l - 2 * m + r; pk = (float(b) + 0.5 + (den < 0 ? clamp(0.5 * (l - r) / den, -0.5, 0.5) : 0.0)) / float(NBIN); }
    }
    st[1] = P; st[2] = 0.125 - pk; st[4] = stripeBars(u, P); st[5] = best / max(mean, 1e-9); st[7] = u.dur / P;
    if (st[6] > 1e8) st[6] = u.time;
}

// One eighth of the track a frame, folded at 1024 candidate periods
kernel void accum(constant U& u [[buffer(0)]], const device float4* fine [[buffer(4)]], const device float* st [[buffer(8)]],
                  device float* prof [[buffer(9)]], uint id [[thread_position_in_grid]]) {
    int stage = int(st[0]); if (stage > 7 || id >= NCAND) return;
    int N = int(u.fineCount), step = max(1, N / 49152), chunk = N / 8, back = fineFrames(u, 2);
    float inv = 1.0 / (u.fineRate * candPeriod(u, float(id)));
    float acc[NBIN]; for (int b = 0; b < NBIN; ++b) acc[b] = 0;
    for (int i = chunk * stage; i < chunk * (stage + 1); i += step) {
        float ph = fract(float(i) * inv);
        acc[min(int(ph * float(NBIN)), NBIN - 1)] += pulse(fine, N, i, back);
    }
    for (int b = 0; b < NBIN; ++b) prof[id * NBIN + b] = (stage == 0 ? 0.0 : prof[id * NBIN + b]) + acc[b];
}

// How periodic the music is at the bar length, in 64 windows of 16 s
kernel void windows(constant U& u [[buffer(0)]], const device float4* fine [[buffer(4)]], const device float* st [[buffer(8)]],
                    device float* win [[buffer(9)]], uint id [[thread_position_in_grid]]) {
    if (st[0] != 8 || id >= 64) return;
    int N = int(u.fineCount); float P = st[1], r = 0;
    int c = int((float(id) + 0.5) / 64.0 * float(N)), hw = int(8.0 * u.fineRate), back = fineFrames(u, 2);
    for (int k = 1; k <= 2; ++k) {
        float lag = P * u.fineRate * float(k); int li = int(lag); float lf = lag - float(li);
        float sa = 0, sb = 0, sab = 0, saa = 0, sbb = 0, cnt = 0;
        for (int i = max(c - hw, 2); i < min(c + hw, N - li - 3); ++i) {
            float a = pulse(fine, N, i - 1, back) + 2 * pulse(fine, N, i, back) + pulse(fine, N, i + 1, back);
            float b0 = pulse(fine, N, i + li - 1, back), b1 = pulse(fine, N, i + li, back), b2 = pulse(fine, N, i + li + 1, back), b3 = pulse(fine, N, i + li + 2, back);
            float b = mix(b0 + 2 * b1 + b2, b1 + 2 * b2 + b3, lf);
            sa += a; sb += b; sab += a * b; saa += a * a; sbb += b * b; cnt += 1;
        }
        if (cnt > 8) { float va = saa - sa * sa / cnt, vb = sbb - sb * sb / cnt; if (va > 1e-6 && vb > 1e-6) r += 0.5 * max(0.0, (sab - sa * sb / cnt) / sqrt(va * vb)); }
    }
    win[id] = r;
}

static inline float3 hitsAt(constant U& u, const device float4* fine, int N, float f) {
    int i = clamp(int(f), 10, N - 2), d2 = fineFrames(u, 2), d4 = fineFrames(u, 4), tail = fineFrames(u, 6); float fr = saturate(f - float(i));
    float4 a = mix(fine[i], fine[i + 1], fr);
    float3 lo = min(fine[i - d2].xyz, fine[i - d4].xyz);
    float3 r = max(float3(0), a.xyz - lo);
    float k = r.x * (0.4 + 2.6 * a.w);
    for (int q = 1; q <= tail; ++q) { int e = i - q; k = max(k, (1.0 - 0.1 * float(q) / fineStep(u)) * max(0.0, fine[e].x - min(fine[e - d2].x, fine[e - d4].x)) * (0.4 + 2.6 * fine[e].w)); }
    return saturate(float3(k * 2.4, r.y * 2.0, r.z * 2.2));
}

// x: stripe, y: phase in the bar. rgb: bass, mid, high hits (max over the bars of a stripe), a: periodicity
kernel void fold(constant U& u [[buffer(0)]], const device float4* fine [[buffer(4)]], const device float* st [[buffer(8)]],
                 const device float* win [[buffer(9)]], texture2d<float, access::write> outT [[texture(8)]], uint2 id [[thread_position_in_grid]]) {
    if (st[0] != 8) return;
    int N = int(u.fineCount); float P = st[1], off = st[2]; int n = int(st[4]);
    float ph = (float(id.y) + 0.5) / 128.0;
    float3 v = 0, nb = 0; float tm = 0;
    for (int k = -n; k < 2 * min(n, 16); ++k) {
        float t = (float(int(id.x) * n + k) + ph - off) * P;
        bool own = k >= 0 && k < n; if (own) tm += t;
        if (t < 0 || t > u.dur) continue;
        float3 hh = hitsAt(u, fine, N, t * u.fineRate);
        if (own) v = max(v, hh); else nb += hh * (0.5 / float(n));
    }
    v = float3(mix(v.x, nb.x, 0.25), mix(v.yz, nb.yz, 0.5));
    float wx = clamp(tm / float(min(n, 16)) / u.dur * 64.0 - 0.5, 0.0, 63.0); int wi = min(int(wx), 62);
    outT.write(float4(v, mix(win[wi], win[wi + 1], wx - float(wi))), id);
}


// The kick ripple is the same all the way down a pixel column. x: how hard the kick was that passes it now
static inline float rippleAt(constant U& u, const device float4* fine, float x) {
    float dl = abs(u.pos * u.w - x) / (1.5 * u.w);
    return hitsAt(u, fine, int(u.fineCount), (u.t - dl) * u.fineRate).x * exp(-dl * 5.0) * u.playing;
}
kernel void ripple(constant U& u [[buffer(0)]], const device float4* fine [[buffer(4)]], texture2d<float, access::write> rip [[texture(8)]], uint2 id [[thread_position_in_grid]]) {
    rip.write(float4(u.playing > 0 ? rippleAt(u, fine, float(id.x) + 0.5) : 0.0), id);
}

struct Pal { float3 bg, warp, ground, copper, silk, silver, specC; };

static inline float3 lit(float3 base, float3 n, float gloss, float3 specC, float amb) {
    const float3 L = normalize(float3(-0.38, -0.55, 0.74));
    const float3 Hv = normalize(L + float3(0, 0, 1));
    n = normalize(n);
    float dif = saturate(dot(n, L)), sp = pow(saturate(dot(n, Hv)), 22.0);
    return base * (amb + (1.25 - amb) * dif) + specC * sp * gloss;
}

// Twill-ordered threshold, 16 levels: diagonals first, then the cells between them
static inline float twill(int i, int j) {
    int a = (i + j) & 3, b = i & 3; b = ((b & 1) << 1) | (b >> 1);
    return (float(a * 4 + b) + 0.5) / 16.0;
}

// Loudness of the track at x, 0..1 of this track's own 95th percentile
static inline float loudN(const device float* st, texture2d<float> track, float x01) {
    float4 l = trackRow(track, x01, 5);
    return pow(saturate(mix(l.x, l.y, 0.4) / max(st[10], 0.03)), 0.62);
}
// Half the width of the cloth at x: the smoothed envelope
static inline float clothHalf(float ln, float Hh, float fr) { return Hh * (1.0 - fr) * mix(0.14, 1.0, ln); }

struct Cell { float3 v; float vm, R, ph; bool top; };
static inline Cell cellAt(constant U& u, const device float* st, texture2d<float> folded, texture2d<float> specT,
                          int i, int j, float wp, float pp, float hc, float thr) {
    float x01 = (float(i) + 0.5) * wp / u.w, tx = x01 * u.dur;
    float P = max(st[1], 0.05), nn = max(st[4], 1.0);
    float sf = (tx / P + st[2]) / nn, stripe = floor(sf), fr = sf - stripe;
    float bw = min(0.45, 1.5 * wp / (u.w * P * nn / u.dur));       // blend over about three warps
    float su = stripe + 0.5 + (fr < 0.5 ? -1.0 : 1.0) * 0.5 * smoothstep(0.5 - bw, 0.5, abs(fr - 0.5));
    Cell c; c.ph = 0.5 + (float(j) + 0.5) * pp / (2.0 * hc);
    float4 d = folded.sample(smp, float2(su / 1024.0, c.ph), level(0));
    c.R = d.a;
    float con = smoothstep(0.12, 0.45, d.a);
    c.v = d.rgb * float3(1.0, 0.85, 0.8) * mix(0.45, 1.0, con);
    if (con < 0.97) {
        // No pulse to fold: the loom weaves the spectrum instead. Up is pitch, a float is a partial that stands out of its neighbours.
        float fq = 1.0 - c.ph;
        float s = specT.sample(smp, float2(x01, fq), level(0)).r;
        float nb = 0.5 * (specT.sample(smp, float2(x01, fq - 0.07), level(0)).r + specT.sample(smp, float2(x01, fq + 0.07), level(0)).r);
        float b = saturate((s - nb) * 5.0 + s * 0.55);
        float wB = smoothstep(0.34, 0.14, fq), wH = smoothstep(0.56, 0.80, fq);
        float3 bv = b * float3(0.35 + 0.65 * wB, 0.3 + 0.7 * (1.0 - wB) * (1.0 - wH), 0.25 + 0.75 * wH);
        c.v = mix(max(c.v, bv), c.v, con);
        thr = mix(thr * 0.72, thr, con);
    }
    c.v *= u.p1; c.vm = max(c.v.x, max(c.v.y, c.v.z));
    c.top = c.vm > thr + (twill(i, j) - 0.5) * 0.55;
    return c;
}

fragment float4 image(VOut in [[stage_in]], constant U& u [[buffer(0)]], const device float* spec [[buffer(1)]],
                      const device float4* fine [[buffer(4)]], const device float* st [[buffer(8)]],
                      texture2d<float> track [[texture(0)]], texture2d<float> specT [[texture(1)]], texture2d<float> folded [[texture(8)]], texture2d<float> ripT [[texture(9)]]) {
    float2 q = in.position.xy;
    float pp = u.h >= 200.0 ? 4.0 : 3.0, wp = pp + 1.0;
    float S = max(u.scale * 0.5, 0.5);
    float yc = floor(u.h * 0.5), Hh = yc - 2.0 * S, frS = u.p5;
    float cx = u.pos * u.w;
    bool ready = st[0] >= 8 && st[1] > 0;
    float P = ready ? st[1] : 240.0 / max(u.bpm, 40.0), off = st[2], n = max(st[4], 1.0);
    float fade = ready ? smoothstep(0.0, 0.5, u.time - st[6]) : 0.0;
    bool dk = u.dark > 0.5;

    Pal c;
    if (dk) {
        c.bg = bgCol(u); c.warp = float3(0.020, 0.036, 0.120); c.ground = float3(0.036, 0.055, 0.135);
        c.copper = float3(0.70, 0.185, 0.038); c.silk = float3(0.56, 0.49, 0.36); c.silver = float3(0.30, 0.41, 0.56); c.specC = float3(1.0, 0.93, 0.82);
    } else {
        c.bg = bgCol(u); c.warp = float3(0.47, 0.40, 0.28); c.ground = float3(0.58, 0.52, 0.39);
        c.copper = float3(0.52, 0.085, 0.012); c.silk = float3(0.025, 0.05, 0.24); c.silver = float3(0.07, 0.19, 0.25); c.specC = float3(1.0, 0.97, 0.9);
    }

    // The bar clock
    float barNow = u.t / P + off, phNow = fract(barNow), curStripe = floor(barNow / n);
    float hcX = clothHalf(loudN(st, track, u.pos), Hh, frS);
    float rowY = yc + (phNow - 0.5) * 2.0 * hcX;

    // Seek: the weaving front, or the unpicking front
    float from = u.seekFrom * u.w, sk = u.sinceSeek;
    bool seeking = sk < 0.7 && abs(from - cx) > 1.0;

    // Hover: a pick glass, three times closer
    float lr = min(u.h * 0.46, 70.0 * S);
    float2 lc = float2(u.mouseX, clamp(u.mouseY, lr + 2.0, max(lr + 2.0, u.h - lr - 2.0)));
    float ld = length(q - lc);
    float lens = u.hover * smoothstep(lr, lr - 1.5, ld);
    if (lens > 0.5 && u.mouseX >= 0) q = lc + (q - lc) / 3.0;
    float2 p = q;
    // Kick: a compression ripple runs left from the reed through the woven cloth, and a pulse runs right along the bare warp
    float rip = lens > 0 ? rippleAt(u, fine, p.x) : ripT.read(uint2(uint(in.position.x), 0)).x;      // the glass shows places between the columns
    if (q.x < cx) p.x += 2.0 * S * rip;
    else if (sk < 0.6) p.x += 3.0 * S * sin(p.y * 0.045 / S - sk * 42.0) * exp(-sk / 0.13) * exp(-(p.x - cx) / (500.0 * S));   // warp twang after a seek

    int i = int(floor(p.x / wp));
    float xc = (float(i) + 0.5) * wp;
    float lnC = loudN(st, track, xc / u.w), lnL = loudN(st, track, (xc - wp) / u.w), lnR = loudN(st, track, (xc + wp) / u.w);
    float hc = clothHalf(lnC, Hh, frS), hcL = clothHalf(lnL, Hh, frS), hcR = clothHalf(lnR, Hh, frS);
    float4 t4 = trackRow(track, xc / u.w, 4);
    float keyHue = atan2(t4.y, t4.x) / 6.2831853 + 0.5;
    float ay = abs(p.y - yc);
    float tx = xc / u.w * u.dur, stripe = floor((tx / P + off) / n);
    float hp = hash1(uint(i) * 2654435761u);
    float3 warpKey = mix(c.warp, hsv(keyHue, dk ? 0.6 : 0.45, dk ? 0.16 : 0.42), dk ? 0.6 : 0.4 * t4.z + 0.2);
    float px = in.position.x;
    bool playedX = q.x < cx;
    if (seeking) {   // the fringe and the cord turn with the weaving front, not ahead of it
        float kf = (sk - 0.45 * (q.x - from) / (cx - from)) / 0.15;
        if (cx > from) { if (q.x > from && q.x < cx) playedX = kf > 0.5; }
        else if (q.x > cx && q.x < from) playedX = kf < 0.5;
    }

    float3 col = c.bg;
    if (ay < hc) {
        int j = int(floor((p.y - yc) / pp));
        float2 f = float2(p.x / wp - float(i), (p.y - yc) / pp - float(j));
        float loud = lnC;
        float thr = u.p2;

        Cell ce = cellAt(u, st, folded, specT, i, j, wp, pp, hc, thr), cl = cellAt(u, st, folded, specT, i - 1, j, wp, pp, hcL, thr), cr = cellAt(u, st, folded, specT, i + 1, j, wp, pp, hcR, thr);
        Cell ca = cellAt(u, st, folded, specT, i, j - 1, wp, pp, hc, thr), cb = cellAt(u, st, folded, specT, i, j + 1, wp, pp, hc, thr);
        float ph = ce.ph;
        float liftA = ca.top && ca.ph > 0.0 ? pow(saturate(ca.vm), 0.7) : 0.0, liftB = cb.top && cb.ph < 1.0 ? pow(saturate(cb.vm), 0.7) : 0.0;

        // Is this pick woven yet?
        bool curS = stripe == curStripe && fract(barNow / n) * n < 1.0;
        bool woven = q.x < cx && (stripe < curStripe || ph < phNow || !curS);
        if (seeking) {
            float tp = 0.45 * (q.x - from) / (cx - from);   // 0 at the old place, 0.45 at the new
            float k = (sk - tp) / 0.15;
            if (cx > from) { if (q.x > from && q.x < cx) woven = woven && ph < k; }
            else if (q.x > cx && q.x < from) woven = ph < 1.0 - (sk - tp) / 0.15;
        }
        woven = woven && ready;
        bool loose = ready && q.x < cx && curS && !woven && !seeking;
        float age = phNow - ph; if (age < 0) age += 1; age *= P;
        bool fresh = floor(((u.t - age) / P + off) / n) == stripe && woven;

        float3 silk = mix(c.silk, hsv(keyHue, 0.55, dk ? 0.85 : 0.35), 0.35);
        float3 w3 = ce.v * ce.v * ce.v + 1e-5; w3 /= (w3.x + w3.y + w3.z);
        float3 pat = c.copper * w3.x + silk * w3.y + c.silver * w3.z;
        float con = smoothstep(0.12, 0.45, ce.R);
        float3 dye = hsv(keyHue, dk ? 0.55 : 0.5, dk ? 0.10 + 0.4 * loud : 0.55 - 0.25 * loud);
        float3 ground = mix(dye, c.ground * (dk ? 0.7 + 0.6 * loud : 1.1 - 0.25 * loud), con * 0.8 + 0.1);
        float3 weftC = mix(ground, pat, ce.top ? smoothstep(0.1, 0.4, ce.vm) : 0.55 * smoothstep(0.2, 0.55, ce.vm));
        // loud passages are woven in brighter, heavier thread
        float heavy = mix(0.5, 1.15, loud);
        if (ce.top) weftC *= dk ? heavy : mix(1.25, 0.9, loud);

        // Yarn: no two threads alike
        float hw = hash1(uint(j + 512) * 7919u + uint(stripe + 4096.0) * 104729u);
        float ply = 0.06 * sin((p.x + p.y * 1.7 + hw * 40.0) * 2.1);

        float dense = woven ? mix(0.5, 1.0, smoothstep(0.05, 0.8, loud)) : 0.0;
        float warpW = woven ? mix(0.50, 0.74, loud) : 0.40;
        float dxp = (f.x - 0.5) * wp, hwp = 0.5 * wp * warpW, covW = saturate(hwp - abs(dxp) + 0.5), dW = clamp(dxp / hwp, -1.0, 1.0);
        float dyp = (f.y - 0.5) * pp, hwf = 0.5 * pp * dense * (0.9 + 0.2 * hw), covF = dense > 0.01 ? saturate(hwf - abs(dyp) + 0.5) : 0.0, dF = clamp(dyp / max(hwf, 0.3), -1.0, 1.0);

        bool weftTop = ce.top || ((i + j) & 1) == 1;
        float lift = ce.top ? pow(saturate(ce.vm), 0.7) : 0.0;
        float rel = u.p3 * mix(0.45, 1.2, loud);
        // weft: a horizontal cylinder that dives under the warp at the ends of a float
        float sx = 0; if (ce.top) { if (!cl.top) sx -= sq(1 - f.x); if (!cr.top) sx += sq(f.x); } else sx = (f.x - 0.5) * 1.6;
        float3 nF = float3(sx * 0.9 * rel, dF * 0.95 * rel, sqrt(max(0.0, 1 - dF * dF)) + 0.15);
        float lk = dk ? 1.0 : 0.3;
        float gl = lk * u.p4 * (ce.top ? 0.35 + 1.1 * lift : 0.12) * (0.45 + 0.55 * w3.x) * (0.3 + 0.9 * loud);
        float3 wefL = lit(weftC * (0.88 + 0.24 * hw + ply), nF, gl, mix(c.specC, weftC * 2.2, 0.55), 0.22);
        if (ce.top) wefL *= 1.0 - 0.45 * abs(sx);
        // a band of floats is a ridge: lit upper edge, shaded lower edge, and a shadow on the ground below it
        wefL *= 1.0 + rel * (0.45 * max(lift - liftA, 0.0) - 0.30 * max(lift - liftB, 0.0));
        float glint = fbm(float2(p.x * 0.011 + u.time * 0.05, float(j) * 0.37), 2);
        if (ce.top) wefL += weftC * u.p4 * lk * lift * 1.3 * sq(glint) * (0.3 + 0.7 * w3.x);
        float cast = woven ? 1.0 - 0.55 * rel * max(liftA - lift, 0.0) * (1.0 - f.y * 0.6) : 1.0;
        // warp: a vertical cylinder, humped where it crosses over a pick
        float3 nW = float3(dW * 0.95 * rel, (f.y - 0.5) * (woven ? 1.3 : 0.0) * rel, sqrt(max(0.0, 1 - dW * dW)) + 0.15);
        float3 warpC = c.warp * (0.85 + 0.3 * hp) * (woven ? 1.0 + 0.5 * loud : 1.0);
        if (!woven) warpC = (dk ? warpKey * (0.95 + 0.6 * loud) : mix(c.bg, warpKey, 0.9)) * (0.85 + 0.3 * hp) * (1.0 + (dk ? 1.6 : -0.25) * rip);
        float3 warL = lit(warpC, nW, woven ? 0.05 * u.p4 : 0.08, c.specC, 0.3);

        // Sheen: once a bar a soft band of light crosses the woven cloth towards the reed, and the row under the shuttle glows
        float act = u.p7 * mix(0.15, 1.0, u.playing) * (dk ? 1.0 : 0.45);
        float swX = cx * (1.12 * phNow - 0.06) + (p.y - yc) * 0.9;
        float sw = exp(-sq((p.x - swX) / (90.0 * S))) * smoothstep(0.0, 0.06, phNow) * smoothstep(1.0, 0.9, phNow);
        float row = exp(-sq((ph - phNow) * 2.0 * hc / (7.0 * S)));
        float sheen = act * (0.9 * sw * (0.35 + 0.65 * loud) + 0.55 * row * (0.3 + 1.2 * u.loud));
        wefL += mix(c.specC, weftC * 2.0, 0.6) * sheen * (ce.top ? 0.35 + lift : 0.07); if (woven) warL += c.warp * sheen * 1.2;
        wefL *= 1.0 + 0.6 * rip;
        // metal thread: single floats flash as the light crosses them
        if (ce.top) { float tw = hash1(uint(i) * 9781u + uint(j + 512) * 6271u); wefL += c.specC * step(0.975, tw) * (0.3 + 0.7 * w3.x) * lift * (0.25 * u.p4 + 2.4 * sheen) * saturate(1.3 - length(float2(dxp, dyp))); }
        // Newest weft, still warm
        if (fresh && age < 0.6 && !dk) wefL = mix(wefL, c.copper * 0.5, 0.6 * exp(-age / 0.16));
        if (fresh && age < 0.6 && dk) { float g = exp(-age / 0.16); wefL += (float3(1.0, 0.5, 0.16) * (0.25 + 1.6 * ce.vm) + weftC * 0.5) * g * 0.6; warL += float3(0.5, 0.2, 0.05) * g * 0.3; }

        float drape = 0.70 + 0.44 * fbm(float2(p.x * 0.0016 / S, p.y * 0.006 / S + 3.0), 3) + 0.30 * exp(-sq((ph - 0.3) / 0.3));
        if (woven) { wefL *= drape; warL *= drape; }
        float3 gap = mix(c.bg, c.bg * 0.55, woven ? fade : 0.0);
        float3 lo = weftTop ? warL : wefL, hi = weftTop ? wefL : warL;
        float cLo = weftTop ? covW : covF, cHi = weftTop ? covF : covW;
        float occ = weftTop ? saturate(hwf - abs(dyp) + 1.6) * (dense > 0.01 ? 1.0 : 0.0) : saturate(hwp - abs(dxp) + 1.6);
        col = mix(gap, lo * mix(1.0, 0.45, occ * (0.4 + 0.6 * lift)), cLo);
        col = mix(col, hi, cHi) * cast;

        // The draft: resist dots on the bare warp where a weft will float
        if (!woven && !loose && ready && ce.top) {
            float dd = length(float2(dxp, dyp));
            col = mix(col, weftC * (dk ? 1.15 : 0.9), saturate(pp * 0.5 - dd) * u.p6 * (dk ? 1.2 : 1.8) * fade * smoothstep(0.03, 0.2, loud));
        }
        // The pick being made: the rest of this bar's wefts are laid in the shed but not beaten up yet, so they hang slack
        if (loose) {
            float x0 = ((curStripe * n - off) * P) / u.dur * u.w, fxs = saturate((p.x - x0) / max(cx - x0, 1.0));
            float slack = saturate((ph - phNow) * 6.0);
            float yo = pp * 0.42 * slack * sin(fxs * 9.0 + float(j) * 1.9 + u.time * (2.0 + 3.0 * hw));
            float cv = saturate(0.5 * pp * 0.55 - abs(dyp - yo) + 0.5) * mix(1.0, 0.55, slack);
            col = mix(col, weftC * (dk ? 0.9 : 0.8) + (dk ? float3(0.10, 0.05, 0.02) : float3(0)), cv * 0.9);
        }
        // the edge cord
        col = mix(col, dk ? mix(c.ground * 2.2, c.silk, 0.25 * (playedX ? 1.0 : 0.3)) : c.warp * 0.55, smoothstep(2.2 * S, 0.8 * S, hc - ay) * (playedX ? 0.9 : 0.6));
    } else {
        // Fringe: the warp ends run out past the cloth as far as the exact peak, copper as far as the RMS
        float tw = wp * 0.5, k = floor(px / tw), fx = px / tw - k;
        float x01 = (k + 0.5) * tw / u.w;
        float3 e = envelopeAt(track, x01, tw / u.w);
        float nrm = 1.0 / max(st[9], 0.03);
        float hcF = clothHalf(loudN(st, track, x01), Hh, frS);
        float room = Hh - hcF;
        float pk = hcF + min(room, Hh * frS * 1.15 * pow(saturate(max(-e.x, e.y) * nrm * 0.87), 1.3) + 1.5 * S);
        float rm = hcF + Hh * frS * 1.15 * pow(saturate(e.z * nrm * 0.87), 1.3);
        float ayq = abs(in.position.y - yc);
        float hk = hash1(uint(k) * 747796405u);
        float3 nS = float3((fx - 0.5) * 1.7, 0.0, 0.6);
        float3 th = mix(c.silk, c.copper, smoothstep(rm + 1.0, rm - 1.0, ayq)) * (0.85 + 0.3 * hk);
        float3 thL = lit(th, nS, 0.25 * u.p4, c.specC, 0.3) * (1.0 + 0.5 * rip);
        float3 un = dk ? mix(warpKey * 1.25, th, 0.10) * (0.8 + 0.4 * hk) * (1.0 + 1.2 * rip) : mix(c.bg, th, 0.42);
        float in1 = smoothstep(pk + 0.7, pk - 0.7, ayq) * saturate(1.25 - abs(fx - 0.5) * tw * 0.75);
        // far warp: the loom's full sheet, barely there
        float far = saturate(1.0 - abs(p.x / wp - float(i) - 0.5) * wp) * (dk ? 0.22 : 0.10);
        col = mix(col, dk ? warpKey * 1.2 : c.warp, playedX ? far * 0.35 : far);
        col = mix(col, playedX ? thL : un, in1);
    }

    if (u.hover > 0.01 && u.mouseX >= 0) {
        float rim = smoothstep(2.0 * S, 0.5 * S, abs(ld - lr));
        col *= 1.0 + 0.25 * lens * (1.0 - sq(ld / lr));
        col = mix(col, dk ? float3(0.85, 0.62, 0.30) : float3(0.25, 0.16, 0.08), rim * u.hover);
        col = mix(col, dk ? float3(1.0, 0.9, 0.75) : float3(0.1, 0.05, 0.02), 0.55 * u.hover * smoothstep(1.0 * S, 0.3 * S, abs(in.position.x - u.mouseX)) * (ld > lr ? 1.0 : 0.35));
    }
    {
        // The shed: warps lifted by the live spectrum, just ahead of the reed
        float sb = saturate(1.0 - in.position.y / u.h); int bi = clamp(int(sb * 440.0) + 20, 0, 509);
        float sp = (spec[bi] + spec[bi + 1] + spec[bi + 2]) / 3.0;
        float len = (8.0 + 90.0 * sp) * S, dxs = px - cx;
        if (dxs > 0 && dxs < len) {
            int i2 = int(floor(px / wp)); float fx = px / wp - float(i2);
            float up = (i2 & 1) == 1 ? 1.0 : 0.0, a = 1.0 - dxs / len;
            float thr = saturate(1.3 - abs(fx - 0.5) * wp);
            float3 hot = mix(c.copper, c.specC, 0.3 + 0.5 * sp) * (0.7 + 1.8 * sp) * (dk ? 1.0 : 0.6);
            col = mix(col * (1.0 - 0.5 * a), hot, thr * up * a);
        }
        // The shuttle: a boat on the reed at the phase of the bar, trailing the weft it has just laid
        float2 ds = float2(px - cx, in.position.y - rowY);
        float kick = 0.5 * u.onset + 0.5 * u.bass;
        float loz = saturate(1.8 - 1.8 * (abs(ds.x + 7.0 * S) / (16.0 * S) + abs(ds.y) / (4.5 * S)));
        float tail = ds.x < 0 ? exp(ds.x / (70.0 * S)) * exp(-sq(ds.y / (1.3 * S))) * mix(0.2, 0.8, u.playing) : 0.0;
        float streak = seeking ? exp(-sk / 0.2) * exp(-abs(ds.x) / (2.5 * S)) * 0.8 : 0.0;
        float halo = exp(-length(ds * float2(0.7, 1.5)) / (9.0 * S)) * (0.3 + 0.7 * kick);
        float3 glow = dk ? float3(1.0, 0.62, 0.25) : float3(-0.25, -0.35, -0.4);
        col += glow * (halo + streak + tail);
        col = mix(col, dk ? float3(1.5, 1.25, 0.95) : float3(0.16, 0.05, 0.02), loz);
        col = mix(col, dk ? float3(0.45, 0.16, 0.04) : float3(0.9, 0.8, 0.6), saturate(1.5 - 1.5 * (abs(ds.x + 7.0 * S) / (8.0 * S) + abs(ds.y) / (1.8 * S))));   // the bobbin
    }
    // The reed: the exact position
    float dr = abs(px - cx);
    float3 reed = dk ? float3(1.25, 1.12, 0.95) : float3(0.10, 0.04, 0.02);
    col = mix(col, reed, smoothstep(1.5 * S, 0.5 * S, dr) * 0.92);
    if (dk) col += float3(1.0, 0.6, 0.3) * exp(-dr / (5.0 * S)) * (0.08 + 0.25 * u.bass);

    // Soft shoulder: keeps the copper's hue when a float catches the light
    col = max(col, 0.0);
    float3 hi2 = max(col - 0.7, 0.0);
    col = min(col, 0.7) + hi2 / (1.0 + 0.9 * hi2);
    return float4(col, 1);
}
