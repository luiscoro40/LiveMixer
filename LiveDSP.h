// LiveDSP.h
// Núcleo de procesamiento de audio de LiveMixer.
// C++ puro: sin dependencias de Apple, para poder probarlo fuera del iPad.
#ifndef LIVEDSP_H
#define LIVEDSP_H

#include <atomic>
#include <cmath>
#include <cstring>
#include <cstdint>
#include <algorithm>

namespace LiveDSP {

// ---------------------------------------------------------------------------
// Constantes (a nivel de namespace: no requieren definición aparte en el enlazado)
// ---------------------------------------------------------------------------
constexpr int   kNumChannels  = 3;
constexpr int   kNumEQBands   = 10;
constexpr int   kNumCombs     = 4;
constexpr int   kNumAllpass   = 2;
constexpr int   kMaxCombDelay = 8192;   // suficiente para Gran Hall incluso a 48 kHz
constexpr int   kMaxAllpass   = 1024;
constexpr int   kMaxFrames    = 4096;   // con pantalla bloqueada iOS puede pedir 4096 frames
constexpr int   kNumReverbStyles = 6;

constexpr float kEQFreqs[kNumEQBands] = {
    31.5f, 63.0f, 125.0f, 250.0f, 500.0f, 1000.0f, 2000.0f, 4000.0f, 8000.0f, 16000.0f
};

// Orden fijo de estilos (debe coincidir con ReverbStyle en LiveAudioEngine.h)
enum { StyleRoom = 0, StyleHall = 1, StylePlate = 2, StyleVocal = 3, StyleGranHall = 4, StyleConcert = 5 };

// ---------------------------------------------------------------------------
// Utilidades
// ---------------------------------------------------------------------------
inline float dbToLinear(float db) {
    if (db <= -60.0f) return 0.0f;
    return std::pow(10.0f, db / 20.0f);
}

// Evita números denormales (muy lentos en ARMv7 con VFP).
// Nota: sin "noexcept" ni tanh a propósito: el SDK 9.3 del enlazado no trae std::terminate.
inline float flushDenormal(float v) {
    return (std::fabs(v) < 1.0e-15f) ? 0.0f : v;
}

// Limitador suave: lineal hasta 0.8, curva suave por encima, nunca pasa de 1.0.
// Sustituye al tanh que deformaba la señal incluso a niveles normales.
inline float softClip(float x) {
    const float T = 0.8f;
    float a = std::fabs(x);
    if (!(a < 1.0e4f)) return 0.0f;      // NaN / infinito -> silencio
    if (a <= T) return x;
    float z = (a - T) / (1.0f - T);
    float y = T + (1.0f - T) * (z / (1.0f + z));   // curva suave, nunca llega a 1.0
    return (x < 0.0f) ? -y : y;
}

// ---------------------------------------------------------------------------
// Presets de EQ (10 bandas: 31.5, 63, 125, 250, 500, 1k, 2k, 4k, 8k, 16k) en dB
// ---------------------------------------------------------------------------
constexpr int kNumEQPresets = 5;
// 0 Plano, 1 Voz masculina, 2 Voz femenina, 3 Cálido, 4 Música
constexpr float kEQPresetGains[kNumEQPresets][kNumEQBands] = {
    {  0,   0,   0,   0,   0,   0,   0,   0,   0,   0 },   // Plano
    {-12,  -8,   1,  -2,  -1,   0,   2,   3,   1,   0 },   // Voz masculina
    {-12, -10,  -5,  -2,  -1,   0,   2,   3,   2,   1 },   // Voz femenina
    {  2,   3,   3,   2,   1,   0,  -1,  -2,  -3,  -4 },   // Cálido
    {  3,   3,   1,   0,  -1,  -1,   0,   2,   3,   3 }    // Música
};

// ---------------------------------------------------------------------------
// Estilos de reverb: longitudes de los 4 filtros de peine (a 44.1 kHz)
// y valores predefinidos para Gran Hall y Concert.
// ---------------------------------------------------------------------------
constexpr int kCombLengths44k[kNumReverbStyles][kNumCombs] = {
    { 743,  887, 1013, 1151},   // Room
    {1557, 1879, 2143, 2473},   // Hall
    {1116, 1356, 1617, 1913},   // Plate
    { 937, 1181, 1429, 1699},   // Vocal
    {2503, 2917, 3331, 3779},   // Gran Hall
    {1787, 2111, 2437, 2851}    // Concert
};

struct ReverbDefaults { float decaySec; float mix; float presenceDB; };

// Valores que se aplican al seleccionar cada estilo (cola en segundos, mezcla 0-1, presencia en dB).
constexpr ReverbDefaults kReverbDefaults[kNumReverbStyles] = {
    {0.8f, 0.20f, 0.0f},   // Room
    {2.0f, 0.30f, 1.0f},   // Hall
    {1.6f, 0.30f, 2.0f},   // Plate
    {1.4f, 0.25f, 3.0f},   // Vocal
    {4.0f, 0.35f, 2.0f},   // Gran Hall
    {2.4f, 0.30f, 3.0f}    // Concert
};

// ---------------------------------------------------------------------------
// Efectos adicionales por canal (se agregan con el botón "+")
// ---------------------------------------------------------------------------
constexpr int kNumFX        = 6;
constexpr int kMaxFXParams  = 5;
constexpr int kMaxDelaySamples = 49152;     // 1 s a 48 kHz
enum { FXCompressor = 0, FXLimiter = 1, FXDelay = 2, FXGate = 3, FXLowCut = 4, FXDeEsser = 5 };

struct FXParamInfo { const char *name; float minV; float maxV; float defV; const char *unit; };
struct FXInfo { int numParams; FXParamInfo params[kMaxFXParams]; };

constexpr FXInfo kFXInfo[kNumFX] = {
    // Compresor
    {5, {{"Umbral",     -40.0f,    0.0f, -18.0f, "dB"},
         {"Ratio",        1.0f,   20.0f,   3.0f, ":1"},
         {"Ataque",       1.0f,  100.0f,  10.0f, "ms"},
         {"Liberación",  20.0f, 1000.0f, 150.0f, "ms"},
         {"Ganancia",     0.0f,   18.0f,   3.0f, "dB"}}},
    // Limitador
    {2, {{"Techo",      -12.0f,    0.0f,  -1.0f, "dB"},
         {"Liberación",  10.0f,  500.0f,  80.0f, "ms"}}},
    // Delay
    {3, {{"Tiempo",      50.0f, 1000.0f, 350.0f, "ms"},
         {"Repeticiones", 0.0f,   90.0f,  30.0f, "%"},
         {"Mezcla",       0.0f,  100.0f,  25.0f, "%"}}},
    // Puerta de ruido
    {3, {{"Umbral",     -80.0f,  -10.0f, -50.0f, "dB"},
         {"Liberación",  20.0f, 1000.0f, 150.0f, "ms"},
         {"Reducción",    6.0f,   80.0f,  60.0f, "dB"}}},
    // Pasa-altos (corta graves)
    {1, {{"Frecuencia",  20.0f,  400.0f,  80.0f, "Hz"}}},
    // De-esser
    {3, {{"Frecuencia", 3000.0f, 10000.0f, 6500.0f, "Hz"},
         {"Umbral",      -50.0f,   -10.0f,  -30.0f, "dB"},
         {"Reducción",     0.0f,    12.0f,    6.0f, "dB"}}}
};

// ---------------------------------------------------------------------------
// Filtro biquad
// ---------------------------------------------------------------------------
struct Biquad {
    float b0 = 1, b1 = 0, b2 = 0, a1 = 0, a2 = 0;
    float z1 = 0, z2 = 0;

    void setPeaking(float fs, float f0, float q, float gainDB) {
        float A = std::pow(10.0f, gainDB / 40.0f);
        float w0 = 2.0f * 3.14159265f * f0 / fs;
        float alpha = std::sin(w0) / (2.0f * q);
        float cosw0 = std::cos(w0);
        float a0 = 1.0f + alpha / A;
        b0 = (1.0f + alpha * A) / a0;
        b1 = (-2.0f * cosw0) / a0;
        b2 = (1.0f - alpha * A) / a0;
        a1 = (-2.0f * cosw0) / a0;
        a2 = (1.0f - alpha / A) / a0;
    }

    void setHighShelf(float fs, float f0, float gainDB) {
        float A = std::pow(10.0f, gainDB / 40.0f);
        float w0 = 2.0f * 3.14159265f * f0 / fs;
        float alpha = std::sin(w0) / 2.0f * std::sqrt(2.0f);
        float cosw0 = std::cos(w0);
        float sqA = std::sqrt(A);
        float a0 = (A + 1.0f) - (A - 1.0f) * cosw0 + 2.0f * sqA * alpha;
        b0 = (A * ((A + 1.0f) + (A - 1.0f) * cosw0 + 2.0f * sqA * alpha)) / a0;
        b1 = (-2.0f * A * ((A - 1.0f) + (A + 1.0f) * cosw0)) / a0;
        b2 = (A * ((A + 1.0f) + (A - 1.0f) * cosw0 - 2.0f * sqA * alpha)) / a0;
        a1 = (2.0f * ((A - 1.0f) - (A + 1.0f) * cosw0)) / a0;
        a2 = ((A + 1.0f) - (A - 1.0f) * cosw0 - 2.0f * sqA * alpha) / a0;
    }

    void setHighpass(float fs, float f0, float q) {
        float w0 = 2.0f * 3.14159265f * f0 / fs;
        float alpha = std::sin(w0) / (2.0f * q);
        float cosw0 = std::cos(w0);
        float a0 = 1.0f + alpha;
        b0 = ((1.0f + cosw0) / 2.0f) / a0;
        b1 = (-(1.0f + cosw0)) / a0;
        b2 = ((1.0f + cosw0) / 2.0f) / a0;
        a1 = (-2.0f * cosw0) / a0;
        a2 = (1.0f - alpha) / a0;
    }

    void setBandpass(float fs, float f0, float q) {
        float w0 = 2.0f * 3.14159265f * f0 / fs;
        float alpha = std::sin(w0) / (2.0f * q);
        float cosw0 = std::cos(w0);
        float a0 = 1.0f + alpha;
        b0 = alpha / a0;
        b1 = 0.0f;
        b2 = -alpha / a0;
        a1 = (-2.0f * cosw0) / a0;
        a2 = (1.0f - alpha) / a0;
    }

    void reset() { z1 = 0; z2 = 0; }

    inline float process(float x) {
        float y = b0 * x + z1;
        z1 = flushDenormal(b1 * x - a1 * y + z2);
        z2 = flushDenormal(b2 * x - a2 * y);
        return y;
    }
};

// ---------------------------------------------------------------------------
// Filtro pasa-todo (difusión de la reverb)
// ---------------------------------------------------------------------------
struct Allpass {
    float buf[kMaxAllpass];
    int len = 225;
    int pos = 0;

    Allpass() { std::memset(buf, 0, sizeof(buf)); }
    void clear() { std::memset(buf, 0, sizeof(buf)); pos = 0; }

    inline float process(float x) {
        float b = buf[pos];
        float out = -x + b;
        buf[pos] = flushDenormal(x + b * 0.5f);
        if (++pos >= len) pos = 0;
        return out;
    }
};

// ---------------------------------------------------------------------------
// Reverb mono: 4 peines con amortiguación + 2 pasa-todo + filtro de presencia
// ---------------------------------------------------------------------------
struct MonoReverb {
    float combBuffers[kNumCombs][kMaxCombDelay];
    int   combLengths[kNumCombs];
    int   combPos[kNumCombs];
    float combStore[kNumCombs];
    float combFb[kNumCombs];
    float combIn[kNumCombs];
    float damp = 0.25f;
    Allpass allpass[kNumAllpass];
    Biquad presenceFilter;

    MonoReverb() {
        std::memset(combBuffers, 0, sizeof(combBuffers));
        for (int i = 0; i < kNumCombs; ++i) {
            combLengths[i] = kCombLengths44k[StyleVocal][i];
            combPos[i] = 0; combStore[i] = 0; combFb[i] = 0.8f; combIn[i] = 0.6f;
        }
        allpass[0].len = 556;
        allpass[1].len = 441;
    }

    void clear() {
        std::memset(combBuffers, 0, sizeof(combBuffers));
        for (int i = 0; i < kNumCombs; ++i) { combPos[i] = 0; combStore[i] = 0; }
        for (int i = 0; i < kNumAllpass; ++i) allpass[i].clear();
        presenceFilter.reset();
    }

    // Aplica estilo, tiempo de decaimiento y presencia. Se llama solo cuando cambian.
    void configure(float fs, int style, float decaySec, float presenceDB) {
        if (style < 0 || style >= kNumReverbStyles) style = StyleVocal;
        const float scale = fs / 44100.0f;
        const float decay = std::max(0.2f, decaySec);
        for (int i = 0; i < kNumCombs; ++i) {
            int len = (int)(kCombLengths44k[style][i] * scale + 0.5f);
            len = std::max(16, std::min(len, kMaxCombDelay - 1));
            combLengths[i] = len;
            if (combPos[i] >= len) combPos[i] = 0;
            // Ganancia de realimentación para que la cola caiga 60 dB en "decay" segundos.
            float fb = std::pow(10.0f, (-3.0f * (float)len) / (decay * fs));
            fb = std::min(0.985f, fb);
            combFb[i] = fb;
            // Normaliza la energía de entrada para que colas largas no saturen.
            combIn[i] = std::sqrt(std::max(0.0f, 1.0f - fb * fb));
        }
        allpass[0].len = std::max(16, std::min((int)(556 * scale + 0.5f), kMaxAllpass - 1));
        allpass[1].len = std::max(16, std::min((int)(441 * scale + 0.5f), kMaxAllpass - 1));
        for (int i = 0; i < kNumAllpass; ++i) if (allpass[i].pos >= allpass[i].len) allpass[i].pos = 0;
        presenceFilter.setHighShelf(fs, 4000.0f, presenceDB);
    }

    // Devuelve solo la parte "mojada" (100% reverb).
    inline float processWet(float input) {
        float wet = 0.0f;
        for (int i = 0; i < kNumCombs; ++i) {
            int pos = combPos[i];
            float out = combBuffers[i][pos];
            combStore[i] = flushDenormal(out * (1.0f - damp) + combStore[i] * damp);
            combBuffers[i][pos] = input * combIn[i] + combStore[i] * combFb[i];
            if (++pos >= combLengths[i]) pos = 0;
            combPos[i] = pos;
            wet += out;
        }
        wet *= 0.35f;
        for (int i = 0; i < kNumAllpass; ++i) wet = allpass[i].process(wet);
        return presenceFilter.process(wet);
    }
};

// ---------------------------------------------------------------------------
// Aproximación rápida de log2 (sin depender de libm). Error máx. 0.0006 dB.
// ---------------------------------------------------------------------------
inline float fastLog2(float x) {
    union { float f; uint32_t i; } u;
    u.f = x;
    float e = (float)((int)((u.i >> 23) & 255) - 127);
    u.i = (u.i & 0x007FFFFFu) | 0x3F800000u;       // mantisa en [1, 2)
    float m = u.f;
    float lg = ((((-0.08001883f * m + 0.63557273f) * m - 2.09957074f) * m + 4.04981194f) * m - 2.50569595f);
    return e + lg;
}
inline float linToDB(float x) { return 6.0205999f * fastLog2(x + 1.0e-9f); }

// ---------------------------------------------------------------------------
// Compresor (detector de pico con ataque/liberación, codo suave de 6 dB)
// ---------------------------------------------------------------------------
struct Compressor {
    float env = 0.0f, thr = -18.0f, ratio = 3.0f, makeup = 1.4f, attC = 0.99f, relC = 0.999f;
    void configure(float fs, const float *p) {
        thr = p[0];
        ratio = std::max(1.0f, p[1]);
        attC = std::exp(-1.0f / (0.001f * std::max(0.1f, p[2]) * fs));
        relC = std::exp(-1.0f / (0.001f * std::max(1.0f, p[3]) * fs));
        makeup = std::pow(10.0f, p[4] / 20.0f);
    }
    void reset() { env = 0.0f; }
    inline float process(float x) {
        float a = std::fabs(x);
        float c = (a > env) ? attC : relC;
        env = flushDenormal(c * env + (1.0f - c) * a);
        float over = linToDB(env) - thr;
        float grDB = 0.0f;
        const float knee = 6.0f;
        if (over > knee * 0.5f) grDB = over * (1.0f - 1.0f / ratio);
        else if (over > -knee * 0.5f) {
            float t = over + knee * 0.5f;
            grDB = (1.0f - 1.0f / ratio) * t * t / (2.0f * knee);
        }
        float g = std::exp(-grDB * 0.11512925f);
        return x * g * makeup;
    }
};

// ---------------------------------------------------------------------------
// Limitador (ataque instantáneo, liberación suave)
// ---------------------------------------------------------------------------
struct Limiter {
    float g = 1.0f, ceilLin = 0.89f, relC = 0.99f;
    void configure(float fs, const float *p) {
        ceilLin = std::pow(10.0f, p[0] / 20.0f);
        relC = std::exp(-1.0f / (0.001f * std::max(1.0f, p[1]) * fs));
    }
    void reset() { g = 1.0f; }
    inline float process(float x) {
        float a = std::fabs(x);
        float target = (a > ceilLin) ? (ceilLin / a) : 1.0f;
        if (target < g) g = target;
        else g = 1.0f - relC * (1.0f - g);
        float y = x * g;
        if (y > ceilLin) y = ceilLin;
        if (y < -ceilLin) y = -ceilLin;
        return y;
    }
};

// ---------------------------------------------------------------------------
// Delay con realimentación amortiguada (repeticiones más suaves)
// ---------------------------------------------------------------------------
struct Delay {
    float buf[kMaxDelaySamples];
    int w = 0;
    float timeSmooth = 0.0f, timeTarget = 16000.0f, fb = 0.3f, mix = 0.25f, lp = 0.0f, lpA = 0.5f;
    Delay() { std::memset(buf, 0, sizeof(buf)); }
    void configure(float fs, const float *p) {
        timeTarget = std::max(32.0f, std::min(p[0] * 0.001f * fs, (float)(kMaxDelaySamples - 2)));
        fb = std::min(0.9f, p[1] / 100.0f);
        mix = p[2] / 100.0f;
        lpA = std::exp(-2.0f * 3.14159265f * 4000.0f / fs);
    }
    void reset() { std::memset(buf, 0, sizeof(buf)); w = 0; lp = 0.0f; timeSmooth = 0.0f; }
    inline float process(float x) {
        if (timeSmooth < 1.0f) timeSmooth = timeTarget;
        timeSmooth += 0.0005f * (timeTarget - timeSmooth);      // el tiempo cambia sin chasquidos
        float r = (float)w - timeSmooth;
        if (r < 0.0f) r += (float)kMaxDelaySamples;
        int i0 = (int)r;
        float frac = r - (float)i0;
        int i1 = i0 + 1;
        if (i0 >= kMaxDelaySamples) i0 -= kMaxDelaySamples;
        if (i1 >= kMaxDelaySamples) i1 -= kMaxDelaySamples;
        float d = buf[i0] * (1.0f - frac) + buf[i1] * frac;
        lp = flushDenormal((1.0f - lpA) * d + lpA * lp);
        buf[w] = flushDenormal(x + lp * fb);
        if (++w >= kMaxDelaySamples) w = 0;
        return x + d * mix;
    }
};

// ---------------------------------------------------------------------------
// Puerta de ruido (con histéresis y tiempo de sostenimiento)
// ---------------------------------------------------------------------------
struct Gate {
    float env = 0.0f, gain = 1.0f, thrOpen = 0.003f, thrClose = 0.002f, rangeLin = 0.001f;
    float attC = 0.98f, relC = 0.999f, envAtt = 0.9f, envRel = 0.999f;
    int hold = 0, holdLen = 1300;
    bool open = true;
    void configure(float fs, const float *p) {
        thrOpen = std::pow(10.0f, p[0] / 20.0f);
        thrClose = thrOpen * 0.7f;
        relC = std::exp(-1.0f / (0.001f * std::max(1.0f, p[1]) * fs));
        attC = std::exp(-1.0f / (0.002f * fs));
        rangeLin = std::pow(10.0f, -p[2] / 20.0f);
        envAtt = std::exp(-1.0f / (0.0005f * fs));
        envRel = std::exp(-1.0f / (0.05f * fs));
        holdLen = (int)(0.03f * fs);
    }
    void reset() { env = 0.0f; gain = 1.0f; hold = 0; open = true; }
    inline float process(float x) {
        float a = std::fabs(x);
        float ce = (a > env) ? envAtt : envRel;
        env = flushDenormal(ce * env + (1.0f - ce) * a);
        if (env > thrOpen) { open = true; hold = holdLen; }
        else if (env < thrClose) { if (hold > 0) --hold; else open = false; }
        float target = open ? 1.0f : rangeLin;
        float c = (target > gain) ? attC : relC;
        gain = flushDenormal(c * gain + (1.0f - c) * target);
        return x * gain;
    }
};

// ---------------------------------------------------------------------------
// Pasa-altos de 24 dB/oct (corta graves, golpes y soplidos)
// ---------------------------------------------------------------------------
struct LowCut {
    Biquad a, b;
    void configure(float fs, const float *p) {
        float f = std::max(20.0f, std::min(p[0], 400.0f));
        a.setHighpass(fs, f, 0.5412f);
        b.setHighpass(fs, f, 1.3066f);
    }
    void reset() { a.reset(); b.reset(); }
    inline float process(float x) { return b.process(a.process(x)); }
};

// ---------------------------------------------------------------------------
// De-esser: baja solo la banda de las "s" cuando se pasa del umbral
// ---------------------------------------------------------------------------
struct DeEsser {
    Biquad band;
    float env = 0.0f, gr = 0.0f, thr = -30.0f, maxRed = 6.0f;
    float envAtt = 0.9f, envRel = 0.99f, gAtt = 0.95f, gRel = 0.998f;
    void configure(float fs, const float *p) {
        float f = std::max(2000.0f, std::min(p[0], 0.45f * fs));
        band.setBandpass(fs, f, 2.0f);
        thr = p[1];
        maxRed = p[2];
        envAtt = std::exp(-1.0f / (0.0005f * fs));
        envRel = std::exp(-1.0f / (0.02f * fs));
        gAtt = std::exp(-1.0f / (0.001f * fs));
        gRel = std::exp(-1.0f / (0.05f * fs));
    }
    void reset() { band.reset(); env = 0.0f; gr = 0.0f; }
    inline float process(float x) {
        float b = band.process(x);
        float a = std::fabs(b);
        float ce = (a > env) ? envAtt : envRel;
        env = flushDenormal(ce * env + (1.0f - ce) * a);
        float over = linToDB(env) - thr;
        float target = (over > 0.0f) ? std::min(maxRed, over) : 0.0f;
        float c = (target > gr) ? gAtt : gRel;
        gr = flushDenormal(c * gr + (1.0f - c) * target);
        float g = std::exp(-gr * 0.11512925f);
        return x - b * (1.0f - g);
    }
};

// Ejecuta un efecto con encendido/apagado suave: apagado no consume CPU.
template <typename E>
inline float runFX(E &e, float x, float &smooth, bool &idle, float target, float coeff) {
    smooth += coeff * (target - smooth);
    if (target == 0.0f && smooth < 0.0005f) {
        smooth = 0.0f;
        if (!idle) { e.reset(); idle = true; }
        return x;
    }
    idle = false;
    float y = e.process(x);
    if (target == 1.0f && smooth > 0.9995f) { smooth = 1.0f; return y; }
    return x + (y - x) * smooth;
}

// ---------------------------------------------------------------------------
// Canal completo. Cadena:
//   puerta -> pasa-altos -> de-esser -> EQ -> compresor -> delay -> reverb -> limitador -> fader
// Cada bloque tiene su interruptor independiente (fundido corto, sin chasquidos).
// ---------------------------------------------------------------------------
struct ChannelDSP {
    // --- Parámetros (escritos desde la interfaz, leídos en el hilo de audio) ---
    std::atomic<bool>  enabled{true};
    std::atomic<float> faderDB{0.0f};
    std::atomic<int>   route{2};
    std::atomic<float> eqDB[kNumEQBands];
    std::atomic<bool>  eqDirty{true};
    std::atomic<bool>  eqOn{true};

    std::atomic<int>   revStyle{StyleVocal};
    std::atomic<float> revMix{0.0f};
    std::atomic<float> revPresenceDB{0.0f};
    std::atomic<float> revDecaySec{1.4f};
    std::atomic<bool>  revDirty{true};
    std::atomic<bool>  revOn{true};

    // Efectos adicionales: "added" lo usa la interfaz (lista de efectos agregados), "on" el audio.
    std::atomic<bool>  fxAdded[kNumFX];
    std::atomic<bool>  fxOn[kNumFX];
    std::atomic<float> fxParam[kNumFX][kMaxFXParams];
    std::atomic<bool>  fxDirty{true};

    std::atomic<float> peak{0.0f};

    // --- Estado del hilo de audio ---
    float smoothGain   = 1.0f;
    float eqSmooth     = 1.0f;   // 1 = EQ activo, 0 = EQ en bypass
    float revSmooth    = 0.0f;   // mezcla de reverb suavizada
    bool  eqIdle       = false;
    bool  revIdle      = true;
    float fxSmooth[kNumFX];
    bool  fxIdle[kNumFX];
    Biquad eq[kNumEQBands];
    bool   eqActive[kNumEQBands];   // las bandas en 0 dB no se procesan (ahorra CPU en el iPad 2)
    MonoReverb reverb;
    Compressor comp;
    Limiter    lim;
    Delay      dly;
    Gate       gate;
    LowCut     lowcut;
    DeEsser    deess;

    ChannelDSP() {
        for (int b = 0; b < kNumEQBands; ++b) { eqDB[b].store(0.0f); eqActive[b] = false; }
        for (int f = 0; f < kNumFX; ++f) {
            fxAdded[f].store(false);
            fxOn[f].store(false);
            fxSmooth[f] = 0.0f;
            fxIdle[f] = true;
            for (int k = 0; k < kMaxFXParams; ++k) fxParam[f][k].store(kFXInfo[f].params[k].defV);
        }
    }

    void markAllDirty() { eqDirty.store(true); revDirty.store(true); fxDirty.store(true); }

    void resetState() {
        for (int b = 0; b < kNumEQBands; ++b) eq[b].reset();
        reverb.clear();
        comp.reset(); lim.reset(); dly.reset(); gate.reset(); lowcut.reset(); deess.reset();
        for (int f = 0; f < kNumFX; ++f) { fxSmooth[f] = 0.0f; fxIdle[f] = true; }
        smoothGain = 0.0f;
        revSmooth = 0.0f;
        revIdle = true;
    }

    void loadFX(int fx, float *p) {
        for (int k = 0; k < kMaxFXParams; ++k) p[k] = fxParam[fx][k].load();
    }

    // Procesa "n" muestras de "in" hacia "out" (pueden ser el mismo buffer).
    // Devuelve el pico de salida (después del fader).
    float processBlock(const float *in, float *out, int n, float fs, float smoothCoeff) {
        if (eqDirty.exchange(false)) {
            for (int b = 0; b < kNumEQBands; ++b) {
                float g = eqDB[b].load();
                eq[b].setPeaking(fs, kEQFreqs[b], 1.414f, g);
                bool act = std::fabs(g) > 0.001f;
                if (!act) eq[b].reset();          // un filtro plano es transparente: no hace falta procesarlo
                eqActive[b] = act;
            }
        }
        if (revDirty.exchange(false)) {
            reverb.configure(fs, revStyle.load(), revDecaySec.load(), revPresenceDB.load());
        }
        if (fxDirty.exchange(false)) {
            float p[kMaxFXParams];
            loadFX(FXCompressor, p); comp.configure(fs, p);
            loadFX(FXLimiter, p);    lim.configure(fs, p);
            loadFX(FXDelay, p);      dly.configure(fs, p);
            loadFX(FXGate, p);       gate.configure(fs, p);
            loadFX(FXLowCut, p);     lowcut.configure(fs, p);
            loadFX(FXDeEsser, p);    deess.configure(fs, p);
        }

        const float targetGain = enabled.load() ? dbToLinear(faderDB.load()) : 0.0f;
        const float eqTarget   = eqOn.load() ? 1.0f : 0.0f;
        const float revTarget  = revOn.load() ? revMix.load() : 0.0f;
        float fxT[kNumFX];
        for (int f = 0; f < kNumFX; ++f) fxT[f] = fxOn[f].load() ? 1.0f : 0.0f;
        float pk = 0.0f;
        bool bad = false;

        for (int i = 0; i < n; ++i) {
            float x = in[i];

            // ---- Antes del EQ: puerta, pasa-altos y de-esser ----
            x = runFX(gate,   x, fxSmooth[FXGate],     fxIdle[FXGate],     fxT[FXGate],     smoothCoeff);
            x = runFX(lowcut, x, fxSmooth[FXLowCut],   fxIdle[FXLowCut],   fxT[FXLowCut],   smoothCoeff);
            x = runFX(deess,  x, fxSmooth[FXDeEsser],  fxIdle[FXDeEsser],  fxT[FXDeEsser],  smoothCoeff);

            // ---- EQ con interruptor ----
            eqSmooth += smoothCoeff * (eqTarget - eqSmooth);
            if (eqTarget == 0.0f && eqSmooth < 0.0005f) {
                eqSmooth = 0.0f;
                if (!eqIdle) { for (int b = 0; b < kNumEQBands; ++b) eq[b].reset(); eqIdle = true; }
            } else {
                eqIdle = false;
                float y = x;
                for (int b = 0; b < kNumEQBands; ++b) { if (eqActive[b]) y = eq[b].process(y); }
                if (eqTarget == 1.0f && eqSmooth > 0.9995f) { eqSmooth = 1.0f; x = y; }
                else x = x + (y - x) * eqSmooth;
            }

            // ---- Compresor y delay ----
            x = runFX(comp, x, fxSmooth[FXCompressor], fxIdle[FXCompressor], fxT[FXCompressor], smoothCoeff);
            x = runFX(dly,  x, fxSmooth[FXDelay],      fxIdle[FXDelay],      fxT[FXDelay],      smoothCoeff);

            // ---- Reverb con interruptor ----
            revSmooth += smoothCoeff * (revTarget - revSmooth);
            if (revTarget <= 0.001f && revSmooth <= 0.001f) {
                revSmooth = 0.0f;
                if (!revIdle) { reverb.clear(); revIdle = true; }
            } else {
                revIdle = false;
                float wet = reverb.processWet(x);
                x = x * (1.0f - revSmooth) + wet * revSmooth;
            }

            // ---- Fader / encendido ----
            smoothGain += smoothCoeff * (targetGain - smoothGain);
            x *= smoothGain;

            // ---- Limitador después del fader: controla también los cambios de volumen ----
            x = runFX(lim, x, fxSmooth[FXLimiter], fxIdle[FXLimiter], fxT[FXLimiter], smoothCoeff);

            out[i] = x;
            float ax = std::fabs(x);
            if (!(ax < 1.0e6f)) bad = true;      // NaN o infinito
            else if (ax > pk) pk = ax;
        }

        // Protección: si algo produjo NaN/infinito, se reinicia el canal.
        if (bad) {
            resetState();
            for (int i = 0; i < n; ++i) out[i] = 0.0f;
            pk = 0.0f;
            markAllDirty();
        }
        peak.store(pk);
        return pk;
    }
};

} // namespace LiveDSP

#endif // LIVEDSP_H
