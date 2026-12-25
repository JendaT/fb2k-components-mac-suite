//
//  IntakeLibraryIndex.h
//  foo_jl_intake
//
//  Library path -> root, for rows already swapped to their library copies
//  (doc 04 v1.2 "Delete local copy": "A library index (library path ->
//  root) covers swapped rows"; PLAN.md B9, verify gap 2).
//
//  Entries: for every root that is placed with placed.verified, or gc_done
//  with the placed block its tombstone keeps (tag plan step 7), and whose
//  sidecar files[] the loader could read (PlacedRootFiles), each non-shadow
//  file's library path, by the same rule as Swap (IntakeSwapPlanner
//  libraryPathFor: target_path + "/" + files[].path), keyed like a row:
//  IntakePath-normalized (NFC), then the mount aliases the view was built
//  with, so a row on another mount of the share, or in the other Unicode
//  form, finds it. Ties (two roots claiming one library path):
//  a placed root wins over a gc_done one (PlacedRootFiles::tombstone: an
//  album placed again over a cleaned-up one is the live record), otherwise
//  the lowest id.
//
//  Use: only the context menu asks it, so a row swapped
//  to its library path still maps to its root for "Delete local copy…"
//  (placed roots only) and "Edit library tags…" (placed and gc_done
//  roots: a cleaned-up album has no income rows left, so its library rows
//  are the only way to open it, by id). decorate() never reads it: library
//  rows are not intake rows and get no tint, no icon and no badge (doc 04
//  v1.2 "Row decorations").
//
//  Thread-safety: immutable once built; any number of threads may read it.
//

#pragma once

#include <cstddef>
#include <memory>
#include <string>
#include <string_view>
#include <vector>

#include "intake/IntakeMountAliases.h"
#include "common/Base.h"
#include "common/Path.h"
#include "intake/IntakePathMap.h"
#include "intake/IntakePlacedFiles.h"

JL_COMPONENT_BEGIN(intake)

class LibraryIndex {
public:
    // `roots`: the placed, verified roots and the gc_done ones with their
    // sidecar files (the caller filters by status and marks the gc_done
    // ones as tombstones).
    static std::shared_ptr<const LibraryIndex> build(const std::vector<PlacedRootFiles> &roots,
                                                     const MountAliases &aliases, path::Style style = path::Style::Posix);
    static std::shared_ptr<const LibraryIndex> empty();

    // The root id for a row's match key (normalized, then aliased, as
    // IntakeView builds it), or nullptr.
    const std::string *rootForKey(std::string_view key) const;

    size_t size() const { return byPath_.size(); }  // library paths
    size_t rootCount() const { return rootCount_; } // roots with at least one path
    bool isEmpty() const { return byPath_.empty(); }

    LibraryIndex(const LibraryIndex &) = delete;
    LibraryIndex &operator=(const LibraryIndex &) = delete;

private:
    struct Token {};

public:
    explicit LibraryIndex(Token) {}

private:
    PathMap<std::string> byPath_;
    size_t rootCount_ = 0;
};

JL_COMPONENT_END
