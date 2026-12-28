#!/usr/bin/env python3
"""Loopback regression checks for scripts/test-ios-sync-recovery.py."""
import base64
import importlib.util
from pathlib import Path
import socket
import subprocess
import sys
import threading
import time
import unittest
from unittest.mock import patch
import urllib.parse

ROOT = Path(__file__).resolve().parents[1]
SCRIPT = ROOT / "scripts/test-ios-sync-recovery.py"


def load_recovery():
    spec = importlib.util.spec_from_file_location("recovery_script_under_test", SCRIPT)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def connect(command):
    url = next(argument for argument in command if argument.startswith("ws://"))
    parsed = urllib.parse.urlsplit(url)
    sock = socket.create_connection((parsed.hostname, parsed.port), timeout=5)
    key = base64.b64encode(b"0123456789abcdef").decode()
    sock.sendall((
        f"GET {parsed.path} HTTP/1.1\r\nHost: {parsed.hostname}:{parsed.port}\r\n"
        "Upgrade: websocket\r\nConnection: Upgrade\r\n"
        f"Sec-WebSocket-Key: {key}\r\nSec-WebSocket-Version: 13\r\n\r\n"
    ).encode())
    response = b""
    while b"\r\n\r\n" not in response:
        chunk = sock.recv(4096)
        if not chunk:
            raise AssertionError("connection closed during handshake")
        response += chunk
    if not response.startswith(b"HTTP/1.1 101"):
        raise AssertionError(response)
    return sock


def frame(payload, opcode=1):
    if isinstance(payload, str):
        payload = payload.encode()
    mask = b"\x01\x02\x03\x04"
    masked = bytes(value ^ mask[index % 4] for index, value in enumerate(payload))
    return bytes([0x80 | opcode, 0x80 | len(payload)]) + mask + masked


def read_text_frame(sock):
    received = b""
    while b"\x81\x02{}" not in received:
        chunk = sock.recv(4096)
        if not chunk:
            raise AssertionError(f"missing server frame: {received!r}")
        received += chunk
    return received


def run_script(module, child, *arguments):
    def fake_run(command, **_kwargs):
        child(command)
        return subprocess.CompletedProcess(command, 0)

    with patch.object(sys, "argv", [str(SCRIPT), *arguments]), \
         patch.object(module.subprocess, "run", side_effect=fake_run):
        module.main()


class RecoveryHandlerTests(unittest.TestCase):
    def test_late_handler_assertion_fails_after_child_exits(self):
        module = load_recovery()
        sender = []

        def child(command):
            sock = connect(command)
            wrong = frame("unsubscribe")
            sock.sendall(wrong[:1])

            def finish():
                time.sleep(0.2)
                try:
                    sock.sendall(wrong[1:])
                except OSError:
                    pass
                sock.close()

            thread = threading.Thread(target=finish, daemon=True)
            sender.append(thread)
            thread.start()

        try:
            with self.assertRaisesRegex(RuntimeError, "AssertionError"):
                run_script(module, child, "--mode", "1000")
        finally:
            for thread in sender:
                thread.join(timeout=2)

    def test_valid_subscribe_and_close_frame_do_not_parse_as_http(self):
        module = load_recovery()
        replies = []

        def child(command):
            sock = connect(command)
            sock.sendall(frame("subscribe"))
            replies.append(read_text_frame(sock))
            sock.sendall(frame(b"\x03\xe8", opcode=8))
            sock.shutdown(socket.SHUT_WR)
            while True:
                chunk = sock.recv(4096)
                if not chunk:
                    break
                replies.append(chunk)
            sock.close()

        run_script(module, child, "--mode", "transport-cancel")
        response = b"".join(replies)
        self.assertIn(b"\x81\x02{}", response)
        self.assertNotIn(b"400 Bad Request", response)
        self.assertNotIn(b"<!DOCTYPE", response)

    def test_stalled_client_times_out_and_fails_within_bound(self):
        module = load_recovery()
        sockets = []

        def child(command):
            sockets.append(connect(command))

        started = time.monotonic()
        try:
            with patch.object(module.Server, "timeout", 0.2):
                with self.assertRaisesRegex(RuntimeError, "timed out"):
                    run_script(module, child, "--mode", "1000")
            self.assertLess(time.monotonic() - started, 2.0)
        finally:
            for sock in sockets:
                sock.close()


if __name__ == "__main__":
    unittest.main()
