#include "album_art/CoverUndo.h"

#include <algorithm>

JL_COMPONENT_BEGIN(album_art)

namespace {

constexpr int kMostNames = 1000;
constexpr const char* kUndoTitle = "Undo Saved Cover";

// Asked twice: while a file is replaced on a network drive, a reader may not find it.
Result<FileInfo> look(Files& files, const std::string& file) {
    Result<FileInfo> info = files.stat(file, false);
    if (!info && info.error().kind == ErrorKind::NotFound) info = files.stat(file, false);
    return info;
}

// Renames that can be taken back.
class Renames {
public:
    Renames(Files& files, path::Style style) : files_(files), style_(style) {}
    Status rename(const std::string& from, const std::string& to) {
        const Status done = files_.rename(from, to, false);
        if (done) done_.push_back({from, to});
        return done;
    }
    // Gives what to say about those that couldn't be.
    std::string takeBack() {
        std::string left;
        for (; !done_.empty(); done_.pop_back()) {
            const auto& [from, to] = done_.back();
            if (!files_.rename(to, from, false)) left += " " + std::string(path::fileName(from, style_)) + " is called " + std::string(path::fileName(to, style_)) + " now.";
        }
        return left;
    }
private:
    Files& files_;
    const path::Style style_;
    std::vector<std::pair<std::string, std::string>> done_;
};

}  // namespace

UndoReport undoSave(Files& files, WriteHost& writer, const SavedCover& saved, const std::string& folder, bool mayDelete, path::Style style) {
    using End = UndoReport::End;
    const auto at = [&](const std::string& name) { return path::join(folder, name, style); };
    const auto kept = [&](std::string why) { return UndoReport{End::Kept, std::move(why)}; };
    const std::string file = at(saved.file);

    const Result<FileInfo> info = look(files, file);
    if (!info) return kept(files.stat(folder) && info.error().kind == ErrorKind::NotFound ? saved.file + " is no longer there. Nothing was changed." : "The folder can't be reached. Nothing was changed.");
    const std::string changed = saved.file + " has changed since. It was kept.";
    if (info.value().type != FileInfo::Type::File || info.value().size != saved.size) return kept(changed);
    const Result<Bytes> data = files.read(file, saved.size);
    if (!data) return kept(data.error().kind == ErrorKind::TooLarge ? changed : saved.file + " can't be read. It was kept.");
    if (hexLower(sha256(data.value())) != saved.hash) return kept(changed);

    const auto placeOf = [&](const SavedCover::Old& old) { return old.trash ? old.now : at(old.now); };
    for (const SavedCover::Old& old : saved.old) {
        const Result<FileInfo> there = look(files, placeOf(old));
        if (there) continue;
        return kept((there.error().kind == ErrorKind::NotFound ? "The old picture is no longer there. " : "The old picture can't be reached. ") + saved.file + " was kept.");
    }
    const bool trash = writer.hasTrash(folder);
    if (!trash && !mayDelete) return {End::NoTrash, {}};

    // The old ones first: until they are back, the new one is only renamed.
    Renames renames(files, style);
    std::string goes = file;
    if (!saved.old.empty()) {
        Status renamed = std::monostate{};
        for (int n = 1; n <= kMostNames; ++n) {
            goes = at("undone-" + std::string(path::stem(saved.file, style)) + (n > 1 ? "-" + std::to_string(n) : "") + "." + std::string(path::extension(saved.file, style)));
            renamed = renames.rename(file, goes);
            if (renamed || renamed.error().kind != ErrorKind::Exists) break;
        }
        for (const SavedCover::Old& old : saved.old) if (renamed) renamed = renames.rename(placeOf(old), at(old.name));
        if (!renamed) {
            const std::string left = renames.takeBack();
            return kept("The old picture couldn't be put back. " + (left.empty() ? saved.file + " was kept." : "Please look into the folder:" + left));
        }
    }
    if (trash && writer.moveToTrash(goes)) return {End::Undone, {}};
    if (mayDelete && files.remove(goes)) return {End::Undone, {}};
    const std::string left = renames.takeBack();
    if (left.empty() && !mayDelete) return {End::NoTrash, {}};
    return kept(left.empty() ? saved.file + " couldn't be deleted." : saved.file + " couldn't be deleted. Please look into the folder:" + left);
}

namespace {

class Undoing final : public std::enable_shared_from_this<Undoing> {
public:
    Undoing(SavedCover saved, std::string folder, UndoParts parts, path::Style style)
        : p_(std::move(parts)), saved_(std::move(saved)), folder_(std::move(folder)), style_(style) {}

    void run(bool mayDelete) {
        if (folder_.empty()) return tell("The folder can't be reached. Nothing was changed.");
        p_.gate.post([self = shared_from_this(), mayDelete](WriteGate::Turn& turn) mutable {
            if (!turn.begin()) return;
            // Twice asked for, the second finds that the first has done it
            UndoReport report{UndoReport::End::Kept, "It was undone already."};
            if (self->p_.covers->find(self->saved_.id)) report = undoSave(*self->p_.files, *self->p_.writer, self->saved_, self->folder_, mayDelete, self->style_);
            if (report.end == UndoReport::End::Undone) {
                if (const Status noted = self->p_.covers->undone(self->saved_.id); !noted) self->p_.log->line("The list of saved covers can't be written: " + noted.error().message);
            }
            const std::shared_ptr<Executor> executor = self->p_.executor;
            executor->postMain([self = std::move(self), report = std::move(report)] { self->ended(report); });
        });
    }

private:
    void ended(const UndoReport& report) {
        switch (report.end) {
            case UndoReport::End::Undone: {
                p_.log->line("Undone: " + saved_.file);
                TrackInfo track;
                track.location = saved_.location;
                track.subsong = saved_.subsong;
                std::vector<SavedFile> files;
                if (const auto type = embeddedAs(saved_.type)) files.push_back({*type, path::join(folder_, saved_.file, style_)});
                p_.art->artSaved(track, std::move(files), [](std::vector<ShownInstead>) {});
                return;
            }
            case UndoReport::End::NoTrash:
                p_.prompts->ask({.title = kUndoTitle, .message = "This drive has no Trash. Delete " + saved_.file + "?" + (saved_.old.empty() ? "" : " The old picture gets its name back."),
                                 .buttons = {"Delete", "Cancel"}, .cancel = 1, .warning = true},
                                [self = shared_from_this()](int button) { if (button == 0) self->run(true); });
                return;
            case UndoReport::End::Kept: return tell(report.message);
        }
    }
    void tell(const std::string& message) { p_.prompts->ask({.title = kUndoTitle, .message = message, .buttons = {"OK"}, .warning = true}, [](int) {}); }

    const UndoParts p_;
    const SavedCover saved_;
    const std::string folder_;
    const path::Style style_;
};

}  // namespace

void undoSaved(SavedCover saved, std::string folder, UndoParts parts, path::Style style) {
    std::make_shared<Undoing>(std::move(saved), std::move(folder), std::move(parts), style)->run(false);
}

JL_COMPONENT_END
