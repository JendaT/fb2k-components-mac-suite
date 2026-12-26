//
//  ScrobbleConnectPrompt.h
//  foo_jl_scrobble_mac
//
//  The dialog that asks for a service's address and credentials. What it asks
//  and what follows is decided in scrobble/ConnectPrompt.h.
//

#pragma once

#import <Cocoa/Cocoa.h>

#include "scrobble/ConnectPrompt.h"

NS_ASSUME_NONNULL_BEGIN

/// Modal, on its own
jl::scrobble::AskConnect ScrobbleAskConnect();

NS_ASSUME_NONNULL_END
