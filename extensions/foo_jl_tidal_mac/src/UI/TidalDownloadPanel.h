//
//  TidalDownloadPanel.h
//  foo_jl_tidal_mac
//
//  Small floating window for the "Save to ..." downloads. While they run:
//  the destination, track n of N, the current track, a progress bar and
//  Cancel. At the end: saved / skipped / failed (/ cancelled) counts, the
//  skipped and failed tracks with their reasons, Show in Finder and Close.
//
//  What it says and when it opens is tidal/DownloadSession.h. Main thread only.
//

#pragma once

#import <Cocoa/Cocoa.h>
#include "tidal/DownloadSession.h"

NS_ASSUME_NONNULL_BEGIN

@interface JLTidalDownloadPanel : NSObject <NSWindowDelegate>

/// Once at startup: a window that follows the saver.
+ (void)install;

/// What the saver tells its observers.
- (void)follow:(const jl::tidal::SaveEvent &)event;

/// Called by Cancel.
@property (nonatomic, copy, nullable) void (^cancelAll)(void);

@end

NS_ASSUME_NONNULL_END
