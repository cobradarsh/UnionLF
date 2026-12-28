#!/usr/bin/env python3
"""The Windows program against a phone made of Python (with Apple's driver in front of it, as on a cable).

  test_setu_pc.py <Setu.exe> <folder>

It runs in a window station of its own, so the clipboard of whoever uses this PC is not touched, and nothing appears on
the screen. (The window station is also why the messages next to the clock cannot be checked here.)
"""
import ctypes
import ctypes.wintypes as w
import json
import os
import plistlib
import re
import socket
import struct
import subprocess
import sys
import threading
import time
import zlib
from pathlib import Path

ME = Path(__file__).resolve()
sys.path.insert(0, str(ME.parent))
from setu_peer import CODE, HELLO, IMAGE, PING, PONG, SHOT, TEXT, Line, mac

u32, k32, c32 = (ctypes.WinDLL(n, use_last_error=True) for n in ('user32', 'kernel32', 'crypt32'))


# ---------------------------------------------------------------- a room of its own
def in_own_station(exe, folder):
    u32.CreateWindowStationW.restype = u32.CreateDesktopW.restype = u32.GetProcessWindowStation.restype = w.HANDLE
    u32.SetProcessWindowStation.argtypes = [w.HANDLE]
    old = u32.GetProcessWindowStation()
    station = u32.CreateWindowStationW(None, 0, 0x37F | 0xF0000, None)       # only administrators may choose its name
    assert station, ctypes.WinError(ctypes.get_last_error())
    name = ctypes.create_unicode_buffer(200)
    u32.GetUserObjectInformationW.argtypes = [w.HANDLE, ctypes.c_int, ctypes.c_void_p, w.DWORD, ctypes.c_void_p]
    assert u32.GetUserObjectInformationW(station, 2, name, 400, None)
    name = name.value
    assert u32.SetProcessWindowStation(station)
    desk = u32.CreateDesktopW('Default', None, None, 0, 0x1FF | 0xF0000, None)
    assert desk, ctypes.WinError(ctypes.get_last_error())
    u32.SetProcessWindowStation(old)

    class Startup(ctypes.Structure):
        _fields_ = [('cb', w.DWORD), ('r', w.LPWSTR), ('desktop', w.LPWSTR), ('title', w.LPWSTR)] + [(n, w.DWORD) for n in 'x y cx cy ccx ccy fill flags'.split()] + \
                   [('show', w.WORD), ('cb2', w.WORD), ('r2', ctypes.c_void_p), ('i', w.HANDLE), ('o', w.HANDLE), ('e', w.HANDLE)]

    class Proc(ctypes.Structure):
        _fields_ = [('process', w.HANDLE), ('thread', w.HANDLE), ('pid', w.DWORD), ('tid', w.DWORD)]
    log = folder / 'inside.txt'
    si, pi = Startup(), Proc()
    si.cb, si.desktop = ctypes.sizeof(si), name + '\\Default'
    line = subprocess.list2cmdline([sys.executable, str(ME), str(exe), str(folder), '--inside', str(log)])
    k32.CreateProcessW.argtypes = [w.LPCWSTR, w.LPWSTR, ctypes.c_void_p, ctypes.c_void_p, w.BOOL, w.DWORD, ctypes.c_void_p, w.LPCWSTR, ctypes.c_void_p, ctypes.c_void_p]
    assert k32.CreateProcessW(None, ctypes.create_unicode_buffer(line), None, None, False, 0x08000000, None, None, ctypes.byref(si), ctypes.byref(pi)), ctypes.WinError(ctypes.get_last_error())
    k32.WaitForSingleObject.argtypes = [w.HANDLE, w.DWORD]
    done = k32.WaitForSingleObject(pi.process, 150000) == 0
    code = w.DWORD(99)
    k32.GetExitCodeProcess.argtypes = [w.HANDLE, ctypes.c_void_p]
    k32.GetExitCodeProcess(pi.process, ctypes.byref(code))
    print(log.read_text(encoding='utf-8') if log.exists() else 'nothing was written')
    if not done:
        print('took too long')
        k32.TerminateProcess.argtypes = [w.HANDLE, w.UINT]
        k32.TerminateProcess(pi.process, 1)
        return 1
    return code.value


# ---------------------------------------------------------------- the clipboard of this room
for f, res, args in ((u32.SetClipboardData, w.HANDLE, [w.UINT, w.HANDLE]), (u32.GetClipboardData, w.HANDLE, [w.UINT]), (u32.OpenClipboard, w.BOOL, [w.HWND]), (u32.RegisterClipboardFormatW, w.UINT, [w.LPCWSTR]),
                     (k32.GlobalAlloc, w.HANDLE, [w.UINT, ctypes.c_size_t]), (k32.GlobalLock, ctypes.c_void_p, [w.HANDLE]), (k32.GlobalUnlock, w.BOOL, [w.HANDLE]), (k32.GlobalSize, ctypes.c_size_t, [w.HANDLE]),
                     (u32.IsClipboardFormatAvailable, w.BOOL, [w.UINT]), (u32.CreateWindowExW, w.HWND, [w.DWORD, w.LPCWSTR, w.LPCWSTR, w.DWORD] + [ctypes.c_int] * 4 + [w.HWND, w.HMENU, w.HINSTANCE, ctypes.c_void_p])):
    f.restype, f.argtypes = res, args
UNICODE, DIB = 13, 8
window = None


def owner():
    """the window of the program in which the user copies; it answers when another program takes the clipboard over"""
    global window
    window = u32.CreateWindowExW(0, 'STATIC', 'test', 0, 0, 0, 0, 0, None, None, None, None)
    message = w.MSG()
    while u32.GetMessageW(ctypes.byref(message), None, 0, 0) > 0:
        u32.DispatchMessageW(ctypes.byref(message))


def fmt(name):
    return name if isinstance(name, int) else u32.RegisterClipboardFormatW(name)


def opened():
    for _ in range(60):
        if u32.OpenClipboard(window):
            return
        time.sleep(0.05)
    raise OSError('the clipboard stays in use')


def copy(**what):
    """like a program in which the user copies; names with _ stand for spaces"""
    opened()
    u32.EmptyClipboard()
    for name, data in what.items():
        name = {'text': UNICODE, 'dib': DIB}.get(name, name.replace('_', ' '))
        if name == UNICODE:
            data = (data + '\0').encode('utf-16-le')
        h = k32.GlobalAlloc(0x42, max(1, len(data)))
        ctypes.memmove(k32.GlobalLock(h), data, len(data))
        k32.GlobalUnlock(h)
        assert u32.SetClipboardData(fmt(name), h)
    u32.CloseClipboard()


def paste(name=UNICODE):
    opened()
    try:
        h = u32.GetClipboardData(fmt(name))
        if not h:
            return None
        p = k32.GlobalLock(h)
        data = ctypes.string_at(p, k32.GlobalSize(h))
        k32.GlobalUnlock(h)
        return data.decode('utf-16-le').split('\0')[0] if name == UNICODE else data
    finally:
        u32.CloseClipboard()


def until(test, seconds=6):
    end = time.time() + seconds
    while time.time() < end:
        v = test()
        if v:
            return v
        time.sleep(0.05)


# ---------------------------------------------------------------- the phone and Apple's driver
class Phone:
    def __init__(self, key, port):
        self.key, self.lines, self.refused, self.asked = key, [], 0, []
        self.there, self.cable = True, True
        self.driver = socket.create_server(('127.0.0.1', 0))
        self.setu = socket.create_server(('0.0.0.0', port))
        self.port = port
        self.finder = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        self.finder.bind(('0.0.0.0', port))
        for f in (self.serve_driver, self.serve_wifi, self.serve_finder):
            threading.Thread(target=f, daemon=True).start()

    def greet(self, s, how):
        try:
            line = Line.answer(s, self.key)
            line.how = how
            self.lines.append(line)
        except (ConnectionError, AssertionError, OSError):
            self.refused += 1
            s.close()

    def serve_wifi(self):
        while True:
            s, _ = self.setu.accept()
            s.settimeout(8)
            threading.Thread(target=self.greet, args=(s, 'wifi'), daemon=True).start()

    def serve_finder(self):
        while True:
            q, a = self.finder.recvfrom(200)
            if q[:5] == b'SETUQ' and len(q) == 53 and q[21:] == mac(self.key, b'find', q[5:21]):
                self.finder.sendto(b'SETUA' + bytes(32), a)      # a liar first
                self.finder.sendto(b'SETUA' + mac(self.key, b'here', q[5:21]), a)

    def serve_driver(self):
        while True:
            s, _ = self.driver.accept()
            threading.Thread(target=self.driver_talk, args=(s,), daemon=True).start()

    def driver_talk(self, s):
        s.settimeout(8)
        try:
            n = struct.unpack('<IIII', Line.take(s, 16))
            d = plistlib.loads(Line.take(s, n[0] - 16))

            def say(x):
                b = plistlib.dumps(x)
                s.sendall(struct.pack('<IIII', 16 + len(b), 1, 8, n[3]) + b)
            self.asked.append(d['MessageType'])
            if d['MessageType'] == 'ListDevices':
                one = lambda i, kind: {'DeviceID': i, 'MessageType': 'Attached', 'Properties': {'ConnectionType': kind, 'DeviceID': i, 'SerialNumber': 'X', 'ProductID': 4776}}
                say({'DeviceList': [one(3, 'Network'), one(4, 'USB'), one(9, 'USB')] if self.cable else []})
                s.close()
            elif d['DeviceID'] == 9 and socket.ntohs(d['PortNumber']) == self.port and self.there:
                say({'MessageType': 'Result', 'Number': 0})
                self.greet(s, 'cable')
            else:
                say({'MessageType': 'Result', 'Number': 3})
                s.close()
        except (ConnectionError, OSError):
            s.close()


def protect(data):
    class Blob(ctypes.Structure):
        _fields_ = [('n', w.DWORD), ('p', ctypes.c_void_p)]
    buf = ctypes.create_string_buffer(data, len(data))
    a, b = Blob(len(data), ctypes.cast(buf, ctypes.c_void_p)), Blob()
    assert c32.CryptProtectData(ctypes.byref(a), None, None, None, None, 0, ctypes.byref(b))
    return ctypes.string_at(b.p, b.n)


def png(wide, high):
    def part(kind, data):
        return struct.pack('>I', len(data)) + kind + data + struct.pack('>I', zlib.crc32(kind + data))
    row = b'\0' + bytes(range(256)) * (wide * 3 // 256 + 1)
    return b'\x89PNG\r\n\x1a\n' + part(b'IHDR', struct.pack('>IIBBBBB', wide, high, 8, 2, 0, 0, 0)) + part(b'IDAT', zlib.compress(row[:1 + wide * 3] * high)) + part(b'IEND', b'')


def lying_jpeg(folder, wide, high):
    """a photo as an iPhone takes it upright: the picture lies on its side, and field 0x0112 says to turn it"""
    file = folder / 'photo.jpg'
    subprocess.run(['powershell', '-NoProfile', '-Command', "Add-Type -AssemblyName System.Drawing; $b = New-Object Drawing.Bitmap %d, %d; $b.Save('%s', [Drawing.Imaging.ImageFormat]::Jpeg)" % (wide, high, file)], check=True)
    plain = file.read_bytes()
    file.unlink()
    note = b'Exif\0\0MM\0\x2a\0\0\0\x08' + struct.pack('>HHHIHHI', 1, 0x0112, 3, 1, 6, 0, 0)
    return plain[:2] + b'\xff\xe1' + struct.pack('>H', len(note) + 2) + note + plain[2:]


def dib(wide, high):
    return struct.pack('<IiiHHIIiiII', 40, wide, high, 1, 32, 0, wide * high * 4, 0, 0, 0, 0) + b'\x20\x40\x80\xff' * (wide * high)


def inside(exe, folder):
    global window
    failed = []

    def check(what, ok):
        print(('PASS  ' if ok else 'FAIL  ') + what, flush=True)
        if not ok:
            failed.append(what)

    threading.Thread(target=owner, daemon=True).start()
    until(lambda: window)
    key, shots, home = os.urandom(32), folder / 'shots', folder / 'home'
    home.mkdir()
    phone = Phone(key, 47000 + os.getpid() % 800)
    (home / 'key.bin').write_bytes(protect(key))
    (home / 'setu.ini').write_text('port=%d\ndoor=%d\nfolder=%s\nwifi=0\n' % (phone.port, phone.driver.getsockname()[1], shots))
    copy(text='copied before Setu started')
    program = subprocess.Popen([str(exe), '--folder', str(home)])
    try:
        check('it connects over the cable, past other devices', until(lambda: phone.lines, 15) and phone.lines[0].how == 'cable')
        line = phone.lines[0]
        kind, data = line.receive()
        check('it says its name', kind == HELLO and json.loads(data) == {'name': os.environ['COMPUTERNAME']})

        def comes(seconds=4, confirm=True):
            try:
                while True:
                    kind, data = line.receive(seconds)
                    if kind != PING:
                        return kind, data
                    if confirm:                                # it asks after each copy whether that got here
                        line.send(PONG, data)
            except socket.timeout:
                return None

        def back(n, seconds=20, **said):
            """waits for connection number n; returns what the PC says first and answers like the phone"""
            nonlocal line
            if not until(lambda: len(phone.lines) >= n, seconds):
                raise RuntimeError('it did not come back')
            line = phone.lines[n - 1]
            kind, data = line.receive()
            assert kind == HELLO, kind
            line.send(HELLO, json.dumps(said).encode())
            return json.loads(data)
        copy(text='before the hello')
        check('nothing is sent before the phone said hello', comes(1.2) is None)
        line.send(HELLO, b'{"copied": 0}')
        check('something newer was copied on the phone: the PC keeps its own', comes(1.2) is None)
        line.send(PING, b'abcd')
        check('it answers a ping, with the same content', comes() == (PONG, b'abcd'))
        copy(text='from the PC: नमस्ते ✓')
        check('text to the phone', comes() == (TEXT, 'from the PC: नमस्ते ✓'.encode()))
        copy(text='hunter2', ExcludeClipboardContentFromMonitorProcessing=b'\1')
        copy(text='hunter3', CanIncludeInClipboardHistory=bytes(4))
        copy(text='hunter4', CanUploadToCloudClipboard=bytes(4))
        copy(text='hunter5', Clipboard_Viewer_Ignore=b'\1')
        check('what a password manager marks stays here', comes(1.5) is None)
        copy(text='open to all', CanIncludeInClipboardHistory=b'\1\0\0\0')
        check('a mark that allows it is no obstacle', comes() == (TEXT, b'open to all'))
        copy(dib=dib(64, 40))
        kind, data = comes() or (0, b'')
        check('a picture to the phone, as PNG', kind == IMAGE and data[:8] == b'\x89PNG\r\n\x1a\n' and struct.unpack('>II', data[16:24]) == (64, 40))
        one = png(300, 200)
        copy(dib=dib(300, 200), PNG=one)
        check('a PNG goes as it is', comes() == (IMAGE, one))
        copy(HDROP=b'x')
        check('files are left out', comes(1) is None)

        line.send(TEXT, 'from the phone €'.encode())
        check('text from the phone', until(lambda: paste() == 'from the phone €'))
        check('and it does not go back', comes(1.2) is None)
        shot = png(1290, 2796)
        line.send(IMAGE, shot)
        check('a picture from the phone', until(lambda: paste('PNG') and paste('PNG')[:len(shot)] == shot) and u32.IsClipboardFormatAvailable(2) and u32.IsClipboardFormatAvailable(DIB))
        check('and it does not go back either', comes(1.2) is None)
        line.send(IMAGE, lying_jpeg(folder, 64, 40))
        check('a photo that lies on its side is turned upright', until(lambda: struct.unpack('<ii', (paste(DIB) or bytes(12))[4:12]) == (40, 64)))

        copy(text='mine')
        comes()
        name = b'iPhone 2026-12-28 09.10.11.png'
        for n in (name, name, b'..\\..\\evil.exe', b'../up/C:\\x\0.png', '../..'.encode()):
            line.send(SHOT, struct.pack('>H', len(n)) + n + shot)
        until(lambda: shots.exists() and len(list(shots.iterdir())) == 5)
        time.sleep(0.4)
        names = sorted(p.name for p in shots.iterdir())
        check('screenshots are saved, none over another, none elsewhere: ' + ', '.join(names),
              len(names) == 5 and names[-2:] == ['iPhone 2026-12-28 09.10.11 2.png', 'iPhone 2026-12-28 09.10.11.png'] and all(n.endswith('.png') for n in names) and (shots / names[-1]).read_bytes() == shot
              and sorted(p.name for p in folder.iterdir()) == ['home', 'inside.txt', 'shots'])
        check('the clipboard is left alone by them', paste() == 'mine')
        line.send(SHOT, b'\0\5abcde' + b'MZ' + bytes(100))
        line.send(IMAGE, b'\x89PNG broken')
        line.send(99, b'?')
        line.send(CODE, b'{"code": "<script>"}')
        line.send(CODE, json.dumps({'code': '482913', 'from': 'WhatsApp'}).encode())
        check('a code is in the clipboard', until(lambda: paste() == '482913'))
        check('and kept out of the history and the cloud', paste('CanIncludeInClipboardHistory')[:4] == bytes(4) and paste('CanUploadToCloudClipboard')[:4] == bytes(4) and paste('ExcludeClipboardContentFromMonitorProcessing') is not None)
        check('it is not sent back', comes(1.2) is None)
        check('broken messages did not end the program', program.poll() is None and len(list(shots.iterdir())) == 5)

        copy(text='x' * 900000)
        check('900,000 letters', comes() == (TEXT, b'x' * 900000))
        comes(1)                                               # its question whether they got here
        line.close()
        said = back(2)
        check('it comes back after a break, with its name', said['name'] == os.environ['COMPUTERNAME'])
        check('and says how long ago something was copied', 0.5 < said['copied'] < 20)
        check('what the phone confirmed does not come again', comes(1.2) is None)
        copy(text='mine, not confirmed')
        check('a text comes', comes(confirm=False) == (TEXT, b'mine, not confirmed'))
        check('the phone goes away without an answer', line.receive()[0] == PING)
        phone.there = False
        line.close()
        time.sleep(1.5)
        phone.there = True
        back(3, copied=3600)
        check('so the text comes again', comes() == (TEXT, b'mine, not confirmed'))
        check('and only once', comes(1.2) is None)
        phone.there = False
        line.close()
        time.sleep(1.5)
        copy(text='mine, while the phone was away')
        time.sleep(1)
        phone.there = True
        said = back(4)
        check('what was copied while the phone was away comes when it is back', comes() == (TEXT, b'mine, while the phone was away') and said['copied'] < 25)
        copy(text='mine again')
        comes()
        bent = bytearray(line.frame(TEXT, b'pay 100 to A'))
        bent[10] ^= 1
        line.sock.sendall(bytes(bent))
        check('a changed message ends the line, and only that', until(lambda: len(phone.lines) == 5, 15) and paste() == 'mine again')
        phone.lines[4].close()

        phone.key = os.urandom(32)
        refused = phone.refused
        check('a phone with another key gets nothing', until(lambda: phone.refused > refused, 15) and len(phone.lines) == 5)
        phone.key, phone.cable = key, False
        program.terminate(); program.wait(5)
        ini = (home / 'setu.ini').read_text().replace('wifi=0', 'wifi=1')
        (home / 'setu.ini').write_text(ini)
        program = subprocess.Popen([str(exe), '--folder', str(home)])
        ok = until(lambda: len(phone.lines) == 6, 20)
        check('without the cable it finds the phone on the network, past a liar', ok and phone.lines[5].how == 'wifi')
        again = subprocess.run([str(exe), '--folder', str(home)], timeout=10).returncode
        check('a second start ends at once', again == 0 and program.poll() is None)
        k32.OpenProcess.restype = w.HANDLE
        use = subprocess.run(['powershell', '-NoProfile', '-Command', '$p = Get-Process -Id %d; "{0:N0} MB, {1:N2} s of processor time" -f ($p.PrivateMemorySize64 / 1MB), $p.TotalProcessorTime.TotalSeconds' % program.pid], capture_output=True, text=True).stdout.strip()
        print('it uses', use)
    finally:
        program.terminate()
        program.wait(5)
        log = (home / 'setu.log').read_text(encoding='utf-8') if (home / 'setu.log').exists() else ''
        print(log)
    check('no contents in the log', not re.search(r'hunter|482913|नमस्ते|€|mine|open to|earlier|evil', log))
    return 1 if failed else 0


if __name__ == '__main__':
    exe, folder = Path(sys.argv[1]).resolve(), Path(sys.argv[2]).resolve()
    folder.mkdir(parents=True, exist_ok=True)
    if '--inside' in sys.argv:
        sys.stdout = sys.stderr = open(sys.argv[sys.argv.index('--inside') + 1], 'w', encoding='utf-8', buffering=1)
        try:
            code = inside(exe, folder)
        except BaseException:
            import traceback
            traceback.print_exc()
            code = 1
        sys.stdout.flush()
        os._exit(code)
    sys.stdout.reconfigure(encoding='utf-8')
    sys.exit(in_own_station(exe, folder))
