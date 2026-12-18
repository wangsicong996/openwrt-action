#!/usr/bin/env python3
# apk opens {name}-{version}.apk using the version stored inside the package.
# These luci packages store 26.347.64163~814e9de. The file that arrives for
# assembly is named 26.347.64163.814e9de.apk. Put the '~' back in the filename.
# The package bytes stay unchanged: the version sits in compressed data, and
# rewriting it would break the package hash.
import re
import sys
from pathlib import Path

DOT_RE = re.compile(
    r"^(?P<name>.+)-(?P<num>\d[\d.]*)\.(?P<hash>[0-9a-fA-F]{7,})\.apk$"
)


def rewrite_apk(path):
    match = DOT_RE.match(path.name)
    if not match:
        return
    new_path = path.with_name(
        f"{match.group('name')}-{match.group('num')}~{match.group('hash')}.apk"
    )
    if new_path.exists():
        raise SystemExit(f"{path.name}: {new_path.name} already exists")
    path.rename(new_path)
    print(f"renamed {path.name} -> {new_path.name}")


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
