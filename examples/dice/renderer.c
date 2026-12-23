#define _GNU_SOURCE
#include <math.h>
#include <poll.h>
#include <pthread.h>
#include <pulse/error.h>
#include <pulse/simple.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/random.h>
#include <time.h>

#define VK_USE_PLATFORM_WAYLAND_KHR
#include <vulkan/vulkan.h>
#include <wayland-client.h>
#include "xdg-shell-client-protocol.h"

#ifndef M_PI
#define M_PI 3.14159265358979323846
#endif

typedef struct { float x, y, z; } Vec3;
typedef struct { float x, y, z, w; } Quat;
typedef struct { float m[16]; } Mat4; // column-major
typedef struct { float pos[3]; float norm[3]; } Vertex;

typedef struct {
    Mat4 mvp;
    Mat4 model;
    float params[4];
} PushData;

static Vec3 v3_add(Vec3 a, Vec3 b) { return (Vec3){ a.x + b.x, a.y + b.y, a.z + b.z }; }
static Vec3 v3_sub(Vec3 a, Vec3 b) { return (Vec3){ a.x - b.x, a.y - b.y, a.z - b.z }; }
static Vec3 v3_scale(Vec3 a, float s) { return (Vec3){ a.x * s, a.y * s, a.z * s }; }
static float v3_dot(Vec3 a, Vec3 b) { return a.x * b.x + a.y * b.y + a.z * b.z; }
static Vec3 v3_cross(Vec3 a, Vec3 b) {
    return (Vec3){ a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x };
}
static float v3_len(Vec3 a) { return sqrtf(v3_dot(a, a)); }
static Vec3 v3_norm(Vec3 a) {
    float l = v3_len(a);
    return l > 1e-6f ? v3_scale(a, 1.0f / l) : (Vec3){ 0, 1, 0 };
}

static Quat q_mul(Quat a, Quat b) {
    return (Quat){
        a.w * b.x + a.x * b.w + a.y * b.z - a.z * b.y,
        a.w * b.y - a.x * b.z + a.y * b.w + a.z * b.x,
        a.w * b.z + a.x * b.y - a.y * b.x + a.z * b.w,
        a.w * b.w - a.x * b.x - a.y * b.y - a.z * b.z,
    };
}
static Quat q_norm(Quat q) {
    float l = sqrtf(q.x * q.x + q.y * q.y + q.z * q.z + q.w * q.w);
    return l > 1e-6f ? (Quat){ q.x / l, q.y / l, q.z / l, q.w / l } : (Quat){ 0, 0, 0, 1 };
}
static Vec3 q_rot(Quat q, Vec3 v) {
    Vec3 u = { q.x, q.y, q.z };
    Vec3 t = v3_scale(v3_cross(u, v), 2.0f);
    return v3_add(v3_add(v, v3_scale(t, q.w)), v3_cross(u, t));
}

static Mat4 mat4_ident(void) {
    Mat4 r = {0};
    r.m[0] = r.m[5] = r.m[10] = r.m[15] = 1.0f;
    return r;
}
static Mat4 mat4_mul(Mat4 a, Mat4 b) {
    Mat4 r = {0};
    for (int c = 0; c < 4; c++) {
        for (int row = 0; row < 4; row++) {
            float sum = 0.0f;
            for (int k = 0; k < 4; k++) sum += a.m[k * 4 + row] * b.m[c * 4 + k];
            r.m[c * 4 + row] = sum;
        }
    }
    return r;
}
static Mat4 mat4_perspective(float fovy, float aspect, float zn, float zf) {
    float f = 1.0f / tanf(fovy * 0.5f);
    Mat4 r = {0};
    r.m[0] = f / aspect;
    r.m[5] = -f; // Vulkan Y-down clip space
    r.m[10] = zf / (zn - zf);
    r.m[11] = -1.0f;
    r.m[14] = (zf * zn) / (zn - zf);
    return r;
}
static Mat4 mat4_lookat(Vec3 eye, Vec3 center, Vec3 up) {
    Vec3 f = v3_norm(v3_sub(center, eye));
    Vec3 s = v3_norm(v3_cross(f, up));
    Vec3 u = v3_cross(s, f);
    Mat4 r = mat4_ident();
    r.m[0] = s.x;  r.m[4] = s.y;  r.m[8]  = s.z;
    r.m[1] = u.x;  r.m[5] = u.y;  r.m[9]  = u.z;
    r.m[2] = -f.x; r.m[6] = -f.y; r.m[10] = -f.z;
    r.m[12] = -v3_dot(s, eye);
    r.m[13] = -v3_dot(u, eye);
    r.m[14] = v3_dot(f, eye);
    return r;
}
static Mat4 mat4_from_quat_pos(Quat q, Vec3 p) {
    float x = q.x, y = q.y, z = q.z, w = q.w;
    Mat4 r = mat4_ident();
    r.m[0] = 1 - 2 * (y * y + z * z); r.m[4] = 2 * (x * y - z * w);     r.m[8]  = 2 * (x * z + y * w);
    r.m[1] = 2 * (x * y + z * w);     r.m[5] = 1 - 2 * (x * x + z * z); r.m[9]  = 2 * (y * z - x * w);
    r.m[2] = 2 * (x * z - y * w);     r.m[6] = 2 * (y * z + x * w);     r.m[10] = 1 - 2 * (x * x + y * y);
    r.m[12] = p.x; r.m[13] = p.y; r.m[14] = p.z;
    return r;
}

static float rand_f32(void) {
    uint32_t v = 0;
    if (getrandom(&v, sizeof(v), 0) != (ssize_t)sizeof(v)) v = (uint32_t)rand();
    return (float)(v & 0xFFFFFFu) / 16777216.0f;
}
static float rand_range(float lo, float hi) { return lo + (hi - lo) * rand_f32(); }
static Quat rand_quat(void) {
    float u1 = rand_f32(), u2 = rand_f32() * 2.0f * (float)M_PI, u3 = rand_f32() * 2.0f * (float)M_PI;
    float s1 = sqrtf(1.0f - u1), s2 = sqrtf(u1);
    return q_norm((Quat){ s1 * sinf(u2), s1 * cosf(u2), s2 * sinf(u3), s2 * cosf(u3) });
}

// ---- Physics state ----
enum { STATE_READY = 0, STATE_ROLLING = 1, STATE_SETTLED = 2 };

typedef struct {
    int state;
    Vec3 pos;
    Vec3 vel;
    Quat rot;
    Vec3 ang_vel;
    float settle_timer;
} DiceState;

static DiceState g_dice;

static void dice_reset(void) {
    g_dice.state = STATE_READY;
    g_dice.pos = (Vec3){ 0.0f, 1.95f, 0.0f };
    g_dice.vel = (Vec3){ 0, 0, 0 };
    g_dice.rot = q_norm((Quat){ 0.22f, 0.35f, -0.14f, 0.90f });
    g_dice.ang_vel = (Vec3){ 0, 0, 0 };
    g_dice.settle_timer = 0.0f;
}

// ---- Procedural modal-synthesis dice audio engine (48 kHz mono) ----
#define AUDIO_SR 48000
#define AUDIO_CHUNK 256
#define MAX_VOICES 8

typedef struct {
    bool active;
    float age;
    float gain;
    float thud_f;
    float thud_phase;
    float crack_f;
    float crack_phase;
    // State-variable bandpass filter for plastic "tok/clack" noise burst
    float bp_low;
    float bp_band;
    float bp_freq;
    float bp_q;
    float burst_env;
    // Optional quiet secondary tap (die corner micro-chatter)
    float tap2_time;
    bool tap2_done;
} ImpactVoice;

static pthread_mutex_t g_audio_mu = PTHREAD_MUTEX_INITIALIZER;
static pthread_t g_audio_thread;
static bool g_audio_started = false;
static volatile bool g_audio_quit = false;
static volatile bool g_audio_muted = true;   // Off / muted by default
static volatile float g_audio_volume = 0.70f;
static volatile float g_roll_energy = 0.0f;
static float g_whoosh_env = 0.0f;
static float g_whoosh_lp = 0.0f;
static float g_scrape_lp = 0.0f;
static uint32_t g_audio_rng = 0x9E3779B9u;
static uint64_t g_last_impact_ns = 0;
static ImpactVoice g_voices[MAX_VOICES];

static float audio_noise(void) {
    uint32_t x = g_audio_rng;
    x ^= x << 13; x ^= x >> 17; x ^= x << 5;
    g_audio_rng = x;
    return ((float)(x & 0xFFFFu) / 32767.5f) - 1.0f;
}

static void audio_trigger_impact(float speed, uint64_t now) {
    if (now - g_last_impact_ns < 20000000ull) return; // 20 ms rate limit
    float gain = fminf(fmaxf((speed - 0.14f) / 6.5f, 0.0f), 1.0f);
    if (gain < 0.025f) return;
    g_last_impact_ns = now;

    pthread_mutex_lock(&g_audio_mu);
    int slot = 0;
    float oldest = -1.0f;
    for (int i = 0; i < MAX_VOICES; i++) {
        if (!g_voices[i].active) { slot = i; break; }
        if (g_voices[i].age > oldest) { oldest = g_voices[i].age; slot = i; }
    }
    ImpactVoice *v = &g_voices[slot];
    memset(v, 0, sizeof(*v));
    v->active = true;
    v->gain = gain;
    float r1 = (audio_noise() + 1.0f) * 0.5f;
    float r2 = (audio_noise() + 1.0f) * 0.5f;
    // Slightly inelastic 16 mm solid acrylic die on a matte table:
    // warmer/less peaky contact spectrum, softer gentle bounces, no razor-sharp spike.
    v->gain = powf(gain, 1.35f);
    v->thud_f = 220.0f + r1 * 130.0f;       // muted low-mid table absorption
    v->crack_f = 980.0f + r2 * 640.0f;      // warm damped plastic tap (not bright/peaky)
    v->bp_freq = (1600.0f + r1 * 2000.0f) / (float)AUDIO_SR; // warmer 1.6-3.6 kHz clack
    v->bp_q = 0.72f + r2 * 0.35f;           // rounder, less sharp/peaky
    v->burst_env = 1.0f;
    v->tap2_time = (gain > 0.22f) ? (0.005f + r2 * 0.007f) : 99.0f;
    v->tap2_done = false;
    pthread_mutex_unlock(&g_audio_mu);
}

static void audio_trigger_throw(void) {
    pthread_mutex_lock(&g_audio_mu);
    g_whoosh_env = 1.0f;
    pthread_mutex_unlock(&g_audio_mu);
}

static void *audio_thread_fn(void *arg) {
    (void)arg;
    pa_sample_spec ss = { .format = PA_SAMPLE_S16LE, .rate = AUDIO_SR, .channels = 1 };
    pa_buffer_attr attr = {
        .maxlength = AUDIO_CHUNK * 4 * sizeof(int16_t),
        .tlength = AUDIO_CHUNK * 2 * sizeof(int16_t),
        .prebuf = (uint32_t)-1, .minreq = (uint32_t)-1, .fragsize = (uint32_t)-1,
    };
    int err = 0;
    pa_simple *pa = pa_simple_new(NULL, "Hashed Dice", PA_STREAM_PLAYBACK, NULL, "dice", &ss, NULL, &attr, &err);
    if (!pa) return NULL;

    int16_t buf[AUDIO_CHUNK];
    float master = 0.0f;
    const float inv_sr = 1.0f / (float)AUDIO_SR;
    const float two_pi = 6.2831853f;

    while (!g_audio_quit) {
        float target = g_audio_muted ? 0.0f : g_audio_volume;
        float roll_e = g_roll_energy;

        pthread_mutex_lock(&g_audio_mu);
        for (int s = 0; s < AUDIO_CHUNK; s++) {
            master += (target - master) * 0.004f; // smooth anti-pop ramp
            float out = 0.0f;

            for (int i = 0; i < MAX_VOICES; i++) {
                ImpactVoice *v = &g_voices[i];
                if (!v->active) continue;
                float sample = 0.0f;

                // Subtle edge-to-face micro-bounce re-excites the short tick once
                if (!v->tap2_done && v->age >= v->tap2_time) {
                    v->tap2_done = true;
                    v->burst_env = 0.38f;
                }

                // Softened attack ramp (~0.35 ms) avoids razor-sharp elastic spike
                float att = fminf(v->age * 2800.0f, 1.0f);

                // 1. Muted, damped table-surface absorption (~14 ms)
                v->thud_phase += two_pi * v->thud_f * inv_sr;
                float thud_env = expf(-190.0f * v->age) * att;
                sample += sinf(v->thud_phase) * thud_env * 0.28f;

                // 2. Warm damped plastic tap (~5 ms)
                v->crack_phase += two_pi * v->crack_f * inv_sr;
                float crack_env = expf(-460.0f * v->age) * att;
                sample += sinf(v->crack_phase) * crack_env * 0.22f;

                // 3. Rounder bandpass-filtered noise clack (~2 ms, 1.6-3.6 kHz)
                if (v->burst_env > 0.002f) {
                    float n = audio_noise();
                    float f = two_pi * v->bp_freq;
                    if (f > 0.70f) f = 0.70f;
                    v->bp_low += f * v->bp_band;
                    float high = n - v->bp_low - v->bp_q * v->bp_band;
                    v->bp_band += f * high;
                    sample += (v->bp_band * 1.05f + high * 0.12f) * v->burst_env * att;
                    v->burst_env *= 0.980f; // ~2 ms decay @ 48 kHz
                }

                // Gentle inelastic soft compression tames harsh peaks
                out += tanhf(sample * 1.25f) * v->gain * 0.85f;
                v->age += inv_sr;
                if (v->age > 0.048f) v->active = false;
            }

            // Soft throw air whoosh
            if (g_whoosh_env > 0.001f) {
                float n = audio_noise();
                g_whoosh_lp += (n - g_whoosh_lp) * 0.09f;
                out += g_whoosh_lp * g_whoosh_env * 0.06f;
                g_whoosh_env *= 0.99945f;
            }
            (void)roll_e;
            (void)g_scrape_lp;

            // Soft limiter + master volume
            float x = out * master * 0.92f;
            if (x > 0.98f) x = 0.98f;
            else if (x < -0.98f) x = -0.98f;
            buf[s] = (int16_t)(x * 32767.0f);
        }
        pthread_mutex_unlock(&g_audio_mu);

        if (pa_simple_write(pa, buf, sizeof(buf), &err) < 0) break;
    }

    pa_simple_free(pa);
    return NULL;
}

static void dice_throw(void) {
    if (g_dice.state != STATE_READY) return;
    g_dice.state = STATE_ROLLING;
    audio_trigger_throw();
    // Spawn behind the camera (camera is at z=6.2, y=3.1) so the die flies in from out of view
    g_dice.pos = (Vec3){ rand_range(-1.3f, 1.3f), rand_range(2.6f, 3.3f), rand_range(6.8f, 7.6f) };
    g_dice.vel = (Vec3){
        -g_dice.pos.x * 0.45f + rand_range(-0.6f, 0.6f),
        rand_range(0.8f, 1.8f),
        rand_range(-7.6f, -5.8f),
    };
    g_dice.rot = rand_quat();
    g_dice.ang_vel = (Vec3){ rand_range(-14.0f, 14.0f), rand_range(-11.0f, 11.0f), rand_range(-14.0f, 14.0f) };
    g_dice.settle_timer = 0.0f;
}

static uint64_t now_ns(void);

static void dice_step(float dt) {
    if (g_dice.state != STATE_ROLLING) return;
    const int substeps = 8;
    const float h = dt / (float)substeps;
    const float half = 0.5f;
    const float inv_mass = 1.0f;
    const float inv_inertia = 6.0f; // solid cube I = (1/6) m s^2, s=1
    const Vec3 corners[8] = {
        { -half, -half, -half }, { half, -half, -half }, { -half, half, -half }, { half, half, -half },
        { -half, -half,  half }, { half, -half,  half }, { -half, half,  half }, { half, half,  half },
    };

    for (int s = 0; s < substeps; s++) {
        g_dice.vel.y += -11.5f * h;
        g_dice.pos = v3_add(g_dice.pos, v3_scale(g_dice.vel, h));

        Quat omega = { g_dice.ang_vel.x, g_dice.ang_vel.y, g_dice.ang_vel.z, 0.0f };
        Quat dq = q_mul(omega, g_dice.rot);
        g_dice.rot.x += 0.5f * dq.x * h;
        g_dice.rot.y += 0.5f * dq.y * h;
        g_dice.rot.z += 0.5f * dq.z * h;
        g_dice.rot.w += 0.5f * dq.w * h;
        g_dice.rot = q_norm(g_dice.rot);

        float max_pen = 0.0f;
        int contacts = 0;
        float max_impact_v = 0.0f;
        float max_slide_v = 0.0f;
        for (int i = 0; i < 8; i++) {
            Vec3 r = q_rot(g_dice.rot, corners[i]);
            float wy = g_dice.pos.y + r.y;
            if (wy < 0.0f) {
                float pen = -wy;
                if (pen > max_pen) max_pen = pen;
                contacts++;
                Vec3 v_pt = v3_add(g_dice.vel, v3_cross(g_dice.ang_vel, r));
                float slide_s = sqrtf(v_pt.x * v_pt.x + v_pt.z * v_pt.z);
                if (slide_s > max_slide_v) max_slide_v = slide_s;
                if (v_pt.y < 0.0f) {
                    if (-v_pt.y > max_impact_v) max_impact_v = -v_pt.y;
                    Vec3 n = { 0, 1, 0 };
                    Vec3 rn = v3_cross(r, n);
                    float denom = inv_mass + v3_dot(rn, rn) * inv_inertia;
                    float e = (v_pt.y < -0.8f) ? 0.38f : 0.0f;
                    float jn = -(1.0f + e) * v_pt.y / denom;
                    g_dice.vel.y += jn * inv_mass;
                    g_dice.ang_vel = v3_add(g_dice.ang_vel, v3_scale(rn, jn * inv_inertia));

                    // Tangential friction
                    Vec3 vt = { v_pt.x, 0.0f, v_pt.z };
                    float vtl = v3_len(vt);
                    if (vtl > 1e-4f) {
                        Vec3 t = v3_scale(vt, 1.0f / vtl);
                        Vec3 rt = v3_cross(r, t);
                        float dt_denom = inv_mass + v3_dot(rt, rt) * inv_inertia;
                        float jt = -vtl / dt_denom;
                        float max_jt = 0.55f * jn;
                        if (jt < -max_jt) jt = -max_jt;
                        if (jt > max_jt) jt = max_jt;
                        g_dice.vel = v3_add(g_dice.vel, v3_scale(t, jt * inv_mass));
                        g_dice.ang_vel = v3_add(g_dice.ang_vel, v3_scale(rt, jt * inv_inertia));
                    }
                }
            }
        }
        if (max_impact_v > 0.14f) audio_trigger_impact(max_impact_v, now_ns());
        g_roll_energy = (contacts > 0) ? fminf(max_slide_v / 3.5f, 1.0f) : 0.0f;
        if (max_pen > 0.0f) g_dice.pos.y += max_pen * 0.85f;
        float lin_damp = (contacts > 0) ? 0.992f : 0.9992f;
        float ang_damp = (contacts > 0) ? 0.988f : 0.9990f;
        g_dice.vel = v3_scale(g_dice.vel, lin_damp);
        g_dice.ang_vel = v3_scale(g_dice.ang_vel, ang_damp);
    }

    // Keep inside spotlight pool bounds gently
    if (fabsf(g_dice.pos.x) > 2.3f) { g_dice.pos.x = (g_dice.pos.x > 0 ? 2.3f : -2.3f); g_dice.vel.x *= -0.5f; }
    if (fabsf(g_dice.pos.z) > 2.0f) { g_dice.pos.z = (g_dice.pos.z > 0 ? 2.0f : -2.0f); g_dice.vel.z *= -0.5f; }

    float speed = v3_len(g_dice.vel);
    float aspeed = v3_len(g_dice.ang_vel);
    if (speed < 0.05f && aspeed < 0.12f && g_dice.pos.y < 0.62f) {
        g_dice.settle_timer += dt;
        if (g_dice.settle_timer > 0.35f) {
            g_dice.vel = (Vec3){ 0, 0, 0 };
            g_dice.ang_vel = (Vec3){ 0, 0, 0 };
            g_roll_energy = 0.0f;
            g_dice.state = STATE_SETTLED;
        }
    } else {
        g_dice.settle_timer = 0.0f;
    }
}

// ---- Wayland globals ----
static struct wl_display *g_dpy = NULL;
static struct wl_registry *g_registry = NULL;
static struct wl_compositor *g_compositor = NULL;
static struct xdg_wm_base *g_wm_base = NULL;
static struct wl_seat *g_seat = NULL;
static struct wl_pointer *g_pointer = NULL;
static struct wl_surface *g_surface = NULL;
static struct xdg_surface *g_xdg_surface = NULL;
static struct xdg_toplevel *g_xdg_toplevel = NULL;
static bool g_running = true;
static bool g_configured = false;
static bool g_resized = false;
static uint32_t g_width = 1280, g_height = 720;
static double g_pointer_x = 0.0, g_pointer_y = 0.0;
static bool g_rtx = false;
static bool g_audio_dragging_vol = false;

static void set_volume_from_x(double px) {
    double aud_x = (double)g_width - 136.0;
    double bar_start = aud_x + 38.0;
    double bar_span = 60.0; // 5 bars spanning ~60 px
    float v = (float)((px - bar_start) / bar_span);
    if (v < 0.0f) v = 0.0f;
    if (v > 1.0f) v = 1.0f;
    g_audio_volume = v;
    g_audio_muted = (v < 0.02f);
}

static void xdg_wm_base_ping(void *data, struct xdg_wm_base *wm, uint32_t serial) {
    (void)data; xdg_wm_base_pong(wm, serial);
}
static const struct xdg_wm_base_listener g_wm_base_listener = { .ping = xdg_wm_base_ping };

static void xdg_surface_configure(void *data, struct xdg_surface *xs, uint32_t serial) {
    (void)data; xdg_surface_ack_configure(xs, serial); g_configured = true;
}
static const struct xdg_surface_listener g_xdg_surface_listener = { .configure = xdg_surface_configure };

static void xdg_toplevel_configure(void *data, struct xdg_toplevel *tl, int32_t w, int32_t h, struct wl_array *states) {
    (void)data; (void)tl; (void)states;
    if (w > 0 && h > 0 && ((uint32_t)w != g_width || (uint32_t)h != g_height)) {
        g_width = (uint32_t)w;
        g_height = (uint32_t)h;
        g_resized = true;
    }
}
static void xdg_toplevel_close(void *data, struct xdg_toplevel *tl) {
    (void)data; (void)tl; g_running = false;
}
static const struct xdg_toplevel_listener g_xdg_toplevel_listener = {
    .configure = xdg_toplevel_configure,
    .close = xdg_toplevel_close,
};

static void pointer_enter(void *d, struct wl_pointer *p, uint32_t s, struct wl_surface *sf, wl_fixed_t sx, wl_fixed_t sy) {
    (void)d; (void)p; (void)s; (void)sf; (void)sx; (void)sy;
}
static void pointer_leave(void *d, struct wl_pointer *p, uint32_t s, struct wl_surface *sf) {
    (void)d; (void)p; (void)s; (void)sf;
}
static void pointer_motion(void *d, struct wl_pointer *p, uint32_t t, wl_fixed_t sx, wl_fixed_t sy) {
    (void)d; (void)p; (void)t;
    g_pointer_x = wl_fixed_to_double(sx);
    g_pointer_y = wl_fixed_to_double(sy);
    if (g_audio_dragging_vol) set_volume_from_x(g_pointer_x);
}
static void pointer_button(void *d, struct wl_pointer *p, uint32_t s, uint32_t t, uint32_t button, uint32_t state) {
    (void)d; (void)p; (void)s; (void)t;
    if (button == 0x110 && state == WL_POINTER_BUTTON_STATE_RELEASED) {
        g_audio_dragging_vol = false;
        return;
    }
    if (state == WL_POINTER_BUTTON_STATE_PRESSED) {
        if (button == 0x110) { // BTN_LEFT
            double btn_x = (double)g_width - 136.0;
            // 1. RTX toggle button
            if (g_pointer_x >= btn_x && g_pointer_x <= btn_x + 112.0 &&
                g_pointer_y >= 54.0 && g_pointer_y <= 80.0) {
                g_rtx = !g_rtx;
            // 2. Audio speaker icon (mute / unmute)
            } else if (g_pointer_x >= btn_x && g_pointer_x <= btn_x + 34.0 &&
                       g_pointer_y >= 88.0 && g_pointer_y <= 114.0) {
                g_audio_muted = !g_audio_muted;
                if (!g_audio_muted && g_audio_volume < 0.05f) g_audio_volume = 0.50f;
            // 3. Audio volume bars (click or drag)
            } else if (g_pointer_x > btn_x + 34.0 && g_pointer_x <= btn_x + 112.0 &&
                       g_pointer_y >= 88.0 && g_pointer_y <= 114.0) {
                g_audio_dragging_vol = true;
                set_volume_from_x(g_pointer_x);
            } else {
                dice_throw();
            }
        } else if (button == 0x111) {
            dice_reset(); // BTN_RIGHT
        }
    }
}
static void pointer_axis(void *d, struct wl_pointer *p, uint32_t t, uint32_t a, wl_fixed_t v) {
    (void)d; (void)p; (void)t; (void)a; (void)v;
}
static void pointer_frame(void *d, struct wl_pointer *p) { (void)d; (void)p; }
static void pointer_axis_source(void *d, struct wl_pointer *p, uint32_t s) { (void)d; (void)p; (void)s; }
static void pointer_axis_stop(void *d, struct wl_pointer *p, uint32_t t, uint32_t a) { (void)d; (void)p; (void)t; (void)a; }
static void pointer_axis_discrete(void *d, struct wl_pointer *p, uint32_t a, int32_t v) { (void)d; (void)p; (void)a; (void)v; }

static const struct wl_pointer_listener g_pointer_listener = {
    .enter = pointer_enter, .leave = pointer_leave, .motion = pointer_motion,
    .button = pointer_button, .axis = pointer_axis, .frame = pointer_frame,
    .axis_source = pointer_axis_source, .axis_stop = pointer_axis_stop, .axis_discrete = pointer_axis_discrete,
};

static void seat_capabilities(void *d, struct wl_seat *seat, uint32_t caps) {
    (void)d;
    if ((caps & WL_SEAT_CAPABILITY_POINTER) && !g_pointer) {
        g_pointer = wl_seat_get_pointer(seat);
        wl_pointer_add_listener(g_pointer, &g_pointer_listener, NULL);
    }
}
static void seat_name(void *d, struct wl_seat *seat, const char *name) { (void)d; (void)seat; (void)name; }
static const struct wl_seat_listener g_seat_listener = { .capabilities = seat_capabilities, .name = seat_name };

static void registry_global(void *d, struct wl_registry *reg, uint32_t id, const char *iface, uint32_t ver) {
    (void)d; (void)ver;
    if (strcmp(iface, wl_compositor_interface.name) == 0) {
        g_compositor = wl_registry_bind(reg, id, &wl_compositor_interface, 4);
    } else if (strcmp(iface, xdg_wm_base_interface.name) == 0) {
        g_wm_base = wl_registry_bind(reg, id, &xdg_wm_base_interface, 1);
        xdg_wm_base_add_listener(g_wm_base, &g_wm_base_listener, NULL);
    } else if (strcmp(iface, wl_seat_interface.name) == 0) {
        g_seat = wl_registry_bind(reg, id, &wl_seat_interface, 1);
        wl_seat_add_listener(g_seat, &g_seat_listener, NULL);
    }
}
static void registry_global_remove(void *d, struct wl_registry *reg, uint32_t id) { (void)d; (void)reg; (void)id; }
static const struct wl_registry_listener g_registry_listener = {
    .global = registry_global, .global_remove = registry_global_remove,
};

// ---- Rounded cube procedural mesh generator ----
static void build_rounded_cube(Vertex **out_verts, uint32_t *out_vcount, uint32_t **out_inds, uint32_t *out_icount) {
    const int N = 18;
    const float half = 0.5f;
    const float radius = 0.11f;
    const float inner = half - radius;
    const Vec3 axes[6][3] = {
        { { 1, 0, 0 }, { 0, 1, 0 }, { 0, 0, 1 } },   // +Z
        { { -1, 0, 0 }, { 0, 1, 0 }, { 0, 0, -1 } }, // -Z
        { { 0, 0, -1 }, { 0, 1, 0 }, { 1, 0, 0 } },  // +X
        { { 0, 0, 1 }, { 0, 1, 0 }, { -1, 0, 0 } },  // -X
        { { 1, 0, 0 }, { 0, 0, -1 }, { 0, 1, 0 } },  // +Y
        { { 1, 0, 0 }, { 0, 0, 1 }, { 0, -1, 0 } },  // -Y
    };

    uint32_t vc = 6 * (N + 1) * (N + 1);
    uint32_t ic = 6 * N * N * 6;
    Vertex *verts = calloc(vc, sizeof(Vertex));
    uint32_t *inds = calloc(ic, sizeof(uint32_t));
    uint32_t vi = 0, ii = 0;

    for (int f = 0; f < 6; f++) {
        uint32_t base = vi;
        Vec3 ax = axes[f][0], ay = axes[f][1], az = axes[f][2];
        for (int j = 0; j <= N; j++) {
            float v = ((float)j / (float)N) * 2.0f - 1.0f;
            for (int i = 0; i <= N; i++) {
                float u = ((float)i / (float)N) * 2.0f - 1.0f;
                Vec3 p = v3_add(v3_add(v3_scale(ax, u * half), v3_scale(ay, v * half)), v3_scale(az, half));
                Vec3 clamped = {
                    fmaxf(-inner, fminf(inner, p.x)),
                    fmaxf(-inner, fminf(inner, p.y)),
                    fmaxf(-inner, fminf(inner, p.z)),
                };
                Vec3 n = v3_norm(v3_sub(p, clamped));
                Vec3 rp = v3_add(clamped, v3_scale(n, radius));
                verts[vi++] = (Vertex){ { rp.x, rp.y, rp.z }, { n.x, n.y, n.z } };
            }
        }
        for (int j = 0; j < N; j++) {
            for (int i = 0; i < N; i++) {
                uint32_t a = base + j * (N + 1) + i;
                uint32_t b = a + 1;
                uint32_t c = a + (N + 1);
                uint32_t d = c + 1;
                inds[ii++] = a; inds[ii++] = b; inds[ii++] = d;
                inds[ii++] = a; inds[ii++] = d; inds[ii++] = c;
            }
        }
    }
    *out_verts = verts; *out_vcount = vc;
    *out_inds = inds; *out_icount = ic;
}

// ---- Vulkan helpers ----
static uint32_t find_mem_type(VkPhysicalDevice pd, uint32_t bits, VkMemoryPropertyFlags props) {
    VkPhysicalDeviceMemoryProperties mp;
    vkGetPhysicalDeviceMemoryProperties(pd, &mp);
    for (uint32_t i = 0; i < mp.memoryTypeCount; i++) {
        if ((bits & (1u << i)) && (mp.memoryTypes[i].propertyFlags & props) == props) return i;
    }
    return 0;
}

static uint8_t *read_file(const char *path, size_t *out_len) {
    FILE *f = fopen(path, "rb");
    if (!f) { fprintf(stderr, "missing shader: %s\n", path); return NULL; }
    fseek(f, 0, SEEK_END);
    long sz = ftell(f);
    fseek(f, 0, SEEK_SET);
    uint8_t *buf = malloc((size_t)sz);
    if (fread(buf, 1, (size_t)sz, f) != (size_t)sz) { free(buf); fclose(f); return NULL; }
    fclose(f);
    *out_len = (size_t)sz;
    return buf;
}

static VkShaderModule load_shader(VkDevice dev, const char *path) {
    size_t len = 0;
    uint8_t *code = read_file(path, &len);
    if (!code) return VK_NULL_HANDLE;
    VkShaderModuleCreateInfo ci = { .sType = VK_STRUCTURE_TYPE_SHADER_MODULE_CREATE_INFO, .codeSize = len, .pCode = (const uint32_t *)code };
    VkShaderModule mod = VK_NULL_HANDLE;
    vkCreateShaderModule(dev, &ci, NULL, &mod);
    free(code);
    return mod;
}

static void create_buffer(VkDevice dev, VkPhysicalDevice pd, VkDeviceSize sz, VkBufferUsageFlags usage,
                          VkBuffer *buf, VkDeviceMemory *mem, const void *src) {
    VkBufferCreateInfo bci = { .sType = VK_STRUCTURE_TYPE_BUFFER_CREATE_INFO, .size = sz, .usage = usage, .sharingMode = VK_SHARING_MODE_EXCLUSIVE };
    vkCreateBuffer(dev, &bci, NULL, buf);
    VkMemoryRequirements mr;
    vkGetBufferMemoryRequirements(dev, *buf, &mr);
    VkMemoryAllocateInfo mai = {
        .sType = VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO,
        .allocationSize = mr.size,
        .memoryTypeIndex = find_mem_type(pd, mr.memoryTypeBits, VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT | VK_MEMORY_PROPERTY_HOST_COHERENT_BIT),
    };
    vkAllocateMemory(dev, &mai, NULL, mem);
    vkBindBufferMemory(dev, *buf, *mem, 0);
    if (src) {
        void *p = NULL;
        vkMapMemory(dev, *mem, 0, sz, 0, &p);
        memcpy(p, src, (size_t)sz);
        vkUnmapMemory(dev, *mem);
    }
}

static VkPipeline make_pipeline(VkDevice dev, VkRenderPass rp, VkPipelineLayout layout,
                                VkShaderModule vs, VkShaderModule fs,
                                VkSampleCountFlagBits samples,
                                bool has_verts, bool depth_test, bool depth_write, bool blend, VkCullModeFlags cull) {
    VkPipelineShaderStageCreateInfo stages[2] = {
        { .sType = VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO, .stage = VK_SHADER_STAGE_VERTEX_BIT, .module = vs, .pName = "main" },
        { .sType = VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO, .stage = VK_SHADER_STAGE_FRAGMENT_BIT, .module = fs, .pName = "main" },
    };
    VkVertexInputBindingDescription bind = { .binding = 0, .stride = sizeof(Vertex), .inputRate = VK_VERTEX_INPUT_RATE_VERTEX };
    VkVertexInputAttributeDescription attrs[2] = {
        { .location = 0, .binding = 0, .format = VK_FORMAT_R32G32B32_SFLOAT, .offset = 0 },
        { .location = 1, .binding = 0, .format = VK_FORMAT_R32G32B32_SFLOAT, .offset = sizeof(float) * 3 },
    };
    VkPipelineVertexInputStateCreateInfo vi = {
        .sType = VK_STRUCTURE_TYPE_PIPELINE_VERTEX_INPUT_STATE_CREATE_INFO,
        .vertexBindingDescriptionCount = has_verts ? 1u : 0u,
        .pVertexBindingDescriptions = has_verts ? &bind : NULL,
        .vertexAttributeDescriptionCount = has_verts ? 2u : 0u,
        .pVertexAttributeDescriptions = has_verts ? attrs : NULL,
    };
    VkPipelineInputAssemblyStateCreateInfo ia = { .sType = VK_STRUCTURE_TYPE_PIPELINE_INPUT_ASSEMBLY_STATE_CREATE_INFO, .topology = VK_PRIMITIVE_TOPOLOGY_TRIANGLE_LIST };
    VkPipelineViewportStateCreateInfo vp = { .sType = VK_STRUCTURE_TYPE_PIPELINE_VIEWPORT_STATE_CREATE_INFO, .viewportCount = 1, .scissorCount = 1 };
    VkPipelineRasterizationStateCreateInfo rs = {
        .sType = VK_STRUCTURE_TYPE_PIPELINE_RASTERIZATION_STATE_CREATE_INFO,
        .polygonMode = VK_POLYGON_MODE_FILL,
        .cullMode = cull,
        .frontFace = VK_FRONT_FACE_COUNTER_CLOCKWISE,
        .lineWidth = 1.0f,
    };
    VkPipelineMultisampleStateCreateInfo ms = { .sType = VK_STRUCTURE_TYPE_PIPELINE_MULTISAMPLE_STATE_CREATE_INFO, .rasterizationSamples = samples };
    VkPipelineDepthStencilStateCreateInfo ds = {
        .sType = VK_STRUCTURE_TYPE_PIPELINE_DEPTH_STENCIL_STATE_CREATE_INFO,
        .depthTestEnable = depth_test ? VK_TRUE : VK_FALSE,
        .depthWriteEnable = depth_write ? VK_TRUE : VK_FALSE,
        .depthCompareOp = VK_COMPARE_OP_LESS,
    };
    VkPipelineColorBlendAttachmentState cba = {
        .blendEnable = blend ? VK_TRUE : VK_FALSE,
        .srcColorBlendFactor = VK_BLEND_FACTOR_SRC_ALPHA,
        .dstColorBlendFactor = VK_BLEND_FACTOR_ONE_MINUS_SRC_ALPHA,
        .colorBlendOp = VK_BLEND_OP_ADD,
        .srcAlphaBlendFactor = VK_BLEND_FACTOR_ONE,
        .dstAlphaBlendFactor = VK_BLEND_FACTOR_ZERO,
        .alphaBlendOp = VK_BLEND_OP_ADD,
        .colorWriteMask = VK_COLOR_COMPONENT_R_BIT | VK_COLOR_COMPONENT_G_BIT | VK_COLOR_COMPONENT_B_BIT | VK_COLOR_COMPONENT_A_BIT,
    };
    VkPipelineColorBlendStateCreateInfo cb = { .sType = VK_STRUCTURE_TYPE_PIPELINE_COLOR_BLEND_STATE_CREATE_INFO, .attachmentCount = 1, .pAttachments = &cba };
    VkDynamicState dyn_states[2] = { VK_DYNAMIC_STATE_VIEWPORT, VK_DYNAMIC_STATE_SCISSOR };
    VkPipelineDynamicStateCreateInfo dyn = { .sType = VK_STRUCTURE_TYPE_PIPELINE_DYNAMIC_STATE_CREATE_INFO, .dynamicStateCount = 2, .pDynamicStates = dyn_states };
    VkGraphicsPipelineCreateInfo pci = {
        .sType = VK_STRUCTURE_TYPE_GRAPHICS_PIPELINE_CREATE_INFO,
        .stageCount = 2, .pStages = stages,
        .pVertexInputState = &vi, .pInputAssemblyState = &ia, .pViewportState = &vp,
        .pRasterizationState = &rs, .pMultisampleState = &ms, .pDepthStencilState = &ds,
        .pColorBlendState = &cb, .pDynamicState = &dyn,
        .layout = layout, .renderPass = rp, .subpass = 0,
    };
    VkPipeline pipe = VK_NULL_HANDLE;
    vkCreateGraphicsPipelines(dev, VK_NULL_HANDLE, 1, &pci, NULL, &pipe);
    return pipe;
}

static uint64_t now_ns(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (uint64_t)ts.tv_sec * 1000000000ull + (uint64_t)ts.tv_nsec;
}

int hashed_dice_run(void) {
    dice_reset();
    g_dpy = wl_display_connect(NULL);
    if (!g_dpy) { fprintf(stderr, "Failed to connect to Wayland display\n"); return 1; }
    g_registry = wl_display_get_registry(g_dpy);
    wl_registry_add_listener(g_registry, &g_registry_listener, NULL);
    wl_display_roundtrip(g_dpy);
    if (!g_compositor || !g_wm_base) { fprintf(stderr, "Missing Wayland compositor or xdg_wm_base\n"); return 1; }

    g_surface = wl_compositor_create_surface(g_compositor);
    g_xdg_surface = xdg_wm_base_get_xdg_surface(g_wm_base, g_surface);
    xdg_surface_add_listener(g_xdg_surface, &g_xdg_surface_listener, NULL);
    g_xdg_toplevel = xdg_surface_get_toplevel(g_xdg_surface);
    xdg_toplevel_add_listener(g_xdg_toplevel, &g_xdg_toplevel_listener, NULL);
    xdg_toplevel_set_title(g_xdg_toplevel, "Hashed — 3D Rounded Dice");
    wl_surface_commit(g_surface);
    while (!g_configured && g_running) wl_display_roundtrip(g_dpy);

    // Vulkan instance
    const char *inst_exts[] = { VK_KHR_SURFACE_EXTENSION_NAME, VK_KHR_WAYLAND_SURFACE_EXTENSION_NAME };
    VkApplicationInfo app = { .sType = VK_STRUCTURE_TYPE_APPLICATION_INFO, .pApplicationName = "HashedDice", .apiVersion = VK_API_VERSION_1_3 };
    VkInstanceCreateInfo ici = {
        .sType = VK_STRUCTURE_TYPE_INSTANCE_CREATE_INFO, .pApplicationInfo = &app,
        .enabledExtensionCount = 2, .ppEnabledExtensionNames = inst_exts,
    };
    VkInstance inst = VK_NULL_HANDLE;
    if (vkCreateInstance(&ici, NULL, &inst) != VK_SUCCESS) { fprintf(stderr, "vkCreateInstance failed\n"); return 1; }

    VkWaylandSurfaceCreateInfoKHR sci = {
        .sType = VK_STRUCTURE_TYPE_WAYLAND_SURFACE_CREATE_INFO_KHR, .display = g_dpy, .surface = g_surface,
    };
    VkSurfaceKHR vk_surface = VK_NULL_HANDLE;
    if (vkCreateWaylandSurfaceKHR(inst, &sci, NULL, &vk_surface) != VK_SUCCESS) { fprintf(stderr, "vkCreateWaylandSurfaceKHR failed\n"); return 1; }

    uint32_t pcount = 0;
    vkEnumeratePhysicalDevices(inst, &pcount, NULL);
    VkPhysicalDevice pdevs[8];
    if (pcount > 8) pcount = 8;
    vkEnumeratePhysicalDevices(inst, &pcount, pdevs);

    // Prefer dedicated/discrete GPU (e.g. NVIDIA RTX 3070 Ti) over integrated GPU.
    VkPhysicalDevice pd = VK_NULL_HANDLE;
    uint32_t qfam = 0;
    int best_score = -1;
    char best_name[VK_MAX_PHYSICAL_DEVICE_NAME_SIZE] = "unknown";
    for (uint32_t di = 0; di < pcount; di++) {
        uint32_t qc = 0;
        vkGetPhysicalDeviceQueueFamilyProperties(pdevs[di], &qc, NULL);
        VkQueueFamilyProperties qp[16];
        if (qc > 16) qc = 16;
        vkGetPhysicalDeviceQueueFamilyProperties(pdevs[di], &qc, qp);
        int found_q = -1;
        for (uint32_t i = 0; i < qc; i++) {
            VkBool32 present = VK_FALSE;
            vkGetPhysicalDeviceSurfaceSupportKHR(pdevs[di], i, vk_surface, &present);
            if ((qp[i].queueFlags & VK_QUEUE_GRAPHICS_BIT) && present) { found_q = (int)i; break; }
        }
        if (found_q < 0) continue;
        VkPhysicalDeviceProperties props;
        vkGetPhysicalDeviceProperties(pdevs[di], &props);
        int score = 1;
        if (props.deviceType == VK_PHYSICAL_DEVICE_TYPE_DISCRETE_GPU) score = 1000;
        else if (props.deviceType == VK_PHYSICAL_DEVICE_TYPE_INTEGRATED_GPU) score = 100;
        if (score > best_score) {
            best_score = score;
            pd = pdevs[di];
            qfam = (uint32_t)found_q;
            strncpy(best_name, props.deviceName, sizeof(best_name) - 1);
            best_name[sizeof(best_name) - 1] = '\0';
        }
    }
    if (pd == VK_NULL_HANDLE) { fprintf(stderr, "No suitable Vulkan GPU found\n"); return 1; }
    fprintf(stderr, "Using GPU: %s\n", best_name);

    float qprio = 1.0f;
    VkDeviceQueueCreateInfo qci = { .sType = VK_STRUCTURE_TYPE_DEVICE_QUEUE_CREATE_INFO, .queueFamilyIndex = qfam, .queueCount = 1, .pQueuePriorities = &qprio };
    const char *dev_exts[] = { VK_KHR_SWAPCHAIN_EXTENSION_NAME };
    VkDeviceCreateInfo dci = {
        .sType = VK_STRUCTURE_TYPE_DEVICE_CREATE_INFO, .queueCreateInfoCount = 1, .pQueueCreateInfos = &qci,
        .enabledExtensionCount = 1, .ppEnabledExtensionNames = dev_exts,
    };
    VkDevice dev = VK_NULL_HANDLE;
    vkCreateDevice(pd, &dci, NULL, &dev);
    VkQueue queue = VK_NULL_HANDLE;
    vkGetDeviceQueue(dev, qfam, 0, &queue);

    // Swapchain
    VkSurfaceCapabilitiesKHR caps;
    vkGetPhysicalDeviceSurfaceCapabilitiesKHR(pd, vk_surface, &caps);
    VkExtent2D extent = { g_width, g_height };
    uint32_t img_count = caps.minImageCount + 1;
    if (caps.maxImageCount > 0 && img_count > caps.maxImageCount) img_count = caps.maxImageCount;

    uint32_t fmt_count = 0;
    vkGetPhysicalDeviceSurfaceFormatsKHR(pd, vk_surface, &fmt_count, NULL);
    VkSurfaceFormatKHR fmts[32];
    if (fmt_count > 32) fmt_count = 32;
    vkGetPhysicalDeviceSurfaceFormatsKHR(pd, vk_surface, &fmt_count, fmts);
    VkSurfaceFormatKHR sfmt = fmts[0];
    for (uint32_t i = 0; i < fmt_count; i++) {
        if (fmts[i].format == VK_FORMAT_B8G8R8A8_UNORM || fmts[i].format == VK_FORMAT_B8G8R8A8_SRGB) {
            sfmt = fmts[i];
            if (fmts[i].format == VK_FORMAT_B8G8R8A8_UNORM) break;
        }
    }

    VkSwapchainCreateInfoKHR swci = {
        .sType = VK_STRUCTURE_TYPE_SWAPCHAIN_CREATE_INFO_KHR,
        .surface = vk_surface, .minImageCount = img_count,
        .imageFormat = sfmt.format, .imageColorSpace = sfmt.colorSpace,
        .imageExtent = extent, .imageArrayLayers = 1,
        .imageUsage = VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT,
        .imageSharingMode = VK_SHARING_MODE_EXCLUSIVE,
        .preTransform = caps.currentTransform,
        .compositeAlpha = VK_COMPOSITE_ALPHA_OPAQUE_BIT_KHR,
        .presentMode = VK_PRESENT_MODE_FIFO_KHR,
        .clipped = VK_TRUE,
    };
    VkSwapchainKHR swapchain = VK_NULL_HANDLE;
    vkCreateSwapchainKHR(dev, &swci, NULL, &swapchain);

    uint32_t sc_count = 0;
    vkGetSwapchainImagesKHR(dev, swapchain, &sc_count, NULL);
    VkImage sc_imgs[8];
    vkGetSwapchainImagesKHR(dev, swapchain, &sc_count, sc_imgs);
    VkImageView sc_views[8];
    for (uint32_t i = 0; i < sc_count; i++) {
        VkImageViewCreateInfo ivci = {
            .sType = VK_STRUCTURE_TYPE_IMAGE_VIEW_CREATE_INFO, .image = sc_imgs[i],
            .viewType = VK_IMAGE_VIEW_TYPE_2D, .format = sfmt.format,
            .subresourceRange = { VK_IMAGE_ASPECT_COLOR_BIT, 0, 1, 0, 1 },
        };
        vkCreateImageView(dev, &ivci, NULL, &sc_views[i]);
    }

    // Pick 4x MSAA if supported (falls back to 2x or 1x)
    VkPhysicalDeviceProperties pd_props;
    vkGetPhysicalDeviceProperties(pd, &pd_props);
    VkSampleCountFlags sc_flags = pd_props.limits.framebufferColorSampleCounts & pd_props.limits.framebufferDepthSampleCounts;
    VkSampleCountFlagBits msaa_samples = VK_SAMPLE_COUNT_1_BIT;
    if (sc_flags & VK_SAMPLE_COUNT_4_BIT) msaa_samples = VK_SAMPLE_COUNT_4_BIT;
    else if (sc_flags & VK_SAMPLE_COUNT_2_BIT) msaa_samples = VK_SAMPLE_COUNT_2_BIT;

    // MSAA color image
    VkImageCreateInfo mimg_ci = {
        .sType = VK_STRUCTURE_TYPE_IMAGE_CREATE_INFO, .imageType = VK_IMAGE_TYPE_2D,
        .format = sfmt.format, .extent = { extent.width, extent.height, 1 },
        .mipLevels = 1, .arrayLayers = 1, .samples = msaa_samples,
        .tiling = VK_IMAGE_TILING_OPTIMAL,
        .usage = VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT | VK_IMAGE_USAGE_TRANSIENT_ATTACHMENT_BIT,
    };
    VkImage msaa_img = VK_NULL_HANDLE;
    vkCreateImage(dev, &mimg_ci, NULL, &msaa_img);
    VkMemoryRequirements mmr;
    vkGetImageMemoryRequirements(dev, msaa_img, &mmr);
    VkMemoryAllocateInfo mmai = {
        .sType = VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO, .allocationSize = mmr.size,
        .memoryTypeIndex = find_mem_type(pd, mmr.memoryTypeBits, VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT),
    };
    VkDeviceMemory msaa_mem = VK_NULL_HANDLE;
    vkAllocateMemory(dev, &mmai, NULL, &msaa_mem);
    vkBindImageMemory(dev, msaa_img, msaa_mem, 0);
    VkImageViewCreateInfo mivci = {
        .sType = VK_STRUCTURE_TYPE_IMAGE_VIEW_CREATE_INFO, .image = msaa_img,
        .viewType = VK_IMAGE_VIEW_TYPE_2D, .format = sfmt.format,
        .subresourceRange = { VK_IMAGE_ASPECT_COLOR_BIT, 0, 1, 0, 1 },
    };
    VkImageView msaa_view = VK_NULL_HANDLE;
    vkCreateImageView(dev, &mivci, NULL, &msaa_view);

    // Depth image (matches MSAA sample count)
    VkFormat depth_fmt = VK_FORMAT_D32_SFLOAT;
    VkImageCreateInfo dimg_ci = {
        .sType = VK_STRUCTURE_TYPE_IMAGE_CREATE_INFO, .imageType = VK_IMAGE_TYPE_2D,
        .format = depth_fmt, .extent = { extent.width, extent.height, 1 },
        .mipLevels = 1, .arrayLayers = 1, .samples = msaa_samples,
        .tiling = VK_IMAGE_TILING_OPTIMAL, .usage = VK_IMAGE_USAGE_DEPTH_STENCIL_ATTACHMENT_BIT,
    };
    VkImage depth_img = VK_NULL_HANDLE;
    vkCreateImage(dev, &dimg_ci, NULL, &depth_img);
    VkMemoryRequirements dmr;
    vkGetImageMemoryRequirements(dev, depth_img, &dmr);
    VkMemoryAllocateInfo dmai = {
        .sType = VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO, .allocationSize = dmr.size,
        .memoryTypeIndex = find_mem_type(pd, dmr.memoryTypeBits, VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT),
    };
    VkDeviceMemory depth_mem = VK_NULL_HANDLE;
    vkAllocateMemory(dev, &dmai, NULL, &depth_mem);
    vkBindImageMemory(dev, depth_img, depth_mem, 0);
    VkImageViewCreateInfo divci = {
        .sType = VK_STRUCTURE_TYPE_IMAGE_VIEW_CREATE_INFO, .image = depth_img,
        .viewType = VK_IMAGE_VIEW_TYPE_2D, .format = depth_fmt,
        .subresourceRange = { VK_IMAGE_ASPECT_DEPTH_BIT, 0, 1, 0, 1 },
    };
    VkImageView depth_view = VK_NULL_HANDLE;
    vkCreateImageView(dev, &divci, NULL, &depth_view);

    // Render pass (MSAA color + MSAA depth + resolve to swapchain)
    VkAttachmentDescription atts[3] = {
        { .format = sfmt.format, .samples = msaa_samples, .loadOp = VK_ATTACHMENT_LOAD_OP_CLEAR, .storeOp = VK_ATTACHMENT_STORE_OP_DONT_CARE, .initialLayout = VK_IMAGE_LAYOUT_UNDEFINED, .finalLayout = VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL },
        { .format = depth_fmt, .samples = msaa_samples, .loadOp = VK_ATTACHMENT_LOAD_OP_CLEAR, .storeOp = VK_ATTACHMENT_STORE_OP_DONT_CARE, .initialLayout = VK_IMAGE_LAYOUT_UNDEFINED, .finalLayout = VK_IMAGE_LAYOUT_DEPTH_STENCIL_ATTACHMENT_OPTIMAL },
        { .format = sfmt.format, .samples = VK_SAMPLE_COUNT_1_BIT, .loadOp = VK_ATTACHMENT_LOAD_OP_DONT_CARE, .storeOp = VK_ATTACHMENT_STORE_OP_STORE, .initialLayout = VK_IMAGE_LAYOUT_UNDEFINED, .finalLayout = VK_IMAGE_LAYOUT_PRESENT_SRC_KHR },
    };
    VkAttachmentReference col_ref = { 0, VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL };
    VkAttachmentReference dep_ref = { 1, VK_IMAGE_LAYOUT_DEPTH_STENCIL_ATTACHMENT_OPTIMAL };
    VkAttachmentReference res_ref = { 2, VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL };
    VkSubpassDescription subpass = {
        .pipelineBindPoint = VK_PIPELINE_BIND_POINT_GRAPHICS,
        .colorAttachmentCount = 1, .pColorAttachments = &col_ref,
        .pResolveAttachments = &res_ref,
        .pDepthStencilAttachment = &dep_ref,
    };
    VkSubpassDependency dep = {
        .srcSubpass = VK_SUBPASS_EXTERNAL, .dstSubpass = 0,
        .srcStageMask = VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT | VK_PIPELINE_STAGE_EARLY_FRAGMENT_TESTS_BIT,
        .dstStageMask = VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT | VK_PIPELINE_STAGE_EARLY_FRAGMENT_TESTS_BIT,
        .dstAccessMask = VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT | VK_ACCESS_DEPTH_STENCIL_ATTACHMENT_WRITE_BIT,
    };
    VkRenderPassCreateInfo rpci = { .sType = VK_STRUCTURE_TYPE_RENDER_PASS_CREATE_INFO, .attachmentCount = 3, .pAttachments = atts, .subpassCount = 1, .pSubpasses = &subpass, .dependencyCount = 1, .pDependencies = &dep };
    VkRenderPass rp = VK_NULL_HANDLE;
    vkCreateRenderPass(dev, &rpci, NULL, &rp);

    VkFramebuffer fbs[8];
    for (uint32_t i = 0; i < sc_count; i++) {
        VkImageView fviews[3] = { msaa_view, depth_view, sc_views[i] };
        VkFramebufferCreateInfo fbci = { .sType = VK_STRUCTURE_TYPE_FRAMEBUFFER_CREATE_INFO, .renderPass = rp, .attachmentCount = 3, .pAttachments = fviews, .width = extent.width, .height = extent.height, .layers = 1 };
        vkCreateFramebuffer(dev, &fbci, NULL, &fbs[i]);
    }

    // Pipeline layout (push constants)
    VkPushConstantRange pcr = { .stageFlags = VK_SHADER_STAGE_VERTEX_BIT | VK_SHADER_STAGE_FRAGMENT_BIT, .offset = 0, .size = sizeof(PushData) };
    VkPipelineLayoutCreateInfo plci = { .sType = VK_STRUCTURE_TYPE_PIPELINE_LAYOUT_CREATE_INFO, .pushConstantRangeCount = 1, .pPushConstantRanges = &pcr };
    VkPipelineLayout layout = VK_NULL_HANDLE;
    vkCreatePipelineLayout(dev, &plci, NULL, &layout);

    VkShaderModule die_vs = load_shader(dev, "examples/dice/die.vert.spv");
    VkShaderModule die_fs = load_shader(dev, "examples/dice/die.frag.spv");
    VkShaderModule plane_vs = load_shader(dev, "examples/dice/plane.vert.spv");
    VkShaderModule plane_fs = load_shader(dev, "examples/dice/plane.frag.spv");
    VkShaderModule hud_vs = load_shader(dev, "examples/dice/hud.vert.spv");
    VkShaderModule hud_fs = load_shader(dev, "examples/dice/hud.frag.spv");
    VkShaderModule rtx_fs = load_shader(dev, "examples/dice/rtx.frag.spv");
    if (!die_vs || !die_fs || !plane_vs || !plane_fs || !hud_vs || !hud_fs || !rtx_fs) return 1;

    VkPipeline die_pipe = make_pipeline(dev, rp, layout, die_vs, die_fs, msaa_samples, true, true, true, false, VK_CULL_MODE_BACK_BIT);
    VkPipeline refl_pipe = make_pipeline(dev, rp, layout, die_vs, die_fs, msaa_samples, true, false, false, true, VK_CULL_MODE_FRONT_BIT);
    VkPipeline plane_pipe = make_pipeline(dev, rp, layout, plane_vs, plane_fs, msaa_samples, true, true, true, true, VK_CULL_MODE_NONE);
    VkPipeline hud_pipe = make_pipeline(dev, rp, layout, hud_vs, hud_fs, msaa_samples, false, false, false, true, VK_CULL_MODE_NONE);
    VkPipeline rtx_pipe = make_pipeline(dev, rp, layout, hud_vs, rtx_fs, msaa_samples, false, false, false, false, VK_CULL_MODE_NONE);

    // Meshes
    Vertex *die_verts = NULL; uint32_t die_vc = 0, *die_inds = NULL, die_ic = 0;
    build_rounded_cube(&die_verts, &die_vc, &die_inds, &die_ic);
    VkBuffer die_vb, die_ib, plane_vb, plane_ib;
    VkDeviceMemory die_vm, die_im, plane_vm, plane_im;
    create_buffer(dev, pd, die_vc * sizeof(Vertex), VK_BUFFER_USAGE_VERTEX_BUFFER_BIT, &die_vb, &die_vm, die_verts);
    create_buffer(dev, pd, die_ic * sizeof(uint32_t), VK_BUFFER_USAGE_INDEX_BUFFER_BIT, &die_ib, &die_im, die_inds);
    free(die_verts); free(die_inds);

    const float ps = 32.0f;
    const Vertex plane_verts[4] = {
        { { -ps, 0, -ps }, { 0, 1, 0 } }, { { ps, 0, -ps }, { 0, 1, 0 } },
        { { -ps, 0,  ps }, { 0, 1, 0 } }, { { ps, 0,  ps }, { 0, 1, 0 } },
    };
    const uint32_t plane_inds[6] = { 0, 2, 1, 1, 2, 3 };
    create_buffer(dev, pd, sizeof(plane_verts), VK_BUFFER_USAGE_VERTEX_BUFFER_BIT, &plane_vb, &plane_vm, plane_verts);
    create_buffer(dev, pd, sizeof(plane_inds), VK_BUFFER_USAGE_INDEX_BUFFER_BIT, &plane_ib, &plane_im, plane_inds);

    // Command pool & sync
    VkCommandPoolCreateInfo cpci = { .sType = VK_STRUCTURE_TYPE_COMMAND_POOL_CREATE_INFO, .flags = VK_COMMAND_POOL_CREATE_RESET_COMMAND_BUFFER_BIT, .queueFamilyIndex = qfam };
    VkCommandPool cpool = VK_NULL_HANDLE;
    vkCreateCommandPool(dev, &cpci, NULL, &cpool);
    VkCommandBufferAllocateInfo cbai = { .sType = VK_STRUCTURE_TYPE_COMMAND_BUFFER_ALLOCATE_INFO, .commandPool = cpool, .level = VK_COMMAND_BUFFER_LEVEL_PRIMARY, .commandBufferCount = 1 };
    VkCommandBuffer cmd = VK_NULL_HANDLE;
    vkAllocateCommandBuffers(dev, &cbai, &cmd);

    VkSemaphoreCreateInfo smci = { .sType = VK_STRUCTURE_TYPE_SEMAPHORE_CREATE_INFO };
    VkFenceCreateInfo fci = { .sType = VK_STRUCTURE_TYPE_FENCE_CREATE_INFO, .flags = VK_FENCE_CREATE_SIGNALED_BIT };
    VkSemaphore img_avail, render_done[8];
    VkFence fence;
    vkCreateSemaphore(dev, &smci, NULL, &img_avail);
    for (uint32_t i = 0; i < sc_count; i++) vkCreateSemaphore(dev, &smci, NULL, &render_done[i]);
    vkCreateFence(dev, &fci, NULL, &fence);

    uint64_t prev = now_ns();
    uint64_t fps_timer = prev;
    uint32_t fps_frames = 0;
    float g_fps = 0.0f;
    Mat4 view = mat4_lookat((Vec3){ 0.0f, 3.1f, 6.2f }, (Vec3){ 0.0f, 0.55f, 0.0f }, (Vec3){ 0.0f, 1.0f, 0.0f });

    // Start procedural audio thread (muted by default)
    g_audio_quit = false;
    g_audio_started = (pthread_create(&g_audio_thread, NULL, audio_thread_fn, NULL) == 0);

    while (g_running) {
        wl_display_dispatch_pending(g_dpy);
        wl_display_flush(g_dpy);
        struct pollfd pfd = { .fd = wl_display_get_fd(g_dpy), .events = POLLIN };
        if (poll(&pfd, 1, 0) > 0) {
            if (wl_display_prepare_read(g_dpy) == 0) {
                wl_display_read_events(g_dpy);
                wl_display_dispatch_pending(g_dpy);
            }
        }
        if (!g_running) break;

        if (g_resized) {
            g_resized = false;
            vkDeviceWaitIdle(dev);
            for (uint32_t i = 0; i < sc_count; i++) {
                vkDestroySemaphore(dev, render_done[i], NULL);
                vkDestroyFramebuffer(dev, fbs[i], NULL);
                vkDestroyImageView(dev, sc_views[i], NULL);
            }
            vkDestroyImageView(dev, msaa_view, NULL);
            vkDestroyImage(dev, msaa_img, NULL);
            vkFreeMemory(dev, msaa_mem, NULL);
            vkDestroyImageView(dev, depth_view, NULL);
            vkDestroyImage(dev, depth_img, NULL);
            vkFreeMemory(dev, depth_mem, NULL);
            vkDestroySwapchainKHR(dev, swapchain, NULL);

            vkGetPhysicalDeviceSurfaceCapabilitiesKHR(pd, vk_surface, &caps);
            extent = (VkExtent2D){ g_width, g_height };
            img_count = caps.minImageCount + 1;
            if (caps.maxImageCount > 0 && img_count > caps.maxImageCount) img_count = caps.maxImageCount;
            swci.imageExtent = extent;
            swci.minImageCount = img_count;
            swci.preTransform = caps.currentTransform;
            vkCreateSwapchainKHR(dev, &swci, NULL, &swapchain);

            sc_count = 0;
            vkGetSwapchainImagesKHR(dev, swapchain, &sc_count, NULL);
            vkGetSwapchainImagesKHR(dev, swapchain, &sc_count, sc_imgs);
            for (uint32_t i = 0; i < sc_count; i++) {
                VkImageViewCreateInfo ivci = {
                    .sType = VK_STRUCTURE_TYPE_IMAGE_VIEW_CREATE_INFO, .image = sc_imgs[i],
                    .viewType = VK_IMAGE_VIEW_TYPE_2D, .format = sfmt.format,
                    .subresourceRange = { VK_IMAGE_ASPECT_COLOR_BIT, 0, 1, 0, 1 },
                };
                vkCreateImageView(dev, &ivci, NULL, &sc_views[i]);
                vkCreateSemaphore(dev, &smci, NULL, &render_done[i]);
            }
            mimg_ci.extent = (VkExtent3D){ extent.width, extent.height, 1 };
            vkCreateImage(dev, &mimg_ci, NULL, &msaa_img);
            vkGetImageMemoryRequirements(dev, msaa_img, &mmr);
            mmai.allocationSize = mmr.size;
            mmai.memoryTypeIndex = find_mem_type(pd, mmr.memoryTypeBits, VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT);
            vkAllocateMemory(dev, &mmai, NULL, &msaa_mem);
            vkBindImageMemory(dev, msaa_img, msaa_mem, 0);
            mivci.image = msaa_img;
            vkCreateImageView(dev, &mivci, NULL, &msaa_view);

            dimg_ci.extent = (VkExtent3D){ extent.width, extent.height, 1 };
            vkCreateImage(dev, &dimg_ci, NULL, &depth_img);
            vkGetImageMemoryRequirements(dev, depth_img, &dmr);
            dmai.allocationSize = dmr.size;
            dmai.memoryTypeIndex = find_mem_type(pd, dmr.memoryTypeBits, VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT);
            vkAllocateMemory(dev, &dmai, NULL, &depth_mem);
            vkBindImageMemory(dev, depth_img, depth_mem, 0);
            divci.image = depth_img;
            vkCreateImageView(dev, &divci, NULL, &depth_view);
            for (uint32_t i = 0; i < sc_count; i++) {
                VkImageView fviews[3] = { msaa_view, depth_view, sc_views[i] };
                VkFramebufferCreateInfo fbci = { .sType = VK_STRUCTURE_TYPE_FRAMEBUFFER_CREATE_INFO, .renderPass = rp, .attachmentCount = 3, .pAttachments = fviews, .width = extent.width, .height = extent.height, .layers = 1 };
                vkCreateFramebuffer(dev, &fbci, NULL, &fbs[i]);
            }
        }

        uint64_t cur = now_ns();
        float dt = (float)(cur - prev) * 1e-9f;
        prev = cur;
        if (dt > 0.05f) dt = 0.05f;
        fps_frames++;
        if (cur - fps_timer >= 250000000ull) {
            g_fps = (float)fps_frames / ((float)(cur - fps_timer) * 1e-9f);
            fps_frames = 0;
            fps_timer = cur;
        }
        dice_step(dt);

        Mat4 proj = mat4_perspective(45.0f * (float)M_PI / 180.0f, (float)extent.width / (float)extent.height, 0.1f, 80.0f);
        Mat4 vp = mat4_mul(proj, view);

        vkWaitForFences(dev, 1, &fence, VK_TRUE, UINT64_MAX);
        vkResetFences(dev, 1, &fence);

        uint32_t img_idx = 0;
        VkResult acq = vkAcquireNextImageKHR(dev, swapchain, UINT64_MAX, img_avail, VK_NULL_HANDLE, &img_idx);
        if (acq == VK_ERROR_OUT_OF_DATE_KHR) { g_resized = true; continue; }
        if (acq != VK_SUCCESS && acq != VK_SUBOPTIMAL_KHR) continue;

        vkResetCommandBuffer(cmd, 0);
        VkCommandBufferBeginInfo bi = { .sType = VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO };
        vkBeginCommandBuffer(cmd, &bi);

        VkClearValue clears[2] = {
            { .color = { .float32 = { 0.01f, 0.01f, 0.015f, 1.0f } } },
            { .depthStencil = { 1.0f, 0 } },
        };
        VkRenderPassBeginInfo rbi = {
            .sType = VK_STRUCTURE_TYPE_RENDER_PASS_BEGIN_INFO, .renderPass = rp,
            .framebuffer = fbs[img_idx], .renderArea = { { 0, 0 }, extent },
            .clearValueCount = 2, .pClearValues = clears,
        };
        vkCmdBeginRenderPass(cmd, &rbi, VK_SUBPASS_CONTENTS_INLINE);

        VkViewport vport = { 0, 0, (float)extent.width, (float)extent.height, 0.0f, 1.0f };
        VkRect2D scis = { { 0, 0 }, extent };
        vkCmdSetViewport(cmd, 0, 1, &vport);
        vkCmdSetScissor(cmd, 0, 1, &scis);

        VkDeviceSize off0 = 0;
        bool die_visible = (g_dice.state != STATE_READY);
        Mat4 die_model = mat4_from_quat_pos(g_dice.rot, g_dice.pos);
        Mat4 mirror_y = mat4_ident();
        mirror_y.m[5] = -1.0f;
        Mat4 refl_model = mat4_mul(mirror_y, die_model);

        if (g_rtx) {
            // RTX mode: real-time SDF ray-traced rounded die + shadow rays + plane reflection rays
            vkCmdBindPipeline(cmd, VK_PIPELINE_BIND_POINT_GRAPHICS, rtx_pipe);
            float rtx_push[12] = {
                (float)extent.width, (float)extent.height, die_visible ? 1.0f : 0.0f, 0.0f,
                g_dice.pos.x, g_dice.pos.y, g_dice.pos.z, 0.0f,
                g_dice.rot.x, g_dice.rot.y, g_dice.rot.z, g_dice.rot.w,
            };
            vkCmdPushConstants(cmd, layout, VK_SHADER_STAGE_VERTEX_BIT | VK_SHADER_STAGE_FRAGMENT_BIT, 0, sizeof(rtx_push), rtx_push);
            vkCmdDraw(cmd, 3, 1, 0, 0);
        } else {
            // 1. Planar mirrored-die reflection (under the matte black plane)
            if (die_visible) {
                vkCmdBindPipeline(cmd, VK_PIPELINE_BIND_POINT_GRAPHICS, refl_pipe);
                vkCmdBindVertexBuffers(cmd, 0, 1, &die_vb, &off0);
                vkCmdBindIndexBuffer(cmd, die_ib, 0, VK_INDEX_TYPE_UINT32);
                PushData pc_refl = { mat4_mul(vp, refl_model), refl_model, { 1.0f, 1.0f, 0.0f, 0.0f } };
                vkCmdPushConstants(cmd, layout, VK_SHADER_STAGE_VERTEX_BIT | VK_SHADER_STAGE_FRAGMENT_BIT, 0, sizeof(pc_refl), &pc_refl);
                vkCmdDrawIndexed(cmd, die_ic, 1, 0, 0, 0);
            }

            // 2. Black matte slightly reflective plane with overhead spotlight + contact shadow
            vkCmdBindPipeline(cmd, VK_PIPELINE_BIND_POINT_GRAPHICS, plane_pipe);
            vkCmdBindVertexBuffers(cmd, 0, 1, &plane_vb, &off0);
            vkCmdBindIndexBuffer(cmd, plane_ib, 0, VK_INDEX_TYPE_UINT32);
            Mat4 plane_model = mat4_ident();
            PushData pc_plane = { mat4_mul(vp, plane_model), plane_model, { g_dice.pos.x, g_dice.pos.y, g_dice.pos.z, die_visible ? 1.0f : 0.0f } };
            vkCmdPushConstants(cmd, layout, VK_SHADER_STAGE_VERTEX_BIT | VK_SHADER_STAGE_FRAGMENT_BIT, 0, sizeof(pc_plane), &pc_plane);
            vkCmdDrawIndexed(cmd, 6, 1, 0, 0, 0);

            // 3. Rounded-corner 6-sided die
            if (die_visible) {
                vkCmdBindPipeline(cmd, VK_PIPELINE_BIND_POINT_GRAPHICS, die_pipe);
                vkCmdBindVertexBuffers(cmd, 0, 1, &die_vb, &off0);
                vkCmdBindIndexBuffer(cmd, die_ib, 0, VK_INDEX_TYPE_UINT32);
                PushData pc_die = { mat4_mul(vp, die_model), die_model, { 0.0f, 1.0f, 0.0f, 0.0f } };
                vkCmdPushConstants(cmd, layout, VK_SHADER_STAGE_VERTEX_BIT | VK_SHADER_STAGE_FRAGMENT_BIT, 0, sizeof(pc_die), &pc_die);
                vkCmdDrawIndexed(cmd, die_ic, 1, 0, 0, 0);
            }
        }

        // 4. Two-line bitmap HUD text overlay + FPS counter + RTX toggle button + Audio speaker/volume
        vkCmdBindPipeline(cmd, VK_PIPELINE_BIND_POINT_GRAPHICS, hud_pipe);
        float hud_push[8] = {
            (float)extent.width, (float)extent.height, g_fps, g_rtx ? 1.0f : 0.0f,
            g_audio_muted ? 1.0f : 0.0f, g_audio_volume, 0.0f, 0.0f,
        };
        vkCmdPushConstants(cmd, layout, VK_SHADER_STAGE_VERTEX_BIT | VK_SHADER_STAGE_FRAGMENT_BIT, 0, sizeof(hud_push), hud_push);
        vkCmdDraw(cmd, 3, 1, 0, 0);

        vkCmdEndRenderPass(cmd);
        vkEndCommandBuffer(cmd);

        VkPipelineStageFlags wait_stage = VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT;
        VkSubmitInfo si = {
            .sType = VK_STRUCTURE_TYPE_SUBMIT_INFO,
            .waitSemaphoreCount = 1, .pWaitSemaphores = &img_avail, .pWaitDstStageMask = &wait_stage,
            .commandBufferCount = 1, .pCommandBuffers = &cmd,
            .signalSemaphoreCount = 1, .pSignalSemaphores = &render_done[img_idx],
        };
        vkQueueSubmit(queue, 1, &si, fence);

        VkPresentInfoKHR pi = {
            .sType = VK_STRUCTURE_TYPE_PRESENT_INFO_KHR,
            .waitSemaphoreCount = 1, .pWaitSemaphores = &render_done[img_idx],
            .swapchainCount = 1, .pSwapchains = &swapchain, .pImageIndices = &img_idx,
        };
        VkResult pres = vkQueuePresentKHR(queue, &pi);
        if (pres == VK_ERROR_OUT_OF_DATE_KHR || pres == VK_SUBOPTIMAL_KHR) g_resized = true;
    }

    if (g_audio_started) {
        g_audio_quit = true;
        pthread_join(g_audio_thread, NULL);
    }
    vkDeviceWaitIdle(dev);
    vkDestroySemaphore(dev, img_avail, NULL);
    for (uint32_t i = 0; i < sc_count; i++) vkDestroySemaphore(dev, render_done[i], NULL);
    vkDestroyFence(dev, fence, NULL);
    vkDestroyCommandPool(dev, cpool, NULL);
    vkDestroyBuffer(dev, die_vb, NULL); vkFreeMemory(dev, die_vm, NULL);
    vkDestroyBuffer(dev, die_ib, NULL); vkFreeMemory(dev, die_im, NULL);
    vkDestroyBuffer(dev, plane_vb, NULL); vkFreeMemory(dev, plane_vm, NULL);
    vkDestroyBuffer(dev, plane_ib, NULL); vkFreeMemory(dev, plane_im, NULL);
    vkDestroyPipeline(dev, die_pipe, NULL); vkDestroyPipeline(dev, refl_pipe, NULL);
    vkDestroyPipeline(dev, plane_pipe, NULL); vkDestroyPipeline(dev, hud_pipe, NULL); vkDestroyPipeline(dev, rtx_pipe, NULL);
    vkDestroyShaderModule(dev, die_vs, NULL); vkDestroyShaderModule(dev, die_fs, NULL);
    vkDestroyShaderModule(dev, plane_vs, NULL); vkDestroyShaderModule(dev, plane_fs, NULL);
    vkDestroyShaderModule(dev, hud_vs, NULL); vkDestroyShaderModule(dev, hud_fs, NULL); vkDestroyShaderModule(dev, rtx_fs, NULL);
    vkDestroyPipelineLayout(dev, layout, NULL);
    for (uint32_t i = 0; i < sc_count; i++) { vkDestroyFramebuffer(dev, fbs[i], NULL); vkDestroyImageView(dev, sc_views[i], NULL); }
    vkDestroyRenderPass(dev, rp, NULL);
    vkDestroyImageView(dev, msaa_view, NULL); vkDestroyImage(dev, msaa_img, NULL); vkFreeMemory(dev, msaa_mem, NULL);
    vkDestroyImageView(dev, depth_view, NULL); vkDestroyImage(dev, depth_img, NULL); vkFreeMemory(dev, depth_mem, NULL);
    vkDestroySwapchainKHR(dev, swapchain, NULL);
    vkDestroyDevice(dev, NULL);
    vkDestroySurfaceKHR(inst, vk_surface, NULL);
    vkDestroyInstance(inst, NULL);
    if (g_pointer) wl_pointer_destroy(g_pointer);
    if (g_xdg_toplevel) xdg_toplevel_destroy(g_xdg_toplevel);
    if (g_xdg_surface) xdg_surface_destroy(g_xdg_surface);
    if (g_surface) wl_surface_destroy(g_surface);
    if (g_wm_base) xdg_wm_base_destroy(g_wm_base);
    if (g_seat) wl_seat_destroy(g_seat);
    if (g_compositor) wl_compositor_destroy(g_compositor);
    if (g_registry) wl_registry_destroy(g_registry);
    if (g_dpy) wl_display_disconnect(g_dpy);
    return 0;
}
