//
//  TidalRequestHandle.h
//  foo_jl_tidal_mac
//
//  Cancel handles for TIDAL requests, over those of tidal/RequestHandle.h
//
//  A request ends exactly once. Its completion runs once, the request slot it
//  took is given back once, and a cancel that returns before the request has
//  ended turns the result into JLTidalErrorCancelled, even when data had
//  already arrived.
//

#pragma once

#import <Foundation/Foundation.h>
#include "../Core/TidalNamespace.h"
#include "tidal/RequestHandle.h"

NS_ASSUME_NONNULL_BEGIN

/// One request or an operation of several. Both calls are safe from any thread.
@protocol JLTidalCancellable <NSObject>
/// Idempotent. A no-op once the request has ended.
- (void)cancel;
/// YES when a cancel came before the request ended.
@property (nonatomic, readonly, getter=isCancelled) BOOL cancelled;
@end

typedef NS_ENUM(NSInteger, JLTidalRequestState) {
    JLTidalRequestStateQueued = (NSInteger)jl::tidal::RequestState::Queued,        ///< waiting for one of the API's request slots
    JLTidalRequestStateRunning = (NSInteger)jl::tidal::RequestState::Running,      ///< holds a slot; an attempt may be on the wire
    JLTidalRequestStateCancelled = (NSInteger)jl::tidal::RequestState::Cancelled,  ///< cancelled; the cancelled completion has not run yet
    JLTidalRequestStateDone = (NSInteger)jl::tidal::RequestState::Done,            ///< ended: the completion has run or is running
};

/// One API request.
@interface JLTidalRequestHandle : NSObject <JLTidalCancellable>

@property (nonatomic, readonly) JLTidalRequestState state;
@property (nonatomic, readonly, getter=isCancelled) BOOL cancelled;

/// Queued: the request will give its slot back as soon as it gets one and
/// never send anything. Running: the attempt on the wire is aborted, and a
/// retry or a replay after a token refresh does not start.
- (void)cancel;

- (instancetype)initWithCore:(std::shared_ptr<jl::tidal::RequestHandle>)core NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;

@end

/// Several requests behind one handle: a paged fetch, a per-kind search, a
/// resolve of several refs. Cancelling it cancels every request added to it,
/// including ones added later.
@interface JLTidalOperationHandle : NSObject <JLTidalCancellable>

@property (nonatomic, readonly, getter=isCancelled) BOOL cancelled;
/// YES once the operation has ended (finished or claimed by a cancel).
@property (nonatomic, readonly, getter=isFinished) BOOL finished;

/// Without a cancel handler, a cancelled operation ends through its own
/// pipeline: the request in flight comes back cancelled, and -finish reports
/// asCancelled.
- (instancetype)init;

/// With a cancel handler, -cancel ends the operation at once: it calls the
/// handler once, outside any lock, on the cancelling thread, and every later
/// -finish returns NO.
- (instancetype)initWithCancelHandler:(nullable void (^)(void))cancelHandler;

- (instancetype)initWithCore:(std::shared_ptr<jl::tidal::OperationHandle>)core NS_DESIGNATED_INITIALIZER;

- (void)cancel;

#pragma mark - Owner side

/// Cancelled with this operation. When the operation is already cancelled,
/// `child` is cancelled at once and NO is returned. nil is ignored.
- (BOOL)addChild:(nullable id<JLTidalCancellable>)child;

/// The operation has ended. YES for the first caller only, and never after a
/// cancel handler has claimed the ending. `asCancelled` (may be NULL) is set
/// when a cancel came first.
- (BOOL)finishAsCancelled:(nullable BOOL *)asCancelled;

@end

NS_ASSUME_NONNULL_END
