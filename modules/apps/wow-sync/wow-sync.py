"""What `wl-paste --type text --watch` runs at each change of the clipboard, one call after the other: a sync text copied
in World of Warcraft is left for the route planner in ~/claude/.build/wow-route/live/copied.txt.

The clipboard can hold passwords: only its first five bytes are read, and unless they are the mark nothing else is.
The planner's folders are written by a sandbox, so no link below ~/claude is followed and nothing is read back.
"""

import os
import sys

MARK = b"NMS1:"
MOST = 1 << 18   # bytes of a sync text
BELOW = (".build", "wow-route", "live")   # below ~/claude, which the sandbox cannot replace
NAME = "copied.txt"


def read(most):
    data = b""
    while len(data) < most:
        chunk = os.read(0, most - len(data))
        if not chunk:
            break
        data += chunk
    return data


def keep(data, home):
    """Put `data` in place of the file, atomically. Every step is relative to a folder held open."""
    folder = os.open(os.path.join(home, "claude"), os.O_PATH | os.O_DIRECTORY)
    for name in BELOW:
        folder = os.open(name, os.O_PATH | os.O_DIRECTORY | os.O_NOFOLLOW, dir_fd=folder)
    new = f".copied-{os.urandom(8).hex()}"
    handle = os.open(new, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600, dir_fd=folder)
    try:
        with open(handle, "wb") as out:
            out.write(data)
        os.rename(new, NAME, src_dir_fd=folder, dst_dir_fd=folder)
    except OSError:
        os.unlink(new, dir_fd=folder)
        raise


def main():
    if os.environ.get("CLIPBOARD_STATE") != "data":   # sensitive (a password manager's), cleared, empty
        return
    data = read(len(MARK))
    if data != MARK:
        return
    data += read(MOST + 1 - len(data))
    if len(data) > MOST:
        return
    try:
        keep(data, os.environ["HOME"])
    except OSError as e:
        print(f"a sync text was not kept: {e.strerror}", file=sys.stderr)


if __name__ == "__main__":
    main()
