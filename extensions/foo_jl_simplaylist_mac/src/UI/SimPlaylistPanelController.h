//
//  SimPlaylistPanelController.h
//  foo_simplaylist_mac
//
//  A panel on core's controller: what a layout or the search element holds. The window is SimPlaylistPanelWindow.h's. SDK.
//

#pragma once

#import "SimPlaylistPanels.h"
#import "SimPlaylistPanelWindow.h"

NS_ASSUME_NONNULL_BEGIN

@interface SimPlaylistPanelController : NSViewController <SimPlaylistPanel>

- (instancetype)initWithParameters:(nullable NSDictionary *)words NS_DESIGNATED_INITIALIZER;
- (instancetype)initWithNibName:(nullable NSNibName)name bundle:(nullable NSBundle *)bundle NS_UNAVAILABLE;
- (instancetype)initWithCoder:(NSCoder *)coder NS_UNAVAILABLE;

- (simplaylist::PanelWindow &)window;
- (const std::shared_ptr<jl::simplaylist::PanelInput> &)input;

@end

NS_ASSUME_NONNULL_END
