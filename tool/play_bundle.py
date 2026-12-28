#!/usr/bin/env python3
"""Check an Android App Bundle before it goes to Google Play.

    python3 tool/play_bundle.py <file.aab>

Play refuses, or asks a declaration for, what this looks for: the app's own
updater, photo access, foreground services, location, and native libraries that a phone
with 16 KB memory pages cannot load (docs/google-play.md).
"""
import re
import struct
import sys
import zipfile

APP_ID = "org.anthorum.app"
PAGE = 16 * 1024
FORBIDDEN = (
    "REQUEST_INSTALL_PACKAGES",
    "READ_MEDIA_IMAGES",
    "READ_MEDIA_VIDEO",
    "READ_EXTERNAL_STORAGE",
    "MANAGE_EXTERNAL_STORAGE",
    "FOREGROUND_SERVICE",
    "ACCESS_FINE_LOCATION",
    "ACCESS_COARSE_LOCATION",
    "ACCESS_BACKGROUND_LOCATION",
)
PT_LOAD = 1


def permissions(manifest):
    """Android permission names in a bundle's (protobuf) manifest."""
    return {
        name.decode()
        for name in re.findall(rb"android\.permission\.([A-Z][A-Z0-9_]+)", manifest)
    }


def load_alignment(elf):
    """The smallest alignment of a 64-bit little-endian library's segments."""
    if elf[:6] != b"\x7fELF\x02\x01":
        raise ValueError("not a 64-bit library")
    offset = struct.unpack_from("<Q", elf, 32)[0]
    size, count = struct.unpack_from("<HH", elf, 54)
    return min(
        struct.unpack_from("<Q", elf, start + 48)[0]
        for start in range(offset, offset + size * count, size)
        if struct.unpack_from("<I", elf, start)[0] == PT_LOAD
    )


def problems(bundle):
    found = []
    manifest = bundle.read("base/manifest/AndroidManifest.xml")
    if APP_ID.encode() not in manifest or f"{APP_ID}.".encode() + b"profiletest" in manifest:
        found.append(f"the app ID is not {APP_ID}")
    asked = permissions(manifest)
    for name in sorted(asked):
        if name.startswith(FORBIDDEN):
            found.append(f"the manifest names android.permission.{name}")
    libraries = [n for n in bundle.namelist() if re.match(r"base/lib/.+\.so$", n)]
    if not libraries:
        found.append("no native libraries")
    for name in libraries:
        if not name.startswith("base/lib/arm64-v8a/"):
            found.append(f"{name} is not for 64-bit ARM")
        elif load_alignment(bundle.read(name)) < PAGE:
            found.append(f"{name} is not aligned for 16 KB memory pages")
    return found, asked


def main():
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    with zipfile.ZipFile(sys.argv[1]) as bundle:
        found, asked = problems(bundle)
    print("Permissions: " + ", ".join(sorted(asked)))
    for problem in found:
        print(f"FAIL: {problem}", file=sys.stderr)
    if found:
        sys.exit(1)
    print(f"ok: {sys.argv[1]} is ready for Google Play")


if __name__ == "__main__":
    main()
