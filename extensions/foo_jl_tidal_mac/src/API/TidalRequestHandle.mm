//
//  TidalRequestHandle.mm
//  foo_jl_tidal_mac
//

#import "TidalRequestHandle.h"
#import <os/lock.h>

@implementation JLTidalRequestHandle {
    os_unfair_lock _lock;
    JLTidalRequestState _state;
    BOOL _cancelled;
    BOOL _slotHeld;
    id<JLTidalCancellableTask> _task;
}

- (instancetype)init {
    if ((self = [super init])) {
        _lock = OS_UNFAIR_LOCK_INIT;
        _state = JLTidalRequestStateQueued;
    }
    return self;
}

- (JLTidalRequestState)state {
    os_unfair_lock_lock(&_lock);
    JLTidalRequestState state = _state;
    os_unfair_lock_unlock(&_lock);
    return state;
}

- (BOOL)isCancelled {
    os_unfair_lock_lock(&_lock);
    BOOL cancelled = _cancelled;
    os_unfair_lock_unlock(&_lock);
    return cancelled;
}

- (void)cancel {
    id<JLTidalCancellableTask> task = nil;
    os_unfair_lock_lock(&_lock);
    if (_state == JLTidalRequestStateQueued || _state == JLTidalRequestStateRunning) {
        _cancelled = YES;
        _state = JLTidalRequestStateCancelled;
        task = _task;
        _task = nil;
    }
    os_unfair_lock_unlock(&_lock);
    // Outside the lock: a task's own cancel may take NSURLSession's locks while
    // its delegate queue is calling -finish on this handle. No attempt can
    // register a new task in between, because -beginAttemptWithTask: refuses
    // once the state is Cancelled.
    [task cancel];
}

- (BOOL)slotAcquired {
    os_unfair_lock_lock(&_lock);
    _slotHeld = YES;
    BOOL proceed = (_state == JLTidalRequestStateQueued);
    if (proceed) _state = JLTidalRequestStateRunning;
    os_unfair_lock_unlock(&_lock);
    return proceed;
}

- (BOOL)beginAttemptWithTask:(id<JLTidalCancellableTask>)task {
    os_unfair_lock_lock(&_lock);
    BOOL proceed = (_state == JLTidalRequestStateRunning);
    if (proceed) _task = task;
    os_unfair_lock_unlock(&_lock);
    return proceed;
}

- (JLTidalRequestEnding)finish {
    JLTidalRequestEnding ending = {NO, NO, NO};
    os_unfair_lock_lock(&_lock);
    // The slot goes back on every path, even a late one after the ending.
    ending.releaseSlot = _slotHeld;
    _slotHeld = NO;
    if (_state != JLTidalRequestStateDone) {
        ending.deliver = YES;
        ending.asCancelled = _cancelled;
        _state = JLTidalRequestStateDone;
    }
    _task = nil;
    os_unfair_lock_unlock(&_lock);
    return ending;
}

@end

@implementation JLTidalOperationHandle {
    os_unfair_lock _lock;
    BOOL _cancelled;
    BOOL _finished;
    NSMutableArray<id<JLTidalCancellable>> *_children;
    void (^_cancelHandler)(void);
}

- (instancetype)init {
    return [self initWithCancelHandler:nil];
}

- (instancetype)initWithCancelHandler:(void (^)(void))cancelHandler {
    if ((self = [super init])) {
        _lock = OS_UNFAIR_LOCK_INIT;
        _children = [NSMutableArray array];
        _cancelHandler = [cancelHandler copy];
    }
    return self;
}

- (BOOL)isCancelled {
    os_unfair_lock_lock(&_lock);
    BOOL cancelled = _cancelled;
    os_unfair_lock_unlock(&_lock);
    return cancelled;
}

- (BOOL)isFinished {
    os_unfair_lock_lock(&_lock);
    BOOL finished = _finished;
    os_unfair_lock_unlock(&_lock);
    return finished;
}

- (void)cancel {
    NSArray<id<JLTidalCancellable>> *children = nil;
    void (^handler)(void) = nil;
    os_unfair_lock_lock(&_lock);
    if (!_cancelled && !_finished) {
        _cancelled = YES;
        children = [_children copy];
        [_children removeAllObjects];
        if (_cancelHandler) {
            handler = _cancelHandler;
            _cancelHandler = nil;
            _finished = YES;
        }
    }
    os_unfair_lock_unlock(&_lock);
    for (id<JLTidalCancellable> child in children) [child cancel];
    if (handler) handler();
}

- (BOOL)addChild:(id<JLTidalCancellable>)child {
    if (!child) return YES;
    os_unfair_lock_lock(&_lock);
    BOOL cancelled = _cancelled;
    if (!cancelled && !_finished) [_children addObject:child];
    os_unfair_lock_unlock(&_lock);
    if (cancelled) {
        [child cancel];
        return NO;
    }
    return YES;
}

- (BOOL)finishAsCancelled:(BOOL *)asCancelled {
    os_unfair_lock_lock(&_lock);
    BOOL first = !_finished;
    BOOL cancelled = _cancelled;
    _finished = YES;
    // Children and handler hold blocks that capture this handle; drop them so
    // nothing outlives the ending.
    [_children removeAllObjects];
    _cancelHandler = nil;
    os_unfair_lock_unlock(&_lock);
    if (asCancelled) *asCancelled = first && cancelled;
    return first;
}

@end
