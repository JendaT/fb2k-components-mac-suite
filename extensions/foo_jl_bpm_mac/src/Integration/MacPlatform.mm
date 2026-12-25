//
//  MacPlatform.mm
//  foo_jl_bpm_mac
//
//  What core/bpm/fb2k/Platform.h asks of the Mac, except the network
//  (BeatThisModel.mm) and the two services shared with other components.
//

#include "../fb2k_sdk.h"

#include "MacRateConverter.h"
#include "MacWorkers.h"
#include "Services.h"
#include "bpm/fb2k/Platform.h"
#import "../UI/BpmResultsWindowController.h"

JL_COMPONENT_BEGIN(bpm)

Executor &executor() {
    static auto *executor = new std::shared_ptr<Executor>(makeExecutor());
    return **executor;
}

const std::shared_ptr<const Clock> &systemClock() {
    static auto *clock = new std::shared_ptr<const Clock>(makeClock());
    return *clock;
}

std::unique_ptr<Workers> startWorkers(unsigned count, std::function<void(unsigned worker)> body) {
    return startMacWorkers(count, std::move(body));
}

std::unique_ptr<RateConverter> makeRateConverter(double inputRate) { return makeMacRateConverter(inputRate); }

void showReview(std::shared_ptr<ReviewModel> model, std::function<void(const std::vector<ReviewModel::Tag> &)> write) {
    [BpmResultsWindowController showModel:std::move(model) write:std::move(write)];
}

JL_COMPONENT_END
