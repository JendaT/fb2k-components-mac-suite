//
//  JLShellController.h
//  foo_jl_shell
//
//  Root of the shell: sidebar | pages | inspector in one NSSplitViewController,
//  a fixed-height transport bar below. The shell owns every size; hosted
//  components only fill the slot they are given.
//
//  Layout parameters (all optional):
//    sidebar=<element|none>      default plorg
//    pages=<element,element,...> default simplaylist,albumart_ext,spectrum
//    inspector=<element|none>    default biography
//    controls=<element|none>     default playback_controls
//    seekbar=<element|none>      default waveform-seekbar
//    chrome=standard|fullbleed   default standard (fullbleed changes the host window, reversibly)
//    meter=1|0                   default 1 (log live-resize frame cadence)
//

#pragma once

#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

@interface JLShellController : NSViewController
- (instancetype)initWithParameters:(nullable NSDictionary<NSString*, NSString*>*)parameters;
@end

NS_ASSUME_NONNULL_END
