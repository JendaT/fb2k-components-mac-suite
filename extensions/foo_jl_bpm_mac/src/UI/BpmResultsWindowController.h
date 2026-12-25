//
//  BpmResultsWindowController.h
//  foo_jl_bpm_mac
//
//  The review window for an "Analyze BPM" run, on the model in
//  core/bpm/ReviewModel.h.
//

#pragma once

#import <Cocoa/Cocoa.h>

#include "bpm/ReviewModel.h"

#include <functional>
#include <memory>

NS_ASSUME_NONNULL_BEGIN

JL_HIDDEN
@interface BpmResultsWindowController : NSWindowController

- (instancetype)initWithModel:(std::shared_ptr<jl::bpm::ReviewModel>)model
                        write:(std::function<void(const std::vector<jl::bpm::ReviewModel::Tag> &)>)write;

// Main thread. The window keeps itself alive until closed. `write` gets the
// checked rows, if there are any, when the user confirms.
+ (void)showModel:(std::shared_ptr<jl::bpm::ReviewModel>)model
            write:(std::function<void(const std::vector<jl::bpm::ReviewModel::Tag> &)>)write;

@end

NS_ASSUME_NONNULL_END
