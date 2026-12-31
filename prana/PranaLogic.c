/*  PranaLogic.c — see PranaLogic.h.                                                                              */
#include "PranaLogic.h"

#define EFFECT_SECONDS 150      // iOS takes up to two minutes to act on it
#define HOT_SECONDS 35          // where the battery obeys it does so within 20 s, and heat is no time to wait
#define MOST_TRIES 4
#define AGAIN_SECONDS 600
#define CREEP 3                 // percent
#define LOW_LEVEL 20            // a nearly empty battery is only spared real heat
#define LOW_HOT 43
#define LOW_COOL 41
#define GENTLE_FROM 40          // percent. An iPhone 14 Pro Max ignored the gentle way at 2 to 29 %, and obeyed it from 31 % on

static bool known_level(PranaReading r) { return r.level >= 0 && r.level <= 100; }
static bool known_temp(PranaReading r) { return r.temp > -40 && r.temp < 120; }
static bool needs_both(PranaReading r) { return known_level(r) && r.level < GENTLE_FROM; }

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
        if (st->reason == PranaAtLimit && st->limit >= s.limit && r.level > s.limit - s.gap) return PranaAtLimit;
    } else if (!st->full && s.limit < 100 && st->reason == PranaAtLimit) {
        return PranaAtLimit;                                             // no reading: leave it as it is
    }
    if (s.heat) {
        bool low = known_level(r) && r.level < LOW_LEVEL && s.hot < LOW_HOT;
        double hot = low ? LOW_HOT : s.hot, cool = low ? LOW_COOL : s.cool;
        if (known_temp(r)) {
            if (r.temp >= hot) return PranaTooHot;
            if (st->reason == PranaTooHot && r.temp > cool) return PranaTooHot;
        } else if (st->reason == PranaTooHot) {
            return PranaTooHot;
        }
    }
    return PranaFree;
}

// Free to charge and yet nothing goes in: "charge" did not arrive, or somebody left a pause behind. Not from 75 % on, where
// iOS's own Optimized Battery Charging rests, and not when iOS may have stopped it for heat or cold.
static bool say_again(PranaSettings s, PranaState *st, PranaReading r) {
    bool stuck = s.enabled && r.plugged && !r.charging && known_level(r) && r.level < 75 && known_temp(r) && r.temp > 5 && r.temp < 38;
    bool new = stuck && !st->stuck;
    st->stuck = stuck;
    if (new) st->again = r.now + EFFECT_SECONDS;
    if (!stuck || r.now < st->again) return false;
    st->again = r.now + AGAIN_SECONDS;
    return true;
}

// A pause still lets a little in: 85 mA on an iPhone 14 Pro Max, 2 % an hour, so a night at 80 % would end at 95 %. Once the
// level has crept up by CREEP, the phone runs on its battery until it is back where the rest began. When the power returns,
// iOS plays its charging sound and lights up, so on a locked phone that waits until `gap` below. Not on a wireless charger:
// it may take a phone that draws nothing for a new one, again and again.
static bool drains(PranaSettings s, const PranaState *st, PranaReading r) {
    if (!s.hold || st->reason != PranaAtLimit || st->deaf) return false;
    if (!known_level(r)) return st->drain;
    if (!st->drain) return r.wired && r.level >= st->rest + CREEP;
    return r.level > (r.locked ? st->rest - s.gap : st->rest);
}

static PranaOrder step(PranaSettings s, PranaState *st, PranaReading r) {
    bool came = r.plugged && !st->plugged;
    if (r.plugged != st->plugged) {                                      // a plug pulled or put in starts afresh
        st->plugged = r.plugged;
        st->tries = 0;
        st->deaf = false;
        if (!r.plugged) st->full = false;
    }
    PranaReason was = st->reason, next = wanted(s, st, r);
    st->reason = next;
    if (next == PranaAtLimit && known_level(r)) st->limit = s.limit;
    if (next == PranaAtLimit && was != PranaAtLimit) st->rest = r.level;
    if (next == PranaFree) {
        st->tries = 0;
        if (was == PranaFree && !(came && s.enabled)) return say_again(s, st, r) ? PranaResume : PranaNothing;
        st->stuck = false;                                               // a new plug clears whatever was left behind, too
        st->asked = r.now;
        return PranaResume;
    }
    st->stuck = false;
    if (was == PranaFree) {
        st->asked = r.now;
        st->tries = 1;
        st->firm = needs_both(r);
        return st->deaf ? PranaNothing : PranaPause;
    }
    // paused already: is it? iOS or a new plug-in may have let it charge again
    if (!r.charging) {
        st->tries = 0;
        return PranaNothing;
    }
    bool hurry = st->reason == PranaTooHot && st->tries == 1 && !st->firm;
    if (st->deaf || r.now - st->asked < (hurry ? HOT_SECONDS : EFFECT_SECONDS)) return PranaNothing;
    if (st->tries >= MOST_TRIES) { st->deaf = true; return PranaResume; }   // give up cleanly
    st->tries++;
    st->firm = st->tries > 1 || needs_both(r);
    st->asked = r.now;
    return PranaPause;
}

PranaOrder prana_step(PranaSettings s, PranaState *st, PranaReading r) {
    s = prana_sane(s);
    PranaOrder order = step(s, st, r);
    st->drain = drains(s, st, r);
    return order;
}

bool prana_watch_closely(PranaSettings s, const PranaState *st, PranaReading r) {
    s = prana_sane(s);
    if (!s.enabled || !r.plugged) return false;
    if (st->reason == PranaTooHot) return r.charging && !st->deaf;           // told to rest and it goes on: the second way is next
    if (st->reason != PranaFree) return false;
    if (!r.charging && r.now - st->asked >= EFFECT_SECONDS) return false;   // nothing goes in: nothing to watch
    if (!st->full && s.limit < 100 && known_level(r) && r.level >= s.limit - 10) return true;
    return s.heat && known_temp(r) && r.temp >= s.hot - 3;
}
