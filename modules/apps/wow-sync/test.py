"""wow-sync.py, run by the build of it: `python3 -I test.py wow-sync.py`. The clipboard is a file, so that how far it
was read shows."""

import os
import stat
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

SCRIPT = str(Path(sys.argv.pop(1)).resolve())


class Copy(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.root = Path(folder.name)
        self.live = self.root / "home/claude/.build/wow-route/live"
        self.live.mkdir(parents=True)
        self.copied = self.live / "copied.txt"
        self.other = self.root / "other"
        self.other.mkdir()

    def copy(self, content, state="data"):
        """How many bytes of `content` the script read."""
        clipboard = self.root / "clipboard"
        clipboard.write_bytes(content)
        with open(clipboard, "rb", buffering=0) as handle:
            done = subprocess.run([sys.executable, "-I", SCRIPT], stdin=handle, capture_output=True,
                                  env={"HOME": str(self.root / "home"), "CLIPBOARD_STATE": state})
            self.assertEqual(done.returncode, 0, done.stderr)
            self.assertNotIn(b"NMS1:", done.stderr)
            return handle.tell()

    def test_anything_else_is_dropped_after_its_first_bytes(self):
        for content, state in ((b"hunter2 is a password", "data"), (b"NMS", "data"), (b"NM\0S1:x", "data"),
                               (b"NMS1:marked as a password", "sensitive"), (b"", "nil")):
            with self.subTest(content=content, state=state):
                self.assertLessEqual(self.copy(content, state), 5)
                self.assertEqual(list(self.live.iterdir()), [])

    def test_the_newest_sync_text_is_kept_whole_and_private(self):
        self.copy(b"NMS1:first")
        self.copy(b"NMS1:second\n")
        self.copy(b"NMS1:" + b"a" * (1 << 18))   # too long: nothing of it is written
        self.assertEqual(list(self.live.iterdir()), [self.copied])
        self.assertEqual(self.copied.read_bytes(), b"NMS1:second\n")
        self.assertEqual(stat.S_IMODE(self.copied.stat().st_mode), 0o600)

    def test_a_linked_file_is_replaced_and_not_written_through(self):
        for target in (self.other / "file", self.other):
            self.copied.unlink(missing_ok=True)
            self.copied.symlink_to(target)
            self.copy(b"NMS1:x")
            self.assertFalse(self.copied.is_symlink())
            self.assertEqual(list(self.other.iterdir()), [])

    def test_nothing_is_written_through_a_linked_folder(self):
        (self.other / "wow-route/live").mkdir(parents=True)
        (self.other / "live").mkdir()
        for folder, target in ((self.live, self.other), (self.live.parent, self.other),
                               (self.live.parent.parent, self.other)):
            with self.subTest(folder.name):
                folder.rename(self.root / "aside")
                folder.symlink_to(target)
                self.copy(b"NMS1:x")
                self.assertEqual([p for p in self.other.rglob("*") if not p.is_dir()], [])
                folder.unlink()
                (self.root / "aside").rename(folder)


if __name__ == "__main__":
    unittest.main()
