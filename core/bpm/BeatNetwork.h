//
//  BeatNetwork.h
//  core/bpm
//
//  The Beat This! network as the analysis uses it: loaded once on first use,
//  one prediction at a time, short chunks padded to the model's fixed input.
//  What runs the model is the platform's. If it cannot be loaded or fails,
//  the beat grid falls back to the classic tracker.
//

#pragma once

#include "common/Base.h"
#include "common/Log.h"

#include <atomic>
#include <cstdint>
#include <memory>
#include <mutex>
#include <vector>

JL_COMPONENT_BEGIN(bpm)

struct BeatNetworkBackend {
    virtual ~BeatNetworkBackend() = default;
    // Called once, before any run. NotFound: the component came without the model
    virtual Status load() = 0;
    // `input` is a whole chunk, kNetworkChunk x kMelBands. Writes the first
    // `rows` beat and downbeat logits. Never called twice at once.
    virtual Status run(const float *input, std::int64_t rows, float *beat, float *downbeat) = 0;
};

class BeatNetwork {
public:
    // Without a backend the network is unavailable, and nothing is logged
    BeatNetwork(std::unique_ptr<BeatNetworkBackend> backend, std::shared_ptr<Log> log);

    // Loads the model on the first call, which can take seconds. Any thread;
    // false when it is unavailable.
    bool available();

    // One chunk: `rows` (<= kNetworkChunk) frames of kMelBands log-mel values
    // in, `rows` beat and downbeat logits out. Any thread. False on failure
    // (logged once).
    bool run(const float *input, std::int64_t rows, float *beat, float *downbeat);

private:
    std::unique_ptr<BeatNetworkBackend> backend_;
    std::shared_ptr<Log> log_;
    std::once_flag asked_;
    bool loaded_ = false;
    std::mutex running_;
    std::vector<float> input_;      // the model's fixed input
    std::atomic<bool> reportedFailure_{ false };
};

JL_COMPONENT_END
