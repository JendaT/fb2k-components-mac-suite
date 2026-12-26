//
//  TreeDrag.h
//  foo_plorg
//
//  A drag over the tree. Tracks go to a playlist, nodes to a folder or the top.
//  Tracks that wait over a folder expand it, over a playlist they activate it.
//  Main thread only.
//

#pragma once

#include "common/Executor.h"
#include "plorg/Organizer.h"

#include <cstddef>
#include <functional>
#include <memory>
#include <optional>
#include <vector>

JL_COMPONENT_BEGIN(plorg)

inline constexpr Millis kHoverDelay{1000};

class TreeDrag {
public:
    enum class Payload { Rows, Tracks, Nodes, Other };  // Rows: of a playlist in SimPlaylist
    enum class Effect { None, Copy, Move };
    enum class Waited { Gone, Folder, Playlist };       // what is under the pointer after the delay

    struct View {
        std::function<bool(const NodePtr &folder)> isExpanded;
        std::function<void(const NodePtr &folder)> expand;
        std::function<void(Waited)> waited = nullptr;
    };
    TreeDrag(Organizer &o, std::shared_ptr<Executor> executor, View view) : o_(o), executor_(std::move(executor)), view_(std::move(view)) {}

    void entered() { dragging_ = true; }
    // readRows: called once, before a playlist is activated under the pointer. SimPlaylist answers with what is
    // selected in its active playlist at that moment. Nothing if there is no data.
    using ReadRows = std::function<std::optional<std::vector<size_t>>()>;
    Effect over(Payload payload, const NodePtr &target, bool copyKey, const ReadRows &readRows);
    void left() { stopWaiting(); }  // the drag may come back
    void dropped() { stopWaiting(); }
    // The rows that were read. They stay in the playlist they come from.
    bool dropRows(const NodePtr &target);
    void ended();
    // The view goes away: saves what was expanded.
    void flush();

    bool holdsSelection() const { return dragging_; }
    bool inProgress() const { return dragging_ || hovered_ != nullptr; }

private:
    void waitOver(const NodePtr &target);
    void stopWaiting();
    void waited();

    Organizer &o_;
    std::shared_ptr<Executor> executor_;
    View view_;
    bool dragging_ = false, unsaved_ = false;
    NodePtr hovered_;
    TimerToken timer_;
    std::optional<size_t> source_;  // the playlist that was active when the rows came
    std::vector<size_t> rows_;
};

// Makes the playlist of this name the active one.
void activatePlaylist(Organizer &o, const NodePtr &playlist);

// Tracks with their places, or files and folders, to the end of a playlist.
// allLocal: they are added as they are; else foobar2000 imports them.
bool dropTracks(Organizer &o, const NodePtr &target, const std::vector<TrackPlace> &tracks, bool allLocal);
bool dropFiles(Organizer &o, const NodePtr &target, const std::vector<std::string> &paths);

JL_COMPONENT_END
