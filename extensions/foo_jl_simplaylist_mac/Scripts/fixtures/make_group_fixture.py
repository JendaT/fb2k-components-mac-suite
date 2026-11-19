#!/usr/bin/env python3
"""make_group_fixture.py - the group_pattern trial's fixture (p9-design P9-5, N6), with no personal data.

One 30 s silent 8 kHz mono WAV and three cue sheets on it, in <root>/fixtures/group/:
  split.cue   REM DATE 2001, TITLE "Fixture Album One", no disc PERFORMER, 6 tracks with track PERFORMER
              Artist A, A, B, B, C, C: one release whose tracks carry three artists
  next.cue    REM DATE 2002, TITLE "Fixture Album Two", disc PERFORMER Artist D, 3 tracks
  tagged.cue  REM DATE 2003, TITLE "Fixture Album Three", disc PERFORMER "Various Artists", split's 6 track performers

The root is the probe root probe_sandbox.sh uses, $HOME/Projects/Foobar2000-probe, outside the repo; --root names another
(the self-test and a dry check give a scratch folder). The folder is made once, in a temporary folder renamed into place,
and never written after that: a run that finds it with these very bytes says so and writes nothing, and one that finds
anything else there refuses. A root inside the repo, or a fixture folder under the probe's out/, runs/ or refshots/, is
refused. Standard library only; run it with python3 -I.

Prints the fixture folder on success. Exit 0 made or already there, 2 refused.

Usage: python3 -I Scripts/fixtures/make_group_fixture.py [--root <folder>]
"""

import argparse
import io
import os
import shutil
import sys
import wave

SAMPLE_RATE = 8000
SECONDS = 30
WAV_NAME = "fixture.wav"
SPLIT_PERFORMERS = ["Artist A", "Artist A", "Artist B", "Artist B", "Artist C", "Artist C"]


def wav_bytes():
    out = io.BytesIO()
    with wave.open(out, "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(SAMPLE_RATE)
        w.writeframes(b"\x00\x00" * (SAMPLE_RATE * SECONDS))
    return out.getvalue()


def cue_text(date, title, disc_performer, performers, step_seconds):
    """A cue sheet on the WAV: a track every step_seconds, each with its PERFORMER when given."""
    lines = ["REM DATE %d" % date, 'TITLE "%s"' % title]
    if disc_performer:
        lines.append('PERFORMER "%s"' % disc_performer)
    lines.append('FILE "%s" WAVE' % WAV_NAME)
    for i, performer in enumerate(performers):
        start = i * step_seconds
        lines.append("  TRACK %02d AUDIO" % (i + 1))
        lines.append('    TITLE "Track %d"' % (i + 1))
        if performer:
            lines.append('    PERFORMER "%s"' % performer)
        lines.append("    INDEX 01 %02d:%02d:00" % (start // 60, start % 60))
    return ("\r\n".join(lines) + "\r\n").encode("ascii")


def fixture_files():
    """Name -> bytes, the whole fixture."""
    return {
        WAV_NAME: wav_bytes(),
        "split.cue": cue_text(2001, "Fixture Album One", None, SPLIT_PERFORMERS, 5),
        "next.cue": cue_text(2002, "Fixture Album Two", "Artist D", [None, None, None], 10),
        "tagged.cue": cue_text(2003, "Fixture Album Three", "Various Artists", SPLIT_PERFORMERS, 5),
    }


def refuse(message):
    print("REFUSED: " + message, file=sys.stderr)
    sys.exit(2)


def repo_root():
    """The checkout this script is in: the first folder up from it with a .git, or the component's folder."""
    here = os.path.dirname(os.path.abspath(__file__))
    folder = here
    while True:
        if os.path.lexists(os.path.join(folder, ".git")):
            return folder
        parent = os.path.dirname(folder)
        if parent == folder:
            return os.path.dirname(os.path.dirname(here))
        folder = parent


def inside(path, folder):
    path, folder = os.path.realpath(path), os.path.realpath(folder)
    return path == folder or path.startswith(folder + os.sep)


def main():
    parser = argparse.ArgumentParser(description="Make the group_pattern trial's fixture once, outside the repo.")
    parser.add_argument("--root", help="the probe root (default: $HOME/Projects/Foobar2000-probe)")
    args = parser.parse_args()

    home = os.environ.get("HOME", "")
    root = args.root or (os.path.join(home, "Projects", "Foobar2000-probe") if home else "")
    if not root or not os.path.isabs(root):
        refuse("the root must be an absolute folder: %r" % root)
    repo = repo_root()
    if inside(root, repo) or inside(repo, root):
        refuse("the root is in the repo, or holds it: %s" % root)
    target = os.path.join(root, "fixtures", "group")
    for kept in ("out", "runs", "refshots"):
        if inside(target, os.path.join(root, kept)):
            refuse("the fixture can't go under the probe's %s/" % kept)

    files = fixture_files()
    if os.path.lexists(target):
        if os.path.islink(target) or not os.path.isdir(target):
            refuse("%s is there and isn't a folder" % target)
        names = sorted(os.listdir(target))
        if names != sorted(files):
            refuse("%s holds something else (%s): it's never written after it's made" % (target, ", ".join(names) or "nothing"))
        for name, data in files.items():
            with open(os.path.join(target, name), "rb") as f:
                if f.read() != data:
                    refuse("%s/%s differs from the fixture: it's never written after it's made" % (target, name))
        print(target)
        return 0

    parent = os.path.dirname(target)
    os.makedirs(parent, exist_ok=True)
    temporary = os.path.join(parent, ".group.tmp.%d" % os.getpid())
    if os.path.lexists(temporary):
        refuse("%s is in the way" % temporary)
    os.mkdir(temporary)
    try:
        for name, data in files.items():
            with open(os.path.join(temporary, name), "wb") as f:
                f.write(data)
                f.flush()
                os.fsync(f.fileno())
        os.rename(temporary, target)
    except OSError as e:
        shutil.rmtree(temporary, ignore_errors=True)
        refuse("couldn't make %s: %s" % (target, e))
    print(target)
    return 0


if __name__ == "__main__":
    sys.exit(main())
