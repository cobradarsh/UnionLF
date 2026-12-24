"""The table of names that a Mach-O library offers to others (its export trie): read it, and write it anew.

dyld looks a name up in this table, and if it is not there, in the libraries that the file passes on (LC_REEXPORT_DYLIB). So a name
taken out of EncoreApps16's table is answered by iOS 16's own Swift library or by EncoreGaps16 instead, and a name put into it can point
to something the library already has.
"""
import struct

INFO, INFO_ONLY, TRIE, SIGNATURE = 0x22, 0x80000022, 0x80000033, 0x1d


def commands(data):
    count, at = struct.unpack_from('<I', data, 16)[0], 32
    for _ in range(count):
        command, size = struct.unpack_from('<II', data, at)
        yield command, size, at
        at += size


def table_place(data):
    """Where the file says that its table is: the offset of the two numbers."""
    for command, _, at in commands(data):
        if command in (INFO, INFO_ONLY):
            return at + 40
        if command == TRIE:
            return at + 8
    raise SystemExit('no table of exported names')


def number(data, at):
    value = shift = 0
    while True:
        byte = data[at]
        at += 1
        value |= (byte & 0x7f) << shift
        shift += 7
        if not byte & 0x80:
            return value, at


def uleb(value):
    out = bytearray()
    while True:
        byte = value & 0x7f
        value >>= 7
        out.append(byte | (0x80 if value else 0))
        if not value:
            return bytes(out)


def read(data):
    """{name: what the table says about it (flags, address ...), as raw bytes}"""
    start, size = struct.unpack_from('<II', data, table_place(data))
    trie, found, todo = data[start:start + size], {}, [(0, b'')]
    while todo:
        at, prefix = todo.pop()
        length, at = number(trie, at)
        if length:
            found[prefix.decode()] = trie[at:at + length]
        at += length
        children = trie[at]
        at += 1
        for _ in range(children):
            end = trie.index(b'\0', at)
            child, after = number(trie, end + 1)
            todo.append((child, prefix + trie[at:end]))
            at = after
    return found


def build(names):
    """The trie for {name: bytes}."""
    root = [None, {}]                       # [what it says, {label: node}]

    def grow(node, items, depth):
        if items and len(items[0][0]) == depth:
            node[0] = items[0][1]
            items = items[1:]
        i = 0
        while i < len(items):
            j = i
            while j < len(items) and items[j][0][depth] == items[i][0][depth]:
                j += 1
            first, last, end = items[i][0], items[j - 1][0], depth + 1
            while end < len(first) and end < len(last) and first[end] == last[end]:
                end += 1
            child = [None, {}]
            node[1][first[depth:end]] = child
            grow(child, items[i:j], end)
            i = j

    grow(root, sorted((k.encode(), v) for k, v in names.items()), 0)
    order, todo = [], [root]
    while todo:
        node = todo.pop()
        order.append(node)
        todo.extend(reversed(list(node[1].values())))
    place = {id(n): 0 for n in order}
    while True:                             # the numbers are as long as they need to be, so the places settle after a few rounds
        at, moved = 0, False
        for node in order:
            moved |= place[id(node)] != at
            place[id(node)] = at
            says = node[0] or b''
            at += len(uleb(len(says))) + len(says) + 1 + sum(len(label) + 1 + len(uleb(place[id(c)])) for label, c in node[1].items())
        if not moved:
            break
    out = bytearray()
    for node in order:
        says = node[0] or b''
        out += uleb(len(says)) + says + bytes([len(node[1])])
        for label, child in node[1].items():
            out += label + b'\0' + uleb(place[id(child)])
    return bytes(out)


def write(data, names):
    """The file with this table in front of its strings, which have to stay the last thing in it for ldid. It has to be signed again."""
    data = bytearray(data)
    signature, strings = (next(at for command, _, at in commands(data) if command == kind) for kind in (SIGNATURE, 2))
    start, size = struct.unpack_from('<II', data, strings + 16)
    trie = build(names)
    trie += b'\0' * (-len(trie) % 8)
    if start % 8 or struct.unpack_from('<I', data, signature + 8)[0] - start - size not in range(16):
        raise SystemExit('the strings are not where they are expected')
    data[start:] = trie + data[start:start + size]
    struct.pack_into('<II', data, table_place(data), start, len(trie))
    struct.pack_into('<I', data, strings + 16, start + len(trie))
    data += b'\0' * (-len(data) % 16)
    struct.pack_into('<II', data, signature + 8, len(data), 0)
    for command, _, at in commands(data):
        if command == 0x19 and data[at + 8:at + 24].rstrip(b'\0') == b'__LINKEDIT':
            offset = struct.unpack_from('<Q', data, at + 40)[0]
            size = len(data) - offset
            struct.pack_into('<Q', data, at + 48, size)
            struct.pack_into('<Q', data, at + 32, (size + 0x3fff) & ~0x3fff)
    if read(data) != names:
        raise SystemExit('the table was not written correctly')
    return bytes(data)


def adjusted(data, hidden, aliases):
    """The file without the names in `hidden`, and with aliases {new name: name it has}."""
    names = read(data)
    for new, old in aliases.items():
        if old not in names:
            raise SystemExit('%s is not in the library' % old)
        if new in names:
            raise SystemExit('%s is in the library already' % new)
        names[new] = names[old]
    return write(data, {n: v for n, v in names.items() if n not in hidden or n in aliases})
