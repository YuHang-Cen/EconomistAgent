"""Exercise the real Makefile with disposable Node services and no application data.

Run: python -B tests/test_makefile.py
MAKE_EXE can select gmake on macOS. No backend dependencies are needed.
"""
from __future__ import annotations

import ctypes
import json
import os
from pathlib import Path
import shutil
import signal
import socket
import subprocess
import tempfile
import time
import unittest
import urllib.error
import urllib.request

REPO = Path(__file__).resolve().parents[1]
MAKE = os.environ.get("MAKE_EXE", "make")
NODE = shutil.which("node")

FIXTURE = r"""
const fs = require("node:fs");
const path = require("node:path");
const http = require("node:http");
const cp = require("node:child_process");
const root = process.env.FIXTURE_ROOT;
function record(data) {
  fs.appendFileSync(path.join(root, "events.jsonl"), JSON.stringify(data) + "\n");
}
module.exports = function (role) {
  const entry = path.basename(process.argv[1]);
  const mode = process.argv[2] || (entry === "ci" || entry === "sync" ? entry : "serve");
  record({role, mode, pid: process.pid, ppid: process.ppid});
  if (mode === "ci") {
    fs.mkdirSync(path.join(root, "frontend", "node_modules"), {recursive: true});
    return;
  }
  if (mode === "sync") return;
  if (mode === "build") {
    if (process.env.FIXTURE_FAIL_BUILD === "1") process.exit(2);
    fs.mkdirSync(path.join(root, "frontend", "dist"), {recursive: true});
    fs.writeFileSync(path.join(root, "frontend", "dist", "index.html"), "fixture");
    return;
  }
  const behavior = process.env["FIXTURE_" + role.toUpperCase()] || "healthy";
  if (behavior === "exit") process.exit(3);
  if (process.env.FIXTURE_CHILD === "1") {
    const child = cp.spawn(process.execPath, ["-e", "setInterval(() => {}, 1000)"], {stdio: "ignore"});
    record({role: "child", mode, pid: child.pid});
  }
  if (process.env.FIXTURE_IGNORE_TERM === "1") process.on("SIGTERM", () => {});
  const port = Number(role === "backend"
    ? (process.env.BACKEND_PORT || 8000)
    : (process.env.FRONTEND_PORT || 3000));
  const host = role === "backend"
    ? (process.env.BACKEND_HOST || "127.0.0.1")
    : (process.env.FRONTEND_HOST || "0.0.0.0");
  const server = http.createServer((req, res) => {
    res.writeHead(behavior === "unhealthy" ? 503 : 200, {"Content-Type": "application/json"});
    res.end(JSON.stringify({role, port, apiOrigin: process.env.API_ORIGIN || ""}));
  });
  server.listen(port, host, () => {
    console.log(JSON.stringify({role, port, host, apiOrigin: process.env.API_ORIGIN || ""}));
    if (behavior === "crash") setTimeout(() => process.exit(4), 1500);
  });
};
"""


def alive(pid: int) -> bool:
    if os.name == "nt":
        kernel = ctypes.WinDLL("kernel32", use_last_error=True)
        kernel.OpenProcess.restype = ctypes.c_void_p
        handle = kernel.OpenProcess(0x1000, False, pid)
        if not handle:
            return False
        code = ctypes.c_ulong()
        try:
            return bool(kernel.GetExitCodeProcess(ctypes.c_void_p(handle), ctypes.byref(code))) and code.value == 259
        finally:
            kernel.CloseHandle(ctypes.c_void_p(handle))
    try:
        os.kill(pid, 0)
    except ProcessLookupError:
        return False
    state = subprocess.run(
        ["ps", "-o", "stat=", "-p", str(pid)], capture_output=True, text=True
    ).stdout
    return bool(state.strip()) and "Z" not in state


def wait_until(predicate, timeout: float = 20) -> None:
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        if predicate():
            return
        time.sleep(0.1)
    raise AssertionError("Timed out waiting for condition")


def healthy(port: int) -> bool:
    try:
        opener = urllib.request.build_opener(urllib.request.ProxyHandler({}))
        with opener.open(f"http://127.0.0.1:{port}/health", timeout=0.3) as response:
            return response.status == 200
    except (OSError, urllib.error.URLError):
        return False


def free_port() -> int:
    with socket.socket() as probe:
        probe.bind(("127.0.0.1", 0))
        return probe.getsockname()[1]


class MakefileTests(unittest.TestCase):
    def setUp(self) -> None:
        self.temp = tempfile.TemporaryDirectory(prefix="economist make test ")
        self.root = Path(self.temp.name)
        shutil.copyfile(REPO / "Makefile", self.root / "Makefile")
        (self.root / "fixture.cjs").write_text(FIXTURE, encoding="utf-8")
        for role in ("backend", "frontend"):
            directory = self.root / role
            directory.mkdir()
            (directory / ".env.example").write_text("EXAMPLE=1\n", encoding="utf-8")
            for name in ("run", "sync", "ci"):
                (directory / name).write_text(
                    f'require("../fixture.cjs")("{role}");\n', encoding="utf-8"
                )
        scripts = self.root / "frontend" / "scripts"
        scripts.mkdir()
        (scripts / "serve-static.mjs").write_text(
            'import {createRequire} from "node:module";\n'
            'createRequire(import.meta.url)("../../fixture.cjs")("frontend");\n',
            encoding="utf-8",
        )
        self.env = os.environ.copy()
        # All .env, PID files, logs and services belong to this temporary root.
        self.env.update(
            UV=NODE,
            NODE=NODE,
            NPM=NODE,
            FIXTURE_ROOT=str(self.root),
            STARTUP_TIMEOUT="8" if os.name == "nt" else "3",
        )
        if os.name == "nt":
            npm = self.root / "npm fixture.cmd"
            npm.write_text(
                f'@echo off\n"{NODE}" "%FIXTURE_ROOT%\\frontend\\%1" %2\n',
                encoding="utf-8",
            )
            self.env["NPM"] = str(npm)
        self.processes = []
        self.outputs = []
        self.backend_port, self.frontend_port = free_port(), free_port()
        while self.frontend_port == self.backend_port:
            self.frontend_port = free_port()
        self.deploy_args = [
            f"DEPLOY_BACKEND_PORT={self.backend_port}",
            f"DEPLOY_FRONTEND_PORT={self.frontend_port}",
        ]

    def events(self):
        file = self.root / "events.jsonl"
        return [json.loads(line) for line in file.read_text().splitlines()] if file.exists() else []

    def running_events(self):
        return [event for event in self.events() if event["mode"] in ("dev", "serve")]

    def command(self, *args):
        return [MAKE, "--no-print-directory", "-C", str(self.root), *args]

    def invoke(self, *args, env=None, success=True):
        result = subprocess.run(
            self.command(*args), env=env or self.env, capture_output=True,
            text=True, timeout=45,
        )
        if success:
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        else:
            self.assertNotEqual(result.returncode, 0, result.stdout + result.stderr)
        return result

    def start_dev(self, env=None):
        output = open(self.root / f"dev-{len(self.processes)}.log", "w+", encoding="utf-8")
        options = {"creationflags": subprocess.CREATE_NEW_PROCESS_GROUP} if os.name == "nt" else {"start_new_session": True}
        process = subprocess.Popen(
            self.command("dev"), env=env or self.env, stdout=output,
            stderr=subprocess.STDOUT, **options,
        )
        self.processes.append(process)
        self.outputs.append(output)
        return process

    def assert_services_stopped(self):
        pids = [event["pid"] for event in self.running_events()]
        wait_until(lambda: all(not alive(pid) for pid in pids), timeout=10)

    def tearDown(self) -> None:
        # Keep failures isolated as well: never leave a test listener behind.
        for process in self.processes:
            if process.poll() is None:
                if os.name == "nt":
                    subprocess.run(["taskkill", "/PID", str(process.pid), "/T", "/F"], capture_output=True)
                else:
                    os.killpg(process.pid, signal.SIGTERM)
                try:
                    process.wait(timeout=10)
                except subprocess.TimeoutExpired:
                    process.kill()
                    process.wait()
        for event in self.running_events():
            if alive(event["pid"]):
                if os.name == "nt":
                    subprocess.run(["taskkill", "/PID", str(event["pid"]), "/T", "/F"], capture_output=True)
                else:
                    os.kill(event["pid"], signal.SIGKILL)
        for output in self.outputs:
            output.close()
        self.temp.cleanup()

    def test_platform_and_version_checks(self):
        result = self.invoke("help")
        self.assertIn("Platform:", result.stdout)
        for host, platform in (("x86_64-linux-gnu", "linux"), ("aarch64-apple-darwin", "macos"), ("Windows32", "windows"), ("x86_64-w64-mingw32", "windows")):
            result = self.invoke("-np", "help", f"MAKE_HOST={host}")
            self.assertIn("PLATFORM := " + platform, result.stdout)
        env = dict(self.env, OS="Windows_NT")
        result = self.invoke("-np", "help", "MAKE_HOST=x86_64-linux-gnu", env=env)
        self.assertIn("PLATFORM := linux", result.stdout)
        self.invoke("help", "MAKE_HOST=unknown", success=False)
        self.invoke("help", "MAKE_VERSION=3.81", success=False)
        self.invoke("help", ".FEATURES=", success=False)
        self.invoke("-j", "stop", "deploy", success=False)

    def test_install_build_preserve_env_and_propagate_errors(self):
        file = self.root / "backend" / ".env"
        file.write_text("KEEP=unchanged\n", encoding="utf-8")
        self.invoke("install")
        self.assertEqual(file.read_text(), "KEEP=unchanged\n")
        self.assertTrue((self.root / "frontend" / ".env").exists())
        self.assertTrue((self.root / "frontend" / "node_modules").is_dir())
        self.invoke("build")
        self.assertTrue((self.root / "frontend" / "dist" / "index.html").exists())
        self.invoke("build", env=dict(self.env, FIXTURE_FAIL_BUILD="1"), success=False)
        self.invoke("install", "UV=missing-economist-command", success=False)

    def test_dev_frontend_failure_cleans_backend_tree(self):
        env = dict(self.env, FIXTURE_FRONTEND="exit", FIXTURE_CHILD="1")
        process = self.start_dev(env)
        self.assertNotEqual(process.wait(timeout=30), 0)
        self.assertTrue(any(e["role"] == "backend" for e in self.events()))
        self.assert_services_stopped()
        self.assertFalse((self.root / ".run").exists())

    def test_dev_backend_failure_does_not_start_frontend(self):
        process = self.start_dev(dict(self.env, FIXTURE_BACKEND="exit"))
        self.assertNotEqual(process.wait(timeout=30), 0)
        self.assertFalse(any(e["role"] == "frontend" and e["mode"] == "dev" for e in self.events()))
        self.assert_services_stopped()

    def test_dev_service_crash_cleans_other_service(self):
        process = self.start_dev(dict(self.env, FIXTURE_FRONTEND="crash", FIXTURE_CHILD="1"))
        self.assertNotEqual(process.wait(timeout=30), 0)
        self.assert_services_stopped()

    @unittest.skipIf(os.name == "nt", "POSIX signal handling; Windows cleanup tested via service failures")
    def test_dev_ctrl_c_stops_both_process_trees(self):
        process = self.start_dev(dict(self.env, FIXTURE_CHILD="1"))
        wait_until(lambda: healthy(8000) and healthy(3000))
        self.assertLess(
            next(i for i, e in enumerate(self.events()) if e["role"] == "backend" and e["mode"] == "dev"),
            next(i for i, e in enumerate(self.events()) if e["role"] == "frontend" and e["mode"] == "dev"),
        )
        os.killpg(process.pid, signal.SIGINT)
        self.assertNotEqual(process.wait(timeout=15), 0)
        self.assert_services_stopped()

    def test_dev_health_timeout_cleans_process(self):
        process = self.start_dev(dict(self.env, FIXTURE_BACKEND="unhealthy", STARTUP_TIMEOUT="2"))
        self.assertNotEqual(process.wait(timeout=30), 0)
        self.assert_services_stopped()

    @unittest.skipUnless(os.name == "nt", "Native Windows support boundary")
    def test_windows_deployment_commands_are_rejected(self):
        for target in ("deploy", "stop", "status", "logs"):
            result = self.invoke(target, success=False)
            self.assertIn("WSL", result.stdout + result.stderr)

    @unittest.skipUnless(os.name == "nt", "Windows Job Object lifecycle")
    def test_windows_supervisor_exit_stops_children(self):
        process = self.start_dev(dict(self.env, FIXTURE_CHILD="1"))
        wait_until(lambda: healthy(8000) and healthy(3000))
        supervisor = next(
            event["ppid"] for event in self.events()
            if event["role"] == "backend" and event["mode"] == "dev"
        )
        # Kill only PowerShell, without /T. Its Job Object must clean the tree.
        subprocess.run(
            ["taskkill", "/PID", str(supervisor), "/F"], capture_output=True, check=True
        )
        self.assertNotEqual(process.wait(timeout=15), 0)
        self.assert_services_stopped()

    @unittest.skipIf(os.name == "nt", "POSIX deployment")
    def test_deploy_lifecycle_custom_ports_and_legacy_records(self):
        result = self.invoke("deploy", *self.deploy_args, env=dict(self.env, FIXTURE_CHILD="1"))
        self.assertIn(f"Frontend local: http://127.0.0.1:{self.frontend_port}\n", result.stdout)
        self.assertTrue(healthy(self.backend_port))
        self.assertTrue(healthy(self.frontend_port))
        self.invoke("status")  # Stored URLs make repeating port overrides unnecessary.
        logs = self.invoke("logs").stdout
        self.assertIn(f"http://127.0.0.1:{self.backend_port}", logs)
        self.invoke("deploy", *self.deploy_args, success=False)
        self.assertTrue(healthy(self.backend_port))
        for file in (self.root / ".run").glob("*.health-url"):
            file.unlink()  # Simulate pre-migration PID-only deployments.
        self.invoke("status", *self.deploy_args)
        self.invoke("stop")
        self.assert_services_stopped()
        self.assertFalse(list((self.root / ".run").glob("*.pid")))
        self.invoke("stop")
        self.invoke("status", success=False)

    @unittest.skipIf(os.name == "nt", "POSIX deployment")
    def test_deploy_failure_paths_never_leave_services(self):
        for env in (
            dict(self.env, FIXTURE_FAIL_BUILD="1"),
            dict(self.env, FIXTURE_BACKEND="exit"),
            dict(self.env, FIXTURE_FRONTEND="exit", FIXTURE_CHILD="1"),
            dict(self.env, FIXTURE_FRONTEND="unhealthy", STARTUP_TIMEOUT="2"),
        ):
            with self.subTest(env={key: value for key, value in env.items() if key.startswith("FIXTURE_")}):
                self.invoke("deploy", *self.deploy_args, env=env, success=False)
                self.assert_services_stopped()
                self.assertFalse(list((self.root / ".run").glob("*.pid")))
        self.assertFalse(healthy(self.backend_port))
        self.assertFalse(healthy(self.frontend_port))

    @unittest.skipIf(os.name == "nt", "POSIX deployment")
    def test_occupied_port_and_invalid_configuration_start_nothing(self):
        with socket.socket() as listener:
            listener.bind(("127.0.0.1", self.backend_port))
            listener.listen()
            self.invoke("deploy", *self.deploy_args, success=False)
            self.assertFalse(self.running_events())
        for value in ("0", "65536", "abc", "1;echo bad"):
            self.invoke("deploy", f"DEPLOY_BACKEND_PORT={value}", success=False)
        self.invoke("deploy", "STARTUP_TIMEOUT=0", success=False)
        self.assertFalse(self.running_events())

    @unittest.skipIf(os.name == "nt", "POSIX deployment")
    def test_stale_pid_and_macos_nohup_fallback(self):
        run = self.root / ".run"
        run.mkdir()
        (run / "backend.pid").write_text("99999999\n")
        env = dict(self.env, DEPLOY_FRONTEND_PORT="1", DEPLOY_PUBLIC_URL="literal ' value; no shell execution")
        result = self.invoke("deploy", *self.deploy_args, "MAKE_HOST=aarch64-apple-darwin", env=env)
        self.assertIn("literal ' value; no shell execution", result.stdout)
        self.invoke("status")
        self.invoke("stop", "MAKE_HOST=aarch64-apple-darwin")
        self.assert_services_stopped()

    @unittest.skipIf(os.name == "nt", "POSIX deployment")
    def test_status_reports_live_unhealthy_process(self):
        self.invoke("deploy", *self.deploy_args)
        (self.root / ".run" / "backend.health-url").write_text("http://127.0.0.1:1/health\n")
        self.assertIn("running but unhealthy", self.invoke("status", success=False).stdout)
        self.invoke("stop")
        self.assert_services_stopped()

    @unittest.skipIf(os.name == "nt", "POSIX deployment")
    def test_stop_forces_resistant_processes_and_missing_logs_are_ok(self):
        self.invoke("logs")
        self.invoke("deploy", *self.deploy_args, env=dict(self.env, FIXTURE_IGNORE_TERM="1", FIXTURE_CHILD="1"))
        self.invoke("stop")
        self.assert_services_stopped()


if __name__ == "__main__":
    if not NODE:
        raise SystemExit("Node.js is required for isolated Makefile tests.")
    unittest.main(verbosity=2)
