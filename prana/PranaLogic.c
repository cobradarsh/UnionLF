/*  PranaLogic.c — see PranaLogic.h.                                                                              */
#include "PranaLogic.h"

#define EFFECT_SECONDS 150      // iOS takes up to two minutes to act on it
#define MOST_TRIES 4

static bool known_level(PranaReading r) { return r.level >= 0 && r.level <= 100; }
static bool known_temp(PranaReading r) { return r.temp > -40 && r.temp < 120; }

PranaSettings prana_sane(PranaSettings s) {
    if (s.limit < 50) s.limit = 50;
    if (s.limit > 100) s.limit = 100;
    if (s.gap < 2) s.gap = 2;
    if (s.gap > 30) s.gap = 30;
    if (!(s.hot >= 30)) s.hot = 30;
    if (s.hot > 45) s.hot = 45;
    if (!(s.cool <= s.hot - 1)) s.cool = s.hot - 2;
    return s;
}

// Why charging should stand still now, given why it does already (a border is crossed once, not back and forth).
static PranaReason wanted(PranaSettings s, const PranaState *st, PranaReading r) {
    if (!s.enabled || !r.plugged) return PranaFree;
    if (!st->full && s.limit < 100 && known_level(r)) {
        if (r.level >= s.limit) return PranaAtLimit;
        if (st->reason == PranaAtLimit && r.level > s.limit - s.gap) return PranaAtLimit;
    } else if (!st->full && s.limit < 100 && st->reason == PranaAtLimit) {
        return PranaAtLimit;                                             // no reading: leave it as it is
    }
    if (s.heat) {
        if (known_temp(r)) {
            if (r.temp >= s.hot) return PranaTooHot;
            if (st->reason == PranaTooHot && r.temp > s.cool) return PranaTooHot;
        } else if (st->reason == PranaTooHot) {
            return PranaTooHot;
        }
    }
    return PranaFree;
}

PranaOrder prana_step(PranaSettings s, PranaState *st, PranaReading r) {
    s = prana_sane(s);
    if (r.plugged != st->plugged) {                                      // a plug pulled or put in starts afresh
        st->plugged = r.plugged;
        st->tries = 0;
        st->deaf = false;
        if (!r.plugged) st->full = false;
    }
    PranaReason was = st->reason, next = wanted(s, st, r);
    st->reason = next;
    if (next == PranaFree) {
        st->tries = 0;
        if (was == PranaFree) return PranaNothing;
        st->since = r.now;
        st->asked = r.now;
        return PranaResume;
    }
    if (was == PranaFree) {
        st->since = r.now;
        st->asked = r.now;
        st->tries = 1;
        return st->deaf ? PranaNothing : PranaPause;
    }
    // paused already: is it? iOS or a new plug-in may have let it charge again
    if (!r.charging) {
        st->tries = 0;
        return PranaNothing;
    }
    if (st->deaf || r.now - st->asked < EFFECT_SECONDS) return PranaNothing;
    if (st->tries >= MOST_TRIES) { st->deaf = true; return PranaResume; }   // give up cleanly
    st->tries++;
    st->asked = r.now;
    return PranaPause;
}

bool prana_watch_closely(PranaSettings s, const PranaState *st, PranaReading r) {
    s = prana_sane(s);
    if (!s.enabled || !r.plugged || st->reason != PranaFree) return false;
    if (!st->full && s.limit < 100 && known_level(r) && r.level >= s.limit - 10) return true;
    return s.heat && known_temp(r) && r.temp >= s.hot - 3;
}
