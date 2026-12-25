# Encore Lite for RootHide

A port of [px86's Encore Lite](https://github.com/px86-dev/Encore-Lite) 0.2.0 (commit d8a366a, GPL-3.0) to the RootHide jailbreak and to
A12 and newer chips. It lets iOS 16 install App Store apps that require iOS 17 or 18, and adapts them on the phone so that they open.
Apps that require iOS 26 or newer cannot work.

What differs from the original:

- `EncoreInstaller` and `EncoreUIKit16` are built for arm64e too. Apple's own processes are arm64e from the A12 on, and the original
  package has arm64 only, which is why it refuses to install there.
- `encore-patch` finds the jailbreak's folder from its own path instead of `/var/jb`.
- An adapted app gets the file `_TrollStoreLite` next to its `.app`. RootHide trusts changed files of an app only with it.
- `EncoreApps16` looks for ElleKit at `@loader_path/libellekit.dylib`, a link that `encore-patch` puts there.
- Apps installed with TrollStore are left alone.
- Views that have properties of their own follow `@Observable` values (`uikit/Observation.h`). With the original they keep their old
  content on iOS 16.5, for example a loading screen.
- `EncoreGaps16` (`gaps/`) adds functions of iOS 17 and 18 that the original lacks or has only as an empty shell, and `EncoreApps16`
  passes them on. [gaps/README.md](gaps/README.md) says how, and what is only similar to iOS 18.
- Web sign-ins that end at an https address of the app work (`signin/`). iOS 16 can only return to an app through a scheme.
- Types with a variable number of parameters are recognised in the apps' own files (`patcher/variadic.cpp`). iOS 16 also misreads their
  headers and cannot spell their names for Objective-C; both ended the Claude app once somebody was signed in (`gaps/TypeNames.cpp`).
- Faults of iOS 16.5 that apps for newer systems run into are worked around in the adapted apps (`gaps/Faults.m`): texts that begin with a
  line break, small pictures, small buttons with a touch area of their own, buttons that can also be held, buttons behind a view that
  leaves them the touches.
- Every program and library of an adapted app is signed again, also those that need no other change: an adapted app cannot load a file
  that still has the App Store's signature.

Brave, Claude, ChatGPT and Grok (December 2026) run with it, the last three with an account. Their main pages and menus were tried, not every
function.

`prebuilt/` and most of `data/` are files of the official package, unchanged (`tools/upstream.sha256`); their source is in the original
repository.

## Use

- A newly downloaded app is adapted when its installation ends, which takes up to half a minute. Opened earlier, it crashes.
- `encore-patch list | patch <bundle id> | restore <bundle id>`, as root. The log is `/var/log/encore-patch.log`.
- The App Store is told that the phone runs iOS 18.7, so updates of other apps may also be versions for a newer iOS. Keep automatic
  updates off. Settings > Encore Lite has a switch that gives the App Store its own behaviour back, for example to get the last version of
  an app for iOS 16. Without the page: `touch /rootfs/private/var/tmp/encore-installer.off` until the next restart, or removing that file.
- Removing the package puts the App Store files of every adapted app back.
- RootHide counts an adapted app as a jailbreak app: apps on RootHide's blacklist cannot open it through a link.

## Test

`test/` is a small app that requires iOS 18. App Store files are encrypted and it is not, so the build also makes `encore-patch-test`,
the same patcher compiled with `ENCORE_TEST`, which accepts it. Both are in the build's artifact and not in the package. The app goes through
its pages by itself, compares what comes out with what iOS 18 gives, and writes the result to its folder.
