#!/usr/bin/env python3
# ImageBuilder's apk cannot fetch a local package whose version contains '~'.
# luci git versions look like 26.347.64163~814e9de. Rewrite that to a dash
# before the index is built, so the filename and pkgver stay in agreement.
import gzip
import io
import re
import sys
import tarfile
import zlib
from pathlib import Path

VERSION_RE = re.compile(r"^(?P<name>.+)-(?P<ver>\d[\d.]*~[0-9A-Fa-f]+)\.apk$")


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


def rewrite_control(payload, old_ver, new_ver):
    try:
        with tarfile.open(fileobj=io.BytesIO(payload), mode="r:") as tar:
            names = tar.getnames()
    except tarfile.TarError:
        return None
    if ".PKGINFO" not in names and "./.PKGINFO" not in names:
        return None
    old = old_ver.encode()
    new = new_ver.encode()
    if len(old) != len(new) or old not in payload:
        raise SystemExit(f"control archive has no same-length version {old_ver}")
    return payload.replace(old, new)


def rewrite_apk(path):
    match = VERSION_RE.match(path.name)
    if not match:
        raise SystemExit(f"cannot parse '~' version in {path.name}")
    old_ver = match.group("ver")
    new_ver = old_ver.replace("~", "-")
    new_path = path.with_name(f"{match.group('name')}-{new_ver}.apk")
    data = path.read_bytes()
    if data.startswith(b"\x1f\x8b"):
        members, tail = gzip_members(data)
        replaced = False
        chunks = []
        for payload, raw in members:
            updated = rewrite_control(payload, old_ver, new_ver)
            if updated is None:
                chunks.append(raw)
                continue
            chunks.append(gzip.compress(updated, mtime=0))
            replaced = True
        if not replaced:
            raise SystemExit(f"{path.name}: no .PKGINFO member to rewrite")
        new_path.write_bytes(b"".join(chunks) + tail)
    else:
        old = old_ver.encode()
        new = new_ver.encode()
        if old not in data:
            raise SystemExit(f"{path.name}: version {old_ver} not found inside package")
        new_path.write_bytes(data.replace(old, new))
    path.unlink()
    print(f"rewrote {path.name} -> {new_path.name}")
    return new_path


def main():
    if len(sys.argv) != 2:
        raise SystemExit(f"usage: {sys.argv[0]} PACKAGES_DIR")
    directory = Path(sys.argv[1])
    found = False
    for path in sorted(directory.glob("*.apk")):
        if "~" not in path.name:
            continue
        found = True
        rewrite_apk(path)
    if not found:
        print("no apk versions contain '~'")


if __name__ == "__main__":
    main()
