#!/usr/bin/env python3
"""new_in_sdk.py <iOS version> <out> <module> ...: what Xcode's iOS SDK has that came after that version, one line each: version, name.
Objective-C: c:objc(cs)Class(im)method:, as the compiler names it; Swift: the mangled name. Only names, to compare apps with."""
import json
import os
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor

SDK = subprocess.check_output(['xcrun', '--sdk', 'iphoneos', '--show-sdk-path'], text=True).strip()


def names(module, after):
    found = set()
    with tempfile.TemporaryDirectory() as folder:
        done = subprocess.run(['xcrun', 'swift-symbolgraph-extract', '-module-name', module, '-sdk', SDK, '-target', 'arm64-apple-ios18.0',
                               '-minimum-access-level', 'public', '-skip-synthesized-members', '-output-dir', folder], capture_output=True, text=True)
        if done.returncode:
            print(module, done.stderr.strip().split('\n')[-1][:200], file=sys.stderr)
        for file in os.listdir(folder):
            for symbol in json.load(open(os.path.join(folder, file)))['symbols']:
                for limit in symbol.get('availability', []):
                    new = limit.get('introduced')
                    if limit.get('domain') == 'iOS' and new and (new['major'], new.get('minor', 0)) > after:
                        found.add('%d.%d %s' % (new['major'], new.get('minor', 0), symbol['identifier']['precise']))
    return found


def main():
    after, out, *modules = sys.argv[1:]
    after = tuple(map(int, after.split('.')))
    with ThreadPoolExecutor(4) as pool:
        parts = list(pool.map(lambda module: names(module, after), modules))
    with open(out, 'w') as file:
        file.write(''.join(line + '\n' for line in sorted(set().union(*parts), key=lambda line: line.split(' ', 1)[1])))


main()
