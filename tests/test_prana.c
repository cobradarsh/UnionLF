/*  Whole charges run through Prana's decisions, minute by minute, against a small model of a battery.
    cc -o test_prana tests/test_prana.c prana/PranaLogic.c && ./test_prana                                       */
#include "../prana/PranaLogic.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static int failed;
#define CHECK(what, ok) do { if (ok) printf("PASS  %s\n", what); else { printf("FAIL  %s  (line %d)\n", what, __LINE__); failed++; } } while (0)

// A battery: +0.6 % a minute while charging, the phone uses 0.2 % a minute, a pause takes 90 s to have an effect.
// `lost`: so many times "charge" does not arrive. `weak`: the charger gives too little, nothing goes in.
// `creep`: what gets into a paused battery, `idle`: what the phone uses when it runs on it, both in % an hour.
typedef struct {
    double t, level, temp, room;
    bool plugged, told, inhibited, deaf, weak;
    double told_at;
    int pauses, resumes, lost;
    double top;
    double creep, idle, low;
    bool wireless, locked, cut;                                          // cut: the inflow is off
    int cuts, returns;                                                   // each return makes iOS play its charging sound
} Battery;

static PranaReading look(const Battery *b) {
    PranaReading r = { b->t, (int)(b->level + 0.5), b->temp, b->plugged, b->plugged && !b->inhibited && !b->weak && !b->cut && b->level < 100, b->plugged && !b->wireless, b->locked };
    return r;
}

static void minutes(Battery *b, PranaSettings s, PranaState *st, double n) {
    for (double end = b->t + n * 60; b->t < end; b->t += 30) {
        PranaOrder o = prana_step(s, st, look(b));
        if (o == PranaPause) { b->told = true; b->told_at = b->t; b->pauses++; }
        if (o == PranaResume) { b->resumes++; if (b->lost > 0) b->lost--; else { b->told = false; b->told_at = b->t; } }
        if (!b->deaf && b->t - b->told_at >= 90) b->inhibited = b->told;
        if (st->drain != b->cut) { b->cut = st->drain; if (b->cut) b->cuts++; else if (b->plugged) b->returns++; }
        bool on = look(b).charging;
        if (on) b->level += 0.3; else if (!b->plugged) b->level -= 0.1;
        else if (b->cut) b->level -= b->idle / 120;
        else if (b->inhibited) b->level += b->creep / 120;
        if (b->level > 100) b->level = 100;
        if (b->level > b->top) b->top = b->level;
        if (b->cut && (b->low == 0 || b->level < b->low)) b->low = b->level;
        b->temp += ((on ? b->room + 9 : b->room + 2) - b->temp) * 0.03;
    }
}

// A nearly empty iPhone 14 Pro Max on a fast charger, second by second, with the numbers of 30 December 2026: 5 A is 0.035 % a
// second and heats the cell by 0.045 degrees a second; the sensor sits where the current goes in and shows 10 degrees more than
// the cell, half of it after 8 seconds; the battery is read every 20 s; below 30 % it ignores the gentle way.
typedef struct { double peak, minutes; int pauses; } Fast;
static Fast fast_charge(PranaSettings s, double level, double until) {
    PranaState st = { 0 };
    Fast f = { 0 };
    bool rests = false;
    double cell = 34, sensor = 34, t = 0;
    while (level < until && t < 3 * 3600) {
        PranaOrder o = prana_step(s, &st, (PranaReading){ t, (int)(level + 0.5), sensor, true, !rests, true });
        if (o == PranaPause) { f.pauses++; if (st.firm || level >= 30) rests = true; }
        if (o == PranaResume) rests = false;
        for (int i = 0; i < 20; i++, t++) {
            if (!rests) level += 0.035;
            cell += (rests ? 0 : 0.045) - (cell - 27) / 600;
            sensor += (cell + (rests ? 0 : 10) - sensor) / 12;
            if (sensor > f.peak) f.peak = sensor;
        }
    }
    f.minutes = t / 60;
    return f;
}

int main(void) {
    PranaSettings s = { true, 80, 5, true, 38, 36 };
    {   // a night on the charger from 30 %
        Battery b = { .level = 30, .temp = 27, .room = 24, .plugged = true, .told_at = -1000 };
        PranaState st = { 0 };
        minutes(&b, s, &st, 480);
        CHECK("a night: stops at the limit", b.top >= 79.5 && b.top <= 82);
        CHECK("a night: \"charge\" at the plug, one pause, no going back and forth", b.pauses == 1 && b.resumes == 1);
        CHECK("a night: the reason is the limit", st.reason == PranaAtLimit);
        b.plugged = false;
        minutes(&b, s, &st, 5);
        CHECK("the plug is pulled: the battery is let go", st.reason == PranaFree && b.resumes == 2 && !b.told);
        minutes(&b, s, &st, 60);
        b.plugged = true;
        minutes(&b, s, &st, 60);
        CHECK("plugged in again at about 74 %: charges to the limit and rests", b.top <= 82 && st.reason == PranaAtLimit);
    }
    {   // the level creeps up while it rests: 2 % an hour, as measured
        PranaSettings hold = s;
        hold.hold = true;
        Battery night = { .level = 60, .temp = 27, .room = 24, .plugged = true, .told_at = -1000, .creep = 2, .idle = 1, .locked = true }, b = night;
        PranaState st = { 0 };
        minutes(&b, s, &st, 480);
        CHECK("creeping, not undone: a night at 80 % ends above 90 %", b.level > 90 && b.cuts == 0);
        b = night; st = (PranaState){ 0 };
        minutes(&b, hold, &st, 480);
        CHECK("undone: never above 83 %, never below 75 %", b.top < 83.6 && b.level < 83 && b.level > 75 && b.cuts == 1);
        CHECK("and no charging sound in the night", b.returns == 0);
        CHECK("it is still the limit that it rests at", st.reason == PranaAtLimit && st.rest == 80);
        b.locked = false;                                                // in the morning the phone is taken in the hand
        minutes(&b, hold, &st, 2);
        CHECK("in use and back at its level: the power returns", !b.cut && b.returns == 1);
        b = night; st = (PranaState){ 0 }; b.level = 80; b.locked = false; b.idle = 8;
        minutes(&b, hold, &st, 600);
        // an hour from 80.5 to 82.5 %, a quarter of an hour back
        CHECK("in use for ten hours: between 80 and 83 %, cut every 75 minutes", b.top < 83.6 && b.low > 79.3 && b.cuts >= 7 && b.cuts <= 9);
        b = night; st = (PranaState){ 0 }; b.level = 96;
        minutes(&b, hold, &st, 480);
        CHECK("plugged in at 96 %: not taken down to 80 %", st.rest == 96 && b.cuts == 1 && b.low > 90.4 && b.top < 99.6);
        b = night; st = (PranaState){ 0 }; b.level = 80; b.wireless = true;
        minutes(&b, hold, &st, 300);
        CHECK("on a wireless charger it is left as it is", b.cuts == 0 && b.level > 89);
        b = night; st = (PranaState){ 0 }; b.level = 80;
        minutes(&b, hold, &st, 120);
        CHECK("(it is cut now)", b.cut);
        PranaReading none = look(&b);
        none.level = -1;
        CHECK("no reading while it is cut: goes on", prana_step(hold, &st, none) == PranaNothing && st.drain);
        PranaState copy = st;
        Battery c = b;
        c.plugged = false;
        minutes(&c, hold, &copy, 1);
        CHECK("the cable is pulled meanwhile: let go at once", !c.cut && !c.told && copy.reason == PranaFree && c.returns == 0);
        c = b; copy = st; copy.full = true;
        minutes(&c, hold, &copy, 60);
        CHECK("\"100 % this once\" meanwhile: charges", !c.cut && c.level > 99);
        c = b; copy = st;
        PranaSettings more = hold, off = hold, let = hold;
        more.limit = 95; off.enabled = false; let.hold = false;
        minutes(&c, more, &copy, 60);
        CHECK("a higher limit meanwhile: charges", !c.cut && c.top > 94);
        c = b; copy = st;
        minutes(&c, off, &copy, 1);
        CHECK("Prana is switched off meanwhile: let go", !c.cut && !c.told);
        c = b; copy = st;
        minutes(&c, let, &copy, 1);
        CHECK("only the undoing is switched off: rests on", !c.cut && c.told && copy.reason == PranaAtLimit);
        c = b; copy = st;
        minutes(&c, hold, &copy, 60 * 8);
        CHECK("locked for long: charges again at 75 %, up to the limit", c.returns >= 1 && c.low < 75.6 && c.low > 74.3 && c.top < 83.6);
        PranaState deaf = { .plugged = true, .reason = PranaAtLimit, .rest = 80, .deaf = true };
        prana_step(hold, &deaf, (PranaReading){ 0, 90, 30, true, true, true, true });
        CHECK("a battery that does not listen: left alone here, too", !deaf.drain);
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
        CHECK("deaf: told four times, then left alone", b.pauses == 4 && b.resumes == 2 && st.deaf);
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
    {   // a pause that somebody left behind (Prana was killed, a test was interrupted)
        Battery b = { .level = 40, .temp = 27, .room = 22, .plugged = true, .told = true, .inhibited = true, .told_at = -1000 };
        PranaState st = { 0 };
        minutes(&b, s, &st, 10);
        CHECK("a pause left behind: cleared when Prana starts", b.resumes == 1 && !b.inhibited && b.level > 44);
        Battery c = { .level = 40, .temp = 27, .room = 22, .told = true, .inhibited = true, .told_at = -1000 };
        PranaState sc = { 0 };
        minutes(&c, s, &sc, 10);
        CHECK("on battery nothing is said", c.resumes == 0 && c.pauses == 0);
        c.plugged = true;
        minutes(&c, s, &sc, 10);
        CHECK("and when the plug is put in", c.resumes == 1 && !c.inhibited);
        Battery d = { .level = 40, .temp = 27, .room = 22, .plugged = true, .told = true, .inhibited = true, .told_at = -1000, .lost = 2 };
        PranaState sd = { 0 };
        minutes(&d, s, &sd, 30);
        CHECK("\"charge\" does not arrive twice: said a third time", d.resumes == 3 && !d.inhibited && d.level > 45);
        d.told = true; d.told_at = d.t;
        minutes(&d, s, &sd, 10);
        CHECK("somebody pauses it in the middle: let go again", d.resumes == 4 && !d.inhibited);
    }
    {   // a charger that gives too little
        Battery b = { .level = 40, .temp = 27, .room = 22, .plugged = true, .weak = true, .told_at = -1000 };
        PranaState st = { 0 };
        minutes(&b, s, &st, 120);
        CHECK("nothing goes in: said again every ten minutes, not more", b.resumes >= 10 && b.resumes <= 13 && b.pauses == 0);
        b.level = 76;
        int before = b.resumes;
        minutes(&b, s, &st, 60);
        CHECK("from 75 % on iOS may have its reasons: nothing is said", b.resumes == before);
        CHECK("and the phone may sleep, near the limit too", !prana_watch_closely(s, &st, look(&b)));
        b.level = 40; b.temp = 41;
        PranaSettings cold = s; cold.heat = false;
        CHECK("too warm for iOS: nothing is said", prana_step(cold, &st, look(&b)) == PranaNothing && !st.stuck);
    }
    {   // nearly empty and warm
        PranaState st = { .plugged = true };
        CHECK("5 % and 40 degrees: charges", prana_step(s, &st, (PranaReading){ 0, 5, 40, true, true }) == PranaNothing);
        CHECK("43 degrees: pauses all the same", prana_step(s, &st, (PranaReading){ 60, 5, 43, true, true }) == PranaPause && st.reason == PranaTooHot);
        CHECK("42 degrees: not yet", prana_step(s, &st, (PranaReading){ 300, 5, 42, true, false }) == PranaNothing && st.reason == PranaTooHot);
        CHECK("41 degrees: goes on", prana_step(s, &st, (PranaReading){ 360, 5, 41, true, false }) == PranaResume);
        CHECK("from 20 % on the chosen border counts", prana_step(s, &st, (PranaReading){ 600, 20, 40, true, true }) == PranaPause);
        CHECK("emptied to 19 % meanwhile: charges", prana_step(s, &st, (PranaReading){ 900, 19, 40, true, false }) == PranaResume);
        PranaSettings no = s; no.heat = false;
        PranaState cool = { .plugged = true };
        CHECK("switched off: heat does not count at all", prana_step(no, &cool, (PranaReading){ 0, 5, 44, true, true }) == PranaNothing);
    }
    {   // below about 30 % the battery ignores the gentle way: on 30 December it charged on for five minutes, up to 51.7 degrees
        PranaState st = { .plugged = true };
        CHECK("2 % and too warm: both ways at once", prana_step(s, &st, (PranaReading){ 0, 2, 43.5, true, true }) == PranaPause && st.firm);
        CHECK("it obeys: nothing more is said, and the phone may sleep", prana_step(s, &st, (PranaReading){ 20, 2, 42, true, false }) == PranaNothing
              && !prana_watch_closely(s, &st, (PranaReading){ 20, 2, 42, true, false }));
        PranaState half = { .plugged = true };
        PranaReading warm = { 0, 60, 39, true, true };
        CHECK("60 % and too warm: the gentle way first", prana_step(s, &half, warm) == PranaPause && !half.firm);
        warm.now = 20;
        CHECK("it goes on charging: looked at again soon", prana_step(s, &half, warm) == PranaNothing && prana_watch_closely(s, &half, warm));
        warm.now = 40;
        CHECK("40 s later: both ways", prana_step(s, &half, warm) == PranaPause && half.firm);
        PranaState full = { .plugged = true };
        PranaReading there = { 0, 80, 30, true, true };
        CHECK("at the limit: the gentle way first", prana_step(s, &full, there) == PranaPause && !full.firm);
        there.now = 60;
        CHECK("and no hurry", prana_step(s, &full, there) == PranaNothing);
        there.now = 160;
        CHECK("ignored for two and a half minutes: both ways", prana_step(s, &full, there) == PranaPause && full.firm);
        Fast f = fast_charge(s, 1, 34);
        printf("      a fast charger from 1 to 34 %%: %.0f minutes, %d pauses, %.1f degrees at most\n", f.minutes, f.pauses, f.peak);
        CHECK("a fast charger from 1 %: stays below 49 degrees", f.peak < 49);
        CHECK("and it gets on: 34 % within 50 minutes", f.minutes < 50);
    }
    {   // the limit is changed while it rests
        PranaState st = { .plugged = true };
        PranaSettings more = s, less = s;
        more.limit = 90; less.limit = 70;
        CHECK("rests at 80 %", prana_step(s, &st, (PranaReading){ 0, 80, 30, true, true }) == PranaPause);
        CHECK("a higher limit: charges at once", prana_step(more, &st, (PranaReading){ 60, 80, 30, true, false }) == PranaResume);
        CHECK("back again: rests", prana_step(s, &st, (PranaReading){ 120, 80, 30, true, true }) == PranaPause);
        CHECK("a lower one: goes on resting", prana_step(less, &st, (PranaReading){ 300, 80, 30, true, false }) == PranaNothing && st.reason == PranaAtLimit);
        CHECK("down to its own border", prana_step(less, &st, (PranaReading){ 600, 66, 30, true, false }) == PranaNothing && prana_step(less, &st, (PranaReading){ 660, 65, 30, true, false }) == PranaResume);
        PranaState up = { .plugged = true };
        prana_step(less, &up, (PranaReading){ 0, 85, 30, true, true });
        CHECK("a higher one, still below the battery: rests, with its own border", prana_step(s, &up, (PranaReading){ 60, 85, 30, true, false }) == PranaNothing
              && prana_step(s, &up, (PranaReading){ 120, 76, 30, true, false }) == PranaNothing && prana_step(s, &up, (PranaReading){ 180, 75, 30, true, false }) == PranaResume);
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
        PranaState none = { .plugged = true };
        PranaReading blank = { 0, -1, -100, true, true };
        CHECK("no reading: nothing is done", prana_step(s, &none, blank) == PranaNothing);
        PranaState rest = { .plugged = true };
        prana_step(s, &rest, (PranaReading){ 0, 80, 30, true, true });
        CHECK("no reading while resting: goes on resting", prana_step(s, &rest, (PranaReading){ 60, -1, -100, true, false }) == PranaNothing && rest.reason == PranaAtLimit);
        PranaSettings full = s; full.limit = 100; full.heat = false;
        PranaState st2 = { .plugged = true };
        CHECK("limit 100: never pauses", prana_step(full, &st2, (PranaReading){ 0, 100, 44, true, true }) == PranaNothing);
        CHECK("near the limit it stays awake", prana_watch_closely(s, &none, (PranaReading){ 0, 72, 30, true, true }));
        CHECK("far from it, it does not", !prana_watch_closely(s, &none, (PranaReading){ 0, 50, 30, true, true }));
        CHECK("nor on battery", !prana_watch_closely(s, &none, (PranaReading){ 0, 79, 30, false, false }));
        CHECK("nor when nothing goes in", !prana_watch_closely(s, &none, (PranaReading){ 1000, 79, 30, true, false }));
        none.asked = 900;
        CHECK("but it waits for what it asked for", prana_watch_closely(s, &none, (PranaReading){ 1000, 79, 30, true, false }));
    }
    printf(failed ? "%d check(s) failed\n" : "all checks passed\n", failed);
    return failed != 0;
}
