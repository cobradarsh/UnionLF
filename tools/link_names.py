#!/usr/bin/env python3
"""What the linker has to know about names: link_names.py <Xcode's iOS SDK> <iOS 16.5 SDK> <folder for the lists> <object files>

exports.txt: what EncoreGaps16 shows to others: only names that Apple's libraries have and iOS 16.5 does not, or has for another type.
aliases.txt: Apple's names for functions that the compiler named differently (tools/names.py).
EncoreApps16.tbd: what can be linked from EncoreApps16. What iOS 16's own Swift libraries have too is left out (tools/build_deb.py).
Newer.tbd: descriptions of what protocols ask for in later versions. A type is allowed to answer for more than iOS 16 asks: Swift leaves
out what has no description, so these are linked from a library that does not exist.
tables.inc, for gaps/WitnessTables.c: witness tables that Apple's libraries show and the compiler does not write, because the protocol belongs to another library.
"""
import re
import subprocess
import sys
from pathlib import Path

import names

# Of these iOS 16 has its own, and encore-patch lets apps use ours.
REPLACED = ('_swift_getWitnessTable', '_swift_initClassMetadata2', '_swift_allocateGenericClassMetadata', '_swift_allocateGenericValueMetadata')

# Of these too, but ours need iOS 16's own. So they get names that Apple does not have, and encore-patch renames what apps ask for (kRenamed in
# patcher/rewrite.cpp): {ours: how the compiler's name for it looks}
BESIDE = {'_$encoreGesture': r'13encoreGesture_\w+F$', '_$encoreGestureType': r'13encoreGesture_\w+FQOMQ$',
          '_$encoreHighPriorityGesture': r'25encoreHighPriorityGesture_\w+F$', '_$encoreHighPriorityGestureType': r'25encoreHighPriorityGesture_\w+FQOMQ$'}


def beside(mine):
    """{our name: the compiler's}"""
    found = {new: [n for n in mine if re.search(pattern, n)] for new, pattern in BESIDE.items()}
    if any(len(some) != 1 for some in found.values()):
        raise SystemExit('not one name each: %s' % found)
    return {new: have for new, (have,) in found.items()}


def defined(paths):
    """Names that the object files offer to others."""
    lines = subprocess.check_output(['nm', '-gUm', *paths], text=True).splitlines()
    return {line.split(' external ', 1)[1].split()[-1] for line in lines if ' external ' in line and ' private external ' not in line}


def undefined(paths):
    return set(subprocess.check_output(['nm', '-gju', *paths], text=True).split()) - defined(paths)


def tables(needed, here, others):
    """C source for the witness tables `needed`, from the conformances and types in `here` (object files) and `others`: (source, names)"""
    said = names.meanings(needed)
    about = lambda ends, start: {m[len(start):]: n for n, m in names.meanings({n for n in here | others if n.endswith(ends)}).items() if m.startswith(start)}
    conformances, types = about('Mc', 'protocol conformance descriptor for '), about(('Ma', 'N'), 'type metadata ')
    lines, made = [], set()
    for name, meaning in sorted(said.items()):
        what = meaning[len('protocol witness table for '):]
        kind = what.split(' : ')[0]
        get, value = types.get('accessor for ' + kind), types.get('for ' + kind)
        if what in conformances and (get or value):
            lines.append('%s("%s", "%s", "%s")' % ('GET' if get else 'VALUE', name, conformances[what], get or value))
            made.add(name)
    return '\n'.join(lines) + '\n', made


def main():
    xcode, old, folder, *objects = sys.argv[1:]
    folder = Path(folder)
    apple, native, mine = names.in_sdk(xcode) | set(names.wanted()), names.in_sdk(old), defined(objects)
    apple = {n for n in apple if not n.startswith(tuple(names.OWN_TYPES))}
    native -= names.doubles(mine, apple, native)
    exports = {n for n in mine if n in apple and n not in native} | {n for n in REPLACED if n in mine}
    aliases = names.pairs({n for n in apple - native - mine if n.startswith('_$s')}, {n for n in mine - apple if n.startswith('_$s')}) | beside(mine)
    # EncoreApps16's tables are for its own types, so those of the types that are replaced are made here too.
    official, (_, other) = names.encore_names(old), names.replaced(exports | set(aliases), old)
    stale = {n for n, m in names.meanings(n for n in official if n.startswith('_$s') and n.endswith('WP')).items() if other(m)}
    needed = {n for n in undefined(objects) | set(names.wanted()) if n.startswith('_$s') and n.endswith('WP')} - official | stale
    source, made = tables(needed - native - mine - set(aliases), mine, native | official)
    (folder / 'tables.inc').write_text(source)
    ours = exports | set(aliases) | made & apple
    (folder / 'exports.txt').write_text(''.join(n + '\n' for n in sorted(ours)))
    (folder / 'aliases.txt').write_text(''.join('%s %s\n' % (have, new) for new, have in sorted(aliases.items())))
    linkable = names.encore_names(old) - ours | set(names.encore_aliases(apple - native - ours, ours, old))
    newer = {n for n in undefined(objects) & apple - native - ours - linkable if re.search(r'T[blnq]$', n)}
    for file, library, symbols in (('EncoreApps16', '@loader_path/EncoreApps16.dylib', linkable), ('Newer', '/usr/lib/swift/libswiftEncoreNewer.dylib', newer)):
        (folder / (file + '.tbd')).write_text(
            "--- !tapi-tbd\ntbd-version: 4\ntargets: [ arm64-ios ]\ninstall-name: '%s'\nexports:\n"
            "  - targets: [ arm64-ios ]\n    symbols: [ %s ]\n...\n" % (library, ', '.join("'%s'" % n for n in sorted(symbols))))
    print('%d names in the objects, %d of them Apple\'s, %d more renamed; %d witness tables, %d newer requirements'
          % (len(mine), len(exports), len(aliases), len(made), len(newer)))


if __name__ == '__main__':
    main()
