"""scripts/conn_hold.py with a step ramp (connections-1m, -1m-tls): the summary is the last step
that passed, with the server's CPU and memory over exactly that step's window.

A stand-in gcannon prints the step windows' edges on stderr, as 0.11.0 does, moving a fake
cgroup's counters before each, and the ramp's JSON on stdout. Nothing listens and nothing is
measured."""

import json
import os
import pathlib
import subprocess
import sys
import tempfile
import textwrap
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[2]

FAKE = textwrap.dedent('''\
    #!/usr/bin/env python3
    import json, os, sys, time
    if "--version" in sys.argv:
        print("gcannon " + os.environ["FAKE_VERSION"])
        sys.exit(0)
    cg = os.environ["FAKE_CGROUP"]
    def counters(cpu, current, inactive):
        open(os.path.join(cg, "cpu.stat"), "w").write("usage_usec %d\\nuser_usec 0\\n" % cpu)
        open(os.path.join(cg, "memory.current"), "w").write("%d\\n" % current)
        open(os.path.join(cg, "memory.stat"), "w").write("anon 0\\ninactive_file %d\\n" % inactive)
    windows = [(1024, True), (51024, True), (101024, False), (101024, False)]
    for i, (n, _) in enumerate(windows, 1):
        counters(i * 1_000_000, n * 8192, 1 << 20)
        sys.stderr.write("gcannon: step %d window open, %d connections\\n" % (i, n)); sys.stderr.flush()
        time.sleep(0.15)
        counters(i * 1_000_000 + 400_000 * i, n * 8192, 1 << 20)
        sys.stderr.write("gcannon: step %d window closed\\n" % i); sys.stderr.flush()
        time.sleep(0.15)
    steps = [{"connections": n, "set_up": n, "active": n, "elapsed_sec": 10.0, "responses": n * 2.5,
              "rps": n / 4.0, "pass": ok} for n, ok in windows]
    steps[2]["fail"] = steps[3]["fail"] = "dropped"
    print(json.dumps({
        "version": os.environ["FAKE_VERSION"], "connections": 51024, "elapsed_sec": 10.0,
        "status": {"2xx": 127560}, "latency_us": {"avg": 300, "p50": 250, "p90": 400, "p99": 900, "p999": 2000},
        "errors": {"connect": 0}, "reconnects": 0,
        "ramp": {"p99_max_us": 100000, "max_connections": 51024, "stopped": "dropped", "steps": steps}}))
    ''')


class ConnHoldRampTests(unittest.TestCase):
    def run_hold(self, version="0.11.0", ramp=True):
        with tempfile.TemporaryDirectory() as tmp:
            fake = pathlib.Path(tmp) / "gcannon"
            fake.write_text(FAKE)
            fake.chmod(0o755)
            cg = pathlib.Path(tmp) / "cg"
            cg.mkdir()
            (cg / "cpu.stat").write_text("usage_usec 0\n")
            gargs = ["http://127.0.0.1:8080/baseline11?a=1&b=2", "-c", "1000000", "-t", "64", "-d", "10s",
                     "--rate", "250000", "--json"]
            if ramp:
                gargs[7:7] = ["--ramp", "1024", "--ramp-step", "+50000", "--ramp-p99", "100ms"]
            out = subprocess.run(
                [sys.executable, str(ROOT / "scripts/conn_hold.py"), "--profile", "connections-1m",
                 "--conns", "1000000", "--rate", "250000", "--port", "8080", "--cpu-stat", str(cg / "cpu.stat"),
                 "--kib-per-conn", "0", "--kernel-kib-per-conn", "0",
                 "--", sys.executable, str(fake), "--args--", *gargs],
                env={**os.environ, "FAKE_VERSION": version, "FAKE_CGROUP": str(cg)},
                capture_output=True, text=True, timeout=60)
            return json.loads(out.stdout), out.stderr

    def test_the_summary_is_the_last_step_that_passed(self):
        d, log = self.run_hold()
        self.assertEqual(d["connections_reached"], 51024)
        self.assertEqual(d["ramp_stopped"], "dropped")
        self.assertEqual(d["ramp_steps"], 4)
        self.assertEqual(d["connections_open"], 51024)
        self.assertIn("held 51024 of 1000000 connections", log)

    def test_cpu_and_memory_are_the_steps_own(self):
        d, _ = self.run_hold()
        # step 2's window: usage_usec 2,000,000 at its open, 2,800,000 at its close
        self.assertEqual(d["server_cpu_usec"], 800_000)
        # memory.current less inactive_file, as docker stats reads it
        self.assertEqual(d["server_mem_kib"], (51024 * 8192 - (1 << 20)) // 1024)

    def test_the_offered_rate_is_the_steps(self):
        d, _ = self.run_hold()
        self.assertEqual(d["target_rate"], round(250000 * 51024 / 1_000_000))
        self.assertAlmostEqual(d["rate_ratio"], 1.0, places=3)

    def test_an_older_gcannon_is_refused(self):
        d, _ = self.run_hold(version="0.10.0")
        self.assertIn("needs gcannon >= 0.11.0", d["hold_error"])

    def test_a_fixed_fleet_is_unchanged(self):
        d, _ = self.run_hold(version="0.10.0", ramp=False)
        self.assertNotIn("hold_error", d)
        self.assertNotIn("connections_reached", d)


if __name__ == "__main__":
    unittest.main()
