#!/usr/bin/env python3
"""Give the modules in EncoreGaps16 Apple's names: module_names.py <EncoreGaps16.dylib, before it is stripped>

Types are also looked up by name while an app runs, and the name of a type starts with its module. In the library ours are called
EncoreSwiftUI and so on (tools/build_gaps.sh): here each module's description gets the name without "Encore".
"""
import re
import struct
import subprocess
import sys


def segments(data):
    """[(address, size, place in the file)]"""
    at, found = 32, []
    for _ in range(struct.unpack_from('<I', data, 16)[0]):
        command, size = struct.unpack_from('<II', data, at)
        if command == 0x19:     # LC_SEGMENT_64
            address, length, place = struct.unpack_from('<3Q', data, at + 24)
            found.append((address, length, place))
        at += size
    return found


def main():
    path = sys.argv[1]
    data = bytearray(open(path, 'rb').read())
    if data[:4] != b'\xcf\xfa\xed\xfe':
        raise SystemExit('not a library for one kind of processor')
    parts, names = segments(data), []

    def place(address):
        return next(at + address - start for start, size, at in parts if start <= address < start + size)

    for line in subprocess.check_output(['nm', path], text=True).splitlines():
        match = re.fullmatch(r'([0-9a-f]+) \w _\$s\d+(Encore\w+)MXM', line)
        if not match or match[2] == 'EncoreGaps16':
            continue
        described = int(match[1], 16)
        flags, _, distance = struct.unpack_from('<IIi', data, place(described))
        name = match[2].encode() + b'\0'
        at = place(described + 8 + distance)
        if flags & 0x1f != 0 or data[at:at + len(name)] != name:
            raise SystemExit('%s is not described as expected' % match[2])
        data[at:at + len(name)] = name[len('Encore'):].ljust(len(name), b'\0')
        names.append(match[2])
    if not names:
        raise SystemExit('no modules found')
    open(path, 'wb').write(data)
    print('%d modules renamed:' % len(names), *sorted(n[len('Encore'):] for n in names))


if __name__ == '__main__':
    main()
