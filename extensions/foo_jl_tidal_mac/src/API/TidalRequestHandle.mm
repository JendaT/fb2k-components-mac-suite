//
//  TidalRequestHandle.mm
//  foo_jl_tidal_mac
//
//  Objective-C face of tidal/RequestHandle.h
//

#import "TidalRequestHandle.h"
#include "tidal/RequestHandle.h"

using namespace jl::tidal;

static_assert((NSInteger)RequestState::Queued == JLTidalRequestStateQueued);
static_assert((NSInteger)RequestState::Running == JLTidalRequestStateRunning);
static_assert((NSInteger)RequestState::Cancelled == JLTidalRequestStateCancelled);
static_assert((NSInteger)RequestState::Done == JLTidalRequestStateDone);

namespace {

struct ObjCTask final : CancellableTask {
    explicit ObjCTask(id<JLTidalCancellableTask> task) : task_(task) {}
    void cancel() override { [task_ cancel]; }
    id<JLTidalCancellableTask> task_;
};

struct ObjCChild final : Cancellable {
    explicit ObjCChild(id<JLTidalCancellable> child) : child_(child) {}
    void cancel() override { [child_ cancel]; }
    bool isCancelled() const override { return child_.isCancelled; }
    id<JLTidalCancellable> child_;
};

}

@implementation JLTidalRequestHandle {
    RequestHandle _handle;
}

- (JLTidalRequestState)state { return static_cast<JLTidalRequestState>(_handle.state()); }

- (BOOL)isCancelled { return _handle.isCancelled(); }

- (void)cancel { _handle.cancel(); }

- (BOOL)slotAcquired { return _handle.slotAcquired(); }

- (BOOL)beginAttemptWithTask:(id<JLTidalCancellableTask>)task {
    return _handle.beginAttempt(std::make_shared<ObjCTask>(task));
}

- (JLTidalRequestEnding)finish {
    const RequestEnding ending = _handle.finish();
    return {ending.deliver, ending.releaseSlot, ending.asCancelled};
}

@end

@implementation JLTidalOperationHandle {
    std::unique_ptr<OperationHandle> _handle;
}

- (instancetype)init {
    return [self initWithCancelHandler:nil];
}

- (instancetype)initWithCancelHandler:(void (^)(void))cancelHandler {
    if ((self = [super init])) {
        std::function<void()> handler;
        if (cancelHandler) {
            void (^block)(void) = [cancelHandler copy];
            handler = [block] { block(); };
        }
        _handle = std::make_unique<OperationHandle>(std::move(handler));
    }
    return self;
}

- (BOOL)isCancelled { return _handle->isCancelled(); }

- (BOOL)isFinished { return _handle->isFinished(); }

- (void)cancel { _handle->cancel(); }

- (BOOL)addChild:(id<JLTidalCancellable>)child {
    if (!child) return YES;
    return _handle->addChild(std::make_shared<ObjCChild>(child));
}

- (BOOL)finishAsCancelled:(BOOL *)asCancelled {
    const OperationEnding ending = _handle->finish();
    if (asCancelled) *asCancelled = ending.asCancelled;
    return ending.first;
}

@end
