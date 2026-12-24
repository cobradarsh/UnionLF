"""Names of Swift functions and types, compared by what they stand for.

The compiler does not give a function that is added to someone else's type the name that it has in Apple's library: it says that it comes
from an extension. This finds the pairs that differ in this only.
"""
import re
import subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
# EncoreApps16's helper modules, where some of Apple's types are: in front of a type or at the end, where a conformance is from
MODULES = {re.compile(r'\b(?:Encore(?:Views|SwiftUIMissing|Coord|SwiftUI27|Transitions|UnitCurve|LazyState|BindingSupport|TraitBridge)|NewerUI)(?=\.|$)'): 'SwiftUI',
           re.compile(r'\bEncoreIntents(?=\.|$)'): 'AppIntents'}

# Types that iOS 16 has in an older form and we have beside it, in a module of another name: encore-patch makes apps ask for ours
# (kOwnTypes in patcher/rewrite.cpp).
OWN_TYPES = {'_$s7SwiftUI7SectionV': '_$s7NewerUI7SectionV'}


def wanted():
    """What apps have asked for that neither iOS 16.5 nor EncoreApps16 has."""
    return (ROOT / 'gaps/wanted.txt').read_text().split()


def exported(path):
    return set(subprocess.check_output(['nm', '-gjU', str(path)], text=True, stderr=subprocess.DEVNULL).split())


def in_sdk(sdk, folders=('System/Library/Frameworks', 'System/Cryptexes/OS/System/Library/Frameworks', 'usr/lib')):
    """All Swift names in the SDK's lists. What Safari is made of is in the second folder; the first only refers to it."""
    names = set()
    for folder in folders:
        for path in sorted((Path(sdk) / folder).rglob('*.tbd')):
            if not path.is_symlink():
                names.update(re.findall(r"_\$s[\w$.]+", path.read_text(errors='replace')))
    return names


def meanings(names):
    """{name: what it stands for, without where it comes from}"""
    names = sorted(names)
    out = subprocess.run(['xcrun', 'swift-demangle', '-compact'], input='\n'.join(names) + '\n', text=True, capture_output=True, check=True).stdout
    lines = out.split('\n')[:len(names)]
    if len(lines) != len(names):
        raise SystemExit('swift-demangle left out names')
    def plain(text):
        text = re.sub(r'\(extension in \w+\):|\bdispatch thunk of ', '', text)        # pairs() tells them apart
        for module, apple in MODULES.items():
            text = module.sub(apple, text)
        return re.sub(r'\bEncore(?=_)|\bEnc(?:ore)?(?=[A-Z])', '', text)
    return {n: plain(t) for n, t in zip(names, lines)}


def pairs(missing, have):
    """{missing name: a name in `have` for the same thing}

    A name can stand for a function or for the call (Tj) that finds it in the table of a type. For a class both lead to the same place. For a
    protocol they do not: the function is what the protocol does by itself, and the call that found it there would call itself for ever.
    """
    protocols = {name[:-2] + 'P' for name in have if name.endswith('Mp')}

    def kind(name):
        if not name.endswith(('Tj', 'TjTu')):
            return 'function'
        return 'protocol' if any(name[:i + 1] in protocols for i, letter in enumerate(name) if letter == 'P') else 'class'

    found = {}
    for name, meaning in meanings(have).items():
        found.setdefault((meaning, kind(name)), name)
    allowed = {'function': ('function', 'class'), 'class': ('class', 'protocol', 'function'), 'protocol': ('protocol', 'class', 'function')}
    there = {n: next((found[m, k] for k in allowed[kind(n)] if (m, k) in found), None) for n, m in meanings(missing).items()}
    return {n: name for n, name in there.items() if name}


def doubles(mine, apple, old):
    """What iOS 16.5 (`old`) has about types that are described in `mine` too: early forms of Apple's types that iOS 16 keeps for itself.
    An app must get all of such a type from us or nothing, also the functions that are given one or return it."""
    kind = re.compile(r'_\$s.*M[np]$')
    types = set(meanings(n for n in mine if kind.match(n) and not n.startswith(tuple(OWN_TYPES.values()))).values())
    early = {n: m.split(' for ', 1)[1] for n, m in meanings(n for n in old & apple if kind.match(n)).items() if m in types}
    if not early:
        return set()
    modules = {re.match(r'_\$s(\d+)', n)[1] + t.split('.')[0] for n, t in early.items()}
    near = {n for n in old & apple if any(module in n for module in modules)}
    about = re.compile(r'(?<![\w.])(?:%s)(?!\w)' % '|'.join(re.escape(t) for t in sorted(set(early.values()))))
    starts = tuple(n[:-2] for n in early)
    return {n for n in old if n.startswith(starts)} | {n for n, m in meanings(near).items() if about.search(m)}


ENCORE = ROOT / 'prebuilt/EncoreApps16.dylib'
PASSED_ON = ('Network', 'UIKit', 'CoreGraphics', 'HealthKit', 'PhotosUI')       # iOS 16's Swift libraries that EncoreApps16 re-exports


def native(sdk):
    """What those libraries have on iOS 16.5."""
    return {n for name in PASSED_ON for n in re.findall(r"_\$s[\w$.]+", (Path(sdk) / ('usr/lib/swift/libswift%s.tbd' % name)).read_text())}


def encore_names(sdk):
    """What EncoreApps16 has and iOS 16's own libraries do not."""
    return {n for n in exported(ENCORE) if re.match(r'_(\$s|swift_allocate(Metadata|WitnessTable)Pack$|swift_task_isCurrentExecutor$|swift_willThrowTypedImpl$)', n)} - native(sdk)


def replaced(ours, sdk):
    """Types that apps do not get from EncoreApps16 any more, but from EncoreGaps16 (with the names `ours`) or iOS 16: (their number, a
    function that tells whether a meaning is about one of them)"""
    before, kind = exported(ENCORE), re.compile(r'_\$s.*M[np]$')
    gone = {n for n in before if n in ours or n in native(sdk)}
    types = {m.split(' for ', 1)[1] for m in meanings(n for n in gone if kind.match(n)).values()}
    mixed = re.compile(r'(?<![\w.])(?:%s)(?!\w)' % '|'.join(re.escape(t) for t in sorted(types)))
    return len(types), lambda meaning: bool(types and mixed.search(meaning))


def encore_aliases(missing, ours, sdk):
    """{missing name: the name that EncoreApps16 has for it}, except for what is about a type that is replaced"""
    have, (_, other) = exported(ENCORE), replaced(ours, sdk)
    found = pairs({n for n in missing if n.startswith('_$s') and n not in have}, {n for n in have if n.startswith('_$s')})
    says = meanings(found)
    return {n: there for n, there in found.items() if not other(says[n])}
