#!/usr/bin/env python3
"""macOS-only checks for the compiled selected-graph checkpoint helper."""
import shutil, sqlite3, subprocess, sys, tempfile, unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
STORAGE = ROOT / "apple/Sources/LogseqModel/GraphLocalStorage.swift"
HELPER = ROOT / "scripts/ios-selected-graph.swift"
SELECTED = "11111111-1111-4111-8111-111111111111"
DECOY = "22222222-2222-4222-8222-222222222222"
CURRENT = f"Selected_Graph-{SELECTED}"
LEGACY = SELECTED.replace("-", "%2D")
SCHEMA = "CREATE TABLE sync_meta(singleton INTEGER PRIMARY KEY, graph_id TEXT NOT NULL, applied_server_t INTEGER NOT NULL);"

@unittest.skipUnless(sys.platform == "darwin" and shutil.which("swiftc"), "requires macOS Swift")
class SelectedGraphHelperTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.compiled = tempfile.TemporaryDirectory(prefix="ios-selected-graph-compile-")
        cls.addClassCleanup(cls.compiled.cleanup)
        root = Path(cls.compiled.name)
        cache = root / "module-cache"
        cache.mkdir()
        cls.binary = root / "ios-selected-graph"
        env = {"PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "HOME": str(root), "TMPDIR": str(root),
               "CLANG_MODULE_CACHE_PATH": str(cache), "SWIFT_MODULE_CACHE_PATH": str(cache)}
        built = subprocess.run(
            ["swiftc", "-module-cache-path", str(cache), "-o", str(cls.binary), str(STORAGE), str(HELPER)],
            env=env, capture_output=True, text=True, timeout=120)
        if built.returncode != 0:
            raise AssertionError(built.stderr)
    def setUp(self):
        fixture = tempfile.TemporaryDirectory(prefix="ios-selected-graph-case-")
        self.addCleanup(fixture.cleanup)
        self.app = Path(fixture.name) / "app"
        (self.app / "Documents/graphs").mkdir(parents=True)
    def add_graph(self, directory, graph_id=SELECTED, cursor=10):
        folder = self.app / "Documents/graphs" / directory
        folder.mkdir(parents=True, exist_ok=True)
        database = folder / "graph.sqlite"
        connection = sqlite3.connect(database)
        try:
            connection.executescript(SCHEMA)
            connection.execute("INSERT INTO sync_meta VALUES(1, ?, ?)", (graph_id, cursor))
            connection.commit()
        finally:
            connection.close()
        return database
    def sample(self, graph_id=SELECTED):
        return subprocess.run(
            [str(self.binary), str(self.app / "Documents/logseq.sqlite"), graph_id, "Selected Graph"],
            capture_output=True, text=True, timeout=20)
    def test_decoy_and_selected_current_graphs_pick_selected(self):
        self.add_graph(f"Personal-{DECOY}", DECOY, 5)
        self.add_graph(CURRENT, SELECTED, 10)
        result = self.sample()
        self.assertEqual((result.returncode, result.stdout.strip()), (0, "10"), result.stderr)
    def test_migration_rename_is_followed(self):
        legacy = self.add_graph(LEGACY, SELECTED, 10)
        before = self.sample()
        self.assertEqual((before.returncode, before.stdout.strip()), (0, "10"), before.stderr)
        renamed = legacy.parent.rename(self.app / "Documents/graphs" / CURRENT)
        connection = sqlite3.connect(renamed / "graph.sqlite")
        connection.execute("UPDATE sync_meta SET applied_server_t = 11 WHERE singleton = 1")
        connection.commit(); connection.close()
        result = self.sample()
        self.assertEqual((result.returncode, result.stdout.strip()), (0, "11"), result.stderr)
    def test_missing_database_is_rejected_without_creation(self):
        result = self.sample()
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("database is missing", result.stderr)
        self.assertFalse((self.app / "Documents/graphs" / CURRENT).exists())
        self.assertFalse((self.app / "Documents/graphs" / LEGACY).exists())
    def test_wrong_or_empty_graph_id_is_rejected_without_leaking_identity(self):
        self.add_graph(CURRENT, DECOY, 10)
        result = self.sample()
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("graph_id mismatch", result.stderr)
        for value in (SELECTED, DECOY, str(self.app)): self.assertNotIn(value, result.stderr)
        empty = self.sample("")
        self.assertNotEqual(empty.returncode, 0)
        self.assertIn("graph ID is empty", empty.stderr)

if __name__ == "__main__":
    unittest.main()
