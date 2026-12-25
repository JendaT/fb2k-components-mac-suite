//
//  Platform.h
//  core/bpm/fb2k
//
//  What the component's code for each system supplies to the rest.
//

#pragma once

#include <SDK/foobar2000.h>

#include "bpm/AnalysisRun.h"
#include "bpm/BeatNetwork.h"
#include "bpm/MonoResampler.h"
#include "bpm/ReviewModel.h"
#include "common/Executor.h"

#include <functional>
#include <memory>
#include <optional>
#include <vector>

JL_COMPONENT_BEGIN(bpm)

// Both on the main thread the first time, never while the component loads
Executor &executor();
const std::shared_ptr<const Clock> &systemClock();

// Calls body(0) to body(count - 1) at once, below the priority of what the user
// waits for. Each has a thread of its own: a track takes seconds, and a pool
// shared with other components would hold back these or theirs. `body` doesn't throw.
std::unique_ptr<Workers> startWorkers(unsigned count, std::function<void(unsigned worker)> body);

// The process's one network, made on first use, never while the component loads
BeatNetwork &beatNetwork();
// Null when the system has no converter for the rate
std::unique_ptr<RateConverter> makeRateConverter(double inputRate);

// The review window. Main thread. `write` gets the checked rows, if there
// are any, when the user confirms.
void showReview(std::shared_ptr<ReviewModel> model, std::function<void(const std::vector<ReviewModel::Tag> &)> write);

// Tells the consumers of the beat grid service that `item` has a grid now, or
// can't have one. Main thread.
void notifyGridReady(const metadb_handle_ptr &item);

// The catalogue lookup of foo_jl_tidal
struct TidalReceiver {              // main thread
    virtual ~TidalReceiver() = default;
    virtual void answer(const metadb_handle_ptr &item, const TidalAnswer &answer) = 0;
    virtual void done() = 0;
    virtual bool cancelled() = 0;
};
struct TidalLookup {
    virtual ~TidalLookup() = default;
    // What is known without asking. Any thread
    virtual std::optional<TidalAnswer> cached(const metadb_handle_ptr &item) = 0;
    virtual void lookup(metadb_handle_list_cref items, std::shared_ptr<TidalReceiver> receiver) = 0;    // main thread
};
// Null when the component is not installed. Any thread
std::shared_ptr<TidalLookup> tidalLookup();

JL_COMPONENT_END
