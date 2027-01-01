"""python3 test_report.py: report.py against a made-up log and a fake journalctl."""

import json
import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

REPORT = Path(__file__).with_name("report.py")
# 2026-12-01 00:00 UTC
T0 = 1796083200
HOUR = 3600
FAKE = """#!{python}
import json, sys
data = json.load(open({data!r}))
args = sys.argv[1:]
if "--list-boots" in args:
    print(json.dumps(data["boots"]))
    sys.exit()
if "--lines=1" in args:
    key = "readable"
elif "UNIT=shutdown.target" in args:
    key = "clean"
elif "_TRANSPORT=kernel" in args:
    key = "errors"
else:
    key = "failed"
for entry in data[key]:
    print(json.dumps(entry))
"""


def boot(index, name, start, hours):
    first = (T0 + start * HOUR) * 10**6
    last = first + hours * HOUR * 10**6
    return {"index": index, "boot_id": name, "first_entry": first, "last_entry": last}


def entry(name, hour, unit=None):
    at = str(int((T0 + hour * HOUR) * 10**6))
    return {"_BOOT_ID": name, "__REALTIME_TIMESTAMP": at, "UNIT": unit}


def line(hour, event, generation, name):
    time = f"2026-12-{1 + hour // 24:02}T{hour % 24:02}:00:00Z"
    revision = generation * 40
    return f"{time}\t{event}\t{generation}\tsys{generation}\t{revision}\t{name}\n"


class Report(unittest.TestCase):
    def run_report(self, log, journal):
        with tempfile.TemporaryDirectory() as directory:
            tmp = Path(directory)
            data = tmp / "journal.json"
            data.write_text(json.dumps(journal))
            fake = tmp / "journalctl"
            fake.write_text(FAKE.format(python=sys.executable, data=str(data)))
            fake.chmod(0o755)
            if log is not None:
                (tmp / "log.tsv").write_text(log)
            done = subprocess.run(
                [sys.executable, "-I", REPORT, "--log", tmp / "log.tsv"],
                env={**os.environ, "PATH": f"{tmp}:{os.environ['PATH']}"},
                capture_output=True,
                text=True,
                check=True,
            )
            return done.stdout

    def row(self, out, generation):
        for text in out.splitlines():
            cells = [c.strip() for c in text.split("  ") if c.strip()]
            if cells and cells[0].split()[0] == generation:
                return cells
        self.fail(f"no row for generation {generation}:\n{out}")

    def test_spans_and_counts(self):
        log = (
            line(0, "boot", "1", "aa-aa")  # from the journal's first entry
            + line(2, "switch", "2", "aaaa")  # ran to the end, cut off
            + "\0\0\0\0"
            + line(10, "boot", "2", "bbbb")  # ran to the end, clean
            + line(20, "boot", "3", "cccc")  # running
            + line(20, "good", "3", "cccc")
            + line(30, "boot", "4", "gone")  # rotated out of the journal
            + "garbage\n"
        )
        journal = {
            "boots": [
                boot(-2, "aaaa", 0, 5),
                boot(-1, "bbbb", 10, 2),
                boot(0, "cccc", 20, 1),
                boot(-3, "old", -9, 1),
            ],
            "readable": [entry("aaaa", 0)],
            "clean": [entry("bbbb", 12)],
            "failed": [entry("aaaa", 1, "x.service"), entry("aaaa", 3, "y.service")],
            "errors": [entry("aaaa", 3), entry("aaaa", 4), entry("old", -9)],
        }
        out = self.run_report(log, journal)
        self.assertEqual(self.row(out, "1")[3:], ["2.0", "1", "-", "no data", "1", "0"], out)
        self.assertEqual(self.row(out, "2")[3:], ["5.0", "2", "-", "1/2", "1", "2"], out)
        self.assertEqual(self.row(out, "3")[3:], ["1.0", "1", "yes", "no data", "0", "0"], out)
        self.assertEqual(
            self.row(out, "4")[3:],
            ["no data", "1 (0 in journal)", "-", "no data", "no data", "no data"],
            out,
        )
        self.assertIn("failed in generation 2: y.service", out)
        self.assertIn("not counted: 1", out)
        self.assertLess(out.index("\n4 "), out.index("\n1 "))

    def test_unreadable_journal(self):
        journal = {"boots": [boot(0, "aaaa", 0, 5)], "readable": []}
        out = self.run_report(line(0, "boot", "1", "aaaa"), journal)
        self.assertEqual(self.row(out, "1")[3], "no data", out)

    def test_no_log(self):
        self.assertIn("no data", self.run_report(None, {}))


if __name__ == "__main__":
    unittest.main()
