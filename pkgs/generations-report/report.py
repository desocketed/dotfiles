"""How each NixOS generation has done.

Sets the record of boots and switches (hosts/nixos-generations.nix) against the
journal. Each boot is cut at its switches, and what the journal says about a
span of time counts for the generation that ran in it.
"""

import argparse
import json
import subprocess
import sys
from dataclasses import dataclass, field
from datetime import UTC, datetime
from pathlib import Path

LOG = "/var/log/generations/log.tsv"
NO_DATA = "no data"
# The service manager's "unit failed to start" and "unit failed with result"
FAILED = (
    "MESSAGE_ID=be02cf6855d2428ba40df7e9d022f03d",
    "MESSAGE_ID=d9b373ed55a64feb8242e02dbe79a49c",
)
# A clean end: the system's manager reached shutdown.target, which it starts for
# every poweroff, reboot and kexec and never for a switch or leaving the initrd
CLEAN = ("_PID=1", "UNIT=shutdown.target", "JOB_RESULT=done")


@dataclass
class Line:
    time: float
    event: str
    generation: str
    system: str
    revision: str
    boot: str


@dataclass
class Generation:
    number: str
    revision: str
    first: float
    boots: set = field(default_factory=set)
    journal: set = field(default_factory=set)
    seconds: float = 0
    ended: int = 0
    unclean: int = 0
    failed: set = field(default_factory=set)
    errors: int = 0
    running: bool = False
    good: bool = False


def read_log(path):
    lines, bad = [], 0
    # A crash can leave NULs where a line was being written, in front of the next one
    content = path.read_text(errors="replace").replace("\0", "")
    for text in content.splitlines():
        try:
            time, event, generation, system, revision, boot = text.split("\t")
            if event not in ("boot", "switch", "good"):
                raise ValueError(event)
            stamp = datetime.fromisoformat(time).timestamp()
        except ValueError:
            bad += 1
            continue
        boot = boot.replace("-", "")
        lines.append(Line(stamp, event, generation, system, revision, boot))
    return sorted(lines, key=lambda line: line.time), bad


def journal(*args):
    command = ["journalctl", "--quiet", "--no-pager", "--output=json", *args]
    done = subprocess.run(command, capture_output=True, text=True, check=False)
    if done.returncode != 0:
        sys.exit(f"journalctl failed: {done.stderr.strip()}")
    return done.stdout


def entries(*matches):
    """(boot id, time, unit) of every journal entry that matches."""
    out = journal("--output-fields=UNIT", *matches)
    for text in out.splitlines():
        entry = json.loads(text)
        time = int(entry["__REALTIME_TIMESTAMP"]) / 1e6
        yield entry["_BOOT_ID"], time, entry.get("UNIT")


def read_boots():
    """Boot id to (first entry, last entry), and the id of the running boot."""
    boots = json.loads(journal("--list-boots") or "[]")
    spans = {
        b["boot_id"]: (b["first_entry"] / 1e6, b["last_entry"] / 1e6) for b in boots
    }
    running = next((b["boot_id"] for b in boots if b["index"] == 0), None)
    return spans, running


def summarize(lines, spans, running, clean, failed, errors):
    """The generations of the log, newest first."""
    generations = {}
    segments = {}  # boot id: [(start, generation)]
    for line in lines:
        key = (line.generation, line.system)
        generation = generations.setdefault(
            key, Generation(line.generation, line.revision, line.time)
        )
        if line.event == "good":
            generation.good = True
            continue
        generation.boots.add(line.boot)
        start = line.time
        if line.boot in spans:
            generation.journal.add(line.boot)
            # The boot's own line is written once it is up: the span began before it
            if line.event == "boot" and line.boot not in segments:
                start = spans[line.boot][0]
        segments.setdefault(line.boot, []).append((start, generation))

    for boot, parts in segments.items():
        if boot not in spans:
            continue
        ends = [start for start, _ in parts[1:]] + [spans[boot][1]]
        for (start, generation), end in zip(parts, ends):
            generation.seconds += max(0, end - start)
        last = parts[-1][1]
        if boot == running:
            last.running = True
        else:
            last.ended += 1
            last.unclean += boot not in clean

    def owner(boot, time):
        found = None
        for start, generation in segments.get(boot, []):
            # The log's times are whole seconds
            if start <= time + 1:
                found = generation
        return found

    for boot, time, unit in failed:
        generation = owner(boot, time)
        if generation and unit:
            generation.failed.add(unit)
    for boot, time, _ in errors:
        generation = owner(boot, time)
        if generation:
            generation.errors += 1

    return sorted(generations.values(), key=lambda g: g.first, reverse=True)


def table(rows):
    widths = [max(map(len, column)) for column in zip(*rows)]
    for row in rows:
        print("  ".join(c.ljust(w) for c, w in zip(row, widths)).rstrip())


def show(generations):
    rows = [
        (
            "generation",
            "commit",
            "first seen (UTC)",
            "hours",
            "boots",
            "proved good",
            "unclean ends",
            "failed units",
            "kernel errors",
        )
    ]
    for g in generations:
        seen = datetime.fromtimestamp(g.first, UTC)
        short = g.revision[:7] + ("-dirty" if g.revision.endswith("-dirty") else "")
        boots = str(len(g.boots))
        if len(g.journal) < len(g.boots):
            boots += f" ({len(g.journal)} in journal)"
        known = bool(g.journal)
        rows.append(
            (
                g.number + (" (running)" if g.running else ""),
                g.revision if g.revision == "unknown" else short,
                seen.strftime("%Y-%m-%d %H:%M"),
                f"{g.seconds / 3600:.1f}" if known else NO_DATA,
                boots,
                "yes" if g.good else "-",
                f"{g.unclean}/{g.ended}" if g.ended else NO_DATA,
                str(len(g.failed)) if known else NO_DATA,
                str(g.errors) if known else NO_DATA,
            )
        )
    table(rows)
    for g in generations:
        if g.failed:
            print(f"\nfailed in generation {g.number}: {', '.join(sorted(g.failed))}")


def main():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--log", type=Path, default=Path(LOG))
    path = parser.parse_args().log

    if not path.exists():
        print(f"{NO_DATA}: there is no {path} yet (the next boot or switch writes it)")
        return
    lines, bad = read_log(path)
    if bad:
        print(f"{bad} unreadable lines of {path} left out", file=sys.stderr)
    if not lines:
        print(f"{NO_DATA}: {path} has no readable line")
        return

    spans, running = read_boots()
    # Without the manager's messages every count would read as a good zero
    if not journal("--lines=1", "_PID=1").strip():
        spans, running = {}, None
        print(
            "the system journal cannot be read (run as a member of wheel, or as root)",
            file=sys.stderr,
        )
    clean, failed, errors = set(), [], []
    if spans:
        clean = {boot for boot, _, _ in entries(*CLEAN)}
        failed = list(entries("_PID=1", *FAILED))
        errors = list(entries("_TRANSPORT=kernel", "--priority=err"))

    show(summarize(lines, spans, running, clean, failed, errors))
    unlogged = len(spans.keys() - {line.boot for line in lines})
    if unlogged:
        print(
            f"\nboots in the journal with no line in the log, not counted: {unlogged}"
        )
    print(
        "\nhours: first to last journal entry, suspend included. unclean ends: of the"
        " boots that ended under the generation, those that never reached"
        " shutdown.target. proved good: a start brought up what hosts/nixos-boot-proof.nix"
        " names; - also for those from before that check. failed units: the system's, not the users'."
    )


if __name__ == "__main__":
    main()
