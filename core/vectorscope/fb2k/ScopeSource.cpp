#include "vectorscope/fb2k/ScopeSource.h"

JL_COMPONENT_BEGIN(vectorscope)
using Pulled = fb2kx::VisStreamPull::Pulled;

ScopeSource::ScopeSource(std::shared_ptr<const Clock> clock, std::shared_ptr<Log> log)
    : stream_({ .firstWindow = 1.0 / 60, .maxWindow = 0.05, .backlog = 0.25, .releaseWhenHidden = false }),
      clock_(std::move(clock)), log_(std::move(log)) {}

void ScopeSource::ensureStream() {
    if (!stream_.hasStream()) stream_.now();                       // makes one
    if (stream_.streams() == known_) return;
    known_ = stream_.streams();
    ready_.newStream();
}

bool ScopeSource::pull(std::vector<float>& lr, double& sampleRate) {
    lr.clear();
    ensureStream();
    if (!stream_.hasStream()) return false;

    const bool timed = ready_.waiting();
    const MonoTime begun = timed ? clock_->continuous() : MonoTime();
    const Pulled pulled = stream_.next(chunk_);
    if (pulled == Pulled::Audio) {
        lr = fb2kx::stereo(chunk_);
        sampleRate = chunk_.get_sample_rate();
    }
    const bool sound = !lr.empty() && sampleRate > 0;
    if (timed)
        if (const auto took = ready_.attempt(pulled != Pulled::NotPlaying, sound, begun, clock_->continuous()))
            log_->line("stream ready after " + std::to_string(took->count()) + " ms");
    return sound;
}
JL_COMPONENT_END
