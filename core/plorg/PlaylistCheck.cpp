//
//  PlaylistCheck.cpp
//  foo_plorg
//

#include "plorg/PlaylistCheck.h"

#include "common/Text.h"
#include "plorg/PlainSearch.h"
#include "plorg/PlaylistIndex.h"
#include "plorg/TreeOps.h"

#include <algorithm>
#include <cstdio>
#include <map>
#include <utility>

JL_COMPONENT_BEGIN(plorg)

namespace {

using Problem = DamagedPlaylist::Problem;

std::string described(Problem problem) {
    switch (problem) {
        case Problem::Crashed: return "Caused crash on previous run";
        case Problem::KnownBad: return "Previously caused crash";
        case Problem::NoTracks: return "Missing content file (.fplite)";
        case Problem::NoFiles: return "Missing playlist files";
        case Problem::Empty: return "Empty content file";
        case Problem::Unreadable: return "Unreadable content (binary or encoding error)";
        case Problem::BadLines: return "Invalid format (Windows paths from bad import)";
        case Problem::Orphan: return "Not found in foobar2000 (orphaned tree entry)";
    }
    return "";
}

const char *logName(Problem problem) {
    switch (problem) {
        case Problem::NoTracks: return "missing_content";
        case Problem::NoFiles: return "missing_files";
        case Problem::Empty: return "empty_content";
        case Problem::Unreadable: return "unreadable_content";
        default: return "invalid_format";
    }
}

// Other locations that foobar2000 plays, such as "tidal://", count as damage.
bool isValidLocation(std::string_view line) {
    return line.starts_with("mac-volume://") || line.starts_with("file://") || line.starts_with("http://") || line.starts_with("https://");
}

std::string plural(size_t n) {
    return n == 1 ? "" : "s";
}

} // namespace

// --- Counts

int64_t PlaylistCheck::trackCount(const std::string &playlist) {
    if (playlist.empty() || o_.exists(marker())) return 0;
    if (!badNames_) badNames_ = knownBadNames();
    if (badNames_->contains(playlist)) return 0;
    try {
        const size_t playlists = o_.playlists->count();
        if (playlists == 0) return 0;
        const auto index = o_.playlists->find(playlist);
        if (!index || *index >= playlists) return 0;
        (void)o_.save(marker(), playlist);
        const size_t count = o_.playlists->trackCount(*index);
        (void)o_.files->remove(marker());
        return static_cast<int64_t>(count);
    } catch (...) {
        (void)o_.files->remove(marker());
        o_.note("Warning: SDK call failed in getPlaylistItemCount");
        return 0;
    }
}

// --- The list of playlists that made foobar2000 crash

std::set<std::string> PlaylistCheck::knownBad() const {
    std::set<std::string> out;
    const Result<std::string> text = o_.text(badList());
    if (!text) return out;
    for (const std::string_view line : splitLines(text.value())) {
        const std::string_view id = text::trim(line, text::TrimSet::Whitespace);
        if (text::utf16Length(id) == 36) out.emplace(id);
    }
    return out;
}

std::set<std::string> PlaylistCheck::knownBadNames() const {
    std::set<std::string> out;
    const std::set<std::string> ids = knownBad();
    if (ids.empty()) return out;
    const Result<std::string> index = o_.text(o_.in(folder(), kIndexFile));
    if (!index) return out;
    for (const std::string_view line : splitLines(withoutMark(index.value()))) {
        const auto entry = parsedIndexLine(line);
        if (entry && ids.contains(std::string(entry->id))) out.emplace(entry->name);
    }
    return out;
}

void PlaylistCheck::addKnownBad(const std::string &id) {
    const Result<std::string> text = o_.text(badList());
    if (!text && o_.exists(badList())) {
        o_.note("Failed to read known bad playlists list, not adding " + id + ": " + text.error().message);
        return;
    }
    std::set<std::string> ids = knownBad();
    ids.insert(id);
    saveKnownBad(ids);
}

void PlaylistCheck::removeKnownBad(const std::string &id) {
    std::set<std::string> ids = knownBad();
    ids.erase(id);
    if (ids.empty()) (void)o_.files->remove(badList());
    else saveKnownBad(ids);
}

void PlaylistCheck::saveKnownBad(const std::set<std::string> &ids) {
    const Status saved = o_.save(badList(), text::join(std::vector<std::string>(ids.begin(), ids.end()), "\n"));
    if (!saved) o_.note("Failed to write known bad playlists list: " + saved.error().message);
}

// --- The check

void PlaylistCheck::check(bool tellIfFine, std::function<void()> removed) {
    waiting_.push_back({tellIfFine, std::move(removed)});
    next();
}

void PlaylistCheck::next() {
    while (!asking_ && !waiting_.empty()) {
        Request request = std::move(waiting_.front());
        waiting_.pop_front();
        const std::vector<DamagedPlaylist> damaged = find();
        if (damaged.empty() && !request.tellIfFine) continue;
        asking_ = true;
        ask(damaged, std::move(request.removed));
    }
}

void PlaylistCheck::answered() {
    asking_ = false;
    next();
}

std::vector<DamagedPlaylist> PlaylistCheck::find() {
    std::vector<DamagedPlaylist> out;
    if (!o_.exists(folder())) {
        o_.note("Playlists directory not found: " + folder());
        return out;
    }

    std::vector<std::pair<std::string, std::string>> playlists;  // id and name, as in the file
    std::map<std::string, std::string> ids;                      // by each name in it, also one that a later line replaces
    const std::string indexPath = o_.in(folder(), kIndexFile);
    if (const Result<std::string> index = o_.text(indexPath)) {
        for (const std::string_view line : splitLines(withoutMark(index.value()))) {
            const auto entry = parsedIndexLine(line);
            if (!entry) continue;
            ids.insert_or_assign(std::string(entry->name), std::string(entry->id));
            const auto known = std::ranges::find(playlists, entry->id, &std::pair<std::string, std::string>::first);
            if (known != playlists.end()) known->second = entry->name;
            else playlists.emplace_back(entry->id, entry->name);
        }
    } else if (!o_.exists(indexPath)) {
        o_.note("index.txt not found at: " + indexPath);
    }

    if (o_.exists(marker())) {
        const Result<std::string> text = o_.text(marker());
        const std::string name(text ? text::trim(text.value()) : std::string_view());
        if (!name.empty()) {
            o_.note("CRASH RECOVERY: Previous crash detected on playlist: " + name);
            if (const auto crashed = ids.find(name); crashed != ids.end()) {
                o_.note("CRASH RECOVERY: UUID found: " + crashed->second);
                addKnownBad(crashed->second);
                // The check below finds it too, as a known one, so it is listed twice.
                out.push_back({Problem::Crashed, name, crashed->second, nullptr});
            } else {
                o_.note("CRASH RECOVERY: UUID not found in index.txt, playlist may have been removed");
            }
        }
        (void)o_.files->remove(marker());
    }

    const std::set<std::string> bad = knownBad();
    o_.note("Checking " + std::to_string(playlists.size()) + " playlists for corruption...");
    for (const auto &[id, name] : playlists) {
        if (bad.contains(id)) {
            o_.note("Skipping known bad playlist: " + name);
            out.push_back({Problem::KnownBad, name, id, nullptr});
        } else if (const auto found = problem(id, name)) {
            out.push_back({*found, name, id, nullptr});
            o_.note("Found corrupted playlist: " + name + " (" + logName(*found) + ")");
        }
    }
    findOrphans(o_.tree.roots(), out);
    o_.note("Corruption check complete: " + std::to_string(out.size()) + " issues found");
    return out;
}

std::optional<Problem> PlaylistCheck::problem(const std::string &id, const std::string &name) const {
    const std::string path = o_.in(folder(), tracksFile(id));
    const Result<FileInfo> file = o_.files->stat(path);
    if (!file) return o_.exists(o_.in(folder(), propertiesFile(id))) ? Problem::NoTracks : Problem::NoFiles;
    if (file.value().size == 0) return Problem::Empty;
    const Result<std::string> text = o_.text(path);
    if (!text) return Problem::Unreadable;
    for (const std::string_view line : splitLines(withoutMark(text.value()))) {
        const std::string_view location = text::trim(line, text::TrimSet::Whitespace);
        if (location.empty() || isValidLocation(location)) continue;
        o_.note("Invalid line in " + name + ": " + std::string(text::prefixUtf16(location, 50)));
        return Problem::BadLines;
    }
    return std::nullopt;
}

void PlaylistCheck::findOrphans(const Nodes &nodes, std::vector<DamagedPlaylist> &out) const {
    for (const NodePtr &node : nodes) {
        if (node->isFolder()) {
            findOrphans(node->children(), out);
        } else if (!o_.find(node)) {
            out.push_back({Problem::Orphan, node->name, "", node});
            o_.note("Found orphaned tree node: " + node->name + " (foobar name: " + *o_.tree.foobarName(*node) + ")");
        }
    }
}

// --- Telling and removing

void PlaylistCheck::ask(const std::vector<DamagedPlaylist> &damaged, std::function<void()> removed) {
    if (damaged.empty()) {
        o_.prompts->ask({"No Issues Found", "All playlists appear to be valid. No corrupted or orphaned playlists detected.", {"OK"}, 0, true},
                        life_.guard([this](int) { answered(); }));
        return;
    }
    const size_t count = damaged.size();
    std::string list;
    for (const DamagedPlaylist &playlist : damaged) list += "\n- " + playlist.name + " (" + described(playlist.problem) + ")";
    Prompt question{"Found " + std::to_string(count) + " Playlist Issue" + plural(count),
                    "The following playlists are corrupted or orphaned:" + list + "\n\nWould you like to remove them?",
                    {"Remove", "Cancel"}, 1, true};
    o_.prompts->ask(std::move(question), life_.guard([this, damaged, count, removed = std::move(removed)](int button) {
        if (button != 0) return answered();
        const bool files = std::ranges::any_of(damaged, [](const DamagedPlaylist &p) { return p.problem != Problem::Orphan; });
        remove(damaged);
        if (removed) removed();
        const std::string what = "Removed " + std::to_string(count) + (files ? " playlist" : " orphaned playlist") + plural(count);
        o_.prompts->ask({"Playlists Removed",
                         what + (files ? ".\n\nYou MUST restart foobar2000 now for filesystem changes to take effect." : " from the organizer tree."),
                         {"OK"}, 0, files},
                        life_.guard([this](int) { answered(); }));
    }));
}

void PlaylistCheck::remove(const std::vector<DamagedPlaylist> &damaged) {
    if (damaged.empty()) return;
    o_.note("Removing " + std::to_string(damaged.size()) + " corrupted/orphaned playlists...");
    const CivilTime now = o_.calendar->local(o_.clock->wall());
    char stamp[64];
    std::snprintf(stamp, sizeof stamp, "%04d-%02d-%02d_%02d%02d%02d", now.date.year, now.date.month, now.date.day, now.hour, now.minute, now.second);
    const std::string backup = o_.in(folder(), std::string("backup_corrupted_") + stamp);

    // Not through foobar2000, which would crash on a damaged one.
    std::set<std::string> ids;
    for (const DamagedPlaylist &playlist : damaged) {
        if (!playlist.id.empty()) {
            ids.insert(playlist.id);
            removeFile(tracksFile(playlist.id), backup, ".fplite");
            removeFile(propertiesFile(playlist.id), backup, "props");
        }
        // By foobar2000's name, so a playlist with a path in its name keeps its node.
        const NodePtr node = playlist.node ? playlist.node : o_.tree.findPlaylistNamed(playlist.name);
        if (node && node->parent()) node->parent()->remove(node);
        else if (node) o_.tree.removeRoot(node);
        o_.note(std::string("Removed ") + (playlist.problem == Problem::Orphan ? "orphaned" : "corrupted") + " playlist: " + playlist.name);
    }
    if (!ids.empty()) removeFromIndex(ids);
    for (const DamagedPlaylist &playlist : damaged) {
        if (!playlist.id.empty()) removeKnownBad(playlist.id);
    }
    o_.tree.save();
    o_.note("Removal complete. Restart foobar2000 to finalize changes.");
}

void PlaylistCheck::removeFile(const std::string &name, const std::string &backup, const std::string &what) {
    const std::string path = o_.in(folder(), name);
    if (!o_.exists(path)) return;
    const std::string backupName(path::fileName(backup, o_.style));
    const auto saved = [&] {
        if (const Status made = o_.files->makeFolder(backup, true); !made) {
            o_.note("Failed to create backup directory " + backupName + ": " + made.error().message);
            return false;
        }
        if (const Status copied = o_.files->copy(path, o_.in(backup, name)); !copied) {
            o_.note("Failed to backup " + name + ": " + copied.error().message);
            return false;
        }
        o_.note("Backed up " + name + " to " + backupName);
        return true;
    };
    if (!saved()) {
        o_.note("Skipping delete of " + name + " (backup failed)");  // its line in the index goes all the same
        return;
    }
    const Status removed = o_.files->remove(path);
    o_.note(removed ? "Deleted: " + name : "Failed to delete " + what + ": " + removed.error().message);
}

void PlaylistCheck::removeFromIndex(const std::set<std::string> &ids) {
    const std::string path = o_.in(folder(), kIndexFile);
    const Result<std::string> index = o_.text(path);
    if (!index) return;
    std::string out = "\uFEFF";
    bool first = true;
    for (const std::string_view line : splitLines(withoutMark(index.value()))) {
        if (line.empty()) continue;
        if (const auto entry = parsedIndexLine(line); entry && ids.contains(std::string(entry->id))) {
            o_.note("Removed from index.txt: " + std::string(entry->id));
            continue;
        }
        if (!std::exchange(first, false)) out += '\n';
        out += line;
    }
    const Status saved = o_.save(path, out);
    if (!saved) o_.note("Failed to update index.txt: " + saved.error().message);
}

// --- The repair of volume UUIDs

std::optional<PlaylistCheck::RepairScope> PlaylistCheck::repairScope(const NodePtr &selected) {
    RepairScope out{folder(), std::nullopt, ""};
    if (!o_.exists(out.folder)) {
        o_.note("No playlists directory found at: " + out.folder);
        o_.prompts->ask({"No Playlists Found", "The playlists directory does not exist. Create some playlists first.", {"OK"}, 0, false}, nullptr);
        return std::nullopt;
    }
    if (!selected || selected->isFolder()) return out;
    out.name = selected->name;
    const std::string name = *o_.tree.foobarName(*selected);
    const Result<std::string> index = o_.text(o_.in(out.folder, kIndexFile));
    if (!index) return out;
    for (const std::string_view line : splitLines(index.value())) {
        const auto entry = parsedIndexLine(line);
        if (!entry || entry->name != name) continue;
        out.file = o_.in(out.folder, tracksFile(entry->id));
        break;
    }
    return out;
}

JL_COMPONENT_END
