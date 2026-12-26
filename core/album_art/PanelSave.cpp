#include "album_art/PanelSave.h"
#include "common/Numbers.h"
#include "common/Text.h"

#include <algorithm>

JL_COMPONENT_BEGIN(album_art)

namespace {

constexpr std::size_t kPictureHead = 1024 * 1024;                  // has the size of nearly every picture in it

std::string listed(const std::vector<std::string>& names) {
    if (names.size() < 2) return names.empty() ? "" : names.front();
    return text::join(std::span(names).first(names.size() - 1), ", ") + " and " + names.back();
}
std::string inQuotes(const std::string& name) { return "\"" + name + "\""; }

// Lives in the answers it waits for, and works in turns: the lane and the main thread never have it both at once.
class Saver final : public std::enable_shared_from_this<Saver> {
public:
    Saver(std::vector<ChosenPicture> chosen, TrackInfo track, std::uint64_t search, SaveParts parts, path::Style style)
        : p_(std::move(parts)), track_(std::move(track)), search_(search), style_(style), name_(storedCoverName(*p_.settings)), folder_(track_.folder) {
        for (ChosenPicture& c : chosen) items_.push_back({.chosen = std::move(c)});
        for (std::size_t i = 0; i < items_.size(); ++i) pending_.push_back(i);
    }

    void run() {
        remembered_ = static_cast<std::uint64_t>(storedSaveManual(*p_.settings));
        if (folder_) onLane(&Saver::look, &Saver::looked);
        else if (remembered_ & kSaveToFolder) begin(kSaveToFolder, false);
        else {
            p_.host->ask({.prompt = {.title = title(), .message = std::string("This track isn't in a folder on a disk, so its ") + (one() ? "cover" : "pictures") + " can only be saved elsewhere.",
                                     .buttons = {"Save As...", "Cancel"}, .cancel = 1, .warning = true}, .ticks = {}},
                         [self = shared_from_this()](std::optional<std::uint64_t> options) { if (options) self->begin(kSaveToFolder, true); });
        }
    }

private:
    struct Old { FolderPicture picture; std::optional<Size> pixels; };
    struct Item {
        ChosenPicture chosen;
        std::vector<Old> old = {};                                 // in the folder, at the last look
        std::vector<std::string> replace = {};                     // of them, those that the user has given up
        std::optional<SaveReport> report = {};
        bool dropped = false;                                      // the user would rather keep the old one
        std::optional<EmbedReport> tags = {};
    };

    bool one() const { return items_.size() == 1; }
    std::string nameOf(const std::string& file) const { return std::string(path::fileName(file, style_)); }
    std::string fileNameOf(const Item& item) const { return std::string(coverFileName(item.chosen.artwork.type, name_)) + "." + pictureExtension(item.chosen.picture.format); }
    std::string title() const {
        if (!one()) return "Save " + std::to_string(items_.size()) + " pictures";
        return items_.front().chosen.artwork.type == RemoteType::Front ? "Save cover" : "Save picture";
    }

    // One turn on the lane, and then one on the main thread. Its end, with the window and the pictures, is always there.
    void onLane(void (Saver::*work)(WriteGate::Turn&), void (Saver::*then)()) {
        p_.gate.post([self = shared_from_this(), work, then](WriteGate::Turn& turn) mutable {
            ((*self).*work)(turn);
            const std::shared_ptr<Executor> executor = self->p_.executor;
            executor->postMain([self = std::move(self), then] { ((*self).*then)(); });
        });
    }

    // What is in the folder

    void look(WriteGate::Turn&) {
        bool any = false;
        for (const std::size_t i : pending_) {
            Item& item = items_[i];
            item.old.clear();
            const auto there = picturesOf(*p_.files, *folder_, item.chosen.artwork.type, style_);
            if (!there) continue;                                  // the write will say why
            for (const FolderPicture& p : there.value()) {
                any = true;
                item.old.push_back({p, std::nullopt});
                const auto head = p.damaged ? Result<Bytes>(Error{}) : p_.files->readRange(p.path, 0, kPictureHead);
                if (!head) continue;
                if (const auto pixels = p_.codec->readSize(head.value())) item.old.back().pixels = pixels.value();
            }
        }
        trash_ = any && p_.writer->hasTrash(*folder_);
        if (!options_ && track_.file) {
            tagsTake_ = p_.writer->tagsTakePictures(track_.location);
            songWritable_ = tagsTake_ && p_.writer->writable(*track_.file);
        }
    }

    void looked() {
        const bool taken = std::ranges::any_of(pending_, [&](std::size_t i) { return !items_[i].old.empty(); });
        if (options_ && !taken) onLane(&Saver::write, &Saver::written);
        else if (!options_ && remembered_ != 0 && !(taken && (remembered_ & kSaveToFolder))) begin(remembered_, false);
        else ask();
    }

    // The question

    void ask() {
        p_.host->ask(question(), [self = shared_from_this()](std::optional<std::uint64_t> options) {
            if (options) for (const std::size_t i : self->pending_) for (const Old& old : self->items_[i].old) self->items_[i].replace.push_back(old.picture.path);
            if (!self->options_) {
                if (options) self->begin(*options, true);          // else the results stay in the footer
            } else if (options) {
                self->onLane(&Saver::write, &Saver::written);
            } else {
                for (const std::size_t i : self->pending_) self->items_[i].dropped = true;
                self->cancelled_ = true;
                self->afterWriting();
            }
        });
    }

    SaveQuestion question() const {
        std::vector<std::string> names, there, asides;
        std::size_t empty = 0;
        for (const std::size_t i : pending_) {
            names.push_back(inQuotes(fileNameOf(items_[i])));
            for (const auto& [picture, pixels] : items_[i].old) {
                if (picture.damaged) ++empty;
                else asides.push_back(picture.aside);
                there.push_back(nameOf(picture.path) + (picture.damaged ? " (empty)" : pixels ? " (" + num::fixed(pixels->w, 0) + " x " + num::fixed(pixels->h, 0) + ")" : ""));
            }
        }
        SaveQuestion q;
        q.prompt = {.title = title(), .message = "As " + listed(names) + " in " + inQuotes(nameOf(*folder_)), .buttons = {there.empty() ? "Save" : "Replace", "Cancel"}, .cancel = 1, .warning = true};
        if (!there.empty()) {
            const char* const replace = there.size() == 1 ? " Replace it?" : there.size() == 2 ? " Replace both?" : " Replace all?";
            if (there.size() == 1 && empty == 1) q.prompt.message += "\n\n" + nameOf(oldOnes().front()) + " is empty." + replace;
            else q.prompt.message += "\n\nThis folder already has " + listed(there) + "." + replace;
        }
        if (!asides.empty()) {
            const bool several = asides.size() > 1;
            if (trash_) q.prompt.message += several ? "\n\nThe old pictures go to the Trash." : "\n\nThe old picture goes to the Trash.";
            else q.prompt.message += std::string("\n\nThis drive has no Trash: the old picture") + (several ? "s stay" : " stays") + " in the folder as " + listed(asides) + ".";
        }
        if (options_) return q;                                    // where to is known by now

        const bool place = std::ranges::any_of(items_, [](const Item& item) { return embeddedAs(item.chosen.artwork.type).has_value(); });
        const bool canEmbed = tagsTake_ && songWritable_ && place;
        const char* const why = canEmbed ? "" : !tagsTake_ ? " (format not supported)" : !songWritable_ ? " (file not writable)" : " (no place in tags)";
        q.ticks = {{"Save to album folder", kSaveToFolder, remembered_ == 0 || (remembered_ & kSaveToFolder) != 0, true, {0, 5, 280, 20}},
                   {std::string("Embed in audio file") + why, kSaveToTags, canEmbed && (remembered_ & kSaveToTags) != 0, canEmbed, {0, 25, 280, 20}},
                   {"Remember my choice", kSaveRemember, false, true, {0, 50, 280, 20}}};
        return q;
    }
    std::vector<std::string> oldOnes() const {
        std::vector<std::string> paths;
        for (const std::size_t i : pending_) for (const Old& old : items_[i].old) paths.push_back(old.picture.path);
        return paths;
    }

    // Writing

    void begin(std::uint64_t options, bool onWindow) {
        p_.panel->closeSearch(search_, one());                     // of several, the rest may be wanted next
        options_ = options & (kSaveToFolder | kSaveToTags);
        onWindow_ = onWindow;
        if (*options_ == 0) return;                                // no choice to remember either
        if (options & kSaveRemember) storeSaveManual(*p_.settings, static_cast<SaveManual>(*options_));
        if (!(*options_ & kSaveToFolder)) embedNext();
        else if (folder_) onLane(&Saver::write, &Saver::written);
        else askPlace();
    }

    void write(WriteGate::Turn& turn) {
        if (!turn.begin()) return;
        removeLeftovers(*p_.files, *folder_, p_.clock->wall(), style_);
        const auto moveToTrash = [this](const std::string& file) { return p_.writer->moveToTrash(file); };
        for (const std::size_t i : pending_) {
            Item& item = items_[i];
            item.report = saveCover(*p_.files, moveToTrash, {*folder_, item.chosen.artwork.type, item.chosen.picture, name_, std::move(item.replace)}, style_);
            item.replace.clear();
            if (item.report->end != SaveEnd::Saved || !inTheFolder(*item.report)) continue;
            const Status noted = p_.covers->add(savedCoverOf(track_, item.chosen.artwork, item.chosen.picture, *item.report, SavedBy::Hand, p_.clock->wall(), style_));
            if (!noted) p_.log->line("The list of saved covers can't be written: " + noted.error().message);
        }
    }
    void writeFile(WriteGate::Turn& turn) {
        if (turn.begin()) items_.front().report = savedAs(p_.files->write(file_, *items_.front().chosen.picture.bytes, {.flush = true}), file_);
    }

    void written() {
        std::vector<std::size_t> again;
        for (const std::size_t i : pending_) {
            const auto& report = items_[i].report;
            if (!report) continue;
            // The log is the system's, so it gets names and no paths.
            p_.log->line(report->end == SaveEnd::Saved ? "Saved artwork to " + nameOf(report->path) : "Failed to save artwork to " + nameOf(report->path) + ": " + report->message);
            if (report->end == SaveEnd::Exists) again.push_back(i);
        }
        if (again.empty()) return afterWriting();
        pending_ = std::move(again);                               // others have come since the question
        onLane(&Saver::look, &Saver::looked);
    }

    void afterWriting() {
        pending_.clear();
        for (std::size_t i = 0; i < items_.size(); ++i) {
            const Item& item = items_[i];
            if (item.report && item.report->end != SaveEnd::Saved && item.report->moved.empty() && !item.dropped) pending_.push_back(i);
        }
        if (pending_.empty() || elsewhere_) embedNext();
        else askPlace();
    }

    // Another place for the pending ones, once
    void askPlace() {
        elsewhere_ = true;
        if (one()) {
            const std::string name = track_.folder ? fileNameOf(items_.front()) : std::string("cover.") + pictureExtension(items_.front().chosen.picture.format);
            p_.host->askFile({.title = "Save Artwork", .name = name, .folder = track_.folder}, onWindow_, [self = shared_from_this()](std::optional<std::string> file) {
                if (file) {
                    self->file_ = std::move(*file);
                    self->onLane(&Saver::writeFile, &Saver::written);
                } else {
                    self->cancelled_ = true;
                    self->embedNext();
                }
            });
            return;
        }
        folder_ = p_.host->askFolder({.title = "Choose folder for " + std::to_string(pending_.size()) + " remaining images", .name = {}, .folder = track_.folder});
        cancelled_ = !folder_;
        if (folder_) onLane(&Saver::look, &Saver::looked);
        else embedNext();
    }

    bool anySaved() const { return std::ranges::any_of(items_, [](const Item& item) { return item.report && item.report->end == SaveEnd::Saved; }); }

    // The tags

    void embedNext() {
        if (!(*options_ & kSaveToTags) || (cancelled_ && !anySaved())) return finish();
        while (at_ < items_.size() && !embeddedAs(items_[at_].chosen.artwork.type)) items_[at_++].tags = EmbedReport{EmbedOutcome::FormatNotSupported, "tags have no place for it"};
        if (at_ < items_.size()) onLane(&Saver::embed, &Saver::embedded);
        else finish();
    }
    void embed(WriteGate::Turn& turn) { items_[at_].tags = p_.writer->embed(track_.location, items_[at_].chosen.artwork.type, *items_[at_].chosen.picture.bytes, turn); }
    void embedded() {
        const Item& item = items_[at_++];
        const char* const name = remoteTypeDisplayName(item.chosen.artwork.type);
        p_.log->line(item.tags->outcome == EmbedOutcome::Embedded ? std::string("Embedded ") + name + " artwork in " + nameOf(*track_.file)
                                                                 : std::string("Embedding ") + name + " artwork failed: " + item.tags->message);
        embedNext();
    }

    // The end

    void finish() {
        const bool changed = anySaved() || std::ranges::any_of(items_, [](const Item& item) { return item.tags && item.tags->outcome == EmbedOutcome::Embedded; });
        if (!changed) {
            if (!cancelled_) tell(false, {});
            return;
        }
        if (const auto now = p_.panel->track(); one() && now && now->location == track_.location) p_.panel->showSaved(items_.front().chosen.shown);
        std::vector<SavedFile> files;
        for (const Item& item : items_) {
            const auto type = embeddedAs(item.chosen.artwork.type);   // foobar2000 shows no others
            if (type && item.report && item.report->end == SaveEnd::Saved && inTheFolder(*item.report)) files.push_back({*type, item.report->path});
        }
        p_.art->artSaved(track_, std::move(files), [self = shared_from_this()](std::vector<ShownInstead> instead) {
            std::erase_if(instead, [&](const ShownInstead& i) { return i.file.empty() && self->isEmbedded(i.type); });
            self->tell(true, instead);
        });
    }
    bool inTheFolder(const SaveReport& r) const { return track_.folder && path::parent(r.path, style_) == *track_.folder; }
    bool isEmbedded(ArtworkType type) const {
        return std::ranges::any_of(items_, [&](const Item& item) { return item.tags && item.tags->outcome == EmbedOutcome::Embedded && embeddedAs(item.chosen.artwork.type) == type; });
    }

    // foobar2000 shows these, and not what was saved
    std::string shownStill(const std::vector<ShownInstead>& instead) const {
        std::vector<std::string> inTags, others;
        for (const ShownInstead& i : instead) {
            if (i.file.empty()) inTags.push_back(artworkTypeName(i.type));
            else if (std::ranges::find(others, i.file) == others.end()) others.push_back(i.file);
        }
        std::vector<std::string> all;
        if (!inTags.empty()) all.push_back(inTags.size() > 1 ? "the pictures in the file's tags (" + listed(inTags) + ")" : one() ? "the picture in the file's tags" : "the picture in the file's tags (" + listed(inTags) + ")");
        if (!others.empty()) all.push_back(listed(others));
        return "foobar2000 still shows " + text::join(all, " and ") + ".";
    }

    // What has really happened
    void tell(bool changed, const std::vector<ShownInstead>& instead) const {
        std::vector<std::string> saved, elsewhere, kept, notSaved, embedded, notEmbedded, whyNot;
        std::string otherFolder;
        for (const Item& item : items_) {
            const std::string type = remoteTypeName(item.chosen.artwork.type);
            if (item.report) {
                const SaveReport& r = *item.report;
                const std::string folder = path::parent(r.path, style_);
                if (r.end != SaveEnd::Saved) notSaved.push_back(nameOf(r.path) + " (" + r.message + ")");
                else if (track_.folder && !inTheFolder(r)) {
                    elsewhere.push_back(nameOf(r.path));
                    otherFolder = nameOf(folder);
                } else saved.push_back(nameOf(r.path));
                if (r.end == SaveEnd::Saved) for (const Moved& m : r.moved) if (!m.trash) kept.push_back(nameOf(m.to));
            }
            if (!item.tags) continue;
            if (item.tags->outcome == EmbedOutcome::Embedded) embedded.push_back(type);
            else {
                std::string why = item.tags->message;
                if (why.ends_with('.')) why.pop_back();
                notEmbedded.push_back(type + " (" + why + ")");
                whyNot.push_back(std::move(why));
            }
        }
        if (one() && kept.empty() && notSaved.empty() && notEmbedded.empty() && instead.empty()) return;

        std::vector<std::string> all;
        if (!saved.empty()) all.push_back("Saved " + listed(saved) + ".");
        if (!elsewhere.empty()) all.push_back("Saved " + listed(elsewhere) + " in " + inQuotes(otherFolder) + ".");
        if (!kept.empty()) all.push_back((kept.size() == 1 ? "The old picture was kept as " : "The old pictures were kept as ") + listed(kept) + ".");
        if (!notSaved.empty()) all.push_back("Not saved: " + listed(notSaved) + ".");
        if (!embedded.empty()) all.push_back("Embedded" + (notEmbedded.empty() ? "" : " " + listed(embedded)) + " in " + inQuotes(nameOf(*track_.file)) + ".");
        const bool sameReason = embedded.empty() && std::ranges::count(whyNot, whyNot.empty() ? "" : whyNot.front()) == std::ssize(whyNot);
        if (!notEmbedded.empty()) all.push_back("Not embedded: " + (sameReason ? whyNot.front() : listed(notEmbedded)) + ".");
        if (!instead.empty()) all.push_back(shownStill(instead));
        if (all.empty()) return;
        const bool whole = notSaved.empty() && notEmbedded.empty();
        p_.host->tell({.title = whole ? "Artwork Saved" : changed ? "Artwork Partially Saved" : "Artwork Not Saved", .message = text::join(all, " "), .buttons = {"OK"}, .warning = !whole});
    }

    const SaveParts p_;
    const TrackInfo track_;
    const std::uint64_t search_;
    const path::Style style_;
    const CoverName name_;
    std::vector<Item> items_;
    std::vector<std::size_t> pending_;                             // those that are to be written next
    std::optional<std::string> folder_;                            // where they go
    std::string file_;                                             // that the user chose
    std::uint64_t remembered_ = 0;                                 // 0: asks
    std::optional<std::uint64_t> options_;                         // none until it is known
    bool onWindow_ = true;                                         // there was a question on it
    bool trash_ = false, tagsTake_ = false, songWritable_ = false;
    bool elsewhere_ = false, cancelled_ = false;
    std::size_t at_ = 0;                                           // the picture for the tags
};

}  // namespace

void savePictures(std::vector<ChosenPicture> chosen, TrackInfo track, std::uint64_t search, SaveParts parts, path::Style style) {
    if (!chosen.empty()) std::make_shared<Saver>(std::move(chosen), std::move(track), search, std::move(parts), style)->run();
}

JL_COMPONENT_END
