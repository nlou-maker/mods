// Pure gesture logic, no macOS code, so test.c can run it anywhere.
// Positions are 0..1; y = 0 is the edge nearest you, y = 1 is nearest the keyboard.
#include <math.h>
#include <stdbool.h>

#define PAD_ASPECT 1.6f   // width / height
#define EDGE_RIGHT 0.95f
#define EDGE_LEFT 0.05f
#define EDGE_TOP 0.93f
#define EDGE_TOP_TWO 0.86f // two fingertips rarely sit level, so allow a deeper strip
#define EDGE_BOTTOM 0.07f
#define CORNER_X 0.90f
#define CORNER_Y 0.14f

typedef struct { int id; float x, y; } Touch;
typedef enum { M_NONE, M_SCREEN, M_KEYS, M_VOLUME, M_ZOOM } Mode;
typedef enum { C_NONE, C_TOP, C_BOTTOM } Corner; // both on the right
typedef enum { E_NONE, E_BEGIN, E_SLIDE, E_END, E_TAP, E_DOUBLE } EventKind;
typedef struct { EventKind kind; Mode mode; Corner corner; float delta; } Event;
typedef struct {
    enum { P_IDLE, P_PENDING, P_SLIDING, P_DEAD } phase;
    double t0, lastTap;
    Touch start[2];
    int fingers;
    float last;
    Mode mode;
    Corner corner, lastCorner;
} Gesture;

static const Touch *findTouch(const Touch *t, int n, int id) {
    for (int i = 0; i < n; i++) if (t[i].id == id) return &t[i];
    return 0;
}

static Corner cornerOf(Touch t) {
    if (t.x < CORNER_X) return C_NONE;
    return t.y > 1 - CORNER_Y ? C_TOP : t.y < CORNER_Y ? C_BOTTOM : C_NONE;
}

static Event gestureStep(Gesture *g, const Touch *t, int n, double now) {
    Event e = {E_NONE, M_NONE, C_NONE, 0};
    if (n == 0) {
        if (g->phase == P_SLIDING) { e.kind = E_END; e.mode = g->mode; }
        if (g->phase == P_PENDING && g->corner && g->fingers == 1 && now - g->t0 < 0.25) {
            e.corner = g->corner;
            bool second = g->lastCorner == g->corner && now - g->lastTap < 0.45;
            e.kind = second ? E_DOUBLE : E_TAP;
            g->lastCorner = second ? C_NONE : g->corner;
            g->lastTap = now;
        }
        g->phase = P_IDLE;
        return e;
    }
    if (g->phase == P_DEAD) return e;
    if (g->phase == P_IDLE) {
        g->phase = P_DEAD;
        if (n > 2) return e;
        g->t0 = now; g->fingers = n;
        g->corner = n == 1 ? cornerOf(t[0]) : C_NONE;
        for (int i = 0; i < n; i++) g->start[i] = t[i];
        bool top = t[0].y > EDGE_TOP_TWO && (n == 1 || t[1].y > EDGE_TOP_TWO);
        bool one = n == 1 && (t[0].x > EDGE_RIGHT || t[0].x < EDGE_LEFT || t[0].y < EDGE_BOTTOM || g->corner);
        if (top || one) g->phase = P_PENDING;
        return e;
    }
    const Touch *p = findTouch(t, n, g->start[0].id);
    if (g->phase == P_SLIDING) {
        if (!p || n != g->fingers) { g->phase = P_DEAD; e.kind = E_END; e.mode = g->mode; return e; }
        float now1 = g->mode == M_VOLUME || g->mode == M_ZOOM ? p->y : p->x;
        e.kind = E_SLIDE; e.mode = g->mode; e.delta = now1 - g->last;
        g->last = now1;
        return e;
    }
    if (n == 2 && g->fingers == 1 && now - g->t0 < 0.15 && p) {
        const Touch *q = p == &t[0] ? &t[1] : &t[0];
        if (g->start[0].y > EDGE_TOP_TWO && q->y > EDGE_TOP_TWO) { g->start[1] = *q; g->fingers = 2; g->corner = C_NONE; }
    }
    if (!p || n != g->fingers) { g->phase = P_DEAD; return e; }
    float dx = (p->x - g->start[0].x) * PAD_ASPECT, dy = p->y - g->start[0].y;
    if (now - g->t0 < 0.06 || hypotf(dx, dy) < 0.03f) return e; // wait for a possible second finger
    bool across = fabsf(dx) > 1.5f * fabsf(dy), up = fabsf(dy) > 1.5f * fabsf(dx);
    Touch s = g->start[0];
    g->mode = M_NONE;
    if (n == 2) { if (across) g->mode = M_KEYS; }
    else if (up && s.x > EDGE_RIGHT) g->mode = M_VOLUME;
    else if (up && s.x < EDGE_LEFT) g->mode = M_ZOOM;
    else if (across && s.y > EDGE_TOP) g->mode = M_SCREEN;
    else if (across && s.y < EDGE_BOTTOM) g->mode = M_KEYS;
    if (!g->mode) { g->phase = P_DEAD; return e; }
    g->phase = P_SLIDING;
    g->last = g->mode == M_VOLUME || g->mode == M_ZOOM ? p->y : p->x;
    e.kind = E_BEGIN; e.mode = g->mode;
    return e;
}
