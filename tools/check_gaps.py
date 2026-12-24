#!/usr/bin/env python3
"""Check the names in EncoreGaps16: check_gaps.py <EncoreGaps16.dylib> <Xcode's iOS SDK>

Apps bind to functions by name, so a name that is not exactly Apple's is a function that stays missing.
"""
import difflib
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
# From the files that are compiled under Apple's module names. Functions.swift spells its names out.
TYPES = ('$s7SwiftUI15LiftHoverEffectVMa', '$s7SwiftUI15LiftHoverEffectVMn', '$s7SwiftUI15LiftHoverEffectVAA06CustomdE0AAMc',
         '$s7SwiftUI4ViewP013_Translation_aB0E15translationTask_6actionQr0D00D7SessionC13ConfigurationVSg_yAIYactF',
         '$s7SwiftUI4ViewP013_Translation_aB0E15translationTask_6actionQr0D00D7SessionC13ConfigurationVSg_yAIYactFQOMQ')


# Of these iOS 16 has its own, and encore-patch lets apps use ours.
REPLACED = ('_swift_getWitnessTable', '_swift_initClassMetadata2')


def exported(path):
    return set(subprocess.check_output(['nm', '-gjU', str(path)], text=True).split())


def main():
    ours, official = exported(sys.argv[1]), exported(ROOT / 'prebuilt/EncoreApps16.dylib')
    apple = set()
    for name in ('SwiftUI', 'SwiftUICore', 'UIKit', '_Translation_SwiftUI'):
        text = (Path(sys.argv[2]) / ('System/Library/Frameworks/%s.framework/%s.tbd' % (name, name))).read_text()
        apple.update(re.findall(r'_\$s\w+', text))
    wanted = re.findall(r'@_silgen_name\("([^"]+)"\)', (ROOT / 'gaps/Functions.swift').read_text())
    wrong = 0
    for name in ('_' + n for n in (*wanted, *TYPES)):
        problem = ('is not in the library' if name not in ours else 'is not a name in the SDK' if name not in apple else
                   'is in EncoreApps16 already' if name in official else None)
        if problem:
            wrong += 1
            print('%s %s' % (name, problem))
            for near in difflib.get_close_matches(name, [n for n in apple if n[:22] == name[:22]], 6, 0.6):
                print('    the SDK has', near)
    for name in REPLACED:
        if name not in ours:
            wrong += 1
            print(name, 'is not in the library')
    other = sorted(n for n in ours - set(REPLACED) if not n.startswith('_$s'))
    if other:
        wrong += len(other)
        print('not meant to be seen from outside:', *other[:20])
    print('%d names checked, %d wrong' % (len(wanted) + len(TYPES) + len(REPLACED), wrong))
    return 1 if wrong else 0


if __name__ == '__main__':
    sys.exit(main())
