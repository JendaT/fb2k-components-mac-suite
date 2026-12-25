//
//  BeatNetwork.cpp
//  core/bpm
//

#include "bpm/BeatNetwork.h"

#include "bpm/LogMelSpectrogram.h"
#include "bpm/NetworkBeats.h"

#include <algorithm>

JL_COMPONENT_BEGIN(bpm)

BeatNetwork::BeatNetwork(std::unique_ptr<BeatNetworkBackend> backend, std::shared_ptr<Log> log)
    : backend_(std::move(backend)), log_(std::move(log)) {}

bool BeatNetwork::available() {
    std::call_once(asked_, [this] {
        if (!backend_) return;
        const Status loaded = backend_->load();
        if (loaded) {
            input_.assign(static_cast<size_t>(kNetworkChunk) * kMelBands, 0.0f);
            loaded_ = true;
        } else if (loaded.error().kind == ErrorKind::NotFound) {
            log_->line("Beat This! model missing from the component; using the classic beat tracker");
        } else {
            log_->line("Beat This! model could not be loaded (" + loaded.error().message + "); using the classic beat tracker");
        }
    });
    return loaded_;
}

bool BeatNetwork::run(const float *input, std::int64_t rows, float *beat, float *downbeat) {
    if (!available() || rows <= 0 || rows > kNetworkChunk) return false;
    std::lock_guard<std::mutex> lock(running_);
    std::fill(input_.begin(), input_.end(), 0.0f);
    std::copy_n(input, static_cast<size_t>(rows) * kMelBands, input_.begin());
    const Status done = backend_->run(input_.data(), rows, beat, downbeat);
    if (!done && !reportedFailure_.exchange(true)) {
        log_->line("Beat This! prediction failed (" + done.error().message + "); using the classic beat tracker");
    }
    return static_cast<bool>(done);
}

JL_COMPONENT_END
