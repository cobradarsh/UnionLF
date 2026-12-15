#!/usr/bin/env python3
"""Check the actual .deb payload, including slices and process filters."""
import argparse
import io
import plistlib
from pathlib import Path
import subprocess
import tarfile
import tempfile

parser = argparse.ArgumentParser()
parser.add_argument("package", type=Path)
parser.add_argument("--release", action="store_true")
args = parser.parse_args()
archive = args.package.read_bytes()
assert archive[:8] == b"!<arch>\n", "not a Debian ar archive"
members = {}
offset = 8
while offset < len(archive):
    header = archive[offset:offset + 60]
    assert len(header) == 60 and header[58:60] == b"`\n", "invalid ar header"
    size = int(header[48:58])
    payload = archive[offset + 60:offset + 60 + size]
    assert len(payload) == size, "truncated ar member"
    members[header[:16].decode().strip().rstrip("/")] = payload
    offset += 60 + size + size % 2

def files(prefix):
    content = next(value for name, value in members.items() if name.startswith(prefix))
    with tarfile.open(fileobj=io.BytesIO(content), mode="r:*") as tar:
        return {entry.name.removeprefix("./"): tar.extractfile(entry).read()
                for entry in tar.getmembers() if entry.isfile()}

data = files("data.tar")
control_files = files("control.tar")
control = control_files["control"].decode()
assert control_files["preinst"] == Path("layout/DEBIAN/preinst").read_bytes()
# Plus build: its own package name, replacing upstream's, arm64e only, RootHide layout.
assert "Package: com.adarsh.auraglassplus\n" in control
assert "Architecture: iphoneos-arm64e\n" in control
assert "Name: Aura Glass Plus\n" in control
for field in ("Conflicts", "Replaces", "Provides"):
    line = next(line for line in control.splitlines() if line.startswith(field + ":"))
    assert "io.github.ratnik00.auraglass" in line, f"{field} must name the upstream package"
assert "rootless-compat" not in control
if args.release:
    version = next(line for line in control.splitlines() if line.startswith("Version:"))
    assert "+debug" not in version, "debug version in release package"
    # the About page shows LG_PLUS_VERSION; it has to be the version of the package it is in
    import re
    shown = re.search(r'#define LG_PLUS_VERSION "([^"]+)"', Path("LGVersion.h").read_text()).group(1)
    assert version == "Version: " + shown, f"LGVersion.h says {shown}, the package says {version}"
    assert f"Version: {shown}\n" in Path("control").read_text(), "LGVersion.h and the control file disagree"

root = "Library/"
dynamic = root + "MobileSubstrate/DynamicLibraries/"
bundle = root + "PreferenceBundles/AuraGlassPrefs.bundle/"
required = {bundle + name for name in ("Info.plist", "AuraGlassPrefs", "Root.plist", "Presets.plist", "Section.plist", "icon.png", "icon@2x.png", "icon@3x.png")}
for language in ("en", "uk", "be", "pl"):
    resource = f"{language}.lproj/Localizable.strings"
    required.add(bundle + resource)
    for_strings = ["plutil", "-convert", "xml1", "-o", "-", "-"]
    bundled = subprocess.check_output(for_strings, input=data[bundle + resource])
    source = subprocess.check_output(for_strings, input=Path("Preferences/Resources", resource).read_bytes())
    assert plistlib.loads(bundled) == plistlib.loads(source), f"translation mismatch: {language}"
required.add(root + "PreferenceLoader/Preferences/AuraGlass.plist")
filters = {"AuraGlass": "com.apple.springboard", "AuraGlassSpotlight": "com.apple.Spotlight", "AuraGlassRenderer": "com.apple.backboardd"}
for name, process in filters.items():
    required.update({dynamic + name + ".dylib", dynamic + name + ".plist"})
    filter_data = data[dynamic + name + ".plist"]
    if not args.release:
        filter_data = subprocess.check_output(["plutil", "-convert", "xml1", "-o", "-", "-"], input=filter_data)
    assert plistlib.loads(filter_data)["Filter"]["Bundles"] == [process]
doc = "usr/share/doc/com.adarsh.auraglassplus/"
required.update({doc + "LICENSE", doc + "copyright"})
assert set(data) == required, f"unexpected/missing payload: {set(data) ^ required}"
assert data[doc + "LICENSE"] == Path("LICENSE").read_bytes()
assert plistlib.loads(data[bundle + "Info.plist"])["NSPrincipalClass"] == "LGSettingsController"
with tempfile.TemporaryDirectory(prefix="auraglass-package-") as temporary:
    for name in [dynamic + module + ".dylib" for module in filters] + [bundle + "AuraGlassPrefs"]:
        binary = Path(temporary) / Path(name).name
        binary.write_bytes(data[name])
        slices = subprocess.check_output(["xcrun", "lipo", "-archs", str(binary)], text=True).split()
        assert set(slices) == {"arm64e"}, f"unexpected slices: {name}: {slices}"
print("package manifest: passed")
