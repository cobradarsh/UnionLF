# Sapta

Seven small quality-of-life features for a jailbroken iPhone on iOS 16 (RootHide, arm64e), in six packages.

| Package | What it does | Where it runs |
| --- | --- | --- |
| [Prana](prana) | Rests the battery at 80 %, or when it gets warm | a service, no hooks |
| [Mudra](mudra) | One-time codes from any app's notification: in the keyboard bar, or one tap to copy | SpringBoard |
| Smriti (in Mudra) | A searchable notification history with a size limit | SpringBoard and an app |
| [Vaidya](vaidya) | After three quick resprings turns off only the tweak that changed last | a service, no hooks |
| [Argala](argala) | Keeps chosen apps out of Update All and automatic updates | the App Store's service |
| [Dwarpal](dwarpal) | Silences unknown numbers, except after a delivery or cab notification | SpringBoard |
| [Setu](setu) | Clipboard, screenshots and codes between the phone and a Windows PC | a service and a PC program |

`kit/` is what they share, `tools/build.sh` compiles them with Xcode's compiler, `tools/pack.py` makes the packages, `tests/` runs on GitHub.
