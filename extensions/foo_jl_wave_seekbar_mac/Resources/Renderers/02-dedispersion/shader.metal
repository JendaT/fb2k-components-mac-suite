// 02 Dedispersion. See NOTES.md.

static inline float trackSig(constant U& u) { return u.dur * 3.0 + u.cols + u.bpm + 1.0; }

// Once per track: split the spectrogram into a percussive part (broadband energy above its own
// temporal mean) and a harmonic part (ridges above their frequency neighbours).
// r raw, g percussive, b harmonic. Skipped while the flag texel carries this track's signature.
kernel void prep(constant U& u [[buffer(0)]], texture2d<float> spec [[texture(1)]],
                 texture2d<float> flag [[texture(8)]], texture2d<float, access::write> dst [[texture(9)]],
                 uint2 id [[thread_position_in_grid]]) {
    if (flag.read(uint2(0, 0)).r == trackSig(u)) return;
    int W = int(spec.get_width()), H = int(spec.get_height());
    int x = int(id.x), y = int(id.y);
    float s = spec.read(uint2(x, y)).r;
    float tW = 0, tN = 0, fW = 0, fN = 0;
    for (int k = -8; k <= 8; ++k) { float q = spec.read(uint2(clamp(x + k, 0, W - 1), y)).r; tW += q; if (abs(k) <= 1) tN += q; }
    for (int k = -7; k <= 7; ++k) { float q = spec.read(uint2(x, clamp(y + k, 0, H - 1))).r; fW += q; if (abs(k) <= 2) fN += q; }
    tW /= 17.0; tN /= 3.0; fW /= 15.0; fN /= 5.0;
    float perc = max(0.0, min(s, fN) - tW);          // short in time, wide in frequency
    float harm = max(0.0, min(s, tN) - fW);          // long in time, narrow in frequency
    dst.write(float4(s, perc, harm, 1), id);
}
// Once per track: the broadband strength of each column (how much of the band a hit covers, times its energy).
// The played side draws only the local maxima of this as hairlines.
kernel void prepCol(constant U& u [[buffer(0)]], texture2d<float> flag [[texture(8)]], texture2d<float> spx [[texture(9)]],
                    texture2d<float, access::write> dst [[texture(10)]], uint2 id [[thread_position_in_grid]]) {
    if (flag.read(uint2(0, 0)).r == trackSig(u)) return;
    float e = 0, cov = 0;
    for (uint y = 4; y < 124; ++y) { float g = spx.read(uint2(id.x, y)).g; e += g; cov += smoothstep(0.01, 0.05, g); }
    dst.write(float4(e / 120.0 * (0.3 + 0.7 * cov / 120.0) * 8.0), id);
}
// r: signature, g: 95th percentile of rms, b: 95th percentile of the peak, a: 95th percentile of column strength.
// Kept while the signature matches.
fragment float4 mark(VOut in [[stage_in]], constant U& u [[buffer(0)]], texture2d<float> track [[texture(0)]],
                     texture2d<float> flag [[texture(8)]], texture2d<float> col [[texture(9)]]) {
    float4 old = flag.read(uint2(0, 0));
    if (old.r == trackSig(u)) return old;
    uint W = track.get_width();
    // The percentile on a grid of 4096 steps up to `top`, in two passes of 64 bins: first the coarse step, then
    // within it. One pixel does all the work, and the GPU cannot interrupt a long loop, so it has to stay short.
    const float3 top = float3(1.5, 1.5, 4.0);
    const int need = int(ceil(0.95 * float(W)));
    int3 base = int3(0);                                         // grid steps below the bin looked into
    float3 hi = top;
    for (int pass = 0; pass < 2; ++pass) {
        int3 bins[64];
        for (int k = 0; k < 64; ++k) bins[k] = int3(0);
        int3 below = int3(0);
        const int size = pass == 0 ? 64 : 1;                     // grid steps in a bin
        for (uint i = 0; i < W; ++i) {
            float4 l = track.read(uint2(i, 0)), r = track.read(uint2(i, 1));
            float3 val = float3(max(l.z, r.z), max(max(-l.x, l.y), max(-r.x, r.y)), col.read(uint2(i, 0)).r);
            int3 g = int3(ceil(clamp(val / top, 0.0, 1.0) * 4096.0));   // the first grid step at or above the value
            for (int c = 0; c < 3; ++c) {
                int k = (max(g[c], 1) - 1 - base[c]) / size;
                if (g[c] <= base[c]) ++below[c]; else if (k < 64) ++bins[k][c];
            }
        }
        for (int c = 0; c < 3; ++c) {
            int k = 0, sum = below[c] + bins[0][c];
            while (sum < need && k < 63) sum += bins[++k][c];
            base[c] += k * size;
            hi[c] = top[c] * float(base[c] + 1) / 4096.0;
        }
    }
    return float4(trackSig(u), max(hi.x, 0.02), max(hi.y, 0.05), max(hi.z, 0.01));
}

static inline float2 gOf(float v, float ratio) {      // v 0 bottom .. 1 top; x: delay 1 .. 0, y: d/dv
    float f = pow(ratio, v), it = 1.0 / (ratio * ratio), n = 1.0 / (1.0 - it);
    return float2((1.0 / (f * f) - it) * n, -2.0 * log(ratio) / (f * f) * n);
}
static inline float looks(float2 cell, float tt) {    // 3-look average of a re-rolled hash, continuous in time
    float n = floor(tt), f = tt - n;
    float2 c = cell + 0.5;
    float a = hash1(c + float2(0, n * 17.0)), b = hash1(c + float2(0, (n - 1) * 17.0)), d = hash1(c + float2(0, (n - 2) * 17.0));
    return (a * f + b + d * (1 - f)) * 0.5;
}

static inline float onsetAt(const device float4* fine, float f) { int i = int(f); return mix(fine[i].w, fine[i + 1].w, f - float(i)); }

fragment float4 image(VOut in [[stage_in]], constant U& u [[buffer(0)]],
                      const device float* liveSpec [[buffer(1)]], const device float4* fineFeat [[buffer(4)]],
                      const device float4* segs [[buffer(5)]],
                      texture2d<float> track [[texture(0)]], texture2d<float> spx [[texture(8)]], texture2d<float> flag [[texture(9)]],
                      texture2d<float> col [[texture(10)]]) {
    float2 p = in.position.xy;
    float sc = u.scale;
    float posx = u.pos * u.w;
    float laneP = floor(u.h * clamp(u.p4, 0.15, 0.45));
    float divY = u.h - laneP;
    float dx = p.x - posx;
    bool dark = u.dark > 0.5;
    float3 acc = accent(u), hot = hotCol(u);
    float played = smoothstep(0.75, -0.75, dx);
    float4 ref = flag.read(uint2(0, 0));              // g rms p95, b peak p95, a column strength p95
    float small = saturate((130.0 * sc - u.h) / (70.0 * sc));   // 0 at 130 pt high, 1 at 60 pt

    // light (dark mode) or ink (light mode: neutral density and coloured ink) accumulators
    float3 L = float3(0);
    float ink = 0; float3 inkC = float3(0);
    float bdx = dx;                                   // distance to the line along the sweep
    float xsrc = p.x;                                 // source x of this pixel
    float arrGain = 0;                                // additive light for the arrival bands

    float Dmax = u.p0 * 0.06 * u.w * (1.0 + 0.02 * u.bass * u.playing);
    float R = max(max(2.2 * Dmax, 3.0 * Dmax * u.p1), 150.0 * sc * u.p1);
    float ss = u.sinceSeek;

    if (p.y < divY) {
        // ---------- upper lane: dynamic spectrum ----------
        float v = 1.0 - (p.y + 0.5) / divY;
        float2 g = gOf(v, max(u.p7, 1.2));
        float t = saturate(dx / R);
        float D = Dmax * t * t * (3 - 2 * t);
        float dD = Dmax * 6 * t * (1 - t) / R;
        // hover: a second, small receiver that previews the dedispersed signal under the mouse
        float hs = max(1.5 * Dmax, 40.0 * sc), hq = (p.x - u.mouseX) / hs;
        float hw = u.hover * 0.85 * exp(-hq * hq);
        dD = dD * (1 - hw) + D * hw * 2 * hq / hs;
        D *= 1 - hw;
        // seek: the receiver loses lock. The sky around the new cursor shears and swings back in about 0.5 s.
        float sw = exp(-abs(dx) / (1.2 * R));
        float Ds = sign(u.pos - u.seekFrom) * 0.5 * max(Dmax, 30.0 * sc) * exp(-ss / 0.14) * cos(ss * 11.0) * sw;
        D += Ds;
        float J = clamp(1.0 - g.x * dD, 0.25, 2.0);
        float xs = clamp(p.x - D * g.x, 0.5, u.w - 0.5);        // never leaves the track
        xsrc = xs;
        bdx = dx > 0 ? max(xs - posx, 0.0) : dx;
        float slope = D * abs(g.y) / divY;                       // px sideways per px down
        float upright = 1.0 / (1.0 + 6.0 * slope * slope);

        float row = mix(4.0, 124.0, v);
        float2 st = float2(xs / u.w, (row + 0.5) / 128.0);
        float tpp = float(spx.get_width()) / u.w;                 // texels per pixel
        float tpy = 120.0 / divY;                                 // rows per pixel
        // footprint: steep arcs span several columns per pixel down; a low strip spans several rows
        float lod = max(0.0, log2(max(tpp * max(J, 0.8 * slope), 0.8 * tpy)) - 0.3);
        float3 s = spx.sample(smpMip, st, level(lod)).rgb;
        // Only the few pixels of the cursor's edge need both sides, the others skip the reads of the side not seen.
        // streak: the same instant at neighbouring frequencies lies along the arc's tangent
        float sk = u.p5 * 5.0 / 128.0, pS = 0;
        if (played < 1) pS = (spx.sample(smpMip, st + float2(0, sk), level(lod)).g + spx.sample(smpMip, st - float2(0, sk), level(lod)).g
                  + spx.sample(smpMip, st + float2(0, 2 * sk), level(lod)).g + spx.sample(smpMip, st - float2(0, 2 * sk), level(lod)).g) * 0.25;
        float3 gl = spx.sample(smpMip, st, level(lod + 2.5)).rgb;       // free bloom from the mip chain
        float4 f2 = trackRow(track, st.x, 2), f3 = trackRow(track, st.x, 3), f4 = trackRow(track, st.x, 4);
        float loud = f2.w;
        float gm = u.p2;
        float body = pow(smoothstep(0.25, 1.0, s.r), 1.0 + gm);
        float harm = pow(saturate(s.b * 5.0), gm + 0.3);
        float pG = saturate(gl.g * 5.0), hG = saturate(gl.b * 5.0);
        float amp = 0.35 + loud;

        // unplayed: dispersed, monochrome, with receiver noise. Small strips keep only the stronger arcs.
        float3 cold = float3(0.42, 0.60, 0.78), warm = float3(1.0, 0.80, 0.52);
        float3 tintU = mix(cold, warm, saturate(upright * upright * (1 - saturate(dx / (R * 0.5))) + 0.8 * hw));
        float pm = mix(s.g, pS, 0.5);
        float percU = pow(saturate((pm - 0.02 * small) * (4.5 + 3.5 * small)), gm + 0.7 + 0.3 * small);
        float iu = (0.03 * body + 1.15 * percU + 0.16 * harm * (1.0 - 0.6 * small) + 0.05 * pG) * amp;
        float nz = played < 1 ? looks(floor(p / (2.0 * max(1.0, sc * 0.5))), u.time * mix(2.0, 12.0, u.playing)) : 0;
        float nAmp = u.p3 * 0.35 * (0.03 + 0.08 * f3.z) * smoothstep(0.02, 0.2, loud);
        float3 LU = tintU * iu * 0.9 + float3(0.5, 0.7, 1.0) * nz * nAmp;

        // played: the detections. One hairline per 6 pt at the strongest broadband column, brightness by
        // strength, lit along its height by the hit's own spectrum; tonal threads above a threshold; dark sky.
        float str = 0, hairI = 0;
        if (played > 0) {
            float cw = 6.0 * sc;
            float cell = floor(xs / cw);
            float clod = max(0.0, log2(tpp * cw / 8.0));
            float best = 0, bx = 0;
            for (int i = 0; i < 8; ++i) {
                float x = (cell + (float(i) + 0.5) / 8.0) * cw;
                float c = col.sample(smpMip, float2(x / u.w, 0.5), level(clod)).r;
                if (c > best) { best = c; bx = x; }
            }
            str = saturate(best / (1.25 * ref.a));
            float hd = abs(xs - bx);
            float hair = smoothstep(0.75 * sc, 0.2 * sc, hd) + 0.07 * exp(-hd / (2.0 * sc));
            float vp = saturate(spx.sample(smpMip, float2(bx / u.w, st.y), level(max(lod, 1.0))).g * 7.0);
            hairI = hair * smoothstep(0.2, 0.5, str) * str * str * (0.10 + 1.3 * vp);
        }
        float hue = atan2(f4.y, f4.x) / (2 * M_PI_F);
        float3 keyC = mix(float3(0.75, 0.85, 1.0), hsv(0.60 + 0.17 * sin(hue * 2 * M_PI_F), 0.62, 1.0), u.p6 * saturate(0.4 + f4.z));
        float3 gold = mix(float3(1.0, 0.82, 0.52), float3(1), str * str * 0.5);
        float harmP = pow(smoothstep(0.045, 0.30, s.b), gm + 0.5);
        float3 LP = gold * 1.5 * hairI * amp + keyC * (1.25 * harmP + 0.10 * hG) * amp + mix(float3(0.4), keyC, 0.6) * 0.02 * body * amp;

        L = mix(LU, LP, played);
        ink = mix(iu * 1.0 + nz * nAmp, (0.15 * body + 1.0 * harmP + 0.1 * hG) * amp, played);
        inkC = played * 2.0 * hairI * amp * float3(1);
        arrGain = (0.25 + 0.75 * g.x) * (1.0 - played) + 0.3 * played;

        // sky gradient
        if (dark) L += mix(float3(0.0010, 0.0022, 0.0050), float3(0.0035, 0.0060, 0.0120), v * v) * (1.0 - 0.6 * played);
    } else {
        // ---------- lower lane: integrated profile, never displaced ----------
        // rms normalised to its 95th percentile with a 0.7 curve: a filled body that uses the lane on any track
        float hh = laneP * 0.5 - 2.0 * sc;
        float yc = divY + laneP * 0.5;
        float px = 1.0 / u.w;
        int W = int(track.get_width());
        int a = clamp(int(floor((in.uv.x - px * 0.5) * W)), 0, W - 1), b = clamp(int(ceil((in.uv.x + px * 0.5) * W)), a, min(a + 6, W - 1));
        float pkL = 0, pkR = 0, rmL = 0, rmR = 0;
        for (int i = a; i <= b; ++i) { float4 l = track.read(uint2(i, 0)), r = track.read(uint2(i, 1));
            pkL = max(pkL, max(l.y, -l.x)); pkR = max(pkR, max(r.y, -r.x)); rmL = max(rmL, l.z); rmR = max(rmR, r.z); }
        bool up = p.y < yc;
        float e = up ? pkL : pkR, rm = up ? rmL : rmR;
        float ay = abs(yc - p.y) / hh, aa = 1.0 / hh;           // 0 centre .. 1 lane edge; one pixel
        float hb = 0.80 * pow(saturate(rm / ref.g), 0.7);
        float hp = min(1.0, hb + 0.22 * pow(saturate((e - rm) / ref.b), 0.7));   // crest above the body
        float bodyF = smoothstep(aa * 0.5, -aa * 0.5, ay - hb) * smoothstep(0.0, 2.0 * aa, hb);
        float rim = exp(-pow((ay - hb) / (aa * 0.9 * sc), 2.0)) * smoothstep(0.0, 2.0 * aa, hb);
        float glowO = exp(-max(ay - hb, 0.0) / (aa * 1.4 * sc)) * smoothstep(0.0, 4.0 * aa, hb) * (1.0 - bodyF);
        float crestL = exp(-pow((ay - hp) / (aa * 0.7 * sc), 2.0)) * smoothstep(1.0 * aa, 3.0 * aa, hp - hb);
        float core = 0.45 + 0.55 * pow(saturate(ay / max(hb, 1e-4)), 2.0);    // brighter towards its edge, like a tube
        float3 trace = mix(acc, float3(1), 0.25);
        float3 LP = trace * (0.62 * bodyF * core + 0.75 * rim + 0.20 * glowO + 0.12 * crestL);
        float3 LU = mix(float3(0.42, 0.60, 0.78), acc, 0.3) * (0.17 * bodyF * core + 0.42 * rim + 0.05 * glowO + 0.05 * crestL);
        L = mix(LU, LP, played);
        ink = mix(0.5 * rim + 0.14 * bodyF + 0.08 * crestL, 0.1 * crestL, played);
        inkC = played * float3(0.75 * bodyF * core + 0.4 * rim);
        float cl = exp(-abs(p.y - yc) / (0.6 * sc));
        L += float3(0.05, 0.07, 0.10) * cl; ink += 0.10 * cl;
        arrGain = 0.0;
    }

    L *= 1.0 + 1.6 * exp(-abs(dx) / (45.0 * sc)) * (0.3 + u.loud);
    // arrivals: every coming onset runs in from the unplayed side as a band of light and reaches the
    // line at the instant it sounds; behind the line it leaves a short echo
    {
        float c = R / 0.7;                                        // px per second
        float tt = dx > 0 ? u.t + bdx / c : u.t + dx / (c * 0.6);
        float fi = clamp(tt * u.fineRate, 2.0, u.fineCount - 4.0), q = fineStep(u);
        // widened: the onset envelope held for about 4/60 s
        float on = max(max(onsetAt(fineFeat, fi), onsetAt(fineFeat, fi - q)), max(onsetAt(fineFeat, fi + q), 0.8 * onsetAt(fineFeat, fi - 2 * q)));
        on = pow(on, 1.3) * u.playing * (p.y < divY ? 1.0 : exp(-abs(dx) / (30.0 * sc))) * (dx > 0 ? exp(-dx / (R * 0.9)) : 0.6 * exp(dx / (R * 0.12)));
        L *= 1.0 + 6.0 * on;
        L += L * float3(0.5, 0.25, 0.0) * on;
        L += float3(1.0, 0.72, 0.42) * 0.13 * on * arrGain;
        ink += 0.10 * on * arrGain;
    }
    // seek: a calibration pulse leaves the new cursor and takes the shape of the dispersion law as it goes
    if (ss < 1.2 && p.y < divY) {
        float c = R / 0.45;
        float q = dx > 0 ? (xsrc - posx - c * ss) : (dx + 0.6 * c * ss);
        float w = (3.0 + 14.0 * ss) * sc;
        float pulse = exp(-q * q / (w * w)) * exp(-ss / 0.3) * (dx > 0 ? 1.0 : 0.5);
        L = L * (1.0 + 5.0 * pulse) + mix(hot, float3(1), 0.5) * 0.4 * pulse;
        ink += 0.5 * pulse;
    }
    // ---------- divider with section ticks ----------
    float dv = abs(p.y - divY);
    float divL = exp(-dv * dv / (0.5 * sc * sc)) * 0.10;
    float tick = 0;
    int n = int(u.segCount);
    float th = mix(3.5, 2.0, small) * sc;
    if (dv < th) for (int i = 1; i < n && i < 64; ++i) {
        float tx = abs(p.x - segs[i].x * u.w);
        tick = max(tick, smoothstep(0.9 * sc, 0.4 * sc, tx) * smoothstep(th, th - sc, dv));
    }
    L += float3(0.6, 0.75, 1.0) * (divL + 0.5 * tick); ink += divL * 2.0 + 0.7 * tick;

    // ---------- cursor: the coincidence line ----------
    float ad = abs(dx);
    float3 C = float3(0);
    if (ad < 40.0 * sc) {
        float line = smoothstep(1.25 * sc, 0.25 * sc, ad) ;       // about 1.5 pt
        float ls = 0;
        if (p.y < divY) {
            float v = 1.0 - (p.y + 0.5) / divY;
            float bf = mix(4.0, 124.0, v) / 128.0 * 511.0; int bi = int(bf);
            ls = mix(liveSpec[clamp(bi, 0, 511)], liveSpec[clamp(bi + 1, 0, 511)], bf - float(bi));
        }
        float on = u.onset * u.playing;
        float flash = on * exp(-ad * ad / (9.0 * sc * sc));                       // about 6 px wide
        float halo = ls * ls * exp(-ad / ((2.0 + 10.0 * ls) * sc)) * 0.9 + (0.05 + 0.25 * on) * exp(-ad / (10.0 * sc));
        float gs = mix(1.0, 0.45, small);                                         // smaller glow on a low strip
        float atDiv = exp(-dv * dv / (30.0 * gs * gs * sc * sc));
        C = mix(hot, float3(1), 0.6) * line * (0.9 + 1.2 * ls + 1.5 * atDiv)
          + mix(hot, float3(1), 0.3) * (halo + flash * 1.2) + float3(1) * atDiv * exp(-ad * ad / (6.0 * gs * gs * sc * sc)) * 0.8;
        // stamped pulses: each recent onset drops a dot from the divider onto the profile's centre line
        float fnow = u.t * u.fineRate; int i0 = int(fnow);
        float yc = divY + laneP * 0.5;
        for (int k = 1; k < max(fineFrames(u, 26), 2); ++k) {
            int i = i0 - k; if (i < 1 || i + 1 >= int(u.fineCount)) continue;
            float o = fineFeat[i].w;
            if (o < 0.3 || o < fineFeat[i - 1].w || o <= fineFeat[i + 1].w) continue;
            float age = (fnow - float(i)) / u.fineRate;                           // seconds
            float fall = saturate(age / 0.16); fall = fall * fall;
            float2 c = float2(posx, mix(divY, yc, fall));
            float r = (1.2 + 1.2 * o) * sc;
            float q = length((p - c) / float2(1.0, 1.0 + 3.0 * (1 - fall) * fall * 4.0)); // stretched while falling
            float dot_ = exp(-q * q / (r * r)) * o * exp(-max(age - 0.16, 0.0) / 0.10);
            float ring = age > 0.16 ? exp(-pow((length(p - c) - (age - 0.16) * 90.0 * sc) / (1.2 * sc), 2.0)) * o * exp(-(age - 0.16) / 0.09) * 0.25 : 0.0;
            C += mix(hot, float3(1), 0.5) * (1.6 * dot_ + ring) * u.playing;
        }
        // position marker in the profile lane
        float my = u.h - p.y, mh = 5.0 * sc;
        float tri = smoothstep(0.6 * sc, -0.6 * sc, ad - (mh - my) * 0.8) * step(my, mh);
        C += mix(hot, float3(1), 0.4) * tri;
    }
    // hover hairline
    float hl = u.hover * smoothstep(1.0 * sc, 0.3 * sc, abs(p.x - u.mouseX)) * 0.35;

    float3 col_;
    if (dark) {
        float3 bg = bgCol(u);
        col_ = bg * (p.y < divY ? 0.12 : 0.22) + L * 1.25 + C + float3(0.7, 0.85, 1.0) * hl;
        col_ = col_ / (1.0 + 0.35 * max(col_.r, max(col_.g, col_.b))) * 1.35;  // soft shoulder, keeps hue; small highlights pass 1
    } else {
        float3 paper = bgCol(u);
        float3 inkAbs = float3(2.6, 2.1, 1.3);                            // blue-black ink
        col_ = paper * exp(-inkAbs * ink * 1.6);
        float ia = saturate(max(inkC.r, max(inkC.g, inkC.b)));
        col_ = mix(col_, acc * 0.75, ia);
        float ca = saturate(max(C.r, max(C.g, C.b)));
        col_ = mix(col_, mix(hot, float3(0.05), 0.35), saturate(ca * 1.2));
        col_ = mix(col_, float3(0.1), hl);
    }
    return float4(col_, 1);
}
