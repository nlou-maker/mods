#include "gesture.h"
#include <assert.h>
#include <stdio.h>
static Gesture g; static double now;
static Event f(int n, float x, float y, float x2, float y2) {
    Touch t[2] = {{1, x, y}, {2, x2, y2}}; now += 0.01; return gestureStep(&g, t, n, now);
}
static Mode slide(int n, float x, float y, float dx, float dy, float *sum) {
    Mode m = M_NONE; *sum = 0;
    for (int i = 0; i <= 30; i++) {
        Event e = f(n, x + dx*i/30, y + dy*i/30, x + .1f + dx*i/30, y - .03f + dy*i/30);
        if (e.kind == E_BEGIN) m = e.mode;
        if (e.kind == E_SLIDE) *sum += e.delta;
    }
    Event e = f(0,0,0,0,0); assert((m != M_NONE) == (e.kind == E_END)); now += 1; return m;
}
static EventKind tap(float x, float y) { f(1,x,y,0,0); f(1,x,y,0,0); EventKind k = f(0,0,0,0,0).kind; now += .1; return k; }
int main(void) {
    float s;
    assert(slide(1,.3,.97,.4,0,&s) == M_SCREEN && s > .3);
    assert(slide(1,.7,.97,-.4,0,&s) == M_SCREEN && s < -.3);
    assert(slide(2,.3,.96,.4,0,&s) == M_KEYS && s > .3);
    assert(slide(1,.98,.3,0,.4,&s) == M_VOLUME && s > .3);
    assert(slide(1,.98,.9,0,-.4,&s) == M_VOLUME && s < -.3);   // volume may start in the corner
    assert(slide(1,.3,.03,.4,0,&s) == M_KEYS && s > .3);
    assert(slide(1,.02,.3,0,.4,&s) == M_ZOOM && s > .3);
    assert(slide(1,.02,.7,0,-.4,&s) == M_ZOOM && s < -.3);
    assert(slide(1,.02,.5,.4,0,&s) == M_NONE);                  // moving in from the left edge
    assert(slide(1,.5,.5,.3,0,&s) == M_NONE);                  // ordinary pointer move
    assert(slide(1,.98,.5,-.4,0,&s) == M_NONE);                // moving in from the edge
    assert(slide(2,.4,.5,0,.3,&s) == M_NONE);                  // ordinary scroll
    assert(slide(2,.4,.05,.3,0,&s) == M_NONE);
    // second finger lands 30 ms late
    f(1,.3,.96,0,0); f(1,.3,.96,0,0); f(1,.3,.96,0,0); Mode m = M_NONE;
    for (int i = 0; i < 20; i++) { Event e = f(2,.3+i*.02,.96,.4+i*.02,.94); if (e.kind == E_BEGIN) m = e.mode; }
    assert(m == M_KEYS); f(0,0,0,0,0); now += 1;
    // finger rests at the bottom while another moves the pointer
    f(1,.4,.03,0,0); for (int i = 0; i < 20; i++) assert(f(2,.4,.03,.5+i*.01,.5).kind == E_NONE); f(0,0,0,0,0); now += 1;
    assert(tap(.96,.95) == E_TAP && tap(.96,.95) == E_DOUBLE && tap(.96,.95) == E_TAP); now += 1;
    assert(tap(.96,.05) == E_TAP && tap(.96,.95) == E_TAP); now += 1; // different corners
    assert(tap(.96,.05) == E_TAP); now += 1; assert(tap(.96,.05) == E_TAP); // too slow
    assert(tap(.5,.5) == E_NONE);
    puts("all gesture tests pass");
}
