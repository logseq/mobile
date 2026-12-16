#!/usr/bin/env python3
"""Reject Android artifacts containing JGit's unavailable desktop JMX APIs."""
import re
import sys
import zipfile
from pathlib import Path

DEX = re.compile(r"(?:^|/)classes[0-9]*\.dex$")
FORBIDDEN = (b"Ljavax/management/", b"Ljava/lang/management/", b"javax.management.", b"java.lang.management.")


def verify(path):
    count = 0
    with zipfile.ZipFile(path) as archive:
        for entry in archive.infolist():
            if not entry.is_dir() and DEX.search(entry.filename):
                count += 1
                data = archive.read(entry)
                if not data.startswith(b"dex\n"):
                    raise ValueError(f"{path}: {entry.filename} is not a DEX file")
                if any(marker in data for marker in FORBIDDEN):
                    raise ValueError(f"{path}: desktop JMX reference in {entry.filename}")
    if not count:
        raise ValueError(f"{path}: no DEX files found")
    return count


def main(paths):
    if not paths:
        raise ValueError("No Android artifact supplied")
    for path in paths:
        print(f"Android Git runtime verified: {Path(path).name}, {verify(path)} DEX files")


if __name__ == "__main__":
    try:
        main(sys.argv[1:])
    except (OSError, ValueError, zipfile.BadZipFile) as error:
        print(error, file=sys.stderr)
        sys.exit(1)
