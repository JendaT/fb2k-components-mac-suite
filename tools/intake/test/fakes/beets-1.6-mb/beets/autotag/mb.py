"""beets 1.6's mb module: a search, then one request per release found."""

import musicbrainzngs
from musicbrainzngs import musicbrainz


class MusicBrainzAPIError(Exception):
    def __init__(self, reason):
        super().__init__(reason)
        self.reason = "MusicBrainz not reachable" if isinstance(reason, musicbrainz.WebServiceError) else reason


class AlbumInfo:
    def __init__(self, album_id):
        self.album_id = album_id
        self.album, self.artist, self.data_source = "Stub Album", "Stub Artist", "MusicBrainz"
        self.year, self.label, self.catalognum, self.tracks = 2012, None, None, []


def _get(what):
    try:
        return musicbrainzngs.request(what)
    except musicbrainz.WebServiceError as exc:
        raise MusicBrainzAPIError(exc)


def match_album(artist, album, tracks=None, extra_tags=None):
    for release_id in _get("search").split():
        info = album_for_id(release_id)
        if info is not None:
            yield info


def album_for_id(release_id):
    _get("release")
    return AlbumInfo(release_id)
