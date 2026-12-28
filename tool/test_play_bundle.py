import io
import struct
import zipfile

import play_bundle


def library(align):
    header = bytearray(64)
    header[:6] = b"\x7fELF\x02\x01"
    struct.pack_into("<Q", header, 32, 64)
    struct.pack_into("<HH", header, 54, 56, 1)
    segment = bytearray(56)
    struct.pack_into("<I", segment, 0, play_bundle.PT_LOAD)
    struct.pack_into("<Q", segment, 48, align)
    return bytes(header + segment)


def check(permission="INTERNET", app="org.anthorum.app", align=0x4000, abi="arm64-v8a"):
    file = io.BytesIO()
    with zipfile.ZipFile(file, "w") as bundle:
        bundle.writestr(
            "base/manifest/AndroidManifest.xml",
            f"\x0a{app}\x12android.permission.{permission}\x1a",
        )
        bundle.writestr(f"base/lib/{abi}/libapp.so", library(align))
    with zipfile.ZipFile(file) as bundle:
        return play_bundle.problems(bundle)[0]


def test_a_clean_bundle_passes():
    assert check() == []


def test_permissions_play_refuses_or_asks_about():
    for name in ("REQUEST_INSTALL_PACKAGES", "READ_MEDIA_IMAGES", "FOREGROUND_SERVICE_DATA_SYNC", "ACCESS_FINE_LOCATION"):
        assert len(check(permission=name)) == 1


def test_wrong_app_id_pages_and_processor():
    assert check(app="org.anthorum.app.profiletest")
    assert check(align=0x1000)
    assert check(abi="x86_64")
