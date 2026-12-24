import os
import socket
import sys
from collections import namedtuple

from beets.library import Item

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "beets-common"))
import stub_releases  # noqa: E402

Proposal = namedtuple("Proposal", ("candidates", "recommendation"))
AlbumMatch = namedtuple("AlbumMatch", ("distance", "info", "mapping", "extra_items", "extra_tracks"))


class Distance:
    """Not a float: the shim must convert with float()."""

    def __init__(self, value):
        self.value = value

    def __float__(self):
        return self.value


class AlbumInfo:
    def __init__(self, **fields):
        self.__dict__.update(fields)


class TrackInfo:
    def __init__(self, **fields):
        self.__dict__.update(fields)


def _album(fields):
    fields = dict(fields)
    fields["tracks"] = [TrackInfo(**t) for t in fields["tracks"]]
    return AlbumInfo(**fields)


def _match(distance, info, items):
    mapping, extra_items, extra_tracks = stub_releases.assign(items, info.tracks)
    return AlbumMatch(Distance(distance), info, mapping, extra_items, extra_tracks)


def tag_album(items, search_artist=None, search_album=None, search_ids=[]):
    if not (isinstance(items, list) and all(isinstance(i, Item) for i in items)):
        raise TypeError("beets 1.6 tag_album takes the item list")
    # The shim's stdout goes to stderr while beets runs.
    print("stub beets: socket timeout %r" % socket.getdefaulttimeout())
    if search_ids:
        # album-for-id (MusicBrainz is built in), then assign_items.
        print("stub beets: search_ids %s" % search_ids)
        found = [stub_releases.RELEASES[i] for i in search_ids if i in stub_releases.RELEASES]
        matches = [_match(stub_releases.ID_DISTANCE, _album(r), items) for r in found]
        return "Stub Artist", "Stub Album", Proposal(matches, 0)
    # STUB_BEETS_CANDIDATES=n: n MusicBrainz candidates (default 1).
    count = int(os.environ.get("STUB_BEETS_CANDIDATES", "1"))
    matches = []
    for n in range(count):
        album_id = "mb-16" if n == 0 else "mb-16-%d" % (n + 1)
        info = _album(stub_releases.search_album("MusicBrainz", album_id, "Stub Artist", "STUB-16", items))
        matches.append(_match(0.07123 + 0.1 * n, info, items))
    return "Stub Artist", "Stub Album", Proposal(matches, 0)
