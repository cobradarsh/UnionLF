# Noir Scroll

The scroll bars of every app on the iPhone in Miso Noir's gold: the same four-stop ramp
(#FFF8E6, #EFD49A, #CDA560, #A27A3A) as the Noir icons and HyperTrade's edge tab, running along the
bar from light at the top to deep at the bottom. iOS 16 (built against 16.5, RootHide).

Settings > Noir Scroll: on/off, Style (Gold Ramp, Solid Gold), Strength (Full, Soft, Subtle).
Changes reach every open app at its next scroll; no respring.

## How

iOS 16 draws a scroll bar as a `_UIScrollViewScrollIndicator` with one rounded `roundedFillView`
whose background colour comes from `-[_UIScrollViewScrollIndicatorVisualStyle_iOS
colorForIndicatorStyle:expanded:]`. Noir Scroll (`Tweak.m`):

1. answers that call with the mid gold #CDA560 (at the chosen strength);
2. puts a `CAGradientLayer` view with the ramp inside the fill view (autoresized, so it follows the
   bar when it grows under a finger), from `-_layoutFillViewAnimated:` and `-layoutSubviews`;
3. after a settings change, gives each bar its colour again at its next layout.

Hooks are plain Objective-C runtime swaps, no hooking library is linked; the library loads into
every UIKit process (`NoirScroll.plist`). Both private names were checked in the phone's 16.5 dyld
shared cache before writing this.

## Build and test

- CI (`.github/workflows/build.yml`): syntax check on Linux; Theos build on macOS with the arm64e
  gate (`tools/verify_dylib.py`); `tools/sim_test.sh` in an iOS 16.4 simulator: a dark list with no
  tweak, Gold Ramp, Solid Gold and settings changed live, checked in code and in rendered pixels,
  with screenshots and the bar cut out of each.
- Settings page and icon: `python tools/make_prefs.py --icons layout/Library/PreferenceLoader/Preferences`.
- Phone: `tools/phone.sh install <deb>`, `status`, `loaded`, `remove`.
