//
//  JLShellPreferences.h
//  foo_jl_shell
//
//  Preferences > Display > JL Shell: layout preset, where the playback
//  controls sit under Waveform on top, panels, drawer tabs and appearance,
//  in a scroll view.
//  Each change writes one key and posts JLShellSettingsChangedNotification,
//  so open shells apply it live. Opening the page writes nothing.
//

#pragma once

#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

@interface JLShellPreferences : NSViewController
@end

NS_ASSUME_NONNULL_END
