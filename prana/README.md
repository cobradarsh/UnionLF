# Prana

Lets the battery rest at 80 % (or another limit), or when it gets warm. The phone then runs from the charger.

- `pranad` runs as root outside SpringBoard and hooks nothing. On battery it has no timer: iOS wakes it when the percentage or the plug changes.
- The pause is iOS's own: the property `PredictiveChargingInhibit` of the battery's `IOPMPowerSource` service, which `PowerUIAgent` uses for Optimized Battery Charging. Below about 30 % the battery ignores that (iPhone 14 Pro Max, 2026-12-30: ignored at 2 to 29 %, obeyed from 31 % on), so below 40 % `IsCharging` is switched off as well, at once. Further up that is done when the battery goes on charging: after 35 seconds if it is too warm, after two and a half minutes at the limit. If it ignores both, Prana leaves it alone until the next plug and says so in Settings.
- A resting battery still takes in a little: 81 to 85 mA on the iPhone 14 Pro Max (measured 2026-12-28 at 97 %, also when iOS itself has stopped charging), which is 2 % an hour. When the level is 3 % above the one the rest began at, `pranad` holds iOS's own power assertion `DisableInflow`: the phone runs on its battery until the level is back. `powerd` ties the assertion to the process, so the power returns by itself if Prana ends. For iOS the phone is unplugged meanwhile (no charging sign, no nightly iCloud backup), and the returning power counts as plugging in, with sound and light. So a locked phone waits until the level is as far below as the one at which charging starts again. Not done on a wireless charger. The switch is Settings > Prana > Undo the creeping.
- The decisions are in `PranaLogic.c`, plain C; `tests/test_prana.c` runs whole nights through it.
- Stopping or removing it, or restarting the phone, lets the battery charge normally again. A pause that was left behind (the service was killed) is cleared when it starts, at the next plug, when it is switched off, and when a battery below 75 % is plugged in and nothing goes in.
- Below 20 % the battery is only spared from 43 °C on.

On the phone: `pranad read` shows the battery, `pranad try 120` pauses for two minutes and shows the current (150 seconds at most), `pranad try 120 firm` does it with both ways.
