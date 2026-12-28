#!/usr/bin/env python3
"""Verify release AAB/APK native libraries load on 16 KB Android devices.

Every native library must have 16 KB-aligned ELF64 LOAD segments, and each
base ABI directory must contain liblogseq_core.so and liblogseq_jni.so.
"""

import argparse
import struct
import zipfile


REQUIRED_LIBRARIES = ("liblogseq_core.so", "liblogseq_jni.so")
ABI_MACHINES = {"arm64-v8a": 183, "x86_64": 62}


def base_layouts(archive_path):
    path = str(archive_path).lower()
    if path.endswith(".aab"):
        return ("base/lib",)
    if path.endswith(".apk"):
        return ("lib",)
    return ("base/lib", "lib")


def base_library_location(member, layouts):
    parts = member.split("/")
    if len(parts) == 4 and parts[0] == "base" and parts[1] == "lib" and all(parts):
        location = "base/lib", parts[2], parts[3]
    elif len(parts) == 3 and parts[0] == "lib" and all(parts):
        location = "lib", parts[1], parts[2]
    else:
        return None
    return location if location[0] in layouts else None


def verify(archive_path):
    libraries = 0
    failures = []
    base_libraries = {}
    layouts = base_layouts(archive_path)
    with zipfile.ZipFile(archive_path) as archive:
        for member in archive.namelist():
            if not member.endswith(".so"):
                continue
            libraries += 1
            location = base_library_location(member, layouts)
            abi = None
            if location:
                root, abi, name = location
                base_libraries.setdefault((root, abi), set()).add(name)
            expected_machine = ABI_MACHINES.get(abi) if abi else None
            data = archive.read(member)
            # The supported arm64-v8a and x86_64 ABIs both use little-endian ELF64.
            if data[:6] != b"\x7fELF\x02\x01":
                failures.append(f"{member}: expected little-endian ELF64")
                continue
            if expected_machine is not None and len(data) >= 20:
                machine = struct.unpack_from("<H", data, 18)[0]
                if machine != expected_machine:
                    failures.append(
                        f"{member}: ELF e_machine {machine} does not match ABI {abi} "
                        f"(expected {expected_machine})"
                    )
            table = struct.unpack_from("<Q", data, 32)[0]
            entry_size, count = struct.unpack_from("<HH", data, 54)
            alignments = []
            for index in range(count):
                entry = table + index * entry_size
                if struct.unpack_from("<I", data, entry)[0] != 1:  # PT_LOAD
                    continue
                offset, address = struct.unpack_from("<QQ", data, entry + 8)
                alignment = struct.unpack_from("<Q", data, entry + 48)[0]
                alignments.append(alignment)
                if alignment < 16384 or (offset - address) % 16384:
                    failures.append(f"{member}: LOAD segment is not 16 KB aligned (alignment={alignment})")
            if not alignments:
                failures.append(f"{member}: no LOAD segments")
            else:
                print(f"{member}: minimum LOAD alignment {min(alignments)} bytes")
    if not libraries:
        failures.append("Release archive contains no native libraries")
    for (root, abi), names in sorted(base_libraries.items()):
        for library in REQUIRED_LIBRARIES:
            if library not in names:
                failures.append(
                    f"{root}/{abi}/{library}: missing required base native library"
                )
    if libraries and not base_libraries:
        failures.append("Release archive contains no base native libraries")
    if failures:
        raise SystemExit("\n".join(failures))
    print(f"Verified {libraries} native libraries for 16 KB page alignment.")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("archive", help="Signed release AAB or APK")
    verify(parser.parse_args().archive)
