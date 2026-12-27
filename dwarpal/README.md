# Dwarpal

Unknown numbers stay silent, except around a delivery or a cab.

- iOS decides whether it knows a caller (contacts, earlier calls) and says so with every call; Dwarpal asks the contacts once more, and lets the call ring if they cannot be read.
- Silencing is the same call that the volume button makes. The call screen, Recents and voicemail stay as they are. CallHider, which decides what is shown, works beside it.
- `DwarpalGate.m` has the rules: the apps and words that open the gate for an hour (or until 21:00 when a parcel is out for delivery), and the second call within three minutes. `tests/test_dwarpal.m` has the examples.

Numbers are kept in memory for ten minutes at most and never written to the log.
