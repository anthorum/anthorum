#!/usr/bin/env python3
"""Package the unsigned iOS build as an .ipa for iPadOS 15 devices.

The owner's iPad mini 4 stops at iPadOS 15.8.8 and Xcode 27 cannot deploy
there, so the release ships TyLog-ios15-unsigned.ipa: the same Runner.app,
built on the CI runner's Xcode 16.4, with its own bundle id so it installs
next to (never over) an older TyLog on the iPad. The owner signs and installs
it with a free Apple ID through Sideloadly (docs/ios-legacy.md).

The build fails here if any binary in the bundle needs a newer iOS than
MAX_MINOS, so a toolchain or plugin bump cannot quietly drop the iPad.

Usage: package_ios_legacy.py <Runner.app> <out.ipa>
"""

import plistlib
import shutil
import struct
import sys
import tempfile
import zipfile
from pathlib import Path

MAX_MINOS = (15, 0)
BUNDLE_ID = "org.anthorum.app.legacy"
DISPLAY_NAME = "Anthorum 15"

LC_VERSION_MIN_IPHONEOS = 0x25
LC_BUILD_VERSION = 0x32
MH_MAGIC_64 = 0xFEEDFACF
FAT_MAGIC = 0xCAFEBABE


def _version(packed):
    return (packed >> 16, (packed >> 8) & 0xFF)


def _thin_minos(data, offset):
    magic, = struct.unpack_from("<I", data, offset)
    if magic != MH_MAGIC_64:
        return None
    ncmds, = struct.unpack_from("<I", data, offset + 16)
    pos = offset + 32
    for _ in range(ncmds):
        cmd, size = struct.unpack_from("<II", data, pos)
        if cmd == LC_BUILD_VERSION:
            return _version(struct.unpack_from("<I", data, pos + 12)[0])
        if cmd == LC_VERSION_MIN_IPHONEOS:
            return _version(struct.unpack_from("<I", data, pos + 8)[0])
        pos += size
    return None


def minos(path):
    """Highest minimum OS of a Mach-O file (any slice), or None if not Mach-O."""
    data = path.read_bytes()
    if len(data) < 32:
        return None
    if struct.unpack_from(">I", data, 0)[0] == FAT_MAGIC:
        count, = struct.unpack_from(">I", data, 4)
        found = [
            _thin_minos(data, struct.unpack_from(">I", data, 8 + i * 20 + 8)[0])
            for i in range(count)
        ]
        found = [v for v in found if v]
        return max(found) if found else None
    return _thin_minos(data, 0)


def main(app, out):
    app, out = Path(app), Path(out)
    with tempfile.TemporaryDirectory() as tmp:
        payload = Path(tmp) / "Payload"
        bundle = payload / app.name
        shutil.copytree(app, bundle, symlinks=True)

        info_path = bundle / "Info.plist"
        info = plistlib.loads(info_path.read_bytes())
        declared = tuple(int(x) for x in info["MinimumOSVersion"].split(".")[:2])
        problems = []
        if declared > MAX_MINOS:
            problems.append(f"Info.plist MinimumOSVersion {info['MinimumOSVersion']}")
        for f in sorted(bundle.rglob("*")):
            if f.is_file() and not f.is_symlink():
                v = minos(f)
                if v and v > MAX_MINOS:
                    problems.append(f"{f.relative_to(bundle)} minos {v[0]}.{v[1]}")
        if problems:
            print("FAIL: the iPadOS 15 build needs a newer iOS:", *problems, sep="\n  ")
            return 1

        info["CFBundleIdentifier"] = BUNDLE_ID
        info["CFBundleDisplayName"] = DISPLAY_NAME
        info_path.write_bytes(plistlib.dumps(info))

        out.parent.mkdir(parents=True, exist_ok=True)
        with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED) as z:
            for f in sorted(payload.parent.rglob("*")):
                rel = f.relative_to(payload.parent)
                if f.is_symlink():
                    zi = zipfile.ZipInfo(str(rel))
                    zi.external_attr = 0o120777 << 16
                    z.writestr(zi, str(f.readlink()))
                elif f.is_file():
                    z.write(f, rel)
    print(f"OK: {out} (minimum iOS {info['MinimumOSVersion']}, id {BUNDLE_ID})")
    return 0


if __name__ == "__main__":
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    sys.exit(main(sys.argv[1], sys.argv[2]))
