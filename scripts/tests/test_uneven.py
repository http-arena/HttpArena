"""The uneven profile's gcannon adapter (scripts/lib/tools/gcannon.sh): the
arguments it builds, the longer timeout a --skew run gets, and the parser of
gcannon's --json report."""

import os
import pathlib
import subprocess
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[2]
ADAPTER = ROOT / "scripts/lib/tools/gcannon.sh"

# gcannon --skew 50% --json against nginx with 8 workers, keep-alive 1 s (so
# the server closed every quiet connection before the second window)
REPORT = """{
  "version": "0.13.0",
  "target": "127.0.0.1:18304/",
  "mode": "http",
  "connections": 512,
  "threads": 8,
  "pipeline_depth": 1,
  "duration_sec": 3,
  "elapsed_sec": 3.000,
  "requests": 4019784,
  "responses": 4019784,
  "rps": 1339813.53,
  "bandwidth_bps": 211690537.58,
  "bytes_read": 635125872,
  "latency_us": {"avg": 207, "p50": 215, "p90": 249, "p99": 259, "p999": 267, "samples": 4019784},
  "status": {"2xx": 4019784, "3xx": 0, "4xx": 0, "5xx": 0, "other": 0},
  "errors": {"connect": 0, "read": 0, "timeout": 0},
  "reconnects": 0,
  "skew": {"share_pct": 50, "settle_sec": 3, "looks": 16, "agreement": 1.0000, "cpus": 8, "cpus_quiet": 4, "connections": 512, "connections_quiet": 233, "connections_unplaced": 0, "quiet_closed_by_server": 233,
    "even": {"sec": 3.000, "rps": 1920488.14, "p50_us": 275, "p99_us": 377}, "ratio": 0.6976}
}"""


def adapter(script, **env):
    harness = 'set -euo pipefail\nfail() { echo "FAIL $*" >&2; exit 3; }\nsource "$1"\n'
    return subprocess.run(["bash", "-c", harness + script, "test", str(ADAPTER)],
                          env={**os.environ, **env}, capture_output=True, text=True, check=False)


def keys(out):
    return dict(line.split("=", 1) for line in out.splitlines() if "=" in line)


class UnevenTests(unittest.TestCase):
    def test_args(self):
        r = adapter('PORT=8080 THREADS=64 REQUESTS_DIR=/req gcannon_build_args uneven 8192 1 5s 0')
        self.assertEqual(r.returncode, 0, r.stderr)
        args = r.stdout.split("\n")
        self.assertEqual(args[0], "http://localhost:8080")
        self.assertIn("/req/get.raw,/req/post_cl.raw,/req/post_chunked.raw", args)
        line = " ".join(args)
        for want in ("-c 8192", "-t 64", "-d 10s", "-p 1", "--settle 5s", "--skew 90%",
                     "--skew-settle 10s", "--json"):
            self.assertIn(want, line)
        self.assertNotIn(" -r ", line)

    def test_skew_run_gets_a_longer_timeout(self):
        script = ('timeout() { echo "LIMIT $1"; }\nGCANNON_MODE=native GCANNON_CPUS=0 GCANNON=gcannon\n'
                  'gcannon_run http://localhost:8080 -c 8 --skew 90%\n'
                  'gcannon_run http://localhost:8080 -c 8\n')
        r = adapter(script)
        self.assertEqual(r.stdout.split(), ["LIMIT", "95", "LIMIT", "45"], r.stderr)

    def test_parse(self):
        r = adapter('gcannon_parse uneven "$REPORT"', REPORT=REPORT)
        self.assertEqual(r.returncode, 0, r.stderr)
        k = keys(r.stdout)
        self.assertEqual(k["rps"], "1339814")
        self.assertEqual(k["even_rps"], "1920488")
        self.assertEqual(k["skew_ratio"], "0.6976")
        self.assertEqual((k["skew_cpus"], k["skew_cpus_quiet"]), ("8", "4"))
        self.assertEqual((k["skew_connections_quiet"], k["skew_quiet_closed"]), ("233", "233"))
        self.assertEqual(k["skew_agreement"], "1.0000")
        self.assertEqual((k["p99_lat"], k["even_p99_lat"]), ("259.0us", "377.0us"))
        self.assertEqual(k["status_2xx"], "4019784")
        self.assertEqual(k["duration"], "3s")

    def test_no_skew_block_is_a_failed_run(self):
        # what a gcannon older than 0.13.0 prints for --skew
        r = adapter('gcannon_parse uneven "$OUT"',
                    OUT="Usage: gcannon <url> -c <conns> -t <threads> -d <duration>")
        self.assertNotEqual(r.returncode, 0)
        self.assertIn("needs gcannon >= 0.13.0", r.stderr)
        self.assertNotIn("rps=", r.stdout)


if __name__ == "__main__":
    unittest.main()
