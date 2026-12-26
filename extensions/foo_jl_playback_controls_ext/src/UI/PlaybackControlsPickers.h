//
//  PlaybackControlsPickers.h
//  foo_jl_playback_controls_ext
//
//  What the palette opens in a popover: the list of foobar2000's menu commands
//  and the symbols for a button. The words and the symbols come from
//  core/playback_controls/Customize.h.
//

#pragma once

#import <Cocoa/Cocoa.h>
#include "playback_controls/Customize.h"

NS_ASSUME_NONNULL_BEGIN

@interface PlaybackControlsPicker : NSView
@property (nonatomic, readonly) NSView *firstField;  // which gets the keys
@end

// Chosen with Return, a double click or "Add"
@interface PlaybackControlsCommandPicker : PlaybackControlsPicker
- (instancetype)initWithCommands:(std::vector<jl::playback_controls::CommandEntry>)commands
                        onChosen:(void (^)(const jl::playback_controls::CommandEntry &command))onChosen NS_DESIGNATED_INITIALIZER;
- (instancetype)initWithFrame:(NSRect)frame NS_UNAVAILABLE;
- (nullable instancetype)initWithCoder:(NSCoder *)coder NS_UNAVAILABLE;
@end

// An empty name stands for the usual symbol
@interface PlaybackControlsSymbolPicker : PlaybackControlsPicker
- (instancetype)initWithSymbol:(const std::string &)now onChosen:(void (^)(const std::string &symbol))onChosen NS_DESIGNATED_INITIALIZER;
- (instancetype)initWithFrame:(NSRect)frame NS_UNAVAILABLE;
- (nullable instancetype)initWithCoder:(NSCoder *)coder NS_UNAVAILABLE;
@end

NSImage *_Nullable PlaybackControlsSymbol(const std::string &name);  // nil if this macOS has none of that name

NS_ASSUME_NONNULL_END
