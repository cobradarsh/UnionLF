#!/usr/bin/env python3
"""Installs the packages on the phone and tests them there, one at a time (the phone is on the cable: ssh iphone-root).

  phone.py before                  is everything there, did the phone panic lately, what does the battery do
  phone.py install <name>          copies and installs a package, resprings if it needs that, looks for crashes
  phone.py test <name>             the checks that need no eyes; what to look at yourself is printed at the end
  phone.py remove <name>           takes a package off again
  phone.py after                   test files away, the last look

names: prana mudra vaidya argala dwarpal setu, and "test creep" for what Prana does about a level that creeps up. The packages are looked for in deb_out/sapta next to this project.
Nothing here prints the phone's list of apps, the content of notifications or the clipboard.
"""
import re
import subprocess
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent.parent
DEBS = ROOT.parent / 'deb_out' / 'sapta'
LOGS, REPORTS = '/rootfs/var/mobile/Library/Logs', '/rootfs/var/mobile/Library/Logs/CrashReporter'
BOARD = ('mudra', 'dwarpal')                       # these live in SpringBoard
sys.stdout.reconfigure(encoding='utf-8')
failed = []


def phone(command, data=None, seconds=60, ok=False, who='iphone-root'):
    """No * outside of quotes in a command: the shell over there is zsh, which gives up on the whole line if one finds nothing."""
    r = subprocess.run(['ssh', '-o', 'BatchMode=yes', '-o', 'ConnectTimeout=20', who, command], input=data, capture_output=True, timeout=seconds)
    out = r.stdout.decode('utf-8', 'replace').strip()
    if r.returncode and not ok:
        sys.exit('the phone said no to: %s\n%s\n%s' % (command, out, r.stderr.decode('utf-8', 'replace').strip()))
    return out


def check(what, ok, more=''):
    print(('PASS  ' if ok else 'FAIL  ') + what + ('' if ok or not more else '   (%s)' % (more,)), flush=True)
    if not ok:
        failed.append(what)
    return ok


def until(test, seconds=20, step=0.7):
    end = time.time() + seconds
    while True:
        v = test()
        if v or time.time() > end:
            return v
        time.sleep(step)


def helpers():
    """the two test programs in /tmp"""
    for f in ('tell', 'LoopTest.dylib'):
        phone('cat > /tmp/%s && chmod 755 /tmp/%s' % (f, f), (DEBS / 'phone' / f).read_bytes())


def tell(*a, who='iphone-root'):
    return phone('/tmp/tell ' + ' '.join("'%s'" % x.replace("'", "'\\''") for x in map(str, a)), who=who)


def board():
    """SpringBoard's process id, and for how long it has been running"""
    pid, up = tell('pid', 'SpringBoard').split()
    return int(pid), int(up)


def log(name, start=0):
    text = phone('cat %s/%s.log 2>/dev/null' % (LOGS, name.capitalize()), ok=True)
    return text[start:]


def wait_log(name, word, start, seconds=20):
    return until(lambda: word in log(name, start), seconds)


def crashes(minutes=3):
    """crash reports of these minutes about SpringBoard or one of these programs"""
    out = phone("find %s -maxdepth 1 -type f -mmin -%d 2>/dev/null | sed 's#.*/##'" % (REPORTS, minutes), ok=True)
    return [f for f in out.splitlines() if re.match(r'SpringBoard|panic|pranad|vaidyad|setud|appstored|Smriti|ExcResource_SpringBoard', f)]


def aside():
    """tweaks that stay out of the way because SpringBoard stopped right after their last three starts (Chakra, Clear All,
    Shani, HyperTrade, Mudra and Dwarpal count that); one that started less than 25 seconds ago may be among them"""
    out = phone("find %s -maxdepth 1 -name '*.boot' -exec grep -H . {} \\;" % LOGS, ok=True)
    return re.findall(r'([^/]+)\.boot:(?:[3-9]|\d\d)', out)


def respring():
    old, _ = board()
    phone('sbreload', ok=True, seconds=90)
    new = until(lambda: (lambda b: b if b[0] and b[0] != old else None)(board()), 60)
    check('SpringBoard is new', new, old)
    return new


def commands(name, *lines, seconds=40):
    start, word = len(log(name)), 'm%d' % int(time.time() * 10 % 1e8)
    f = '%s/%s_cmd' % (LOGS, name)
    phone('cat > %s.tmp && chown mobile:mobile %s.tmp && mv %s.tmp %s.txt' % (f, f, f, f), ('\n'.join(lines + ('mark ' + word,)) + '\n').encode())
    if not wait_log(name, 'mark: ' + word, start, seconds):
        check('%s carries out: %s' % (name, ', '.join(lines)), False)
    return log(name, start)


def restart(name, test):
    """the service anew, with or without its test marker"""
    marker, job = '%s/%s_test' % (LOGS, name), '/Library/LaunchDaemons/com.adarsh.%s.plist' % name
    phone('%s; launchctl unload %s; launchctl load %s' % ('touch %s && chown mobile:mobile %s' % (marker, marker) if test else 'rm -f ' + marker, job, job), ok=True)


def pref(domain, key, value):
    tell('pref', 'com.adarsh.' + domain, key, value, who='iphone')
    tell('post', 'com.adarsh.%s/prefs' % domain)


def put_back(domain, key, was):
    """A setting as it was before the test. iOS takes about ten seconds to remove one from the file, and a service that finds no
    setting at all looks there: so it is told once more."""
    if was != '(not set)':
        return pref(domain, key, was)
    pref(domain, key, 'null')
    time.sleep(15)
    tell('post', 'com.adarsh.%s/prefs' % domain)


# ---------------------------------------------------------------- steps
def before():
    print(phone('uname -m; date; sysctl -n kern.boottime | sed "s/.*} //"; df -h /var/mobile | tail -1 | awk \'{print $4 " free"}\''))
    # another session may be trying something out on the phone: two that restart SpringBoard get in each other's way
    print('changed in the last half hour, not by this:', phone("find /usr/lib/TweakInject /Library/LaunchDaemons /var/lib/dpkg/info -mindepth 1 -maxdepth 1 -mmin -30 ! -name 'com.adarsh.prana*' ! -name 'com.adarsh.mudra*' "
          "! -name 'com.adarsh.vaidya*' ! -name 'com.adarsh.argala*' ! -name 'com.adarsh.dwarpal*' ! -name 'com.adarsh.setu*' | sed 's#.*/##' | sort | head -8 | tr '\\n' ' '", ok=True) or 'nothing')
    helpers()
    pid, up = board()
    print('SpringBoard %d has been up for %.1f h' % (pid, up / 3600))
    print('panics:', phone("ls -t %s | grep -i '^panic-full' | head -4 | tr '\\n' ' '" % REPORTS, ok=True) or 'none')
    have = phone("dpkg-query -W -f='${Package} ${Version}\\n' 2>/dev/null | grep -E '^com\\.adarsh\\.(prana|mudra|vaidya|argala|dwarpal|setu) '", ok=True)
    print('already there:', have or 'none of the six')
    print('tweaks that stand by after quick resprings:', ', '.join(aside()) or 'none')
    for f in ('preferenceloader', 'ellekit'):
        print(phone("dpkg-query -W -f='${Package} ${Version}' %s" % f, ok=True) or f + ' not found under that name')


def damaged(package):
    """RootHide writes 8 bytes of its own into the header of every program file, and its folder's name into service files. So
    these always differ from the package; any other difference, or a file that is not there, would be a fault."""
    lines = phone('dpkg --verify ' + package, ok=True).splitlines()
    return [l for l in lines if 'missing' in l or not re.search(r'\.dylib$|/usr/libexec/|/LaunchDaemons/|/(\w+)\.bundle/\1$|/(\w+)\.app/\2$', l)]


def install(name):
    helpers()
    deb = sorted(DEBS.glob('com.adarsh.%s_*.deb' % name))[-1]
    if name in BOARD:
        phone('touch {0}/{1}_test && chown mobile:mobile {0}/{1}_test'.format(LOGS, name))
    phone('cat > /tmp/%s.deb' % name, deb.read_bytes())
    print(phone('dpkg -i /tmp/%s.deb 2>&1; rc=$?; rm -f /tmp/%s.deb; exit $rc' % (name, name), seconds=120))
    check('installed: ' + deb.name, 'install ok installed' in phone('dpkg -s com.adarsh.%s | grep Status' % name))
    check('its files are whole', not damaged('com.adarsh.' + name), damaged('com.adarsh.' + name))
    if name in BOARD:
        start = len(log(name))
        respring()
        check('it started in SpringBoard', wait_log(name, 'notifications: watching', start, 45), log(name, start)[-500:])
    else:
        time.sleep(4)
    check('no crash', not crashes(2), crashes(2))
    print(log(name)[-700:])


def test_prana():
    read = lambda: phone('/usr/libexec/pranad read')
    print(read())
    level = int(re.search(r'level (\d+)', read()).group(1))
    amps = lambda: int(re.search(r'current (-?\d+)', read()).group(1))
    charging = lambda: 'charging 1' in read()               # the current alone says little: 85 mA were seen while nothing was charged
    own, full = False, 0
    service = lambda: int(tell('pid', 'pranad').split()[0])
    if not check('the service runs', service()):
        print(log('prana')[-900:])
        return
    if 'plugged 1' not in read():
        print('not plugged in: nothing to test')
        return
    was = tell('pref', 'com.adarsh.prana', 'limit', who='iphone')
    try:
        pref('prana', 'limit', '100')                       # the service keeps out of it
        time.sleep(3)
        own = level < 97 and until(charging, 130, 8)        # above 80 % it was resting already, and iOS takes its time
        if own:
            full = amps()
            print('it charges with %d mA' % full)
            print(phone('/usr/libexec/pranad try 60', seconds=100))
            check('and charges again', until(charging, 200, 8), read())
            both = phone('/usr/libexec/pranad try 60 firm', seconds=100)      # the way it goes below 40 %: both at once
            print(both)
            check('both ways at once: it rests within 40 s', re.search(r'\b40 s: charging 0', both), both)
            check('and charges again after both', until(charging, 200, 8), read())
            # a pause that nobody ends: the test program and then the service are killed while the battery rests
            start = len(log('prana'))
            phone("sh -c '/usr/libexec/pranad try 60 >/dev/null 2>&1 & p=$!; sleep 25; kill -9 $p'", seconds=60, ok=True)
            if service():
                phone('kill -9 %d' % service(), ok=True)
            check('killed in the middle of a pause: the next start lets it charge again', wait_log('prana', 'told the battery to charge', start, 40), log('prana', start))
            check('and it does', until(charging, 200, 8), read())
            level = int(re.search(r'level (\d+)', read()).group(1))
        else:
            print('NOTE: iOS itself does not charge the battery now (nearly full, or too warm for that): %s\n'
                  'So this only shows what Prana says to the battery, not whether it obeys. Run it again below 90 %% and cool.' % read())
        if level < 53:                                      # a limit cannot be lower than 50 %
            print('the level is too low to test a limit now: run this again from 53 % on')
            return
        start = len(log('prana'))
        pref('prana', 'limit', str(max(50, level - 5)))
        check('a limit below %d %%: it pauses' % level, wait_log('prana', 'limit reached, rest', start, 20), log('prana', start))
        if own:
            check('and the battery rests', until(lambda: not charging(), 150, 8) and amps() < max(120, full / 3), read())
        start = len(log('prana'))
        pref('prana', 'limit', '100')
        check('no limit: it charges again', wait_log('prana', 'charge', start, 20), log('prana', start))
        if own:
            check('and it does', until(charging, 200, 8), read())
    except BaseException:
        phone('/usr/libexec/pranad release', ok=True)       # whatever happened: it may charge
        raise
    finally:
        try:
            start = len(log('prana'))
            put_back('prana', 'limit', was)                 # back to what Settings says: 80 %, if nothing else was chosen
        except SystemExit:
            print('IMPORTANT: the phone went away in the middle of the test. Its charging limit may be a wrong one now: look at Settings > Prana, '
                  'or connect it and run this test again.', flush=True)
            raise
    if level >= (80 if was == '(not set)' else int(was)):
        check('the limit of Settings holds again: it rests', wait_log('prana', 'limit reached, rest', start, 20), log('prana', start))
    if failed:
        phone('/usr/libexec/pranad release', ok=True)
        print('not everything was as expected, so the battery was told to charge')
    print(read())
    time.sleep(3)
    print(phone('cat /var/mobile/Library/Prana/status.plist | grep -A1 key', ok=True))
    print(log('prana')[-900:])
    print('LOOK: Settings > Prana shows the state, the level and the temperature.')


def test_creep():
    """A resting battery takes in a little. Here Prana is told that 3 % have crept in that way."""
    read = lambda: phone('/usr/libexec/pranad read')
    now = lambda what: int(re.search(what + r' (-?\d+)', read()).group(1))
    print(read())
    level = now('level')
    if not now('plugged') or level < 53:
        print('not plugged in, or below 53 %: nothing to test')
        return
    was = tell('pref', 'com.adarsh.prana', 'limit', who='iphone')
    cut, back, start = 'power from outside: off (0)', 'power from outside: on', len(log('prana'))
    restart('prana', True)
    try:
        if level <= 80:
            pref('prana', 'limit', str(max(50, level - 1)))
        if not check('it rests', wait_log('prana', 'limit reached, rest', start, 20), log('prana', start)):
            return
        time.sleep(3)
        here = len(log('prana'))
        tell('post', 'com.adarsh.prana/creep')
        check('the level has crept up: no power from outside any more', wait_log('prana', cut, here, 15), log('prana', here))
        check('the battery feeds the phone', until(lambda: now('current') < -20, 100, 6), read())
        check('Prana knows that the cable is still there', 'told the battery to charge' not in log('prana', here), log('prana', here))
        here = len(log('prana'))
        tell('post', 'com.adarsh.prana/creep')
        check('back at its level: the power is back', wait_log('prana', back, here, 15) and until(lambda: now('plugged'), 20, 2), read())
        check('and the battery rests again', until(lambda: not now('charging') and now('current') > -20, 100, 6), read())
        here = len(log('prana'))
        tell('post', 'com.adarsh.prana/creep')
        if check('the same once more', wait_log('prana', cut, here, 15), log('prana', here)):
            phone('kill -9 %s' % tell('pid', 'pranad').split()[0])
            check('Prana is killed meanwhile: iOS gives the power back by itself', until(lambda: now('plugged'), 20, 2), read())
    finally:
        if level <= 80:
            put_back('prana', 'limit', was)
        restart('prana', False)
    time.sleep(3)
    print(read())
    print(log('prana', start))


def test_mudra():
    said = commands('mudra', 'locked', 'note com.adarsh.mudra.test | Bank | 482913 is your OTP for login', 'wait 1.5')
    if 'locked: 1' in said:
        print('the phone is locked: unlock it and run this again')
        return
    check('a code is found and shown', 'a code of 6 characters' in said and 'pill shown' in said, said)
    said = commands('mudra', 'tap', 'wait 1')
    check('a tap copies it', 'copied' in said and tell('copied', '482913', who='iphone') == 'yes', said)
    ok = wait_log('mudra', 'keyboard bar: ', 0, 12)
    print([l[24:] for l in log('mudra').splitlines() if 'keyboard bar' in l][-1:] if ok else 'no word about the keyboard')
    commands('mudra', 'note com.adarsh.mudra.test | Shop | Your order no. 482913 has shipped', 'flush', 'wait 1')
    kept = phone('cat /var/mobile/Library/Mudra/status.plist', ok=True)
    check('the history has entries', re.search(r'<key>kept</key>\s*<string>[1-9]', kept), kept[-300:])
    check('Smriti is on the Home Screen', 'smriti' in phone('uicache -l 2>/dev/null | grep -i smriti', ok=True).lower())
    print('LOOK: the pill under the top of the screen; Smriti opens and lists both (they go away at the end); a login code by SMS, mail or WhatsApp shows up above the keyboard.')


def test_vaidya():
    print(phone("/usr/libexec/vaidyad list | head -3 | sed -E 's/^(.{44}).*/\\1/'"))
    check('the service runs', int(tell('pid', 'vaidyad').split()[0]))
    check('it watches SpringBoard', 'SpringBoard is %d' % board()[0] in log('vaidya'), log('vaidya')[-300:])
    # it tells the reports of iOS apart by the process number: is that in a real one?
    real = phone("find %s -maxdepth 1 -name 'SpringBoard-*.ips' | sort | tail -1" % REPORTS, ok=True)
    if real:
        check('a real report of a crash has the process number', phone("grep -cE '\"pid\" *: *[0-9]+' '%s'" % real, ok=True) not in ('', '0'))
    else:
        print('no real report of a crash is there to look at')
    print('now the made-up loop: the phone resprings up to five times, about a minute')
    lib = '/usr/lib/TweakInject/LoopTest'
    if phone('ls -d /usr/lib/TweakInject 2>/dev/null', ok=True) == '':
        lib = '/Library/MobileSubstrate/DynamicLibraries/LoopTest'
    phone('touch %s/vaidya_test && chown mobile:mobile %s/vaidya_test && launchctl unload /Library/LaunchDaemons/com.adarsh.vaidya.plist; launchctl load /Library/LaunchDaemons/com.adarsh.vaidya.plist' % (LOGS, LOGS), ok=True)
    time.sleep(3)
    start = len(log('vaidya'))
    try:
        phone("cat > %s.plist" % lib, b'<?xml version="1.0" encoding="UTF-8"?>\n<plist version="1.0"><dict><key>Filter</key><dict><key>Bundles</key><array><string>com.apple.springboard</string></array></dict></dict></plist>\n')
        phone('cp /tmp/LoopTest.dylib %s.dylib && chmod 755 %s.dylib && printf 4 > %s/looptest_left && chown mobile:mobile %s/looptest_left' % (lib, lib, LOGS, LOGS))
        phone('sbreload', ok=True, seconds=90)
        ok = until(lambda: 'turned off LoopTest' in log('vaidya', start), 120, 3)
        print(log('vaidya', start))
        check('it turned off the tweak that changed last', ok)
        left = phone('cat %s/looptest_left' % LOGS, ok=True)
        # the next SpringBoard may have started while the tweak was being turned off: then Vaidya itself stops that one
        check('after three bad starts, not later', left == '1' or left == '0' and 'it had started just before' in log('vaidya', start), left)
        pid = until(lambda: (lambda b: b[0] if b[1] > 20 else 0)(board()), 60, 3)
        check('SpringBoard stays up', pid)
        print('LOOK: unlock the phone, an alert "LoopTest is off" is on it. Press "Keep it off" (this waits five minutes).', flush=True)
        # 0 and 1 are its two buttons; 3 says that iOS took it away, then it comes again
        check('the alert was answered by a finger', until(lambda: re.search(r'alert answered: 0, [01]$', log('vaidya', start), re.M), 300, 3), log('vaidya', start)[-200:])
        check('the other tweaks did not stay out of the way', until(lambda: not aside(), 60, 3), aside())
        if 'Mudra' in log('mudra'):
            check('Mudra runs', '(pid %d)' % board()[0] in log('mudra'), log('mudra')[-300:])
    finally:
        phone('rm -f %s.dylib %s.plist %s.dylib.vaidya %s.plist.vaidya %s/looptest_left %s/vaidya_test' % (lib, lib, lib, lib, LOGS, LOGS), ok=True)
        # its memory of the test goes too, or Settings would name LoopTest as the last trouble
        phone('launchctl unload /Library/LaunchDaemons/com.adarsh.vaidya.plist; cd /var/mobile/Library/Vaidya && rm -f loop suspect.plist status.plist; launchctl load /Library/LaunchDaemons/com.adarsh.vaidya.plist', ok=True)
    print('left behind:', phone("find %s -maxdepth 1 -name 'LoopTest*'" % lib.rsplit('/', 1)[0], ok=True) or 'nothing')
    if aside():
        print('one more respring, so that these start again:', ', '.join(aside()))
        phone("find %s -maxdepth 1 -name '*.boot' -exec rm -f {} \\;" % LOGS)
        respring()


def test_argala():
    state = lambda: int(tell('state', 'com.adarsh.argala/service') or '0', 16)
    if not until(lambda: int(tell('pid', 'appstored').split()[0]), 5):
        print('LOOK: the App Store service sleeps, open the App Store once', flush=True)
        until(lambda: int(tell('pid', 'appstored').split()[0]), 90, 3)
    check('Argala is in the App Store service', until(lambda: state() >> 63, 30, 2), hex(state()))
    folder = '/var/mobile/Library/Argala'

    def dry():                                      # as if Update All was pressed, on a stand-in: nothing is updated
        tell('post', 'com.adarsh.argala/look')
        time.sleep(3)
        return state() >> 32 & 0x7fffffff, state() & 0xffffffff
    was = dry()
    print('Update All may update %d apps, not %d' % was)
    file = folder + '/lock-net.whatsapp.WhatsApp'
    if phone('ls %s 2>/dev/null' % file, ok=True):
        print('WhatsApp is locked already')
        return
    phone('touch %s && chown mobile:mobile %s' % (file, file))
    now = dry()
    phone('rm -f ' + file)
    check('with WhatsApp locked: one more that it may not', now == (was[0] - 1, was[1] + 1), (was, now))
    check('unlocked again: as before', dry() == was)
    print('LOOK: Settings > Argala > Locked Apps lists the apps; lock one that has an update waiting and look at the App Store.')


def test_dwarpal():
    wait_log('dwarpal', 'contacts: ', 0, 25)                     # asked 15 seconds after a respring
    read = re.findall(r'contacts: .*', log('dwarpal'))
    check('it can read the contacts', read and 'can be read' in read[-1], read)
    if tell('pref', 'com.apple.TelephonyUtilities', 'allowContactsOnly', who='iphone') == '1':
        print("IMPORTANT: iOS's own Silence Unknown Callers is on (Settings > Phone). It comes before Dwarpal: nobody unknown ever rings, "
              'not even around a delivery. Dwarpal needs it to be off.')
    was = re.search(r', for (\S.*)', commands('dwarpal', 'state'))
    try:
        said = commands('dwarpal', 'close', 'call +911140000001 unknown', 'call +911140000002 known', 'call +911140000001 unknown', 'call hidden unknown')
        print(said)
        check('unknown: silent; known: rings; twice in three minutes: rings; hidden: silent', re.findall(r'made-up call: (\w+)', said) == ['silent', 'rings', 'rings', 'silent'])
        said = commands('dwarpal', 'talk +911140000004', 'call +911140000004 unknown')
        check('one that was talked to before: rings', 'made-up call: rings' in said and 'you talked to this number' in said, said)
        said = commands('dwarpal', 'note bundl.swiggy | Swiggy | Your order is on its way. Ravi will reach you in 12 minutes', 'call +911140000003 unknown', 'state', 'close')
        check('a delivery opens the gate', 'made-up call: rings' in said and 'open until' in said, said)
        said = commands('dwarpal', 'call 112 dialled', 'call +911140000005 unknown')           # made up: nothing is dialled
        check('after a call for help everything rings', 'made-up call: rings' in said and 'open for a day' in said, said)
    finally:
        commands('dwarpal', 'forget +911140000004', 'close')
        if was:
            tell('post', 'com.adarsh.dwarpal/open')
            print('it was open before, for %s: open again for an hour' % was.group(1))
    print('LOOK: ask someone whose number is not in the contacts to call: the screen lights up without a sound.')


def test_setu():
    check('the service runs', int(tell('pid', 'setud').split()[0]))
    print(log('setu')[-600:])
    if 'connected' not in log('setu')[-400:]:
        print('the PC is not connected. In your own terminal: powershell -NoProfile -ExecutionPolicy Bypass -File "%s"' % (ROOT / 'setu/pc/setup.ps1'))
        return
    clip = lambda: subprocess.run(['powershell', '-NoProfile', '-Command', '[Console]::OutputEncoding=[Text.Encoding]::UTF8; Get-Clipboard -Raw'], capture_output=True).stdout.decode('utf-8', 'replace').strip()
    a, b = 'Setu test %d ✓' % time.time(), 'PC test %d नमस्ते' % time.time()
    tell('copy', a, who='iphone')
    check('phone to PC', until(lambda: clip() == a, 8))
    subprocess.run(['powershell', '-NoProfile', '-Command', "Set-Clipboard -Value ([Text.Encoding]::UTF8.GetString([Convert]::FromBase64String('%s')))" % __import__('base64').b64encode(b.encode()).decode()])
    check('PC to phone', until(lambda: tell('copied', b, who='iphone') == 'yes', 8))
    old = 'Setu test %d, older call' % time.time()
    time.sleep(12)                                             # iOS gives such a copy only the time that the last one has left
    tell('copy-old', old, who='iphone')
    check('a copy by an older call reaches the PC (it was given %s s)' % tell('life', who='iphone'), until(lambda: clip() == old, 8))
    tell('copy-short', 'Setu test, a password', who='iphone')
    time.sleep(4)
    check('what is there for %s s only stays on the phone' % tell('life', who='iphone'), clip() == old)
    if phone('ls %s/mudra_test 2>/dev/null' % LOGS, ok=True):
        commands('mudra', 'note com.adarsh.mudra.test | Bank | 739152 is your OTP for login', 'wait 1')
        check('a code that Mudra finds is in the clipboard of the PC', until(lambda: clip() == '739152', 8))
    print(log('setu')[-700:])
    print('LOOK: take a screenshot on the phone: a message comes up on the PC, the picture is in Pictures\\Setu.')


def remove(name):
    print(phone('dpkg -r com.adarsh.%s 2>&1' % name, seconds=120))
    if name in BOARD:
        respring()


def after():
    for name in BOARD:
        if phone('ls %s/%s_test 2>/dev/null' % (LOGS, name), ok=True):
            if name == 'mudra':
                print('made-up notifications out of the history:', 'forgotten: 1' in commands('mudra', 'forget com.adarsh.mudra.test'))
            phone('printf end > {0}/{1}_cmd.tmp && chown mobile:mobile {0}/{1}_cmd.tmp && mv {0}/{1}_cmd.tmp {0}/{1}_cmd.txt; rm -f {0}/{1}_test'.format(LOGS, name))
    time.sleep(3)
    pid, up = board()
    print('SpringBoard %d, up for %d min' % (pid, up / 60))
    print('tweaks that stand by after quick resprings:', ', '.join(aside()) or 'none')
    for name in ('pranad', 'vaidyad', 'setud'):
        print(name, tell('pid', name))
    print('crash reports of the last hour:', crashes(60) or 'none')
    ours = '/tmp/tell /tmp/LoopTest.dylib ' + ' '.join('%s/%s_cmd.%s' % (LOGS, name, end) for name in BOARD for end in ('txt', 'tmp'))
    phone('rm -f ' + ours)
    ours += ' ' + ' '.join('%s/%s' % (LOGS, f) for f in ('mudra_test', 'dwarpal_test', 'vaidya_test', 'prana_test', 'looptest_left'))
    print('test files left:', phone('ls %s 2>/dev/null' % ours, ok=True) or 'none')


if __name__ == '__main__':
    what = sys.argv[1:]
    if what in (['before'], ['after']):
        globals()[what[0]]()
    elif what == ['test', 'creep'] or len(what) == 2 and what[0] in ('install', 'remove', 'test') and what[1] in ('prana', 'mudra', 'vaidya', 'argala', 'dwarpal', 'setu'):
        (globals()['test_' + what[1]] if what[0] == 'test' else lambda: globals()[what[0]](what[1]))()
    else:
        sys.exit(__doc__)
    if failed:
        sys.exit('%d not as expected: %s' % (len(failed), '; '.join(failed)))
