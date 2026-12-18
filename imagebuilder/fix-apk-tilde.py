#!/usr/bin/env python3
# ImageBuilder apk cannot fetch a local package whose pkgver contains '~'.
# Official packages such as base-files also use '~', and those still install
# from the upstream repository. Only the packages passed on the command line
# are rewritten.
import gzip
import io
import sys
import tarfile
import zlib
from pathlib import Path


def gzip_members(data):
    members = []
    index = 0
    while index < len(data) and data[index : index + 2] == b"\x1f\x8b":
        decomp = zlib.decompressobj(31)
        payload = decomp.decompress(data[index:]) + decomp.flush()
        unused = decomp.unused_data
        used = len(data[index:]) - len(unused)
        if used <= 0:
            break
        members.append((payload, data[index : index + used]))
        index += used
    return members, data[index:]


def pkginfo_from_tar(payload):
    try:
        with tarfile.open(fileobj=io.BytesIO(payload), mode="r:") as tar:
            names = tar.getnames()
            member = None
            for name in (".PKGINFO", "./.PKGINFO"):
                if name in names:
                    member = name
                    break
            if member is None:
                return None
            return tar.extractfile(member).read().decode()
    except tarfile.TarError:
        return None


def field(text, key):
    prefix = key + " = "
    for line in text.splitlines():
        if line.startswith(prefix):
            return line[len(prefix) :]
    return None


def rewrite_apk(path):
    data = path.read_bytes()
    if not data.startswith(b"\x1f\x8b"):
        if "~" not in path.name:
            return
        raise SystemExit(f"{path.name}: '~' in the filename but the package is not a control archive")

    members, tail = gzip_members(data)
    control_at = None
    pkgname = None
    pkgver = None
    for index, (payload, _raw) in enumerate(members):
        text = pkginfo_from_tar(payload)
        if text is None:
            continue
        pkgname = field(text, "pkgname")
        pkgver = field(text, "pkgver")
        control_at = index
        break
    if control_at is None or not pkgname or not pkgver or "~" not in pkgver:
        return

    new_ver = pkgver.replace("~", "-")
    old = pkgver.encode()
    new = new_ver.encode()
    payload, _raw = members[control_at]
    if old not in payload or len(old) != len(new):
        raise SystemExit(f"{path.name}: pkgver {pkgver} is not a same-length string in the control archive")
    chunks = []
    for index, (member, raw) in enumerate(members):
        if index == control_at:
            chunks.append(gzip.compress(member.replace(old, new), mtime=0))
        else:
            chunks.append(raw)
    new_path = path.with_name(f"{pkgname}-{new_ver}.apk")
    new_path.write_bytes(b"".join(chunks) + tail)
    if new_path != path:
        path.unlink()
    print(f"rewrote {path.name} -> {new_path.name}")


def main():
    if len(sys.argv) < 2:
        raise SystemExit(f"usage: {sys.argv[0]} PACKAGE_DIR...")
    for directory in sys.argv[1:]:
        root = Path(directory)
        if not root.is_dir():
            raise SystemExit(f"not a directory: {directory}")
        for path in sorted(root.glob("*.apk")):
            rewrite_apk(path)


if __name__ == "__main__":
    main()
