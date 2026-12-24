//
//  TidalDownloadPanel.h
//  foo_jl_tidal_mac
//
//  Small floating window for the "Save to ..." downloads. While they run:
//  the destination, track n of N, the current track, a progress bar and
//  Cancel. At the end: saved / skipped / failed (/ cancelled) counts, the
//  skipped and failed tracks with their reasons, Show in Finder and Close.
//
//  Fed by JLTidalLibrarySaver's observer events, main thread only. A batch
//  queued while another runs extends the totals; the window shows the
//  running batch's destination. Closing the window while downloads run
//  keeps it hidden until the next batch is queued.
//

#pragma once

#import <Cocoa/Cocoa.h>
#import "../Integration/TidalLibrarySaver.h"

NS_ASSUME_NONNULL_BEGIN

@interface JLTidalDownloadPanel : NSObject <JLTidalSaverObserver, NSWindowDelegate>

+ (instancetype)shared;

/// Main thread, once at startup: registers the window with the saver.
+ (void)install;

@end

NS_ASSUME_NONNULL_END
