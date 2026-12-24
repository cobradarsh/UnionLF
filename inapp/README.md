# Wingman inside one app

Wingman Plus runs in SpringBoard and needs a jailbreak. On an iPhone without one, code can only run inside an app. This
folder builds the same bubble, sheet, vibes and reader as a library for **one app**, to go into a copy of it that is signed
on the PC. It shows in that app only. The first was WhatsApp (a sideloaded copy, such as Watusi's); since build 3 nothing in
it is WhatsApp's own: the library finds the message box and the list by what they are, and takes the kind of app from its ID.

Signing an app again makes it a changed copy. Some apps check for that, and some forbid it in their terms: then this is not
the way, and the keyboard of the Wingman app (`stock/`) is.

## What is different from the tweak

| Tweak (SpringBoard) | Here (`WM_IN_APP=1`) |
|---|---|
| A picture of the whole screen from iOS | The app's own windows are drawn; Wingman's are left out (`WICapture.m`) |
| The keyboard's place from SpringBoard | The app's keyboard notices and its message box (`WIApp.m`) |
| A tapped reply is copied, I paste it | It goes straight into the message box, behind what is typed there. It is never sent |
| The bubble lies above the keyboard | It moves up out of the keyboard's way and back |
| Settings in the tweak's own file | The Wingman app's settings and keys, through the App Group both are signed with (`WIStore.m`) |
| Hold and scroll: a new screen is told by comparing pictures | The chat itself says where it stands, too (`mainScroll`): two pages of short messages can look alike |
| The sheet hides under the lock screen | The sheet closes when the app is left, "Last replies" brings it back |
| What an app keeps out of screenshots is black in them | It is painted over in grey with a crossed-out eye, the sheet says so and the model is told not to guess (`WIApp.m`) |

Not in here: auto-scroll, icon themes, the list of apps, the SSH self-test.

## Only here: a part of the page

"Select a part" on the sheet (`WIPick.m`): the page comes up over the sheet, standing still, and I drag a frame around one
message, one photo or one answer. Lifting the finger is all it takes. The replies are about that part.

* The page to draw on is a picture like every other: what the app keeps out of pictures is grey there and in the part.
* What lies outside the frame is not sent. The reader on the phone still reads the whole page, since a piece does not show
  on which side a bubble sits, and keeps the lines inside the frame. The model is told what it got (`WMPrompts setParts:`).
* The part stands for the page the sheet opened with. A second part goes beside the first, in the page's order. With several
  screens on the sheet those stay, as background. The ✕ on a part takes it off; without the last one the page is back.

## Rules

* A crash in here is a crash of the app. Nothing of the app is hooked or replaced; nothing starts before it is on screen;
  after three starts in a row that ended within seconds the library sits out one launch.
* No weak references to blocks. Inside WhatsApp, 1.7.8 went down on one (`WMModels.m`, October 2026).
* The app may have its own versions of the Keychain and preference calls: use `WISecItem…` and `CFPreferences…`.
* `Documents/Wingman.log` in the app gets counts, names and states. Never what is on the screen, never a key.
* The cursor is noted before the sheet's window becomes key and put back before a reply goes in: iOS 26.2 moves it to the
  end behind the sheet, iOS 27.2 does not.

* What the app has closed to screenshots stays closed: it is looked for before every picture and painted over after it is
  drawn. Nothing here ever opens such a place.

## State, 24 December 2026

Build 5 for Wingman 1.0.105: any app (3), closed places (4), a part of the page (5). Build 2 was seen on a phone with iOS 27.0 (WhatsApp 26.49.75): the start with the Wingman app's settings
and key, real replies, a tapped reply in WhatsApp's own message box, the whole model list, hold and scroll on a settings
page (three places, three screens). Not tried on a phone: the cursor in the middle of a draft. `test/run.sh` went through
with build 2 on iOS 27.2 and with build 3 on iOS 26.2; build 4 on both, but for the round with another app in front on 27.2 (that
Mac needed two minutes to open Settings; `run.sh` opens it once beforehand now). Build 5: all of it on iOS 26.2 (62 checks in the chat, 33 on framed parts,
39 in the dating app, 56 with every memory access checked). On iOS 27.2 all but four checks on framed parts: the made-up chat's clock ran past 59
minutes there, "18:101" is no time to the reader and stood there as a message. The chat has real times since; that round is still to be seen on 27.2.

## Building

`.github/workflows/inapp.yml` runs on every push to `wingman-inapp`: the logic tests, `build.sh` (the library, and a
made-up chat app for the Simulator) and `test/run.sh`, which goes through all of it: bubble, keyboard, capture, reading,
replies from a made-up server into the box, hold and scroll, the model list, Settings, leaving the app, the start guard.
Then frames drawn on the page. Then a made-up dating app: a profile, a like with a line for a comment, a chat on a white page, a photo closed to pictures.
`inapp-syntax.yml` compiles it on Linux first (no Mac needed, under a minute). It runs on three kinds of Mac, because
any of them is sometimes not to be had for an hour. The first text recognition in a new Simulator can take minutes.

`out/Wingman.dylib` has the install name `@executable_path/Frameworks/Wingman.dylib`. It goes into the app's
`Frameworks` folder and is added to the app's program as the **last** library, then everything is signed again.
