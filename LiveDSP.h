// LiveDSP.h
// Núcleo de procesamiento de audio de LiveMixer.
// C++ puro: sin dependencias de Apple, para poder probarlo fuera del iPad.
#ifndef LIVEDSP_H
#define LIVEDSP_H

#include <atomic>
#include <cmath>
#include <cstring>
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

// Valores que se aplican al seleccionar Gran Hall y Concert.
constexpr ReverbDefaults kGranHallDefaults = {4.0f, 0.35f, 2.0f};
constexpr ReverbDefaults kConcertDefaults  = {2.4f, 0.30f, 3.0f};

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
// Canal completo: EQ de 10 bandas + reverb + fader, con interruptores
// independientes de EQ y reverb (con fundido corto para evitar chasquidos).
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

    std::atomic<float> peak{0.0f};

    // --- Estado del hilo de audio ---
    float smoothGain   = 1.0f;
    float eqSmooth     = 1.0f;   // 1 = EQ activo, 0 = EQ en bypass
    float revSmooth    = 0.0f;   // mezcla de reverb suavizada
    bool  eqIdle       = false;
    bool  revIdle      = true;
    Biquad eq[kNumEQBands];
    MonoReverb reverb;

    ChannelDSP() {
        for (int b = 0; b < kNumEQBands; ++b) eqDB[b].store(0.0f);
    }

    void markAllDirty() { eqDirty.store(true); revDirty.store(true); }

    void resetState() {
        for (int b = 0; b < kNumEQBands; ++b) eq[b].reset();
        reverb.clear();
        smoothGain = 0.0f;
        revSmooth = 0.0f;
        revIdle = true;
    }

    // Procesa "n" muestras de "in" hacia "out" (pueden ser el mismo buffer).
    // Devuelve el pico de salida (después del fader).
    float processBlock(const float *in, float *out, int n, float fs, float smoothCoeff) {
        if (eqDirty.exchange(false)) {
            for (int b = 0; b < kNumEQBands; ++b) {
                eq[b].setPeaking(fs, kEQFreqs[b], 1.414f, eqDB[b].load());
            }
        }
        if (revDirty.exchange(false)) {
            reverb.configure(fs, revStyle.load(), revDecaySec.load(), revPresenceDB.load());
        }

        const float targetGain = enabled.load() ? dbToLinear(faderDB.load()) : 0.0f;
        const float eqTarget   = eqOn.load() ? 1.0f : 0.0f;
        const float revTarget  = revOn.load() ? revMix.load() : 0.0f;
        float pk = 0.0f;
        bool bad = false;

        for (int i = 0; i < n; ++i) {
            float x = in[i];

            // ---- EQ con interruptor ----
            eqSmooth += smoothCoeff * (eqTarget - eqSmooth);
            if (eqTarget == 0.0f && eqSmooth < 0.0005f) {
                eqSmooth = 0.0f;
                if (!eqIdle) { for (int b = 0; b < kNumEQBands; ++b) eq[b].reset(); eqIdle = true; }
            } else {
                eqIdle = false;
                float y = x;
                for (int b = 0; b < kNumEQBands; ++b) y = eq[b].process(y);
                if (eqTarget == 1.0f && eqSmooth > 0.9995f) { eqSmooth = 1.0f; x = y; }
                else x = x + (y - x) * eqSmooth;
            }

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
