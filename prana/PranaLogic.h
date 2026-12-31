/*  PranaLogic.h — when to pause charging and when to start again. Plain C without any iOS part, so tests/test_prana.c
    can run whole charging nights through it.                                                                     */
#pragma once
#include <stdbool.h>

typedef struct {
    bool enabled;
    int limit;                  // percent, 100: no limit
    int gap;                    // starts again this far below the limit
    bool heat;                  // pause when hot
    double hot;                 // °C: pause from here on
    double cool;                // °C: start again from here down
    bool hold;                  // undo what creeps in while it rests
} PranaSettings;

typedef struct {
    double now;                 // seconds, any clock that does not jump
    int level;                  // percent, -1: not known
    double temp;                // °C, below -40: not known
    bool plugged;
    bool charging;              // what the battery says: current is going in
    bool wired;                 // it hangs on a cable, not on a wireless charger
    bool locked;                // nobody is using the phone
} PranaReading;

typedef enum { PranaFree = 0, PranaAtLimit, PranaTooHot } PranaReason;

typedef struct {
    PranaReason reason;         // why charging is paused, PranaFree: it is not
    bool full;                  // "charge to 100 % this once", until the plug is pulled
    double asked;               // when a pause began or ended, or when the pause was last asked for again
    int tries;                  // how often it was told without effect
    bool firm;                  // the gentle way is not enough: the second one is used, too
    bool deaf;                  // this battery does not listen: nothing more is tried until the next plug
    bool plugged;
    int limit;                  // the limit it rests at: a higher one counts at once
    int rest;                   // the level at which that rest began
    bool drain;                 // the level has crept up: the phone is to run on its battery for a while
    bool stuck;                 // plugged in and free to charge, but nothing goes in…
    double again;               // …so it is told to charge once more from then on
} PranaState;

typedef enum {
    PranaNothing = 0,
    PranaPause,                 // tell the battery to stop
    PranaResume,                // tell it to charge again
} PranaOrder;

PranaSettings prana_sane(PranaSettings s);          // keeps odd settings from doing harm
PranaOrder prana_step(PranaSettings s, PranaState *st, PranaReading r);
bool prana_watch_closely(PranaSettings s, const PranaState *st, PranaReading r);   // plugged in and near a border
