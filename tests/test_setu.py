#!/usr/bin/env python3
"""The phone's service (built for the Mac, with files as its clipboard) against the PC's side in Python.

  test_setu.py <setud> <folder>
"""
import json
import os
import plistlib
import socket
import struct
import subprocess
import sys
import threading
import time
import zlib
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from setu_peer import CODE, HELLO, IMAGE, PING, PONG, SHOT, TEXT, Line, question

setud, home = Path(sys.argv[1]), Path(sys.argv[2])
dcim = home / 'dcim'
(dcim / '100APPLE').mkdir(parents=True)
(home / 'Mudra').mkdir()
env = dict(os.environ, SAPTA_DIR=str(home), SAPTA_DCIM=str(dcim))
PORT, failed = 47815, 0


def check(what, ok):
    global failed
    print(('PASS  ' if ok else 'FAIL  ') + what)
    failed += not ok


def png(w, h, note=b''):
    def part(kind, data):
        return struct.pack('>I', len(data)) + kind + data + struct.pack('>I', zlib.crc32(kind + data))
    row = b'\0' + bytes(w * 3)
    return b'\x89PNG\r\n\x1a\n' + part(b'IHDR', struct.pack('>IIBBBBB', w, h, 8, 2, 0, 0, 0)) + (part(b'tEXt', note) if note else b'') + part(b'IDAT', zlib.compress(row * h, 1)) + part(b'IEND', b'')


def note(name):
    subprocess.run(['notifyutil', '-p', name], check=True)


def comes(line, seconds=8, confirm=True):
    """the next message; the phone asks after each copy whether it got here, and `confirm` answers"""
    try:
        while True:
            kind, data = line.receive(seconds)
            if kind != PING:
                return kind, data
            if confirm:
                line.send(PONG, data)
    except socket.timeout:
        return None


def hello(line, **more):
    """what the PC says first; returns the phone's hello"""
    line.send(HELLO, json.dumps(dict(name='Test PC', **more)).encode())
    kind, data = line.receive()
    assert kind == HELLO, kind
    return json.loads(data)


def user_copies(text):
    (home / 'copy.tmp').write_bytes(text if isinstance(text, bytes) else text.encode())
    (home / 'copy.tmp').rename(home / 'copy.txt')
    time.sleep(0.4)


def drip(sock, until):
    """a stranger who keeps the line busy without ever finishing the greeting"""
    try:
        for b in b'SETU1\n' + bytes(15):
            sock.sendall(bytes([b]))
            time.sleep(1.5)
        until.append(None)
    except OSError:
        until.append(time.time())


def wait(path, seconds=5):
    for _ in range(int(seconds * 20)):
        if path.exists():
            time.sleep(0.05)
            data = path.read_bytes()
            path.unlink()
            return data
        time.sleep(0.05)


key = bytes.fromhex(subprocess.run([str(setud), 'key'], env=env, check=True, capture_output=True, text=True).stdout.strip())
check('a key is made, only for its owner', len(key) == 32 and (home / 'Setu/key').stat().st_mode & 0o77 == 0)
(dcim / '100APPLE/IMG_0001.PNG').write_bytes(png(1290, 2796))
time.sleep(2.2)
daemon = subprocess.Popen([str(setud)], env=env)
time.sleep(1.5)
try:
    line = Line.call(('127.0.0.1', PORT), key)
    check('it answers the hello; nothing was copied yet', hello(line) == {})
    line.send(PING, b'1234')
    check('and a ping, with the same content', line.receive() == (PONG, b'1234'))
    began, ended = time.time(), []
    threading.Thread(target=drip, args=(socket.create_connection(('127.0.0.1', PORT), 5), ended), daemon=True).start()

    line.send(TEXT, 'नमस्ते from the PC ✓'.encode())
    check('text from the PC is on the phone', wait(home / 'put.txt') == 'नमस्ते from the PC ✓'.encode())
    big = os.urandom(3_000_000)
    line.send(IMAGE, b'\x89PNG' + big)
    check('a picture of 3 MB from the PC', wait(home / 'put.png') == b'\x89PNG' + big)
    user_copies('copied on the phone €')
    check('text from the phone', line.receive() == (TEXT, 'copied on the phone €'.encode()))
    kind, number = line.receive()
    check('and it asks whether that got here', kind == PING and len(number) == 4)
    line.send(PONG, number)
    (home / 'copy.tmp').write_bytes(b'\x89PNG' + big)
    (home / 'copy.tmp').rename(home / 'copy.png')
    check('a picture from the phone', comes(line) == (IMAGE, b'\x89PNG' + big))
    user_copies(b'\xff\xfe' + 'cut \ud83d'.encode('utf-16-le', 'surrogatepass'))
    check('a text that ends in half an emoji', comes(line) == (TEXT, 'cut \ufffd'.encode()))

    shot = png(1290, 2796)
    with open(dcim / '100APPLE/IMG_0002.PNG', 'wb') as f:       # written in two goes, with a rest of 1.5 s: a slow moment
        f.write(shot[:5000]); f.flush(); time.sleep(1.5); f.write(shot[5000:])
    kind, data = comes(line, 10)
    n = struct.unpack('>H', data[:2])[0]
    check('a new screenshot, whole', kind == SHOT and data[2 + n:] == shot and data[2:2 + n].startswith(b'iPhone ') and data[2:2 + n].endswith(b'.png'))
    (dcim / '100APPLE/IMG_0003.PNG').write_bytes(png(400, 300))
    (dcim / '100APPLE/IMG_0004.JPG').write_bytes(b'\xff\xd8 not a screenshot')
    cut = png(900, 700, b'Comment\0Screenshot')
    (dcim / '101APPLE').mkdir()
    time.sleep(0.5)
    (dcim / '101APPLE/IMG_0005.PNG').write_bytes(cut)
    kind, data = comes(line, 10)
    n = struct.unpack('>H', data[:2])[0]
    check('other pictures are left out, a new folder is noticed', kind == SHOT and data[2 + n:] == cut)

    (home / 'Mudra/code.plist').write_bytes(plistlib.dumps({'code': '482913', 'from': 'WhatsApp', 'at': time.time()}, fmt=plistlib.FMT_BINARY))
    note('com.adarsh.mudra/code')
    kind, data = comes(line)
    check('a code from Mudra', kind == CODE and json.loads(data) == {'code': '482913', 'from': 'WhatsApp'})
    check('and its file is gone', not (home / 'Mudra/code.plist').exists())

    for what, bad in (('a wrong key', os.urandom(32)), ('a key with one wrong bit', key[:31] + bytes([key[31] ^ 1]))):
        try:
            Line.call(('127.0.0.1', PORT), bad)
            check(what + ' is refused', False)
        except (AssertionError, ConnectionError):
            check(what + ' is refused', True)
    # someone without the key: gets no message, whatever is sent instead of the proof
    s = socket.create_connection(('127.0.0.1', PORT), 5)
    s.sendall(b'SETU1\n' + bytes(16))
    Line.take(s, 54)
    s.sendall(bytes(32))
    s.settimeout(8)
    check('no proof, no line', s.recv(10) == b'')
    s.close()
    line.send(PING)
    check('the real one is not disturbed by them', line.receive() == (PONG, b''))

    bent = bytearray(line.frame(TEXT, b'pay 100 to A'))
    bent[10] ^= 1
    line.sock.sendall(bytes(bent))
    try:
        gone = line.sock.recv(10) == b''
    except ConnectionError:
        gone = True
    check('a changed message ends the line', gone and wait(home / 'put.txt', 1) is None)

    second = Line.call(('127.0.0.1', PORT), key)
    replay = second.frame(TEXT, b'once')
    second.sock.sendall(replay)
    check('a message arrives once', wait(home / 'put.txt') == b'once')
    second.sock.sendall(replay)
    try:
        gone = second.sock.recv(10) == b''
    except ConnectionError:
        gone = True
    check('the same bytes again end the line', gone and wait(home / 'put.txt', 1) is None)

    time.sleep(0.5)
    user_copies('copied while the PC was away')
    third = Line.call(('127.0.0.1', PORT), key)
    check('nothing is sent before the PC said hello', comes(third, 1) is None)
    said = hello(third)
    check('the phone says how long ago something was copied', 1 < said.get('copied', 0) < 8)
    check('what was copied in the meantime comes at once', comes(third, confirm=False) == (TEXT, b'copied while the PC was away'))
    check('it is asked about, but this PC goes away without an answer', third.receive()[0] == PING)
    third.close()
    time.sleep(0.5)
    third = Line.call(('127.0.0.1', PORT), key)
    hello(third, copied=60)
    check('so the next one gets it again', comes(third) == (TEXT, b'copied while the PC was away'))
    check('and only once', comes(third, 1) is None)
    fourth = Line.call(('127.0.0.1', PORT), key)
    check('a new connection takes over', hello(fourth)['copied'] > 1)
    check('it does not get what the last one confirmed', comes(fourth, 1) is None)
    try:
        gone = third.sock.recv(10) == b''
    except ConnectionError:
        gone = True
    check('and the old one is closed', gone)

    fourth.close()
    time.sleep(0.5)
    user_copies('older than what the PC has')
    time.sleep(1)
    fourth = Line.call(('127.0.0.1', PORT), key)
    hello(fourth, copied=0.2)
    check('something newer was copied on the PC: the phone keeps its own', comes(fourth, 1) is None)

    u = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    u.settimeout(1.5)
    ask, want = question(key)
    u.sendto(ask, ('127.0.0.1', PORT))
    check('it answers the broadcast', u.recvfrom(200)[0] == want)
    for bad in (question(os.urandom(32))[0], b'SETUQ', b'x' * 53):
        u.sendto(bad, ('127.0.0.1', PORT))
    try:
        u.recvfrom(200)
        check('but only the right one', False)
    except socket.timeout:
        check('but only the right one', True)

    crowd = [socket.create_connection(('127.0.0.1', PORT), 5) for _ in range(12)]
    fourth.send(PING)
    check('twelve silent strangers do no harm', fourth.receive() == (PONG, b''))
    for s in crowd:
        s.close()

    for _ in range(300):
        if ended:
            break
        time.sleep(0.1)
    check('someone who greets too slowly is cut off after ten seconds', ended and ended[0] and 9 < ended[0] - began < 16)
    (home / 'com.adarsh.setu.plist').write_bytes(plistlib.dumps({'enabled': True, 'clipboard': False}))
    note('com.adarsh.setu/prefs')
    time.sleep(1.2)
    fourth.send(TEXT, b'not wanted')
    check('clipboard switched off in Settings', wait(home / 'put.txt', 1) is None)
    user_copies('not for the PC any more')
    check('and nothing goes out', comes(fourth, 1) is None)
    (home / 'com.adarsh.setu.plist').write_bytes(plistlib.dumps({'enabled': False}))
    note('com.adarsh.setu/prefs')
    time.sleep(1.5)
    try:
        socket.create_connection(('127.0.0.1', PORT), 2).close()
        check('switched off: the port is closed', False)
    except OSError:
        check('switched off: the port is closed', True)
    check('the service is still alive', daemon.poll() is None)
finally:
    daemon.terminate()
    daemon.wait(5)
    time.sleep(0.2)
    log = (home / 'Setu.log').read_text() if (home / 'Setu.log').exists() else ''
    print(log)
    check('no text and no code in the log', not any(w in log for w in ('482913', 'copied on the phone', 'copied while', 'older than', 'नमस्ते', 'once')))
sys.exit(failed != 0)
