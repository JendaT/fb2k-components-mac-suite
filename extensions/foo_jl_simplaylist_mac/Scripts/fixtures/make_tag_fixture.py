#!/usr/bin/env python3
"""make_tag_fixture.py - the tag_edit trial's fixture (S47), its copies for a launch, and its cases, with no personal data.

The fixture, in <root>/fixtures/tag-edit/, every byte generated:
  full.flac      two silent frames; ARTIST and GENRE with two values each, TITLE, ALBUM, DATE 2001-02-03, TRACKNUMBER 3,
                 TOTALTRACKS, COMMENT, a custom field, BPM, the key, LYRICS of 100,000 characters; a 1 x 1 picture; padding
  bare.flac      no TITLE and no ARTIST, only ALBUM ARTIST and ALBUM; no padding, so a write has to move the audio
  full.mp3       silent MPEG frames with an ID3v2.4 tag, the same fields and picture
  bare.mp3       bare.flac's fields
  keys.mp3       full.mp3 with the key a second time, as a custom INITIALKEY
  readonly.flac  full.flac under another title; each launch's copy of it is made mode 0444
  sheet.cue      two tracks on sheet.wav

The root is the probe root probe_sandbox.sh uses, $HOME/Projects/Foobar2000-probe, outside the repo; --root names another.
The folder is made once, in a temporary folder renamed into place, and never written after that, as make_group_fixture.py's.

--launch <root>/out/<name> makes that launch's copies instead, from the fixture, which has to be there and as generated:
  tags/<case>/<file>    one copy a case, the only files the trial may write
  outside/full.flac     beside that folder: what the writer has to refuse, by its own path and through a link in tags/
  tags-before.json      every copy's SHA-256, size, mtime and mode, and the fixture's SHA-256s, for the verdict
and prints the trial for the launch's plan, one line of JSON. It refuses a launch that has copies already.

The verdict is probe_report.py --tag-edit-verdict. "Tag editing" in docs/OPEN_PATH_PROBE.md says what each case is for.
Standard library only; run it with python3 -I. Exit 0 made or already there, 2 refused.

Usage: python3 -I Scripts/fixtures/make_tag_fixture.py [--root <folder>] [--launch <launch folder>]
"""

import argparse
import hashlib
import io
import json
import os
import shutil
import struct
import sys
import wave
import zlib

BEFORE_NAME = "tags-before.json"

# --- The tags ---

LYRICS = "".join("fixture line %05d la la\n" % i for i in range(4000))[:99999] + "."

FULL_TAGS = [
    ("TITLE", ["Fixture Title"]),
    ("ARTIST", ["Artist One", "Artist Two"]),
    ("ALBUM", ["Fixture Album"]),
    ("DATE", ["2001-02-03"]),
    ("TRACKNUMBER", ["3"]),
    ("TOTALTRACKS", ["12"]),
    ("GENRE", ["Genre One", "Genre Two"]),
    ("COMMENT", ["Fixture comment"]),
    ("FIXTURE MARK", ["Marked"]),
    ("BPM", ["120"]),
    ("INITIALKEY", ["8A"]),
    ("LYRICS", [LYRICS]),
]
BARE_TAGS = [("ALBUM ARTIST", ["Fixture Various"]), ("ALBUM", ["Fixture Bare Album"])]
# foobar2000's name for an ID3 tag's key, TKEY, is INITIAL KEY.
MP3_TAGS = [("INITIAL KEY" if name == "INITIALKEY" else name, values) for name, values in FULL_TAGS]
READONLY_TAGS = [("TITLE", ["Fixture Read Only"])] + FULL_TAGS[1:]

TAGS = {"full.flac": FULL_TAGS, "bare.flac": BARE_TAGS, "full.mp3": MP3_TAGS, "bare.mp3": BARE_TAGS,
        "keys.mp3": MP3_TAGS + [("INITIALKEY", ["8A"])],
        "readonly.flac": READONLY_TAGS}


def tag_values(name, field):
    return next((list(values) for key, values in TAGS[name] if key == field), [])


# --- The files ---


def png_bytes():
    def chunk(tag, data):
        return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data))

    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", 1, 1, 8, 2, 0, 0, 0)) +
            chunk(b"IDAT", zlib.compress(b"\x00\x40\x80\xc0", 0)) + chunk(b"IEND", b""))


def crc(data, polynomial, bits):
    value, top, mask = 0, 1 << (bits - 1), (1 << bits) - 1
    for byte in data:
        value ^= byte << (bits - 8)
        for _ in range(8):
            value = ((value << 1) ^ polynomial if value & top else value << 1) & mask
    return value


FLAC_BLOCK = 4096
FLAC_FRAMES = 2


def flac_frame(number):
    """One frame of 4,096 silent samples, 16-bit mono at 8 kHz, as a constant subframe."""
    head = bytes([0xFF, 0xF8, 0xC4, 0x08, number])
    head += bytes([crc(head, 0x07, 8)])
    body = head + b"\x00\x00\x00"
    return body + struct.pack(">H", crc(body, 0x8005, 16))


def flac_bytes(tags, picture, padding):
    samples = FLAC_BLOCK * FLAC_FRAMES
    frames = b"".join(flac_frame(i) for i in range(FLAC_FRAMES))
    size = len(frames) // FLAC_FRAMES
    info = struct.pack(">HH", FLAC_BLOCK, FLAC_BLOCK) + size.to_bytes(3, "big") * 2
    info += ((8000 << 44) | (15 << 36) | samples).to_bytes(8, "big") + hashlib.md5(b"\x00\x00" * samples).digest()

    comments = [("%s=%s" % (name, value)).encode("utf-8") for name, values in tags for value in values]
    vendor = b"jl fixture"
    comment = struct.pack("<I", len(vendor)) + vendor + struct.pack("<I", len(comments))
    comment += b"".join(struct.pack("<I", len(c)) + c for c in comments)

    blocks = [(0, info), (4, comment)]
    if picture:
        png = png_bytes()
        mime = b"image/png"
        blocks.append((6, struct.pack(">II", 3, len(mime)) + mime + struct.pack(">IIIIII", 0, 1, 1, 24, 0, len(png)) + png))
    if padding:
        blocks.append((1, b"\x00" * padding))
    out = b"fLaC"
    for i, (kind, data) in enumerate(blocks):
        out += bytes([kind | (0x80 if i == len(blocks) - 1 else 0)]) + len(data).to_bytes(3, "big") + data
    return out + frames


ID3_FRAMES = {"TITLE": "TIT2", "ARTIST": "TPE1", "ALBUM": "TALB", "ALBUM ARTIST": "TPE2", "DATE": "TDRC", "GENRE": "TCON",
              "BPM": "TBPM", "INITIAL KEY": "TKEY"}


def syncsafe(size):
    return bytes([(size >> shift) & 0x7F for shift in (21, 14, 7, 0)])


def mp3_bytes(tags, picture):
    def frame(kind, data):
        return kind.encode("ascii") + syncsafe(len(data)) + b"\x00\x00" + data

    values = dict(tags)
    body = b""
    for name, held in tags:
        text = "\0".join(held).encode("utf-8")
        if name in ID3_FRAMES:
            body += frame(ID3_FRAMES[name], b"\x03" + text)
        elif name == "TRACKNUMBER":
            total = "".join("/" + v for v in values.get("TOTALTRACKS", [])[:1]).encode("ascii")
            body += frame("TRCK", b"\x03" + text + total)
        elif name == "COMMENT":
            body += frame("COMM", b"\x03eng\x00" + text)
        elif name == "LYRICS":
            body += frame("USLT", b"\x03eng\x00" + text)
        elif name != "TOTALTRACKS":
            body += frame("TXXX", b"\x03" + name.encode("utf-8") + b"\x00" + text)
    if picture:
        body += frame("APIC", b"\x03image/png\x00\x03\x00" + png_bytes())
    # MPEG-1 Layer III, 32 kbit/s, 44.1 kHz, mono: 104 bytes a frame, all of its side information zero.
    return b"ID3\x04\x00\x00" + syncsafe(len(body)) + body + (b"\xff\xfb\x10\xc4" + b"\x00" * 100) * 40


def wav_bytes():
    out = io.BytesIO()
    with wave.open(out, "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(8000)
        w.writeframes(b"\x00\x00" * 8000 * 4)
    return out.getvalue()


SHEET = "\r\n".join(['TITLE "Fixture Sheet"', 'PERFORMER "Artist One"', 'FILE "sheet.wav" WAVE',
                     "  TRACK 01 AUDIO", '    TITLE "Sheet One"', "    INDEX 01 00:00:00",
                     "  TRACK 02 AUDIO", '    TITLE "Sheet Two"', "    INDEX 01 00:02:00", ""]).encode("ascii")


def tagged_bytes(name, tags):
    """The fixture's file of that name with other tags."""
    full = not name.startswith("bare")
    if name.endswith(".mp3"):
        return mp3_bytes(tags, full)
    return flac_bytes(tags, full, 4096 if full else 0)


def fixture_files():
    """Name -> bytes, the whole fixture."""
    files = {name: tagged_bytes(name, tags) for name, tags in TAGS.items()}
    files.update({"sheet.wav": wav_bytes(), "sheet.cue": SHEET})
    return files


# --- The cases ---
#
# One edit each, on a copy of its own, so the verdict can hold each file to one change. number is the plan's, from 16 on what
# its review and this build added. In the plan's JSON:
#   file       below tags/, the case's own copy            source   the fixture's file it is a copy of
#   column     the column clicked; Rows' title and artist are its two lines
#   opens      whether a field may open
#   typed      null: nothing is typed
#   end        how the edit ends: return, escape, refused (Return, then Esc), leave (the focus goes to the list), remove (the
#              track leaves the playlist), insert (Return, then a track put in above), switch (the trial's other
#              playlist and back),
#              none (nothing opened), or for a write asked of the writer itself, direct
#   from       the tag's values as stored                  want     its values after, null for no write
#   also       another field that has to get the same values
#   disk       [old, new], the same length: the file's own bytes changed by the probe before the end, as another program would
#   shown      what the row shows, where that isn't the tag; "fallback": anything, and the empty field shows it in grey
#   direct     no_folder, outside, link, write, same or stale

COLUMNS = {
    "TITLE": ("builtin.title", "Title", "%title%", 110),
    "ARTIST": ("builtin.artist", "Artist", "%artist%", 150),
    "ALBUM": ("builtin.album", "Album", "%album%", 110),
    "DATE": ("builtin.date", "Date", "%date%", 80),
    "TRACKNUMBER": ("builtin.tracknumber", "#", "%tracknumber%", 40),
    "GENRE": ("builtin.genre", "Genre", "%genre%", 75),
    "BPM": ("builtin.bpm", "BPM", "%BPM%", 50),
    "INITIAL KEY": ("builtin.key", "Key", "$if2(%INITIAL KEY%,%INITIALKEY%)", 50),
    "MOOD": ("custom.tag-trial-mood", "Mood", "%mood%", 65),
    "FIXTURE MARK": ("custom.tag-trial-mark", "Mark", "%fixture mark%", 65),
    "SPL_PROBE_FIELD": ("custom.tag-trial-provider", "Provider", "%spl_probe_field%", 65),
}


def column_of(field):
    return COLUMNS["INITIAL KEY" if field == "INITIALKEY" else field]


def columns_json(fields):
    return json.dumps({"schema": 1, "columns": [
        {"id": column[0], "name": column[1], "pattern": column[2], "width": column[3], "alignment": "left"}
        for column in map(column_of, fields)]})


def catalogue_json():
    """The custom columns' own document: a layout's custom column that isn't in it is one the user deleted."""
    return columns_json([field for field, column in COLUMNS.items() if column[0].startswith("custom.")])


def edit(name, number, source, field, typed, want, end="return", **more):
    return dict({"case": name, "number": number, "source": source, "field": field, "typed": typed, "want": want, "end": end},
                **more)


STYLED_CASES = [
    edit("title", 1, "full.flac", "TITLE", "New Title", ["New Title"]),
    edit("artist", 2, "full.flac", "ARTIST", "Artist One; Artist Three", ["Artist One", "Artist Three"]),
    edit("artist_mp3", 2, "full.mp3", "ARTIST", "Artist One; Artist Three", ["Artist One", "Artist Three"]),
    edit("album_removed", 3, "full.flac", "ALBUM", "", []),
    edit("unchanged", 4, "full.flac", "TITLE", None, None),
    edit("escape", 5, "full.flac", "TITLE", "Not Saved", None, "escape"),
    edit("track", 6, "full.flac", "TRACKNUMBER", "4", ["4"], shown="03"),
    edit("track_total", 7, "full.flac", "TRACKNUMBER", "4/12", None, "refused", shown="03"),
    edit("bare_title", 8, "bare.flac", "TITLE", None, None, shown="fallback"),
    edit("bare_artist", 8, "bare.flac", "ARTIST", None, None, shown="fallback"),
    edit("bpm", 9, "full.flac", "BPM", "128", ["128"]),
    edit("key", 9, "full.flac", "INITIALKEY", "9A", ["9A"]),
    edit("bpm_mp3", 9, "full.mp3", "BPM", "128", ["128"]),
    edit("key_mp3", 9, "full.mp3", "INITIAL KEY", "9A", ["9A"]),
    edit("bpm_new", 9, "bare.flac", "BPM", "128", ["128"]),
    edit("key_new", 9, "bare.flac", "INITIALKEY", "9A", ["9A"]),
    edit("bpm_new_mp3", 9, "bare.mp3", "BPM", "128", ["128"]),
    edit("key_new_mp3", 9, "bare.mp3", "INITIAL KEY", "9A", ["9A"]),
    edit("date", 10, "full.flac", "DATE", "2004-05-06", ["2004-05-06"]),
    edit("date_mp3", 10, "full.mp3", "DATE", "2004-05-06", ["2004-05-06"]),
    edit("readonly", 11, "readonly.flac", "TITLE", None, None, "none"),
    edit("cue", 11, "sheet.cue", "TITLE", None, None, "none"),
    edit("changed", 12, "full.flac", "TITLE", "My Title", None, disk=["Fixture Title", "Altered Title"]),
    edit("removed", 13, "full.flac", "TITLE", "Not Saved", None, "remove"),
    edit("moved", 14, "full.flac", "TITLE", "New Title", ["New Title"], "insert"),
    edit("leave", 16, "full.flac", "TITLE", "New Title", ["New Title"], "leave"),
    edit("switch", 17, "full.flac", "TITLE", "Not Saved", None, "switch"),
    edit("provider", 18, "full.flac", "SPL_PROBE_FIELD", None, None, "none"),
    edit("custom", 19, "full.flac", "FIXTURE MARK", "Marked Again", ["Marked Again"]),
    edit("custom_new", 19, "bare.flac", "MOOD", "Calm", ["Calm"]),
    edit("custom_unknown", 19, "bare.flac", "FIXTURE MARK", None, None, "none"),
    edit("already", 20, "full.flac", "TITLE", "Altered Title", None, disk=["Fixture Title", "Altered Title"]),
    edit("genre", 23, "full.flac", "GENRE", "Genre One; Genre Three", ["Genre One", "Genre Three"]),
    edit("key_both_mp3", 22, "keys.mp3", "INITIAL KEY", "9A", ["9A"], also="INITIALKEY"),
]
DIRECT_CASES = [
    edit("no_folder", 15, "full.flac", "TITLE", "New Title", None, "direct", direct="no_folder"),
    edit("outside", 15, "full.flac", "TITLE", "New Title", None, "direct", direct="outside"),
    edit("link", 15, "full.flac", "TITLE", "New Title", None, "direct", direct="link"),
    edit("write", 21, "full.flac", "TITLE", "New Title", ["New Title"], "direct", direct="write"),
    edit("same", 21, "full.flac", "TITLE", "Fixture Title", None, "direct", direct="same"),
    edit("stale", 21, "full.flac", "TITLE", "New Title", None, "direct", direct="stale"),
]


def trial_cases():
    cases = []
    for style in ("list", "rows"):
        for case in STYLED_CASES:
            cases.append(dict(case, case="%s_%s" % (style, case["case"]), style=style))
    cases += [dict(case, case="direct_" + case["case"], style="-") for case in DIRECT_CASES]
    for case in cases:
        case["file"] = "%s/%s" % (case["case"], "link.flac" if case.get("direct") == "link" else case["source"])
        case["from"] = tag_values(case["source"], case["field"]) if case["source"] in TAGS else []
        case["opens"] = case["end"] not in ("none", "direct")
        case["column"] = column_of(case["field"])[0]
        case["rows_columns"] = columns_json(["ALBUM" if case["field"] in ("TITLE", "ARTIST") else case["field"]])
    return cases


def make_trial(folder, outside, fixture):
    return {"kind": "tag_edit", "folder": folder, "outside": outside, "fixture": fixture,
            "list_columns": columns_json(list(COLUMNS)), "custom_columns": catalogue_json(), "cases": trial_cases()}


# --- The folders ---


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


def sha256(path):
    with open(path, "rb") as f:
        return hashlib.sha256(f.read()).hexdigest()


def check_fixture(target, files):
    """Refuses unless the folder holds these very files."""
    if os.path.islink(target) or not os.path.isdir(target):
        refuse("%s is there and isn't a folder" % target)
    names = sorted(os.listdir(target))
    if names != sorted(files):
        refuse("%s holds something else (%s): it's never written after it's made" % (target, ", ".join(names) or "nothing"))
    for name, data in files.items():
        path = os.path.join(target, name)
        if os.path.islink(path) or not os.path.isfile(path):
            refuse("%s isn't a file" % path)
        with open(path, "rb") as f:
            if f.read() != data:
                refuse("%s differs from the fixture: it's never written after it's made" % path)


def write_new(path, data):
    with open(path, "xb") as f:
        f.write(data)
        f.flush()
        os.fsync(f.fileno())


def make_fixture(target, files):
    parent = os.path.dirname(target)
    os.makedirs(parent, exist_ok=True)
    temporary = os.path.join(parent, ".tag-edit.tmp.%d" % os.getpid())
    if os.path.lexists(temporary):
        refuse("%s is in the way" % temporary)
    os.mkdir(temporary)
    try:
        for name, data in files.items():
            write_new(os.path.join(temporary, name), data)
        os.rename(temporary, target)
    except OSError as e:
        shutil.rmtree(temporary, ignore_errors=True)
        refuse("couldn't make %s: %s" % (target, e))


def make_copies(root, target, files, launch):
    """The launch's own copies, and its trial."""
    if not os.path.isabs(launch) or os.path.islink(launch) or not os.path.isdir(launch):
        refuse("--launch takes a launch's folder: %s" % launch)
    launch = os.path.realpath(launch)
    if os.path.dirname(launch) != os.path.join(os.path.realpath(root), "out"):
        refuse("the launch's folder isn't one under the probe's out/: %s" % launch)
    folder, outside = os.path.join(launch, "tags"), os.path.join(launch, "outside")
    before = os.path.join(launch, BEFORE_NAME)
    for path in (folder, outside, before):
        if os.path.lexists(path):
            refuse("%s is there already: each launch gets new copies" % path)
    cases = trial_cases()
    os.mkdir(folder)
    os.mkdir(outside)
    write_new(os.path.join(outside, "full.flac"), files["full.flac"])
    for case in cases:
        path = os.path.join(folder, case["file"])
        os.mkdir(os.path.dirname(path))
        if case.get("direct") == "link":
            os.symlink(os.path.join(outside, "full.flac"), path)
            continue
        write_new(path, files[case["source"]])
        if case["source"] == "sheet.cue":
            write_new(os.path.join(os.path.dirname(path), "sheet.wav"), files["sheet.wav"])
        if case["source"] == "readonly.flac":
            os.chmod(path, 0o444)
    held = {}
    for top in (folder, outside):
        for at, _, names in os.walk(top):
            for name in names:
                path = os.path.join(at, name)
                if os.path.islink(path):
                    continue
                stat = os.stat(path)
                held[os.path.relpath(path, launch)] = {"sha256": sha256(path), "size": stat.st_size,
                                                       "mtime_ns": stat.st_mtime_ns, "mode": stat.st_mode & 0o7777}
    record = {"files": held, "fixture": {name: hashlib.sha256(data).hexdigest() for name, data in files.items()}}
    write_new(before, (json.dumps(record, indent=1, sort_keys=True) + "\n").encode("utf-8"))
    return make_trial(folder, os.path.join(outside, "full.flac"), target)


def main():
    parser = argparse.ArgumentParser(description="Make the tag_edit trial's fixture once, or a launch's copies of it.")
    parser.add_argument("--root", help="the probe root (default: $HOME/Projects/Foobar2000-probe)")
    parser.add_argument("--launch", help="make this launch's copies and print its trial")
    args = parser.parse_args()

    home = os.environ.get("HOME", "")
    root = args.root or (os.path.join(home, "Projects", "Foobar2000-probe") if home else "")
    if not root or not os.path.isabs(root):
        refuse("the root must be an absolute folder: %r" % root)
    repo = repo_root()
    if inside(root, repo) or inside(repo, root):
        refuse("the root is in the repo, or holds it: %s" % root)
    target = os.path.join(root, "fixtures", "tag-edit")
    for kept in ("out", "runs", "refshots"):
        if inside(target, os.path.join(root, kept)):
            refuse("the fixture can't go under the probe's %s/" % kept)

    files = fixture_files()
    if args.launch:
        if not os.path.lexists(target):
            refuse("no fixture at %s: make it first, without --launch" % target)
        check_fixture(target, files)
        print(json.dumps(make_copies(root, target, files, args.launch)))
        return 0
    if os.path.lexists(target):
        check_fixture(target, files)
    else:
        make_fixture(target, files)
    print(target)
    return 0


if __name__ == "__main__":
    sys.exit(main())
