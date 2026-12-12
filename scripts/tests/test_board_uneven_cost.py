"""How the board ranks uneven-cost, in both of its copies: the page's script
(spinHeld() and spinRank() in site/leaderboard/index.html) and the static page
gen_leaderboard_data.py writes for it (_profile_rows()).

uneven-cost ranks on the share of the /spin rate an entry held once /spin moved
onto two of its CPUs, to two decimals, then on /spin's p99. Its rps stays near
the offered rate for every entry, /spin being 1.6% of it, so it cannot rank them.
"""
import json
import pathlib
import re
import shutil
import subprocess
import sys
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "scripts"))
import gen_leaderboard_data as gen  # noqa: E402

# One window's rows, as the results files keep them. In the order they should rank:
# a share over 1 counts as 1, ties at two decimals go to the lower /spin p99, and
# then to the higher rps, as everywhere on the board.
ROWS = [
    {"fw": "slow-tail", "spin_ratio": 1.0036, "spin_p99_latency": "66000.0us", "rps": 256985},
    {"fw": "half-a", "spin_ratio": 0.4749, "spin_p99_latency": "5000000.0us", "rps": 251741},
    {"fw": "fast", "spin_ratio": 0.9997, "spin_p99_latency": "2651.0us", "rps": 255940},
    {"fw": "unmeasured", "rps": 255000},
    {"fw": "two-thirds", "spin_ratio": 0.6769, "spin_p99_latency": "5000000.0us", "rps": 252853},
    {"fw": "half-b", "spin_ratio": 0.4672, "spin_p99_latency": "5000000.0us", "rps": 251732},
    {"fw": "next", "spin_ratio": 0.9998, "spin_p99_latency": "3577.0us", "rps": 255941},
]
ORDER = ["fast", "next", "slow-tail", "two-thirds", "half-a", "half-b", "unmeasured"]
SHARES = ["1.00", "1.00", "1.00", "0.68", "0.47", "0.47", "-"]


class BoardUnevenCostTests(unittest.TestCase):
    def test_the_static_page_ranks_on_the_share_held(self):
        meta = {r["fw"]: {"type": "flagship"} for r in ROWS}
        rows, _paced = gen._profile_rows({"id": "uneven-cost", "conns": [64000]},
                                         {"uneven-cost-64000": ROWS}, meta)
        self.assertEqual([r["fw"] for _rank, r, _v in rows], ORDER)
        self.assertEqual([gen._spin_text(r) for _rank, r, _v in rows], SHARES)

    def test_other_profiles_still_rank_on_rps(self):
        meta = {r["fw"]: {"type": "flagship"} for r in ROWS}
        rows, _paced = gen._profile_rows({"id": "uneven-con", "conns": [64000]},
                                         {"uneven-con-64000": ROWS}, meta)
        self.assertEqual([r["fw"] for _rank, r, _v in rows],
                         [r["fw"] for r in sorted(ROWS, key=lambda r: -r["rps"])])

    def test_the_page_script_ranks_the_same(self):
        if not shutil.which("node"):
            self.skipTest("node is not installed")
        src = (ROOT / "site/leaderboard/index.html").read_text(encoding="utf-8")
        fns = [re.search(r"^\s*function %s\(.*$" % name, src, re.M).group(0)
               for name in ("lat", "spinHeld", "spinRank")]
        # what profText() prints for the column
        fns.append("function spinText(r){ var k='spin'; %s }"
                   % re.search(r"^\s*if\(k==='spin'\) return .*$", src, re.M).group(0).strip())
        # profileModel()'s comparator, sorted on spin, highest first
        script = "\n".join(fns) + """
var rows = %s;
rows.sort(function(a,b){ var x=spinRank(a), y=spinRank(b); if(x<y) return 1; if(x>y) return -1; return (b.rps||0)-(a.rps||0); });
console.log(JSON.stringify(rows.map(function(r){ return [r.fw, spinText(r)]; })));
""" % json.dumps(ROWS)
        out = json.loads(subprocess.run(["node", "-e", script], capture_output=True, text=True, check=True).stdout)
        self.assertEqual([fw for fw, _s in out], ORDER)
        self.assertEqual([s for _fw, s in out], SHARES)


if __name__ == "__main__":
    unittest.main()
