//
//  TidalAPIPrivate.h
//  foo_jl_tidal_mac
//
//  Session-writer interface for JLTidalAPI, for tests: in the program only
//  tidal::AuthFlow sets the session.
//

#pragma once

#import "TidalAPI.h"

NS_ASSUME_NONNULL_BEGIN

@interface JLTidalAPI (SessionOwner)

- (void)updateSession:(nullable JLTidalSession *)session;

@end

NS_ASSUME_NONNULL_END
