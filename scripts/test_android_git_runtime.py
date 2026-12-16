import tempfile
import unittest
import zipfile
from pathlib import Path

from verify_android_git_runtime import main, verify


class AndroidGitRuntimeTest(unittest.TestCase):
    def artifact(self, files):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        path = Path(directory.name) / "app.zip"
        with zipfile.ZipFile(path, "w") as archive:
            for name, data in files.items():
                archive.writestr(name, data)
        return path

    def test_apk_and_bundle_dex_files_are_all_checked(self):
        for files in ({"classes.dex": b"dex\n035\0clean", "classes2.dex": b"dex\n035\0clean"},
                      {"base/dex/classes.dex": b"dex\n035\0clean"}):
            self.assertEqual(len(files), verify(self.artifact(files)))

    def test_rejects_jmx_in_secondary_dex_including_mxbean_annotation(self):
        for marker in (b"Ljavax/management/MXBean;", b"Ljava/lang/management/ManagementFactory;", b"java.lang.management.ManagementFactory"):
            with self.assertRaises(ValueError):
                verify(self.artifact({"classes.dex": b"dex\n035\0clean", "classes2.dex": b"dex\n035\0" + marker}))

    def test_rejects_missing_or_invalid_dex_and_missing_artifacts(self):
        for files in ({"assets/LICENSE.txt": b"license"}, {"classes.dex": b"not dex"}):
            with self.assertRaises(ValueError):
                verify(self.artifact(files))
        with self.assertRaises(ValueError):
            main([])


if __name__ == "__main__":
    unittest.main()
