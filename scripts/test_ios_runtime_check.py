"""Offline regression tests for the simulator runtime result-file launcher."""
from contextlib import redirect_stdout
import importlib.util
import io
import os
from pathlib import Path
from types import SimpleNamespace
import subprocess
import tempfile
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
RUNNER_PATH = ROOT / "apple/Tests/UI/run-simulator-runtime-check.py"


def load_runner():
    spec = importlib.util.spec_from_file_location("run_simulator_runtime_check", RUNNER_PATH)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


runner = load_runner()


class FakeClock:
    def __init__(self, result_file, statuses):
        self.result_file = result_file
        self.statuses = sorted(statuses, key=lambda item: item[0])
        self.elapsed = 0.0

    def monotonic(self):
        return self.elapsed

    def sleep(self, seconds):
        self.elapsed += seconds
        if self.elapsed > 130:
            raise AssertionError("virtual time exceeded 130 seconds")
        while self.statuses and self.statuses[0][0] <= self.elapsed:
            _, status = self.statuses.pop(0)
            self.result_file.write_text(status)


class StuckLauncher:
    def __init__(self):
        self.killed = False

    def __enter__(self):
        return self

    def __exit__(self, exc_type, exc_value, traceback):
        return False

    def poll(self):
        return None

    def kill(self):
        self.killed = True

    def wait(self, *args, **kwargs):
        raise AssertionError("launch_with_result_file waited synchronously for simctl")


class FakeSubprocess:
    TimeoutExpired = subprocess.TimeoutExpired
    CalledProcessError = subprocess.CalledProcessError

    def __init__(self, container, launcher):
        self.container = container
        self.launcher = launcher

    def run(self, arguments, **kwargs):
        if arguments[:3] != ["xcrun", "simctl", "get_app_container"]:
            raise AssertionError(f"Unexpected synchronous command: {arguments}")
        return SimpleNamespace(stdout=f"{self.container}\n")

    def Popen(self, arguments, **kwargs):
        return self.launcher


class RuntimeResultFileTests(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory(prefix="logseq-runtime-check-")
        self.addCleanup(temporary.cleanup)
        self.container = Path(temporary.name) / "data"
        self.caches = self.container / "Library/Caches"
        self.caches.mkdir(parents=True)
        self.stale_result = self.caches / "runtime-check-result.txt"
        self.stale_result.write_text("RUNTIME_CHECK_COMPLETE")
        self.result_file = self.caches / "current-result.txt"
        self.launcher = StuckLauncher()
        self.process = FakeSubprocess(self.container, self.launcher)

    def launch(self, statuses=(), timeout=30):
        self.clock = FakeClock(self.result_file, statuses)
        self.output = io.StringIO()
        environment = {"LOGSEQ_TEST_MODE": "offline"}
        with patch.object(runner, "subprocess", self.process), \
             patch.object(runner, "time", self.clock), \
             redirect_stdout(self.output):
            return runner.launch_with_result_file(
                "booted", "com.logseq.logseq.RuntimeCheck", environment,
                self.result_file.name, timeout,
            )

    def assert_cleaned_up(self):
        self.assertTrue(self.launcher.killed)
        self.assertFalse(self.result_file.exists())
        self.assertEqual(self.stale_result.read_text(), "RUNTIME_CHECK_COMPLETE")

    def test_running_then_complete_succeeds_after_launch_budget(self):
        statuses = [(50, "RUNTIME_CHECK_RUNNING"), (70, "RUNTIME_CHECK_COMPLETE")]
        self.launch(statuses)
        self.assertEqual(self.output.getvalue(), "RUNTIME_CHECK_COMPLETE\n")
        self.assertGreaterEqual(self.clock.elapsed, 70)
        self.assertLess(self.clock.elapsed, 130)
        self.assert_cleaned_up()

    def test_failed_after_running_propagates_with_message(self):
        statuses = [(50, "RUNTIME_CHECK_RUNNING"), (70, "RUNTIME_CHECK_FAILED: boom")]
        with self.assertRaisesRegex(SystemExit, "RUNTIME_CHECK_FAILED: boom"):
            self.launch(statuses)
        self.assertGreaterEqual(self.clock.elapsed, 70)
        self.assert_cleaned_up()

    def test_absent_result_hits_launch_timeout(self):
        with self.assertRaisesRegex(SystemExit, "launch timed out after 60 seconds"):
            self.launch()
        self.assertGreaterEqual(self.clock.elapsed, 60)
        self.assertLess(self.clock.elapsed, 90)
        self.assert_cleaned_up()

    def test_running_alone_hits_app_timeout(self):
        with self.assertRaisesRegex(
            SystemExit,
            r"did not finish within 30 seconds \(last status: RUNTIME_CHECK_RUNNING\)",
        ):
            self.launch([(50, "RUNTIME_CHECK_RUNNING")])
        self.assertGreaterEqual(self.clock.elapsed, 80)
        self.assertLess(self.clock.elapsed, 105)
        self.assert_cleaned_up()

    def test_supplied_container_skips_lookup(self):
        self.clock = FakeClock(self.result_file, [(0, "RUNTIME_CHECK_COMPLETE")])
        with patch.object(runner, "subprocess", self.process), \
             patch.object(self.process, "run", side_effect=AssertionError("unexpected lookup")), \
             patch.object(runner, "time", self.clock), \
             redirect_stdout(io.StringIO()):
            runner.launch_with_result_file(
                "booted", "com.logseq.logseq.RuntimeCheck", {}, self.result_file.name, 30,
                self.container,
            )
        self.assertTrue(self.launcher.killed)
        self.assertFalse(self.result_file.exists())


    def test_container_lookup_timeout_keeps_result_mode_message(self):
        self.clock = FakeClock(self.result_file, ())
        with patch.object(runner, "subprocess", self.process), \
             patch.object(self.process, "run", side_effect=subprocess.TimeoutExpired(["xcrun"], 60)), \
             patch.object(runner, "time", self.clock), \
             redirect_stdout(io.StringIO()):
            with self.assertRaises(SystemExit) as raised:
                runner.launch_with_result_file(
                    "booted", "com.logseq.logseq.RuntimeCheck", {}, self.result_file.name, 30,
                )
        self.assertEqual(
            str(raised.exception),
            "Simulator app container lookup timed out after 60 seconds",
        )


class ArtifactCollectionTests(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory(prefix="logseq-runtime-artifacts-")
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)
        self.container = self.root / "data"
        self.documents = self.container / "Documents"
        self.caches = self.container / "Library/Caches"
        self.documents.mkdir(parents=True)
        self.caches.mkdir(parents=True)
        self.destination = self.root / "artifacts"

    def test_collects_only_new_or_changed_screenshots_and_all_current_logs(self):
        stale = self.documents / "stale.png"
        rewritten = self.documents / "rewritten.png"
        stale.write_bytes(b"old-stale")
        rewritten.write_bytes(b"old-data")
        (self.caches / "interaction-debug.log").write_text("first session\n")
        baseline = runner.screenshot_states(self.container)

        fresh = self.documents / "fresh.png"
        fresh.write_bytes(b"new-fresh")
        rewritten.write_bytes(b"new-data")
        info = rewritten.stat()
        os.utime(rewritten, ns=(info.st_atime_ns, info.st_mtime_ns + 1_000_000_000))
        with (self.caches / "interaction-debug.log").open("a") as handle:
            handle.write("second session\n")
        (self.caches / "interaction-debug.previous.log").write_text("rotated session\n")
        self.destination.mkdir()
        existing = self.destination / "existing.png"
        existing.write_bytes(b"keep-existing")

        runner.collect_artifacts(self.container, self.destination, baseline)

        self.assertEqual((self.destination / "fresh.png").read_bytes(), b"new-fresh")
        self.assertEqual((self.destination / "rewritten.png").read_bytes(), b"new-data")
        self.assertFalse((self.destination / "stale.png").exists())
        self.assertTrue(stale.exists())
        self.assertEqual(existing.read_bytes(), b"keep-existing")
        self.assertEqual((self.destination / "interaction-debug.log").read_text(), "first session\nsecond session\n")
        self.assertEqual((self.destination / "interaction-debug.previous.log").read_text(), "rotated session\n")

    def test_failed_launch_with_no_new_files_keeps_destination_clean(self):
        stale = self.documents / "stale.png"
        stale.write_bytes(b"old-stale")
        (self.caches / "interaction-debug.log").write_text("cumulative log\n")
        baseline = runner.screenshot_states(self.container)

        runner.collect_artifacts(self.container, self.destination, baseline)

        self.assertEqual(sorted(path.name for path in self.destination.iterdir()), ["interaction-debug.log"])
        self.assertTrue(stale.exists())


if __name__ == "__main__":
    unittest.main()
