#!/usr/bin/env python3
"""Setu's wire format in Python (see setu/SetuWire.h): both sides of it, to test the real ones against.

  Line.call(...)     the PC's side, against setud
  Line.answer(...)   the phone's side, against the Windows program
"""
import hashlib
import hmac
import os
import socket
import struct

from cryptography.hazmat.primitives.ciphers import Cipher, algorithms, modes

HELLO, TEXT, IMAGE, SHOT, CODE, PING, PONG = range(1, 8)


def mac(key, *parts):
    return hmac.new(key, b''.join(parts), hashlib.sha256).digest()


def crypt(key, number, data):
    c = Cipher(algorithms.AES(key), modes.CTR(struct.pack('>QQ', number, 0))).encryptor()
    return c.update(data) + c.finalize()


class Line:
    def __init__(self, sock, key, p, h, me, other):
        self.sock, self.sent, self.got = sock, 0, 0
        self.out = [mac(key, (me + s).encode(), p, h) for s in ('-enc', '-mac')]
        self.inn = [mac(key, (other + s).encode(), p, h) for s in ('-enc', '-mac')]

    @staticmethod
    def take(sock, n):
        data = b''
        while len(data) < n:
            part = sock.recv(min(1 << 20, n - len(data)))
            if not part:
                raise ConnectionError('closed')
            data += part
        return data

    @classmethod
    def call(cls, address, key, timeout=8):
        sock = socket.create_connection(address, timeout)
        p = os.urandom(16)
        sock.sendall(b'SETU1\n' + p)
        head = cls.take(sock, 6 + 16 + 32)
        h = head[6:22]
        assert head[:6] == b'SETU1\n' and hmac.compare_digest(head[22:], mac(key, b'phone', p, h)), 'the phone did not prove that it has the key'
        sock.sendall(mac(key, b'pc', p, h))
        return cls(sock, key, p, h, 'pc', 'phone')

    @classmethod
    def answer(cls, sock, key):
        head = cls.take(sock, 22)
        assert head[:6] == b'SETU1\n'
        p, h = head[6:], os.urandom(16)
        sock.sendall(b'SETU1\n' + h + mac(key, b'phone', p, h))
        if not hmac.compare_digest(cls.take(sock, 32), mac(key, b'pc', p, h)):
            raise ConnectionError('wrong key')
        return cls(sock, key, p, h, 'phone', 'pc')

    def frame(self, kind, data=b''):
        body = crypt(self.out[0], self.sent, bytes([kind]) + data)
        head = struct.pack('>QI', self.sent, len(body))
        self.sent += 1
        return head[8:] + body + mac(self.out[1], head, body)

    def send(self, kind, data=b''):
        self.sock.sendall(self.frame(kind, data))

    def receive(self, timeout=8):
        self.sock.settimeout(timeout)
        n = struct.unpack('>I', self.take(self.sock, 4))[0]
        body, tag = self.take(self.sock, n), self.take(self.sock, 32)
        assert hmac.compare_digest(tag, mac(self.inn[1], struct.pack('>QI', self.got, n), body)), 'a wrong tag'
        plain = crypt(self.inn[0], self.got, body)
        self.got += 1
        return plain[0], plain[1:]

    def close(self):
        self.sock.close()


def question(key):
    n = os.urandom(16)
    return b'SETUQ' + n + mac(key, b'find', n), b'SETUA' + mac(key, b'here', n)
