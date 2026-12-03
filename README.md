# Clear All

One icon on the Home Screen that clears every notification of every app: Lock Screen, Notification
Centre and scheduled summaries. iPhone, iOS 16.5, RootHide jailbreak, ElleKit.

- **Tap the icon**: SpringBoard catches the tap (`-[SBHIconManager launchFromIconView:withActions:]` and
  `-[SBIconController _launchFromIconView:withActions:]`), so the app never opens. Every notification
  request is read from the cover sheet's notification list (incoming, history, digests) and handed to
  `-[NCNotificationDispatcher destination:requestsClearingNotificationRequests:]`, one call per app: the
  same call the system's Clear button ends in, so BulletinBoard deletes them and they do not come back
  after a respring. A gold pill says how many went; a success tap is felt.
- **Started another way** (Spotlight, Siri Suggestions, another launcher): the app posts
  `com.adarsh.clearall/clear`, SpringBoard clears and answers `com.adarsh.clearall/done`, the app
  steps back to the Home Screen and quits.
- No settings, no daemon. Log: `/var/mobile/Library/Logs/ClearAll.log` (a line per clearing).

The icon is drawn in the Miso icon project (`icons.py`, `com.adarsh.clearall`) and themed in every Miso
theme on the phone; `art/clearall-noirglyph-540.png` is its Miso Noir Glyph version, from which
`tools/make_art.py` makes the app's own icon and the pill's glyph (`ClearAllArt.m`).

Build: GitHub Actions (`.github/workflows/build.yml`), Theos (roothide) on macOS, plus a simulator test
(`tools/sim_test.sh`) with real push notifications on iOS 16.4. Phone: `tools/phone.sh`.
