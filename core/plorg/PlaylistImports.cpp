//
//  PlaylistImports.cpp
//  foo_plorg
//

#include "plorg/PlaylistImports.h"

#include "common/Numbers.h"
#include "common/Text.h"
#include "plorg/DeadbeefPlaylists.h"
#include "plorg/PlainSearch.h"
#include "plorg/PlaylistIndex.h"
#include "plorg/TreeOps.h"
#include "plorg/TreeText.h"

#include <algorithm>
#include <optional>
#include <utility>

JL_COMPONENT_BEGIN(plorg)

namespace {

using Kind = PlaylistNode::Kind;

std::string number(size_t n) {
    return std::to_string(n);
}

} // namespace

void PlaylistImports::add(const NodePtr &node, PlaylistNode *folder) {
    if (folder) folder->add(node);
    else o_.tree.addRoot(node);
}

void PlaylistImports::warn(const std::string &title, const std::string &message) const {
    o_.prompts->ask({title, message, {}, -1, true}, nullptr);
}

PlaylistNode *PlaylistImports::folderFor(const NodePtr &selected) {
    return !selected || selected->isFolder() ? selected.get() : selected->parent();
}

NodePtr PlaylistImports::selectedFolder(const NodePtr &selected) {
    return selected && selected->isFolder() ? selected : nullptr;
}

// --- An exported tree

bool PlaylistImports::importTree(const std::string &file, const NodePtr &selected) {
    const Result<std::string> text = o_.text(file);
    if (!text) {
        o_.note("Failed to read YAML file: " + text.error().message);
        return false;
    }
    o_.note("Reading YAML file: " + file);
    o_.note("YAML length: " + number(text::utf16Length(text.value())) + " chars");
    const Nodes nodes = parseNodeList(text.value(), o_.make);
    o_.note("Parsed " + number(nodes.size()) + " root nodes from YAML");
    if (nodes.empty()) {
        o_.note("No nodes parsed from YAML");
        return false;
    }
    PlaylistNode *folder = folderFor(selected);
    size_t imported = 0;
    if (!selected || selected->isFolder()) {
        for (const NodePtr &node : nodes) add(node, folder);
        imported = nodes.size();
    } else {
        const Nodes &siblings = folder ? folder->children() : o_.tree.roots();
        const auto place = std::ranges::find(siblings, selected);
        // It may have gone while the user looked for the file.
        if (place != siblings.end()) imported = nodes.size();
        int64_t index = place - siblings.begin();
        for (size_t i = 0; i < imported; i++) {
            if (folder) folder->insert(nodes[i], ++index);
            else o_.tree.insertRoot(nodes[i], ++index);
        }
    }
    o_.tree.save();
    o_.note("Imported " + number(imported) + " items from YAML");
    return true;
}

// --- foobar2000's own

void PlaylistImports::addMissing() {
    try {
        int64_t added = 0;
        const size_t count = o_.playlists->count();
        for (size_t i = 0; i < count; i++) {
            // By the name in the tree alone, so one with a path in its name comes in a second time, with the path as its name.
            const auto name = text::decodeLikeNSString(o_.playlists->name(i));
            if (!name || name->empty() || o_.tree.findPlaylistNamed(*name)) continue;
            o_.tree.addRoot(o_.make(Kind::Playlist, *name));
            added++;
        }
        o_.note(added > 0 ? "Imported " + std::to_string(added) + " playlists from foobar2000" : "No new playlists to import");
    } catch (...) {
        o_.note("Failed to import playlists");
    }
}

// --- Strawberry

bool PlaylistImports::hasStrawberry(const std::string &database) const {
    if (o_.exists(database)) return true;
    warn("Strawberry Not Found", "Could not find Strawberry database at the expected location.");
    return false;
}

// Made where it is missing. Nothing if there is no name in the path and no base.
PlaylistNode *PlaylistImports::folderAt(std::string_view path, PlaylistNode *base) {
    PlaylistNode *folder = base;
    for (std::string &name : splitAt(path, "/")) {
        if (name.empty()) continue;
        NodePtr next = folderNamed(name, folder ? folder->children() : o_.tree.roots());
        if (!next) {
            next = o_.make(Kind::Folder, std::move(name));
            next->expanded = true;
            add(next, folder);
        }
        folder = next.get();
    }
    return folder;
}

void PlaylistImports::importStrawberry(const std::vector<FoundPlaylist> &found, PlaylistNode *folder) {
    if (found.empty()) return;
    o_.note("Importing " + number(found.size()) + " playlists from Strawberry...");
    Count count;
    for (const FoundPlaylist &playlist : found) {
        // In the tree first: its place gives the name in foobar2000.
        const NodePtr node = o_.make(Kind::Playlist, playlist.name);
        if (playlist.folder.empty()) add(node, folder);
        else if (PlaylistNode *in = folderAt(playlist.folder, folder)) in->add(node);  // else it is only made in foobar2000

        const std::string name = *o_.tree.foobarName(*node);
        std::optional<size_t> index;
        try {
            index = o_.playlists->create(name);
        } catch (...) {
            o_.note("Failed to create playlist: " + name);
        }
        if (!index) {
            if (PlaylistNode *in = node->parent()) in->remove(node);  // at the top it stays
            continue;
        }
        if (!playlist.tracks.empty()) o_.playlists->importTracks(*index, name, playlist.tracks);
        count.playlists++;
        count.tracks += static_cast<int64_t>(playlist.tracks.size());
    }
    o_.tree.save();
    o_.note("Imported " + std::to_string(count.playlists) + " playlists with " + std::to_string(count.tracks) + " tracks from Strawberry (loading async)");
}

// --- Players without folders

void PlaylistImports::addPlain(const std::string &name, const std::function<std::vector<std::string>()> &tracks, PlaylistNode *folder, Count &count) {
    const size_t playlists = o_.playlists->count();
    for (size_t i = 0; i < playlists; i++) {
        if (text::decodeLikeNSString(o_.playlists->name(i)) != name) continue;
        o_.note("Skipping existing playlist: " + name);
        return;
    }
    const std::vector<std::string> paths = tracks();
    // By its plain name, also if names have paths and it goes into a folder.
    const auto index = o_.playlists->create(name);
    if (index && !paths.empty()) {
        o_.playlists->importTracks(*index, name, paths);
        count.tracks += static_cast<int64_t>(paths.size());
    }
    if (o_.tree.findPlaylistNamed(name)) return;
    add(o_.make(Kind::Playlist, name), folder);
    count.playlists++;
}

bool PlaylistImports::importDeadbeef(const std::string &folder, const std::string &shown, PlaylistNode *into) {
    const std::string playlists = o_.in(folder, "playlists");
    if (!o_.exists(playlists)) {
        warn("DeaDBeeF Not Found", "Could not find DeaDBeeF playlists at " + o_.in(shown, "playlists"));
        return false;
    }
    const Result<std::string> config = o_.text(o_.in(folder, "config"));
    const std::map<int64_t, std::string> names = config ? deadbeefNames(config.value()) : std::map<int64_t, std::string>();
    o_.note("Found " + number(names.size()) + " DeaDBeeF playlist names");

    static constexpr std::string_view kExtension = ".dbpl";
    std::vector<std::string> found;
    (void)o_.files->visit(playlists, [&](const std::string &name, FileInfo::Type) {
        if (name.ends_with(kExtension)) found.push_back(name);
        return true;
    });
    std::ranges::sort(found);
    o_.note("Found " + number(found.size()) + " DeaDBeeF playlist files");

    Count count;
    for (const std::string &file : found) {
        const int64_t index = num::leadingInt(std::string_view(file).substr(0, file.size() - kExtension.size()));
        const auto known = names.find(index);
        const auto tracks = [&] {
            const std::string path = o_.in(playlists, file);
            const Result<Bytes> data = o_.files->read(path);
            return data ? deadbeefTracks(data.value(), path, o_.style, *o_.log) : std::vector<std::string>();
        };
        addPlain(known != names.end() ? known->second : "DeaDBeeF Playlist " + std::to_string(index), tracks, into, count);
    }
    o_.tree.save();
    o_.note("Imported " + std::to_string(count.playlists) + " playlists with " + std::to_string(count.tracks) + " tracks from DeaDBeeF (loading async)");
    return true;
}

bool PlaylistImports::importVox(const std::string &database, PlaylistNode *into) {
    if (!o_.exists(database)) {
        warn("Vox Not Found", "Could not find Vox database at ~/Library/Containers/com.coppertino.Vox");
        return false;
    }
    const auto db = Database::open(database, Database::Mode::ReadOnly);
    if (!db) {
        o_.note("Failed to open Vox database");
        return false;
    }
    Count count;
    const Status read = eachVoxPlaylist(*db.value(), *o_.log, [&](int64_t id, const std::string &name) {
        addPlain(name, [&] { return voxTracks(*db.value(), id); }, into, count);
    });
    if (!read) {
        o_.note("Failed to query Vox playlists");
        return false;
    }
    o_.tree.save();
    o_.note("Imported " + std::to_string(count.playlists) + " playlists with " + std::to_string(count.tracks) + " tracks from Vox (loading async)");
    return true;
}

// --- The old foo_plorg

std::string PlaylistImports::uniqueName(const std::string &name) const {
    if (!o_.playlists->find(name)) return name;
    const auto numbered = [&](int64_t n) { return name + " [" + std::to_string(n) + ']'; };
    for (int suffix = 1; suffix <= 100; suffix++) {
        if (!o_.playlists->find(numbered(suffix))) return numbered(suffix);
    }
    return numbered(static_cast<int64_t>(unixSeconds(o_.clock->wall())));
}

std::map<std::string, std::string> PlaylistImports::idsByName(const std::string &playlists) const {
    std::map<std::string, std::string> out;
    const std::string path = o_.in(playlists, kIndexFile);
    if (!o_.exists(path)) return out;
    if (const Result<std::string> index = o_.text(path)) {
        for (const std::string_view line : splitLines(withoutMark(index.value()))) {
            if (const auto entry = parsedIndexLine(text::trim(line))) out[std::string(entry->name)] = entry->id;
        }
    }
    o_.note("Loaded " + number(out.size()) + " playlists from index.txt");
    return out;
}

std::string PlaylistImports::oldPlaylists(const std::string &theme) const {
    const std::string folder = o_.in(path::parent(theme, o_.style), "playlists-v2.0");
    o_.note("Selected theme file: " + theme);
    o_.note("Playlists directory: " + folder);
    return folder;
}

void PlaylistImports::oldOrganizerCancelled() const {
    o_.note("Path mapping cancelled");
}

void PlaylistImports::importOldOrganizer(const std::string &theme, const std::string &playlists, const FolderMapping &mapping, PlaylistNode *folder) {
    o_.note("Path mapping complete with " + number(mapping.folders.size()) + " drive mappings");
    try {
        const Result<Bytes> data = o_.files->read(theme);
        if (!data) {
            o_.note("Failed to read theme.fth file");
            return;
        }
        o_.note("Theme file size: " + number(data.value().size()) + " bytes");
        Summary summary;
        const int64_t imported = importOldTree(data.value(), playlists, mapping, folder, summary);
        o_.tree.save();
        o_.note("Imported " + std::to_string(imported) + " items from old foo_plorg");
        tell(summary);
    } catch (...) {
        o_.note("Failed to import from old foo_plorg (unknown error)");
        o_.tree.save();
    }
}

int64_t PlaylistImports::importOldTree(ByteView theme, const std::string &playlists, const FolderMapping &mapping, PlaylistNode *folder,
                                       Summary &summary) {
    const std::map<std::string, std::string> ids = idsByName(playlists);
    const std::vector<TreeMarker> markers = oldTreeMarkers(theme, *o_.log);
    if (folder) o_.note("Importing into folder: " + folder->name);

    std::vector<PlaylistNode *> open;  // the folders the marker is in
    int64_t imported = 0, tracks = 0;
    for (const TreeMarker &marker : markers) {
        PlaylistNode *in = open.empty() ? folder : open.back();
        if (marker.kind == TreeMarker::Kind::FolderEnd) {
            if (!open.empty()) open.pop_back();
            continue;
        }
        if (marker.kind == TreeMarker::Kind::Folder) {
            // One that is there already is used only at the top of the import.
            NodePtr node = open.empty() ? folderNamed(marker.name, in ? in->children() : o_.tree.roots()) : nullptr;
            if (!node) {
                node = o_.make(Kind::Folder, marker.name);
                node->expanded = marker.expanded;
                add(node, in);
                imported++;
            }
            open.push_back(node.get());
            continue;
        }

        const NodePtr node = o_.make(Kind::Playlist, marker.name);
        add(node, in);
        const std::string plain = *o_.tree.foobarName(*node), name = uniqueName(plain);
        if (name != plain) {
            node->name += name.substr(plain.size());
            o_.note("Playlist \"" + marker.name + "\" already exists, creating as \"" + node->name + '"');
        }
        const auto index = o_.playlists->create(name);
        if (!index) {
            if (in) in->remove(node);
            else o_.tree.removeRoot(node);
            continue;
        }
        imported++;
        const auto id = ids.find(marker.name);
        if (id == ids.end()) {
            o_.note("No UUID in index for playlist: " + marker.name);
            continue;
        }
        const std::string file = o_.in(playlists, tracksFile(id->second));
        if (!o_.exists(file)) {
            o_.note(".fplite file not found for: " + marker.name);
            continue;
        }
        o_.note("Importing tracks for playlist: " + marker.name);
        tracks += addOldTracks(file, *index, name, mapping, summary);
    }
    if (tracks > 0) o_.note("Also imported " + std::to_string(tracks) + " tracks");
    return imported;
}

// As they are: a file that is missing stays in the playlist as a dead track, so
// that the user sees it, and foobar2000 shows no error for it.
int64_t PlaylistImports::addOldTracks(const std::string &file, size_t index, const std::string &name, const FolderMapping &mapping, Summary &summary) {
    const Result<std::string> text = o_.text(file);
    if (!text) return 0;
    const std::vector<std::string> paths = oldPlaylistTracks(withoutMark(text.value()), mapping, o_.style, *o_.log);
    if (paths.empty()) return 0;

    const std::vector<std::string> stored = o_.playlists->stored(paths);
    std::vector<TrackPlace> tracks;
    int64_t found = 0;
    for (size_t i = 0; i < paths.size(); i++) {
        // foobar2000's form on Windows. On the Mac a path stays as it was in the file.
        const bool local = o_.style == path::Style::Windows && path::isAbsolute(stored[i], o_.style);
        tracks.push_back({stored[i] == paths[i] && !local ? paths[i] : path::toFb2k(stored[i])});
        found += path::isAbsolute(stored[i], o_.style) && o_.exists(stored[i]) ? 1 : 0;
    }
    const auto count = static_cast<int64_t>(paths.size()), missing = count - found;
    summary.playlists++;
    summary.added += count;
    summary.found += found;
    summary.missing += missing;
    if (missing > 0) {
        summary.missingIn[name] = missing;
        o_.note("Playlist \"" + name + "\": " + std::to_string(found) + " found, " + std::to_string(missing) + " missing");
    }
    if (const size_t added = o_.playlists->addTracks(index, 0, tracks, false)) o_.note("Added " + number(added) + " tracks to playlist: " + name);
    return count;
}

std::string PlaylistImports::Summary::text() const {
    static constexpr size_t kShown = 10;
    const auto line = [](const char *what, int64_t n) { return what + std::to_string(n) + '\n'; };
    std::string out = line("Playlists processed: ", playlists) + line("Tracks added: ", added) + line("Tracks found on disk: ", found) +
                      line("Tracks missing: ", missing);
    if (missingIn.empty()) return out;
    std::vector<std::pair<std::string, int64_t>> most(missingIn.begin(), missingIn.end());
    std::ranges::stable_sort(most, std::greater(), &std::pair<std::string, int64_t>::second);
    out += "\nPlaylists with missing tracks:\n";
    for (size_t i = 0; i < std::min(most.size(), kShown); i++) out += "  " + most[i].first + ": " + std::to_string(most[i].second) + " missing\n";
    if (most.size() > kShown) out += "  ... and " + number(most.size() - kShown) + " more playlists\n";
    return out + "\nMissing tracks are kept in playlists - use SimPlaylist to refresh metadata after fixing paths.";
}

void PlaylistImports::tell(const Summary &summary) const {
    const std::string text = summary.text();
    o_.note("Import Summary:\n" + text);
    o_.prompts->ask({"Import Complete", text, {"OK"}, 0, summary.missing > 0}, nullptr);
}

JL_COMPONENT_END
