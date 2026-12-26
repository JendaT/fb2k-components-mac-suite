//
//  DownloadSession.cpp
//

#include "tidal/DownloadSession.h"

#include <algorithm>

JL_COMPONENT_BEGIN(tidal)

bool DownloadSession::follow(const SaveEvent &event) {
    using Kind = SaveEvent::Kind;
    switch (event.kind) {
        case Kind::Queued:
            // The end state of an earlier session is replaced by the new one.
            if (pending_ == 0) {
                total_ = done_ = saved_ = skipped_ = failed_ = cancelled_ = 0;
                view_.problems.clear();
                destination_.clear();
            }
            // A batch queued after a Cancel runs normally: the Cancel covered
            // only the batches before it.
            isCancelling_ = false;
            isClosed_ = false;
            ++pending_;
            total_ += event.count;
            view_.isRunning = true;
            refresh();
            return true;

        case Kind::BatchStarted: destination_ = event.name; break;
        case Kind::TrackStarted: view_.current = event.name; return false;

        case Kind::TrackEnded:
            ++done_;
            switch (event.outcome) {
                case SaveOutcome::Saved: ++saved_; break;
                case SaveOutcome::Skipped:
                    ++skipped_;
                    view_.problems.push_back("Skipped: " + event.name + " (" + event.reason.value_or("skipped") + ")");
                    break;
                case SaveOutcome::Failed:
                    ++failed_;
                    view_.problems.push_back("Failed: " + event.name + " (" + event.reason.value_or("failed") + ")");
                    break;
                case SaveOutcome::Cancelled: ++cancelled_; break;
            }
            break;

        case Kind::BatchEnded:
            done_ += event.count;
            if (event.count > 0 && event.outcome == SaveOutcome::Failed) {
                failed_ += event.count;
                view_.problems.push_back("Failed: " + std::to_string(event.count) + " track(s) (" + event.reason.value_or("failed") + ")");
            } else {
                cancelled_ += event.count;
            }
            if (pending_ > 0) --pending_;
            if (pending_ > 0) break;
            showEnd();
            return !isClosed_;
    }
    refresh();
    return false;
}

void DownloadSession::cancel() {
    isCancelling_ = true;
    refresh();
}

void DownloadSession::refresh() {
    view_.destination = destination_.empty() ? "Waiting to start" : "To: " + destination_;
    const std::size_t atLeastOne = std::max<std::size_t>(total_, 1);
    view_.count = isCancelling_ ? "Cancelling..." : "Track " + std::to_string(std::min(done_ + 1, atLeastOne)) + " of " + std::to_string(total_);
    view_.total = atLeastOne;
    view_.done = std::min(done_, atLeastOne);
    view_.canCancel = !isCancelling_;
}

void DownloadSession::showEnd() {
    view_.isRunning = false;
    view_.summary = "Done: " + std::to_string(saved_) + " saved, " + std::to_string(skipped_) + " skipped, " + std::to_string(failed_) + " failed" +
                    (cancelled_ > 0 ? ", " + std::to_string(cancelled_) + " cancelled" : "");
    view_.destination = destination_.empty() ? "Nothing was saved" : "To: " + destination_;
    view_.canShowFolder = !destination_.empty();
}

JL_COMPONENT_END
