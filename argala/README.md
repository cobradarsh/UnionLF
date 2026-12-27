# Argala

Keeps chosen apps out of Update All and of automatic updates.

- Loaded into `appstored` only. Both kinds of update run `-[PerformUpdatesTask main]`; Argala gives that task its list of apps, without the locked ones, before it runs. If no app is locked, or the apps cannot be listed, nothing is changed.
- A lock is an empty file per app in `Library/Argala` inside the jailbreak folder, because the sandbox of `appstored` can ask whether a file exists but cannot read a tweak's settings.
- The Update button of a single app takes another way and works as before.
