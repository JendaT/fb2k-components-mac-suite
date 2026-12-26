//
//  IntakeLibraryIndex.cpp
//  foo_jl_intake
//

#include "intake/IntakeLibraryIndex.h"

#include "intake/IntakePath.h"

#include <unordered_set>

JL_COMPONENT_BEGIN(intake)

std::shared_ptr<const LibraryIndex> LibraryIndex::build(const std::vector<PlacedRootFiles> &roots,
                                                        const MountAliases &aliases, path::Style style) {
    auto index = std::make_shared<LibraryIndex>(Token{});
    // The tie rule needs each id's kind: a placed root beats a tombstone,
    // then the lowest id.
    std::unordered_set<std::string> tombstones;
    for (const PlacedRootFiles &root : roots) {
        if (root.tombstone) tombstones.insert(root.id);
    }
    auto wins = [&tombstones](const std::string &existing, const std::string &candidate) {
        const bool existingTomb = tombstones.count(existing) > 0;
        const bool candidateTomb = tombstones.count(candidate) > 0;
        if (existingTomb != candidateTomb) return existingTomb;  // the placed one wins
        return candidate < existing;                             // then the lowest id
    };
    std::string libraryPath;
    std::string normalized;
    std::string aliased;
    for (const PlacedRootFiles &root : roots) {
        bool any = false;
        for (size_t i = 0; i < root.files.size(); i++) {
            if (root.files[i].shadow) continue;  // not placed: no library copy
            if (!libraryPathFor(root, i, libraryPath, style)) continue;
            if (normalizePath(libraryPath, normalized, style) != PathStatus::Ok) continue;
            const std::string_view key = aliases.rewrite(normalized, aliased);
            index->byPath_.insert(key, root.id, wins);
            any = true;
        }
        if (any) index->rootCount_++;
    }
    return index;
}

std::shared_ptr<const LibraryIndex> LibraryIndex::empty() {
    // Never destroyed: the loader's lane may ask for it while exit() runs.
    static const auto &none = *new std::shared_ptr<const LibraryIndex>(std::make_shared<LibraryIndex>(Token{}));
    return none;
}

const std::string *LibraryIndex::rootForKey(std::string_view key) const {
    return byPath_.find(key);
}

JL_COMPONENT_END
