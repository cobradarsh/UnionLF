# Six small tweaks for iOS 16 (RootHide)

| Package | What it does | Where it runs |
|---|---|---|
| **Prana** | charging guard: rests the battery at 80 %, pauses when it is warm | own service, hooks nothing |
| **Mudra** | one-time codes from any app's notification: a pill to copy, and above the keyboard. With **Smriti**, a searchable notification history | SpringBoard, one hook; Smriti is an app |
| **Vaidya** | ends a respring loop: turns off the tweak that changed last | own service, hooks nothing |
| **Argala** | update lock: chosen apps are left out of Update All | the App Store's service, one hook |
| **Dwarpal** | unknown numbers stay silent, except around a delivery or a cab | SpringBoard, one hook |
| **Setu** | clipboard, screenshots and codes between the phone and a Windows PC | own service, hooks nothing; a small program on the PC |

`kit/` is what they share: files, log, settings, safe calls to private classes, the pill, the notification reader, the Settings page. Each package has a README of its own.

- `tools/build.sh` compiles everything with Xcode's clang, `tools/pack.py` packs the `.deb` files without Theos.
- `tools/test_mac.sh`: decisions, code finding, the loop breaker against a made-up SpringBoard, Setu's service against a Python peer.
- `tools/sim_test.py`: the SpringBoard parts, Smriti, Setu's clipboard and all Settings pages in an iOS 16.4 simulator.
- `tests/test_setu_pc.py`: the Windows program against a made-up phone.
- `tools/phone/phone.py`: installs and tests them on the phone, one at a time.
