# Mudra and Smriti

One-time codes out of any app's notification, and a searchable notification history.

- `MudraFind.m` decides whether a text holds a code and which number it is. `tests/test_mudra.m` has the examples.
- `MudraIOS.m` hands a code to `imagent`, the service that offers codes from Messages above the keyboard, over SpringBoard's own connection. iOS lets it expire. Codes in Messages are left to iOS.
- The pill copies with one tap, for this device only, and the clipboard forgets it after three minutes.
- `MudraStore.m` is the history: one SQLite file in `Library/Mudra` inside the jailbreak folder, at most 5,000 entries or 30 days (Settings), written every three minutes at most (a respring costs what came since). What iOS hands out again after a respring is not saved twice. Codes are saved as dots.
- `app/` is Smriti, the app that searches it.

Nothing leaves the phone, except a new code to your own PC when Setu is installed. The log has counts and bundle ids, never texts or codes. Removing the package removes the history.
