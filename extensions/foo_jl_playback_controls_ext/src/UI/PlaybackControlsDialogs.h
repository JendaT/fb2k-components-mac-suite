//
//  PlaybackControlsDialogs.h
//  foo_jl_playback_controls_ext
//
//  What both a panel and the preferences page ask.
//

#pragma once

#import <Cocoa/Cocoa.h>
#include "common/Input.h"

NS_ASSUME_NONNULL_BEGIN

// A sheet on that window. Nothing happens without one, and `named` isn't called for Cancel.
void PlaybackControlsAskName(NSWindow *_Nullable window, NSString *title, NSString *information, NSString *button, NSString *name,
                             void (^named)(NSString *name));

// Shows the layout line for a panel with an arrangement of its own, and copies it if wanted
void PlaybackControlsOfferLine(jl::Prompts &prompts, const std::string &line);

NS_ASSUME_NONNULL_END
