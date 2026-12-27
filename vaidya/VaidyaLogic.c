/*  VaidyaLogic.c — see VaidyaLogic.h.                                                                               */
#include "VaidyaLogic.h"
#include <string.h>

static void forget(VaidyaState *st, double now) {                        // bad starts from long ago
    int keep = 0;
    for (int i = 0; i < st->bad; i++) if (now - st->at[i] <= VAIDYA_WINDOW && st->at[i] <= now + 60) st->at[keep++] = st->at[i];
    st->bad = keep;
}

VaidyaOrder vaidya_ended(VaidyaState *st, VaidyaRun run, int most) {
    if (st->bad < 0 || st->bad > VAIDYA_MOST) memset(st, 0, sizeof *st); // a damaged file
    if (most < 2) most = 2;
    if (most > VAIDYA_MOST) most = VAIDYA_MOST;
    double lived = run.ended - run.started;
    if (run.safe) return VaidyaNothing;                                  // safe mode proves nothing about the tweaks
    if (lived >= VAIDYA_QUICK) { st->bad = 0; st->stage = 0; }           // that start was good; a crash after it is a new story
    if (run.end != VaidyaEndCrash || lived >= VAIDYA_QUICK || lived < 0) return VaidyaNothing;
    forget(st, run.ended);
    if (st->bad == VAIDYA_MOST) { memmove(st->at, st->at + 1, sizeof st->at - sizeof st->at[0]); st->bad--; }
    st->at[st->bad++] = run.ended;
    // after the first tweak was turned off two more bad starts are enough
    if (st->bad < (st->stage == 0 ? most : 2)) return VaidyaNothing;
    st->bad = 0;
    st->stage = st->stage == 0 ? 1 : 2;
    return st->stage == 1 ? VaidyaTurnOff : VaidyaSafeMode;
}

bool vaidya_lives(VaidyaState *st, double started, double now, bool safe) {
    if (safe || now - started < VAIDYA_QUICK) return false;
    bool was = st->bad > 0 || st->stage > 0;
    st->bad = 0;
    st->stage = 0;
    return was;
}
