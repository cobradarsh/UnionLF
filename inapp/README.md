# Wingman inside one app

Wingman Plus runs in SpringBoard and needs a jailbreak. On an iPhone without one, code can only run inside an app. This
folder builds the same bubble, sheet, vibes and reader as a library for **WhatsApp**, to go into a copy of WhatsApp that
is signed on the PC anyway (a sideloaded one, such as Watusi's). It shows in that app only.

## What is different from the tweak

| Tweak (SpringBoard) | Here (`WM_IN_APP=1`) |
|---|---|
| A picture of the whole screen from iOS | The app's own windows are drawn; Wingman's are left out (`WICapture.m`) |
| The keyboard's place from SpringBoard | The app's keyboard notices and its message box (`WIApp.m`) |
| A tapped reply is copied, I paste it | It goes straight into the message box, behind what is typed there. It is never sent |
| The bubble lies above the keyboard | It moves up out of the keyboard's way and back |
| Settings in the tweak's own file | The Wingman app's settings and keys, through the App Group both are signed with (`WIStore.m`) |
| The sheet hides under the lock screen | The sheet closes when the app is left, "Last replies" brings it back |

Not in here: auto-scroll, icon themes, the list of apps, the SSH self-test.

## Rules

* A crash in here is a crash of the app. Nothing of the app is hooked or replaced; nothing starts before it is on screen;
  after three starts in a row that ended within seconds the library sits out one launch.
* No weak references to blocks. Inside WhatsApp, 1.7.8 went down on one (`WMModels.m`, October 2026).
* The app may have its own versions of the Keychain and preference calls: use `WISecItem…` and `CFPreferences…`.
* `Documents/Wingman.log` in the app gets counts, names and states. Never what is on the screen, never a key.

## Building

`.github/workflows/inapp.yml` runs on every push to `wingman-inapp`: the logic tests, `build.sh` (the library, and a
made-up chat app for the Simulator) and `test/run.sh`, which goes through all of it: bubble, keyboard, capture, reading,
replies from a made-up server into the box, the model list, Settings, leaving the app, the start guard.

`out/Wingman.dylib` has the install name `@executable_path/Frameworks/Wingman.dylib`. It goes into the app's
`Frameworks` folder and is added to the app's program as the **last** library, then everything is signed again.
