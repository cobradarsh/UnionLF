/*  WACapture.h — the screen, handed from Wingman's screen broadcast to its keyboard.

    iOS gives a keyboard no way to take a screenshot. A screen broadcast is the one thing a stock iPhone lets an
    app use to see other apps: you start it yourself (the Wingman app, or Control Centre), iOS shows its red
    recording mark for as long as it runs, and it hands every frame of the screen to Wingman's broadcast
    extension. That extension keeps only the newest frame in memory and saves nothing. When the keyboard's
    camera button is tapped it writes that one frame into the App Group, where the keyboard picks it up and
    deletes it.

    This file is compiled into the app, the keyboard and the broadcast extension; it needs nothing else of
    Wingman.                                                                                Adarsh · 2026   */

#import <Foundation/Foundation.h>
#import <CoreVideo/CoreVideo.h>

#define WA_CAPTURE_REQUEST "com.adarsh.wingman.capture.request"    // Darwin notification: "write the frame now"

NSURL *WACaptureDir(void);          // the App Group's folder, or nil when the signing left no group
NSURL *WACaptureFile(void);         // the one frame, a JPEG; nil without a group
BOOL WACaptureRunning(void);        // a broadcast said "still here" in the last few seconds
void WACaptureBeat(BOOL running);   // broadcast extension: say so (YES), or take the mark away (NO)
// One frame of the broadcast as a JPEG, upright. orientation: a CGImagePropertyOrientation (0 = as it is).
NSData *WACaptureJPEG(CVPixelBufferRef frame, uint32_t orientation);
