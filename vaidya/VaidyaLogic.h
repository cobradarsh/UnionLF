/*  VaidyaLogic.h — when is it a loop? Plain C, tested by tests/test_vaidya.c.                                       */
#pragma once
#include <stdbool.h>

// SpringBoard has to live this long for a start to count as good. iOS ends one that hangs after a minute without an answer
// (watchdogd: six rounds of ten seconds), so a hang that begins within the first two minutes still counts.
#define VAIDYA_QUICK 180.0
#define VAIDYA_WINDOW 3600.0        // bad starts further apart than this have nothing to do with each other
#define VAIDYA_MOST 8

typedef enum {
    VaidyaEndUnknown = 0,           // a respring by hand, an update, a restart: says nothing
    VaidyaEndCrash,                 // it crashed, hung or was killed for using too much memory
} VaidyaEnd;

typedef struct {
    double started, ended;          // seconds since 1970
    VaidyaEnd end;
    bool safe;                      // safe mode: no tweaks were loaded
} VaidyaRun;

typedef struct {
    int bad;                        // bad starts in a row
    double at[VAIDYA_MOST];         // when they ended
    int stage;                      // what was done in this loop: 0 nothing, 1 a tweak was turned off, 2 safe mode
} VaidyaState;

typedef enum { VaidyaNothing = 0, VaidyaTurnOff, VaidyaSafeMode } VaidyaOrder;

VaidyaOrder vaidya_ended(VaidyaState *st, VaidyaRun run, int most);      // most: so many bad starts are a loop (3)
bool vaidya_lives(VaidyaState *st, double started, double now, bool safe);  // it has lived long enough: true when a loop is over
