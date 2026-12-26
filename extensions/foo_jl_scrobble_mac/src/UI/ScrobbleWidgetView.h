//
//  ScrobbleWidgetView.h
//  foo_jl_scrobble_mac
//
//  Custom NSView for displaying Last.fm stats widget. What it shows and where
//  is worked out in scrobble/WidgetViewModel.h.
//

#pragma once

#import <Cocoa/Cocoa.h>

#include "scrobble/WidgetViewModel.h"

NS_ASSUME_NONNULL_BEGIN

@class ScrobbleWidgetView;

@protocol ScrobbleWidgetViewDelegate <NSObject>
/// Never one that shows a menu: the view does that itself
- (void)widgetView:(ScrobbleWidgetView *)view performs:(const jl::scrobble::WidgetAction &)action;
- (std::vector<jl::MenuItem>)widgetView:(ScrobbleWidgetView *)view itemsOfMenu:(jl::scrobble::WidgetMenu)menu;
/// nil as long as there is none
- (nullable NSImage *)widgetView:(ScrobbleWidgetView *)view pictureAt:(const std::string &)url;
/// Asked for only if the model says that there is one
- (nullable NSImage *)profilePictureOfWidgetView:(ScrobbleWidgetView *)view;
@end

@interface ScrobbleWidgetView : NSView

- (instancetype)initWithFrame:(NSRect)frame model:(std::shared_ptr<jl::scrobble::WidgetViewModel>)model NS_DESIGNATED_INITIALIZER;
- (instancetype)initWithFrame:(NSRect)frame NS_UNAVAILABLE;
- (instancetype)initWithCoder:(NSCoder *)coder NS_UNAVAILABLE;

@property (nonatomic, weak, nullable) id<ScrobbleWidgetViewDelegate> delegate;

// Background settings
@property (nonatomic, strong, nullable) NSColor *backgroundColor;  // Custom background (nil = system default)
@property (nonatomic, assign) BOOL useGlassBackground;             // Use NSVisualEffectView

// Draws at once what the model has now
- (void)refreshDisplay;

// Moves the pictures to their new places
- (void)changeStyleTo:(jl::scrobble::DisplayStyle)style;

@end

NS_ASSUME_NONNULL_END
