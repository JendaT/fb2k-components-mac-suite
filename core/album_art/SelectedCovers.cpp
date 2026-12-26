#include "album_art/SelectedCovers.h"
#include "common/Text.h"

#include <set>

JL_COMPONENT_BEGIN(album_art)

namespace {

std::string counted(std::size_t n, const char* one, const char* many) { return std::to_string(n) + " " + (n == 1 ? one : many); }
std::string albums(std::size_t n) { return counted(n, "album", "albums"); }

Prompt telling(std::string message) { return {.title = kFindSelectedCommand, .message = std::move(message), .buttons = {"OK"}}; }

}  // namespace

SelectedAlbums selectedAlbums(std::size_t count, const std::function<std::string(std::size_t)>& location, const std::function<std::optional<TrackInfo>(std::size_t)>& info, path::Style style) {
    SelectedAlbums albums;
    std::set<std::string> seen;
    for (std::size_t i = 0; i < count; ++i) {
        if (!seen.insert(siblingOf(location(i), "", style)).second) continue;
        std::optional<TrackInfo> track = info(i);
        if (!track || !track->folder) continue;                    // a stream, or in an archive
        albums.more = albums.tracks.size() == SelectedAlbums::kMost;
        if (albums.more) break;
        albums.tracks.push_back(std::move(*track));
    }
    return albums;
}

Prompt selectedQuestion(const SelectedAlbums& a) {
    return {.title = "Look for covers for " + std::string(a.more ? "the first " : "") + albums(a.tracks.size()) + "?",
            .message = "Covers are saved to the album folders. Nothing is replaced." + std::string(a.more ? " No more than " + std::to_string(SelectedAlbums::kMost) + " albums can be done at a time." : ""),
            .buttons = {"Start", "Cancel"}, .cancel = 1};
}

Prompt selectedResult(const SelectedReport& r) {
    std::vector<std::string> lines;
    if (!r.ended.empty()) lines.push_back("Ended after " + std::to_string(r.done) + " of " + albums(r.all) + ". " + r.ended + ".");
    std::vector<std::string> counts;
    if (r.had > 0) counts.push_back(std::to_string(r.had) + " had one already");
    if (!r.unsure.empty()) counts.push_back(std::to_string(r.unsure.size()) + " had no certain match");
    if (!counts.empty()) lines.push_back(text::join(counts, ", ") + ".");
    for (const auto& [why, n] : r.others) lines.push_back(albums(static_cast<std::size_t>(n)) + " left out: " + why + (why.ends_with('.') ? "" : "."));
    Prompt p{.title = "Saved " + counted(static_cast<std::size_t>(r.saved), "cover", "covers"), .message = {}, .buttons = {"OK"}};
    if (!r.unsure.empty()) {
        lines.push_back("Those without a certain match can be opened in a playlist, for Find Cover in the Album Art panel.");
        p.buttons.push_back("Open in Playlist");
    }
    p.message = text::join(lines, "\n");
    return p;
}

void findSelected(SelectedAlbums albums, SelectedParts parts) {
    const std::shared_ptr<Prompts> prompts = parts.prompts;
    if (const std::string running = parts.automatic->selected(); !running.empty()) return prompts->ask(telling("Still at work: " + running + "."), [](int) {});
    if (albums.tracks.empty()) return prompts->ask(telling("None of these tracks is in a folder where a cover could be saved."), [](int) {});
    Prompt question = selectedQuestion(albums);
    prompts->ask(std::move(question), [tracks = std::move(albums.tracks), parts = std::move(parts)](int button) {
        if (button != 0) return;
        parts.automatic->lookFor(tracks, [prompts = parts.prompts, open = parts.openPlaylist](const SelectedReport& report) {
            prompts->ask(selectedResult(report), [open, unsure = report.unsure](int chosen) { if (chosen == 1) open(unsure); });
        });
    });
}

JL_COMPONENT_END
