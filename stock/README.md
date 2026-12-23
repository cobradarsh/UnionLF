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

Version 1.0.15 makes Wingman a keyboard you can type with all day, in the look of the OLED Keyboard tweak: pure
black, gold letters and rims that glow. It opens on the letters (QWERTY, numbers and symbols pages), with
swipe typing, suggestions and autocorrect, shift and caps lock, delete that repeats and then takes whole words,
two spaces for ". ", and the space bar dragged sideways to move the cursor. Your Text Replacements and contact
names work as on Apple's keyboard (they stay in the keyboard's memory and are never written down). The button
at the top right of the letters takes the screen as it is and opens the vibes with it: with Wingman's screen
capture running the screen is taken in one tap, the letters cut off; without it the vibes read your newest
screenshot. ABC on the vibes goes back to the letters. The vibes wear the same gold on black.

Version 1.0.20 keeps one chat out of the next, and no longer loses replies:

- Two or three screenshots are read together only when they were taken within three minutes of the newest one, and
  a small picture of every screen that will be sent is shown. An ordinary photo is used only after a tap for it.
- When the keyboard closes, the screen taken with the camera button is dropped, the vibes are back in place of the
  replies, and the picture in the shared folder is deleted (also when the keyboard opens, and the screen capture
  part deletes it after five seconds if nobody read it).
- "Last replies" above the vibes brings the last ones back for ten minutes, also ones that came in after the
  keyboard had closed, if iOS let it finish. They are kept in the keyboard's own Caches folder, which cannot be read
  while the phone is locked, and are deleted the first time Wingman looks at them after that.
- The built-in Claude model is `claude-haiku-5-5`. The one before it was retired by Anthropic on 30 November 2026;
  where it was saved, the new one is used.
- A key typed for one provider is saved for that provider, also when another one is tapped before the key is done.
- The API keys are kept in the Keychain in place of the settings file, which a phone backup that is not encrypted
  holds as plain text. iOS counts an App Group as a Keychain group, so the app and the keyboard can both open them.
  The keyboard moves them the first time it opens (with Full Access); without an App Group they stay in the settings.
  iOS leaves Keychain items on the phone when an app is deleted: installed again, Wingman finds the keys there.
- "Again" tells the model which replies it wrote already, and the earlier ones stay below the new ones (15 at most).
- With the cursor inside a word the suggestions are for the whole word and take its place, and space corrects nothing.
- Two or three screenshots are opened in the keyboard only as large as they are sent, to save memory. One interrupted
  read no longer lowers the text reader: two in a row do, and only for a day.
- An answer the model did not get to finish is never shown as a reply, and the error messages name buttons that exist.

The words come from the Android Open Source Project's English word list (Apache License 2.0), the 60,000 most
common, with chat words and Hinglish added (`tools/make_words.py` builds `Keyboard/wa_words_en.txt`). Words that
list marks offensive are known but never offered: typed, they are left alone; no swipe, suggestion or
autocorrection gives them. Swipes are read in `Shared/wa_lex.c`, plain C that `tools/lex_test.c` tests on any
computer:

    python stock/tools/make_swipes.py stock/Keyboard/wa_words_en.txt swipes.txt
    cc -O2 -o lex_test stock/tools/lex_test.c stock/Shared/wa_lex.c -lm
    ./lex_test stock/Keyboard/wa_words_en.txt swipes.txt

(`make_swipes.py` writes 600 made-up swipes of common words on iPhone 18 Pro Max keys; on Windows,
`python -m ziglang cc` stands in for `cc`.)

## Layout

| Folder | What it is |
| --- | --- |
| `App/` | the app: set up, AI key, "Try it here", status, self-test |
| `Keyboard/` | the keyboard extension, a thin host around `WAKeyboard`, and the word list |
| `Shared/` | compiled into both: the keyboard (`WAKeyboard`: the letters `WAKeys`, the vibes `WAPanel`), the words (`WAWords`, `wa_lex.c`), settings, screenshots, the reply engine |
| `../WMPrompts.m` `../WMOCR.m` `../WMAPIClient.m` `../WMModels.m` `../Wingman.h` | the tweak's own files, compiled unchanged |
| `tools/` | `gen_vibes.py` (vibe list from `WPSheet.m`), `make_assets.py` (icon and the made-up test chat), `make_words.py` (the word list), `make_swipes.py` and `lex_test.c` (swipe and autocorrect tests) |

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
Photos access, the chat reader on a sample screenshot, the panel's screens, and the letters: the word list loads
from the keyboard, typos are fixed, 180 made-up swipes are read back (at least 85% right first time, 95% on the
bar), and typing through a made-up text box gives the right text (capitals, ". ", apostrophes, a Text
Replacement, a swipe taken back with one delete). Which screenshots go together, and the last replies: still there in
a new process, brought back, typed and swapped, gone after ten minutes.

Not covered, needs a real phone: the keyboard inside other apps, real fingers on the keys and swipes, the
one-tap capture with screen capture running, whether iOS lets the replies finish after the keyboard closed, its
memory limit while reading a screenshot,
Photos access from the keyboard, and whether the signing tool keeps the shared App Group. If the group is lost,
the app says so and offers "Copy settings to the keyboard"; the keyboard then shows "Import settings".

## Launch switches (used by `selftest.sh`)

- `-wa-selftest 1` writes `Documents/selftest.txt`
- `-wa-screen try` opens "Try it here"; `-wa-screen replies` opens it with three sample replies;
  `-wa-screen typing` opens it on the letters, with a few words typed and a swipe drawn;
  `-wa-screen last` opens it with made-up last replies to bring back
- `-wa-screen keyboard` opens a text box that asks for the Wingman keyboard (the build switches it on first)
