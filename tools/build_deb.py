#!/usr/bin/env python3
"""Pack Encore Lite for RootHide.

  build_deb.py <folder with the built programs> <output folder> <Xcode's iOS SDK> <iOS 16.5 SDK>

The built folder has encore-patch, EncoreInstaller.dylib, EncoreUIKit16.dylib, EncoreSignIn16.dylib, EncoreSettings and EncoreGaps16.dylib
(.github/workflows/build.yml).
Everything in prebuilt/ is a file of the official package dev.px86.encore-lite 0.2.0 (iphoneos-arm64), unchanged:
tools/upstream.sha256. Needs ldid, because EncoreApps16 is changed here (compat_library) and has to be signed again.
"""
import hashlib
import io
import lzma
import plistlib
import shutil
import struct
import subprocess
import sys
import tarfile
import tempfile
from pathlib import Path

import exports
import names

ROOT = Path(__file__).resolve().parent.parent
TIME = 1798070400      # fixed, so the same inputs give the same package
TWEAKS = 'Library/MobileSubstrate/DynamicLibraries/'
PAGE = 'Library/PreferenceBundles/EncoreSettings.bundle/'
LIBRARIES = ('EncoreApps16.dylib', 'libswiftObservation.dylib', 'libswiftSynchronization.dylib', 'libswift_errno.dylib',
             'libswift_stdio.dylib', 'libswift_signal.dylib', 'ImagePlayground', 'ContactProvider')
OLD, NEW = b'/var/jb/usr/lib/libellekit.dylib\0', b'@loader_path/libellekit.dylib\0'
GAPS = b'@loader_path/EncoreGaps16.dylib\0'


def check_upstream():
    for line in (ROOT / 'tools/upstream.sha256').read_text().splitlines():
        want, name = line.split()
        have = hashlib.sha256((ROOT / name).read_bytes()).hexdigest()
        if have != want:
            raise SystemExit('%s is not the official file' % name)


def passing_on(data, library):
    """The Mach-O file with one more load command, which re-exports the library: what is asked of this file is also looked up there."""
    count, size = struct.unpack_from('<II', data, 16)
    at, first = 32, len(data)
    for _ in range(count):
        command, length = struct.unpack_from('<II', data, at)
        if command == 0x19:         # LC_SEGMENT_64: where its sections start in the file
            for i in range(struct.unpack_from('<I', data, at + 64)[0]):
                first = min(first, struct.unpack_from('<I', data, at + 72 + 80 * i + 48)[0] or first)
        at += length
    name = library.ljust((len(library) + 7) & ~7, b'\0')
    new = struct.pack('<6I', 0x8000001f, 24 + len(name), 24, 0, 0, 0) + name       # LC_REEXPORT_DYLIB
    if at + len(new) > first or any(data[at:at + len(new)]):
        raise SystemExit('no room for another library in the header')
    return data[:16] + struct.pack('<II', count + 1, size + len(new)) + data[24:at] + new + data[at + len(new):]


def compat_library(built, work, xcode, old):
    """EncoreApps16, looking for ElleKit next to itself: RootHide has no /var/jb (encore-patch puts a link there).

    It also passes on EncoreGaps16, which encore-patch puts there too. What that has, and what the libraries of iOS 16 that EncoreApps16
    passes on have, is taken out of its own table of names, because dyld looks there first: its copies of iOS 16's types cannot be given to
    iOS 16's functions. Types that it has under a name of its own get Apple's name as well."""
    data = (ROOT / 'prebuilt/EncoreApps16.dylib').read_bytes()
    if data.count(OLD) != 1:
        raise SystemExit('EncoreApps16 names ElleKit %d times, expected once' % data.count(OLD))
    data = passing_on(data.replace(OLD, NEW.ljust(len(OLD), b'\0')), GAPS)
    ours, native = names.exported(built / 'EncoreGaps16.dylib'), names.native(old)
    aliases = names.encore_aliases((names.in_sdk(xcode) | set(names.wanted())) - names.in_sdk(old) - ours, ours, old)
    table = exports.read(data)
    print('EncoreApps16: %d names, %d hidden for EncoreGaps16, %d for iOS 16, %d added'
          % (len(table), len(ours & set(table)), len(native & set(table)), len(aliases)), *sorted(aliases), sep='\n  + ')
    out = work / 'EncoreApps16.dylib'
    adjusted = exports.adjusted(data, ours | native, aliases)
    out.write_bytes(adjusted)
    subprocess.run(['ldid', '-S', '-IEncoreApps16', str(out)], check=True)
    signed = out.read_bytes()
    if exports.read(signed) != exports.read(adjusted):
        raise SystemExit('EncoreApps16 lost names when it was signed')
    return signed


def job(label, program, **more):
    # RootHide's launchctl puts the jailbreak's folder in front of each path, except below /rootfs, the real file system.
    return plistlib.dumps(dict(Label=label, ProgramArguments=program, RunAtLoad=True, UserName='root', **more))


def components(built, work, xcode, old):
    pre = ROOT / 'prebuilt'
    files = {'usr/lib/encore-lite/' + n: (pre / n).read_bytes() for n in LIBRARIES}
    files['usr/lib/encore-lite/EncoreApps16.dylib'] = compat_library(built, work, xcode, old)
    files['usr/lib/encore-lite/EncoreGaps16.dylib'] = (built / 'EncoreGaps16.dylib').read_bytes()
    files.update({
        'usr/bin/encore-patch': (built / 'encore-patch').read_bytes(),
        'usr/libexec/encore-lite/decrypt': (pre / 'decrypt').read_bytes(),
        'usr/libexec/encore-lite/widget-memory': (pre / 'widget-memory').read_bytes(),
        PAGE + 'EncoreSettings': (built / 'EncoreSettings').read_bytes(),
        **{TWEAKS + n: (built / n).read_bytes() for n in ('EncoreInstaller.dylib', 'EncoreUIKit16.dylib', 'EncoreSignIn16.dylib')},
    })
    out = {k: (v, 0o755) for k, v in files.items()}
    texts = {
        TWEAKS + 'EncoreInstaller.plist': ROOT / 'installer/EncoreInstaller.plist',
        TWEAKS + 'EncoreUIKit16.plist': ROOT / 'uikit/EncoreUIKit16.plist',
        TWEAKS + 'EncoreSignIn16.plist': ROOT / 'signin/EncoreSignIn16.plist',
        'Library/PreferenceLoader/Preferences/EncoreLite.plist': ROOT / 'settings/EncoreLite.plist',
        **{PAGE + n: ROOT / 'settings' / n for n in ('Info.plist', 'Root.plist', 'icon.png', 'icon@2x.png', 'icon@3x.png')},
        'usr/share/doc/encore-lite/LICENSE': ROOT / 'LICENSE',
        'usr/share/doc/encore-lite/THIRD_PARTY_NOTICES.md': ROOT / 'THIRD_PARTY_NOTICES.md',
        'usr/share/doc/encore-lite/README.md': ROOT / 'README.md',
        **{'usr/share/doc/encore-lite/' + p.name: p for p in sorted((ROOT / 'licenses').iterdir())},
        **{'usr/share/encore-lite/' + n: ROOT / 'data' / n for n in ('catalog.tsv', 'forced.txt', 'split-overlays.txt')},
    }
    out.update({k: (v.read_bytes(), 0o644) for k, v in texts.items()})
    for name in (ROOT / 'data/show-jailbreak.txt').read_text().split():
        out['usr/lib/encore-lite/encore27/show-jailbreak/' + name] = (b'', 0o644)
    jobs = 'Library/LaunchDaemons/%s.plist'
    out[jobs % 'dev.encore.widget-memory'] = (job('dev.encore.widget-memory', ['/usr/libexec/encore-lite/widget-memory'], KeepAlive=True), 0o644)
    out[jobs % 'dev.encore.patch'] = (job(
        'dev.encore.patch', ['/usr/bin/encore-patch', 'auto'], WatchPaths=['/rootfs/var/containers/Bundle/Application'],
        StartInterval=1800, ProcessType='Interactive', StandardOutPath='/var/log/encore-patch.log',
        StandardErrorPath='/var/log/encore-patch.log'), 0o644)
    return out


def archive(files):
    raw = io.BytesIO()
    with tarfile.open(fileobj=raw, mode='w', format=tarfile.GNU_FORMAT) as tar:
        def add(name, data=None, mode=0o755):
            entry = tarfile.TarInfo('./' + name if name else './')
            entry.mtime, entry.uname, entry.gname, entry.mode = TIME, 'root', 'wheel', mode
            entry.type = tarfile.DIRTYPE if data is None else tarfile.REGTYPE
            entry.size = len(data or b'')
            tar.addfile(entry, io.BytesIO(data) if data is not None else None)
        for folder in sorted({'/'.join(n.split('/')[:i]) for n in files for i in range(n.count('/') + 1)}):
            add(folder)
        for name, (data, mode) in sorted(files.items()):
            add(name, data, mode)
    return lzma.compress(raw.getvalue(), preset=9)


def main():
    built, out, xcode, old = map(Path, sys.argv[1:])
    if not shutil.which('ldid'):
        raise SystemExit('ldid is needed')
    check_upstream()
    with tempfile.TemporaryDirectory() as folder:
        files = components(built, Path(folder), xcode, old)
    control = (ROOT / 'package/control').read_text()
    size = sum(len(d) for d, _ in files.values()) // 1024
    meta = {'control': ((control.rstrip('\n') + '\nInstalled-Size: %d\n' % size).encode(), 0o644),
            'md5sums': (''.join('%s  %s\n' % (hashlib.md5(d).hexdigest(), n) for n, (d, _) in sorted(files.items())).encode(), 0o644)}
    for script in ('preinst', 'postinst', 'prerm', 'postrm'):
        text = (ROOT / 'package' / script).read_bytes()
        if b'\r' in text:
            raise SystemExit('%s has Windows line ends' % script)
        meta[script] = (text, 0o755)
    fields = dict(line.split(': ', 1) for line in control.splitlines() if ': ' in line and line[0] != ' ')
    out.mkdir(parents=True, exist_ok=True)
    path = out / ('%s_%s_%s.deb' % (fields['Package'], fields['Version'], fields['Architecture']))
    deb = b'!<arch>\n'
    for name, data in (('debian-binary', b'2.0\n'), ('control.tar.xz', archive(meta)), ('data.tar.xz', archive(files))):
        deb += ('%-16s%-12d%-6d%-6d%-8s%-10d`\n' % (name, TIME, 0, 0, '100644', len(data))).encode() + data + b'\n' * (len(data) % 2)
    path.write_bytes(deb)
    print('%s: %d files, %.1f MB, sha256 %s' % (path, len(files), len(deb) / 1e6, hashlib.sha256(deb).hexdigest()))


if __name__ == '__main__':
    main()
