# Wingman for a stock iPhone (no jailbreak)

An ordinary app that carries a custom keyboard. It is the same Wingman as the tweak (same vibes, same prompts,
same chat reader, same AI calls), reached a different way, because an app cannot draw over other apps:

1. In the chat, take a screenshot.
2. Switch to the Wingman keyboard (globe key).
3. Pick a vibe. The keyboard reads the newest screenshot from Photos and shows three replies.
4. Tap a reply. It is typed into the message box.

`Typed` on the keyboard writes from what is in the message box alone, for screens that cannot be captured.

Version 1.0.4 checks the full-quality image from Photos and checks it again after any keyboard crop. Solid or
near-solid screenshots are rejected before OCR or an AI request, with a message to inspect the image in Photos.
If the newest selected capture is blank, Wingman never substitutes an older conversation. This detects a blocked
capture; a stock app cannot recover content that is already blank in Photos. Use `Typed` for that screen.

Version 1.0.5 is the same app built for the newest iPhones (iPhone 18 Pro Max, iOS 27): compiled with the iOS 27
SDK, smallest-code settings with unused code removed and the binaries stripped, animations at 120 Hz on ProMotion
screens, and a taller keyboard (372 points instead of 324) on Plus and Pro Max screens held upright. The made-up
chat the self-test reads is left out of the phone app (a quarter of the .ipa). It still
installs on iOS 16 and later. The warning for a blank screenshot now stays up until a new screenshot is taken
(in 1.0.4 it went away after two seconds).

Version 1.0.6 says so when the keyboard is not in the installed copy. The keyboard is an app extension, and some
signing tools remove extensions (a switch often named "Remove PlugIns" or "Remove app extensions"): the app then
opens, but Settings has no Wingman keyboard to add. The set-up card now shows this in red, and the status text
lists whether the keyboard is inside and what kind of profile the app and the keyboard were signed with.

## Layout

| Folder | What it is |
| --- | --- |
| `App/` | the app: set up, AI key, "Try it here", status, self-test |
| `Keyboard/` | the keyboard extension, a thin host around the panel |
| `Shared/` | compiled into both: the panel (`WAPanel`), settings, screenshots, the reply engine |
| `../WMPrompts.m` `../WMOCR.m` `../WMAPIClient.m` `../WMModels.m` `../Wingman.h` | the tweak's own files, compiled unchanged |
| `tools/` | `gen_vibes.py` (vibe list from `WPSheet.m`), `make_assets.py` (icon and the made-up test chat) |

`Shared/WASettings.m` and `Shared/WAApps.m` stand in for the tweak's `WMSettings` and `WMApps`.

## Building

GitHub builds it (`.github/workflows/stock.yml`) on every push that touches these files, on its `xcode-27`
machine (iOS 27 SDK, iPhone 18 Pro Max simulator); started by hand, the workflow takes another machine name:

- `wingman-app-ipa`: `Wingman-<version>.ipa`, signed ad hoc only. Sign it for a phone with an Apple ID
  (Sideloadly, AltStore, or Xcode).
- `wingman-app-selftest`: `selftest.txt` and pictures of the app's screens from the iOS Simulator
  (`shots/device.txt` names the simulated iPhone: the newest Pro Max, or the one named in `WA_SIM_DEVICE`).
  The Simulator runs the Release build, optimised like the .ipa.
- `wingman-app-build-logs`: the build logs and `dsym/`, the symbol files for reading a crash report.

On a Mac: `bash stock/build.sh && bash stock/selftest.sh`.

After adding or reordering a vibe in `WPSheet.m`: `python stock/tools/gen_vibes.py .` (the tests fail until then).

## What the Simulator run covers, and what it cannot

Covered: the app starts, settings are stored and read back, the clipboard hand-off, every vibe builds a prompt,
Photos access, the chat reader on a sample screenshot, the panel's screens.

Not covered, needs a real phone: the keyboard inside other apps, its memory limit while reading a screenshot,
Photos access from the keyboard, and whether the signing tool keeps the shared App Group. If the group is lost,
the app says so and offers "Copy settings to the keyboard"; the keyboard then shows "Import settings".

## Launch switches (used by `selftest.sh`)

- `-wa-selftest 1` writes `Documents/selftest.txt`
- `-wa-screen try` opens "Try it here"; `-wa-screen replies` opens it with three sample replies
- `-wa-screen keyboard` opens a text box that asks for the Wingman keyboard (the build switches it on first)
- `-wa-screen settings` opens the app's page in Settings (it has a Keyboards row when iOS registered the keyboard)
