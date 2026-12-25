#include "album_art/PanelSave.h"
#include "common/Text.h"

#include <algorithm>

JL_COMPONENT_BEGIN(album_art)

namespace {

std::string fileNameOf(const ChosenPicture& c) { return std::string(remoteTypeFileName(c.artwork.type)) + "." + pictureExtension(c.picture.format); }

class Saver {
public:
    Saver(SaveParts parts, TrackInfo track, path::Style style) : p_(std::move(parts)), track_(std::move(track)), style_(style) {}

protected:
    std::optional<std::string> target(const ChosenPicture& c) const {
        return track_.folder ? std::optional(path::join(*track_.folder, fileNameOf(c), style_)) : std::nullopt;
    }
    bool replaces(const std::optional<std::string>& file) const { return file && p_.host->exists(*file); }
    // The names of those that differ only in their kind. They stay, and foobar2000 may go on showing one of them.
    std::vector<std::string> beside(const std::optional<std::string>& folder, const ChosenPicture& c) const {
        std::vector<std::string> names;
        if (!folder) return names;
        for (const char* extension : {"jpg", "jpeg", "png", "webp", "gif", "bmp", "tif"}) {
            std::string name = std::string(remoteTypeFileName(c.artwork.type)) + "." + extension;
            if (name != fileNameOf(c) && p_.host->exists(path::join(*folder, name, style_))) names.push_back(std::move(name));
        }
        return names;
    }
    std::string nameOf(const std::string& file) const { return std::string(path::fileName(file, style_)); }

    // The log is the system's, so it gets names and no paths.
    bool write(const Picture& picture, const std::string& file) const {
        const std::optional<std::string> failure = p_.host->write(file, *picture.bytes);
        p_.log->line(failure ? "Failed to save artwork to " + nameOf(file) + ": " + *failure : "Saved artwork to " + nameOf(file));
        return !failure;
    }
    EmbedReport embed(const ChosenPicture& chosen) const {
        if (auto refusal = embedRefusal(track_.file, style_)) return *refusal;
        const EmbedReport report = p_.host->embed(track_.location, chosen.artwork.type, *chosen.picture.bytes);
        if (report.outcome == EmbedOutcome::Embedded) {
            p_.log->line(std::string("Embedded ") + remoteTypeDisplayName(chosen.artwork.type) + " artwork in " + nameOf(*track_.file));
        }
        return report;
    }

    const SaveParts p_;
    const TrackInfo track_;
    const path::Style style_;
};

// Waits for its dialogs without holding anything up: their answers keep it alive.
class OneSaver final : public Saver, public std::enable_shared_from_this<OneSaver> {
public:
    OneSaver(SaveParts parts, TrackInfo track, path::Style style, ChosenPicture chosen)
        : Saver(std::move(parts), std::move(track), style), chosen_(std::move(chosen)), target_(target(chosen_)) {}

    void run() {
        const std::uint64_t remembered = p_.choice->asks() ? 0 : p_.choice->options();
        if (remembered != 0 && !((remembered & kSaveToFolder) && (replaces(target_) || !beside(track_.folder, chosen_).empty()))) {
            save(remembered, false);
            return;
        }
        p_.host->ask(question(remembered), [self = shared_from_this()](std::optional<std::uint64_t> options) {
            if (options) self->save(self->target_ ? *options : std::uint64_t{kSaveToFolder}, true);   // else the results stay in the footer
        });
    }

private:
    // remembered: 0 if nothing is
    SaveQuestion question(std::uint64_t remembered) const {
        if (!target_) {
            return {.prompt = {.title = "Save Artwork", .message = "This track isn't in a folder on a disk, so its cover can only be saved elsewhere.",
                               .buttons = {"Save As...", "Cancel"}, .cancel = 1, .warning = true}, .ticks = {}};
        }
        SaveQuestion q;
        q.prompt = {.title = "Save Artwork", .message = std::string("Save ") + remoteTypeName(chosen_.artwork.type) + " artwork as \"" + nameOf(*target_) + "\"?",
                    .buttons = {"Save", "Cancel"}, .cancel = 1, .warning = true};
        if (replaces(target_)) q.prompt.message += "\n\nA file with this name already exists and will be replaced.";
        if (const std::vector<std::string> others = beside(track_.folder, chosen_); !others.empty()) {
            q.prompt.message += "\n\nThe folder already has " + text::join(others, ", ") + ", which will stay. foobar2000 may keep showing it.";
        }

        const bool takes = formatTakesArtwork(track_.file, style_), canEmbed = takes && p_.host->writable(*track_.file);
        const char* const why = canEmbed ? "" : takes ? " (file not writable)" : " (format not supported)";
        q.ticks = {{"Save to album folder", kSaveToFolder, remembered == 0 || (remembered & kSaveToFolder) != 0, true, {0, 5, 280, 20}},
                   {std::string("Embed in audio file") + why, kSaveToTags, canEmbed && (remembered & kSaveToTags) != 0, canEmbed, {0, 25, 280, 20}},
                   {"Remember my choice", kSaveRemember, false, true, {0, 50, 280, 20}}};
        return q;
    }

    void save(std::uint64_t options, bool onWindow) {
        p_.panel->stopSearch();
        if ((options & (kSaveToFolder | kSaveToTags)) == 0) {      // no choice to remember either
            end();
            return;
        }
        if (options & kSaveRemember) p_.choice->remember(options & ~std::uint64_t{kSaveRemember});
        const bool intoTags = (options & kSaveToTags) != 0;
        // Whether the folder can be written isn't looked at first: the write tells
        if ((options & kSaveToFolder) && !(target_ && write(chosen_.picture, *target_))) {
            p_.log->line("Direct save not possible, using save panel");
            p_.host->askFile({.title = "Save Artwork", .name = target_ ? nameOf(*target_) : std::string("cover.") + pictureExtension(chosen_.picture.format), .folder = track_.folder}, onWindow,
                             [self = shared_from_this(), intoTags](std::optional<std::string> file) {
                                 if (!file) self->end();
                                 else if (!self->write(self->chosen_.picture, *file)) self->fail("Failed to write image file");
                                 else self->saved(intoTags, *file);
                             });
            return;
        }
        saved(intoTags, {});
    }

    // What there was to write is written. file: the one that the user chose, if so
    void saved(bool intoTags, const std::string& file) {
        if (intoTags) {
            const EmbedReport report = embed(chosen_);
            if (report.outcome != EmbedOutcome::Embedded) {
                fail(report.message);
                return;
            }
        }
        end();
        if (const auto now = p_.panel->track(); now && now->location == track_.location) p_.panel->showSaved(chosen_.shown);
        p_.log->line("Saved artwork to: " + nameOf(target_.value_or(file)));
        p_.panel->refresh();
    }
    void fail(const std::string& message) {
        end();
        p_.panel->showPassingError(message);
    }
    void end() {
        p_.panel->hideFooter();
        p_.panel->forgetResults();
    }

    const ChosenPicture chosen_;
    const std::optional<std::string> target_;
};

// All its dialogs wait.
class ManySaver final : public Saver {
public:
    using Saver::Saver;

    void run(const std::vector<ChosenPicture>& chosen) {
        const std::optional<std::uint64_t> options = askFirst(chosen);
        if (!options) return;
        p_.panel->stopSearch();
        std::size_t embedded = 0, notEmbedded = 0;
        std::vector<ChosenPicture> left;
        for (const ChosenPicture& c : chosen) {
            if (*options & kSaveToTags) {
                const EmbedReport report = embed(c);
                ++(report.outcome == EmbedOutcome::Embedded ? embedded : notEmbedded);
                if (report.outcome != EmbedOutcome::Embedded) p_.log->line(std::string("Embed failed for ") + remoteTypeName(c.artwork.type) + ": " + report.message);
            }
            if (!(*options & kSaveToFolder)) continue;
            const std::optional<std::string> file = target(c);
            if (file && write(c.picture, *file)) saved_.push_back(nameOf(*file));
            else left.push_back(c);
        }
        if (!(*options & kSaveToFolder)) {
            tellEmbedded(embedded, notEmbedded);
            refreshIf(embedded > 0);
        } else {
            if (left.empty()) tellSaved(0);
            else saveLeft(left);
            refreshIf(!saved_.empty());
        }
        p_.panel->hideFooter();                                    // an error it has just shown goes with it. The results stay
    }

private:
    std::optional<std::uint64_t> askFirst(const std::vector<ChosenPicture>& chosen) const {
        const std::uint64_t remembered = p_.choice->asks() ? 0 : p_.choice->options() & (kSaveToFolder | kSaveToTags);
        const std::uint64_t options = remembered != 0 ? remembered : std::uint64_t{kSaveToFolder};
        const std::optional<std::string> folder = options & kSaveToFolder ? track_.folder : std::nullopt;
        if (remembered != 0 && !mustAsk(chosen, folder)) return options;
        return ask(chosen, folder) ? std::optional(options) : std::nullopt;
    }
    std::string fileIn(const std::string& folder, const ChosenPicture& c) const { return path::join(folder, fileNameOf(c), style_); }
    bool mustAsk(const std::vector<ChosenPicture>& chosen, const std::optional<std::string>& folder) const {
        return folder && std::ranges::any_of(chosen, [&](const ChosenPicture& c) { return replaces(fileIn(*folder, c)) || !beside(folder, c).empty(); });
    }
    bool ask(const std::vector<ChosenPicture>& chosen, const std::optional<std::string>& folder) const {
        std::vector<std::string> names;
        for (const ChosenPicture& c : chosen) {
            std::vector<std::string> notes;
            if (folder && replaces(fileIn(*folder, c))) notes.push_back("replaces the existing file");
            for (const std::string& other : beside(folder, c)) notes.push_back(other + " will stay");
            names.push_back(fileNameOf(c) + (notes.empty() ? "" : " (" + text::join(notes, ", ") + ")"));
        }
        return p_.host->askAndWait({.title = "Save " + std::to_string(chosen.size()) + " images?", .message = text::join(names, ", "),
                                    .buttons = {"Save", "Cancel"}, .cancel = 1, .warning = true}) == 0;
    }

    // Into another folder.
    void saveLeft(const std::vector<ChosenPicture>& left) {
        std::optional<std::string> folder = p_.host->askFolder({.title = "Choose folder for " + std::to_string(left.size()) + " remaining images", .name = {}, .folder = track_.folder});
        if (mustAsk(left, folder) && !ask(left, folder)) folder.reset();
        std::size_t failed = folder ? 0 : left.size();
        if (folder) {
            for (const ChosenPicture& c : left) {
                if (write(c.picture, fileIn(*folder, c))) saved_.push_back(fileNameOf(c));
                else ++failed;
            }
        }
        tellSaved(failed);
    }

    void tellSaved(std::size_t failed) const {
        const std::string count = "Saved " + std::to_string(saved_.size()) + " images", names = text::join(saved_, ", ");
        if (saved_.empty()) p_.panel->showError("Failed to save images");
        else if (failed == 0) tell(true, count + ": " + names);
        else tell(false, count + ", " + std::to_string(failed) + " failed.\nSaved: " + names);
    }
    void tellEmbedded(std::size_t embedded, std::size_t failed) const {
        const std::string count = "Embedded " + std::to_string(embedded) + " images";
        if (embedded == 0) p_.panel->showError("Failed to embed images");
        else if (failed == 0) tell(true, count + " in \"" + (track_.title.empty() ? nameOf(*track_.file) : track_.title) + "\".");
        else tell(false, count + ", " + std::to_string(failed) + " failed.");
    }
    void tell(bool all, std::string message) const {
        p_.host->askAndWait({.title = all ? "Artwork Saved" : "Artwork Partially Saved", .message = std::move(message), .buttons = {"OK"}, .warning = !all});
    }
    void refreshIf(bool changed) const { if (changed && p_.panel->track()) p_.panel->refresh(); }

    std::vector<std::string> saved_;                               // names
};

}  // namespace

void savePictures(std::vector<ChosenPicture> chosen, TrackInfo track, SaveParts parts, path::Style style) {
    if (chosen.empty()) return;
    if (chosen.size() == 1) std::make_shared<OneSaver>(std::move(parts), std::move(track), style, std::move(chosen.front()))->run();
    else ManySaver(std::move(parts), std::move(track), style).run(chosen);
}

JL_COMPONENT_END
