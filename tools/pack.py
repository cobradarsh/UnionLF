#!/usr/bin/env python3
"""Packs the .deb of one tweak without Theos (a RootHide package: plain paths, iphoneos-arm64e).

  pack.py <name> <folder with the built programs> <output folder>

<name>/control and the scripts in <name>/ (postinst, prerm, postrm) go in as they are. What else goes where: WHAT below.
The Settings page is made from <name>/settings/page.json, a list of rows:

  {"group": "small text below", "head": "title above"}
  {"switch": "Label", "key": "enabled", "default": true}
  {"list": "Label", "key": "limit", "default": 80, "values": {"80 %": 80, ...}}
  {"status": "Label", "key": "state", "none": "–"}       what the tweak wrote with KitStatus
  {"button": "Label", "post": "full", "ask": "Sure?"}    posts com.adarsh.<name>/full, after a yes if there is `ask`
  {"page": "Label", "class": "..."}                      another page of the same bundle
"""
import hashlib
import io
import json
import lzma
import plistlib
import sys
import tarfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
TIME = 1798329600                # fixed, so the same inputs give the same package
TWEAKS, JOBS = 'Library/MobileSubstrate/DynamicLibraries/', 'Library/LaunchDaemons/'
SPRINGBOARD = {'Filter': {'Bundles': ['com.apple.springboard']}}


def job(name, program, **more):
    # RootHide's launchctl puts the jailbreak's folder in front of each path
    label = 'com.adarsh.' + name
    return {JOBS + label + '.plist': dict(Label=label, ProgramArguments=['/usr/libexec/' + program], RunAtLoad=True, KeepAlive=True,
                                          ThrottleInterval=10, **more)}


WHAT = {
    'prana': dict(programs=['pranad'], plists=job('prana', 'pranad', UserName='root', ProcessType='Background')),
    'mudra': dict(libraries={'Mudra': SPRINGBOARD}, app='Smriti'),
    'vaidya': dict(programs=['vaidyad'], plists=job('vaidya', 'vaidyad', UserName='root', ProcessType='Adaptive')),
    'argala': dict(libraries={'Argala': {'Filter': {'Executables': ['appstored']}}}),
    'dwarpal': dict(libraries={'Dwarpal': SPRINGBOARD}),
    'setu': dict(programs=['setud'], plists=job('setu', 'setud', UserName='mobile', GroupName='mobile', ProcessType='Adaptive')),
}


def row(name, r):
    if 'group' in r:
        out = dict(cell='PSGroupCell', footerText=r['group'])
        if 'head' in r:
            out['label'] = r['head']
        return out
    if 'switch' in r or 'list' in r:
        out = dict(key=r['key'], default=r['default'], get='readPreferenceValue:', set='setPreferenceValue:specifier:')
        if 'switch' in r:
            return dict(out, cell='PSSwitchCell', label=r['switch'])
        if r['default'] not in r['values'].values():
            raise SystemExit('%s: the default of %s is not in its list' % (name, r['key']))
        return dict(out, cell='PSLinkListCell', label=r['list'], detail='PSListItemsController',
                    validTitles=list(r['values']), validValues=list(r['values'].values()))
    if 'status' in r:
        out = dict(cell='PSTitleValueCell', label=r['status'], get='kitStatus:', kitStatus=r['key'], id='status-' + r['key'])
        if 'none' in r:
            out['kitNone'] = r['none']
        return out
    if 'button' in r:
        out = dict(cell='PSButtonCell', label=r['button'], action='kitPress:', kitPost=r['post'])
        if 'ask' in r:
            out['kitAsk'] = r['ask']
        return out
    if 'page' in r:
        return dict(cell='PSLinkCell', label=r['page'], detail=r['class'], isController=True)
    raise SystemExit('%s: what is this row? %r' % (name, r))


def settings_page(name, title, version):
    """The rows the way Settings wants them, and the entry on its first page."""
    rows = json.loads((ROOT / name / 'settings/page.json').read_text(encoding='utf-8'))
    page = dict(title=title, items=[row(name, r) for r in rows])
    bundle, klass = title + 'Settings', title + 'SettingsController'
    info = dict(CFBundleDevelopmentRegion='en', CFBundleExecutable=bundle, CFBundleIdentifier='com.adarsh.%s.settings' % name,
                CFBundleInfoDictionaryVersion='6.0', CFBundleName=bundle, CFBundlePackageType='BNDL', CFBundleShortVersionString=version,
                CFBundleVersion=version, CFBundleSupportedPlatforms=['iPhoneOS'], MinimumOSVersion='16.0', NSPrincipalClass=klass)
    entry = dict(entry=dict(cell='PSLinkCell', bundle=bundle, detail=klass, icon='icon.png', label=title, isController=True))
    return bundle, page, info, entry


def contents(name, title, version, built):
    what, files = WHAT[name], {}

    def put(path, data, mode=0o644):
        if isinstance(data, dict):
            data = plistlib.dumps(data)
        files[path] = (data, mode)

    for program in what.get('programs', []):
        put('usr/libexec/' + program, (built / program).read_bytes(), 0o755)
    for library, plist in what.get('libraries', {}).items():
        put(TWEAKS + library + '.dylib', (built / (library + '.dylib')).read_bytes(), 0o755)
        put(TWEAKS + library + '.plist', plist)
    for path, plist in what.get('plists', {}).items():
        put(path, plist)
    bundle, page, info, entry = settings_page(name, title, version)
    folder = 'Library/PreferenceBundles/%s.bundle/' % bundle
    put(folder + bundle, (built / bundle).read_bytes(), 0o755)
    put(folder + 'Root.plist', page)
    put(folder + 'Info.plist', info)
    put('Library/PreferenceLoader/Preferences/%s.plist' % title, entry)
    for icon in sorted((ROOT / name / 'settings').glob('*.png')):
        put(folder + icon.name, icon.read_bytes())
    if 'app' in what:
        app = built / (what['app'] + '.app')
        for part in sorted(p for p in app.rglob('*') if p.is_file()):
            path = 'Applications/%s.app/%s' % (what['app'], part.relative_to(app).as_posix())
            put(path, part.read_bytes(), 0o755 if part.name == what['app'] else 0o644)
    put('usr/share/doc/com.adarsh.%s/README.md' % name, (ROOT / name / 'README.md').read_bytes())
    return files


def archive(files):
    raw = io.BytesIO()
    with tarfile.open(fileobj=raw, mode='w', format=tarfile.GNU_FORMAT) as tar:
        def add(path, data=None, mode=0o755):
            entry = tarfile.TarInfo('./' + path if path else './')
            entry.mtime, entry.uname, entry.gname, entry.mode = TIME, 'root', 'wheel', mode
            entry.type = tarfile.DIRTYPE if data is None else tarfile.REGTYPE
            entry.size = len(data or b'')
            tar.addfile(entry, io.BytesIO(data) if data is not None else None)
        for folder in sorted({'/'.join(n.split('/')[:i]) for n in files for i in range(n.count('/') + 1)}):
            add(folder)
        for path, (data, mode) in sorted(files.items()):
            add(path, data, mode)
    return lzma.compress(raw.getvalue(), preset=9)


def main():
    name, built, out = sys.argv[1], Path(sys.argv[2]), Path(sys.argv[3])
    control = (ROOT / name / 'control').read_text(encoding='utf-8')
    fields = dict(line.split(': ', 1) for line in control.splitlines() if ': ' in line and line[0] != ' ')
    files = contents(name, fields['Name'], fields['Version'], built)
    size = sum(len(d) for d, _ in files.values()) // 1024 + 1
    meta = {'control': ((control.rstrip('\n') + '\nInstalled-Size: %d\n' % size).encode(), 0o644),
            'md5sums': (''.join('%s  %s\n' % (hashlib.md5(d).hexdigest(), n) for n, (d, _) in sorted(files.items())).encode(), 0o644)}
    for script in ('preinst', 'postinst', 'prerm', 'postrm'):
        path = ROOT / name / script
        if path.exists():
            text = path.read_bytes()
            if b'\r' in text or not text.startswith(b'#!/bin/sh\n'):
                raise SystemExit('%s: wrong line ends or first line' % path)
            meta[script] = (text, 0o755)
    out.mkdir(parents=True, exist_ok=True)
    path = out / ('%s_%s_%s.deb' % (fields['Package'], fields['Version'], fields['Architecture']))
    deb = b'!<arch>\n'
    for part, data in (('debian-binary', b'2.0\n'), ('control.tar.xz', archive(meta)), ('data.tar.xz', archive(files))):
        deb += ('%-16s%-12d%-6d%-6d%-8s%-10d`\n' % (part, TIME, 0, 0, '100644', len(data))).encode() + data + b'\n' * (len(data) % 2)
    path.write_bytes(deb)
    print('%s: %d files, %d KB, sha256 %s' % (path.name, len(files), len(deb) // 1024, hashlib.sha256(deb).hexdigest()))
    print(json.dumps(sorted(files), indent=1))


if __name__ == '__main__':
    main()
