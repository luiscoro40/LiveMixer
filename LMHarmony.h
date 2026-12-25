// Armonizador ligero para el canal 1. Acordes leídos de la pista (canal 2).
#pragma once
#include <atomic>
#include <cmath>
#include <cstring>

struct LMHarmony {
    std::atomic<bool> on{false}, third{false}, safeMode{false};
    std::atomic<float> level{0.6f};
    std::atomic<int> chord{-1};            // 0-11 mayor, 12-23 menor, -1 sin acorde

    static const int RN = 4096;
    float ring[RN], vBuf[1024], cBuf[2048], win[1025], coef[36];
    float vAcc = 0, cAcc = 0, period = 200, mark = 0, g1 = 0, g2 = 0;
    int w = 0, vPos = 0, cPos = 0, dec = 0, vHop = 0, cHop = 0, quiet = 0;
    int cand = -1, note = -1;
    bool voiced = false;
    struct Grain { float src, len; int age; bool live; };
    struct Voice { Grain g[6]; float next; float ratio; } v[2];
    float fsCfg = 0;

    void configure(float fs) {
        fsCfg = fs;
        std::memset(ring, 0, sizeof(ring)); std::memset(vBuf, 0, sizeof(vBuf));
        std::memset(cBuf, 0, sizeof(cBuf)); std::memset(v, 0, sizeof(v));
        v[0].ratio = v[1].ratio = 1;
        for (int i = 0; i <= 1024; ++i) win[i] = 0.5f - 0.5f * cosf(6.2831853f * i / 1024);
        for (int i = 0; i < 36; ++i)       // Do3 (MIDI 48) a Si5
            coef[i] = 2 * cosf(6.2831853f * 440 * powf(2, (48 + i - 69) / 12.0f) / (fs / 4));
        w = vPos = cPos = dec = vHop = cHop = quiet = 0;
        mark = 0; g1 = g2 = 0; cand = note = -1; voiced = false; chord = -1;
    }

    // Tono de la voz (método YIN) sobre la señal reducida a fs/4.
    void detectPitch() {
        const int N = 512; float x[N + 180];
        for (int i = 0; i < N + 180; ++i) x[i] = vBuf[(vPos - N - 180 + i + 1024) & 1023];
        float e = 0; for (int i = 0; i < N; ++i) e += x[i] * x[i];
        if (e / N < 0.00004f) { voiced = false; return; }
        float fs = fsCfg / 4, sum = 0, d[180];
        int lo = (int)(fs / 800), hi = (int)(fs / 70); if (hi > 178) hi = 178;
        int best = -1;
        for (int t = 1; t <= hi + 1; ++t) {
            float s = 0; for (int i = 0; i < N; ++i) { float a = x[i] - x[i + t]; s += a * a; }
            sum += s; d[t] = sum > 0 ? s * t / sum : 1;
        }
        for (int t = lo; t <= hi; ++t)
            if (d[t] < 0.18f) { while (t < hi && d[t + 1] < d[t]) ++t; best = t; break; }
        if (best < 2) { voiced = false; return; }
        float a = d[best - 1], b = d[best], c = d[best + 1], den = a - 2 * b + c;
        float t = best + (den != 0 ? 0.5f * (a - c) / den : 0);
        period = t * 4; voiced = true;
        float m = 69 + 12 * log2f(fs / t / 440);
        if (note < 0 || fabsf(m - note) > 0.65f) note = (int)lroundf(m);
    }

    // Acorde de la pista: 36 filtros Goertzel y comparación con tríadas.
    void detectChord() {
        float chroma[12] = {0}, e = 0;
        for (int i = 0; i < 2048; ++i) e += cBuf[i] * cBuf[i];
        if (e / 2048 < 0.00002f) { if (++quiet > 30) chord = -1; return; }
        quiet = 0;
        for (int k = 0; k < 36; ++k) {
            float s1 = 0, s2 = 0;
            for (int i = 0; i < 2048; ++i) {
                float s = cBuf[(cPos + i) & 2047] * win[i >> 1] + coef[k] * s1 - s2;
                s2 = s1; s1 = s;
            }
            float p = s1 * s1 + s2 * s2 - coef[k] * s1 * s2;
            chroma[k % 12] += sqrtf(p > 0 ? p : 0);
        }
        int best = 0; float bs = -1;
        for (int c = 0; c < 24; ++c) {
            int r = c % 12;
            float s = chroma[r] + chroma[(r + (c < 12 ? 4 : 3)) % 12] + chroma[(r + 7) % 12];
            if (c == chord.load()) s *= 1.08f;           // evita saltos
            if (s > bs) { bs = s; best = c; }
        }
        if (best == cand) chord = best;                  // dos lecturas iguales
        cand = best;
    }

    // Siguiente nota del acorde al menos 3 semitonos por encima.
    int chordToneAbove(int m, int c) {
        for (int n = m + 3; n < m + 16; ++n) {
            int iv = (n - c % 12 + 120) % 12;
            if (iv == 0 || iv == 7 || iv == (c < 12 ? 4 : 3)) return n;
        }
        return m + 7;
    }

    float grains(Voice &vc) {
        float len = 2 * period;
        if (--vc.next <= 0) {
            for (Grain &g : vc.g) if (!g.live) { g = { mark - period, len, 0, true }; break; }
            vc.next += period / vc.ratio;
            if (vc.next < 1) vc.next = 1;
        }
        float out = 0;
        for (Grain &g : vc.g) if (g.live) {
            float pos = g.src + g.age; if (pos < 0) pos += RN;
            int i = (int)pos; float f = pos - i;
            float s = ring[i & (RN - 1)] * (1 - f) + ring[(i + 1) & (RN - 1)] * f;
            out += s * win[(int)(1024 * g.age / g.len)];
            if (++g.age >= g.len) g.live = false;
        }
        return out / vc.ratio;
    }

    // voice: canal 1. track: canal 2 (puede ser NULL). out: voz + armonías.
    void process(const float *voice, const float *track, float *out, int n, float fs) {
        if (fs != fsCfg) configure(fs);
        const bool active = on.load();
        const float k = 1 - expf(-1 / (0.02f * fs));
        for (int i = 0; i < n; ++i) {
            ring[w] = voice[i];
            vAcc += voice[i]; if (track) cAcc += track[i];
            if (++dec == 4) {
                dec = 0;
                vBuf[vPos] = vAcc / 4; vPos = (vPos + 1) & 1023;
                cBuf[cPos] = cAcc / 4; cPos = (cPos + 1) & 2047;
                vAcc = cAcc = 0;
                if (++vHop >= 256) {
                    vHop = 0;
                    if (active) {
                        detectPitch();
                        int c = safeMode.load() ? -1 : chord.load();
                        if (voiced) {
                            int a = c < 0 ? note + 7 : chordToneAbove(note, c);
                            int b = c < 0 ? note + 12 : chordToneAbove(a, c);
                            v[0].ratio = powf(2, (a - note) / 12.0f);
                            v[1].ratio = powf(2, (b - note) / 12.0f);
                        }
                    }
                }
                if (++cHop >= 1024) { cHop = 0; if (track) detectChord(); else chord = -1; }
            }
            // marca de análisis: siempre por detrás de la escritura
            float behind = w - mark; if (behind < 0) behind += RN;
            if (behind > 3 * period) mark = w - 2 * period;
            else if (behind >= 2 * period) mark += period;
            if (mark < 0) mark += RN; if (mark >= RN) mark -= RN;
            float t1 = (active && voiced) ? level.load() : 0;
            float t2 = third.load() ? t1 : 0;
            g1 += k * (t1 - g1); g2 += k * (t2 - g2);
            float y = voice[i];
            if (g1 > 0.001f) y += g1 * grains(v[0]);
            if (g2 > 0.001f) y += g2 * grains(v[1]);
            out[i] = y;
            w = (w + 1) & (RN - 1);
        }
    }
};
