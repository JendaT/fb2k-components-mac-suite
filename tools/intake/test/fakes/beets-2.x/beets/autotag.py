import os
import socket
import sys
from typing import NamedTuple

from beets import plugins
from beets.library import Item

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "beets-common"))
import stub_releases  # noqa: E402


class AlbumMatch(NamedTuple):
    distance: object
    info: object
    mapping: dict


class Proposal(NamedTuple):
    candidates: list
    recommendation: int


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
    mapping, _extra_items, _extra_tracks = stub_releases.assign(items, info.tracks)
    return AlbumMatch(Distance(distance), info, mapping)


# What each loaded metadata-source plugin yields: (data_source, album_id, distance).
PLUGIN_CANDIDATES = {
    "musicbrainz": [("MusicBrainz", "mb-%d" % n, 0.05 * n) for n in range(1, 6)],
    "discogs": [("Discogs", "1234", 0.08)],
    "spotify": [("Spotify", "sp-1", 0.01)],
}


def _candidates(items, search_ids):
    out = []
    if search_ids:
        # album-for-id: every metadata plugin is asked; only the musicbrainz
        # plugin knows MBIDs.
        print("stub beets: search_ids %s" % search_ids)
        if "musicbrainz" in plugins.loaded:
            for release_id in search_ids:
                if release_id in stub_releases.RELEASES:
                    info = _album(stub_releases.RELEASES[release_id])
                    out.append(_match(stub_releases.ID_DISTANCE, info, items))
        return out
    for name in plugins.loaded:
        for source, album_id, dist in PLUGIN_CANDIDATES.get(name, []):
            info = _album(stub_releases.search_album(source, album_id, "Stub Artist", "STUB-2", items))
            out.append(_match(dist, info, items))
    return sorted(out, key=lambda m: float(m.distance))


def _is_items(items):
    return isinstance(items, list) and all(isinstance(i, Item) for i in items)


def _report_timeout():
    # The shim's stdout goes to stderr while beets runs.
    print("stub beets: socket timeout %r" % socket.getdefaulttimeout())


if os.environ.get("STUB_BEETS_API") == "2.4":

    def tag_album(items, search_artist=None, search_album=None, search_ids=[]):
        if not _is_items(items):
            raise TypeError("beets 2.4-2.13 tag_album takes the item list")
        _report_timeout()
        return "Stub Artist", "Stub Album", Proposal(_candidates(items, search_ids), 0)

else:

    class Source(NamedTuple):
        items: list

        @classmethod
        def from_items(cls, items):
            return cls(items=items)

    def tag_album(source, search_artist=None, search_name=None, search_ids=[]):
        if not (isinstance(source, Source) and _is_items(source.items)):
            # What beets 2.14 does when handed the item list.
            raise AttributeError("'%s' object has no attribute 'desc'" % type(source).__name__)
        _report_timeout()
        return Proposal(_candidates(source.items, search_ids), 0)
