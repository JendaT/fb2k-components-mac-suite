//
//  DragPlan.h
//  foo_simplaylist_mac
//
//  What a drag of tracks carries besides the playlist's own payload: the tracks whose path reads as text, their entity list
//  for another component's drop, and which of their files go as they are, which as promises.
//

#pragma once

#include "HostText.h"
#include "VolumeLocality.h"
#include "common/DragEntities.h"

#include <functional>
#include <optional>
#include <string>
#include <vector>

JL_COMPONENT_BEGIN(simplaylist)

struct DragTrack {
    std::string path;      // the host's
    HostFileStats stats;   // of its file, as the host last saw it
    uint32_t subsong = 0;
};

// One entity a track, in their order, from 0. ids, if there are any, is one a track; an empty one is none. Empty with no
// track, or with ids not one a track: the drag then has no entity list.
inline std::vector<drag::Entity> dragEntities(const std::string &source, const std::string &kind,
                                              const std::vector<DragTrack> &tracks, const std::vector<std::string> *ids) {
    std::vector<drag::Entity> entities;
    if (ids && ids->size() != tracks.size()) return entities;
    entities.reserve(tracks.size());
    for (size_t at = 0; at < tracks.size(); at++) {
        drag::Entity entity;
        entity.source = source;
        entity.kind = kind;
        if (ids && !(*ids)[at].empty()) entity.identifier = (*ids)[at];
        entity.location = tracks[at].path;
        entity.subsong = tracks[at].subsong;
        entity.ordinal = at;
        entities.push_back(std::move(entity));
    }
    return entities;
}

struct DragFile {
    size_t track = 0;        // its place
    std::string nativePath;
    bool promised = false;
};

// The files a drag offers. nativePathOf gives a track's file by the host's text, without reaching its volume, or nothing for
// one with no file, as a cloud track; offerOf what to do with it. What's known gone, or whose native path isn't text, is
// left out. A throw from either ends it with what was planned so far in files.
inline void planDragFiles(const std::vector<DragTrack> &tracks,
                          const std::function<std::optional<std::string>(const std::string &path)> &nativePathOf,
                          const std::function<DragOffer(const std::string &path, const std::string &nativePath)> &offerOf,
                          std::vector<DragFile> &files) {
    for (size_t at = 0; at < tracks.size(); at++) {
        const std::optional<std::string> nativePath = nativePathOf(tracks[at].path);
        if (!nativePath) continue;
        const DragOffer offer = offerOf(tracks[at].path, *nativePath);
        if (offer == DragOffer::leaveOut) continue;
        std::optional<std::string> readable = readHostText(*nativePath);
        if (!readable || readable->empty()) continue;
        files.push_back({at, std::move(*readable), offer == DragOffer::promise});
    }
}

JL_COMPONENT_END
