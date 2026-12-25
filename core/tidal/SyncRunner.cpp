//
//  SyncRunner.cpp
//

#include "tidal/SyncRunner.h"

JL_COMPONENT_BEGIN(tidal)

namespace {

struct Texts {
    std::string_view checking, nothing, applying, complete, error;
};

const Texts &textsOf(SyncDirection direction) {
    static constexpr Texts pull{"Checking TIDAL playlists...", "Everything is up to date", "Syncing playlists...", "Pull complete", "Sync error"};
    static constexpr Texts push{"Checking local playlists...", "Nothing to push", "Pushing to TIDAL...", "Push complete", "Push error"};
    return direction == SyncDirection::Pull ? pull : push;
}

/// Moves count: a Pull that only moves playlists into their TIDAL folders still
/// has to show its preview. A Push removes nothing.
bool hasAnythingToApply(const SyncReport &report, SyncDirection direction) {
    const auto has = [&](SyncChangeType type) { return report.count(type) > 0; };
    return has(SyncChangeType::Create) || has(SyncChangeType::Update) || has(SyncChangeType::Rename) ||
           (direction == SyncDirection::Pull && (has(SyncChangeType::Delete) || has(SyncChangeType::Unlink)));
}

}

std::optional<std::string> SyncRunner::start(SyncDirection direction, const std::shared_ptr<const void> &origin) {
    if (!deps_.hasSession()) return "Not signed in - configure in Preferences";
    if (isRunning_) return "A sync is already running";

    isRunning_ = true;
    direction_ = direction;
    origin_ = origin;
    events.notify({.kind = SyncEvent::Kind::Started, .origin = origin.get()});
    postStatus(textsOf(direction).checking, true);

    const auto done = [this](const SyncReport *report, const std::optional<Failure> &failure) {
        deps_.executor->postMain([this, report = report ? std::optional(*report) : std::nullopt, failure] { previewed(report, failure); });
    };
    const auto sync = deps_.sync();
    if (direction == SyncDirection::Pull) sync->previewPull(done);
    else sync->previewPush(done);
    return std::nullopt;
}

void SyncRunner::previewed(const std::optional<SyncReport> &report, const std::optional<Failure> &failure) {
    const Texts &texts = textsOf(direction_);
    if (!report) return finish("Sync failed: " + failure->message, true);
    if (!hasAnythingToApply(*report, direction_)) return finish(report->messageForNoChanges(texts.nothing), true);

    postStatus(texts.checking, false);
    if (!deps_.confirm(syncTitle(direction_), report->details())) return finish("Sync cancelled", false);

    postStatus(texts.applying, true);
    const auto done = [this, summary = report->summary()](const std::optional<Failure> &applyFailure) {
        deps_.executor->postMain([this, summary, applyFailure] {
            const Texts &ended = textsOf(direction_);
            finish(std::string(applyFailure ? ended.error : ended.complete) + ": " + (applyFailure ? applyFailure->message : summary), true);
        });
    };
    const auto sync = deps_.sync();
    if (direction_ == SyncDirection::Pull) sync->applyPull(*report, done);
    else sync->applyPush(*report, done);
}

void SyncRunner::postStatus(std::string_view message, bool isBusy) {
    const auto origin = origin_.lock();
    events.notify({.kind = SyncEvent::Kind::Status, .origin = origin.get(), .message = std::string(message), .isBusy = isBusy});
}

void SyncRunner::finish(const std::string &message, bool isNews) {
    const auto origin = origin_.lock();
    const std::string_view title = syncTitle(direction_);
    // Before anyone is told: the next sync may start from there.
    isRunning_ = false;
    origin_.reset();
    events.notify({.kind = SyncEvent::Kind::Finished, .origin = origin.get(), .message = message});
    if (isNews && !origin) deps_.showMessage(title, message);
}

JL_COMPONENT_END
