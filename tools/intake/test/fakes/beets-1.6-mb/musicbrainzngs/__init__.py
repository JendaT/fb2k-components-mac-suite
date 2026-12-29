from . import musicbrainz


def request(what):
    return musicbrainz._safe_read(musicbrainz.OPENER, what)
