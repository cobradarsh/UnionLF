/*  Whole charges run through Prana's decisions, minute by minute, against a small model of a battery.
    cc -o test_prana tests/test_prana.c prana/PranaLogic.c && ./test_prana                                       */
#include "../prana/PranaLogic.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static int failed;
#define CHECK(what, ok) do { if (ok) printf("PASS  %s\n", what); else { printf("FAIL  %s  (line %d)\n", what, __LINE__); failed++; } } while (0)

// A battery: +0.6 % a minute while charging, the phone uses 0.2 % a minute, a pause takes 90 s to have an effect.
typedef struct {
    double t, level, temp, room;
    bool plugged, told, inhibited, deaf, sticky;
    double told_at;
    int pauses, resumes;
    double top;
} Battery;

static PranaReading look(const Battery *b) {
    PranaReading r = { b->t, (int)(b->level + 0.5), b->temp, b->plugged, b->plugged && !b->inhibited && b->level < 100 };
    return r;
}

static void minutes(Battery *b, PranaSettings s, PranaState *st, double n) {
    for (double end = b->t + n * 60; b->t < end; b->t += 30) {
        PranaOrder o = prana_step(s, st, look(b));
        if (o == PranaPause) { b->told = true; b->told_at = b->t; b->pauses++; }
        if (o == PranaResume) { b->told = false; b->told_at = b->t; b->resumes++; }
        if (!b->deaf && b->t - b->told_at >= 90) b->inhibited = b->told;
        bool on = look(b).charging;
        if (on) b->level += 0.3; else if (!b->plugged) b->level -= 0.1;
        if (b->level > 100) b->level = 100;
        if (b->level > b->top) b->top = b->level;
        b->temp += ((on ? b->room + 9 : b->room + 2) - b->temp) * 0.03;
    }
}

int main(void) {
    PranaSettings s = { true, 80, 5, true, 38, 36 };
    {   // a night on the charger from 30 %
        Battery b = { .level = 30, .temp = 27, .room = 24, .plugged = true, .told_at = -1000 };
        PranaState st = { 0 };
        minutes(&b, s, &st, 480);
        CHECK("a night: stops at the limit", b.top >= 79.5 && b.top <= 82);
        CHECK("a night: one pause, no going back and forth", b.pauses == 1 && b.resumes == 0);
        CHECK("a night: the reason is the limit", st.reason == PranaAtLimit);
        b.plugged = false;
        minutes(&b, s, &st, 5);
        CHECK("the plug is pulled: the battery is let go", st.reason == PranaFree && b.resumes == 1 && !b.told);
        minutes(&b, s, &st, 60);
        b.plugged = true;
        minutes(&b, s, &st, 60);
        CHECK("plugged in again at about 74 %: charges to the limit and rests", b.top <= 82 && st.reason == PranaAtLimit);
    }
    {   // resting on the charger while the phone uses the battery a little: starts again only at limit - gap
        Battery b = { .level = 80, .temp = 27, .room = 24, .plugged = true, .told_at = -1000 };
        PranaState st = { 0 };
        minutes(&b, s, &st, 5);
        b.level = 77;
        minutes(&b, s, &st, 3);
        CHECK("77 %: still resting", st.reason == PranaAtLimit && b.resumes == 0);
        b.level = 75;
        minutes(&b, s, &st, 3);
        CHECK("75 %: charges again", st.reason == PranaFree && b.resumes == 1);
    }
    {   // a hot room
        Battery b = { .level = 40, .temp = 30, .room = 31, .plugged = true, .told_at = -1000 };
        PranaState st = { 0 };
        minutes(&b, s, &st, 60);
        CHECK("hot: it paused", b.pauses >= 1);
        CHECK("hot: it never went far over the border", b.temp < 39.5);
        int before = b.pauses;
        minutes(&b, s, &st, 60);
        CHECK("hot: a few pauses an hour, not dozens", b.pauses - before <= 6);
        PranaSettings off = s; off.heat = false;
        b.level = 50;                                                    // (two hours brought it near the limit)
        minutes(&b, off, &st, 2);
        CHECK("heat pause switched off: charges", st.reason == PranaFree);
    }
    {   // 100 % this once
        Battery b = { .level = 70, .temp = 27, .room = 22, .plugged = true, .told_at = -1000 };
        PranaState st = { 0 };
        minutes(&b, s, &st, 60);
        CHECK("rests at 80 % before", st.reason == PranaAtLimit);
        st.full = true;
        minutes(&b, s, &st, 90);
        CHECK("once: goes to 100 %", b.top >= 99.5);
        b.plugged = false; minutes(&b, s, &st, 1);
        CHECK("once: over when the plug is pulled", !st.full);
        b.level = 78; b.plugged = true; b.top = 0; minutes(&b, s, &st, 60);
        CHECK("the next charge stops at 80 % again", b.top <= 82);
    }
    {   // a battery that does not listen
        Battery b = { .level = 78, .temp = 27, .room = 22, .plugged = true, .deaf = true, .told_at = -1000 };
        PranaState st = { 0 };
        minutes(&b, s, &st, 120);
        CHECK("deaf: told four times, then left alone", b.pauses == 4 && b.resumes == 1 && st.deaf);
        b.plugged = false; minutes(&b, s, &st, 1); b.level = 85; b.plugged = true; minutes(&b, s, &st, 1);
        CHECK("deaf: tried again at the next plug", b.pauses == 5);
    }
    {   // iOS lets it charge again in the middle of the night
        Battery b = { .level = 80, .temp = 27, .room = 24, .plugged = true, .told_at = -1000 };
        PranaState st = { 0 };
        minutes(&b, s, &st, 30);
        b.told = false; b.inhibited = false; b.told_at = -1000;
        minutes(&b, s, &st, 10);
        CHECK("someone else resumed it: paused again", b.pauses == 2 && b.inhibited);
    }
    {   // switched off, odd settings, no readings
        PranaState st = { 0 };
        PranaSettings off = s; off.enabled = false;
        PranaReading r = { 0, 90, 45, true, true };
        CHECK("off: nothing is done", prana_step(off, &st, r) == PranaNothing);
        prana_step(s, &st, r);
        CHECK("switched off while resting: charges", prana_step(off, &st, r) == PranaResume);
        PranaSettings odd = prana_sane((PranaSettings){ true, 5, 90, true, 0.0 / 0.0, 90 });
        CHECK("odd settings are pulled into range", odd.limit == 50 && odd.gap == 30 && odd.hot == 30 && odd.cool < odd.hot);
        PranaState none = { 0 };
        PranaReading blank = { 0, -1, -100, true, true };
        CHECK("no reading: nothing is done", prana_step(s, &none, blank) == PranaNothing);
        PranaState rest = { 0 };
        prana_step(s, &rest, (PranaReading){ 0, 80, 30, true, true });
        CHECK("no reading while resting: goes on resting", prana_step(s, &rest, (PranaReading){ 60, -1, -100, true, false }) == PranaNothing && rest.reason == PranaAtLimit);
        PranaSettings full = s; full.limit = 100; full.heat = false;
        PranaState st2 = { 0 };
        CHECK("limit 100: never pauses", prana_step(full, &st2, (PranaReading){ 0, 100, 44, true, true }) == PranaNothing);
        CHECK("near the limit it stays awake", prana_watch_closely(s, &none, (PranaReading){ 0, 72, 30, true, true }));
        CHECK("far from it, it does not", !prana_watch_closely(s, &none, (PranaReading){ 0, 50, 30, true, true }));
        CHECK("nor on battery", !prana_watch_closely(s, &none, (PranaReading){ 0, 79, 30, false, false }));
    }
    printf(failed ? "%d check(s) failed\n" : "all checks passed\n", failed);
    return failed != 0;
}
