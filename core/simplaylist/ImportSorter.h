//
//  ImportSorter.h
//  foo_simplaylist_mac
//
//  Pure ordering logic for tracks arriving via drop / "add to playlist".
//
//  No foobar2000 SDK dependency so it can be unit-tested standalone.
//  fb2k/TrackImport.cpp asks for it once an import is read.
//

#pragma once

#include "common/Base.h"

#include <cstddef>
#include <string>
#include <vector>

JL_COMPONENT_BEGIN(simplaylist)

// One track's sort inputs, already formatted by titleformat.
// `albumArtist` is %album artist%, which foobar2000 resolves to %artist% when
// no ALBUMARTIST tag exists — the reason compilations need special handling.
struct ImportSortKey {
    std::string folder;  // $directory_path(%path%): the folder the track sits in; empty for all-one-folder callers
    std::string albumArtist;
    std::string album;
    int disc = 0;
    int track = 0;
    std::string path;
};

// Plan the order incoming tracks should be inserted in.
//
// Folders first: tracks of one folder stay together, and folders follow each other in natural order of their paths
// (digit runs compare as numbers, ASCII letters ignore case), so "CD2" comes before "CD10" and dropping many folders
// never mixes one folder's tracks into another's. Subfolders of a dropped folder are folders of their own.
//
// Inside a folder, tracks sort by (album artist, album, disc, track, path), which puts an album in running order
// whatever its file names say, and a folder of tracks from several albums album by album.
//
// That breaks down for compilations: sources with no ALBUMARTIST tag (streaming tracks, loose files) report each
// track's own artist as the album artist, so a Various Artists album would be scattered alphabetically by performer
// with its track numbers interleaved. So: when one album title carries more than one distinct album artist within a
// folder, that album is treated as a compilation and its tracks sort by (album, disc, track) alone, keeping the
// release contiguous and in running order. Albums with a consistent album artist are unaffected. Tracks with no album
// title are never grouped this way: they have no release to keep together.
//
// Returns indices into `keys` in insertion order; ties keep their input order.
std::vector<size_t> planImportOrder(const std::vector<ImportSortKey> &keys);

// Natural order of two folder paths, as planImportOrder orders folders: digit runs compare by value (leading zeros
// ignored, the shorter run first on equal value), ASCII letters without case, other bytes as they are. Exposed for
// tests.
bool folderNaturalLess(const std::string &a, const std::string &b);

JL_COMPONENT_END
