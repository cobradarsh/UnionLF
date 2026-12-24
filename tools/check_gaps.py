#!/usr/bin/env python3
"""Check the names in EncoreGaps16: check_gaps.py <EncoreGaps16.dylib> <Xcode's iOS SDK> <iOS 16.5 SDK>

Apps bind to functions by name, so a name that is not exactly Apple's is a function that stays missing. And a type that is here and in
EncoreApps16 has to be here with everything that handles it: a function that is given the other library's type crashes.
"""
import difflib
import re
import sys

import names
from link_names import REPLACED


def main():
    ours, official = names.exported(sys.argv[1]), names.encore_names(sys.argv[3])
    apple, old = names.in_sdk(sys.argv[2]), names.in_sdk(sys.argv[3])
    spelled = {'_' + n for n in re.findall(r'@_silgen_name\("([^"]+)"\)', (names.ROOT / 'gaps/Functions.swift').read_text())}
    wanted, wrong = set(names.wanted()), 0
    for name in sorted(spelled - ours):
        wrong += 1
        print(name, 'is not in the library' if name in apple else 'is not a name in the SDK')
        for near in difflib.get_close_matches(name, [n for n in apple if n[:22] == name[:22]], 6, 0.6) if name not in apple else ():
            print('    the SDK has', near)
    for name in REPLACED:
        if name not in ours:
            wrong += 1
            print(name, 'is not in the library')
    other = sorted(n for n in ours - set(REPLACED) - wanted if n not in apple or n in old)
    if other:
        wrong += len(other)
        print('not meant to be seen from outside:', *other[:20])

    # Types that apps no longer get from EncoreApps16: from here or from iOS 16 instead.
    before, kind = names.exported(names.ENCORE), re.compile(r'_\$s.*M[np]$')
    says = names.meanings(n for n in before | ours if n.startswith('_$s'))
    types = {says[n].split(' for ', 1)[1] for n in before - official | before & ours if kind.match(n)}
    mixed = re.compile(r'(?<![\w.])(?:%s)(?![\w])' % '|'.join(re.escape(t) for t in sorted(types))) if types else None
    for name in sorted(n for n in official - ours if n.startswith('_$s')) if types else ():
        if mixed.search(says[name]):
            wrong += 1
            print('EncoreApps16 has another type for this:', says[name])

    have = ours | official | set(names.encore_aliases(wanted - ours))
    missing = sorted(n for n in wanted - have if n not in old)
    print('%d of the %d wanted names are still missing' % (len(missing), len(wanted)))
    print('%d names checked, %d wrong; %d types replace those of EncoreApps16' % (len(ours), wrong, len(types)))
    return 1 if wrong else 0


if __name__ == '__main__':
    sys.exit(main())
