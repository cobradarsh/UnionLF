#!/usr/bin/env python3
"""A pretend iPhone for phone.py, to play all its steps through before the real one is connected (Windows, with Git's dash).

    pretend.py [normal | full | held | high | low | unplugged | locked | noanswer | blind | aside | odd | cable | noreport]

File commands run for real in a folder of their own; the services, SpringBoard and the PC's clipboard are played, and time is
made up. Nothing here reaches the phone or the network. What counts is the end: how the phone is left, and "problems".

full, high, low, unplugged, locked: the battery or the phone is like that      noanswer: nobody answers Vaidya's alert
blind: Vaidya does nothing about the loop      aside: other tweaks stay out of the way after it
odd: Prana's service does not come back when it is killed      cable: the cable is pulled in the middle of Prana's test
noreport: no crash report is on the phone      held: iOS itself does not charge, 85 mA flow all the same          """
import base64
import importlib.util
import os
import re
import shlex
import shutil
import subprocess
import sys
import tempfile
import time as realtime
from pathlib import Path
from types import SimpleNamespace

HERE = Path(__file__).resolve().parent
REAL = subprocess.run
sys.stdout.reconfigure(encoding='utf-8')
GIT = next((Path(p) for p in ('C:/Program Files/Git', 'C:/Program Files (x86)/Git') if (Path(p) / 'usr/bin/dash.exe').exists()), None)
if not GIT:
    sys.exit('Git for Windows is needed: its dash runs the commands')
DASH = str(GIT / 'usr/bin/dash.exe')
SCENARIO = sys.argv[1] if len(sys.argv) > 1 else 'normal'
BASE = Path(tempfile.gettempdir()) / 'sapta-pretend' / SCENARIO
if BASE.exists():
    shutil.rmtree(BASE)
JB, OUT = BASE / 'jb', BASE / 'real'
for d in ('tmp', 'usr/lib/TweakInject', 'usr/libexec', 'Library/LaunchDaemons', 'var/lib/dpkg/info', 'var/mobile/Library/Vaidya', 'var/mobile/Library/Prana', 'var/mobile/Library/Mudra', 'var/mobile/Library/Argala'):
    (JB / d).mkdir(parents=True)
(OUT / 'var/mobile/Library/Logs/CrashReporter').mkdir(parents=True)
LOGS = OUT / 'var/mobile/Library/Logs'
STUBS = BASE / 'stubs'
STUBS.mkdir()
CALLS = BASE / 'calls'
msys = lambda p: '/' + str(p)[0].lower() + str(p)[2:].replace('\\', '/')
for s in ('chown', 'launchctl', 'sbreload', 'dpkg', 'dpkg-query', 'uicache', 'sysctl', 'df', 'uname'):
    (STUBS / s).write_text('#!/bin/sh\necho "%s $*" >> "%s"\n[ -e "%s/%s.out" ] && cat "%s/%s.out"\nexit 0\n' % (s, msys(CALLS), msys(STUBS), s, msys(STUBS), s), newline='\n')

commands, problems = [], []


class Clock:
    def __init__(self):
        self.now, self.todo = realtime.time(), []

    def time(self):
        return self.now

    def at(self, after, what):
        self.todo.append((self.now + after, what))

    def sleep(self, s):
        end = self.now + s
        while True:
            self.todo.sort(key=lambda e: e[0])
            if not self.todo or self.todo[0][0] > end:
                break
            when, what = self.todo.pop(0)
            self.now = max(self.now, when)
            what()
        self.now = end


clock = Clock()


def log(name, text):
    t = realtime.strftime('%Y-%m-%d %H:%M:%S', realtime.localtime(clock.now)) + '.%03d ' % (clock.now * 1000 % 1000)
    with open(LOGS / (name + '.log'), 'a', encoding='utf-8', newline='\n') as f:
        f.write(t + text + '\n')


class Phone:
    level = {'full': 98, 'held': 96, 'high': 88, 'low': 40}.get(SCENARIO, 67)
    plugged = SCENARIO != 'unplugged'
    locked = SCENARIO == 'locked'
    inhibit, since = False, 0.0
    cut, cut_since = False, 0.0                        # Prana holds the inflow off
    next_pid = 900
    prefs, installed, services, clip, pcclip = {}, {}, {}, '', ''
    board = (512, clock.now - 7200)
    pill, history, gate, gatefor, talked, calls = None, 0, 0, '', set(), {}
    bad, watching, setu = 0, None, False

    def pid(self):
        self.next_pid += 7
        return self.next_pid

    # ---- the battery
    def amps(self):
        if not self.plugged:
            return -350
        if self.cut and clock.now - self.cut_since > 20:
            return -260
        if SCENARIO == 'held':
            return 85
        if self.inhibit:
            return -5 if clock.now - self.since > 35 else 1400            # iOS reacts late
        return 1400 if clock.now - self.since > 20 else -5

    def pause(self, on):
        if on != self.inhibit:
            self.inhibit, self.since = on, clock.now
        log('Prana', 'told the battery to %s (0)' % ('rest' if on else 'charge'))

    def charging(self):
        return self.amps() > 100

    def read(self):
        return 'level %d %%  temperature 31.20 C  plugged %d  charging %d  current %d mA  voltage 4012 mV' % (self.level, self.plugged and not self.cut, self.charging(), self.amps())

    def creep(self):
        if 'pranad' not in self.services or not self.resting or not (LOGS / 'prana_test').exists():
            return
        self.cut, self.cut_since = not self.cut, clock.now
        log('Prana', '%d %%, the rest began at %d %%: %s' % (self.level, self.level - 3 if self.cut else self.level + 30, 'on battery until it is back' if self.cut else 'enough'))
        log('Prana', 'power from outside: ' + ('off (0)' if self.cut else 'on'))

    def prana_look(self):
        if 'pranad' not in self.services:
            return
        limit = int(self.prefs.get('com.adarsh.prana/limit', 80))
        if self.plugged and self.level >= limit and not self.resting:
            self.resting = True
            log('Prana', '%d %%, 31.2 °C, plugged in, charging: limit reached, rest' % self.level)
            self.pause(True)
        elif self.resting and self.level < limit - 5 + (5 if limit == 100 else 0):
            self.resting = False
            log('Prana', '%d %%, 31.2 °C, plugged in, not charging: charge' % self.level)
            self.pause(False)
        (JB / 'var/mobile/Library/Prana/status.plist').write_text('<plist><dict>\n<key>state</key>\n<string>Charging</string>\n</dict></plist>\n')
    resting = False

    def start(self, name):
        if name in self.services:
            return
        self.services[name] = (self.pid(), clock.now)
        if name == 'pranad':
            log('Prana', 'Prana 1.0.0 (pid %d)' % self.services[name][0])
            log('Prana', '%d %%, 31.2 °C, plugged in' % self.level)
            if self.inhibit:
                self.pause(False)
            self.resting = False
            self.prana_look()
        if name == 'vaidyad':
            log('Vaidya', 'Vaidya 1.0.0 (pid %d)' % self.services[name][0])
            log('Vaidya', 'SpringBoard is %d' % self.board[0])
            self.bad = 0
        if name == 'setud':
            log('Setu', 'Setu 1.0.0 (pid %d)' % self.services[name][0])
            log('Setu', 'waiting on port 47815, cable and Wi-Fi')
            if self.setu:
                clock.at(3, lambda: log('Setu', 'connected'))

    def stop(self, name, again=None):
        self.services.pop(name, None)
        if name == 'pranad':
            self.cut = False                            # powerd gives the power back when the process is gone
        if again is not None:
            clock.at(again, lambda: self.start(name))

    # ---- SpringBoard
    def board_dies(self, how):
        pid, since = self.board
        lived = clock.now - since
        self.board = (0, 0)
        if 'vaidyad' in self.services:
            if how == 'reload':
                log('Vaidya', 'SpringBoard lived %.0f s: it was stopped (signal 15)' % lived)
            elif lived < 180:
                self.bad += 1
                log('Vaidya', 'SpringBoard lived %.0f s: it was killed (counts because of the test marker)' % lived)
                log('Vaidya', 'bad starts in a row: %d' % self.bad)
                if self.bad == 3 and SCENARIO != 'blind':
                    if SCENARIO != 'aside':
                        for t in ('Mudra', 'Dwarpal', 'Chakra'):
                            f = LOGS / (t + '.boot')
                            if f.exists() and int(f.read_text()) >= 3:
                                f.write_text('2\n')
                    log('Vaidya', 'turned off LoopTest (loose file), changed 28 Dec, 09:10: LoopTest')
                    for e in ('dylib', 'plist'):
                        p = JB / 'usr/lib/TweakInject' / ('LoopTest.' + e)
                        p.rename(str(p) + '.vaidya')
                    log('Vaidya', 'the next SpringBoard comes: without it')
                    clock.at(20, self.alert)
        clock.at(2, self.board_comes)

    def alert(self):
        if SCENARIO != 'noanswer':
            clock.at(12, lambda: log('Vaidya', 'alert answered: 0, 0'))

    def board_comes(self):
        self.board = (self.pid(), clock.now)
        pid = self.board[0]
        if 'vaidyad' in self.services:
            log('Vaidya', 'SpringBoard is %d' % pid)
        for t in ('Mudra', 'Dwarpal'):
            if t.lower() not in self.installed:
                continue
            boot = LOGS / (t + '.boot')
            n = int(boot.read_text()) if boot.exists() else 0
            boot.write_text('%d\n' % (n + 1))
            if n + 1 > 3 or (SCENARIO == 'aside' and self.bad == 3):
                boot.write_text('3\n')
                log(t, 'standing by: SpringBoard stopped right after the last starts. A changed setting starts it again, and so do two good minutes')
                clock.at(125, lambda b=boot, p=pid: self.board[0] == p and b.unlink(missing_ok=True))
                continue
            log(t, t + ' 1.0.0 (pid %d)' % pid)
            log(t, 'notifications: watching' if t == 'Mudra' else 'calls: watching; notifications: watching')
            if (LOGS / (t.lower() + '_test')).exists():
                log(t, 'test commands on')
            if t == 'Dwarpal':
                clock.at(15, lambda: log('Dwarpal', 'contacts: can be read, 91 ms'))
            clock.at(20, lambda b=boot, p=pid: self.board[0] == p and b.unlink(missing_ok=True))
        left = LOGS / 'looptest_left'
        if (JB / 'usr/lib/TweakInject/LoopTest.dylib').exists() and left.exists() and left.read_text()[:1] in '1234':
            left.write_text(str(int(left.read_text()[0]) - 1))
            clock.at(5, lambda p=pid: self.board[0] == p and self.board_dies('kill'))

    # ---- commands for Mudra and Dwarpal
    def look_for_commands(self):
        for t in ('Mudra', 'Dwarpal'):
            f = LOGS / (t.lower() + '_cmd.txt')
            if f.exists() and t.lower() in self.installed and (LOGS / (t.lower() + '_test')).exists():
                lines = f.read_text(encoding='utf-8').splitlines()
                f.unlink()
                wait = 0.4
                for l in lines:
                    clock.at(wait, lambda l=l, t=t: self.command(t, l))
                    wait += float(l.split()[1]) if l.startswith('wait') else 1.7 if l.startswith('call') else 1 if l.startswith(('flush', 'forget')) else 0.3

    def command(self, t, line):
        w = line.split()
        say = lambda x: log(t, x)
        if w[0] == 'mark':
            say('mark: ' + w[1])
        elif w[0] == 'wait':
            pass
        elif w[0] == 'locked':
            say('locked: %d' % self.locked)
        elif w[0] == 'note':
            app, title, body = [x.strip() for x in line[5:].split('|')]
            self.history += 1
            m = re.search(r'\b(\d{6}) is your OTP', body)
            if t == 'Mudra' and m:
                say('a code of 6 characters from ' + app)
                self.pill = m.group(1)
                clock.at(0.5, lambda: say('pill shown'))
                clock.at(4, lambda: say('keyboard bar: 1 valid codes in iOS'))
                if self.setu and 'setud' in self.services:
                    log('Setu', 'code to the PC, 35 bytes')
                    self.pcclip = m.group(1)
            if t == 'Dwarpal' and 'on its way' in body:
                self.gate, self.gatefor = clock.now + 3600, 'Swiggy'
                say('open until %s (a notification from %s)' % (self.hm(), app))
        elif w[0] == 'tap':
            if self.pill:
                say('copied')
                self.clip = self.pill
            say('tap: ' + ('yes' if self.pill else 'nothing to tap'))
        elif w[0] == 'flush':
            (JB / 'var/mobile/Library/Mudra/status.plist').write_text('<plist><dict>\n\t<key>kept</key>\n\t<string>%d</string>\n</dict></plist>\n' % self.history)
            say('flushed')
        elif w[0] == 'forget' and t == 'Mudra':
            say('forgotten: 1')
        elif w[0] == 'forget':
            self.talked.discard(w[1])
        elif w[0] == 'state':
            say('open until %s, for %s' % (self.hm(), self.gatefor))
        elif w[0] == 'close':
            self.gate, self.gatefor = 0, ''
        elif w[0] == 'talk':
            self.talked.add(w[1])
            say('talked to a caller for more than half a minute: may ring from now on (1 such callers)')
        elif w[0] == 'call' and w[2] == 'dialled':
            self.gate, self.gatefor = clock.now + 86400, 'an emergency call'
            say('open for a day: a call for help was made')
        elif w[0] == 'call':
            before = self.calls.get(w[1])
            self.calls[w[1]] = clock.now
            why = ('a known caller' if w[2] == 'known' else 'the gate is open (%s)' % self.gatefor if self.gate > clock.now else None if w[1] == 'hidden'
                   else 'you talked to this number before' if w[1] in self.talked else 'the second call in three minutes' if before and clock.now - before < 180 else None)
            say('rings: ' + why if why else 'silenced: %s, 3 ms' % ('a hidden number' if w[1] == 'hidden' else 'an unknown number'))
            clock.at(1.5, lambda: say('made-up call: ' + ('rings' if why else 'silent')))
        else:
            problems.append('unknown command for %s: %s' % (t, line))

    def hm(self):
        return realtime.strftime('%H:%M', realtime.localtime(self.gate)) if self.gate else '05:30'


p = Phone()


def answer(code, out='', err=''):
    return SimpleNamespace(returncode=code, stdout=out.encode(), stderr=err.encode())


def unquoted_star(command):
    q, i = None, 0
    while i < len(command):
        c = command[i]
        if q:
            if c == '\\' and q == '"':
                i += 1
            elif c == q:
                q = None
        elif c == '\\':
            i += 1
        elif c in '\'"':
            q = c
        elif c in '*?[' and command[max(0, i - 1):i + 1] != '$?':
            return True
        i += 1
    return False


def tell(words, who):
    what = words[1]
    if not (JB / 'tmp/tell').exists():
        return answer(127, '', 'zsh: no such file or directory: /tmp/tell')
    if what == 'pid':
        pid, since = p.board if words[2] == 'SpringBoard' else (321, clock.now - 9000) if words[2] == 'appstored' else p.services.get(words[2], (0, 0))
        return answer(0, '%d %.0f\n' % (pid, clock.now - since if pid else 0))
    if what == 'pref':
        if who != 'iphone':
            problems.append('a setting was written as root: ' + ' '.join(words))
        key = words[2] + '/' + words[3]
        if len(words) == 4:
            return answer(0, ('1' if SCENARIO == 'aside' and words[3] == 'allowContactsOnly' else p.prefs.get(key, '(not set)')) + '\n')
        if words[4] == 'null':
            clock.at(10, lambda: p.prefs.pop(key, None))    # that long it stays in the file
        else:
            p.prefs[key] = words[4]
        return answer(0, words[4] + '\n')
    if what == 'post':
        if words[2] == 'com.adarsh.prana/prefs':
            clock.at(0.7, p.prana_look)
        elif words[2] == 'com.adarsh.prana/creep':
            clock.at(0.2, p.creep)
        elif words[2] == 'com.adarsh.argala/look':
            pass
        elif words[2] == 'com.adarsh.dwarpal/open':
            p.gate, p.gatefor = clock.now + 3600, 'by hand'
        else:
            problems.append('an unknown notification: ' + words[2])
        return answer(0)
    if what == 'state':
        locks = len(list((JB / 'var/mobile/Library/Argala').glob('lock-*')))
        return answer(0, '%016x\n' % ((1 << 63 | (120 - locks) << 32 | locks) if 'argala' in p.installed else 0))
    if what == 'copy':
        p.clip, p.short = words[2], False
        if p.setu and 'setud' in p.services:
            log('Setu', 'text to the PC, %d bytes' % len(words[2].encode()))
            clock.at(0.6, lambda: setattr(p, 'pcclip', words[2]))
        return answer(0)
    if what in ('copy-old', 'copy-short'):                     # an older call hands on the time of the copy before; a short one is not for the PC
        p.short = what == 'copy-short' or getattr(p, 'short', False)
        p.clip = words[2]
        if not p.short and p.setu and 'setud' in p.services:
            clock.at(0.6, lambda: setattr(p, 'pcclip', words[2]))
        return answer(0)
    if what == 'life':
        return answer(0, '600\n' if getattr(p, 'short', False) else '3588\n')
    if what == 'copied':
        return answer(0, 'yes\n' if p.clip == words[2] else 'no\n')
    return answer(2, '', 'tell post|state|pid|pref|copy|copied …')


def ssh(args, data):
    who, command = args[-2], args[-1]
    commands.append(command)
    if SCENARIO == 'cable' and 'vaidyad' not in p.services and p.prefs.get('com.adarsh.prana/limit') == '62':
        p.gone = clock.now + 100
    if clock.now < getattr(p, 'gone', 0):
        return answer(255, '', 'usbmux-proxy: iPhone is not connected over USB')
    clock.sleep(0.15)
    if unquoted_star(command):
        problems.append('a star outside of quotes (zsh gives up): ' + command)
    line = BASE / 'line.sh'
    line.write_text(command + '\n', encoding='utf-8', newline='\n')
    syntax = REAL([DASH, '-n', msys(line)], capture_output=True)
    if syntax.returncode:
        problems.append('no valid command: %s: %s' % (command, syntax.stderr.decode()))
    if command.startswith('/tmp/tell '):
        return tell(shlex.split(command), who)
    if command == '/usr/libexec/pranad release':
        p.pause(False)
        return answer(0)
    if command == '/usr/libexec/pranad read':
        return answer(0, p.read() + '\n')
    m = re.fullmatch(r'/usr/libexec/pranad try (\d+)', command)
    if m:
        out = ['before: charging %d, %d mA' % (p.charging(), p.amps())]
        p.pause(True)
        for t in range(10, min(150, int(m.group(1))) + 1, 10):
            clock.sleep(10)
            out.append('%3d s: charging %d, %d mA, plugged 1' % (t, p.charging(), p.amps()))
        p.pause(False)
        clock.sleep(5)
        out.append('let go: charging %d, %d mA' % (p.charging(), p.amps()))
        return answer(0, '\n'.join(out) + '\n')
    if 'pranad try 60' in command:                      # started and killed after 25 seconds: nobody lets go
        p.pause(True)
        clock.sleep(25)
        if SCENARIO == 'odd':
            p.stop('pranad')                            # and the service is not there any more either
        return answer(137 if SCENARIO == 'odd' else 0)
    m = re.fullmatch(r'kill -9 (\d+)', command)
    if m:
        name = next((n for n, s in p.services.items() if s[0] == int(m.group(1))), None)
        if not name:
            problems.append('a foreign process was killed: ' + command)
            return answer(1)
        p.stop(name, 10)
        return answer(0)
    if command.startswith('/usr/libexec/vaidyad list'):
        return answer(0, '27 Dec, 21:10  Some Tweak                   \n')
    if command.startswith('sbreload'):
        p.board_dies('reload')
        clock.sleep(1)
        return answer(0)
    # everything else is done by a real shell in the made-up folders
    (STUBS / 'dpkg-query.out').write_text(('preferenceloader 2.2.6' if 'preferenceloader' in command else 'ellekit 1.2-3' if ' ellekit' in command else '\n'.join('com.adarsh.%s 1.0.0' % n for n in p.installed)) + '\n', newline='\n')
    (STUBS / 'uicache.out').write_text('com.adarsh.smriti : /private/preboot/jb/Applications/Smriti.app\n', newline='\n')
    (STUBS / 'sysctl.out').write_text('{ sec = 1798400000, usec = 0 } Sun Dec 27 23:51:20 2026\n', newline='\n')
    (STUBS / 'df.out').write_text('Filesystem Size Used Avail Capacity\n/dev/disk1s2 119Gi 81Gi 38Gi 69%\n', newline='\n')
    (STUBS / 'uname.out').write_text('iPhone15,3\n', newline='\n')
    m = re.search(r'dpkg -([ir]) \S*?(?:/tmp/|com\.adarsh\.)(\w+)', command)
    (STUBS / 'dpkg.out').write_text('Status: install ok installed\n' if 'dpkg -s' in command else '??5??????   /usr/libexec/pranad\n??5??????   /Library/LaunchDaemons/com.adarsh.prana.plist\n' if '--verify' in command
                                    else 'Setting up com.adarsh.%s (1.0.0) ...\n' % m.group(2) if m else '', newline='\n')
    CALLS.write_text('')
    mapped = re.sub(r'(?<![\w/.])/(?:rootfs/(?=var|private)|(?=(?:var|usr|Library|tmp)/))', lambda x: msys(OUT if 'rootfs' in x.group(0) else JB) + '/', command)
    env = dict(os.environ, PATH=str(STUBS) + ';' + str(GIT / 'usr/bin'))
    line.write_text('PATH=%s:/usr/bin:/bin\n%s\n' % (msys(STUBS), mapped), encoding='utf-8', newline='\n')
    r = REAL([DASH, msys(line)], input=data, capture_output=True, env=env, timeout=30)
    for call in CALLS.read_text(encoding='utf-8').splitlines():
        w = call.split()
        if w[0] == 'launchctl':
            name = {'prana': 'pranad', 'vaidya': 'vaidyad', 'setu': 'setud'}[w[2].split('.')[2]]
            if w[1] == 'unload':
                p.stop(name)
            else:
                p.start(name)
        elif w[0] == 'dpkg' and w[1] == '-i':
            name = m.group(2)
            p.installed[name] = clock.now
            clock.sleep(3)
            if name in ('prana', 'vaidya', 'setu'):
                p.start({'prana': 'pranad', 'vaidya': 'vaidyad', 'setu': 'setud'}[name])
        elif w[0] == 'dpkg' and w[1] == '-r':
            p.installed.pop(m.group(2), None)
    p.look_for_commands()
    return SimpleNamespace(returncode=r.returncode, stdout=r.stdout.replace(msys(JB).encode(), b'').replace(msys(OUT).encode(), b'/rootfs'), stderr=r.stderr)


def run(args, input=None, capture_output=True, timeout=None, **k):
    before = clock.now
    if args[0] == 'ssh':
        r = ssh(args, input)
        if timeout and clock.now - before > timeout:
            raise subprocess.TimeoutExpired(args, timeout)
        return r
    if args[0] == 'powershell':
        clock.sleep(0.4)
        if 'Get-Clipboard' in args[-1]:
            return answer(0, p.pcclip + '\r\n')
        m = re.search(r"FromBase64String\('([^']+)'\)", args[-1])
        text = base64.b64decode(m.group(1)).decode()
        p.pcclip = text
        clock.at(0.6, lambda: setattr(p, 'clip', text))
        return answer(0)
    raise SystemExit('unexpected program: %s' % args)


spec = importlib.util.spec_from_file_location('phonescript', HERE / 'phone.py')
script = importlib.util.module_from_spec(spec)
spec.loader.exec_module(script)
script.subprocess = SimpleNamespace(run=run, TimeoutExpired=subprocess.TimeoutExpired)
script.time = SimpleNamespace(time=clock.time, sleep=clock.sleep)
(OUT / 'var/mobile/Library/Logs/CrashReporter/panic-full-2026-12-27-234846.0002.ips').write_text('x')
os.utime(OUT / 'var/mobile/Library/Logs/CrashReporter/panic-full-2026-12-27-234846.0002.ips', (realtime.time() - 36000,) * 2)
if SCENARIO != 'noreport':
    r = OUT / 'var/mobile/Library/Logs/CrashReporter/SpringBoard-2026-12-23-101010.ips'
    r.write_text('{"app_name":"SpringBoard"}\n{\n  "incident" : "x",\n  "pid" : 3423,\n  "parentPid" : 1\n}\n', newline='\n')
    os.utime(r, (realtime.time() - 400000,) * 2)


def step(title, what):
    t = clock.now
    print('\n######## %s' % title, flush=True)
    try:
        what()
    except SystemExit as e:
        print('ENDED: %s' % e)
    print('-------- %.0f s of the phone\'s time' % (clock.now - t))


step('before', script.before)
for n in ('prana', 'vaidya', 'mudra', 'dwarpal', 'argala', 'setu'):
    step('install ' + n, lambda: script.install(n))
    if n == 'setu':
        step('test setu without the PC', script.test_setu)
        p.setu = True
        log('Setu', 'connected')
    if n != 'vaidya':
        step('test ' + n, getattr(script, 'test_' + n))
    if n == 'prana':
        step('test creep', script.test_creep)
step('test vaidya', script.test_vaidya)
step('after', script.after)
print('\n================ how the phone is left')
print('settings left over:', p.prefs or 'none')
print('charging is held back:', p.inhibit, '| at', p.level, '%')
print('LoopTest files:', [f.name for f in (JB / 'usr/lib/TweakInject').iterdir()] or 'none')
print('in /tmp:', [f.name for f in (JB / 'tmp').iterdir()] or 'none')
print('in the log folder:', sorted(f.name for f in LOGS.iterdir()))
print('numbers remembered:', p.talked or 'none', '| gate:', p.gatefor or 'closed')
print('locks:', [f.name for f in (JB / 'var/mobile/Library/Argala').iterdir()] or 'none')
print('commands sent:', len(commands))
print('failed checks:', script.failed or 'none')
print('problems:', *(problems or ['none']), sep='\n  ')
