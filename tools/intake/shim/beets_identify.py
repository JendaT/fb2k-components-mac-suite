#!/usr/bin/env python3
"""Thin beets adapter for the intake CLI (doc 02, hard path).

Usage: beets_identify.py <release_dir> <file>... --json
       beets_identify.py --release <mbid>|search <release_dir> <file>... --json

Each <file> is one of the release's audio files, relative to <release_dir>
(the form of the sidecar's files[].path, so disc subdirs such as cd1/01.flac
come along). The caller picks the files; the shim never lists the dir. A file
that is absolute, has a `..` component, resolves outside <release_dir> or is
not an existing regular file is refused. Files without an audio extension and
AppleDouble `._` files are skipped.

Runs beets' autotag candidate search WITHOUT the import flow. Prints one JSON
document on stdout:

  {"candidates": [{"source": ..., "release_id": ..., "artist": ...,
    "album": ..., "year": ..., "label": ..., "catno": ..., "distance": ...,
    "track_mapping": {...}}]}

track_mapping is keyed by the <file> argument as given. Or {"error": "..."}.
Exit codes: 0 ok, 2 bad invocation (usage, a refused file, no audio file
among the files), 3 beets unavailable or beets error.

Release mode (--release, first argument): one MusicBrainz release with
beets' item -> track assignment for the given files. `--release <mbid>`
looks the release up by id; `--release search` runs the normal search and
takes the best MusicBrainz candidate. Both go through tag_album (by API
shape, see below): with search_ids=[<mbid>] it is beets' album-for-id plus
assign_items and the distance. Prints:

  {"release": {"release_id", "artist", "album", "date", "original_date",
    "label", "catno", "country", "media", "albumdisambig", "track_count",
    "artist_id", "tracks": [...], "unmatched_files": [...], "distance",
    "alternatives": [...]}}

"artist" is the artist credit as printed (beets' artist_credit, else
artist); dates are YYYY[-MM[-DD]]. "tracks" has one entry per matched file,
in argument order: {"file" (the <file> argument as given), "title",
"artist" (credit), "disc", "track", "length", "track_id" (the recording
MBID, MUSICBRAINZ_TRACKID), "release_track_id"}. "unmatched_files" are the
audio files beets mapped to no track. "alternatives" (search only, else [])
are up to 3 more MusicBrainz candidates from the same search: {"release_id",
"distance", "title", "date", "country", "format", "catno", "track_count"},
null where beets has no value; nothing more is fetched. An <mbid> that is
not a UUID: exit 2. No MusicBrainz release found: {"error":
"mb_release_not_found"}, exit 3.

MusicBrainz failures: beets with MusicBrainz built in (< 2.4) only logs one
and goes on without a result. When that leaves no candidate, in either mode,
the shim reports {"error": "beets_error: MusicBrainz not reachable"}, exit 3
(see watch_musicbrainz). With a newer beets a failure still reads as nothing
found. A request that fails for the moment is tried again after a short
constant pause (see retry_soon).

Supports beets 1.6 and 2.x. The API shape is detected, not assumed:
- beets >= 2.4 has no built-in MusicBrainz; every metadata source is a plugin.
  The shim loads the plugins named in the beets config's `plugins` list
  (beets' default config lists `musicbrainz`) before tagging. Older beets has
  MusicBrainz built in, and the shim loads no plugins there.
- beets >= 2.14 takes a Source and returns Proposal(candidates,
  recommendation); older beets takes the items and returns
  (artist, album, Proposal).

Only MusicBrainz ("mb") and Discogs ("discogs") candidates are reported;
candidates from other metadata plugins are dropped. Never writes to the
library or the release dir: pure read + network lookup.
"""

import contextlib
import inspect
import json
import os
import re
import socket
import sys
import time

AUDIO_EXTS = {".flac", ".mp3", ".wav", ".aiff", ".aif", ".m4a", ".ogg", ".ape", ".wv", ".dsf", ".dff"}
SOURCES = {"musicbrainz": "mb", "discogs": "discogs"}
MAX_CANDIDATES = 5
SOCKET_TIMEOUT_S = 30  # socket.setdefaulttimeout, in seconds (see main)
MB_RETRY_PAUSE_S = 1.2  # see retry_soon
MB_TRIES = 20
USAGE = "usage: beets_identify.py <release_dir> <file>... --json"
RELEASE_USAGE = "usage: beets_identify.py --release <mbid>|search <release_dir> <file>... --json"
MBID = re.compile(r"^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$", re.IGNORECASE)
MAX_ALTERNATIVES = 3

_STDOUT = sys.stdout


def is_audio(rel):
    name = os.path.basename(rel)
    return os.path.splitext(name)[1].lower() in AUDIO_EXTS and not name.startswith("._")


def emit(doc):
    _STDOUT.write(json.dumps(doc) + "\n")
    _STDOUT.flush()


def fail(code, error):
    emit({"error": error})
    sys.exit(code)


def load_metadata_plugins(plugins):
    """beets >= 2.4: load_plugins() takes no arguments and loads the config's
    `plugins` list itself (pluginpath, disabled_plugins and the legacy
    musicbrainz.enabled flag included). Older beets takes explicit names and
    has MusicBrainz built in, so nothing is loaded there."""
    if not inspect.signature(plugins.load_plugins).parameters:
        plugins.load_plugins()


def retry_soon():
    """MusicBrainz turns away a share of all requests at random (HTTP 503,
    Retry-After: 1). musicbrainzngs waits 2, 4, 6 ... 14 s between its 8
    tries, up to 56 s for one request; here it is a constant pause, still
    above MusicBrainz' limit of 1 request/s, and more tries. Nothing changes
    when beets does not use musicbrainzngs, or one of another shape."""
    try:
        from musicbrainzngs import musicbrainz as client

        safe_read = client._safe_read
        if "max_retries" not in inspect.signature(safe_read).parameters:
            return
        network_error = client.NetworkError
    except (ImportError, AttributeError):
        return

    def read(opener, req, body=None, **_):
        for left in range(MB_TRIES - 1, -1, -1):
            try:
                return safe_read(opener, req, body, max_retries=1)
            except network_error as exc:
                # Out of its one try it says so in `message`; an error that
                # it does not retry (no network) has only a cause.
                if left == 0 or getattr(exc, "message", None) is None:
                    raise
            time.sleep(MB_RETRY_PAUSE_S)

    client._safe_read = read


def watch_musicbrainz():
    """The MusicBrainz errors beets meets from now on, as a list that fills:
    beets logs them and goes on as if nothing was found. Always empty when
    MusicBrainz is not built into beets (>= 2.4)."""
    errors = []
    try:
        from beets.autotag import mb

        match_album, album_for_id, api_error = mb.match_album, mb.album_for_id, mb.MusicBrainzAPIError
    except (ImportError, AttributeError):
        return errors

    def watched_match(*args, **kwargs):  # a generator, as match_album: it fails while it is read
        try:
            yield from match_album(*args, **kwargs)
        except api_error as exc:
            errors.append(exc)
            raise

    def watched_id(*args, **kwargs):
        try:
            return album_for_id(*args, **kwargs)
        except api_error as exc:
            errors.append(exc)
            raise

    mb.match_album, mb.album_for_id = watched_match, watched_id
    return errors


def album_candidates(autotag, items, search_ids=None):
    """Candidate AlbumMatches, best first, from either tag_album API shape.
    With search_ids, beets looks those ids up (album-for-id) instead of
    searching; every shape takes search_ids."""
    # beets >= 2.14: tag_album(Source) -> Proposal(candidates, recommendation).
    # Older: tag_album(items) -> (cur_artist, cur_album, Proposal).
    arg = autotag.Source.from_items(items) if hasattr(autotag, "Source") else items
    result = autotag.tag_album(arg, search_ids=search_ids) if search_ids else autotag.tag_album(arg)
    proposal = result if hasattr(result, "candidates") else result[2]
    return list(proposal.candidates)


def serialize(candidates, rel_of):
    """rel_of: item.path -> the <file> argument it was read from."""
    out = []
    for match in candidates:
        info = match.info
        source = SOURCES.get((info.data_source or "").lower())
        if source is None:
            continue
        mapping = {}
        for item, track in (match.mapping or {}).items():
            name = rel_of.get(item.path)
            if name is None:  # not one of ours; never expected
                name = os.path.basename(os.fsdecode(item.path))
            mapping[name] = track.title or ""
        out.append(
            {
                "source": source,
                "release_id": str(info.album_id) if info.album_id else None,
                "artist": info.artist,
                "album": info.album,
                "year": str(info.year) if info.year else None,
                "label": info.label,
                "catno": info.catalognum,
                "distance": round(float(match.distance), 4),
                "track_mapping": mapping or None,
            }
        )
        if len(out) == MAX_CANDIDATES:
            break
    return out


class ReleaseNotFound(Exception):
    pass


def text(value):
    """A beets string field as JSON: None for missing or empty."""
    if value is None or value == "":
        return None
    return str(value)


def number(value):
    try:
        return int(value) if value is not None else None
    except (TypeError, ValueError):
        return None


def ymd(year, month, day):
    """YYYY[-MM[-DD]], or None without a year."""
    year, month, day = number(year), number(month), number(day)
    if not year:
        return None
    out = "%04d" % year
    if month:
        out += "-%02d" % month
        if day:
            out += "-%02d" % day
    return out


def credit(info):
    """The artist credit as printed, else the artist."""
    return text(getattr(info, "artist_credit", None)) or text(getattr(info, "artist", None))


def is_mb(info):
    return SOURCES.get((getattr(info, "data_source", None) or "").lower()) == "mb"


def track_count(info):
    tracks = getattr(info, "tracks", None)
    return len(tracks) if tracks is not None else None


def album_date(info):
    return ymd(getattr(info, "year", None), getattr(info, "month", None), getattr(info, "day", None))


def track_doc(name, track):
    medium_index = number(getattr(track, "medium_index", None))
    length = getattr(track, "length", None)
    return {
        "file": name,
        "title": text(getattr(track, "title", None)),
        "artist": credit(track),
        "disc": number(getattr(track, "medium", None)),
        "track": medium_index if medium_index is not None else number(getattr(track, "index", None)),
        "length": round(float(length), 3) if length is not None else None,
        "track_id": text(getattr(track, "track_id", None)),
        "release_track_id": text(getattr(track, "release_track_id", None)),
    }


def release_doc(match, items, files):
    """The release mode document for one AlbumMatch. `items` and `files` are
    parallel: the Item read from each <file> argument."""
    info = match.info
    by_path = {item.path: track for item, track in (match.mapping or {}).items()}
    tracks, unmatched = [], []
    for item, name in zip(items, files):
        track = by_path.get(item.path)
        if track is None:
            unmatched.append(name)
        else:
            tracks.append(track_doc(name, track))
    return {
        "release_id": text(getattr(info, "album_id", None)),
        "artist": credit(info),
        "album": text(getattr(info, "album", None)),
        "date": album_date(info),
        "original_date": ymd(
            getattr(info, "original_year", None),
            getattr(info, "original_month", None),
            getattr(info, "original_day", None),
        ),
        "label": text(getattr(info, "label", None)),
        "catno": text(getattr(info, "catalognum", None)),
        "country": text(getattr(info, "country", None)),
        "media": text(getattr(info, "media", None)),
        "albumdisambig": text(getattr(info, "albumdisambig", None)),
        "track_count": track_count(info),
        "artist_id": text(getattr(info, "artist_id", None)),
        "tracks": tracks,
        "unmatched_files": unmatched,
        "distance": round(float(match.distance), 4),
        "alternatives": [],
    }


def alternative(match):
    """A search candidate as listed under "alternatives": only what the
    search already fetched."""
    info = match.info
    return {
        "release_id": text(getattr(info, "album_id", None)),
        "distance": round(float(match.distance), 4),
        "title": text(getattr(info, "album", None)),
        "date": album_date(info),
        "country": text(getattr(info, "country", None)),
        "format": text(getattr(info, "media", None)),
        "catno": text(getattr(info, "catalognum", None)),
        "track_count": track_count(info),
    }


def release_mode(autotag, items, files, release):
    """`release`: a lowercase MBID, or "search"."""
    search_ids = None if release == "search" else [release]
    # Only MusicBrainz candidates: an id lookup may also ask other metadata
    # plugins. A merged MBID comes back under its new id, so the id is not
    # compared.
    matches = [m for m in album_candidates(autotag, items, search_ids) if is_mb(m.info)]
    if not matches:
        raise ReleaseNotFound()
    doc = release_doc(matches[0], items, files)
    if release == "search":
        doc["alternatives"] = [alternative(m) for m in matches[1 : 1 + MAX_ALTERNATIVES]]
    return {"release": doc}


def check_file(release_dir, rel):
    """Exit 2 unless `rel` names an existing regular file inside release_dir."""
    if os.path.isabs(rel) or ".." in rel.split("/"):
        fail(2, "file_outside_release_dir: %s" % rel)
    root = os.path.realpath(release_dir)
    real = os.path.realpath(os.path.join(root, rel))
    if os.path.commonpath([root, real]) != root:  # a symlink pointing out
        fail(2, "file_outside_release_dir: %s" % rel)
    if not os.path.isfile(real):
        fail(2, "file_not_found: %s" % rel)


def main():
    args = [a for a in sys.argv[1:] if a != "--json"]
    usage, release = USAGE, None
    if args and args[0] == "--release":
        usage = RELEASE_USAGE
        if len(args) < 2:
            fail(2, usage)
        release, args = args[1], args[2:]
        if release != "search":
            if not MBID.match(release):
                fail(2, "bad_mbid: %s" % release)
            release = release.lower()
    if len(args) < 2 or not os.path.isdir(args[0]):
        fail(2, usage)
    release_dir, files = args[0], args[1:]
    for rel in files:
        check_file(release_dir, rel)
    files = [f for f in files if is_audio(f)]
    if not files:
        fail(2, "no_audio_files")

    # Neither musicbrainzngs (beets 1.6's MusicBrainz client) nor beets sets a
    # socket timeout, so a stalled connection blocked the shim forever. With a
    # default one a stalled read raises socket.timeout, which musicbrainzngs
    # retries like other transient errors. Set before beets is imported. The
    # CLI also limits the whole run (structure.yaml assign.shim_timeout_s).
    socket.setdefaulttimeout(SOCKET_TIMEOUT_S)

    # Keep stdout pure JSON (beets and plugins may print), and make any
    # interactive prompt (e.g. discogs OAuth without a token) fail instead of
    # blocking or writing a token file.
    sys.stdin = open(os.devnull)
    with contextlib.redirect_stdout(sys.stderr):
        try:
            from beets import autotag, plugins
            from beets.library import Item
        except ImportError:
            fail(3, "beets_unavailable")

        try:
            items = [Item.from_path(os.fsencode(os.path.join(release_dir, f))) for f in files]
            load_metadata_plugins(plugins)
            retry_soon()
            mb_errors = watch_musicbrainz()
            if release is None:
                rel_of = {item.path: f for item, f in zip(items, files)}
                doc = {"candidates": serialize(album_candidates(autotag, items), rel_of)}
            else:
                doc = release_mode(autotag, items, files, release)
        except ReleaseNotFound:
            doc = None
        except Exception as exc:  # network failures, beets internals
            fail(3, "beets_error: %s" % exc)
    if mb_errors and (doc is None or doc.get("candidates") == []):
        fail(3, "beets_error: %s" % (getattr(mb_errors[0], "reason", None) or mb_errors[0]))
    if doc is None:
        fail(3, "mb_release_not_found")
    emit(doc)


if __name__ == "__main__":
    main()
