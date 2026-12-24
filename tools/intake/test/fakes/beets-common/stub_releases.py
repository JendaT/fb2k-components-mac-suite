"""Synthetic MusicBrainz data shared by the stub beets packages (beets-1.6,
beets-2.x) for the shim's release mode (test/beets-release.test.ts).

RELEASES: what beets' album-for-id finds, keyed by release MBID. A file
whose title (from its name, "01 - Alpha.flac" -> "Alpha") matches a track
title is mapped to that track; other files stay unmatched, as beets'
assign_items leaves extra items. search_candidates(): what a normal search
finds, as (data_source, album_id, distance) triples per stub.
"""

RELEASE_ID = "1b2c3d4e-5f60-4a7b-8c9d-0e1f2a3b4c5d"
ID_DISTANCE = 0.0312

RELEASES = {
    RELEASE_ID: {
        "album": "Stub Album",
        "album_id": RELEASE_ID,
        "artist": "Stub Artist",
        "artist_credit": "Stub Artíst",
        "artist_id": "a0000000-0000-4000-8000-000000000001",
        "year": 2012,
        "month": 3,
        "day": None,
        "original_year": 2011,
        "original_month": 11,
        "original_day": 5,
        "label": "Stub Label",
        "catalognum": "STUB-1",
        "country": "XE",
        "media": "CD",
        "albumdisambig": "stub edition",
        "data_source": "MusicBrainz",
        "tracks": [
            {
                "title": "Alpha",
                "artist": "Stub Artist",
                "artist_credit": "Stub Artíst feat. Stub Guest",
                "medium": 1,
                "medium_index": 1,
                "index": 1,
                "length": 241.5,
                "track_id": "r0000000-0000-4000-8000-000000000001",
                "release_track_id": "t0000000-0000-4000-8000-000000000001",
            },
            {
                "title": "Beta",
                "artist": "Stub Artist",
                "artist_credit": None,
                "medium": 1,
                "medium_index": 2,
                "index": 2,
                "length": 180.0,
                "track_id": "r0000000-0000-4000-8000-000000000002",
                "release_track_id": "t0000000-0000-4000-8000-000000000002",
            },
            {
                # No file is named after it: an extra track, never reported.
                "title": "Unheard",
                "artist": "Stub Artist",
                "artist_credit": None,
                "medium": 1,
                "medium_index": 3,
                "index": 3,
                "length": 60.0,
                "track_id": "r0000000-0000-4000-8000-000000000003",
                "release_track_id": "t0000000-0000-4000-8000-000000000003",
            },
        ],
    },
}


def search_album(data_source, album_id, artist, catalognum, items):
    """A search candidate's album fields; its tracks are the given items'
    titles, in order, so every item maps to one."""
    return {
        "album": "Stub Album",
        "album_id": album_id,
        "artist": artist,
        "artist_credit": None,
        "artist_id": None,
        "year": 2012,
        "month": None,
        "day": None,
        "original_year": None,
        "original_month": None,
        "original_day": None,
        "label": "Stub Label",
        "catalognum": catalognum,
        "country": "XE",
        "media": "Digital Media",
        "albumdisambig": None,
        "data_source": data_source,
        "tracks": [
            {
                "title": item.title,
                "artist": artist,
                "artist_credit": None,
                "medium": 1,
                "medium_index": n,
                "index": n,
                "length": None,
                "track_id": "%s-r%d" % (album_id, n),
                "release_track_id": "%s-t%d" % (album_id, n),
            }
            for n, item in enumerate(items, 1)
        ],
    }


def assign(items, tracks):
    """item -> track by title; (mapping, extra_items, extra_tracks)."""
    mapping = {}
    free = list(tracks)
    for item in items:
        for track in free:
            if track.title.lower() == item.title.lower():
                mapping[item] = track
                free.remove(track)
                break
    extra = [i for i in items if i not in mapping]
    return mapping, extra, free
