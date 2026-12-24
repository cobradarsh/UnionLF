# EncoreGaps16

What apps for iOS 17 and 18 ask for, iOS 16 lacks, and Encore's own library lacks too or has only as an empty shell.

`wanted.txt` holds the 770 names that Claude, ChatGPT, Grok and Brave (the versions of December 2026) ask for and iOS 16.5 with Encore Lite
0.2.0 did not have, or has in a form that does not fit. `unneeded.txt` holds those of them that are left out on purpose, each group with its reason. `tools/check_gaps.py` stops
the build when any other one is missing.

## How it works

- Every folder in `modules/` is compiled as a Swift module of its own against Apple's SDK. `tools/names.py` then finds, for each symbol of
  it, the symbol that Apple's framework has for the same thing, and `tools/link_names.py` exports it under that name too.
- What is not Swift is in the C and Objective-C files here: constants, C functions, classes, and newer methods of old classes. `Keyboard.m`
  has two properties of the keyboard's layout guide that `EncoreApps16` only pretends to have.
- `EncoreApps16` stays the file that apps load; it passes EncoreGaps16 on. `tools/build_deb.py` hides from it what is replaced here.
- `stubs/` tells the compiler about types of `EncoreApps16`. Nothing of it gets into the library.
- A default that a protocol brings along must never be answered with the call that looks it up in a type's table: it would call itself for
  ever. `tools/names.py` keeps the two apart.

## Where iOS 16.5 has the name, but not the thing

- Of a few newer types iOS 16.5 has an unfinished or an older form under the same name: `Section`, `ListSectionSpacing`, `Tab`. Apps must
  get all of such a type from one place. `Section` is still needed to show ours, so ours is `NewerUI.Section`, and `encore-patch` renames
  what the apps ask for (`kOwnTypes` in `patcher/rewrite.cpp`).
- `highPriorityGesture(_:including:)` around a button and `gesture(_:including:)` in its label work, but not for a long press: a short tap
  does nothing then. Ours (`modules/SwiftUI/LongPress.swift`) use iOS 16's own functions, so they have names of their own too (`kRenamed`).
- A function that is declared with `throws(Failure)` hands on the error itself, one with `throws` a box around it. The two must not be mixed.

## Faults of iOS 16.5 that these apps run into

`Faults.m` and `TypeNames.cpp` work around them. Three of them need a change in the code of Foundation and SwiftUI. It is made in the app's
own copy in memory, for as long as the app runs, and only where the code looks as expected. Files stay as they are.

- A picture with a scale below 1 stops the app when SwiftUI shows it.
- Setting an attribute of a text that begins with a line break stops the app (Foundation).
- A small button inside a `contentShape(_:)` reacts only in its middle (SwiftUI). Apps built for iOS 18 do not have this on iOS 18.
- A button behind a view of UIKit does not react, even if that view leaves the touches to it in its own `hitTest(_:with:)` (SwiftUI).
- The runtime misreads types with a variable number of parameters, and cannot spell their names for Objective-C.

## Sign-in with an https address

An app for iOS 17.4 can ask that a web sign-in ends at an https address of its own. iOS 16 knows only addresses with a scheme.
`signin/EncoreSignIn16.m` runs in the process that shows the page. When the page goes to that address, it hands the address to the app. It
does so only for addresses that the app gave when it started the sign-in, and only if the app is associated with that host
(`webcredentials:` in its entitlements).

## Only similar, because iOS 16 has nothing equal

Text
- A `TextRenderer` is never asked: the text is drawn plainly. There are no positions of text lines.
- `TextField(selection:)` tells the selection only from the first typed character on.
- The typesetting language is ignored. Compact currency notation shows full amounts.

Pictures and effects
- Shaders of an app (`colorEffect`, `layerEffect`, `distortionEffect`) change nothing.
- `MeshGradient` is a vertical gradient of the average colour of each row.
- Symbol effects move or dim the whole symbol, not its layers.
- A matched background and a zoom between two screens are left out: the screen comes in the usual way.
- The allowed dynamic range is ignored.

Movement
- `Animation(custom)` becomes the built-in animation that is closest to it.
- `Transaction[key]` gives the key's default value.
- With Reduce Motion, an app's own transitions become fades.

Lists and scrolling
- Rows are known only in stacks and grids that hold `ForEach` or views with `id(_:)` directly. A stack made of a view of the app's own
  stays as it is: `scrollPosition(id:)` still scrolls there, but does not follow the finger.
- A list does not hold the row it shows in its place when rows are added before it.
- `scrollTransition` between two effects of a different kind switches halfway.
- Scroll indicators and margins keep to what iOS 16 can do.
- Between the sections of a list there are two distances, 12 points and iOS 16's usual one; the closer one is taken. Plain lists have one.
- A closed section of a sidebar list may show iOS 16's own arrow the wrong way round.

Screens
- Tabs use iOS 16's tab bar. Popovers appear as sheets on an iPhone. `presentationSizing` is ignored.
- "Nothing here" screens in extensions show only their text.

Controls
- Photo pickers inside a page report the choice when they are closed and have one look. File names of single pictures are not applied.
- A round border of a button is iOS 16's capsule.
- Toggles that start an intent are announced as buttons. The progress of an intent is not shown.
- Shortcuts of an external keyboard (`onKeyPress`) do not work.
- VoiceOver labels made of other views use only their texts. A magic-tap block is not called.
- A gesture recognizer of UIKit on a SwiftUI view gets only touches that begin in the view's rectangle. A rotation gives only the angle.

Charts and maps
- Pie charts are one stacked bar. The order of marks in depth and what happens to notes at the edge are ignored.
- Maps use MapKit's older view: no limits for the camera, only the compass as a control.

Data and system
- Predicates with key paths cannot be saved. `SortDescriptor` takes no plain types.
- `Calendar.Component.isLeapMonth` asks for the month.
- The mask of a picture's subject finds only people.
- Tips are never shown. Finance data is denied. There are no win-back offers and no pay-later views.
- Passkeys work without the PRF secrets. More headers for a web sign-in are not sent.
- Proxies for web views and connections are ignored: pages load directly.
- The buttons of the camera take no picture. Drawing tools are those of iOS 16; the monoline pen is the pen.
- No controls for Control Centre and no widget intents are reported.
- Executor preferences and call ducking are only remembered. A phone never counts as "certified for gaming".
