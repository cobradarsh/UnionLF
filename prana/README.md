# Prana

Lets the battery rest at 80 % (or another limit), or when it gets warm. The phone then runs from the charger.

- `pranad` runs as root outside SpringBoard and hooks nothing. On battery it has no timer: iOS wakes it when the percentage or the plug changes.
- The pause is iOS's own: the property `PredictiveChargingInhibit` of the battery's `IOPMPowerSource` service, which `PowerUIAgent` uses for Optimized Battery Charging. If the battery does not react, `IsCharging` is tried as well; if it ignores both, Prana leaves it alone until the next plug and says so in Settings.
- The decisions are in `PranaLogic.c`, plain C; `tests/test_prana.c` runs whole nights through it.
- Stopping or removing it, or restarting the phone, lets the battery charge normally again. A pause that was left behind (the service was killed) is cleared when it starts, at the next plug, when it is switched off, and when a battery below 75 % is plugged in and nothing goes in.
- Below 20 % the battery is only spared from 43 °C on.

On the phone: `pranad read` shows the battery, `pranad try 120` pauses for two minutes and shows the current (150 seconds at most).
