//
//  DriveScan.cpp
//  foo_plorg
//

#include "plorg/DriveScan.h"

#include "common/Text.h"
#include "common/Url.h"
#include "plorg/PlainSearch.h"

#include <set>

JL_COMPONENT_BEGIN(plorg)

namespace {

constexpr size_t kFilesPerReport = 25;

// "%zu / %zu files, found %zu drives"
std::string progress(size_t scanned, size_t total, size_t drives) {
    return std::to_string(scanned) + " / " + std::to_string(total) + " files, found " + std::to_string(drives) + " drives";
}

} // namespace

std::optional<std::string> driveOf(std::string_view line) {
    static constexpr std::string_view kFile = "file://";
    std::string path(line);
    if (line.starts_with(kFile)) {
        auto plain = url::decode(line.substr(kFile.size()));
        if (!plain) return std::nullopt;
        path = *std::move(plain);
    }
    const std::string_view drive = text::prefixUtf16(path, 2);
    if (drive.size() > 1 && drive.size() < path.size() && drive.ends_with(':') && text::utf16Length(drive) == 2) return text::upper(drive);
    if (path.starts_with("\\\\")) {
        const auto server = findIn(std::string_view(path).substr(2), "\\");
        if (!server) return std::nullopt;
        const size_t name = 2 + *server + 1;
        const auto share = findIn(std::string_view(path).substr(name), "\\");
        return share ? path.substr(0, name + *share) : path;
    }
    if (path.starts_with("//")) {
        auto parts = path::components(path, path::Style::Posix);
        if (parts.size() == 2 && path.ends_with('/')) parts.push_back("/");  // "//server/" is one too, "//server//"
        if (parts.size() >= 3) return "//" + std::string(parts[1]) + '/' + std::string(parts[2]);
    }
    return std::nullopt;
}

std::string suggestedFolder(const std::string &drive, path::Style style) {
    if (style == path::Style::Windows) return "";
    if (!drive.ends_with(':') || text::utf16Length(drive) != 2) return "";
    const std::string letter = text::lower(std::string_view(drive).substr(0, drive.size() - 1));
    if (letter == "a") return defaultMusicFolder(style);
    if (letter == "c") return "";  // usually not needed
    return "/Volumes/" + letter;
}

std::string defaultMusicFolder(path::Style style) {
    return style == path::Style::Windows ? "" : "/Volumes/music";
}

namespace drive_window {

std::string driveLabel(const std::string &drive) {
    return drive + " ->";
}

std::string chooseMessage(const std::string &drive) {
    return "Select folder to map " + drive + " to:";
}

const char *folderPrompt(path::Style style) {
    return style == path::Style::Windows ? "Unchanged" : "/Volumes/...";
}

const char *defaultLabel(path::Style style) {
    return style == path::Style::Windows ? "Default base path (for relative paths):" : "Default base path (for unmatched drives):";
}

} // namespace drive_window

void DriveScan::start(const std::string &folder) {
    if (state_.running) return;
    cancel_ = CancelToken();
    state_.running = true;
    state_.stopping = false;
    view_.changed();
    services_.executor->post(Priority::Default, [this, folder, cancel = cancel_, alive = life_.guard([](const std::function<void()> &task) { task(); }),
                                                 files = services_.files, executor = services_.executor]() mutable {
        const auto tell = [&](std::function<void()> task) { executor->postMain([alive, task = std::move(task)]() mutable { alive(task); }); };
        std::vector<std::string> playlists;
        files->visit(folder, [&](const std::string &name, FileInfo::Type) {
            if (name.ends_with(".fplite")) playlists.push_back(path::join(folder, name));
            return true;
        });
        const size_t total = playlists.size();
        tell([this, total] {
            state_.total = total;
            state_.text = "Found " + std::to_string(total) + " playlist files";
            view_.changed();
        });

        std::set<std::string> drives;
        size_t scanned = 0, reported = 0;
        for (const std::string &playlist : playlists) {
            if (cancel.cancelled()) break;
            const auto bytes = files->read(playlist);
            const auto text = bytes ? text::decodeLikeNSString({reinterpret_cast<const char *>(bytes.value().data()), bytes.value().size()}) : std::nullopt;
            for (const std::string_view line : splitLines(text ? *text : std::string_view())) {
                const auto drive = driveOf(line);
                if (!drive || !drives.insert(*drive).second) continue;
                tell([this, drive = *drive] {
                    const auto [entry, added] = folders_.emplace(drive, suggestedFolder(drive, services_.style));
                    if (added) view_.found(drive, entry->second);
                });
            }
            scanned++;
            if (scanned - reported < kFilesPerReport && scanned != total) continue;
            reported = scanned;
            tell([this, scanned, total, count = drives.size()] {
                state_.scanned = scanned;
                state_.text = "Scanned " + progress(scanned, total, count);
                view_.changed();
            });
        }
        tell([this, cancel, scanned, total, count = drives.size()] {
            state_.running = state_.stopping = false;
            state_.text = cancel.cancelled() ? "Scan stopped. Scanned " + progress(scanned, total, count)
                                             : "Scan complete. Found " + std::to_string(count) + " drives in " + std::to_string(total) + " playlists";
            view_.changed();
        });
    });
}

void DriveScan::stop() {
    cancel_.cancel();
    state_.stopping = state_.running;
    view_.changed();
}

FolderMapping DriveScan::mapping(const std::string &fallback) const {
    FolderMapping out{.folders = {}, .fallback = fallback};
    for (const auto &[drive, folder] : folders_) {
        if (!folder.empty()) out.folders.emplace(drive, folder);
    }
    return out;
}

JL_COMPONENT_END
