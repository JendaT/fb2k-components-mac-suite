#include "queue_manager/QueueDrop.h"
#include "common/Numbers.h"
#include "common/Text.h"
#include "queue_manager/QueuePersistence.h"
#include <algorithm>
JL_COMPONENT_BEGIN(queue_manager)

namespace {
constexpr std::string_view kTrackLink = "tidal://track/";
}

DropKind dropKind(const DropOffer& offer) {
    if (offer.ownRows) return DropKind::OwnRows;
    if (offer.playlistRows) return DropKind::PlaylistRows;
    if (offer.tracks) return DropKind::Tracks;
    if (offer.files) return DropKind::Files;
    if (offer.text) return DropKind::Text;
    return DropKind::None;
}

DropEffect hoverEffect(DropKind kind, std::string_view dragged) {
    switch (kind) {
        case DropKind::None: return DropEffect::None;
        case DropKind::OwnRows: return DropEffect::Move;
        case DropKind::PlaylistRows:
        case DropKind::Tracks:
        case DropKind::Files: return DropEffect::Copy;
        case DropKind::Text: return text::find(dragged, kTrackLink, 0) ? DropEffect::Copy : DropEffect::None;
    }
    return DropEffect::None;
}

std::string draggedRowText(std::size_t row) { return std::to_string(row); }

std::vector<std::size_t> draggedRows(std::span<const std::string> texts) {
    std::vector<std::size_t> rows;
    for (const std::string& s : texts) {
        const std::int64_t row = num::leadingInt(s);
        if (row >= 0) rows.push_back(static_cast<std::size_t>(row));
    }
    std::ranges::sort(rows);
    rows.erase(std::unique(rows.begin(), rows.end()), rows.end());
    return rows;
}

std::size_t rowToInsertBefore(std::int64_t proposed) { return proposed < 0 ? 0 : static_cast<std::size_t>(proposed); }

std::optional<std::size_t> PlaylistRows::source(std::size_t playlistCount, std::size_t active) const {
    if (playlist) return *playlist < playlistCount ? std::optional(static_cast<std::size_t>(*playlist)) : std::nullopt;
    return active != kNoPlaylist ? std::optional(active) : std::nullopt;
}

std::vector<std::size_t> PlaylistRows::below(std::size_t itemCount) const {
    std::vector<std::size_t> out;
    for (const std::uint64_t row : rows)
        if (row < itemCount) out.push_back(static_cast<std::size_t>(row));
    return out;
}

std::vector<std::string> trackLinks(std::string_view dragged) {
    constexpr std::size_t npos = std::string_view::npos;
    std::vector<std::string> links;
    std::size_t start = 0;
    for (std::size_t feed = dragged.find('\n'); start != npos; ) {
        const std::size_t next = feed == npos ? npos : dragged.find('\n', feed + 1);
        if (feed != npos) {
            // As in Foundation, a line feed with a combining mark on it ends no line. Only the text up to the next one is
            // looked at: find() over the whole text for every line takes seconds with a few thousand lines.
            const std::optional<text::Match> end = text::find(dragged.substr(feed, next == npos ? npos : next - feed), "\n", 0);
            if (!end || end->at != 0) {
                feed = next;
                continue;
            }
        }
        const std::string_view line = text::trim(dragged.substr(start, feed == npos ? npos : feed - start));
        if (line.starts_with(kTrackLink)) links.emplace_back(line);
        start = feed == npos ? npos : feed + 1;
        feed = next;
    }
    return links;
}

JL_COMPONENT_END
