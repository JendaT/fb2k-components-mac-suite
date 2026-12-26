#pragma once
#include "common/Base.h"
JL_COMPONENT_BEGIN(queue_manager)

// Names of the drag formats. Another component writes the second one.
constexpr const char* kOwnRowsFormat = "com.foobar2000.queue-manager.queue-item";
constexpr const char* kPlaylistRowsFormat = "com.foobar2000.simplaylist.rows";

// What a drag offers. If it's several things, the first in this order counts. Tracks: the suite's list of them, see
// common/DragEntities.h. A result from SimPlaylist's Browser also carries a file.
struct DropOffer { bool ownRows = false, playlistRows = false, tracks = false, files = false, text = false; };
enum class DropKind { None, OwnRows, PlaylistRows, Tracks, Files, Text };
DropKind dropKind(const DropOffer& offer);

// What the pointer promises. A drop on a row goes in front of it. The text is looked at only for DropKind::Text.
enum class DropEffect { None, Move, Copy };
DropEffect hoverEffect(DropKind kind, std::string_view text);

// The panel's own rows travel as one decimal number each. Back they come in ascending order, each once.
std::string draggedRowText(std::size_t row);
std::vector<std::size_t> draggedRows(std::span<const std::string> texts);
std::size_t rowToInsertBefore(std::int64_t proposed);              // below 0 is the first

// Rows of a playlist. Any program can write this, and the playlist may have changed since: nothing in it is trusted.
struct PlaylistRows {
    std::optional<std::uint64_t> playlist;                         // none: the active one is meant
    std::vector<std::uint64_t> rows;                               // as sent; a negative number arrives as a huge one

    // Nothing if that playlist doesn't exist, or none is named and none is active. active: kNoPlaylist if none is.
    std::optional<std::size_t> source(std::size_t playlistCount, std::size_t active) const;
    std::vector<std::size_t> below(std::size_t itemCount) const;   // those that exist, in the order sent, repeats included
};

// The lines that are links to TIDAL tracks, without the space around them.
std::vector<std::string> trackLinks(std::string_view text);

JL_COMPONENT_END
