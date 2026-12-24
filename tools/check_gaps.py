#!/usr/bin/env python3
"""Check the names in EncoreGaps16: check_gaps.py <EncoreGaps16.dylib> <Xcode's iOS SDK> <iOS 16.5 SDK>

Apps bind to functions by name, so a name that is not exactly Apple's is a function that stays missing. And a type that is here and in
EncoreApps16 or iOS 16 has to be here with everything that handles it: a function that is given the other library's type crashes.
"""
import difflib
import re
import sys
from pathlib import Path

import names
from link_names import BESIDE, REPLACED


def frozen(texts):
    """{name of a structure or enumeration: whether apps know what is in it (@frozen)}, without names that stand for several"""
    found = {}
    for text in texts:
        for attributes, name in re.findall(r'^[ \t]*((?:@[\w.]+(?:\([^)\n]*\))?\s+)*)(?:public|package|internal) (?:indirect )?(?:struct|enum) (?:Encore(?=[A-Z]))?(\w+)', text, re.M):
            found.setdefault(name, set()).add('@frozen' in attributes)
    return {name: known.pop() for name, known in found.items() if len(known) == 1}


def layouts(sdk):
    """The types in gaps/ that apps hand over in another way than our functions expect, because only one side says @frozen."""
    ours = {}
    for path in [*(names.ROOT / 'gaps/modules').glob('*/*.swift'), *(names.ROOT / 'gaps/stubs').glob('*.swift')]:
        module = path.parent.name.split('+')[0] if path.parent.name != 'stubs' else path.stem.replace('EncoreViews', 'SwiftUI').removesuffix('Stub')
        ours.setdefault(module, []).append(path.read_text())
    interfaces = {}
    for path in Path(sdk).rglob('*.swiftmodule/arm64-apple-ios.swiftinterface'):
        interfaces.setdefault({'SwiftUICore': 'SwiftUI', '_Concurrency': 'Swift'}.get(path.parent.stem, path.parent.stem), []).append(path.read_text())
    for module, texts in sorted(ours.items()):
        apple = frozen(interfaces.get(module, ()))
        for name, known in sorted(frozen(texts).items()):
            if apple.get(name, known) != known:
                yield '%s.%s is%s @frozen in the SDK' % (module, name, ' not' if known else '')


def main():
    ours, official = names.exported(sys.argv[1]), names.encore_names(sys.argv[3])
    apple, old = names.in_sdk(sys.argv[2]), names.in_sdk(sys.argv[3])
    doubles = names.doubles(ours, apple, old)
    old -= doubles
    spelled = {'_' + n for n in re.findall(r'@_silgen_name\("([^"]+)"\)', (names.ROOT / 'gaps/Functions.swift').read_text())}
    wanted, wrong = set(names.wanted()), 0
    for name in sorted(spelled - ours):
        wrong += 1
        print(name, 'is not in the library' if name in apple else 'is not a name in the SDK')
        for near in difflib.get_close_matches(name, [n for n in apple if n[:22] == name[:22]], 6, 0.6) if name not in apple else ():
            print('    the SDK has', near)
    for name in (*REPLACED, *BESIDE):
        if name not in ours:
            wrong += 1
            print(name, 'is not in the library')
    other = sorted(n for n in ours - {*REPLACED, *BESIDE} - wanted if n not in apple or n in old)
    if other:
        wrong += len(other)
        print('not meant to be seen from outside:', *other[:20])

    for problem in [*layouts(sys.argv[2]), *('iOS 16 has another type for this: ' + n for n in sorted(doubles & apple - ours))]:
        wrong += 1
        print(problem)

    # EncoreApps16 has a few types that iOS 16 has too, in an unfinished form. Apps would take the type from iOS 16 and what handles it from
    # EncoreApps16. (native(): those it passes on from iOS 16, tools/build_deb.py.)
    kind = re.compile(r'_\$s.*Mn$')
    encore = set(names.meanings(n for n in names.exported(names.ENCORE) if kind.match(n)).values())
    for name, meaning in sorted(names.meanings(n for n in (old & apple) - names.native(sys.argv[3]) if kind.match(n)).items()):
        if meaning in encore and not name.startswith(tuple(names.OWN_TYPES)):
            wrong += 1
            print('iOS 16 has this in an older form than EncoreApps16:', meaning)

    # What apps can still ask EncoreApps16 for must not be about a type that they get from here or from iOS 16 instead.
    count, other = names.replaced(ours, sys.argv[3])
    for name, meaning in sorted(names.meanings(n for n in (official - ours) & (apple | wanted) if n.startswith('_$s')).items()):
        if other(meaning):
            wrong += 1
            print('EncoreApps16 has another type for this:', meaning)

    have = ours | official | set(names.encore_aliases(wanted - ours, ours, sys.argv[3]))
    missing = {n for n in wanted - have if n not in old}
    unneeded = {n for n in (names.ROOT / 'gaps/unneeded.txt').read_text().split('\n') if n and not n.startswith('#')}
    for what, some in (('missing:', missing - unneeded), ('in gaps/unneeded.txt, but not missing:', unneeded - missing)):
        wrong += len(some)
        for name in sorted(some):
            print(what, name)
    print('%d of the %d wanted names are left out, all but %d of them on purpose' % (len(missing), len(wanted), len(missing - unneeded)))
    print('%d names checked, %d wrong; %d types replace those of EncoreApps16' % (len(ours), wrong, count))
    return 1 if wrong else 0


if __name__ == '__main__':
    sys.exit(main())
