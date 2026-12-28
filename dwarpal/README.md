# Dwarpal

Unknown numbers stay silent, except around a delivery or a cab. iOS's own Silence Unknown Callers (Settings > Phone) has to be off: it sends every unknown caller away before Dwarpal hears of the call.

- iOS decides whether it knows a caller (contacts, numbers that were dialled on this phone) and says so with every call; Dwarpal asks the contacts once more, and lets the call ring if they cannot be read.
- Callers you talked to for half a minute may ring for 90 days.
- After a call to 112, the police or an ambulance everything rings for 24 hours, because the one who calls back may have any number. A call that iOS itself treats as an emergency always rings.
- Silencing is the same call that the volume button makes. The call screen, Recents and voicemail stay as they are. CallHider, which decides what is shown, works beside it.
- `DwarpalGate.m` has the rules: the apps and words that open the gate for an hour (or until 21:00 when a parcel is out for delivery), and the second call within three minutes. `tests/test_dwarpal.m` has the examples.

Numbers never go into the log. Silenced ones are kept in memory for ten minutes at most; the last ten digits of the callers you talked to are in `Library/Dwarpal/talked.plist` inside the jailbreak folder, readable only for this user, and go with the package.
