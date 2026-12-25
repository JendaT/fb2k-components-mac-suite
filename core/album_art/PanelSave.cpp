#include "album_art/PanelSave.h"
#include "common/Text.h"

JL_COMPONENT_BEGIN(album_art)

namespace {

constexpr const char* kNoName = "(null)";                          // of a track without a file

std::string fileNameOf(RemoteType type) { return std::string(remoteTypeFileName(type)) + ".jpg"; }

class Saver {
public:
    Saver(SaveParts parts, TrackInfo track, path::Style style) : p_(std::move(parts)), track_(std::move(track)), style_(style) {}

protected:
    std::optional<std::string> target(RemoteType type) const {
        return track_.folder ? std::optional(path::join(*track_.folder, fileNameOf(type), style_)) : std::nullopt;
    }
    std::string nameOf(const std::string& file) const { return std::string(path::fileName(file, style_)); }

    // The log is the system's, so it gets names and no paths.
    bool write(const AnyPicture& picture, const std::string& file) const {
        const Bytes jpeg = p_.host->jpeg(picture, kFileJpegQuality);
        if (jpeg.empty()) {
            p_.log->line("Failed to convert image to JPEG");
            return false;
        }
        const std::optional<std::string> failure = p_.host->write(file, jpeg);
        p_.log->line(failure ? "Failed to save artwork to " + nameOf(file) + ": " + *failure : "Saved artwork to " + nameOf(file));
        return !failure;
    }
    EmbedReport embed(const ChosenPicture& chosen) const {
        if (auto refusal = embedRefusal(track_.file, style_)) return *refusal;
        const Bytes jpeg = p_.host->jpeg(chosen.picture, kEmbedJpegQuality);
        if (jpeg.empty()) return embedNotEncoded();
        const EmbedReport report = p_.host->embed(*track_.file, chosen.artwork.type, jpeg);
        if (report.outcome == EmbedOutcome::Embedded) {
            p_.log->line(std::string("Embedded ") + remoteTypeDisplayName(chosen.artwork.type) + " artwork in " + nameOf(*track_.file));
        }
        return report;
    }

    const SaveParts p_;
    TrackInfo track_;
    const path::Style style_;
};

// Waits for its dialogs without holding anything up: their answers keep it alive.
class OneSaver final : public Saver, public std::enable_shared_from_this<OneSaver> {
public:
    OneSaver(SaveParts parts, TrackInfo track, path::Style style, ChosenPicture chosen)
        : Saver(std::move(parts), std::move(track), style), chosen_(std::move(chosen)), target_(target(chosen_.artwork.type)) {}

    void run() {
        const std::uint64_t remembered = p_.choice->asks() ? 0 : p_.choice->options();
        if (remembered != 0) {
            save(remembered, false);
            return;
        }
        p_.host->ask(question(), [self = shared_from_this()](std::optional<std::uint64_t> options) {
            if (options) self->save(*options, true);               // else the results stay in the footer
        });
    }

private:
    SaveQuestion question() const {
        SaveQuestion q;
        q.prompt = {.title = "Save Artwork", .message = std::string("Save ") + remoteTypeName(chosen_.artwork.type) + " artwork as \"" + (target_ ? nameOf(*target_) : kNoName) + "\"?",
                    .buttons = {"Save", "Cancel"}, .cancel = 1, .warning = true};
        if (target_ && p_.host->exists(*target_)) q.prompt.message += "\n\nA file with this name already exists and will be replaced.";

        const bool takes = formatTakesArtwork(track_.file, style_), canEmbed = takes && p_.host->writable(*track_.file);
        const char* const why = canEmbed ? "" : takes ? " (file not writable)" : " (format not supported)";
        q.ticks = {{"Save to album folder", kSaveToFolder, true, true, {0, 5, 280, 20}},
                   {std::string("Embed in audio file") + why, kSaveToTags, false, canEmbed, {0, 25, 280, 20}},
                   {"Remember my choice", kSaveRemember, false, true, {0, 50, 280, 20}}};
        return q;
    }

    void save(std::uint64_t options, bool onWindow) {
        if (options & kSaveRemember) p_.choice->remember(options & ~std::uint64_t{kSaveRemember});
        if ((options & (kSaveToFolder | kSaveToTags)) == 0) {
            end();
            return;
        }
        const bool intoTags = (options & kSaveToTags) != 0;
        // Whether the folder can be written isn't looked at first: the write tells
        if ((options & kSaveToFolder) && !(target_ && write(chosen_.picture, *target_))) {
            p_.log->line("Direct save not possible, using save panel");
            p_.host->askFile({.title = "Save Artwork", .name = target_ ? nameOf(*target_) : "cover.jpg", .folder = track_.folder}, onWindow,
                             [self = shared_from_this(), intoTags](std::optional<std::string> file) {
                                 if (!file) self->end();
                                 else if (!self->write(self->chosen_.picture, *file)) self->fail("Failed to write image file");
                                 else self->saved(intoTags);
                             });
            return;
        }
        saved(intoTags);
    }

    // What there was to write is written.
    void saved(bool intoTags) {
        if (intoTags) {
            const EmbedReport report = embed(chosen_);
            if (report.outcome != EmbedOutcome::Embedded) {
                fail(report.message);
                return;
            }
        }
        end();
        p_.panel->showSaved(chosen_.picture);
        p_.log->line("Saved artwork to: " + (target_ ? nameOf(*target_) : kNoName));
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
        std::size_t embedded = 0, notEmbedded = 0;
        std::vector<ChosenPicture> left;
        for (const ChosenPicture& c : chosen) {
            if (*options & kSaveToTags) {
                const EmbedReport report = embed(c);
                ++(report.outcome == EmbedOutcome::Embedded ? embedded : notEmbedded);
                if (report.outcome != EmbedOutcome::Embedded) p_.log->line(std::string("Embed failed for ") + remoteTypeName(c.artwork.type) + ": " + report.message);
            }
            if (!(*options & kSaveToFolder)) continue;
            const std::optional<std::string> file = target(c.artwork.type);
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
        if (!p_.choice->asks()) {
            const std::uint64_t remembered = p_.choice->options();
            return remembered & (kSaveToFolder | kSaveToTags) ? remembered : std::uint64_t{kSaveToFolder};
        }
        std::vector<std::string> names;
        for (const ChosenPicture& c : chosen) names.push_back(fileNameOf(c.artwork.type));
        const int answer = p_.host->askAndWait({.title = "Save " + std::to_string(chosen.size()) + " images?", .message = text::join(names, ", "),
                                                .buttons = {"Save", "Cancel"}, .cancel = 1, .warning = true});
        return answer == 0 ? std::optional(std::uint64_t{kSaveToFolder}) : std::nullopt;
    }

    // Into another folder, beside the track that plays by now.
    void saveLeft(const std::vector<ChosenPicture>& left) {
        const std::string count = std::to_string(left.size());
        const std::optional<TrackInfo> track = p_.panel->track();
        if (!track) {
            if (saved_.empty()) p_.panel->showError("Track is no longer available");
            else tell(false, "Saved " + std::to_string(saved_.size()) + " images. The track is no longer available, so " + count + " could not be saved.");
            return;
        }
        const std::optional<std::string> folder = p_.host->askFolder({.title = "Choose folder for " + count + " remaining images", .name = {}, .folder = track->folder});
        std::size_t failed = folder ? 0 : left.size();
        if (folder) {
            for (const ChosenPicture& c : left) {
                const std::string name = fileNameOf(c.artwork.type);
                if (write(c.picture, path::join(*folder, name, style_))) saved_.push_back(name);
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
        else if (failed == 0) tell(true, count + " in the current track.");
        else tell(false, count + ", " + std::to_string(failed) + " failed.");
    }
    void tell(bool all, std::string message) const {
        p_.host->askAndWait({.title = all ? "Artwork Saved" : "Artwork Partially Saved", .message = std::move(message), .buttons = {"OK"}, .warning = !all});
    }
    void refreshIf(bool changed) const { if (changed && p_.panel->track()) p_.panel->refresh(); }

    std::vector<std::string> saved_;                               // names
};

}  // namespace

void savePictures(std::vector<ChosenPicture> chosen, SaveParts parts, path::Style style) {
    if (chosen.empty()) return;
    std::optional<TrackInfo> track = parts.panel->track();
    if (!track) {
        parts.panel->showError("Cannot save: no track metadata");
        return;
    }
    if (chosen.size() == 1) std::make_shared<OneSaver>(std::move(parts), std::move(*track), style, std::move(chosen.front()))->run();
    else ManySaver(std::move(parts), std::move(*track), style).run(chosen);
}

JL_COMPONENT_END
