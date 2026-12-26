//
//  TidalBrowserController.h
//  foo_jl_tidal_mac
//
//  Browser panel for searching and browsing the TIDAL catalogue
//

#pragma once

#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

/// The controls of the panel; what they show and do is tidal/BrowserModel.h's.
/// Registered as ui_element_mac service for embedding in foobar2000 layout.
@interface JLTidalBrowserController : NSViewController <NSSearchFieldDelegate, NSTableViewDataSource, NSTableViewDelegate>
@end

NS_ASSUME_NONNULL_END
