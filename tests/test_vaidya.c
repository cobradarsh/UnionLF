/*  Vaidya's idea of a loop, on made-up nights.                                                                      */
#include "../vaidya/VaidyaLogic.h"
#include <stdio.h>
#include <string.h>

static int failed;
#define CHECK(what, ok) do { if (ok) printf("PASS  %s\n", what); else { printf("FAIL  %s  (line %d)\n", what, __LINE__); failed++; } } while (0)

static double t;
static VaidyaOrder run(VaidyaState *st, double lived, VaidyaEnd end, bool safe) {
    VaidyaRun r = { t, t + lived, end, safe };
    t += lived + 2;
    return vaidya_ended(st, r, 3);
}

int main(void) {
    const VaidyaEnd crash = VaidyaEndCrash, hand = VaidyaEndUnknown;
    t = 1.8e9;
    {   // 1 December: killed for its memory 17 to 59 s after each start
        VaidyaState st = { 0 };
        VaidyaOrder a = run(&st, 17, crash, false), b = run(&st, 41, crash, false), c = run(&st, 59, crash, false);
        CHECK("the third quick one is a loop", a == VaidyaNothing && b == VaidyaNothing && c == VaidyaTurnOff);
        CHECK("it stops then", !vaidya_lives(&st, t, t + VAIDYA_QUICK - 1, false) && vaidya_lives(&st, t, t + VAIDYA_QUICK + 1, false) && st.bad == 0 && st.stage == 0);
        CHECK("said once", !vaidya_lives(&st, t, t + 300, false));
    }
    {   // it hangs: killed about a minute after it stopped answering
        VaidyaState st = { 0 };
        run(&st, 65, crash, false); run(&st, 80, crash, false);
        CHECK("a loop of hangs is one too", run(&st, 150, crash, false) == VaidyaTurnOff);
    }
    {   // the wrong one was turned off
        VaidyaState st = { 0 };
        run(&st, 20, crash, false); run(&st, 20, crash, false);
        CHECK("first the tweak", run(&st, 20, crash, false) == VaidyaTurnOff);
        CHECK("one more is not enough", run(&st, 20, crash, false) == VaidyaNothing);
        CHECK("two more: safe mode", run(&st, 20, crash, false) == VaidyaSafeMode);
    }
    {   // ElleKit's safe mode sits in between: crash, safe mode for 10 minutes, crash…
        VaidyaState st = { 0 };
        run(&st, 30, crash, false); run(&st, 600, hand, true); run(&st, 30, crash, false); run(&st, 600, hand, true);
        CHECK("safe mode in between does not hide a loop", run(&st, 30, crash, false) == VaidyaTurnOff);
        CHECK("nor is living in safe mode a good start", !vaidya_lives(&st, t, t + 500, true));
    }
    {   // resprings by hand while trying themes
        VaidyaState st = { 0 };
        bool any = false;
        for (int i = 0; i < 20; i++) any |= run(&st, 25, hand, false) != VaidyaNothing;
        CHECK("twenty resprings by hand: nothing", !any && st.bad == 0);
    }
    {   // a crash now and then
        VaidyaState st = { 0 };
        bool any = false;
        for (int i = 0; i < 10; i++) { any |= run(&st, 30, crash, false) != VaidyaNothing; any |= run(&st, 4000, crash, false) != VaidyaNothing; }
        CHECK("a crash after a good start does not count", !any);
        VaidyaState far = { 0 };
        any = false;
        for (int i = 0; i < 6; i++) { any |= run(&far, 30, crash, false) != VaidyaNothing; t += 3000; }
        CHECK("bad starts almost an hour apart: nothing", !any);
    }
    {   // a damaged file, and a clock that was set back
        VaidyaState st;
        memset(&st, 0x7f, sizeof st);
        CHECK("nonsense in the file does no harm", run(&st, 30, crash, false) == VaidyaNothing && st.bad == 1);
        t -= 86400;
        run(&st, 30, crash, false); run(&st, 30, crash, false);
        CHECK("the clock set back: still counts", run(&st, 30, crash, false) == VaidyaTurnOff);
        VaidyaState neg = { 0 };
        CHECK("an end before its start says nothing", vaidya_ended(&neg, (VaidyaRun){ t, t - 50, crash, false }, 3) == VaidyaNothing && neg.bad == 0);
    }
    printf(failed ? "%d check(s) failed\n" : "all checks passed\n", failed);
    return failed != 0;
}
