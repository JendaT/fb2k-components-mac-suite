"""tag_album as in beets 1.6: MusicBrainz errors are logged, not raised."""

import sys
from collections import namedtuple

from . import mb

Proposal = namedtuple("Proposal", ("candidates", "recommendation"))
AlbumMatch = namedtuple("AlbumMatch", ("distance", "info", "mapping", "extra_items", "extra_tracks"))


def _logged(albums):
    try:
        for info in albums:
            yield info
    except mb.MusicBrainzAPIError as exc:
        print("stub beets: %s" % exc.reason, file=sys.stderr)


def _by_id(release_id):
    info = mb.album_for_id(release_id)
    if info:
        yield info


def tag_album(items, search_artist=None, search_album=None, search_ids=[]):
    found = []
    for i in search_ids:
        found += _logged(_by_id(i))
    if not search_ids:
        found += _logged(mb.match_album("Stub Artist", "Stub Album", len(items)))
    return "Stub Artist", "Stub Album", Proposal([AlbumMatch(0.05, info, {}, [], []) for info in found], 0)
