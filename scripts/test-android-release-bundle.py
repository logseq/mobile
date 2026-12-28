#!/usr/bin/env python3
"""Regression tests for scripts/verify-android-release-bundle.py."""

import struct
import subprocess
import sys
import tempfile
import unittest
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
VERIFIER = ROOT / "scripts/verify-android-release-bundle.py"
CORE = "liblogseq_core.so"
JNI = "liblogseq_jni.so"
MACHINES = {"arm64-v8a": 183, "x86_64": 62}
ELF_MAGIC = b"\x7fELF\x02\x01"


def elf(machine=183, alignment=16384, offset=0):
    header = bytearray(64)
    header[:len(ELF_MAGIC)] = ELF_MAGIC
    struct.pack_into("<HHI", header, 16, 3, machine, 1)
    struct.pack_into("<Q", header, 32, 64)
    struct.pack_into("<HHH", header, 52, 64, 56, 1)
    segment = bytearray(56)
    struct.pack_into("<IIQQ", segment, 0, 1, 5, offset, 0)
    size = 120 - offset if offset < 120 else 1
    struct.pack_into("<QQQ", segment, 32, size, size, alignment)
    return bytes(header + segment)


class VerifyAndroidReleaseBundleTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory(prefix="logseq-bundle-verifier-")
        self.addCleanup(temp.cleanup)
        self.dir = Path(temp.name)

    def run_verifier(self, name, members):
        path = self.dir / name
        with zipfile.ZipFile(path, "w", compression=zipfile.ZIP_STORED) as archive:
            for member, data in members.items():
                archive.writestr(member, data)
        return subprocess.run(
            [sys.executable, str(VERIFIER), str(path)],
            text=True,
            stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT,
        )

    def test_accepts_complete_base_pairs_and_extensionless_layouts(self):
        cases = [
            (f"valid-{ext}-{abi}.{ext}", f"{root}/{abi}", elf(machine=machine))
            for ext, root in (
                ("aab", "base/lib"),
                ("AAB", "base/lib"),
                ("apk", "lib"),
                ("APK", "lib"),
            )
            for abi, machine in MACHINES.items()
        ]
        cases += [
            ("extensionless-aab-layout", "base/lib/arm64-v8a", elf()),
            ("extensionless-apk-layout", "lib/x86_64", elf(machine=62)),
        ]
        for name, base, library in cases:
            with self.subTest(case=name):
                result = self.run_verifier(
                    name, {f"{base}/{CORE}": library, f"{base}/{JNI}": library}
                )
                self.assertEqual(result.returncode, 0, result.stdout)
                self.assertIn("Verified 2 native libraries", result.stdout)
                self.assertIn(f"{base}/{CORE}", result.stdout)
                self.assertIn(f"{base}/{JNI}", result.stdout)

    def test_rejects_incomplete_invalid_and_misrooted_payloads(self):
        core = "base/lib/arm64-v8a/" + CORE
        jni = "base/lib/arm64-v8a/" + JNI
        no_base = "Release archive contains no base native libraries"
        misaligned = "LOAD segment is not 16 KB aligned"
        cases = [
            ("split-abis.aab", {core: elf(183), "base/lib/x86_64/" + JNI: elf(62)},
             ["base/lib/arm64-v8a/" + JNI + ": missing required base native library",
              "base/lib/x86_64/" + CORE + ": missing required base native library"]),
            ("split-base-feature.aab", {core: elf(), "feature/lib/arm64-v8a/" + JNI: elf()},
             [jni + ": missing required base native library"]),
            ("assets-aab.aab", {"base/assets/lib/arm64-v8a/" + CORE: elf(),
                                "base/assets/lib/arm64-v8a/" + JNI: elf()}, [no_base]),
            ("assets-apk.apk", {"assets/lib/arm64-v8a/" + CORE: elf(),
                                "assets/lib/arm64-v8a/" + JNI: elf()}, [no_base]),
            ("wrong-root-only.aab", {"lib/arm64-v8a/" + CORE: elf(),
                                     "lib/arm64-v8a/" + JNI: elf()}, [no_base]),
            ("wrong-root-only.apk", {core: elf(), jni: elf()}, [no_base]),
            ("wrong-root-only.AAB", {"lib/arm64-v8a/" + CORE: elf(),
                                     "lib/arm64-v8a/" + JNI: elf()}, [no_base]),
            ("wrong-root-only.APK", {core: elf(), jni: elf()}, [no_base]),
            ("unaligned.aab", {core: elf(), jni: elf(alignment=4096)},
             [jni + ": " + misaligned]),
            ("misaligned-offset.aab", {core: elf(), jni: elf(offset=8192)},
             [jni + ": " + misaligned]),
            ("unaligned-extra.aab",
             {core: elf(), jni: elf(), "base/assets/extra.so": elf(alignment=4096)},
             ["base/assets/extra.so: " + misaligned]),
            ("empty.aab", {"base/manifest/AndroidManifest.xml": b"<manifest/>"},
             ["Release archive contains no native libraries"]),
            ("invalid-elf.aab", {core: b"not an elf", jni: elf()},
             [core + ": expected little-endian ELF64"]),
        ]
        for abi, machine in MACHINES.items():
            for ext, root in (("aab", "base/lib"), ("apk", "lib")):
                base = f"{root}/{abi}"
                missing = [
                    f"{base}/{name}: missing required base native library"
                    for name in (CORE, JNI)
                ]
                wrong_machine = 62 if machine == 183 else 183
                cases += [
                    (f"missing-core-{ext}-{abi}.{ext}",
                     {f"{base}/{JNI}": elf(machine)}, missing[:1]),
                    (f"missing-jni-{ext}-{abi}.{ext}",
                     {f"{base}/{CORE}": elf(machine)}, missing[1:]),
                    (f"unrelated-{ext}-{abi}.{ext}",
                     {f"{base}/libother.so": elf(machine)}, missing),
                    (f"wrong-machine-{ext}-{abi}.{ext}",
                     {f"{base}/{CORE}": elf(wrong_machine),
                      f"{base}/{JNI}": elf(machine)},
                     [f"{base}/{CORE}: ELF e_machine {wrong_machine} does not match ABI {abi} "
                      f"(expected {machine})"]),
                ]
        for name, members, expected in cases:
            with self.subTest(case=name):
                result = self.run_verifier(name, members)
                self.assertNotEqual(result.returncode, 0, result.stdout)
                for message in expected:
                    self.assertIn(message, result.stdout)


if __name__ == "__main__":
    unittest.main()
