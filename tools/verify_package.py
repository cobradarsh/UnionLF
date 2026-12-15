#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-only
"""Gate for the built package. The build fails unless all of this holds.

1. Each of the four binaries has an arm64e slice with the VERSIONED ptrauth ABI
   (cpusubtype 0x80000002). dyld silently refuses the older "preview" ABI in SpringBoard and
   backboardd: no crash, no log line, the library just never loads.
2. Each binary links only libraries that ship with iOS, plus CydiaSubstrate for the three that
   hook (ElleKit provides it on the phone). Nothing else rides along into backboardd.
3. No binary contains a "/var/jb" path, and the package carries no *.roothidepatch link and no
   pkgmirror copy: nothing in it needs RootHide's patch loader or rootless-compat.
4. The control file names the package, the architecture and the packages it replaces.

Usage: verify_package.py <extracted data dir> <control file>
"""
import os
import struct
import sys

CPU_TYPE_ARM64 = 0x0100000C
PTRAUTH_ABI = 0x80000000
LC_REQ_DYLD = 0x80000000
DYLIB_COMMANDS = {0xC, 0x18 | LC_REQ_DYLD, 0x1F | LC_REQ_DYLD, 0x20, 0x23 | LC_REQ_DYLD}
SYSTEM_PREFIXES = ("/usr/lib/", "/System/Library/")
SUBSTRATE_TAILS = ("/CydiaSubstrate.framework/CydiaSubstrate", "/libsubstrate.dylib")
LC_RPATH = 0x1C | LC_REQ_DYLD
LC_ID_DYLIB = 0xD

BINARIES = {
    "Library/MobileSubstrate/DynamicLibraries/AuraGlass.dylib": True,
    "Library/MobileSubstrate/DynamicLibraries/AuraGlassRenderer.dylib": True,
    "Library/MobileSubstrate/DynamicLibraries/AuraGlassSpotlight.dylib": True,
    "Library/PreferenceBundles/AuraGlassPrefs.bundle/AuraGlassPrefs": False,
}


def slices(data):
    be = struct.unpack(">I", data[:4])[0]
    le = struct.unpack("<I", data[:4])[0]
    if be in (0xCAFEBABE, 0xCAFEBABF):
        wide = be == 0xCAFEBABF
        count = struct.unpack(">I", data[4:8])[0]
        off = 8
        for _ in range(count):
            if wide:
                cput, csub, offset, size = struct.unpack(">IIQQ", data[off:off + 24])
                off += 32
            else:
                cput, csub, offset, size = struct.unpack(">IIII", data[off:off + 16])
                off += 20
            yield cput, csub, data[offset:offset + size]
    elif le == 0xFEEDFACF:
        cput, csub = struct.unpack("<II", data[4:12])
        yield cput, csub, data
    else:
        raise SystemExit("not a Mach-O: magic 0x%08x" % be)


def linked(blob):
    """(libraries, run paths, install name) of one slice."""
    ncmds = struct.unpack("<I", blob[16:20])[0]
    off = 32
    libs, rpaths, own = [], [], ""
    for _ in range(ncmds):
        cmd, size = struct.unpack("<II", blob[off:off + 8])
        if cmd in DYLIB_COMMANDS or cmd in (LC_RPATH, LC_ID_DYLIB):
            name_off = struct.unpack("<I", blob[off + 8:off + 12])[0]
            name = blob[off + name_off:off + size].split(b"\0")[0].decode("utf-8", "replace")
            if cmd == LC_RPATH:
                rpaths.append(name)
            elif cmd == LC_ID_DYLIB:
                own = name
            else:
                libs.append(name)
        off += size
    return libs, rpaths, own


def main():
    if len(sys.argv) != 3:
        print(__doc__)
        return 2
    root, control_path = sys.argv[1], sys.argv[2]
    problems = []
    for rel, may_hook in BINARIES.items():
        path = os.path.join(root, rel)
        if not os.path.isfile(path):
            problems.append("missing " + rel)
            continue
        data = open(path, "rb").read()
        good = False
        print(rel)
        for cput, csub, blob in slices(data):
            base, versioned = csub & 0x00FFFFFF, bool(csub & PTRAUTH_ABI)
            print("  cputype=0x%08x cpusubtype=0x%08x %d bytes" % (cput, csub, len(blob)))
            if cput == CPU_TYPE_ARM64 and base == 2:
                if versioned:
                    good = True
                else:
                    problems.append(rel + ": arm64e slice has the unversioned ABI and would never load")
            libs, rpaths, own = linked(blob)
            print("      install name: %s" % own)
            for name in libs:
                hook = may_hook and name.endswith(SUBSTRATE_TAILS)
                ok = name.startswith(SYSTEM_PREFIXES) or hook
                print("      %s%s" % (name, "" if ok else "   <-- not expected"))
                if not ok:
                    problems.append("%s links %s" % (rel, name))
                # RootHide has no fixed folder: the hooking library is found through the
                # ".jbroot" link beside this binary, or it is not found at all.
                if hook and name.startswith("@rpath/") and not any(".jbroot" in r for r in rpaths):
                    problems.append("%s: no .jbroot run path for %s (%s)" % (rel, name, rpaths))
                if hook and not name.startswith("@") :
                    problems.append("%s links the hooking library by a fixed path: %s" % (rel, name))
            for r in rpaths:
                print("      run path: %s" % r)
        if not good:
            problems.append(rel + ": no versioned arm64e slice (cpusubtype 0x80000002)")
        if b"/var/jb" in data:
            problems.append(rel + ' contains a "/var/jb" path')
    for folder, _dirs, names in os.walk(root):
        for name in names:
            rel = os.path.relpath(os.path.join(folder, name), root).replace(os.sep, "/")
            if name.endswith(".roothidepatch") or "pkgmirror" in rel:
                problems.append("package carries " + rel)
    control = open(control_path, encoding="utf-8").read()
    print(control)
    for needle in ("Package: com.adarsh.auraglassplus", "Architecture: iphoneos-arm64e",
                   "io.github.ratnik00.auraglass", "License: GPL-3.0-only"):
        if needle not in control:
            problems.append("control file lacks: " + needle)
    if "rootless-compat" in control:
        problems.append("control file depends on rootless-compat")
    for p in problems:
        print("FAIL: " + p, file=sys.stderr)
    if not problems:
        print("OK: four versioned arm64e binaries, system libraries only, nothing for the patch loader.")
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main())
