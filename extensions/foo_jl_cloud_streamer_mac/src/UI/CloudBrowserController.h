//
//  CloudBrowserController.h
//  foo_jl_cloud_streamer_mac
//
//  UI controller for Cloud Browser panel - supports SoundCloud, Mixcloud and YouTube
//

#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

// The controls. What they show and do is in core/cloud_streamer/CloudBrowser.h.
@interface CloudBrowserController : NSViewController <NSTableViewDataSource, NSTableViewDelegate, NSTextFieldDelegate>

// Transparent background mode (for visual effect views)
@property (nonatomic) BOOL transparentBackground;

@end

NS_ASSUME_NONNULL_END
