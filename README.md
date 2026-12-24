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
- `EncoreGaps16` (`gaps/`) adds functions of iOS 17 and 18 for which the original only has a stand-in that returns nothing, for example
  comparing two dates with `>=`, `UIShape.capsule` and `ContentUnavailableView` with a title and a symbol. `EncoreApps16` passes them on.
- Every program and library of an adapted app is signed again, also those that need no other change: an adapted app cannot load a file
  that still has the App Store's signature.

`prebuilt/` and most of `data/` are files of the official package, unchanged (`tools/upstream.sha256`); their source is in the original
repository.

## Use

- `encore-patch list | patch <bundle id> | restore <bundle id>`, as root. The log is `/var/log/encore-patch.log`.
- The App Store is told that the phone runs iOS 18.7, so updates of other apps may also be versions for a newer iOS. Keep automatic
  updates off. `touch /rootfs/private/var/tmp/encore-installer.off` gives the App Store its own behaviour back, removing that file
  turns the package on again.
- Removing the package puts the App Store files of every adapted app back.
- RootHide counts an adapted app as a jailbreak app: apps on RootHide's blacklist cannot open it through a link.

## Test

`test/` is a small app that requires iOS 18. App Store files are encrypted and it is not, so the build also makes `encore-patch-test`,
the same patcher compiled with `ENCORE_TEST`, which accepts it. Both are in the build's artifact and not in the package.
