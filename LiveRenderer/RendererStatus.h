#pragma once

static const char LGRendererStatusNotification[] = "io.github.ratnik00.auraglass.live.status";
static const unsigned long long LGRendererDockAndFoldersVersion = 1;
static const unsigned long long LGRendererSystemHostsVersion = 2;
static const unsigned long long LGRendererControlCenterOpticsVersion = 3;
static const unsigned long long LGRendererProtocolVersion = 4;

static inline unsigned long long LGValidRendererVersion(unsigned long long version) {
    return version >= LGRendererDockAndFoldersVersion && version <= LGRendererProtocolVersion ? version : 0;
}

// Aura Glass Plus: how far the renderer got in backboardd, as the state value of a second Darwin
// notification. Settings and agdiag read it, so "the glass is not live" comes with a reason.
static const char LGRendererStageNotification[] = "io.github.ratnik00.auraglass.live.stage";
enum LGRendererStage {
    LGRendererStageNotLoaded = 0,          // nothing has reported since the phone started
    LGRendererStageLoaded = 1,             // the library is in backboardd
    LGRendererStageRegistering = 2,        // its symbols were found; waiting for Core Animation's filter table
    LGRendererStageRegistered = 3,         // filters registered, nothing drawn yet
    LGRendererStageDrawing = 4,            // at least one glass surface has been drawn
    // reasons it is not running
    LGRendererStageUnsupportedSystem = 10, // iOS version outside 15-18, or 17
    LGRendererStagePaused = 11,            // the crash guard paused it (see LGRendererGuard.h)
    LGRendererStageNoQuartzCore = 12,
    LGRendererStageSymbolsMissing = 13,    // this QuartzCore build is not one the scanner knows
    LGRendererStageLayoutUnknown = 14,
    LGRendererStageRegistrationFailed = 15,
    LGRendererStageShaderFailed = 16,
    LGRendererStageHooksFailed = 17,
};
