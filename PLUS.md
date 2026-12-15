# Aura Glass Plus

A modified build of [Aura Glass](https://github.com/RAtnik00/auraglass) 0.1.1 beta 5 by RAtnik00
(GPL-3.0-only), made for one phone: an iPhone 14 Pro Max on iOS 16.5 with the RootHide jailbreak.
Everything upstream does is still here. The changes, first made on 2026-12-15:

## Built for RootHide and arm64e

- Compiled directly for RootHide (`THEOS_PACKAGE_SCHEME=roothide`, arm64e only) instead of being
  a rootless package converted by RootHide's patcher. The four binaries link only iOS's own
  libraries and the hooking library, and contain no `/var/jb` path, so they no longer rely on
  the patcher's compatibility layer being loaded into backboardd and SpringBoard.
- The renderer finds the jailbreak's files from its own path (`LiveRenderer/LGJBRoot.h`) and
  links nothing from the jailbreak into backboardd.
- Own package id (`com.adarsh.auraglassplus`) that replaces the upstream package and keeps its
  settings (same preference domain).

## A crash guard for the live renderer

The live refraction runs inside backboardd, the process that draws the screen. A crash there
restarts SpringBoard with it, and a crash on every start is a respring loop.
`LiveRenderer/LGRendererGuard.h` makes the renderer stand down by itself: three crashes inside
its own start-up or first draws within 24 hours, or four starts of backboardd within 90 seconds,
pause it. The rest of the glass keeps working with the still material. Settings shows the state
and has "Try Again"; a new build of the package starts clean. After the first draws the guard
writes nothing.

The renderer also reports how far it got (loaded, registered, drawing, or why it stopped), which
Settings shows as "Live Glass > Status".

## Less work at rest

- Control Center tiles and App Library cards are kept in step with their animations by a pass
  over all of them on every frame. That pass never stopped once a tile existed, so after the
  first look at Control Center SpringBoard spent about a tenth of a core on it for as long as
  the screen was on, in apps too. It now pauses half a second after the last tile stops moving
  and starts again before the next frame on a touch, a layout change or a Control Center
  transition; a look four times a second catches anything else.
- The Dock's edge light followed the motion sensor twenty times a second and sent a change to
  the render server on every reading, sensor noise included, whenever the phone was not lying
  level. It is now redrawn only when it would visibly move, glides between readings at the
  display's rate, and reads the sensor four times less often while the phone is held still.
  There is a switch for it.
- Which section (Dock, folders, notifications, ...) a glass surface belongs to was worked out
  from class names for every ancestor view on every layout, three times per surface. The answer
  per class is now remembered. Results are identical.

## Edge colour

Settings > Aura Glass > Edge Colour: **White** (the original), **Gold** (default: warm gold
highlights on the rims, bevels and Control Centre outlines) and **Noir Gold** (gold highlights
on dark glass, in Dark Mode). Applied live, no respring. The refraction shader is unchanged.

## Smaller things

- The renderer's debug-log build did not compile (`mach_absolute_time` undeclared); fixed.
- The About page showed version 0.1.1~beta2; it now shows the package's version, checked at
  build time.
- `diag/agdiag.c`: a small on-device tool that prints the renderer's state and measures CPU,
  wake-ups and memory of backboardd and SpringBoard. Not part of the package.
- CI (`.github/workflows/build.yml`) runs upstream's tests plus new ones, compiles the Metal
  shader the phone will compile, and refuses a package whose binaries are not versioned arm64e
  or link anything outside iOS.

## Not changed

The glass shader, its geometry and the list of surfaces it is drawn on. Other devices and iOS
versions are not tested with this build; use upstream's package there.
