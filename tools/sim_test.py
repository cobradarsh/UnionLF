#!/usr/bin/env python3
"""Runs the packages in a simulated iPhone (iOS 16.4, the nearest to the phone's 16.5 that Apple offers).

  sim_test.py <output folder> [iOS version] [--stand]

Mudra, Smriti and Dwarpal run in the simulator's own SpringBoard and get real push notifications (`simctl push`), Setu's
service talks to the PC's side in Python, and every Settings page is opened. What a simulator does not have is left to
the phone: a battery, the App Store, telephone calls (Dwarpal gets made-up ones), the jailbreak itself.

--stand (a commit with [stand] in its message) runs only the search for whatever makes SpringBoard stand still: one
situation again and again, with the tweaks and without them.
"""
import json
import os
import plistlib
import re
import shutil
import socket
import sqlite3
import struct
import subprocess
import sys
import threading
import time
import traceback
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path[:0] = [str(ROOT / 'tests'), str(ROOT / 'tools')]
import pack
from setu_peer import CODE, HELLO, IMAGE, PING, PONG, SHOT, TEXT, Line, question

OUT = Path(sys.argv[1]).resolve()
WANT = sys.argv[2] if len(sys.argv) > 2 else ''
STAND = '--stand' in sys.argv
RUN, BIN = OUT / 'run', OUT / 'bin'
for p in (RUN, BIN):
    shutil.rmtree(p, ignore_errors=True)
    p.mkdir(parents=True)
SHOP, FOOD, APP = 'com.adarsh.probe', 'com.zomato.zomato', 'com.adarsh.smriti'
failed = []
os.environ.update(LANG='en_US.UTF-8', LC_ALL='en_US.UTF-8')     # or pbcopy and pbpaste spoil what is not English
os.environ.pop('SAPTA_DIR', None)


def check(what, ok, more=''):
    print(('PASS  ' if ok else 'FAIL  ') + what + ('' if ok or not more else '   (%s)' % (more,)), flush=True)
    if not ok:
        failed.append(what)
    return ok


def sh(*a, ok=True, **k):
    r = subprocess.run([str(x) for x in a], capture_output=True, text=True, **k)
    if ok and r.returncode:
        raise RuntimeError('%s\n%s%s' % (' '.join(map(str, a)), r.stdout[-3000:], r.stderr[-6000:]))
    return r.stdout.strip()


def simctl(*a, **k):
    return sh('xcrun', 'simctl', *a, **k)


# ---------------------------------------------------------------- build
def build():
    arch, sdk = sh('uname', '-m'), sh('xcrun', '--sdk', 'iphonesimulator', '--show-sdk-path')
    flags = ['-arch', arch, '-mios-simulator-version-min=16.0', '-isysroot', sdk, '-fobjc-arc', '-O1', '-g', '-Wall', '-Wno-deprecated-declarations']

    def cc(out, *a):
        sh('xcrun', '--sdk', 'iphonesimulator', 'clang', *flags, '-o', BIN / out, *a, cwd=ROOT)
        sh('codesign', '-f', '-s', '-', BIN / out)

    def kit(name, ident):
        return ['-DKIT_NAME=' + name, '-DKIT_ID=' + ident, '-DKIT_VERSION=1.0.0', 'kit/Kit.m']
    ui = sum((['-framework', f] for f in ('Foundation', 'UIKit', 'QuartzCore', 'CoreGraphics')), [])
    cc('Mudra.dylib', '-dynamiclib', *kit('Mudra', 'mudra'), 'kit/KitPill.m', 'kit/KitNotes.m', 'mudra/Tweak.m', 'mudra/MudraFind.m', 'mudra/MudraIOS.m', 'mudra/MudraStore.m', *ui, '-lsqlite3')
    cc('Dwarpal.dylib', '-dynamiclib', *kit('Dwarpal', 'dwarpal'), 'kit/KitPill.m', 'kit/KitNotes.m', 'dwarpal/Tweak.m', 'dwarpal/DwarpalGate.m', *ui, '-framework', 'Contacts')
    cc('Helper.dylib', '-dynamiclib', *kit('Helper', 'helper'), 'kit/KitNotes.m', 'sim/Helper.m', *ui)
    cc('setud', *kit('Setu', 'setu'), 'setu/main.m', 'setu/SetuWire.m', 'setu/SetuPaste.m', 'setu/SetuShots.m', *ui, '-framework', 'Security',
       '-Wl,-sectcreate,__TEXT,__entitlements,setu/entitlements.plist')
    for name in pack.WHAT:
        title = name.capitalize()
        folder = 'pages/%sSettings.bundle' % title
        (BIN / folder).mkdir(parents=True)
        more = ['argala/ArgalaApps.m', 'argala/ArgalaLocks.m'] if name == 'argala' else []
        cc(folder + '/%sSettings' % title, '-dynamiclib', *kit(title, name), 'kit/KitSettings.m', *more, *ui, '-undefined', 'dynamic_lookup')
        _, page, info, _ = pack.settings_page(name, title, '1.0.0')
        info['CFBundleSupportedPlatforms'] = ['iPhoneSimulator']
        for file, data in (('Root.plist', page), ('Info.plist', info)):
            (BIN / folder / file).write_bytes(plistlib.dumps(data))
        for icon in (ROOT / name / 'settings').glob('*.png'):
            shutil.copy(icon, BIN / folder)

    def app(folder, program, info, *a, icons=()):
        (BIN / folder).mkdir()
        for icon in icons:
            shutil.copy(icon, BIN / folder)
        (BIN / folder / 'Info.plist').write_bytes(plistlib.dumps(dict(info, CFBundleExecutable=program, CFBundlePackageType='APPL', CFBundleSupportedPlatforms=['iPhoneSimulator'])))
        sh('xcrun', '--sdk', 'iphonesimulator', 'clang', *flags, '-o', BIN / folder / program, *a, cwd=ROOT)
        sh('codesign', '-f', '-s', '-', BIN / folder)
    probe = dict(CFBundleShortVersionString='1', CFBundleVersion='1', CFBundleInfoDictionaryVersion='6.0', LSRequiresIPhoneOS=True, MinimumOSVersion='16.0', UILaunchScreen={})
    for bid, name in ((SHOP, 'ShopDemo'), (FOOD, 'FoodDemo')):
        app(name + '.app', 'Probe', dict(probe, CFBundleIdentifier=bid, CFBundleName=name, CFBundleDisplayName=name), 'sim/Probe.m', *ui, '-framework', 'UserNotifications')
    info = plistlib.loads((ROOT / 'mudra/app/Info.plist').read_bytes())
    app('Smriti.app', info['CFBundleExecutable'], info, *kit('Mudra', 'mudra'), 'mudra/app/Smriti.m', 'mudra/MudraStore.m', *ui, '-framework', 'LocalAuthentication', '-lsqlite3',
        icons=(ROOT / 'mudra/app').glob('*.png'))


# ---------------------------------------------------------------- the simulator
def pick():
    global UDID
    r = subprocess.run([sys.executable, str(ROOT / 'tools/pick_sim.py'), WANT], input=simctl('list', '-j'), capture_output=True, text=True).stdout.strip().split('|')
    if r[0] == 'USE':
        UDID, name, version = r[1:]
    elif r[0] == 'CREATE':
        name, version = r[2].split('.')[-1], r[3]
        UDID = simctl('create', 'Sapta test', r[2], r[1])
    else:
        sys.exit('no iPhone simulator here')
    print('simulator: %s, iOS %s' % (name, version), flush=True)
    simctl('boot', UDID, ok=False)
    simctl('bootstatus', UDID, '-b')
    simctl('ui', UDID, 'appearance', 'dark', ok=False)
    simctl('status_bar', UDID, 'override', '--time', '9:41', '--batteryState', 'charged', '--batteryLevel', '100', ok=False)
    for app in ('ShopDemo.app', 'FoodDemo.app', 'Smriti.app'):
        simctl('install', UDID, BIN / app)
    return version


def env(name, value):
    simctl('spawn', UDID, 'launchctl', *(['setenv', name, str(value)] if value is not None else ['unsetenv', name]))


def log(name):
    f = RUN / (name + '.log')
    return f.read_text(encoding='utf-8', errors='replace') if f.exists() else ''


def until(test, seconds=20, step=0.25):
    end = time.time() + seconds
    while True:
        v = test()
        if v or time.time() > end:
            return v
        time.sleep(step)


def sb_pid():
    m = re.search(r'^(\d+)\s+\S+\s+com\.apple\.SpringBoard$', simctl('spawn', UDID, 'launchctl', 'list', ok=False), re.M)
    return int(m.group(1)) if m else 0


class Watchman(threading.Thread):
    """Helper touches the file `heartbeat` every second on SpringBoard's main thread, `heartbeat-behind` on another one. When
    the first stops, this writes down what SpringBoard, the app in front and the Mac are doing: was it a tweak, or the
    simulator itself?"""

    def __init__(self):
        super().__init__(daemon=True)
        self.pid, self.stalls = 0, []                        # pid 0: SpringBoard is starting, nothing to watch

    def run(self):
        beat, still, before = RUN / 'heartbeat', None, time.time()
        while True:
            time.sleep(0.5)
            late, before = time.time() - before - 0.5, time.time()
            if late > 3:
                print('   the Mac itself kept this program waiting for %.0f s' % late, flush=True)
            at = beat.stat().st_mtime if beat.exists() else 0
            if not self.pid or not at:
                still = None
            elif still and at > still['since']:
                still['lasted'] = at - still['since']
                print('   SpringBoard stood still for %.0f s from %s on' % (still['lasted'], time.strftime('%H:%M:%S', time.gmtime(still['since']))), flush=True)
                still = None
            elif not still and time.time() - at > 5:
                still = {'since': at, 'lasted': 0}
                self.stalls.append(still)
                behind = RUN / 'heartbeat-behind'
                print('   SpringBoard: nothing from the main thread for %.1f s, from another thread for %.1f s' % (time.time() - at, time.time() - behind.stat().st_mtime), flush=True)
                try:
                    self.look(len(self.stalls))
                except Exception as e:
                    print('   the watchman could not look: %r' % e, flush=True)

    def look(self, n):
        print('   the Mac: %s; swap %s' % (sh('sysctl', '-n', 'vm.loadavg'), sh('sysctl', '-n', 'vm.swapusage')))
        print('\n'.join('   | ' + l for l in sh('top', '-l', '2', '-s', '1', '-n', '9', '-o', 'cpu', '-stats', 'pid,command,cpu,mem,state', ok=False).splitlines()[-9:]), flush=True)
        app = sh('pgrep', '-x', 'Probe', ok=False).split()
        for name, pid in [('SpringBoard', self.pid)] + [('Probe', p) for p in app[:1]]:
            file = OUT / ('stall-%d-%s.txt' % (n, name))
            subprocess.run(['sudo', 'sample', str(pid), '1', '-mayDie', '-file', str(file)], capture_output=True, timeout=60)
            text = file.read_text(errors='replace') if file.exists() else ''
            first = re.search(r'^Call graph:\n(.*?\n)(?=\s+\d+ Thread_|\nTotal number)', text, re.M | re.S)
            calls = re.findall(r'\d+ (\S.*?)  \(in (.*?)\)', first.group(1)) if first else []
            print('   %s stands still. Its main thread:' % name if name == 'SpringBoard' else '   and %s:' % name)
            print('\n'.join('   | %-28s %s' % (b[:28], a[:150]) for a, b in calls[-34:]) or '   | (no sample) ' + text[:300], flush=True)
        dump = OUT / ('stall-%d-spindump.txt' % n)
        subprocess.run(['sudo', 'spindump', str(self.pid), '1', '50', '-onlyTarget', '-o', str(dump)], capture_output=True, timeout=90)
        for l in (dump.read_text(errors='replace').splitlines() if dump.exists() else []):
            if 'blocked' in l or 'waiting' in l:
                print('   ~', l.strip()[:220])
        sys.stdout.flush()


watchman = Watchman()


def load_springboard(names=('Mudra', 'Dwarpal', 'Helper')):
    """SpringBoard once more, with the libraries in it. Nothing that starts later gets them."""
    watchman.pid = 0
    before = {n: log(n).count('test commands on') for n in names}
    env('DYLD_INSERT_LIBRARIES', ':'.join(str(BIN / (n + '.dylib')) for n in before))
    old = sb_pid()
    sh('kill', '-9', old, ok=False)
    ok = until(lambda: all(log(n).count('test commands on') > before[n] for n in before), 150)
    env('DYLD_INSERT_LIBRARIES', None)
    time.sleep(8)
    watchman.pid = sb_pid()
    return ok


marks = 0


def tell(name, *lines, seconds=60):
    """commands for one library, in order; returns what it logged meanwhile"""
    global marks
    marks += 1
    start, word = len(log(name)), 'm%d' % marks
    temp = RUN / 'cmd.tmp'
    temp.write_text('\n'.join(lines + ('mark ' + word,)) + '\n', encoding='utf-8')
    temp.rename(RUN / (name.lower() + '_cmd.txt'))
    if not until(lambda: 'mark: ' + word + '\n' in log(name), seconds):
        check('%s carries out %s' % (name, lines), False, 'SpringBoard is %d' % sb_pid())
    return log(name)[start:]


def push(bid, title, body):
    (RUN / 'push.json').write_text(json.dumps({'aps': {'alert': {'title': title, 'body': body}, 'sound': 'default'}}))
    simctl('push', UDID, bid, RUN / 'push.json')


def new(name, word, start, seconds=12):
    return until(lambda: word in log(name)[start:], seconds)


def system(what, seconds=40, most=60):
    """what iOS itself logged about it, for a check that failed"""
    said = simctl('spawn', UDID, 'log', 'show', '--last', '%ds' % seconds, '--info', '--debug', '--style', 'compact', '--predicate', what, ok=False).splitlines()
    print('   iOS logged %d lines about it' % len(said))
    print('\n'.join('   | ' + l[:260] for l in said[-most:]), flush=True)


def pulse():
    """the longest time that SpringBoard's main thread kept others waiting since this was asked last, in ms"""
    return int(re.search(r'pulse: (\d+) ms', tell('Helper', 'pulse')).group(1))


def messages_service():
    """The codes over the keyboard belong to imagent, the Messages service. Is it in this simulator, and may one talk to it?"""
    running = [l for l in simctl('spawn', UDID, 'launchctl', 'list', ok=False).splitlines() if 'imagent' in l]
    root = Path(simctl('getenv', UDID, 'IPHONE_SIMULATOR_ROOT', ok=False).strip() or '/nowhere')
    plists = [p for d in ('System/Library/LaunchDaemons', 'System/Library/LaunchAgents') for p in (root / d).glob('*imagent*')]
    print('   imagent: running %s; in the simulator %s' % (running, [p.name for p in plists]))
    for p in plists:
        d = plistlib.loads(p.read_bytes())
        print('   |', d.get('Label'), d.get('ProgramArguments') or d.get('Program'), list(d.get('MachServices', {})))
    return bool(plists or running)


def shot(name):
    png = OUT / (name + '.png')
    simctl('io', UDID, 'screenshot', png, ok=False)
    sh('sips', '-s', 'format', 'jpeg', '-s', 'formatOptions', '80', '-Z', '1400', png, '--out', OUT / (name + '.jpg'), ok=False)
    png.unlink(missing_ok=True)


def launch(bid, *args):
    simctl('terminate', UDID, bid, ok=False)
    return simctl('launch', UDID, bid, *args, env=dict(os.environ, SIMCTL_CHILD_SAPTA_DIR=str(RUN)), ok=False)


def rows(sql='select app, title, sub, body from note order by id'):
    f = until(lambda: next(iter((RUN / 'Mudra').glob('*.db')), None), 3)
    if not f:
        return []
    db = sqlite3.connect('file:%s?mode=ro' % f, uri=True)
    try:
        return db.execute(sql).fetchall()
    finally:
        db.close()


# ---------------------------------------------------------------- the tests
def test_start():
    check('the libraries start in SpringBoard', load_springboard(), {n: log(n)[-300:] for n in ('Mudra', 'Dwarpal', 'Helper')})
    check('both watch the notifications', 'notifications: watching' in log('Mudra') and 'notifications: watching' in log('Dwarpal'))
    for bid in (SHOP, FOOD):
        launch(bid)
        time.sleep(3)
        said = until(lambda: 'allowed ' + bid in tell('Helper', 'allow ' + bid, 'wait 1'), 20, 1)
        check(bid + ' may notify', said)
        simctl('terminate', UDID, bid, ok=False)
    print(tell('Helper', 'home', 'has TUCall suppressRingtone', 'has TUCall setShouldSuppressRingtone:', 'has TUCall isKnownCaller', 'has TUCall contactIdentifiers', 'has TUCall callUUID', 'has TUCall status',
               'has TUCall isIncoming', 'has TUCall provider', 'has TUCall handle', 'has TUCallProvider isTelephonyProvider', 'has TUHandle value', 'has TUCall isEmergency',
               'has IMOneTimeCodeAccelerator initWithBlockForUpdates:', 'has IMDaemonController sharedInstance', 'has PBItemCollection isLocalOnly'))


def test_mudra():
    start = len(log('Mudra'))
    pulse()
    push(SHOP, 'ShopDemo', '482913 is your ShopDemo verification code. Do not share it with anyone.')
    check('a code in a real notification is found', new('Mudra', 'a code of 6 characters from ' + SHOP, start))
    check('the pill is shown', new('Mudra', 'pill shown', start))
    time.sleep(1.2)
    shot('1-pill')
    said = tell('Mudra', 'tap', 'wait 0.5', 'clipboard')
    check('a tap copies it', 'clipboard is "482913"' in said, said)
    shot('2-copied')
    until(lambda: re.search('keyboard bar: (iOS has it|no answer|not possible|sending threw)', log('Mudra')[start:]), 20)
    print('   ', [l[24:] for l in log('Mudra')[start:].splitlines() if 'keyboard bar' in l])
    wait = pulse()
    check('SpringBoard does not wait for it (longest pause %d ms)' % wait, wait < 4000)
    taken = 'keyboard bar: iOS has it' in log('Mudra')[start:]
    if not taken:
        system('(process == "imagent" OR subsystem == "com.apple.Messages" OR eventMessage CONTAINS "imagent") AND process != "log"')
    if taken or messages_service():
        check('iOS takes the code for the keyboard', taken)
    else:
        print('SKIP  iOS takes the code for the keyboard: this simulator has no Messages service, only the phone can tell')
    launch(SHOP, '--code')
    time.sleep(5)
    shot('3-keyboard')

    start = len(log('Mudra'))
    push(SHOP, 'Sale tonight', 'Up to 40% off from 8 PM. Order no. 482913 has shipped.')
    push(SHOP, 'Meera', 'See you at 7:30, the flat is number 1204')
    time.sleep(4)
    check('other numbers are not codes', 'a code of' not in log('Mudra')[start:], log('Mudra')[start:])

    simctl('terminate', UDID, SHOP, ok=False)
    print(tell('Helper', 'home', 'lock'))
    start = len(log('Mudra'))
    push(SHOP, 'Bank', 'OTP for your login is 771204. Valid for 5 minutes.')
    check('found while the phone is locked', new('Mudra', 'a code of 6 characters', start))
    time.sleep(1.5)
    check('but nothing is shown', 'pill shown' not in log('Mudra')[start:])
    shot('4-locked')
    print(tell('Helper', 'unlock'))
    check('it is shown after unlocking', new('Mudra', 'pill shown', start))
    shot('5-unlocked')

    tell('Mudra', 'flush')
    got = rows()
    check('the history has all four, codes as dots', len(got) == 4 and not any('482913' in ' '.join(r) and 'Order no' not in r[3] or '771204' in ' '.join(r) for r in got), got)
    print('   ', got)
    files = {str(p.relative_to(RUN / 'Mudra')): oct(p.stat().st_mode & 0o777) for p in (RUN / 'Mudra').iterdir()}
    check('its files are for this user only', all(v == '0o600' for v in files.values()), files)
    check('no text and no code in the log', not re.search(r'482913|771204|verification|flat is', re.sub(r'clipboard is .*', '', log('Mudra'))))

    before = len(got)
    (RUN / 'Mudra.boot').write_text('3\n')                     # as if SpringBoard had stopped right after its last three starts
    env('SAPTA_NO_GUARD', None)
    env('SAPTA_LATE', 10)
    start = len(log('Mudra'))
    check('SpringBoard starts again with them', load_springboard())
    said = log('Mudra')[start:]
    check('after three bad starts Mudra stands by, then starts after all', -1 < said.find('standing by') < said.find('stays up: starting') < said.find('test commands on'), said)
    check('starts that last are not counted any more', until(lambda: not list(RUN.glob('*.boot')), 40, 1), [p.name for p in RUN.glob('*.boot')])
    time.sleep(6)
    tell('Mudra', 'flush')
    check('notifications that iOS hands out again are not saved twice', len(rows()) == before, rows())
    tell('Mudra', 'note com.adarsh.mudra.test | Test | a made-up one', 'flush')
    had = len(rows())
    tell('Mudra', 'forget com.adarsh.mudra.test')
    check('a made-up one can be taken out again', had == before + 1 and len(rows()) == before, (before, had, len(rows())))
    push(FOOD, 'FoodDemo', 'Your order is on its way! Ravi will reach you in 12 minutes.')
    time.sleep(3)


def test_stand(times=6):
    """Once SpringBoard stood still for a minute and a half: a code was copied, then an app with a field for codes opened (the
    first use of the keyboard) and was ended. This does that again and again, with the tweaks and then without them."""
    seen = {}
    for who, names in (('with the tweaks', ('Mudra', 'Dwarpal', 'Helper')), ('without them', ('Helper',))):
        if who == 'without them':
            check('SpringBoard starts without them', load_springboard(names))
        first = len(watchman.stalls)
        for i in range(times):
            tell('Helper', 'home', 'pulse')
            start = len(log('Mudra'))
            push(SHOP, 'ShopDemo', '%d is your ShopDemo verification code. Do not share it with anyone.' % (481000 + 7 * i + len(who)))
            time.sleep(3)
            if who == 'with the tweaks':
                said = tell('Mudra', 'tap')
                until(lambda: 'keyboard bar: no answer' in log('Mudra')[start:], 12)
            simctl('spawn', UDID, 'log', 'show', '--last', '40s', '--info', '--debug', '--style', 'compact', '--predicate', 'subsystem == "com.apple.Messages"', ok=False)
            sh('pkill', '-x', 'kbd', ok=False)                 # the keyboard's service has to start again
            launch(SHOP, '--code')
            time.sleep(5)
            shot('stand-%s-%d' % (who.split()[0], i + 1))
            push(SHOP, 'Sale tonight', 'Up to 40% off from 8 PM.')
            push(SHOP, 'Meera', 'See you at 7:30')
            time.sleep(4)
            a = time.time()
            simctl('terminate', UDID, SHOP, ok=False)
            b = time.time()
            waited = pulse()
            print('   %s, %d: ended after %.1f s, SpringBoard answered after %.1f s, its longest pause was %d ms' % (who, i + 1, b - a, time.time() - b, waited), flush=True)
        time.sleep(2)
        seen[who] = [round(s['lasted']) for s in watchman.stalls[first:]]
    print('stood still for so many seconds:', seen, flush=True)


def test_smriti():
    launch(APP)
    time.sleep(4)
    check('the app opens and SpringBoard wrote what it still had', any('Ravi' in r[3] for r in rows()), rows())
    shot('6-smriti')
    check('the app is still running', APP in simctl('spawn', UDID, 'launchctl', 'list', ok=False))
    simctl('terminate', UDID, APP, ok=False)
    tell('Helper', 'home')


def test_dwarpal():
    said = log('Dwarpal')
    check('a delivery notification opened the gate', 'a notification from ' + FOOD in said, said[-600:])
    said = tell('Dwarpal', 'state', 'call +919876543210 unknown')
    check('an unknown number rings while it is open', 'made-up call: rings' in said and 'the gate is open (FoodDemo)' in said, said)
    said = tell('Dwarpal', 'close', 'call +919876543210 unknown', 'call 09876543210 unknown', 'call +911140000000 known')
    print(said)
    said_so = re.findall(r'contacts: .*', log('Dwarpal'))
    print('   ', said_so)
    if [l for l in said_so if 'can be read' not in l]:
        check('contacts cannot be read here: the call rings', 'made-up call: rings' in said)
    else:
        calls = re.findall(r'made-up call: (\w+)', said)
        check('closed: silent, the second call and a known caller ring', calls == ['silent', 'rings', 'rings'], calls)
    start = len(log('Dwarpal'))
    push(FOOD, 'FoodDemo', 'Hungry? Flat 60% off on your first order today, use code YUM')
    push(SHOP, 'ShopDemo', 'Your parcel is out for delivery and will arrive by 8 PM today')
    check('an advert does not open it, a parcel of any app does', new('Dwarpal', 'a notification from ' + SHOP, start) and FOOD not in log('Dwarpal')[start:], log('Dwarpal')[start:])
    tell('Dwarpal', 'close')
    simctl('spawn', UDID, 'notifyutil', '-p', 'com.adarsh.dwarpal/open')
    time.sleep(1.2)
    shot('7-gate')
    check('opened by hand from Settings', 'for by hand' in tell('Dwarpal', 'state'))
    check('no numbers in the log', '98765' not in log('Dwarpal'))


def test_setu():
    home = Path(simctl('getenv', UDID, 'HOME'))
    dcim = home / 'Media/DCIM'
    dcim.mkdir(parents=True, exist_ok=True)
    e = dict(os.environ, SIMCTL_CHILD_SAPTA_DIR=str(RUN), SIMCTL_CHILD_SAPTA_DCIM=str(dcim))
    key = bytes.fromhex(simctl('spawn', UDID, BIN / 'setud', 'key', env=e))
    out = open(OUT / 'setud.txt', 'w')
    daemon = subprocess.Popen(['xcrun', 'simctl', 'spawn', UDID, str(BIN / 'setud')], env=e, stdout=out, stderr=out)
    try:
        def call():
            try:
                return Line.call(('127.0.0.1', 47815), key)
            except OSError:
                return None
        line = until(call, 20)
        if not check('the service answers', line, log('Setu')):
            return

        def comes(seconds=6):
            try:
                return line.receive(seconds)
            except (socket.timeout, ConnectionError) as x:
                return type(x).__name__
        line.send(HELLO, b'{"name": "Mac"}')
        line.send(TEXT, 'from the PC: नमस्ते ✓'.encode())
        got = until(lambda: simctl('pbpaste', UDID, ok=False) == 'from the PC: नमस्ते ✓', 8)
        check('text from the PC is in the clipboard of iOS', got, simctl('pbpaste', UDID, ok=False))
        subprocess.run(['xcrun', 'simctl', 'pbcopy', UDID], input='copied on the phone €', text=True)
        got = comes()
        check('what is copied on the phone arrives, and nothing before it', got == (TEXT, 'copied on the phone €'.encode()), got)
        pulse()
        push(SHOP, 'ShopDemo', '604217 is your ShopDemo code')
        got = comes(30)
        wait = pulse()
        check('SpringBoard does not wait for anything (longest pause %d ms)' % wait, wait < 4000)
        check('a code goes from the notification to the PC', got[0] == CODE and json.loads(got[1]) == {'code': '604217', 'from': 'ShopDemo'}, got)
        tell('Mudra', 'tap', 'wait 0.5', 'clipboard')
        got = comes(3)
        check('what Mudra copies is for the phone only', got == 'timeout' or got == 'TimeoutError', got)
        folder = dcim / '199APPLE'
        folder.mkdir(exist_ok=True)
        time.sleep(1)
        png = OUT / 'screen.png'
        simctl('io', UDID, 'screenshot', png)
        shutil.copy(png, folder / 'IMG_0001.PNG')
        got = comes(12)
        check('a screenshot arrives whole', got[0] == SHOT and got[1][2 + struct.unpack('>H', got[1][:2])[0]:] == png.read_bytes(), got[0])
        line.send(IMAGE, png.read_bytes())
        time.sleep(2)
        png.unlink()
        line.send(PING)
        check('a picture from the PC, and the line still works', comes() == (PONG, b''))
        print(log('Setu'))
        check('picture written to the clipboard', new('Setu', 'picture from the PC', 0, 8))
    finally:
        daemon.terminate()
        out.close()


def test_pages():
    for name in pack.WHAT:
        title = name.capitalize()
        (RUN / 'probe.log').unlink(missing_ok=True)
        launch(SHOP, '--page', str(BIN / ('pages/%sSettings.bundle' % title)))
        want = len(json.loads((ROOT / name / 'settings/page.json').read_text(encoding='utf-8')))
        got = until(lambda: re.search(r'page \w+: (\d+) rows', log('probe')), 12)
        check('%s: its page in Settings has %d rows' % (title, want), got and int(got.group(1)) == want, log('probe'))
        shot('page-' + name)
    (RUN / 'probe.log').unlink(missing_ok=True)
    launch(SHOP, '--page', str(BIN / 'pages/ArgalaSettings.bundle'), 'ArgalaAppsController')
    until(lambda: 'page ' in log('probe'), 12)
    shot('page-argala-apps')
    simctl('terminate', UDID, SHOP, ok=False)


REPORTS = Path.home() / 'Library/Logs/DiagnosticReports'
began = time.time()
print('== build', flush=True)
build()
print('== start (%.0f s)' % (time.time() - began), flush=True)
version = pick()
for f in ('mudra', 'dwarpal', 'helper', 'setu'):
    (RUN / (f + '_test')).touch()
for n, v in (('SAPTA_DIR', RUN), ('SAPTA_NO_GUARD', 1), ('SAPTA_PILL_IN_SHOTS', 1)):
    env(n, v)
watchman.start()
for t in (test_start, test_mudra, test_stand) if STAND else (test_start, test_mudra, test_smriti, test_dwarpal, test_setu, test_pages):
    print('== %s (%.0f s)' % (t.__name__[5:], time.time() - began), flush=True)
    pid = sb_pid()
    try:
        t()
    except Exception:
        traceback.print_exc(file=sys.stdout)
        check(t.__name__ + ' ran to its end', False)
    if t not in (test_start, test_mudra, test_stand):
        check('SpringBoard did not restart', sb_pid() == pid, (pid, sb_pid()))
crashes = [p for p in REPORTS.glob('*.ips') if p.stat().st_mtime > began] if REPORTS.exists() else []
mine = [p for p in crashes if re.match(r'SpringBoard|Probe|Smriti|setud', p.name)]
for p in crashes:
    shutil.copy(p, OUT)
if mine:
    print(sh(sys.executable, ROOT / 'tools/ips_summary.py', *mine, ok=False))
check('no crash', not mine, [p.name for p in mine])
if not STAND:
    check('SpringBoard never stood still', not watchman.stalls, [round(s['lasted']) for s in watchman.stalls])
for n in ('Mudra', 'Dwarpal', 'Helper', 'Setu'):
    (OUT / (n + '.log.txt')).write_text(log(n), encoding='utf-8')
print('%s in %.0f s on iOS %s' % ('%d FAILED: %s' % (len(failed), '; '.join(failed)) if failed else 'all passed', time.time() - began, version))
sys.exit(1 if failed else 0)
