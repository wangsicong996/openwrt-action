#!/usr/bin/env python3
# apk installs a local package by opening {name}-{version}.apk, using the
# version stored inside the package. These luci packages record
# 26.347.64163~814e9de, but the file that arrives for assembly is named
# 26.347.64163.814e9de.apk. Rewrite both to a dash so they match.
import gzip
import io
import re
import sys
import tarfile
import zlib
from pathlib import Path

NAME_RE = re.compile(
    r"^(?P<name>.+)-(?P<num>\d[\d.]*)[.~](?P<hash>[0-9A-Fa-f]{7,})\.apk$"
)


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


def is_control_tar(payload):
    try:
        with tarfile.open(fileobj=io.BytesIO(payload), mode="r:") as tar:
            names = tar.getnames()
    except tarfile.TarError:
        return False
    return ".PKGINFO" in names or "./.PKGINFO" in names


def rewrite_apk(path):
    match = NAME_RE.match(path.name)
    if not match:
        return
    old = f"{match.group('num')}~{match.group('hash')}".encode()
    new = f"{match.group('num')}-{match.group('hash')}".encode()
    new_path = path.with_name(
        f"{match.group('name')}-{match.group('num')}-{match.group('hash')}.apk"
    )
    data = path.read_bytes()

    if data.startswith(b"\x1f\x8b"):
        members, tail = gzip_members(data)
        changed = False
        chunks = []
        controls = [is_control_tar(payload) for payload, _raw in members]
        for (payload, raw), control in zip(members, controls):
            if old not in payload:
                chunks.append(raw)
                continue
            if any(controls) and not control:
                chunks.append(raw)
                continue
            chunks.append(gzip.compress(payload.replace(old, new), mtime=0))
            changed = True
        if not changed:
            raise SystemExit(f"{path.name}: version {old.decode()} is not inside the package")
        written = b"".join(chunks) + tail
    else:
        if old not in data:
            raise SystemExit(f"{path.name}: version {old.decode()} is not inside the package")
        written = data.replace(old, new)

    new_path.write_bytes(written)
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
