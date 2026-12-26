//
//  TidalRequestHandle.mm
//  foo_jl_tidal_mac
//

#import "TidalRequestHandle.h"

using namespace jl::tidal;

namespace {

struct ObjCChild final : Cancellable {
    explicit ObjCChild(id<JLTidalCancellable> child) : child_(child) {}
    void cancel() override { [child_ cancel]; }
    bool isCancelled() const override { return child_.isCancelled; }
    id<JLTidalCancellable> child_;
};

}

@implementation JLTidalRequestHandle {
    std::shared_ptr<RequestHandle> _core;
}

- (instancetype)initWithCore:(std::shared_ptr<RequestHandle>)core {
    if ((self = [super init])) _core = std::move(core);
    return self;
}

- (JLTidalRequestState)state { return static_cast<JLTidalRequestState>(_core->state()); }

- (BOOL)isCancelled { return _core->isCancelled(); }

- (void)cancel { _core->cancel(); }

@end

@implementation JLTidalOperationHandle {
    std::shared_ptr<OperationHandle> _core;
}

- (instancetype)init {
    return [self initWithCancelHandler:nil];
}

- (instancetype)initWithCancelHandler:(void (^)(void))cancelHandler {
    std::function<void()> handler;
    if (cancelHandler) {
        void (^block)(void) = [cancelHandler copy];
        handler = [block] { block(); };
    }
    return [self initWithCore:std::make_shared<OperationHandle>(std::move(handler))];
}

- (instancetype)initWithCore:(std::shared_ptr<OperationHandle>)core {
    if ((self = [super init])) _core = std::move(core);
    return self;
}

- (BOOL)isCancelled { return _core->isCancelled(); }

- (BOOL)isFinished { return _core->isFinished(); }

- (void)cancel { _core->cancel(); }

- (BOOL)addChild:(id<JLTidalCancellable>)child {
    if (!child) return YES;
    return _core->addChild(std::make_shared<ObjCChild>(child));
}

- (BOOL)finishAsCancelled:(BOOL *)asCancelled {
    const OperationEnding ending = _core->finish();
    if (asCancelled) *asCancelled = ending.asCancelled;
    return ending.first;
}

@end
