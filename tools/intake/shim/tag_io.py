#!/usr/bin/env python3
"""Tag I/O helper for the intake CLI (tag comparison plan, step 3), on mutagen.

Usage: tag_io.py read <base_dir> <rel>...
       tag_io.py write            (the job, JSON, on stdin)

Reads and writes a fixed field set (FIELDS) through per-format alias sets
(ALIASES). Every <rel> and every job path is relative to the base dir and
checked as the beets shim checks its files: absolute paths, a `..`
component, a path resolving outside the base dir and anything but a
regular file are refused (exit 2, nothing read or written).

Every reply is one JSON document on stdout with {"tag_io": PROTOCOL,
"mutagen": "<version>" | null}, plus:

  read:  {"files": [{"path", "format", "fields": {FIELD: {"alias",
          "values", "other_aliases"}}, "refused", "id3_version", "tidal",
          "error", "detail"}]}
         "alias" is the alias the values were read from (null when the
         field is absent, values []); "other_aliases" maps every other
         alias present to its values. "refused" is null, or
         {"reason": "id3_unsupported", "detail"} for a file a write would
         refuse. "id3_version" is the major version (2, 3 or 4) of the
         file's ID3v2 tag: an MP3's head tag, the ID3 chunk of a WAV or
         AIFF, a DSF's metadata block; null when it has none, for any
         other format, and for any other version byte. "tidal" is true
         when the file carries TIDAL_TRACK_ID or TIDAL_ALBUM_ID (the Tidal
         component's markers: a Vorbis comment, an ID3 TXXX frame or an
         MP4 freeform atom), false otherwise and for a file not read.
  write: {"files": [{"path", "written": [FIELD...], "conflict": {FIELD:
          [current values]}, "error", "detail"}]}

The write job: {"base_dir": "...", "files": [{"path": "...",
"set": {FIELD: [values]}, "expect": {FIELD: [values]}}]}. Values are
lists of strings; an empty list means the field is absent (set: remove
it). Per field, compare-and-set: the field is written only when the
file's current value (from the first alias present) equals `expect`,
after NFC, TRACKNUMBER/DISCNUMBER numerically (01 = 1, 1/12 -> 1);
otherwise it is a conflict and the file's other fields are still
written. A set field without an expect: error `missing_expect` for that
file. An unknown field, a non-list value or a refused path anywhere in
the job: exit 2, nothing written.

Writing: a field goes to every alias of it the file already has (all set
to the same value in the same save), or to its NEW_FIELD_ALIAS (else the
first alias) when it has none. YEAR_ONLY aliases get only the year of a
DATE. A TRACKNUMBER/DISCNUMBER stored as n/total keeps its total. An MP3's
APEv2 tag, when there is one, is written in step with its ID3v2 tag
(foobar2000 reads it). The ID3v2 version is kept: v2.3 is saved as v2.3
through mutagen's update_to_v23(); a file without ID3v2 gets
NEW_ID3_VERSION. Other tags, artwork and padding are left to mutagen. A
file with nothing to change is not saved.

Refused, file untouched (`error`): an ID3v2 tag that execute's provenance
writer (src/provenance.ts parseHeadTag) would refuse, `id3_unsupported`
(id3_problem below implements the same list; test/tagio.test.ts checks the
two agree); a format mutagen cannot write here, `unsupported_format`.
Audio data is never written.

Exit codes: 0 ok (per-file errors and conflicts included), 2 bad
invocation, 3 mutagen missing ({"error": "mutagen_unavailable"}).
"""

import json
import os
import re
import struct
import sys
import unicodedata

PROTOCOL = 2  # 2: read gives id3_version and tidal
USAGE = "usage: tag_io.py read <base_dir> <rel>... | tag_io.py write (job on stdin)"

FIELDS = (
    "ALBUM",
    "ALBUMARTIST",
    "DATE",
    "LABEL",
    "CATALOGNUMBER",
    "TITLE",
    "ARTIST",
    "TRACKNUMBER",
    "DISCNUMBER",
    "MUSICBRAINZ_ALBUMID",
    "MUSICBRAINZ_TRACKID",
    "DISCOGS_RELEASE_ID",
)
NUMBER_FIELDS = ("TRACKNUMBER", "DISCNUMBER")

# Alias sets per tag kind, read in priority order. Working default: change
# it here. "ape" is an MP3's APEv2 tag, read after its ID3v2 tag. Vorbis
# and APEv2 keys match case-insensitively, as do the descriptions of TXXX
# frames and MP4 freeform atoms; the file's own spelling is kept on write.
ALIASES = {
    "vorbis": {
        "ALBUM": ["ALBUM"],
        "ALBUMARTIST": ["ALBUM ARTIST", "ALBUMARTIST"],
        "DATE": ["DATE", "YEAR"],
        "LABEL": ["LABEL", "PUBLISHER", "ORGANIZATION"],
        "CATALOGNUMBER": ["CATALOGNUMBER", "CATALOG #"],
        "TITLE": ["TITLE"],
        "ARTIST": ["ARTIST"],
        "TRACKNUMBER": ["TRACKNUMBER", "TRACK"],
        "DISCNUMBER": ["DISCNUMBER", "DISC"],
        "MUSICBRAINZ_ALBUMID": ["MUSICBRAINZ_ALBUMID"],
        "MUSICBRAINZ_TRACKID": ["MUSICBRAINZ_TRACKID"],
        "DISCOGS_RELEASE_ID": ["DISCOGS_RELEASE_ID"],
    },
    "id3": {
        "ALBUM": ["TALB"],
        "ALBUMARTIST": ["TPE2"],
        # Reported as TYER in an ID3v2.3 tag: mutagen reads TYER (+TDAT)
        # as TDRC and writes it back through update_to_v23().
        "DATE": ["TDRC"],
        "LABEL": ["TXXX:LABEL", "TPUB"],
        "CATALOGNUMBER": ["TXXX:CATALOGNUMBER"],
        "TITLE": ["TIT2"],
        "ARTIST": ["TPE1"],
        "TRACKNUMBER": ["TRCK"],
        "DISCNUMBER": ["TPOS"],
        "MUSICBRAINZ_ALBUMID": ["TXXX:MusicBrainz Album Id"],
        "MUSICBRAINZ_TRACKID": ["UFID:http://musicbrainz.org"],
        "DISCOGS_RELEASE_ID": ["TXXX:DISCOGS_RELEASE_ID"],
    },
    "mp4": {
        "ALBUM": ["\xa9alb"],
        "ALBUMARTIST": ["aART"],
        "DATE": ["\xa9day"],
        "LABEL": ["----:com.apple.iTunes:LABEL"],
        "CATALOGNUMBER": ["----:com.apple.iTunes:CATALOGNUMBER"],
        "TITLE": ["\xa9nam"],
        "ARTIST": ["\xa9ART"],
        "TRACKNUMBER": ["trkn"],
        "DISCNUMBER": ["disk"],
        "MUSICBRAINZ_ALBUMID": ["----:com.apple.iTunes:MusicBrainz Album Id"],
        "MUSICBRAINZ_TRACKID": ["----:com.apple.iTunes:MusicBrainz Track Id"],
        "DISCOGS_RELEASE_ID": ["----:com.apple.iTunes:DISCOGS_RELEASE_ID"],
    },
    "ape": {
        "ALBUM": ["Album"],
        "ALBUMARTIST": ["Album Artist", "AlbumArtist"],
        "DATE": ["Year"],
        "LABEL": ["Label", "Publisher"],
        "CATALOGNUMBER": ["CatalogNumber"],
        "TITLE": ["Title"],
        "ARTIST": ["Artist"],
        "TRACKNUMBER": ["Track"],
        "DISCNUMBER": ["Disc"],
        "MUSICBRAINZ_ALBUMID": ["MUSICBRAINZ_ALBUMID"],
        "MUSICBRAINZ_TRACKID": ["MUSICBRAINZ_TRACKID"],
        "DISCOGS_RELEASE_ID": ["DISCOGS_RELEASE_ID"],
    },
}

# The alias a file without the field gets, where that is not the first
# alias listed. Working default: a file with no label field gets LABEL.
NEW_FIELD_ALIAS = {
    "vorbis": {"LABEL": "LABEL"},
    "id3": {"LABEL": "TXXX:LABEL"},
    "mp4": {"LABEL": "----:com.apple.iTunes:LABEL"},
    "ape": {"LABEL": "Label"},
}

# Aliases holding only the year of a DATE.
YEAR_ONLY = {"vorbis": {"YEAR"}}

# The Tidal component's markers: a file carrying either is labelled tidal.
TIDAL_KEYS = ("TIDAL_TRACK_ID", "TIDAL_ALBUM_ID")

# The ID3v2 version a file without an ID3v2 tag gets (as execute's
# provenance writer does).
NEW_ID3_VERSION = 3

# Extension -> format name. Anything else is unsupported_format.
FORMATS = {
    "flac": "flac",
    "mp3": "mp3",
    "m4a": "mp4",
    "mp4": "mp4",
    "ogg": "ogg",
    "oga": "ogg",
    "opus": "opus",
    "wav": "wav",
    "aif": "aiff",
    "aiff": "aiff",
    "dsf": "dsf",
}

_STDOUT = sys.stdout
MUTAGEN_VERSION = None


class Refused(Exception):
    """A per-file error: (error, detail)."""

    def __init__(self, error, detail=None):
        Exception.__init__(self, error)
        self.error = error
        self.detail = detail


def emit(doc):
    out = {"tag_io": PROTOCOL, "mutagen": MUTAGEN_VERSION}
    out.update(doc)
    _STDOUT.write(json.dumps(out) + "\n")
    _STDOUT.flush()


def fail(code, error):
    emit({"error": error})
    sys.exit(code)


# ---- paths (as the beets shim's check_file) ---------------------------------


def check_path(base_dir, rel):
    """Exit 2 unless `rel` names an existing regular file inside base_dir."""
    if not isinstance(rel, str) or rel == "":
        fail(2, "bad_path: %r" % (rel,))
    if os.path.isabs(rel) or ".." in rel.split("/"):
        fail(2, "file_outside_base_dir: %s" % rel)
    root = os.path.realpath(base_dir)
    real = os.path.realpath(os.path.join(root, rel))
    if os.path.commonpath([root, real]) != root:  # a symlink pointing out
        fail(2, "file_outside_base_dir: %s" % rel)
    if not os.path.isfile(real):
        fail(2, "file_not_found: %s" % rel)


def format_of(rel):
    return FORMATS.get(os.path.splitext(rel)[1].lower().lstrip("."))


# ---- the ID3v2 refusal rule (same list as src/provenance.ts parseHeadTag) ---

_FRAME_ID = re.compile(rb"^[A-Z0-9]{4}$")


def _syncsafe(b, off):
    n = 0
    for x in b[off : off + 4]:
        if x & 0x80:
            return None
        n = (n << 7) | x
    return n


def id3_problem(b):
    """Why execute's provenance writer would refuse the ID3v2 tag at the
    start of `b`, or None (no tag, or one it can rebuild). `b` holds the tag
    and what follows it (at least 3 bytes, to see a stacked second tag)."""
    if b[:3] != b"ID3":
        return None
    if len(b) < 10:
        return "truncated ID3v2 header"
    version, revision, flags = b[3], b[4], b[5]
    if version not in (3, 4):
        return "ID3v2.%d tag (only ID3v2.3 and ID3v2.4 are merged)" % version
    if flags & 0x80:
        return "ID3v2 unsynchronisation flag set"
    if flags & 0x40:
        return "ID3v2 extended header"
    unknown = flags & (0x1F if version == 3 else 0x0F)
    if unknown:
        return "unknown ID3v2.%d header flags 0x%x" % (version, unknown)
    size = _syncsafe(b, 6)
    if size is None:
        return "ID3v2 tag size is not syncsafe"
    footer = bool(flags & 0x10)  # v2.4 only: an unknown flag in v2.3
    end = 10 + size + (10 if footer else 0)
    if end > len(b):
        return "ID3v2 tag runs past the end of the file"
    if footer:
        f = 10 + size
        if b[f : f + 3] != b"3DI" or b[f + 3] != version or b[f + 4] != revision or b[f + 5] != flags or _syncsafe(b, f + 6) != size:
            return "ID3v2.4 footer does not match the header"
    if b[end : end + 3] == b"ID3":
        return "more than one ID3v2 tag at the head"
    limit = 10 + size
    off = 10
    while off < limit:
        if b[off] == 0:
            for i in range(off, limit):
                if b[i] != 0:
                    return "non-zero byte in the ID3v2 padding at byte %d" % i
            break
        if off + 10 > limit:
            return "ID3v2 frame header at byte %d runs past the tag end" % off
        frame_id = b[off : off + 4]
        if not _FRAME_ID.match(frame_id):
            return "bad ID3v2 frame ID at byte %d" % off
        name = frame_id.decode("ascii")
        if version == 3:
            frame_size = struct.unpack(">I", b[off + 4 : off + 8])[0]
        else:
            frame_size = _syncsafe(b, off + 4)
            if frame_size is None:
                return "ID3v2.4 frame %s at byte %d: size is not syncsafe" % (name, off)
        if off + 10 + frame_size > limit:
            return "ID3v2 frame %s at byte %d runs past the tag end" % (name, off)
        off += 10 + frame_size
    return None


def _read_at(f, offset, length):
    f.seek(offset)
    return f.read(length)


def _tag_bytes(f, offset, available):
    """The ID3v2 tag at `offset` and 13 bytes past it (footer, a stacked
    tag's magic), never more than `available` bytes."""
    head = _read_at(f, offset, min(10, available))
    if head[:3] != b"ID3" or len(head) < 10:
        return head
    size = _syncsafe(head, 6)
    if size is None:
        return head
    return _read_at(f, offset, min(10 + size + 13, available))


def _chunks(f, start, end, little):
    """(id, data offset, data size) of the IFF chunks in [start, end)."""
    off = start
    while off + 8 <= end:
        head = _read_at(f, off, 8)
        if len(head) < 8:
            return
        size = struct.unpack("<I" if little else ">I", head[4:8])[0]
        yield head[:4], off + 8, size
        off += 8 + size + (size & 1)


def id3_head(path, fmt):
    """(ID3v2 version or None, refusal reason or None) of the file's ID3v2
    tag: an MP3's at the head, the ID3 chunk of a WAV or AIFF, a DSF's
    metadata block."""
    with open(path, "rb") as f:
        f.seek(0, 2)
        file_size = f.tell()
        b = b""
        if fmt == "mp3":
            b = _tag_bytes(f, 0, file_size)
        elif fmt in ("wav", "aiff"):
            little = fmt == "wav"
            for cid, data_off, size in _chunks(f, 12, file_size, little):
                if cid.strip().upper() == b"ID3":
                    b = _tag_bytes(f, data_off, min(size, file_size - data_off))
                    break
        elif fmt == "dsf":
            head = _read_at(f, 0, 28)
            if len(head) == 28 and head[:4] == b"DSD ":
                meta = struct.unpack("<Q", head[20:28])[0]
                if 0 < meta < file_size:
                    b = _tag_bytes(f, meta, file_size - meta)
    if b[:3] != b"ID3":
        return None, None
    return (b[3] if len(b) > 3 else None), id3_problem(b)


# ---- tag adapters -------------------------------------------------------------


class Adapter(object):
    """One tag (kind = an ALIASES key). get() returns the alias's values or
    None when absent; set() and remove() mark the tag changed when the stored
    values change."""

    def __init__(self, kind):
        self.kind = kind
        self.changed = False

    def display(self, alias):
        return alias

    def set(self, alias, values):
        if self.get(alias) != values:
            self._set(alias, values)
            self.changed = True

    def remove(self, alias):
        if self.get(alias) is not None:
            self._remove(alias)
            self.changed = True

    def tidal(self):
        """The tag carries a TIDAL_KEYS marker."""
        return False


def _present(values):
    return values if any(v != "" for v in values) else None


class Vorbis(Adapter):
    """A Vorbis comment (FLAC, Ogg): a list of (key, value) pairs. Values are
    replaced in place, keeping the key's spelling and position. mutagen's
    VCommentDict turns item access into key lookup, so the pairs are read and
    rebuilt through the list methods."""

    def __init__(self, vc):
        Adapter.__init__(self, "vorbis")
        self.vc = vc

    def _pairs(self):
        return list(list.__iter__(self.vc))

    def get(self, alias):
        a = alias.lower()
        return _present([v for k, v in self._pairs() if k.lower() == a])

    def _replace(self, alias, values):
        a = alias.lower()
        pairs = self._pairs()
        idx = [i for i, (k, _) in enumerate(pairs) if k.lower() == a]
        key = pairs[idx[0]][0] if idx else alias
        at = idx[0] if idx else len(pairs)
        kept = [p for i, p in enumerate(pairs) if i not in idx]
        at -= sum(1 for i in idx if i < at)
        new = kept[:at] + [(key, v) for v in values] + kept[at:]
        list.clear(self.vc)
        list.extend(self.vc, new)

    def _set(self, alias, values):
        self._replace(alias, values)

    def _remove(self, alias):
        self._replace(alias, [])

    def tidal(self):
        return any(self.get(k) is not None for k in TIDAL_KEYS)


class Id3(Adapter):
    def __init__(self, tags, version):
        Adapter.__init__(self, "id3")
        self.tags = tags
        self.version = version

    def display(self, alias):
        return "TYER" if alias == "TDRC" and self.version == 3 else alias

    def _frames(self, alias):
        if alias.startswith("TXXX:"):
            desc = alias[5:].lower()
            return [f for f in self.tags.getall("TXXX") if f.desc.lower() == desc]
        if alias.startswith("UFID:"):
            return [f for f in self.tags.getall("UFID") if f.owner == alias[5:]]
        return self.tags.getall(alias)

    def get(self, alias):
        frames = self._frames(alias)
        if not frames:
            return None
        if alias.startswith("UFID:"):
            return _present([frames[0].data.decode("utf-8", "replace")])
        return _present([str(t) for t in frames[0].text])

    def _set(self, alias, values):
        from mutagen.id3 import TXXX, UFID, Encoding, Frames

        frames = self._frames(alias)
        if alias.startswith("UFID:"):
            data = values[0].encode("utf-8")
            if frames:
                frames[0].data = data
            else:
                self.tags.add(UFID(owner=alias[5:], data=data))
        elif frames:
            frames[0].encoding = Encoding.UTF8  # UTF-16 in v2.3 (update_to_v23 / save)
            frames[0].text = list(values)
            for extra in frames[1:]:  # a second TXXX whose description differs only in case
                del self.tags[extra.HashKey]
        elif alias.startswith("TXXX:"):
            self.tags.add(TXXX(encoding=Encoding.UTF8, desc=alias[5:], text=list(values)))
        else:
            self.tags.add(Frames[alias](encoding=Encoding.UTF8, text=list(values)))

    def _remove(self, alias):
        for f in self._frames(alias):
            del self.tags[f.HashKey]

    def tidal(self):
        return any(self.get("TXXX:" + k) is not None for k in TIDAL_KEYS)


class Mp4(Adapter):
    def __init__(self, tags):
        Adapter.__init__(self, "mp4")
        self.tags = tags

    def _key(self, alias):
        if alias.startswith("----:"):
            for k in self.tags.keys():
                if k.lower() == alias.lower():
                    return k
        return alias

    def get(self, alias):
        key = self._key(alias)
        if key not in self.tags:
            return None
        if alias in ("trkn", "disk"):
            out = []
            for pair in self.tags[key]:
                n, total = (tuple(pair) + (0, 0))[:2]
                if n:
                    out.append("%d/%d" % (n, total) if total else "%d" % n)
            return _present(out)
        if alias.startswith("----:"):
            return _present([bytes(v).decode("utf-8", "replace") for v in self.tags[key]])
        return _present([str(v) for v in self.tags[key]])

    def _set(self, alias, values):
        from mutagen.mp4 import MP4FreeForm

        key = self._key(alias)
        if alias in ("trkn", "disk"):
            m = re.match(r"^\s*(\d+)\s*(?:/\s*(\d+)\s*)?$", values[0])
            if not m:
                raise Refused("bad_value", "%s: %s" % (alias, values[0]))
            self.tags[key] = [(int(m.group(1)), int(m.group(2) or 0))]
        elif alias.startswith("----:"):
            self.tags[key] = [MP4FreeForm(v.encode("utf-8")) for v in values]
        else:
            self.tags[key] = list(values)

    def _remove(self, alias):
        del self.tags[self._key(alias)]

    def tidal(self):
        """A freeform atom of any mean (`----:<mean>:<name>`) named like a marker."""
        names = set(k.lower() for k in TIDAL_KEYS)
        for key in self.tags.keys():
            if key.startswith("----:") and key.split(":", 2)[-1].lower() in names:
                if any(bytes(v).strip() for v in self.tags[key]):
                    return True
        return False


class Ape(Adapter):
    def __init__(self, tags):
        Adapter.__init__(self, "ape")
        self.tags = tags

    def display(self, alias):
        return "APE:" + alias

    def _key(self, alias):
        for k in self.tags.keys():
            if k.lower() == alias.lower():
                return k
        return None

    def get(self, alias):
        from mutagen.apev2 import TEXT

        key = self._key(alias)
        if key is None or self.tags[key].kind != TEXT:
            return None
        return _present(list(self.tags[key]))

    def _set(self, alias, values):
        key = self._key(alias)
        if key is not None:
            del self.tags[key]
        self.tags[key or alias] = list(values)

    def _remove(self, alias):
        del self.tags[self._key(alias)]


# ---- opening, saving --------------------------------------------------------


class Handle(object):
    """A file's tags: `adapters` in read priority order, and save()."""

    def __init__(self, path, fmt, version):
        """`version`: the ID3v2 version id3_head found, or None."""
        self.path = path
        self.fmt = fmt
        self.version = version
        self.ape = None
        if fmt == "mp3":
            from mutagen.apev2 import APENoHeaderError, APEv2
            from mutagen.id3 import ID3, ID3NoHeaderError

            try:
                self.file_tags = ID3(path)
            except ID3NoHeaderError:
                self.file_tags = ID3()
            try:
                self.ape = Ape(APEv2(path))
            except APENoHeaderError:
                self.ape = None
            self.adapters = [Id3(self.file_tags, self.version or NEW_ID3_VERSION)]
            if self.ape is not None:
                self.adapters.append(self.ape)
            return
        if fmt in ("wav", "aiff", "dsf"):
            from mutagen.aiff import AIFF
            from mutagen.dsf import DSF
            from mutagen.wave import WAVE

            self.file = {"wav": WAVE, "aiff": AIFF, "dsf": DSF}[fmt](path)
            if self.file.tags is None:
                self.file.add_tags()
                self.version = None
            self.adapters = [Id3(self.file.tags, self.version or NEW_ID3_VERSION)]
            return
        if fmt == "flac":
            from mutagen.flac import FLAC

            self.file = FLAC(path)
        elif fmt == "mp4":
            from mutagen.mp4 import MP4

            self.file = MP4(path)
        else:
            import mutagen
            from mutagen.oggflac import OggFLAC
            from mutagen.oggopus import OggOpus
            from mutagen.oggvorbis import OggVorbis

            options = [OggOpus] if fmt == "opus" else [OggVorbis, OggOpus, OggFLAC]
            self.file = mutagen.File(path, options=options)
            if self.file is None:
                raise Refused("unreadable", "not an Ogg Vorbis, Opus or FLAC stream")
        if self.file.tags is None:
            self.file.add_tags()
        self.adapters = [Mp4(self.file.tags) if fmt == "mp4" else Vorbis(self.file.tags)]

    def save(self):
        if self.fmt == "mp3":
            if self.ape is not None and self.ape.changed:
                # mutagen drops an ID3v1 tag behind the APEv2 tag it rewrites:
                # put the old one back after it (the ID3 save below updates it).
                with open(self.path, "rb") as f:
                    f.seek(0, 2)
                    tail = _read_at(f, f.tell() - 128, 128) if f.tell() >= 128 else b""
                self.ape.tags.save(self.path)
                if tail[:3] == b"TAG":
                    with open(self.path, "r+b") as f:
                        f.seek(-128, 2)
                        if f.read(3) != b"TAG":
                            f.seek(0, 2)
                            f.write(tail)
            id3 = self.adapters[0]
            if id3.changed:
                if id3.version == 3:
                    self.file_tags.update_to_v23()
                self.file_tags.save(self.path, v1=1, v2_version=id3.version)
            return
        if self.fmt in ("wav", "aiff", "dsf"):
            id3 = self.adapters[0]
            if id3.changed:
                if id3.version == 3:
                    self.file.tags.update_to_v23()
                self.file.tags.save(self.path, v2_version=id3.version)
            return
        if self.adapters[0].changed:
            self.file.save()


ID3_FORMATS = ("mp3", "wav", "aiff", "dsf")


def id3_info(path, fmt):
    """(ID3v2 version, refusal reason), both None for other formats."""
    if fmt not in ID3_FORMATS:
        return None, None
    try:
        return id3_head(path, fmt)
    except (IOError, OSError) as exc:
        raise Refused("unreadable", str(exc)[:200])


def open_handle(path, fmt, version):
    try:
        return Handle(path, fmt, version)
    except Refused:
        raise
    except Exception as exc:  # mutagen errors, I/O
        raise Refused("unreadable", str(exc)[:200])


# ---- fields -------------------------------------------------------------------


def read_field(handle, field):
    found = []
    for ad in handle.adapters:
        for alias in ALIASES[ad.kind][field]:
            values = ad.get(alias)
            if values is not None:
                found.append((ad.display(alias), values))
    if not found:
        return {"alias": None, "values": [], "other_aliases": {}}
    return {"alias": found[0][0], "values": found[0][1], "other_aliases": dict(found[1:])}


def _norm(field, values):
    out = []
    for v in values:
        v = unicodedata.normalize("NFC", v)
        if field in NUMBER_FIELDS:
            m = re.match(r"^\s*(\d+)\s*(?:/.*)?$", v)
            if m:
                out.append(int(m.group(1)))
                continue
        out.append(v)
    return out


def matches(field, current, expect):
    return _norm(field, current) == _norm(field, expect)


def _stored(kind, alias, field, values, old):
    """`values` as stored under `alias`: the year only for a YEAR_ONLY
    alias, a number field's old total kept."""
    if alias in YEAR_ONLY.get(kind, ()):
        values = [v[:4] if re.match(r"^\d{4}", v) else v for v in values]
    if field in NUMBER_FIELDS and old and "/" in old[0] and "/" not in values[0]:
        values = [values[0].strip() + "/" + old[0].split("/", 1)[1]] + values[1:]
    return values


def write_field(handle, field, values):
    for ad in handle.adapters:
        aliases = ALIASES[ad.kind][field]
        present = [a for a in aliases if ad.get(a) is not None]
        if not values:
            for alias in present:
                ad.remove(alias)
            continue
        targets = present or [NEW_FIELD_ALIAS.get(ad.kind, {}).get(field, aliases[0])]
        for alias in targets:
            ad.set(alias, _stored(ad.kind, alias, field, values, ad.get(alias)))


# ---- commands -----------------------------------------------------------------


def file_result(path, **kw):
    out = {"path": path}
    out.update(kw)
    return out


def _reported_version(version):
    return version if version in (2, 3, 4) else None


def read_one(base_dir, rel):
    path, fmt = os.path.join(base_dir, rel), format_of(rel)
    if fmt is None:
        return file_result(
            rel, format=None, fields=None, refused=None, id3_version=None, tidal=False, error="unsupported_format", detail=None
        )
    refused = None
    version = None
    try:
        version, problem = id3_info(path, fmt)
        refused = {"reason": "id3_unsupported", "detail": problem} if problem else None
        handle = open_handle(path, fmt, version)
    except Refused as r:
        return file_result(
            rel, format=fmt, fields=None, refused=refused, id3_version=_reported_version(version), tidal=False,
            error=r.error, detail=r.detail,
        )
    fields = dict((field, read_field(handle, field)) for field in FIELDS)
    tidal = any(ad.tidal() for ad in handle.adapters)
    return file_result(
        rel, format=fmt, fields=fields, refused=refused, id3_version=_reported_version(version), tidal=tidal,
        error=None, detail=None,
    )


def write_one(base_dir, entry):
    rel, sets, expects = entry["path"], entry.get("set") or {}, entry.get("expect") or {}

    def error(code, detail=None):
        return file_result(rel, written=[], conflict={}, error=code, detail=detail)

    missing = [f for f in FIELDS if f in sets and f not in expects]
    if missing:
        return error("missing_expect", ",".join(missing))
    path, fmt = os.path.join(base_dir, rel), format_of(rel)
    if fmt is None:
        return error("unsupported_format")
    try:
        # Refused before mutagen parses the file: nothing is guessed.
        version, problem = id3_info(path, fmt)
        if problem:
            return error("id3_unsupported", problem)
        handle = open_handle(path, fmt, version)
    except Refused as r:
        return error(r.error, r.detail)
    written, conflict = [], {}
    try:
        for field in FIELDS:
            if field not in sets:
                continue
            current = read_field(handle, field)["values"]
            if not matches(field, current, expects[field]):
                conflict[field] = current
                continue
            write_field(handle, field, sets[field])
            written.append(field)
    except Refused as r:
        return error(r.error, r.detail)
    try:
        handle.save()
    except Exception as exc:
        return error("write_failed", str(exc)[:200])
    return file_result(rel, written=written, conflict=conflict, error=None, detail=None)


def check_values(where, mapping):
    if not isinstance(mapping, dict):
        fail(2, "bad_job: %s must be an object" % where)
    for field, values in mapping.items():
        if field not in FIELDS:
            fail(2, "unknown_field: %s" % field)
        if not isinstance(values, list) or not all(isinstance(v, str) for v in values):
            fail(2, "bad_job: %s.%s must be a list of strings" % (where, field))


def read_job():
    try:
        job = json.loads(sys.stdin.buffer.read().decode("utf-8"))
    except ValueError as exc:  # UnicodeDecodeError included
        fail(2, "bad_job: %s" % exc)
    if not isinstance(job, dict) or not isinstance(job.get("base_dir"), str) or not isinstance(job.get("files"), list):
        fail(2, "bad_job: expected {\"base_dir\": ..., \"files\": [...]}")
    if not os.path.isdir(job["base_dir"]):
        fail(2, "bad_job: base_dir is not a directory")
    seen = set()
    for entry in job["files"]:
        if not isinstance(entry, dict):
            fail(2, "bad_job: a files entry must be an object")
        check_path(job["base_dir"], entry.get("path"))
        if entry["path"] in seen:
            fail(2, "bad_job: %s listed twice" % entry["path"])
        seen.add(entry["path"])
        check_values("set", entry.get("set", {}))
        check_values("expect", entry.get("expect", {}))
    return job


def main():
    global MUTAGEN_VERSION
    try:
        import mutagen

        MUTAGEN_VERSION = mutagen.version_string
    except ImportError:
        MUTAGEN_VERSION = None
    args = sys.argv[1:]
    command = args[0] if args else None
    if command == "read":
        if len(args) < 3 or not os.path.isdir(args[1]):
            fail(2, USAGE)
        for rel in args[2:]:
            check_path(args[1], rel)
    elif command == "write":
        if len(args) != 1:
            fail(2, USAGE)
        job = read_job()
    else:
        fail(2, USAGE)
    if MUTAGEN_VERSION is None:
        fail(3, "mutagen_unavailable")
    sys.stdin = open(os.devnull)
    if command == "read":
        files = [read_one(args[1], rel) for rel in args[2:]]
    else:
        files = [write_one(job["base_dir"], entry) for entry in job["files"]]
    emit({"files": files})


if __name__ == "__main__":
    main()
