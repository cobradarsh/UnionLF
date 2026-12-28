# Vaidya

Ends a respring loop by itself. ElleKit goes to safe mode after a crash, but a SpringBoard that is killed for its memory leaves no signal and starts again and again.

- `vaidyad` runs as root outside SpringBoard and hooks nothing. The kernel tells it when SpringBoard ends and how.
- `VaidyaLogic.c`: a start is bad if SpringBoard lived less than three minutes and then crashed, hung or was killed for its memory (iOS ends one that hangs after a minute). Three in a row within an hour are a loop. A respring by hand does not count, safe mode neither.
- `VaidyaPick.m`: the tweak that was installed or replaced last, of those that load into SpringBoard, within three days. Its files get the ending `.vaidya`; they are deleted only when its package has been removed or installed again since. ElleKit and PreferenceLoader are never touched.
- The tweak folder lies in the app area that iOS protects (RootHide), so `vaidyad` has the entitlement `com.apple.private.security.storage.AppBundles`, like the jailbreak's own `mv` and `dpkg`. Without it iOS refuses the renaming; 1.0.0 went to safe mode for that reason.
- Its message needs the entitlement `com.apple.springboard.CFUserNotification`, like those of iOS's own services: without it SpringBoard turns the message down at once (answer 3), as it did with 1.0.0 and 1.0.1. The option `SBUserNotificationDontDismissOnUnlock` keeps it when the phone is unlocked. If iOS takes it away all the same, it comes again, five times at most.
- Two more bad starts after that: it was not the reason. It is turned on again, and ElleKit's safe mode comes. The same when nothing changed lately.
- Some tweaks count their own starts in `/var/mobile/Library/Logs/<Name>.boot` and step aside after three that did not last (Chakra, Shani, Clear All, HyperTrade, Mudra, Dwarpal). In a loop that another tweak made they all would. Vaidya sets these counts back to two, so each gets one more start.

`vaidyad list` shows the order without changing anything. It cannot stop kernel panics. A tweak that is off when Vaidya is removed stays off until it is installed again.
