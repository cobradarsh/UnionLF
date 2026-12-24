#!/usr/bin/env python3
"""Give the modules in EncoreGaps16 Apple's names: module_names.py <EncoreGaps16.dylib, before it is stripped>

Types are also looked up by name while an app runs, and the name of a type starts with its module. In the library ours are called
EncoreSwiftUI and so on (tools/build_gaps.sh): here each module's description gets the name without "Encore". EncoreX keeps its own: what is
in it is there beside Apple's (names.OWN_TYPES).
"""
import re
import struct
import subprocess
import sys
from pathlib import Path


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
    sources = list((Path(__file__).resolve().parent.parent / 'gaps/modules').glob('*/*.swift'))
    folders = {source.parent.name.split('+')[0] for source in sources}
    # A module without types of its own may have no description.
    typed = {source.parent.name.split('+')[0] for source in sources
             if re.search(r'^[^/\n]*\b(?:struct|class|enum|protocol|actor) \w', source.read_text(encoding='utf8'), re.M)}

    def place(address):
        return next(at + address - start for start, size, at in parts if start <= address < start + size)

    for line in subprocess.check_output(['nm', path], text=True).splitlines():
        match = re.fullmatch(r'([0-9a-f]+) \w (_\$s\d+Encore\w+MXM)', line)
        if not match or match[2] in ('_$s12EncoreGaps16MXM', '_$s7EncoreXMXM'):
            continue
        described = int(match[1], 16)
        flags, _, distance = struct.unpack_from('<IIi', data, place(described))
        at = place(described + 8 + distance)
        name = bytes(data[at:data.index(b'\0', at)]).decode()
        new = name[len('Encore'):]
        if flags & 0x1f != 0 or not name.startswith('Encore') or new not in folders:
            raise SystemExit('%s is not described as expected: %s' % (match[2], name))
        data[at:at + len(name)] = new.encode().ljust(len(name), b'\0')
        names.append(new)
    if typed - set(names) - {'X'}:
        raise SystemExit('not renamed: %s' % ', '.join(sorted(typed - set(names) - {'X'})))
    open(path, 'wb').write(data)
    print('%d modules renamed:' % len(names), *sorted(names))


if __name__ == '__main__':
    main()
